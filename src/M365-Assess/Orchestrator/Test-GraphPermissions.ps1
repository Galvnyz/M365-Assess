<#
.SYNOPSIS
    Validates Graph API permissions after connection against required permissions.
.DESCRIPTION
    For delegated auth, compares granted scopes from Get-MgContext against the
    scopes required by selected assessment sections (sectionScopeMap).

    For app-only auth (B2 #773), queries the running app's service principal
    appRoleAssignments and compares against the per-section app permissions
    declared in Setup/PermissionDefinitions.ps1. Both paths emit per-section
    deficit warnings before collectors run, so users know which sections may
    produce incomplete results.
#>

# B2 #773: dot-source PermissionDefinitions for the per-section app-role map.
# Same source of truth as Grant-M365AssessConsent and the generated
# docs/PERMISSIONS.md (B7 #778). Idempotent re-source on each load.
. (Join-Path -Path $PSScriptRoot -ChildPath '..\Setup\PermissionDefinitions.ps1')

function Write-PermissionDeficitsFile {
    <#
    .SYNOPSIS
        Writes _PermissionDeficits.json with structured per-section deficit data.
    .DESCRIPTION
        Companion to Test-GraphAppRolePermissions / Test-GraphPermissions
        (#812 B2 followup). The HTML report's Permissions panel and the evidence
        package both consume this file. The shape is forward-compatible -- new
        keys can be added without breaking older readers.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$OutputFolder,
        [Parameter(Mandatory)] [ValidateSet('Delegated', 'AppOnly')] [string]$AuthMode,
        [Parameter(Mandatory)] [string[]]$ActiveSections,
        [Parameter()] [object]$RequiredRoles,   # HashSet[string] or [string[]]
        [Parameter()] [object]$GrantedRoles,    # HashSet[string] or [string[]]
        [Parameter()] [object]$MissingByRole = @(),
        [Parameter()] [hashtable]$PerSection = @{},
        # Test-AssessmentAppDirectoryRoles result (app-only); $null when it did not run.
        [Parameter()] [object]$DirectoryRoles
    )

    $reqArr = @($RequiredRoles | Where-Object { $_ })
    $grtArr = @($GrantedRoles  | Where-Object { $_ })
    $missArr = @($MissingByRole | Where-Object { $_ })
    $directory = ConvertTo-DirectoryRoleRecord -DirectoryRoles $DirectoryRoles -AuthMode $AuthMode

    # Per-section view: which Graph permissions and Entra roles each section
    # needs, and which are missing. 'required'/'missing' stay Graph-only so
    # older report readers keep their meaning; 'ok' covers both.
    $sectionDeficits = [ordered]@{}
    foreach ($s in ($ActiveSections | Sort-Object -Unique)) {
        $required = @(if ($PerSection.ContainsKey($s)) { @($PerSection[$s]) } else { @() })
        $missing  = @($required | Where-Object { $missArr -icontains $_ })
        $sectionRoles = @($directory.roles | Where-Object { $_.sections -contains $s })
        $rolesMissing = @($sectionRoles | Where-Object { $_.assigned -eq $false } | ForEach-Object { $_.name })
        $sectionDeficits[$s] = [ordered]@{
            required = $required
            missing  = $missing
            roles    = [ordered]@{
                required = @($sectionRoles | ForEach-Object { $_.name })
                missing  = $rolesMissing
            }
            ok       = ($missing.Count -eq 0 -and $rolesMissing.Count -eq 0)
        }
    }

    # Issue #867: include assessment version in the provenance set.
    $assessmentVersion = ''
    try {
        $manifestPath = Join-Path -Path $PSScriptRoot -ChildPath '..\M365-Assess.psd1'
        if (Test-Path -Path $manifestPath) {
            $assessmentVersion = (Import-PowerShellDataFile -Path $manifestPath).ModuleVersion
        }
    }
    catch {
        Write-Verbose "Could not read M365-Assess.psd1 ModuleVersion: $($_.Exception.Message)"
    }

    $payload = [ordered]@{
        schemaVersion     = '1.0'
        assessmentVersion = $assessmentVersion
        authMode          = $AuthMode
        generatedAtUtc    = (Get-Date).ToUniversalTime().ToString('o')
        activeSections    = $ActiveSections
        required          = $reqArr
        granted           = $grtArr
        missing           = $missArr
        directoryRoles    = $directory
        sections          = $sectionDeficits
    }
    $path = Join-Path -Path $OutputFolder -ChildPath '_PermissionDeficits.json'
    $payload | ConvertTo-Json -Depth 8 | Set-Content -Path $path -Encoding UTF8
    Write-AssessmentLog -Level INFO -Message "Wrote permission deficit map: $path" -Section 'Setup'
}

function ConvertTo-DirectoryRoleRecord {
    <#
    .SYNOPSIS
        Shapes a Test-AssessmentAppDirectoryRoles result for _PermissionDeficits.json.
    .DESCRIPTION
        assigned is true, false, or null when the role could not be verified.
        A delegated run uses the signed-in account's roles, which are not read.
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param(
        [Parameter()] [object]$DirectoryRoles,
        [Parameter()] [string]$AuthMode
    )

    if ($DirectoryRoles) {
        $note = if ($DirectoryRoles.Checked) { '' } else { "The app's Entra role assignments could not be read." }
        return [ordered]@{
            checked = [bool]$DirectoryRoles.Checked
            note    = $note
            roles   = @(foreach ($r in @($DirectoryRoles.Roles)) {
                if (-not $r) { continue }
                [ordered]@{ name = [string]$r.Name; assigned = $r.Assigned; sections = @($r.Sections) }
            })
        }
    }
    $note = if ($AuthMode -eq 'Delegated') {
        "Delegated sign-in: the signed-in account's admin roles are not checked."
    }
    else { 'The Entra role check did not run.' }
    [ordered]@{ checked = $false; note = $note; roles = @() }
}

# Requirements outside Graph permissions and Entra roles that the tool cannot
# read at startup. The report lists them so a section's access is not implied
# by its Graph permissions alone.
$script:SectionAccessPrerequisites = @{
    PowerBI       = @{
        AppOnly   = "Fabric admin setting 'Service principals can use read-only admin APIs', with the app in the allowed security group"
        Delegated = 'Fabric administrator role on the signed-in account'
    }
    PowerPlatform = @{
        AppOnly   = 'App registered as a Power Platform management app (Grant-M365AssessPowerPlatformAccess)'
        Delegated = 'App-only credentials; the section reads the Power Platform admin API as the app'
    }
}

function Update-PermissionDeficitsAccess {
    <#
    .SYNOPSIS
        Adds service sign-in results and non-Graph requirements to _PermissionDeficits.json.
    .DESCRIPTION
        The deficit file is written when Graph first connects, before Exchange,
        Purview or Teams sign in. Called once collection ends, this records how
        each service sign-in went and the tenant-side requirements the tool
        cannot verify, per section, and recomputes each section's ok flag. When
        Graph never connected the file does not exist yet; it is created with
        unknown Graph totals so the report still shows the service results.
    .PARAMETER ServiceSignIns
        Service name to outcome: Connected, Failed, NotInstalled or NotLicensed.
    .PARAMETER DirectoryRoles
        The Test-AssessmentAppDirectoryRoles result, used when the file was not
        written with one (for example when Graph app-role validation failed).
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)] [string]$OutputFolder,
        [Parameter(Mandatory)] [string[]]$ActiveSections,
        [Parameter(Mandatory)] [hashtable]$SectionServiceMap,
        [Parameter()] [System.Collections.IDictionary]$ServiceSignIns = @{},
        [Parameter()] [ValidateSet('Delegated', 'AppOnly', 'Unknown')] [string]$AuthMode = 'Unknown',
        [Parameter()] [object]$DirectoryRoles
    )

    if (-not (Test-Path -Path $OutputFolder -PathType Container)) { return }
    $path = Join-Path -Path $OutputFolder -ChildPath '_PermissionDeficits.json'
    $payload = $null
    if (Test-Path -Path $path -PathType Leaf) {
        try { $payload = Get-Content -Path $path -Raw | ConvertFrom-Json -AsHashtable }
        catch { Write-AssessmentLog -Level WARN -Message "Could not read $path to add service access: $($_.Exception.Message)" -Section 'Setup' }
    }
    if (-not $payload) {
        $payload = [ordered]@{
            schemaVersion  = '1.0'
            authMode       = $AuthMode
            generatedAtUtc = (Get-Date).ToUniversalTime().ToString('o')
            activeSections = $ActiveSections
            required       = $null
            granted        = $null
            missing        = $null
            sections       = [ordered]@{}
        }
    }
    $mode = if ($payload['authMode'] -in @('Delegated', 'AppOnly')) { $payload['authMode'] } else { $AuthMode }
    if (-not $payload['directoryRoles']) {
        $payload['directoryRoles'] = ConvertTo-DirectoryRoleRecord -DirectoryRoles $DirectoryRoles -AuthMode $mode
    }

    $services = [ordered]@{}
    foreach ($s in ($ActiveSections | Sort-Object -Unique)) {
        $section = $payload['sections'][$s]
        if (-not $section) { $section = [ordered]@{ required = @(); missing = @(); ok = $true }; $payload['sections'][$s] = $section }

        $sectionServices = @(foreach ($svc in @($SectionServiceMap[$s])) {
            if (-not $svc) { continue }
            $status = if ($ServiceSignIns.Contains($svc)) { [string]$ServiceSignIns[$svc] } else { 'NotAttempted' }
            if (-not $services.Contains($svc)) { $services[$svc] = [ordered]@{ name = $svc; status = $status; sections = [System.Collections.Generic.List[string]]::new() } }
            $services[$svc].sections.Add($s)
            [ordered]@{ name = $svc; status = $status }
        })
        $section['services'] = $sectionServices

        $prereq = $script:SectionAccessPrerequisites[$s]
        $section['prerequisites'] = @(if ($prereq -and $mode -in @('Delegated', 'AppOnly')) { $prereq[$mode] })

        $graphMissing = @($section['missing'] | Where-Object { $_ }).Count
        $rolesMissing = @($section['roles'].missing | Where-Object { $_ }).Count
        $failed = @($sectionServices | Where-Object { $_.status -eq 'Failed' }).Count
        $section['ok'] = ($graphMissing -eq 0 -and $rolesMissing -eq 0 -and $failed -eq 0)
    }
    $payload['services'] = @($services.Values)

    if ($PSCmdlet.ShouldProcess($path, 'Record service access')) {
        $payload | ConvertTo-Json -Depth 8 | Set-Content -Path $path -Encoding UTF8
    }
}

function Test-GraphAppRolePermissions {
    <#
    .SYNOPSIS
        Validates app-only Graph permissions by querying the running SP's
        app-role assignments and comparing against per-section requirements.
    .DESCRIPTION
        Used by Test-GraphPermissions when app-only auth is detected. Reads
        $script:RequiredGraphPermissions from PermissionDefinitions.ps1
        (which has Sections annotations on every permission) and inverts to
        a per-section view; queries the SP's appRoleAssignments via Graph;
        resolves role IDs to permission names through the Microsoft Graph
        SP's appRoles collection; reports missing roles per active section.

        Failures to query (e.g., the app lacks Application.Read.All to
        introspect itself) produce an explicit "could not verify" warning,
        not silence. AC for B2 #773.
    .PARAMETER Context
        The Get-MgContext output for the current Graph connection.
    .PARAMETER ActiveSections
        Section names the user selected for this run.
    .PARAMETER OutputFolder
        Optional. When supplied, writes _PermissionDeficits.json into this folder
        with the structured deficit map so the HTML report's Permissions panel
        and the evidence package can surface it (#812 B2 followup).
    .PARAMETER DirectoryRoles
        Optional. The Test-AssessmentAppDirectoryRoles result, recorded in the
        deficit file next to the Graph app roles.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object]$Context,

        [Parameter(Mandatory)]
        [string[]]$ActiveSections,

        [Parameter()]
        [string]$OutputFolder,

        [Parameter()]
        [object]$DirectoryRoles
    )

    $clientId = $Context.ClientId
    if (-not $clientId) {
        Write-Host '    i App-only auth detected but no ClientId in context -- cannot validate app roles.' -ForegroundColor Yellow
        Write-AssessmentLog -Level WARN -Message 'App-role validation skipped: ClientId missing from Graph context' -Section 'Setup'
        return
    }

    # Build per-section app-role requirements from the shared definitions.
    $perSection = @{}
    foreach ($entry in $script:RequiredGraphPermissions) {
        $sections = $entry.Sections -split ',' | ForEach-Object { $_.Trim() }
        foreach ($s in $sections) {
            if (-not $perSection.ContainsKey($s)) {
                $perSection[$s] = [System.Collections.Generic.List[string]]::new()
            }
            $perSection[$s].Add($entry.Name)
        }
    }

    # Required permissions for the selected sections (deduplicated, case-insensitive).
    $requiredRoles = New-Object -TypeName System.Collections.Generic.HashSet[string] -ArgumentList @([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($s in $ActiveSections) {
        if ($perSection.ContainsKey($s)) {
            foreach ($p in $perSection[$s]) { [void]$requiredRoles.Add($p) }
        }
    }

    if ($requiredRoles.Count -eq 0) {
        Write-Host '    i App-only auth: no Graph app roles required for the selected sections.' -ForegroundColor DarkGray
        return
    }

    # Query the running SP's app-role assignments and resolve role IDs through
    # the Microsoft Graph SP's appRoles collection. Wrapped in try/catch so
    # the structured "could not verify" warning fires on any failure.
    try {
        $sp = Get-MgServicePrincipal -Filter "appId eq '$clientId'" -Top 1 -ErrorAction Stop
        if (-not $sp) {
            Write-Host "    ! App-only auth: could not locate service principal for ClientId '$clientId'." -ForegroundColor Yellow
            Write-AssessmentLog -Level WARN -Message 'App-role validation skipped: SP lookup returned no results' -Section 'Setup'
            return
        }

        $assignments = @(Get-MgServicePrincipalAppRoleAssignment -ServicePrincipalId $sp.Id -All -ErrorAction Stop)

        $graphSp = Get-MgServicePrincipal -Filter "appId eq '00000003-0000-0000-c000-000000000000'" -Top 1 -ErrorAction Stop
        if (-not $graphSp) {
            Write-Host '    ! App-only auth: Microsoft Graph SP not resolvable -- cannot map role IDs to names.' -ForegroundColor Yellow
            Write-AssessmentLog -Level WARN -Message 'App-role validation skipped: Microsoft Graph SP not found' -Section 'Setup'
            return
        }

        $roleById = @{}
        foreach ($r in $graphSp.AppRoles) {
            $roleById[[string]$r.Id] = $r.Value
        }

        $grantedRoles = New-Object -TypeName System.Collections.Generic.HashSet[string] -ArgumentList @([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($a in $assignments) {
            if ($a.ResourceId -eq $graphSp.Id) {
                $name = $roleById[[string]$a.AppRoleId]
                if ($name) { [void]$grantedRoles.Add($name) }
            }
        }

        $missing = @($requiredRoles | Where-Object { -not $grantedRoles.Contains($_) })

        if ($missing.Count -eq 0) {
            Write-Host "    $([char]0x2714) All $($requiredRoles.Count) required Graph app role(s) granted" -ForegroundColor Green
            Write-AssessmentLog -Level INFO -Message "Graph app-role validation passed ($($requiredRoles.Count) roles)" -Section 'Setup'
            if ($OutputFolder -and (Test-Path -Path $OutputFolder -PathType Container)) {
                Write-PermissionDeficitsFile -OutputFolder $OutputFolder -AuthMode 'AppOnly' `
                    -ActiveSections $ActiveSections -RequiredRoles $requiredRoles -GrantedRoles $grantedRoles `
                    -MissingByRole @() -PerSection $perSection -DirectoryRoles $DirectoryRoles
            }
            return
        }

        # Map missing roles back to affected sections.
        $affectedSections = @{}
        foreach ($role in $missing) {
            foreach ($s in $ActiveSections) {
                if (-not $perSection.ContainsKey($s)) { continue }
                if ($perSection[$s] | Where-Object { $_ -ieq $role }) {
                    if (-not $affectedSections.ContainsKey($s)) {
                        $affectedSections[$s] = [System.Collections.Generic.List[string]]::new()
                    }
                    $affectedSections[$s].Add($role)
                }
            }
        }

        Write-Host ''
        Write-Host "    $([char]0x26A0) $($missing.Count) Graph app role(s) not granted -- some checks may fail:" -ForegroundColor Yellow
        foreach ($s in $affectedSections.Keys | Sort-Object) {
            $list = ($affectedSections[$s] | Sort-Object) -join ', '
            Write-Host "      ${s}: $list" -ForegroundColor Yellow
        }
        Write-Host '    To fix: Entra ID > App registrations > [your app] > API permissions >' -ForegroundColor DarkGray
        Write-Host '      Add a permission > Microsoft Graph > Application permissions' -ForegroundColor DarkGray
        Write-Host "    Then click 'Grant admin consent for [tenant]' and re-run." -ForegroundColor DarkGray
        Write-Host ''

        Write-AssessmentLog -Level WARN -Message "Missing Graph app roles: $($missing -join ', ')" -Section 'Setup'

        if ($OutputFolder -and (Test-Path -Path $OutputFolder -PathType Container)) {
            Write-PermissionDeficitsFile -OutputFolder $OutputFolder -AuthMode 'AppOnly' `
                -ActiveSections $ActiveSections -RequiredRoles $requiredRoles -GrantedRoles $grantedRoles `
                -MissingByRole $missing -PerSection $perSection -DirectoryRoles $DirectoryRoles
        }
    }
    catch {
        # Structured "could not verify" warning per the AC -- never silent.
        Write-Host "    ! App-only auth: could not validate app roles -- $($_.Exception.Message)" -ForegroundColor Yellow
        Write-Host '    This usually means the app lacks Application.Read.All or Directory.Read.All' -ForegroundColor DarkGray
        Write-Host '    (needed to read its own service principal). Add either permission and re-run.' -ForegroundColor DarkGray
        Write-AssessmentLog -Level WARN -Message "App-role validation could not be performed: $($_.Exception.Message)" -Section 'Setup'
    }
}

function Test-AssessmentAppDirectoryRoles {
    <#
    .SYNOPSIS
        Warns when the app-only identity lacks the Entra read roles the assessment needs.
    .DESCRIPTION
        API permissions (consent) cover Microsoft Graph, but Exchange Online and
        Purview app-only sign-ins, and several Defender and admin reads, need an
        Entra directory role on the service principal. Consent cannot assign
        roles, so a freshly consented app passes the Graph permission check and
        then fails those sections. This reads the service principal's active
        role assignments and warns, per section, when Global Reader or Security
        Reader (or a role that includes them) is missing. It never stops the run:
        the assessment collects what it can (best effort).
    .PARAMETER Context
        The Get-MgContext output for the current app-only Graph connection.
    .PARAMETER ActiveSections
        Section names the user selected for this run.
    .OUTPUTS
        PSCustomObject with Checked, MissingRoles, AffectedSections and Roles (one
        entry per role a selected section needs: Name, Assigned, Sections). When the
        assignments cannot be read, Checked is $false and Assigned is $null. $null
        when the context has no ClientId.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [object]$Context,

        [Parameter(Mandatory)]
        [string[]]$ActiveSections
    )

    $clientId = [string]$Context.ClientId
    if (-not $clientId) { return $null }

    # Built-in role template IDs. A higher role satisfies the read role it contains.
    $globalAdmin    = '62e90394-69f5-4237-9190-012177145e10'
    $globalReader   = 'f2ef992c-3afb-46b9-b7cf-a126ee74c451'
    $securityAdmin  = '194ae4cb-b126-40b2-bd5b-6091b380977d'
    $securityReader = '5d6b6bb7-de71-4623-b4af-96380a352509'
    $roleNeeds = [ordered]@{
        'Global Reader'   = @{ SatisfiedBy = @($globalReader, $globalAdmin);                  Sections = @('Email', 'Security', 'Collaboration', 'Inventory', 'SOC2', 'Compromise') }
        'Security Reader' = @{ SatisfiedBy = @($securityReader, $securityAdmin, $globalAdmin); Sections = @('Security', 'SOC2', 'Compromise') }
    }

    try {
        $sp = Invoke-MgGraphRequest -Method GET -Uri "/v1.0/servicePrincipals(appId='$clientId')?`$select=id" -ErrorAction Stop
        $spId = [string]$sp['id']
        if (-not $spId) { throw "no service principal returned for the app" }

        $uri = "/v1.0/roleManagement/directory/roleAssignments?`$filter=principalId eq '$spId'&`$select=roleDefinitionId,directoryScopeId"
        $assigned = [System.Collections.Generic.List[string]]::new()
        while ($uri) {
            $page = Invoke-MgGraphRequest -Method GET -Uri $uri -ErrorAction Stop
            foreach ($a in @($page['value'])) {
                # Only tenant-wide assignments count; a role scoped to an admin unit does not cover the reads.
                if ($a -and ([string]$a['directoryScopeId'] -in @('/', ''))) { $assigned.Add(([string]$a['roleDefinitionId']).ToLower()) }
            }
            $uri = $page['@odata.nextLink']
        }
    }
    catch {
        Write-Host "    ! App-only auth: could not read this app's Entra role assignments -- $($_.Exception.Message)" -ForegroundColor Yellow
        Write-Host '    If Exchange, Purview or Defender sections fail, check the app has Global Reader and Security Reader.' -ForegroundColor DarkGray
        Write-AssessmentLog -Level WARN -Message "Entra role check for the assessment app could not be performed: $($_.Exception.Message)" -Section 'Setup'
        # The report's Permissions tab lists these roles as not verified.
        $unverified = foreach ($roleName in $roleNeeds.Keys) {
            $hit = @($ActiveSections | Where-Object { $roleNeeds[$roleName].Sections -contains $_ })
            if ($hit.Count) { [PSCustomObject]@{ Name = $roleName; Assigned = $null; Sections = $hit } }
        }
        return [PSCustomObject]@{
            Checked          = $false
            MissingRoles     = @()
            AffectedSections = @()
            Roles            = @($unverified)
        }
    }

    $missingRoles = [System.Collections.Generic.List[string]]::new()
    $affected = [ordered]@{}
    $roles = [System.Collections.Generic.List[object]]::new()
    foreach ($roleName in $roleNeeds.Keys) {
        $need = $roleNeeds[$roleName]
        $hit = @($ActiveSections | Where-Object { $need.Sections -contains $_ })
        if ($hit.Count -eq 0) { continue }
        $held = @($need.SatisfiedBy | Where-Object { $assigned -contains $_ }).Count -gt 0
        $roles.Add([PSCustomObject]@{ Name = $roleName; Assigned = $held; Sections = $hit })
        if ($held) { continue }
        $missingRoles.Add($roleName)
        foreach ($s in $hit) {
            if (-not $affected.Contains($s)) { $affected[$s] = [System.Collections.Generic.List[string]]::new() }
            $affected[$s].Add($roleName)
        }
    }

    if ($missingRoles.Count -eq 0) {
        Write-Host "    $([char]0x2714) Entra read roles assigned to the app (Global Reader, Security Reader)" -ForegroundColor Green
        Write-AssessmentLog -Level INFO -Message 'Assessment app holds the required Entra read roles' -Section 'Setup'
    }
    else {
        Write-Host ''
        Write-Host "    $([char]0x26A0) The app is missing Entra role(s): $($missingRoles -join ', ')" -ForegroundColor Yellow
        Write-Host '    The scan continues, but these sections will be partly or wholly not evaluated:' -ForegroundColor Yellow
        foreach ($s in $affected.Keys) {
            Write-Host "      ${s}: needs $(($affected[$s]) -join ', ')" -ForegroundColor Yellow
        }
        Write-Host '    To fix: Entra admin center > Roles & admins > [role] > Add assignments >' -ForegroundColor DarkGray
        Write-Host '      select the app, then re-run. Roles can take a few minutes to apply.' -ForegroundColor DarkGray
        Write-Host ''
        Write-AssessmentLog -Level WARN -Message "Assessment app is missing Entra role(s): $($missingRoles -join ', ') (affects $(@($affected.Keys) -join ', '))" -Section 'Setup'
    }

    [PSCustomObject]@{
        Checked          = $true
        MissingRoles     = @($missingRoles)
        AffectedSections = @($affected.Keys)
        Roles            = @($roles)
    }
}

function Test-GraphPermissions {
    <#
    .SYNOPSIS
        Validates Graph API scopes after connection.
    .DESCRIPTION
        Compares the scopes granted by Get-MgContext against the scopes
        required by the selected assessment sections (from sectionScopeMap).
        Warns about missing scopes before collectors run, so users know
        which sections may produce incomplete results.

        With app-only auth (certificate/managed identity), scopes are
        determined by app registration and Get-MgContext.Scopes may show
        '.default' only. In this case the check is skipped with an
        informational message.
    .PARAMETER RequiredScopes
        Array of Graph scope strings required for the selected sections.
    .PARAMETER SectionScopeMap
        Hashtable mapping section names to their required scope arrays.
    .PARAMETER ActiveSections
        Array of section names the user selected.
    .PARAMETER OutputFolder
        Optional. When supplied, writes _PermissionDeficits.json into this folder
        so the HTML report's Permissions panel and the evidence package can
        surface the deficit map (#812 B2 followup).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]]$RequiredScopes,

        [Parameter(Mandatory)]
        [hashtable]$SectionScopeMap,

        [Parameter(Mandatory)]
        [string[]]$ActiveSections,

        [Parameter()]
        [string]$OutputFolder
    )

    $context = Get-MgContext -ErrorAction SilentlyContinue
    if (-not $context) {
        Write-AssessmentLog -Level WARN -Message 'Graph context not available -- skipping scope validation' -Section 'Setup'
        return
    }

    $grantedScopes = @($context.Scopes)

    # App-only identities also need Entra read roles, which consent cannot grant.
    # Warn only; the run always continues as a best-effort scan.
    # The result also feeds the report's Permissions tab through the deficit file.
    $directoryRoles = $null
    if ("$($context.AuthType)" -eq 'AppOnly') {
        $directoryRoles = Test-AssessmentAppDirectoryRoles -Context $context -ActiveSections $ActiveSections
    }
    $script:assessmentDirectoryRoles = $directoryRoles

    # App-only auth: delegated scopes are empty / '.default' (B2 #773).
    # Hand off to the app-role validator instead of skipping silently.
    if ($grantedScopes.Count -eq 0 -or ($grantedScopes.Count -eq 1 -and $grantedScopes[0] -eq '.default')) {
        Write-Host '    i App-only auth detected -- validating Graph app role assignments instead of delegated scopes...' -ForegroundColor DarkGray
        Test-GraphAppRolePermissions -Context $context -ActiveSections $ActiveSections -OutputFolder $OutputFolder `
            -DirectoryRoles $directoryRoles
        return
    }

    # A certificate or secret token lists its app roles as scopes, so app-only
    # runs can reach this comparison too; label them by how they signed in.
    $deficitAuthMode = if ("$($context.AuthType)" -eq 'AppOnly') { 'AppOnly' } else { 'Delegated' }

    # Delegated-only scopes have no application permission, so an app-only token
    # can never hold them; the collectors record those checks as not evaluated.
    if ($deficitAuthMode -eq 'AppOnly') {
        $delegatedOnlyScopes = @('CopilotPolicySettings.Read')
        $RequiredScopes = @($RequiredScopes | Where-Object { $_ -notin $delegatedOnlyScopes })
    }

    # Compare required vs granted (case-insensitive)
    $grantedLower = $grantedScopes | ForEach-Object { $_.ToLower() }
    $missingScopes = @($RequiredScopes | Where-Object { $_.ToLower() -notin $grantedLower })

    if ($missingScopes.Count -eq 0) {
        Write-Host "    $([char]0x2714) All $($RequiredScopes.Count) required Graph scopes granted" -ForegroundColor Green
        Write-AssessmentLog -Level INFO -Message "Graph scope validation passed ($($RequiredScopes.Count) scopes)" -Section 'Setup'
        if ($OutputFolder -and (Test-Path -Path $OutputFolder -PathType Container)) {
            Write-PermissionDeficitsFile -OutputFolder $OutputFolder -AuthMode $deficitAuthMode `
                -ActiveSections $ActiveSections -RequiredRoles $RequiredScopes -GrantedRoles $grantedScopes `
                -MissingByRole @() -PerSection $SectionScopeMap -DirectoryRoles $directoryRoles
        }
        return
    }

    # Map missing scopes back to affected sections
    $affectedSections = @{}
    foreach ($scope in $missingScopes) {
        foreach ($section in $ActiveSections) {
            if (-not $SectionScopeMap.ContainsKey($section)) { continue }
            $sectionScopes = $SectionScopeMap[$section] | ForEach-Object { $_.ToLower() }
            if ($scope.ToLower() -in $sectionScopes) {
                if (-not $affectedSections.ContainsKey($section)) {
                    $affectedSections[$section] = [System.Collections.Generic.List[string]]::new()
                }
                $affectedSections[$section].Add($scope)
            }
        }
    }

    # Display warnings
    Write-Host ''
    Write-Host "    $([char]0x26A0) $($missingScopes.Count) Graph scope(s) not consented -- some checks may fail:" -ForegroundColor Yellow
    foreach ($section in $affectedSections.Keys | Sort-Object) {
        $scopeList = ($affectedSections[$section] | Sort-Object) -join ', '
        Write-Host "      ${section}: $scopeList" -ForegroundColor Yellow
    }
    if ($context.AuthType -eq 'AppOnly') {
        Write-Host "    To fix: add the missing permission(s) to your app registration, then grant admin consent." -ForegroundColor DarkGray
        Write-Host "    Entra ID > App registrations > [your app] > API permissions >" -ForegroundColor DarkGray
        Write-Host "      Add a permission > Microsoft Graph > Application permissions" -ForegroundColor DarkGray
        Write-Host "    Then click 'Grant admin consent for [tenant]' and re-run." -ForegroundColor DarkGray
    }
    else {
        $scopeArg = ($missingScopes | Sort-Object) -join ','
        Write-Host "    To fix: close this session and re-run the assessment. When the browser opens," -ForegroundColor DarkGray
        Write-Host "    sign in as a Global Admin and click 'Accept' to grant the missing permission(s)." -ForegroundColor DarkGray
        Write-Host "    If consent was already granted by an admin, run in a new PowerShell session:" -ForegroundColor DarkGray
        Write-Host "      Disconnect-MgGraph; Connect-MgGraph -Scopes '$scopeArg'" -ForegroundColor Cyan
    }
    Write-Host ''

    Write-AssessmentLog -Level WARN -Message "Missing Graph scopes: $($missingScopes -join ', ')" -Section 'Setup'

    if ($OutputFolder -and (Test-Path -Path $OutputFolder -PathType Container)) {
        Write-PermissionDeficitsFile -OutputFolder $OutputFolder -AuthMode $deficitAuthMode `
            -ActiveSections $ActiveSections -RequiredRoles $RequiredScopes -GrantedRoles $grantedScopes `
            -MissingByRole $missingScopes -PerSection $SectionScopeMap -DirectoryRoles $directoryRoles
    }
}
