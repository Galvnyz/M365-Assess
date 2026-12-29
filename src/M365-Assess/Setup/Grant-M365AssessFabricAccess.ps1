# The one tenant setting this file changes, as the Fabric admin API names it.
$script:fabricReadSetting = 'AllowServicePrincipalsUseReadAdminAPIs'
$script:fabricReadTitle = 'Service principals can access read-only admin APIs'
$script:fabricSettingsUri = 'https://api.fabric.microsoft.com/v1/admin/tenantsettings'

function Get-FabricAdminToken {
    # Signs in to Power BI in a process of its own: its module and the Graph module ship
    # different sign-in libraries that cannot share one. Fabric accepts the same token.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$TenantId)
    if (-not $IsWindows) {
        throw "Power BI sign-in needs a browser window that its module opens only on Windows. Run this command on Windows, or turn on '$script:fabricReadTitle' for a security group in the Fabric portal (Tenant settings > Admin API settings)."
    }
    $signIn = {
        param($Connect, $Tenant)
        $ErrorActionPreference = 'Stop'
        & $Connect -Service PowerBI -TenantId $Tenant | Out-Null
        (Get-PowerBIAccessToken)['Authorization']
    }
    $connect = Join-Path -Path $PSScriptRoot -ChildPath '../Common/Connect-Service.ps1'
    $answer = @(& pwsh -NoProfile -Command $signIn -args $connect, $TenantId)
    $token = @($answer | Where-Object { "$_" -like 'Bearer *' }) | Select-Object -Last 1
    if (-not $token) { throw 'The sign-in to Power BI did not finish. Check that the MicrosoftPowerBIMgmt module is installed and that you signed in as a Fabric administrator.' }
    "$token"
}

function Get-TokenTenantId {
    # The tenant a token was issued for. It is not a security check, only a comparison of
    # two sign-ins, so the signature is not verified.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Token)
    $part = @($Token -replace '^Bearer\s+' -split '\.')[1]
    if (-not $part) { return '' }
    $text = $part.Replace('-', '+').Replace('_', '/')
    $text += '=' * ((4 - $text.Length % 4) % 4)
    try { [string]([System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($text)) | ConvertFrom-Json).tid } catch { '' }
}

function Invoke-FabricAdminRequest {
    # One call to the tenant settings API. A refusal says which role is missing.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Token,
        [Parameter(Mandatory)][string]$Uri,
        [ValidateSet('GET', 'POST')][string]$Method = 'GET',
        [System.Collections.IDictionary]$Body
    )
    $request = @{ Uri = $Uri; Method = $Method; Headers = @{ Authorization = $Token }; ContentType = 'application/json'; ErrorAction = 'Stop' }
    if ($Body) { $request.Body = $Body | ConvertTo-Json -Depth 5 }
    try { Invoke-RestMethod @request }
    catch {
        if ("$($_.Exception.Message) $($_.ErrorDetails.Message)" -match '\b40[13]\b|Forbidden|Unauthorized|InsufficientPrivileges') {
            throw "Fabric refused the request. Sign in with an account that has the Fabric Administrator role. ($($_.Exception.Message))"
        }
        throw
    }
}

function Get-FabricReadSetting {
    # The read-only admin API setting as Fabric has it now.
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][string]$Token)
    $uri = $script:fabricSettingsUri
    for ($page = 0; $uri -and $page -lt 20; $page++) {
        $answer = Invoke-FabricAdminRequest -Token $Token -Uri $uri
        $found = @($answer.value | Where-Object { $_.settingName -eq $script:fabricReadSetting }) | Select-Object -First 1
        if ($found) { return $found }
        $next = if ($answer.PSObject.Properties['continuationToken']) { $answer.continuationToken }
        $uri = if ($next) { "$script:fabricSettingsUri`?continuationToken=$([uri]::EscapeDataString([string]$next))" }
    }
    throw "Fabric did not list the setting '$script:fabricReadTitle'. Turn it on in the Fabric portal instead: Tenant settings > Admin API settings."
}

function Get-FabricSettingGroup {
    # Groups on the setting. Nothing when the property is absent.
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param([Parameter(Mandatory)][PSCustomObject]$Setting, [string]$List = 'enabledSecurityGroups')
    if ($Setting.PSObject.Properties[$List]) { @($Setting.$List | Where-Object { $_ -and $_.graphId }) }
}

function ConvertTo-FabricSettingBody {
    # The whole setting as it has to be after the change. The API replaces the group list,
    # so everything that is not meant to change goes back as it was.
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param(
        [Parameter(Mandatory)][PSCustomObject]$Setting,
        [Parameter(Mandatory)][bool]$Enabled,
        [AllowEmptyCollection()][object[]]$Group = @()
    )
    $list = { param($items) @($items | ForEach-Object { [ordered]@{ graphId = $_.graphId; name = $_.name } }) }
    $body = [ordered]@{ enabled = $Enabled }
    if ($Group.Count) { $body.enabledSecurityGroups = @(& $list $Group) }
    $excluded = @(Get-FabricSettingGroup -Setting $Setting -List 'excludedSecurityGroups')
    if ($excluded.Count) { $body.excludedSecurityGroups = @(& $list $excluded) }
    foreach ($name in 'delegateToCapacity', 'delegateToDomain', 'delegateToWorkspace', 'properties') {
        if ($Setting.PSObject.Properties[$name] -and $null -ne $Setting.$name) { $body[$name] = $Setting.$name }
    }
    $body
}

function Grant-M365AssessFabricAccess {
    <#
    .SYNOPSIS
        SETUP CMDLET (tenant-mutating). Lets the assessment app read the Fabric tenant
        settings, so the PowerBI section can evaluate its checks.
    .DESCRIPTION
        WARNING -- This is a SETUP cmdlet, not an assessment cmdlet. It changes tenant
        configuration. ConfirmImpact is High; the cmdlet prompts once, with everything it
        is about to change. Use -Force to bypass the prompt when confirmation was given
        out of band, and -WhatIf to see the changes without making them.

        Fabric answers an app only after a Fabric administrator turns on the tenant
        setting 'Service principals can access read-only admin APIs' for a security group
        that holds the app. Until then, Invoke-M365Assessment reports the Power BI checks
        as not collected.

        Steps:
          1. Signs in to Power BI (Fabric Administrator role) and reads the setting. If it
             is on for the whole organization, the app can already read and nothing changes.
          2. Signs in to Microsoft Graph and finds the app and the security group. Creates
             the group if there is none with that name.
          3. Adds the app to the group.
          4. Adds the group to the setting and turns the setting on.
          5. Reads the setting again to confirm it.

        Only this one setting changes. Groups that are on it keep their access. If the
        setting was off, only the group of this command gets access.

        Undo it with -Remove. That takes the group off the setting. When no other group is
        left, the setting is turned off, because an empty list means the whole organization.

        Works in the commercial cloud. Needs Windows and the MicrosoftPowerBIMgmt.Profile
        and Microsoft.Graph.Authentication modules. The account needs the Fabric
        Administrator role, and Groups Administrator or User Administrator for the group.
    .PARAMETER TenantId
        Tenant ID or primary domain. Both sign-ins have to be in this tenant.
    .PARAMETER ClientId
        Application (client) ID of the assessment app registration, the same value passed
        to Invoke-M365Assessment -ClientId.
    .PARAMETER GroupName
        Security group that gets access. Created when it does not exist.
    .PARAMETER GroupId
        Object ID of an existing security group to use instead. All its members get the
        same access.
    .PARAMETER Remove
        Take the group off the setting again.
    .PARAMETER Force
        Bypass the high-impact confirmation prompt.
    .EXAMPLE
        PS> Grant-M365AssessFabricAccess -TenantId 'contoso.onmicrosoft.com' -ClientId '00000000-0000-0000-0000-000000000000' -WhatIf

        Signs in, reads the current setting and shows what would change.
    .EXAMPLE
        PS> Grant-M365AssessFabricAccess -TenantId 'contoso.onmicrosoft.com' -ClientId '00000000-0000-0000-0000-000000000000'

        Creates the group 'M365-Assess Fabric readers', adds the app and gives the group
        read access to the admin APIs.
    .EXAMPLE
        PS> Grant-M365AssessFabricAccess -TenantId 'contoso.onmicrosoft.com' -Remove

        Undoes it: takes the group off the setting.
    .OUTPUTS
        PSCustomObject with Status (Granted, AlreadyGranted, Removed, NotGranted,
        NotConfirmed), GroupName, GroupId and Detail.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High', DefaultParameterSetName = 'Grant')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$TenantId,

        [Parameter(Mandatory, ParameterSetName = 'Grant')]
        [ValidatePattern('^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$')]
        [string]$ClientId,

        [Parameter()]
        [ValidateNotNullOrEmpty()]
        [string]$GroupName = 'M365-Assess Fabric readers',

        [Parameter()]
        [ValidatePattern('^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$')]
        [string]$GroupId,

        [Parameter(Mandatory, ParameterSetName = 'Remove')]
        [switch]$Remove,

        [Parameter()]
        [switch]$Force
    )

    if ($Force -and -not $PSBoundParameters.ContainsKey('Confirm')) { $ConfirmPreference = 'None' }
    $target = "Fabric tenant setting '$script:fabricReadTitle' in $TenantId"
    $report = {
        param($Status, $Detail, $Group)
        Write-Host "    $(if ($Status -in 'Granted', 'AlreadyGranted', 'Removed') { '+' } else { '.' }) $Detail" -ForegroundColor $(if ($Status -eq 'NotConfirmed') { 'Yellow' } else { 'Green' })
        [PSCustomObject]@{ Status = $Status; GroupName = "$($Group.name)"; GroupId = "$($Group.graphId)"; Detail = $Detail }
    }

    # ─── 1. The setting as it is now ─────────────────────────────
    Write-Host '  > Signing in to Power BI. Use an account with the Fabric Administrator role.' -ForegroundColor Cyan
    $token = Get-FabricAdminToken -TenantId $TenantId
    $setting = Get-FabricReadSetting -Token $token
    $current = @(if ($setting.enabled) { Get-FabricSettingGroup -Setting $setting })
    $updateUri = "$script:fabricSettingsUri/$script:fabricReadSetting/update"

    if ($Remove) {
        $mine = @($current | Where-Object { if ($GroupId) { $_.graphId -eq $GroupId } else { $_.name -eq $GroupName } })
        if (-not $mine.Count) { return & $report 'NotGranted' "The group is not on the setting, so there is nothing to undo." $null }
        if ($mine.Count -gt 1) { throw "The setting has $($mine.Count) groups named '$GroupName'. Name one with -GroupId: $($mine.graphId -join ', ')" }
        $others = @($current | Where-Object { $_.graphId -ne $mine[0].graphId })
        $action = "Take the group '$($mine[0].name)' off the setting. " + $(if ($others.Count) { "$($others.Count) other group(s) keep their access." } else { 'It is the only group, so the setting is turned off.' })
        if (-not $PSCmdlet.ShouldProcess($target, $action)) { return & $report 'NotConfirmed' 'No change made: declined at the prompt, or -WhatIf.' $mine[0] }
        $body = ConvertTo-FabricSettingBody -Setting $setting -Enabled ($others.Count -gt 0) -Group $others
        $null = Invoke-FabricAdminRequest -Token $token -Uri $updateUri -Method POST -Body $body
        return & $report 'Removed' "$action The group itself is still in Entra ID." $mine[0]
    }

    if ($setting.enabled -and -not $current.Count) {
        # Adding a group here would take the access away from everyone else.
        return & $report 'AlreadyGranted' 'The setting is on for the whole organization, so the app can already read. No change made.' $null
    }

    # ─── 2. The app and the group ────────────────────────────────
    Write-Host '  > Signing in to Microsoft Graph to find the app and the group.' -ForegroundColor Cyan
    # Graph asks for Application.ReadWrite.All to put an app into a group.
    $scopes = 'Application.ReadWrite.All', 'GroupMember.ReadWrite.All', $(if ($GroupId) { 'Group.Read.All' } else { 'Group.ReadWrite.All' })
    Connect-MgGraph -TenantId $TenantId -Scopes $scopes -ContextScope Process -NoWelcome -ErrorAction Stop
    try {
        $graphTenant = [string](Get-MgContext).TenantId
        $fabricTenant = Get-TokenTenantId -Token $token
        if ($graphTenant -and $fabricTenant -and $graphTenant -ne $fabricTenant) {
            throw 'The two sign-ins are in different tenants, so nothing was changed. Run the command again and sign in to the same tenant both times.'
        }
        # Reading is not a change, so -WhatIf must not stop it.
        $read = { param($uri) $WhatIfPreference = $false; Invoke-MgGraphRequest -Method GET -Uri $uri -ErrorAction Stop }
        $get = { param($uri) @((& $read $uri)['value']) | Where-Object { $_ } }

        $app = @(& $get "/v1.0/servicePrincipals?`$filter=appId eq '$ClientId'&`$select=id,displayName") | Select-Object -First 1
        if (-not $app) { throw "App $ClientId is not in this tenant yet. Run Grant-M365AssessConsent first." }
        # Microsoft: an app that calls the read-only admin APIs must not hold these.
        $powerBi = @(& $get "/v1.0/servicePrincipals/$($app.id)/appRoleAssignments" | Where-Object { $_.resourceDisplayName -eq 'Power BI Service' })
        if ($powerBi.Count) {
            Write-Warning "The app holds $($powerBi.Count) application permission(s) on Power BI Service. Fabric refuses the read-only admin APIs to such an app. Remove them in the Entra admin center > Enterprise applications > $($app.displayName) > Permissions."
        }

        $select = '$select=id,displayName,securityEnabled,groupTypes'
        $found = @(if ($GroupId) { & $read "/v1.0/groups/$GroupId`?$select" }
            else { & $get "/v1.0/groups?`$filter=displayName eq '$([uri]::EscapeDataString($GroupName.Replace("'", "''")))'&$select" })
        if ($found.Count -gt 1) { throw "There are $($found.Count) groups named '$GroupName'. Name one with -GroupId: $($found.id -join ', ')" }
        $group = $found | Select-Object -First 1
        if ($group -and (-not $group.securityEnabled -or @($group.groupTypes | Where-Object { $_ }).Count)) {
            throw "'$($group.displayName)' is not a security group with assigned members, so the app cannot be added. Use another group."
        }
        $entry = [PSCustomObject]@{ graphId = "$($group.id)"; name = $(if ($group) { $group.displayName } else { $GroupName }) }
        if ($group -and @(Get-FabricSettingGroup -Setting $setting -List 'excludedSecurityGroups' | Where-Object { $_.graphId -eq $group.id }).Count) {
            throw "'$($group.displayName)' is on the list of excluded groups of this setting. Use another group, or take it off that list in the Fabric portal."
        }
        $isMember = $group -and @(& $get "/v1.0/servicePrincipals/$($app.id)/memberOf?`$select=id&`$top=999" | Where-Object { $_.id -eq $group.id }).Count
        $isListed = $group -and @($current | Where-Object { $_.graphId -eq $group.id }).Count
        if ($isMember -and $isListed) { return & $report 'AlreadyGranted' "'$($entry.name)' holds the app and is on the setting. No change made." $entry }

        # ─── 3. One question for everything that changes ─────────
        $changes = @(
            if (-not $group) { "Create the security group '$GroupName'." }
            if (-not $isMember) { "Add the app '$($app.displayName)' to the group '$($entry.name)'." }
            if (-not $isListed) {
                if ($setting.enabled) { "Add the group to the setting. The $($current.Count) group(s) on it keep their access." }
                else { 'Turn the setting on for this group only.' }
            }
        )
        if (-not $PSCmdlet.ShouldProcess($target, $changes -join ' ')) { return & $report 'NotConfirmed' 'No change made: declined at the prompt, or -WhatIf.' $entry }

        # ─── 4. Change it ────────────────────────────────────────
        if (-not $group) {
            $newGroup = @{
                displayName = $GroupName; mailEnabled = $false; securityEnabled = $true; mailNickname = "m365assess-fabric-$((New-Guid).ToString('N').Substring(0, 8))"
                description = "Holds the app that M365 Assess signs in with. Gives it read-only access to the Fabric admin APIs. Undo: Grant-M365AssessFabricAccess -Remove"
            }
            $group = Invoke-MgGraphRequest -Method POST -Uri '/v1.0/groups' -Body ($newGroup | ConvertTo-Json) -ContentType 'application/json' -ErrorAction Stop
            $entry.graphId = "$($group.id)"
            Write-Host "    + Created the security group '$GroupName'." -ForegroundColor Green
        }
        if (-not $isMember) {
            $member = @{ '@odata.id' = "https://graph.microsoft.com/v1.0/directoryObjects/$($app.id)" } | ConvertTo-Json
            for ($try = 1; ; $try++) {
                try { $null = Invoke-MgGraphRequest -Method POST -Uri "/v1.0/groups/$($group.id)/members/`$ref" -Body $member -ContentType 'application/json' -ErrorAction Stop; break }
                catch {
                    # A new group takes a moment to reach every directory server.
                    if ($try -ge 6 -or "$_" -notmatch '\b40[04]\b|BadRequest|NotFound|ResourceNotFound') { throw }
                    Start-Sleep -Seconds 5
                }
            }
            Write-Host "    + Added the app '$($app.displayName)' to the group." -ForegroundColor Green
        }
        if (-not $isListed) {
            $body = ConvertTo-FabricSettingBody -Setting $setting -Enabled $true -Group (@($current) + $entry)
            $null = Invoke-FabricAdminRequest -Token $token -Uri $updateUri -Method POST -Body $body
        }
    }
    finally { $null = Disconnect-MgGraph -ErrorAction SilentlyContinue }

    # ─── 5. Read it back ─────────────────────────────────────────
    $after = @(Get-FabricSettingGroup -Setting (Get-FabricReadSetting -Token $token))
    $lost = @($current | Where-Object { $_.graphId -notin $after.graphId })
    if ($lost.Count) { Write-Warning "These groups are no longer on the setting: $($lost.name -join ', '). Add them again in the Fabric portal." }
    $state = if ($entry.graphId -in $after.graphId) { 'It can take 15 minutes before Fabric answers the app.' } else { 'Fabric does not show the group yet. Check the setting in a few minutes.' }
    & $report 'Granted' "'$($entry.name)' may read the admin APIs. $state" $entry
}
