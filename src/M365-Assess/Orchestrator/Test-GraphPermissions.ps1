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
        [Parameter()] [hashtable]$PerSection = @{}
    )

    $reqArr = @($RequiredRoles | Where-Object { $_ })
    $grtArr = @($GrantedRoles  | Where-Object { $_ })
    $missArr = @($MissingByRole | Where-Object { $_ })

    # Per-section view: which roles each section needs, and which are missing.
    $sectionDeficits = [ordered]@{}
    foreach ($s in ($ActiveSections | Sort-Object -Unique)) {
        $required = @(if ($PerSection.ContainsKey($s)) { @($PerSection[$s]) } else { @() })
        $missing  = @($required | Where-Object { $missArr -icontains $_ })
        $sectionDeficits[$s] = [ordered]@{
            required = $required
            missing  = $missing
            ok       = ($missing.Count -eq 0)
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
        sections          = $sectionDeficits
    }
    $path = Join-Path -Path $OutputFolder -ChildPath '_PermissionDeficits.json'
    $payload | ConvertTo-Json -Depth 6 | Set-Content -Path $path -Encoding UTF8
    Write-AssessmentLog -Level INFO -Message "Wrote permission deficit map: $path" -Section 'Setup'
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
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object]$Context,

        [Parameter(Mandatory)]
        [string[]]$ActiveSections,

        [Parameter()]
        [string]$OutputFolder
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
                    -MissingByRole @() -PerSection $perSection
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
                -MissingByRole $missing -PerSection $perSection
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
        PSCustomObject with Checked, MissingRoles and AffectedSections, or $null
        when the check could not run.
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
        return $null
    }

    $missingRoles = [System.Collections.Generic.List[string]]::new()
    $affected = [ordered]@{}
    foreach ($roleName in $roleNeeds.Keys) {
        $need = $roleNeeds[$roleName]
        if (@($need.SatisfiedBy | Where-Object { $assigned -contains $_ }).Count -gt 0) { continue }
        $hit = @($ActiveSections | Where-Object { $need.Sections -contains $_ })
        if ($hit.Count -eq 0) { continue }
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
    if ("$($context.AuthType)" -eq 'AppOnly') {
        $null = Test-AssessmentAppDirectoryRoles -Context $context -ActiveSections $ActiveSections
    }

    # App-only auth: delegated scopes are empty / '.default' (B2 #773).
    # Hand off to the app-role validator instead of skipping silently.
    if ($grantedScopes.Count -eq 0 -or ($grantedScopes.Count -eq 1 -and $grantedScopes[0] -eq '.default')) {
        Write-Host '    i App-only auth detected -- validating Graph app role assignments instead of delegated scopes...' -ForegroundColor DarkGray
        Test-GraphAppRolePermissions -Context $context -ActiveSections $ActiveSections -OutputFolder $OutputFolder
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
                -MissingByRole @() -PerSection $SectionScopeMap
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
            -MissingByRole $missingScopes -PerSection $SectionScopeMap
    }
}
