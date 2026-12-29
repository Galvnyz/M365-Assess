# The assessment checks access without changing it. Setup, the app manifest and
# this preflight all use the same resource IDs and directory role templates.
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
        [Parameter()] [object]$Unverified = @(),
        [Parameter()] [object[]]$ServicePermissions = @(),
        [Parameter()] [hashtable]$PerSection = @{},
        # Test-AssessmentAppDirectoryRoles result (app-only); $null when it did not run.
        [Parameter()] [object]$DirectoryRoles
    )

    $reqArr = @($RequiredRoles | Where-Object { $_ })
    $grtArr = @($GrantedRoles  | Where-Object { $_ })
    $missArr = @($MissingByRole | Where-Object { $_ })
    $unknownArr = @($Unverified | Where-Object { $_ })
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
        $unknown = @($required | Where-Object { $_ -in $unknownArr })
        $rolesUnknown = @($sectionRoles | Where-Object { $null -eq $_.assigned } | ForEach-Object { $_.name })
        $serviceGrants = @($ServicePermissions | Where-Object { $s -in $_.sections })
        $sectionDeficits[$s] = [ordered]@{
            required = $required
            missing  = $missing
            unverified = $unknown
            servicePermissions = $serviceGrants
            roles    = [ordered]@{
                required = @($sectionRoles | ForEach-Object { $_.name })
                missing  = $rolesMissing
                unverified = $rolesUnknown
            }
            ok       = -not ($missing.Count -or $unknown.Count -or $rolesMissing.Count -or $rolesUnknown.Count -or
                @($serviceGrants | Where-Object { $_.status -ne 'Granted' }).Count)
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
        unverified        = $unknownArr
        servicePermissions = $ServicePermissions
        directoryRoles    = $directory
        sections          = $sectionDeficits
    }
    $path = Join-Path -Path $OutputFolder -ChildPath '_PermissionDeficits.json'
    $payload | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $path -Encoding UTF8 -ErrorAction Stop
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
        AppOnly   = "Fabric admin setting 'Service principals can access read-only admin APIs', for a security group that holds the app (Grant-M365AssessFabricAccess)"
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
        [Parameter()] [System.Collections.IDictionary]$WorkloadAccess = @{},
        [switch]$SkipPurview,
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
        if (-not $section) {
            # No Graph file was written, so the permissions could not be checked.
            $section = [ordered]@{ required = $null; missing = $null; ok = $false }
            $payload['sections'][$s] = $section
        }

        $sectionServices = @(foreach ($svc in @($SectionServiceMap[$s])) {
            if (-not $svc -or ($SkipPurview -and $svc -eq 'Purview')) { continue }
            $status = if ($ServiceSignIns.Contains($svc)) { [string]$ServiceSignIns[$svc] } else { 'NotAttempted' }
            if (-not $services.Contains($svc)) { $services[$svc] = [ordered]@{ name = $svc; status = $status; sections = [System.Collections.Generic.List[string]]::new() } }
            $services[$svc].sections.Add($s)
            $record = [ordered]@{ name = $svc; status = $status }
            $access = $WorkloadAccess[$svc]
            if ($access -and $s -in $access.sections) {
                $absent = @($access.bySection[$s] | Where-Object { $_ })
                $commandStatus = if ($access.status -eq 'Unverified') { 'Unverified' }
                    elseif ($absent.Count) { 'Missing' } else { 'Available' }
                $record.commands = [ordered]@{ status = $commandStatus; missing = $absent }
                $services[$svc].commands = [ordered]@{ status = $access.status; missing = @($access.missing) }
            }
            $record
        })
        $section['services'] = $sectionServices

        $prereq = $script:SectionAccessPrerequisites[$s]
        $section['prerequisites'] = @(if ($prereq -and $mode -in @('Delegated', 'AppOnly')) { $prereq[$mode] })

        # Sign-ins supplement the initial permission checks. A later successful
        # connection cannot clear missing or unverified permissions.
        $failed = @($sectionServices | Where-Object {
            $_.status -in 'Failed', 'NotInstalled', 'NotAttempted' -or
            ($_.commands -and $_.commands.status -ne 'Available')
        })
        $section['ok'] = ($section['ok'] -eq $true -and -not $failed.Count)
    }
    $payload['services'] = @($services.Values)

    if ($PSCmdlet.ShouldProcess($path, 'Record service access')) {
        $payload | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $path -Encoding UTF8 -ErrorAction Stop
    }
}

function Test-AssessmentAppDirectoryRoles {
    <#
    .SYNOPSIS
        Checks active, tenant-wide assignments against the selected reader baseline.
        Custom RBAC can also provide access. Connection checks verify command availability.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)] [object]$Context,
        [Parameter(Mandatory)] [string[]]$ActiveSections
    )

    $needs = @(
        foreach ($role in ($script:RequiredComplianceRoles | Sort-Object { $_.DisplayName })) {
            if (-not $role.ContainsKey('AlsoSatisfiedBy')) { continue }
            $sections = @($ActiveSections | Where-Object { $_ -in ($role.Sections -split ', *') })
            if ($sections.Count) {
                [PSCustomObject]@{
                    Name = $role.DisplayName
                    Sections = $sections
                    Assigned = $null
                    SatisfiedBy = @($role.TemplateId) + $role.AlsoSatisfiedBy
                    Status = 'Unverified'
                }
            }
        }
    )
    $checked = $needs.Count -eq 0
    if ($needs.Count) {
        try {
            $clientId = [string]$Context.ClientId
            if (-not $clientId) { throw 'ClientId missing from Graph context.' }
            $sp = Invoke-MgGraphRequest -Method GET -Uri "/v1.0/servicePrincipals(appId='$clientId')?`$select=id" -ErrorAction Stop
            if (-not $sp -or -not $sp['id']) { throw 'Service principal not found.' }
            $assigned = @(Get-AssessmentTenantRoleId -PrincipalId $sp['id'])
            foreach ($need in $needs) {
                $matched = @($need.SatisfiedBy | Where-Object { $_ -in $assigned })
                $need.Assigned = [bool]$matched.Count
                $need.Status = if ($matched.Count) { 'Granted' } else { 'Missing' }
            }
            $checked = $true
        }
        catch {
            $message = "Entra role check could not be performed: $($_.Exception.Message) Check RoleManagement.Read.Directory and access to the enterprise application."
            Write-Host "    ! $message" -ForegroundColor Yellow
            Write-AssessmentLog -Level WARN -Message $message -Section 'Setup'
        }
    }
    $missing = @($needs | Where-Object Status -eq 'Missing')
    $affected = @($missing | ForEach-Object { $_.Sections } | Sort-Object -Unique)
    if ($missing.Count) {
        $names = ($missing | ForEach-Object { $_.Name }) -join ', '
        $message = "Assessment app is missing Entra role(s): $names (affects $($affected -join ', '))."
        Write-Host "    ! $message" -ForegroundColor Yellow
        Write-Host '      Assign the reader roles to the enterprise application at tenant scope. API consent alone cannot assign them.' -ForegroundColor Yellow
        Write-Host '      If using custom access, verify the required commands in the app session.' -ForegroundColor Yellow
        Write-AssessmentLog -Level WARN -Message $message -Section 'Setup'
    }
    elseif ($checked -and $needs.Count) {
        $message = "Assessment app holds the required Entra read roles for this run: $($needs.Name -join ', ')."
        Write-Host "    $message" -ForegroundColor Green
        Write-AssessmentLog -Level INFO -Message $message -Section 'Setup'
    }
    [PSCustomObject]@{
        Checked = $checked
        MissingRoles = @($missing | ForEach-Object { $_.Name })
        AffectedSections = $affected
        Roles = $needs
    }
}

function Test-GraphAppRolePermissions {
    <#
    .SYNOPSIS
        Verifies Graph, Exchange and Purview grants and the Entra reader baseline.
    .DESCRIPTION
        The current token can establish Graph permissions only. With .default
        resolve those permissions from assignments too. Never infer one service's
        consent from another service or treat a failed query as an empty grant list.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [object]$Context,
        [Parameter(Mandatory)] [string[]]$ActiveSections,
        [string]$OutputFolder,
        [hashtable]$SectionScopeMap,
        [string[]]$RequiredScopes,
        [switch]$SkipPurview,
        [System.Collections.IList]$IssueList
    )

    # Prefer the effective scope map, which includes optional SharePoint reads.
    $perSection = @{}
    foreach ($section in $ActiveSections) {
        $perSection[$section] = @(
            if ($null -ne $SectionScopeMap) {
                $SectionScopeMap[$section] | Where-Object { $_ -and $_ -ne 'CopilotPolicySettings.Read' }
            }
            else {
                foreach ($entry in $script:RequiredGraphPermissions) {
                    if ($section -in ($entry.Sections -split ', *')) { $entry.Name }
                }
            }
        )
    }
    $graphRequired = @(@($RequiredScopes) + @($perSection.Values | ForEach-Object { $_ }) |
        Where-Object { $_ -and $_ -ne 'CopilotPolicySettings.Read' } | Sort-Object -Unique)
    $services = @(
        foreach ($grant in (Get-RequiredServicePermission -Government:($Context.Environment -in 'USGov', 'USGovDoD') -SkipPurview:$SkipPurview)) {
            $sections = @($ActiveSections | Where-Object { $_ -in ($grant.Sections -split ', *') })
            if ($sections.Count) {
                [PSCustomObject]@{
                    Name = "$($grant.Resource) / $($grant.Name)"
                    Sections = $sections
                    Grant = $grant
                    Status = 'Unverified'
                }
            }
        }
    )

    $graphGranted = @($Context.Scopes | Where-Object { $_ -and $_ -notmatch '(^|/)\.default$' })
    $fromToken = $graphGranted.Count -gt 0
    $graphChecked = $fromToken -or $graphRequired.Count -eq 0
    if (-not $graphChecked -or $services.Count) {
        $assignmentError = $null
        try {
            if (-not $Context.ClientId) { throw 'ClientId missing from Graph context.' }
            $sp = Get-MgServicePrincipal -Filter "appId eq '$($Context.ClientId)'" -Top 1 -ErrorAction Stop
            if (-not $sp -or -not $sp.Id) { throw 'Service principal not found.' }
            $assignments = @(Get-MgServicePrincipalAppRoleAssignment -ServicePrincipalId $sp.Id -All -ErrorAction Stop)
        }
        catch {
            $assignmentError = $_.Exception.Message
            $message = "App-role validation could not be performed: $assignmentError Check Application.Read.All or Directory.Read.All."
            Write-Host "    ! $message" -ForegroundColor Yellow
            Write-AssessmentLog -Level WARN -Message $message -Section 'Setup'
        }

        if (-not $assignmentError -and -not $graphChecked) {
            try {
                $api = Get-MgServicePrincipal -Filter "appId eq '00000003-0000-0000-c000-000000000000'" -Property Id,AppRoles -Top 1 -ErrorAction Stop
                if (-not $api -or -not $api.Id -or -not $api.AppRoles) { throw 'Microsoft Graph app role catalog not found.' }
                $roleById = @{}
                foreach ($role in $api.AppRoles) {
                    if ($role.IsEnabled -ne $false) { $roleById[[string]$role.Id] = $role.Value }
                }
                $graphGranted = @(
                    foreach ($a in $assignments) {
                        if ($a.ResourceId -eq $api.Id -and $roleById[[string]$a.AppRoleId]) { $roleById[[string]$a.AppRoleId] }
                    }
                )
                $graphChecked = $true
            }
            catch {
                $message = "Graph app-role validation could not be performed: $($_.Exception.Message)"
                Write-Host "    ! $message" -ForegroundColor Yellow
                Write-AssessmentLog -Level WARN -Message $message -Section 'Setup'
            }
        }
        foreach ($check in $services) {
            $grant = $check.Grant
            $detail = $grant.Reason
            if (-not $assignmentError) {
                try {
                    $api = Get-MgServicePrincipal -Filter "appId eq '$($grant.AppId)'" -Property Id,AppRoles -Top 1 -ErrorAction Stop
                    if (-not $api -or -not $api.Id) { throw 'Resource service principal not found.' }
                    $role = $api.AppRoles | Where-Object {
                        $_.Id -eq $grant.RoleId -and $_.Value -eq $grant.Name -and $_.IsEnabled -and $_.AllowedMemberTypes -contains 'Application'
                    }
                    if (-not $role) { throw 'Enabled application role not found on this resource.' }
                    $match = @($assignments | Where-Object { $_.ResourceId -eq $api.Id -and $_.AppRoleId -eq $grant.RoleId })
                    $check.Status = if ($match.Count) { 'Granted' } else { 'Missing' }
                }
                catch { $detail += " $($_.Exception.Message)" }
            }
            $message = "$($check.Status) - $($check.Name) [$($check.Sections -join ', ')]. $detail"
            if ($check.Status -eq 'Granted') {
                Write-Host "    $message" -ForegroundColor Green
                Write-AssessmentLog -Level INFO -Message $message -Section 'Setup'
            }
            else {
                Write-Host "    ! $message" -ForegroundColor Yellow
                Write-AssessmentLog -Level WARN -Message $message -Section 'Setup'
            }
        }
    }

    # Group.Read.All already covers the optional group membership read.
    if ('Group.Read.All' -in $graphGranted -and 'GroupMember.Read.All' -in $graphRequired) {
        $graphRequired = @($graphRequired -replace '^GroupMember\.Read\.All$', 'Group.Read.All' | Sort-Object -Unique)
        foreach ($section in $ActiveSections) {
            $perSection[$section] = @($perSection[$section] -replace '^GroupMember\.Read\.All$', 'Group.Read.All' | Sort-Object -Unique)
        }
    }
    $missing = @()
    $unverified = @()
    if ($graphChecked) {
        $missing = @($graphRequired | Where-Object { $_ -notin $graphGranted })
        if ($missing.Count) {
            Write-AssessmentLog -Level WARN -Message "Missing Graph app roles: $($missing -join ', ')" -Section 'Setup'
            Write-Host "    ! Missing Microsoft Graph application permissions: $($missing -join ', ')" -ForegroundColor Yellow
        }
        else {
            $method = if ($fromToken) { 'scope' } else { 'app-role' }
            Write-AssessmentLog -Level INFO -Message "Graph $method validation passed ($($graphRequired.Count) required)" -Section 'Setup'
            Write-Host "    Microsoft Graph: $($graphRequired.Count) required application permissions verified." -ForegroundColor Green
        }
    }
    else { $unverified = $graphRequired }

    $directory = Test-AssessmentAppDirectoryRoles -Context $Context -ActiveSections $ActiveSections
    $script:assessmentDirectoryRoles = $directory
    # Retain the Graph-only schema from earlier reports. Combined labels are
    # for the console and issue log only.
    $serviceGrants = @(
        foreach ($item in $services) {
            [ordered]@{
                service = $item.Grant.Service; resource = $item.Grant.Resource
                permission = $item.Grant.Name; status = $item.Status; sections = $item.Sections
            }
        }
    )
    if ($OutputFolder -and (Test-Path -LiteralPath $OutputFolder -PathType Container)) {
        Write-PermissionDeficitsFile -OutputFolder $OutputFolder -AuthMode AppOnly -ActiveSections $ActiveSections `
            -RequiredRoles $graphRequired -GrantedRoles $graphGranted -MissingByRole $missing -Unverified $unverified `
            -PerSection $perSection -DirectoryRoles $directory -ServicePermissions $serviceGrants
    }
    foreach ($check in @($services) + @($directory.Roles)) {
        if ($check.Status -eq 'Granted') { continue }
        $name = if ($check.PSObject.Properties['Grant']) { $check.Name } else { "Entra / $($check.Name)" }
        foreach ($section in $check.Sections) { $perSection[$section] += $name }
        if ($check.Status -eq 'Missing') { $missing += $name }
        else { $unverified += $name }
    }

    if ($missing.Count -or $unverified.Count) {
        $action = 'Check the setup log for failed lookups before changing access.'
        if ($missing.Count -and ($Context.AuthType -eq 'ManagedIdentity' -or $Context.TokenCredentialType -eq 'ManagedIdentity')) {
            $action = 'Ask the tenant administrator to check the listed permissions on the managed identity, then reconnect.'
        }
        elseif ($missing.Count) {
            $action = 'Ask a tenant administrator to rerun Grant-M365AssessConsent for this ClientId with -AdminUpn and -LeastPrivilege. Add -MultiTenantApp for an assessor-hosted app. Reconnect after grants propagate.'
        }
        if ($null -ne $IssueList) {
            $details = @(
                if ($missing.Count) { "Missing: $($missing -join ', ')" }
                if ($unverified.Count) { "Unverified: $($unverified -join ', ')" }
            )
            [void]$IssueList.Add([PSCustomObject]@{
                Severity = 'WARNING'; Section = 'Setup'; Collector = 'Permission preflight'
                Description = "$($missing.Count) missing, $($unverified.Count) unverified"
                ErrorMessage = $details -join '. '; Action = $action
            })
        }
        $message = "Permission preflight: $($missing.Count) missing, $($unverified.Count) unverified. Affected sections may return incomplete results."
        Write-Host "    ! $message" -ForegroundColor Yellow
        Write-AssessmentLog -Level WARN -Message $message -Section 'Setup'
        foreach ($section in $ActiveSections) {
            foreach ($state in 'Missing', 'Unverified') {
                $items = if ($state -eq 'Missing') { $missing } else { $unverified }
                $gaps = @($perSection[$section] | Where-Object { $_ -in $items })
                if (-not $gaps.Count) { continue }
                $message = "$section - $state - $($gaps -join ', ')"
                Write-Host "      $message" -ForegroundColor Yellow
                Write-AssessmentLog -Level WARN -Message $message -Section 'Setup'
            }
        }
        Write-Host "    $action" -ForegroundColor Yellow
        Write-AssessmentLog -Level WARN -Message $action -Section 'Setup'
    }
    else {
        $message = 'Permission preflight passed for the selected API grants and Entra roles. Workload commands are checked on connection.'
        Write-Host "    $message" -ForegroundColor Green
        Write-AssessmentLog -Level INFO -Message $message -Section 'Setup'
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

        For app-only auth, check Graph, service-specific grants and the
        Entra reader baseline together, even when the token lists Graph scopes.
    .PARAMETER SkipPurview
        Omit the Security & Compliance PowerShell grant for runs without Purview.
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
        [AllowEmptyCollection()] [AllowNull()] [string[]]$RequiredScopes,

        [Parameter(Mandatory)]
        [hashtable]$SectionScopeMap,

        [Parameter(Mandatory)]
        [string[]]$ActiveSections,

        [Parameter()]
        [string]$OutputFolder,
        [switch]$SkipPurview,
        [System.Collections.IList]$IssueList
    )

    $context = Get-MgContext -ErrorAction SilentlyContinue
    if (-not $context) {
        $message = 'Graph context not available. Permissions could not be verified. Reconnect and run preflight again.'
        Write-Host "    ! $message" -ForegroundColor Yellow
        Write-AssessmentLog -Level WARN -Message $message -Section 'Setup'
        if ($null -ne $IssueList) {
            [void]$IssueList.Add([PSCustomObject]@{
                Severity = 'WARNING'; Section = 'Setup'; Collector = 'Permission preflight'
                Description = 'Permissions could not be verified'
                ErrorMessage = 'Graph context unavailable'; Action = 'Reconnect to Graph and rerun.'
            })
        }
        return
    }

    # Graph also resolves the tenant for Exchange and Purview. Include this
    # connection requirement on runs where no section requested it directly.
    if ('Organization.Read.All' -in $RequiredScopes) {
        $SectionScopeMap = $SectionScopeMap.Clone()
        foreach ($section in $ActiveSections) {
            if (($section -eq 'Email' -or $SectionScopeMap[$section].Count) -and
                'Organization.Read.All' -notin $SectionScopeMap[$section]) {
                $SectionScopeMap[$section] = @($SectionScopeMap[$section] | Where-Object { $_ }) + 'Organization.Read.All'
            }
        }
    }
    $grantedScopes = @($context.Scopes | Where-Object { $_ })
    $fallback = $grantedScopes.Count -eq 0 -or ($grantedScopes.Count -eq 1 -and $grantedScopes[0] -match '(^|/)\.default$')
    $isManagedIdentity = $context.AuthType -eq 'ManagedIdentity' -or $context.TokenCredentialType -eq 'ManagedIdentity'
    if ($isManagedIdentity -or $context.AuthType -eq 'AppOnly' -or ($fallback -and $context.AuthType -ne 'Delegated')) {
        # Purview cannot sign in with the managed identity. Its application
        # grant would not establish access for a separate interactive login.
        Test-GraphAppRolePermissions -Context $context -ActiveSections $ActiveSections -OutputFolder $OutputFolder `
            -SectionScopeMap $SectionScopeMap -RequiredScopes $RequiredScopes -SkipPurview:($SkipPurview -or $isManagedIdentity) -IssueList $IssueList
        return
    }

    $RequiredScopes = @($RequiredScopes | Where-Object { $_ })
    # Compare required vs granted (case-insensitive)
    $grantedLower = $grantedScopes | ForEach-Object { $_.ToLower() }
    $missingScopes = @($RequiredScopes | Where-Object { $_.ToLower() -notin $grantedLower })

    if ($missingScopes.Count -eq 0) {
        Write-Host "    $([char]0x2714) All $($RequiredScopes.Count) required Graph scopes granted" -ForegroundColor Green
        Write-AssessmentLog -Level INFO -Message "Graph scope validation passed ($($RequiredScopes.Count) scopes)" -Section 'Setup'
        if ($OutputFolder -and (Test-Path -Path $OutputFolder -PathType Container)) {
            Write-PermissionDeficitsFile -OutputFolder $OutputFolder -AuthMode Delegated `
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
    if ($null -ne $IssueList) {
        [void]$IssueList.Add([PSCustomObject]@{
            Severity = 'WARNING'; Section = 'Setup'; Collector = 'Permission preflight'
            Description = "$($missingScopes.Count) delegated Graph scopes missing"
            ErrorMessage = $missingScopes -join ', '; Action = 'Review delegated consent and sign in again.'
        })
    }
    $scopeArg = ($missingScopes | Sort-Object) -join "', '"

    Write-Host '    Ask an administrator to consent to the missing delegated scopes, then sign in again.' -ForegroundColor Yellow
    Write-Host "      Connect-MgGraph -Scopes '$scopeArg'" -ForegroundColor Cyan
    Write-Host ''

    Write-AssessmentLog -Level WARN -Message "Missing Graph scopes: $($missingScopes -join ', ')" -Section 'Setup'

    if ($OutputFolder -and (Test-Path -Path $OutputFolder -PathType Container)) {
        Write-PermissionDeficitsFile -OutputFolder $OutputFolder -AuthMode Delegated `
            -ActiveSections $ActiveSections -RequiredRoles $RequiredScopes -GrantedRoles $grantedScopes `
            -MissingByRole $missingScopes -PerSection $SectionScopeMap
    }
}
