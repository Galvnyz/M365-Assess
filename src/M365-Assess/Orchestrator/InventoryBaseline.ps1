# Lists of accounts, roles, apps, mailbox access, outside connections and devices that are
# saved with a baseline, so that the next run can say who and what is new (#1461). Check
# results only say that something is wrong, not which account appeared since last time.

$script:inventoryBaselineFile = '_Inventory.json'

function Get-InventoryArea {
    <#
    .SYNOPSIS
        Returns the inventories that a baseline keeps, in the order the report shows them.
    .DESCRIPTION
        Fields lists what is compared. Values that move every day, such as the last sign-in,
        the mailbox size or the last device sync, are left out on purpose.
    .EXAMPLE
        Get-InventoryArea

        Returns one entry per inventory with its key, label, source file and fields.
    #>
    [CmdletBinding()]
    [OutputType([hashtable[]])]
    param()

    @{ Key = 'adminRoles'; Label = 'Admin roles'; File = '04-Admin-Roles.csv'; Fields = 'Assignment', 'Type', 'Scope' }
    @{ Key = 'apps'; Label = 'Apps with access'; File = '06b-Enterprise-Apps.csv'; Fields = 'Enabled', 'ApplicationPermissions', 'DelegatedPermissions', 'DirectoryRoles' }
    @{ Key = 'forwarding'; Label = 'Mailbox forwarding'; File = '28-Mailbox-Inventory.csv'; Fields = 'ForwardsTo', 'KeepsCopy' }
    @{ Key = 'connectors'; Label = 'Mail connectors'; File = '10-Mail-Flow.csv'; Fields = 'Status', 'Settings' }
    @{ Key = 'crossTenant'; Label = 'Cross-tenant access'; File = '07b-Entra-Security-Config.csv'; Fields = , 'Grants' }
    @{ Key = 'mailboxAccess'; Label = 'Mailbox access'; File = '11c-Mailbox-Permissions.csv'; Fields = @() }
    @{ Key = 'accounts'; Label = 'Accounts'; File = '27-User-Inventory.csv'; Fields = 'Enabled', 'UserType', 'SignInName', 'Source', 'Invitation' }
    @{ Key = 'devices'; Label = 'Devices'; File = '13-Device-Summary.csv'; Fields = 'Compliance', 'User', 'OperatingSystem' }
}

function ConvertTo-InventoryRecord {
    # Turns the rows of one source file into the records that are saved, by key.
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][string]$Area,
        [Parameter()][AllowEmptyCollection()][object[]]$Row = @()
    )

    $records = @{}
    switch ($Area) {
        'adminRoles' {
            foreach ($item in $Row) {
                $holder = if ($item.MemberId) { $item.MemberId } else { $item.MemberUPN }
                $role = if ($item.RoleId) { $item.RoleId } else { $item.RoleName }
                if (-not $role -or -not $holder) { continue }
                $key = "$role|$holder|$($item.Scope)".ToLowerInvariant()
                $known = $records[$key]
                # A role activated through PIM is in the active and the eligible list at the same time.
                if ($known) {
                    if ($known.Assignment -ne $item.AssignmentType) { $known.Assignment = 'Eligible, active now' }
                    continue
                }
                $records[$key] = @{
                    Name = $item.MemberDisplayName; Id = $item.MemberUPN; Access = $item.RoleName
                    Assignment = $item.AssignmentType; Type = $item.MemberType; Scope = $item.Scope
                }
            }
        }
        'apps' {
            foreach ($item in $Row) {
                $hasAccess = $item.ApplicationPermissions -or $item.DelegatedPermissions -or $item.DirectoryRoles -or
                    $item.UserConsents -notin '', '0', $null
                # Microsoft adds and removes its own apps all the time. Those without access say nothing.
                if ($item.Origin -in 'Microsoft', 'Agent identity' -and -not $hasAccess) { continue }
                $key = if ($item.ObjectId) { $item.ObjectId } else { $item.AppId }
                if (-not $key) { continue }
                $records[$key.ToLowerInvariant()] = @{
                    Name = $item.DisplayName; Id = $item.AppId; Origin = $item.Origin
                    Enabled = $item.Enabled; ApplicationPermissions = $item.ApplicationPermissions
                    DelegatedPermissions = $item.DelegatedPermissions; DirectoryRoles = $item.DirectoryRoles
                }
            }
        }
        'forwarding' {
            $domains = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($item in $Row) { $null = $domains.Add(("$($item.PrimarySmtpAddress)" -split '@')[-1]) }
            foreach ($item in $Row) {
                $target = if ($item.ForwardingSmtpAddress) { $item.ForwardingSmtpAddress -replace '^smtp:', '' } else { $item.ForwardingAddress }
                if (-not $target) { continue }
                $key = if ($item.ObjectId) { $item.ObjectId } else { $item.PrimarySmtpAddress }
                $records["$key".ToLowerInvariant()] = @{
                    Name = $item.DisplayName; Id = $item.PrimarySmtpAddress; Access = $target
                    ForwardsTo = $target; KeepsCopy = $item.DeliverToMailboxAndForward
                    Outside = [bool]($target -match '@' -and -not $domains.Contains(($target -split '@')[-1]))
                }
            }
        }
        'connectors' {
            foreach ($item in $Row) {
                if ($item.ItemType -notin 'InboundConnector', 'OutboundConnector') { continue }
                $records["$($item.ItemType)|$($item.Name)".ToLowerInvariant()] = @{
                    Name = $item.Name; Id = ''
                    Access = if ($item.ItemType -eq 'InboundConnector') { 'Inbound connector' } else { 'Outbound connector' }
                    Status = $item.Status; Settings = $item.Details
                }
            }
        }
        'crossTenant' {
            foreach ($item in $Row) {
                if ($item.CheckId -notlike 'ENTRA-XTAP-002*' -or -not $item.Evidence) { continue }
                foreach ($partner in @(($item.Evidence | ConvertFrom-Json -ErrorAction Stop).Partners)) {
                    if (-not $partner.TenantId) { continue }
                    $grants = @($partner.Grants | Where-Object { $_ }) -join '; '
                    $records["$($partner.TenantId)".ToLowerInvariant()] = @{ Name = $partner.TenantId; Id = ''; Access = $grants; Grants = $grants }
                }
            }
        }
        'mailboxAccess' {
            foreach ($item in $Row) {
                if (-not $item.MailboxAddress -or -not $item.GrantedTo) { continue }
                $access = switch ($item.PermissionType) {
                    'FullAccess'   { 'Full access' }
                    'SendAs'       { 'Send as' }
                    'SendOnBehalf' { 'Send on behalf' }
                    default        { $item.PermissionType }
                }
                $records["$($item.MailboxAddress)|$access|$($item.GrantedTo)".ToLowerInvariant()] = @{
                    Name = $item.GrantedTo; Id = $item.MailboxAddress; Access = $access; MailboxType = "$($item.MailboxType)"
                }
            }
        }
        'accounts' {
            foreach ($item in $Row) {
                $key = if ($item.ObjectId) { $item.ObjectId } else { $item.UserPrincipalName }
                if (-not $key) { continue }
                $records[$key.ToLowerInvariant()] = @{
                    Name = $item.DisplayName; Id = $item.UserPrincipalName; SignInName = $item.UserPrincipalName
                    Enabled = $item.AccountEnabled; UserType = $item.UserType; Source = $item.Source; Invitation = $item.ExternalUserState
                }
            }
        }
        'devices' {
            foreach ($item in $Row) {
                $key = if ($item.DeviceId) { $item.DeviceId } else { "$($item.DeviceName)|$($item.SerialNumber)" }
                $records[$key.ToLowerInvariant()] = @{
                    Name = $item.DeviceName; Id = $item.SerialNumber
                    Compliance = $item.ComplianceState; User = $item.UserPrincipalName; OperatingSystem = $item.OperatingSystem
                }
            }
        }
    }
    return $records
}

function Get-InventorySnapshot {
    <#
    .SYNOPSIS
        Reads the inventories of a finished run into one comparable snapshot.
    .DESCRIPTION
        Each inventory is Complete, Partial or NotCollected. Only a Complete one can prove
        that something is gone, so the comparison needs both runs to be Complete.
    .PARAMETER AssessmentFolder
        The folder with the CSV files of the run.
    .PARAMETER TenantId
        The tenant the run belongs to.
    .PARAMETER SummaryResults
        The collector summary of the run, which says what was collected in full.
    .EXAMPLE
        Get-InventorySnapshot -AssessmentFolder $work -TenantId $id -SummaryResults $results
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][string]$AssessmentFolder,
        [Parameter(Mandatory)][guid]$TenantId,
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$SummaryResults
    )

    $snapshot = @{ SchemaVersion = 1; TenantId = "$TenantId"; Areas = @{} }
    foreach ($area in Get-InventoryArea) {
        $saved = @{ State = 'NotCollected'; Records = @{} }
        $snapshot.Areas[$area.Key] = $saved
        $summary = @($SummaryResults | Where-Object FileName -EQ $area.File)
        if ($summary.Count -ne 1 -or $summary[0].Status -notin 'Complete', 'Partial') { continue }
        $path = Join-Path -Path $AssessmentFolder -ChildPath $area.File
        try {
            $rows = @(if (Test-Path -LiteralPath $path -PathType Leaf) { Import-Csv -LiteralPath $path -ErrorAction Stop })
            $complete = $summary[0].Status -eq 'Complete' -and [int]$summary[0].Items -eq $rows.Count
            if ($area.Key -eq 'crossTenant') {
                # One check in a file with many. Another check that could not be read changes nothing here.
                $rows = @($rows | Where-Object CheckId -Like 'ENTRA-XTAP-002*')
                $complete = $rows.Count -eq 1 -and $rows[0].Status -in 'Pass', 'Review', 'Info'
            }
            $saved.Records = ConvertTo-InventoryRecord -Area $area.Key -Row $rows
            $saved.State = if ($complete) { 'Complete' } else { 'Partial' }
            # Until 3.6.0 only user mailboxes were read (#1488).
            if ($area.Key -eq 'mailboxAccess') { $saved.AllMailboxTypes = $true }
        }
        catch {
            Write-Verbose "Inventory snapshot: could not read $($area.File): $_"
            $saved.Records = @{}
            $saved.State = 'Partial'
        }
    }
    return $snapshot
}

function Save-InventoryBaseline {
    <#
    .SYNOPSIS
        Saves the inventories of a run with its baseline.
    .DESCRIPTION
        The file holds account, app, mailbox and device names, like the CSV files of the run.
    .PARAMETER BaselineFolder
        The folder of the saved baseline.
    .PARAMETER Snapshot
        The result of Get-InventorySnapshot.
    .EXAMPLE
        Save-InventoryBaseline -BaselineFolder $saved -Snapshot $snapshot
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$BaselineFolder,
        [Parameter(Mandatory)][hashtable]$Snapshot
    )

    $path = Join-Path -Path $BaselineFolder -ChildPath $script:inventoryBaselineFile
    $Snapshot | ConvertTo-Json -Depth 6 -Compress | Set-Content -LiteralPath $path -Encoding UTF8 -ErrorAction Stop
}

function Get-InventoryPermissionRisk {
    # High for app permissions that can take over the tenant or read and send data for everyone.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter()][AllowEmptyCollection()][string[]]$Permission = @())

    if (-not $script:inventoryRiskyPermissions) {
        $file = Join-Path -Path (Split-Path -Parent $PSScriptRoot) -ChildPath 'controls/tier0-permissions.json'
        $tiers = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json
        $script:inventoryRiskyPermissions = @{ Takeover = @($tiers.permissions.permission); Data = @($tiers.tier1DataAccess) + 'full_access_as_app' }
    }
    foreach ($name in $Permission) {
        # A suffix names the service, for example " (Exchange Online)". Takeover permissions belong to Graph only.
        if ($name -in $script:inventoryRiskyPermissions.Takeover -or
            ($name -replace ' \([^)]*\)$', '') -in $script:inventoryRiskyPermissions.Data) { return 'High' }
    }
    return 'Medium'
}

function Resolve-InventoryChange {
    # Says in fixed words what one difference means and how much it matters. The words are the
    # same for every tenant, so a redacted report can keep them. Returns nothing for a
    # difference that does not matter.
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][string]$Area,
        [Parameter()][AllowNull()][System.Collections.IDictionary]$Before,
        [Parameter()][AllowNull()][System.Collections.IDictionary]$After
    )

    $split = { param($value) @("$value" -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
    $reader = { param($role) $role -match '\breaders?$' }
    $gained = { param($field) $old = & $split $Before[$field]; @(& $split $After[$field] | Where-Object { $_ -notin $old }) }
    $say = { param($risk, $what) @{ Risk = $risk; What = $what } }
    $different = { param($field) "$($Before[$field])" -ne "$($After[$field])" }

    switch ($Area) {
        'adminRoles' {
            if (-not $Before) {
                $what = if ($After.Type -eq 'PartnerGroup') { 'A partner got an admin role' }
                    elseif ($After.Assignment -eq 'Eligible') { 'New holder of an admin role, can activate it' }
                    else { 'New holder of an admin role' }
                return & $say $(if (& $reader $After.Access) { 'Medium' } else { 'High' }) $what
            }
            if (-not $After) { return & $say 'Low' 'No longer holds this admin role' }
            if (-not (& $different 'Assignment')) { return }
            # The activation ended. Nothing was granted or taken away.
            if ($Before.Assignment -eq 'Eligible, active now' -and $After.Assignment -eq 'Eligible') { return }
            if ($After.Assignment -eq 'Active') {
                return & $say $(if (& $reader $After.Access) { 'Medium' } else { 'High' }) 'Holds this role all the time now, not only after activation'
            }
            if ($Before.Assignment -eq 'Eligible') { return & $say 'Low' 'Had activated this role during the run' }
            return & $say 'Low' 'Must activate this role now before using it'
        }
        'apps' {
            if (-not $Before) {
                $roles = @(& $split $After.DirectoryRoles)
                $permissions = @(& $split $After.ApplicationPermissions)
                $risk = if (@($roles | Where-Object { -not (& $reader $_) }).Count) { 'High' }
                    elseif ($permissions.Count) { Get-InventoryPermissionRisk -Permission $permissions }
                    elseif ($roles.Count -or $After.DelegatedPermissions -or $After.Origin -in 'Outside publisher', 'Unknown') { 'Medium' }
                    else { 'Low' }
                return & $say $risk 'New app'
            }
            if (-not $After) { return & $say 'Low' 'App or its access is gone' }
            $roles = @(& $gained 'DirectoryRoles')
            if ($roles.Count) { return & $say $(if (@($roles | Where-Object { -not (& $reader $_) }).Count) { 'High' } else { 'Medium' }) 'App got an admin role' }
            $permissions = @(& $gained 'ApplicationPermissions')
            if ($permissions.Count) { return & $say (Get-InventoryPermissionRisk -Permission $permissions) 'App got new permissions for the whole organization' }
            if (@(& $gained 'DelegatedPermissions').Count) { return & $say 'Medium' 'App got new permissions on behalf of every user' }
            if ($Before.Enabled -eq 'False' -and $After.Enabled -eq 'True') { return & $say 'Medium' 'App was turned on' }
            if ($Before.Enabled -eq 'True' -and $After.Enabled -eq 'False') { return & $say 'Low' 'App was turned off' }
            return & $say 'Low' 'App lost permissions or roles'
        }
        'forwarding' {
            if (-not $After) { return & $say 'Low' 'Forwarding was removed' }
            if (-not $Before -or (& $different 'ForwardsTo')) {
                if ($After.Outside) { return & $say 'High' 'Mail is now forwarded to an outside address' }
                return & $say 'Medium' 'Mail is now forwarded to another address'
            }
            return & $say 'Low' 'Whether the mailbox keeps a copy changed'
        }
        'connectors' {
            if (-not $Before) { return & $say 'High' 'New mail connector' }
            if (-not $After) { return & $say 'Low' 'Mail connector was removed' }
            if (& $different 'Settings') { return & $say 'Medium' 'Mail connector settings changed' }
            if ($After.Status -eq 'Enabled') { return & $say 'Medium' 'Mail connector was turned on' }
            return & $say 'Low' 'Mail connector was turned off'
        }
        'crossTenant' {
            if (-not $After) { return & $say 'Low' 'Settings for this organization were removed' }
            if (-not $Before) { return & $say $(if ($After.Grants) { 'High' } else { 'Medium' }) 'New settings for another organization' }
            if (@(& $gained 'Grants').Count) { return & $say 'High' 'Another organization is trusted more' }
            return & $say 'Low' 'Another organization is trusted less'
        }
        'mailboxAccess' {
            if (-not $Before) { return & $say 'Medium' 'New access to a mailbox' }
            return & $say 'Low' 'Access to a mailbox was removed'
        }
        'accounts' {
            if (-not $Before) {
                if ($After.UserType -eq 'Guest') { return & $say 'Medium' 'New guest account' }
                return & $say 'Low' 'New account'
            }
            if (-not $After) { return & $say 'Low' 'Account was deleted' }
            if ($Before.UserType -eq 'Guest' -and $After.UserType -eq 'Member') { return & $say 'Medium' 'Guest is now a member' }
            if ($Before.Enabled -eq 'False' -and $After.Enabled -eq 'True') { return & $say 'Medium' 'Account can sign in again' }
            if ($Before.Enabled -eq 'True' -and $After.Enabled -eq 'False') { return & $say 'Low' 'Sign-in was blocked' }
            if (& $different 'SignInName') { return & $say 'Low' 'Sign-in name changed' }
            if (& $different 'Source') { return & $say 'Low' 'Moved between cloud and synced' }
            if ($After.Invitation -eq 'Accepted') { return & $say 'Low' 'Guest accepted the invitation' }
            return & $say 'Low' 'Account details changed'
        }
        'devices' {
            if (-not $Before) { return & $say 'Low' 'New device' }
            if (-not $After) { return & $say 'Low' 'Device was removed' }
            if ($Before.Compliance -eq 'compliant' -and $After.Compliance -ne 'compliant') { return & $say 'Medium' 'Device is no longer compliant' }
            if ($After.Compliance -eq 'compliant' -and (& $different 'Compliance')) { return & $say 'Low' 'Device is compliant now' }
            if (& $different 'User') { return & $say 'Low' 'Device has another user' }
            return & $say 'Low' 'Device details changed'
        }
    }
}

function Compare-InventorySnapshot {
    <#
    .SYNOPSIS
        Lists what was added, removed or changed between two inventory snapshots.
    .DESCRIPTION
        An inventory that is not Complete on both sides is not compared, and the result says
        so. Otherwise a failed read would show accounts as removed.
    .PARAMETER Before
        The snapshot saved with the baseline, or nothing when the baseline has none.
    .PARAMETER After
        The snapshot of this run.
    .PARAMETER Maximum
        How many changes to return. The least important ones are cut first.
    .EXAMPLE
        Compare-InventorySnapshot -Before $saved -After $current
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param(
        [Parameter()][AllowNull()][System.Collections.IDictionary]$Before,
        [Parameter(Mandatory)][System.Collections.IDictionary]$After,
        [Parameter()][ValidateRange(1, 100000)][int]$Maximum = 5000
    )

    $areas = [System.Collections.Generic.List[object]]::new()
    $changes = [System.Collections.Generic.List[object]]::new()
    $riskOrder = @{ High = 0; Medium = 1; Low = 2 }
    $order = 0
    foreach ($area in Get-InventoryArea) {
        $order++
        $old = if ($Before) { $Before.Areas[$area.Key] }
        $new = $After.Areas[$area.Key]
        $result = [ordered]@{ key = $area.Key; label = $area.Label; compared = $false; reason = ''; before = 0; after = 0; added = 0; removed = 0; changed = 0 }
        $areas.Add($result)
        $result.reason = if (-not $Before) { 'The baseline has no lists' }
            elseif ((-not $old -or $old.State -eq 'NotCollected') -and $new.State -eq 'NotCollected') { 'Not collected in either run' }
            elseif ($new.State -eq 'NotCollected') { 'Not collected in this run' }
            elseif (-not $old -or $old.State -eq 'NotCollected') { 'Not collected in the baseline' }
            elseif ($new.State -ne 'Complete') { 'Not complete in this run' }
            elseif ($old.State -ne 'Complete') { 'Not complete in the baseline' }
            # Everything gone at once is far more likely a problem with reading it.
            elseif (-not $new.Records.Count -and $old.Records.Count -gt 1 -and $area.Key -in 'adminRoles', 'apps', 'accounts', 'devices') { 'Empty in this run' }
        if ($result.reason) { continue }
        $result.compared = $true
        $current = $new.Records
        if ($area.Key -eq 'mailboxAccess' -and $new.AllMailboxTypes -and -not $old.AllMailboxTypes) {
            # The baseline never looked at shared mailboxes, so their access is not new. The next run can compare them.
            $current = @{}
            foreach ($key in $new.Records.Keys) {
                if ($old.Records.ContainsKey($key) -or $new.Records[$key].MailboxType -in 'UserMailbox', '') { $current[$key] = $new.Records[$key] }
            }
        }
        $result.before = $old.Records.Count
        $result.after = $current.Count

        $keys = [System.Collections.Generic.HashSet[string]]::new([string[]]@($current.Keys))
        $keys.UnionWith([string[]]@($old.Records.Keys))
        foreach ($key in $keys) {
            $was = $old.Records[$key]
            $is = $current[$key]
            $details = @()
            if ($was -and $is) {
                $details = @(foreach ($field in $area.Fields) {
                        if ("$($was[$field])" -ne "$($is[$field])") { [ordered]@{ field = $field; before = "$($was[$field])"; after = "$($is[$field])" } }
                    })
                if (-not $details.Count) { continue }
            }
            $meaning = Resolve-InventoryChange -Area $area.Key -Before $was -After $is
            if (-not $meaning) { continue }
            $kind = if (-not $was) { 'Added' } elseif (-not $is) { 'Removed' } else { 'Changed' }
            $result[$kind.ToLowerInvariant()]++
            $record = if ($is) { $is } else { $was }
            if (-not $details.Count) {
                $details = @(foreach ($field in $area.Fields) {
                        $value = "$($record[$field])"
                        if (-not $value -or $value -in $record.Access, $record.Id) { continue }
                        [ordered]@{ field = $field; before = $(if ($was) { $value } else { '' }); after = $(if ($is) { $value } else { '' }) }
                    })
            }
            $changes.Add([PSCustomObject]@{
                    Order = $riskOrder[$meaning.Risk] * 100 + $order
                    Record = [ordered]@{
                        area = $area.Key; change = $kind; risk = $meaning.Risk; what = $meaning.What
                        name = "$($record.Name)"; id = "$($record.Id)"; access = "$($record.Access)"; details = $details
                    }
                })
        }
    }
    $sorted = @($changes | Sort-Object -Property Order, { @('Added', 'Changed', 'Removed').IndexOf($_.Record.change) }, { $_.Record.access }, { $_.Record.name } | ForEach-Object { $_.Record })
    return [ordered]@{
        areas = $areas.ToArray()
        changes = @($sorted | Select-Object -First $Maximum)
        omitted = [Math]::Max(0, $sorted.Count - $Maximum)
    }
}

function Compare-InventoryBaseline {
    <#
    .SYNOPSIS
        Compares the inventories of this run with those saved with a baseline.
    .PARAMETER BaselineFolder
        The folder of the baseline to compare with.
    .PARAMETER Snapshot
        The snapshot of this run, from Get-InventorySnapshot.
    .EXAMPLE
        Compare-InventoryBaseline -BaselineFolder $previous -Snapshot $snapshot
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param(
        [Parameter(Mandatory)][string]$BaselineFolder,
        [Parameter(Mandatory)][hashtable]$Snapshot
    )

    $path = Join-Path -Path $BaselineFolder -ChildPath $script:inventoryBaselineFile
    $before = $null
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        $before = Get-Content -LiteralPath $path -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable -DateKind String -ErrorAction Stop
        if ($before.TenantId -ne $Snapshot.TenantId) { throw 'The baseline inventories belong to another tenant.' }
        # A later version can save other fields. Comparing those would show changes that nobody made.
        if ($before.SchemaVersion -ne $Snapshot.SchemaVersion) { $before = $null }
    }
    return Compare-InventorySnapshot -Before $before -After $Snapshot
}
