# Which accounts a Conditional Access policy reaches. Used by CA-USERRISK-001 and
# CA-SIGNINRISK-001 to say how many accounts a policy covers (#1316), and by
# CA-LOCKOUT-001 to see who is left out of a block policy (#1326).

function Get-NonPersonAccountReason {
    <#
    .SYNOPSIS
        Names the kind of system account a sign-in name belongs to.
    .DESCRIPTION
        Directory synchronization accounts and Exchange's own HealthMailbox and
        system mailbox accounts are enabled, but no person signs in with them and
        they can't register MFA. Returns an empty string for every other account.
    .PARAMETER UserPrincipalName
        The account's sign-in name.
    .EXAMPLE
        Get-NonPersonAccountReason -UserPrincipalName 'HealthMailbox0a1b2c3@contoso.com'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][AllowNull()][AllowEmptyString()][string]$UserPrincipalName)
    switch -Regex ($UserPrincipalName) {
        '^Sync_[^@]+@[^@]+\.onmicrosoft\.(com|us)$' { return 'Directory sync account' }
        '^HealthMailbox[-0-9a-f]{6,}@' { return 'Exchange health mailbox' }
        '^(SystemMailbox|DiscoverySearchMailbox|FederatedEmail|Migration)[ .]?\{?[0-9a-f]{8}-[0-9a-f-]{27}\}?@' { return 'Exchange system mailbox' }
    }
    ''
}

function Get-CaAudienceDirectory {
    <#
    .SYNOPSIS
        Reads the enabled accounts and the directory role holders once.
    .DESCRIPTION
        Throws when either list can't be read, so the caller can report that the
        coverage is unknown.
    .OUTPUTS
        Object with Users (enabled accounts by ID), RoleUsers (role template ID to
        the user IDs that hold it tenant-wide) and Groups, a cache of group members.
    .EXAMPLE
        $directory = Get-CaAudienceDirectory
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param()

    $directory = [PSCustomObject]@{ Users = @{}; RoleUsers = @{}; Groups = @{} }
    $response = Invoke-SafeGraphRequest -ExpectCollection -MaxPages 1000 -Method GET -Uri "/v1.0/users?`$filter=accountEnabled eq true&`$select=id,displayName,userPrincipalName,userType&`$top=999" -ErrorAction Stop
    foreach ($user in @($response['value'])) {
        if (-not $user -or -not $user['id']) { continue }
        $directory.Users[[string]$user['id']] = [PSCustomObject]@{
            Id                = [string]$user['id']
            DisplayName       = [string]$user['displayName']
            UserPrincipalName = [string]$user['userPrincipalName']
            IsGuest           = [string]$user['userType'] -eq 'Guest'
            IsSystem          = [bool](Get-NonPersonAccountReason -UserPrincipalName ([string]$user['userPrincipalName']))
        }
    }
    if ($directory.Users.Count -eq 0) { throw 'Graph returned no enabled accounts.' }

    $assignments = Invoke-SafeGraphRequest -ExpectCollection -MaxPages 1000 -Method GET -Uri '/v1.0/roleManagement/directory/roleAssignments?$expand=principal&$top=999' -ErrorAction Stop
    foreach ($assignment in @($assignments['value'])) {
        # Conditional Access role targeting ignores roles scoped to an administrative unit or an app.
        if (-not $assignment -or ($assignment['directoryScopeId'] -and $assignment['directoryScopeId'] -ne '/')) { continue }
        $roleId = [string]$assignment['roleDefinitionId']
        if (-not $directory.RoleUsers.ContainsKey($roleId)) {
            $directory.RoleUsers[$roleId] = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        }
        $principalId = [string]$assignment['principalId']
        if ($assignment['principal'] -and $assignment['principal']['@odata.type'] -eq '#microsoft.graph.group') {
            foreach ($id in (Get-CaGroupMemberId -GroupId $principalId -Directory $directory)) { [void]$directory.RoleUsers[$roleId].Add($id) }
        }
        else { [void]$directory.RoleUsers[$roleId].Add($principalId) }
    }
    $directory
}

function Get-CaGroupMemberId {
    <#
    .SYNOPSIS
        Returns the IDs of a group's members, nested groups included.
    .DESCRIPTION
        A deleted group, or a partner's group from another tenant, answers 404 and
        has no members here. Any other error is thrown.
    .PARAMETER GroupId
        Object ID of the group.
    .PARAMETER Directory
        Result of Get-CaAudienceDirectory; keeps the members for the next policy.
    .EXAMPLE
        Get-CaGroupMemberId -GroupId $id -Directory $directory
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][string]$GroupId,
        [Parameter(Mandatory)][PSCustomObject]$Directory
    )
    if (-not $Directory.Groups.ContainsKey($GroupId)) {
        $members = @()
        try {
            $response = Invoke-SafeGraphRequest -ExpectCollection -NotFoundOk -MaxPages 1000 -Method GET -Uri "/v1.0/groups/$GroupId/transitiveMembers?`$select=id&`$top=999" -ErrorAction Stop
            $members = @(@($response['value']) | Where-Object { $_ -and $_['id'] } | ForEach-Object { [string]$_['id'] })
        }
        catch { if ("$_" -notmatch '\b404\b|ResourceNotFound|\bNot ?Found\b') { throw } }
        $Directory.Groups[$GroupId] = $members
    }
    $Directory.Groups[$GroupId]
}

function Get-CaPolicyAccountId {
    <#
    .SYNOPSIS
        Lists the enabled accounts that a policy includes or excludes.
    .PARAMETER Policy
        A Conditional Access policy as Graph returns it.
    .PARAMETER Directory
        Result of Get-CaAudienceDirectory.
    .PARAMETER Excluded
        Return the excluded accounts instead of the accounts the policy applies to.
    .EXAMPLE
        Get-CaPolicyAccountId -Policy $policy -Directory $directory
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][hashtable]$Policy,
        [Parameter(Mandatory)][PSCustomObject]$Directory,
        [switch]$Excluded
    )
    $resolve = {
        param([string]$Side)
        $target = $Policy['conditions']['users']
        $ids = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($id in @($target["${Side}Users"])) {
            if ($id -eq 'All') { foreach ($user in $Directory.Users.Keys) { [void]$ids.Add($user) } }
            elseif ($id -eq 'GuestsOrExternalUsers') { foreach ($user in $Directory.Users.Values) { if ($user.IsGuest) { [void]$ids.Add($user.Id) } } }
            elseif ($id) { [void]$ids.Add([string]$id) }
        }
        if ($target["${Side}GuestsOrExternalUsers"]) {
            foreach ($user in $Directory.Users.Values) { if ($user.IsGuest) { [void]$ids.Add($user.Id) } }
        }
        foreach ($id in @($target["${Side}Groups"] | Where-Object { $_ })) {
            foreach ($member in (Get-CaGroupMemberId -GroupId ([string]$id) -Directory $Directory)) { [void]$ids.Add($member) }
        }
        foreach ($id in @($target["${Side}Roles"] | Where-Object { $_ })) {
            if ($Directory.RoleUsers.ContainsKey([string]$id)) { $ids.UnionWith($Directory.RoleUsers[[string]$id]) }
        }
        , $ids
    }
    $left = & $resolve 'exclude'
    if ($Excluded) { return @($left | Where-Object { $Directory.Users.ContainsKey($_) }) }
    @((& $resolve 'include') | Where-Object { $Directory.Users.ContainsKey($_) -and -not $left.Contains($_) })
}

function Get-CaPolicyCoverage {
    <#
    .SYNOPSIS
        Says how many member accounts a set of policies covers together.
    .DESCRIPTION
        Counts enabled member accounts. Guests are left out, because their home
        tenant handles their risk and password. Directory sync and Exchange system
        accounts are left out, because no person signs in with them. Emergency
        access accounts are meant to be excluded, so they are listed separately.
    .PARAMETER Policy
        The policies to add up.
    .PARAMETER Directory
        Result of Get-CaAudienceDirectory.
    .PARAMETER AdminRoleId
        Role template IDs whose holders count as administrators.
    .PARAMETER EmergencyAccountId
        Accounts recognised as emergency access.
    .OUTPUTS
        Object with Total, Covered, Missing, MissingAdmins and Emergency (accounts).
    .EXAMPLE
        Get-CaPolicyCoverage -Policy $riskPolicies -Directory $directory -AdminRoleId $adminRoleIds
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][hashtable[]]$Policy,
        [Parameter(Mandatory)][PSCustomObject]$Directory,
        [Parameter()][string[]]$AdminRoleId = @(),
        [Parameter()][AllowEmptyCollection()][string[]]$EmergencyAccountId = @()
    )
    $covered = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($item in $Policy) {
        foreach ($id in (Get-CaPolicyAccountId -Policy $item -Directory $Directory)) { [void]$covered.Add($id) }
    }
    $admins = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($roleId in $AdminRoleId) {
        if ($Directory.RoleUsers.ContainsKey($roleId)) { $admins.UnionWith($Directory.RoleUsers[$roleId]) }
    }
    $people = @($Directory.Users.Values | Where-Object { -not $_.IsGuest -and -not $_.IsSystem })
    $emergency = @($people | Where-Object { $_.Id -in $EmergencyAccountId -and -not $covered.Contains($_.Id) })
    $people = @($people | Where-Object { $_.Id -notin @($emergency.Id) })
    $missing = @($people | Where-Object { -not $covered.Contains($_.Id) } | Sort-Object -Property DisplayName)
    [PSCustomObject]@{
        Total         = $people.Count
        Covered       = $people.Count - $missing.Count
        Missing       = $missing
        MissingAdmins = @($missing | Where-Object { $admins.Contains($_.Id) })
        Emergency     = $emergency
    }
}
