function Resolve-SharePointReviewAccess {
    <#
    .SYNOPSIS
        Resolve observed directory groups and verify responsible owners in the selected SharePoint scope.
    .DESCRIPTION
        Retain direct membership edges so independent paths can be reconstructed offline.
        A completed group roster describes users and nested groups returned by Graph, not
        effective authorization. Never enumerate the tenant directory to discover a site.
    .EXAMPLE
        Resolve-SharePointReviewAccess -TenantId $id -AccessContext $context -Sites $inventory
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][guid]$TenantId,
        [Parameter(Mandatory)][hashtable]$AccessContext,
        [object[]]$Sites = @(), [object[]]$Policies = @(), [string[]]$SiteId,
        [int]$MaxRequests = 1000, [int]$MaxSeconds = 120,
        [ValidateRange(1,8)][int]$MaxDepth = 6,
        [ValidateRange(1,10000)][int]$MaxEdges = 5000
    )
    . (Join-Path $PSScriptRoot '../Common/Invoke-SafeGraphRequest.ps1')
    . (Join-Path $PSScriptRoot 'SharePointReviewGraph.ps1')
    $context = Get-MgContext -ErrorAction Stop
    if (!$context.TenantId -or $context.TenantId -ne $TenantId.ToString()) { throw 'Tenant mismatch.' }
    $budget = $AccessContext.Budget
    $budget.Clock = $AccessContext.Clock
    $budget.GraphHost = Get-ReviewGraphHost $context.Environment
    $stamp = [datetime]::UtcNow.ToString('o')
    $state = @{ Edges = 0; Groups = 0 }
    $users = @{}
    $groupCache = @{}
    $metadata = @{}
    function Get-CollectionId([string]$Id) {
        $parts = $Id.Split(',')
        if ($parts.Count -eq 3) { $Id = $parts[1] }
        $uid = [guid]::Empty
        if ([guid]::TryParseExact($Id,'D',[ref]$uid) -and $uid -ne [guid]::Empty) { $uid.ToString() }
    }
    function Get-AccessFact([string]$Kind) {
        [ordered]@{
            TenantId = $TenantId.ToString(); SiteId = $siteKey; Workload = 'SharePoint'; Source = 'GraphDirectory'
            ReportType = 'Directory evidence'; Kind = $Kind; ObservedAtUtc = $stamp; Status = 'Observed'
        }
    }
    function Write-AccessGap([string]$Reason, [string]$NextStep, [string]$Status = 'Partial') {
        $row = Get-AccessFact 'Coverage'
        $row.Status = if ($budget.Stop) { 'Capped' } else { $Status }
        $row.Reason = if ($budget.Stop) { "Directory review stopped ($($budget.Stop)). $Reason" } else { $Reason }
        $row.NextStep = $NextStep
        [pscustomobject]$row
    }
    function Get-UserEvidence([string]$Identity) {
        $id = Get-CollectionId $Identity
        if ($Identity.Contains(',') -or (!$id -and $Identity -notmatch '^[a-z0-9._#-]{1,128}@[a-z0-9.-]{1,128}$')) { return }
        if (!$users.ContainsKey($Identity)) {
            $path = '/v1.0/users/' + [uri]::EscapeDataString($Identity) + '?$select=id,accountEnabled,userType,displayName,userPrincipalName'
            $users[$Identity] = $null
            try {
                $record = Read-ReviewGraph -Uri $path
                $actual = Get-CollectionId $record.id
                if ($actual -and $actual -eq $record.id -and (($id -and $actual -eq $id) -or (!$id -and $record.userPrincipalName -eq $Identity))) {
                    $users[$Identity] = $record
                    $users[$actual] = $record
                }
            } catch { Write-Verbose 'Owner or member state could not be verified.' }
        }
        $users[$Identity]
    }
    function Get-AccountState($User) {
        if ($null -ne $User.deletedDateTime) { return 'Deleted' }
        if ($User.accountEnabled -isnot [bool]) { return 'Unknown' }
        if ($User.accountEnabled) { return 'Enabled' }
        'Disabled'
    }
    function Get-GroupDetail([string]$Id) {
        if (!$metadata.ContainsKey($Id)) {
            $metadata[$Id] = $null
            try {
                $info = Read-ReviewGraph -Uri ("/v1.0/groups/$Id" + '?$select=id,displayName,groupTypes,visibility,onPremisesSyncEnabled,securityEnabled')
                if ($info.id -eq $Id -and $info.groupTypes -is [Collections.IList]) { $metadata[$Id] = $info }
            } catch { Write-Verbose 'Group metadata unavailable.' }
        }
        $metadata[$Id]
    }
    function ConvertTo-AccountFact([string]$Kind, $User, [string]$Identifier) {
        $row = Get-AccessFact $Kind
        $row.SubjectKey = Get-ReviewSubjectKey $TenantId $siteKey 'User' $Identifier
        $row.PrincipalType = if ($User.userType -eq 'Guest') { 'Guest' } elseif ($User.userType -eq 'Member') { 'User' } else { 'Unclassified' }
        $row.AccountState = Get-AccountState $User
        if ($Kind -eq 'Owner') { $row.PrincipalLabel = Get-ReviewLabel $User.displayName }
        $row
    }
    function Write-OwnerList([string]$Role, [object[]]$People, [bool]$Complete) {
        $seen = @{}
        foreach ($person in $People) {
            $id = Get-CollectionId $person.id
            if (!$id -or $id -ne $person.id) { $Complete = $false; continue }
            if ($seen.ContainsKey($id)) { continue }
            $seen[$id] = $true
            $record = $person
            if ($person.accountEnabled -isnot [bool]) { $record = Get-UserEvidence $id }
            $row = ConvertTo-AccountFact 'Owner' $record $id
            $row.OwnerRole = $Role
            if ($row.AccountState -eq 'Unknown') { $Complete = $false }
            [pscustomobject]$row
        }
        $summary = Get-AccessFact 'OwnerRoster'
        $summary.OwnerRole = $Role
        $summary.ExpectedCount = $seen.Count
        $summary.RosterStatus = if ($Complete) { 'Complete' } else { 'Partial' }
        if (!$Complete) {
            $summary.Status = 'Partial'
            $summary.Reason = 'Some owners or account states could not be verified.'
            $summary.NextStep = 'Check user and group read access or supply a complete dated owner roster.'
        }
        [pscustomobject]$summary
    }
    function Write-GroupOwners([string]$Id) {
        $list = [Collections.Generic.List[object]]::new()
        $complete = $true
        try {
            $group = Get-GroupDetail $Id
            if (!$group -or 'Unified' -notin $group.groupTypes -or $group.onPremisesSyncEnabled -eq $true) { throw 'Unsupported group' }
            $root = Read-ReviewGraph -Uri ("/v1.0/groups/$Id/sites/root" + '?$select=id,isPersonalSite')
            if ((Get-CollectionId $root.id) -ne $siteKey -or $root.isPersonalSite -eq $true) { throw 'Unmatched root' }
            Read-ReviewCollection -Path "/v1.0/groups/$Id/owners" -Fields 'id,displayName,userType,accountEnabled' | ForEach-Object {
                if ($_.'@odata.type' -eq '#microsoft.graph.user') {
                    if ($list.Count -ge 200) { throw 'Owner limit' }
                    $list.Add($_)
                } elseif ($_.'@odata.type' -ne '#microsoft.graph.servicePrincipal') { throw 'Unresolved owner type' }
            }
        } catch { $complete = $false }
        Write-OwnerList 'GroupOwner' $list.ToArray() $complete
    }
    function Get-DirectGroup([string]$Id, [switch]$OwnersOnly) {
        $relation = if ($OwnersOnly) { 'owners' } else { 'members' }
        $cacheKey = "$Id|$relation"
        if ($groupCache.ContainsKey($cacheKey)) { return $groupCache[$cacheKey] }
        $out = @{ Rows = @{}; State = 'Partial'; Kind = 'Group'; Label = '' }
        $groupCache[$cacheKey] = $out
        if ($state.Groups -ge 250) { $out.State = 'Capped'; return $out }
        $state.Groups++
        $detail = Get-GroupDetail $Id
        if (!$detail) { return $out }
        $out.Label = Get-ReviewLabel $detail.displayName
        if ($OwnersOnly) { $out.Label = if ($out.Label) { "$($out.Label) owners" } else { 'Group owners' } }
        if ($detail.visibility -eq 'HiddenMembership') {
            $out.Kind = 'HiddenGroup'
            $out.State = 'Hidden'
            return $out
        }
        if ('DynamicMembership' -in $detail.groupTypes) { $out.Kind = 'DynamicGroup' }
        elseif ('Unified' -in $detail.groupTypes) { $out.Kind = 'Microsoft365Group' }
        $out.State = 'Complete'
        try {
            Read-ReviewCollection -Path "/v1.0/groups/$Id/$relation" -Fields 'id,userType,accountEnabled' | ForEach-Object {
                $member = $_
                $uid = Get-CollectionId $member.id
                if (!$uid -or $uid -ne $member.id) { $out.State = 'Partial' }
                elseif (!$out.Rows.ContainsKey($uid)) {
                    if ($state.Edges + $out.Rows.Count -ge $MaxEdges) { $out.State = 'Capped'; throw 'Member limit' }
                    switch ($member.'@odata.type') {
                        '#microsoft.graph.group' { $out.Rows[$uid] = @{ Type = 'Group'; Id = $uid } }
                        '#microsoft.graph.user' {
                            $out.Rows[$uid] = @{ Type = 'User'; Id = $uid; User = $member }
                            if ($member.accountEnabled -isnot [bool] -or $member.userType -notin 'Member','Guest') { $out.State = 'Partial' }
                        }
                        default { $out.State = 'Partial' }
                    }
                }
            }
        } catch {
            if ($budget.Stop -or $out.State -eq 'Capped') { $out.State = 'Capped' }
            elseif ($_.Exception.Message -eq 'AccessDenied') { $out.State = 'Denied' }
            else { $out.State = 'Partial' }
        }
        $out
    }
    function Write-Membership([object[]]$Subjects) {
        $queue = [Collections.Generic.Queue[object]]::new()
        $visited = @{}
        foreach ($subject in $Subjects) {
            $id = Get-CollectionId $subject.Id
            if ($subject.Type -eq 'SharePointGroup') {
                if ($null -ne $subject.Members) {
                    $list = @{}
                    $complete = $subject.Members.Count -lt 201
                    foreach ($login in $subject.Members) {
                        if ($state.Edges -ge $MaxEdges -or $budget.Stop) { $complete = $false; break }
                        if ($login -match '^c:0(?:t\.c\|tenant|o\.c\|federateddirectoryclaimprovider)\|([0-9a-f-]{36})(_o)?$' -and
                            (Get-CollectionId $Matches[1])) {
                            $groupId = $Matches[1]
                            $groupPart = if ($Matches[2]) { 'GroupOwners' } else { 'Group' }
                            $member = Get-AccessFact 'Member'
                            $member.PrincipalType = 'Group'
                            $member.SubjectKey = Get-ReviewSubjectKey $TenantId $siteKey $groupPart $groupId
                            $queue.Enqueue(@{ Id = $groupId; Type = $groupPart; Depth = 2 })
                        } else {
                            $user = Get-UserEvidence ($login -replace '^i:0#\.f\|membership\|','')
                            if (!$user) { $complete = $false; continue }
                            $member = ConvertTo-AccountFact 'Member' $user $user.id
                        }
                        if ($list[$member.SubjectKey]) { continue }
                        $list[$member.SubjectKey] = $true
                        $member.Source = 'SharePointOnline'
                        $member.GroupKind = 'SharePointGroup'
                        $member.GroupKey = $subject.Key
                        $state.Edges++
                        [pscustomobject]$member
                    }
                    $row = Get-AccessFact 'GroupRoster'
                    $row.Source = 'SharePointOnline'
                    $row.GroupKind = 'SharePointGroup'
                    $row.GroupLabel = $subject.Label
                    $row.GroupKey = $subject.Key
                    $row.ExpectedCount = $list.Count
                    $row.RosterStatus = if ($complete) { 'Complete' } else { 'Partial' }
                    if (!$complete) { $row.Status = 'Partial' }
                    [pscustomobject]$row
                }
                continue
            }
            if (!$id -or $id -ne $subject.Id) { continue }
            if ($subject.Type -in 'Group','GroupOwners') { $queue.Enqueue(@{ Id = $id; Type = $subject.Type; Depth = 1 }) }
            elseif ($subject.Type -eq 'User') {
                $person = Get-UserEvidence $id
                $fact = ConvertTo-AccountFact 'Person' $person $id
                if (!$person -or $fact.AccountState -eq 'Unknown') { $fact.Status = 'Partial' }
                [pscustomobject]$fact
            }
            if ($budget.Stop) { break }
        }
        while ($queue.Count -and !$budget.Stop) {
            $node = $queue.Dequeue()
            $id = $node.Id
            if ($visited["$id|$($node.Type)"]) { continue }
            $visited["$id|$($node.Type)"] = $true
            $result = if ($node.Depth -gt $MaxDepth) { @{ Kind = 'Group'; State = 'Capped'; Rows = @{} } }
                else { Get-DirectGroup $id -OwnersOnly:($node.Type -eq 'GroupOwners') }
            $parent = Get-ReviewSubjectKey $TenantId $siteKey $node.Type $id
            # Older baselines expanded owner grants to every member. A named filter keeps a
            # comparison with them from reporting those people as removed or new.
            $population = if ($node.Type -eq 'GroupOwners') { 'GroupOwners' } else { '' }
            $status = $result.State
            $recorded = 0
            foreach ($entry in $result.Rows.Values) {
                if ($state.Edges -ge $MaxEdges) { $status = 'Capped'; break }
                $state.Edges++
                $recorded++
                if ($entry.Type -eq 'Group') {
                    $edge = Get-AccessFact 'Member'
                    $edge.SubjectKey = Get-ReviewSubjectKey $TenantId $siteKey 'Group' $entry.Id
                    $edge.PrincipalType = 'Group'
                    if (!$visited["$($entry.Id)|Group"]) { $queue.Enqueue(@{ Id = $entry.Id; Type = 'Group'; Depth = $node.Depth + 1 }) }
                } else { $edge = ConvertTo-AccountFact 'Member' $entry.User $entry.Id }
                $edge.GroupKey = $parent
                $edge.GroupKind = $result.Kind
                $edge.Filters = $population
                [pscustomobject]$edge
            }
            $row = Get-AccessFact 'GroupRoster'
            $row.GroupKey = $parent
            $row.GroupKind = $result.Kind
            $row.GroupLabel = $result.Label
            $row.Filters = $population
            $row.RosterStatus = $status
            if ($status -eq 'Complete') { $row.ExpectedCount = $recorded }
            else {
                $row.Status = if ($status -eq 'Capped') { 'Capped' } else { 'Partial' }
                $row.Reason = 'Membership is incomplete. Verify visibility, depth, account fields and the read budget.'
                $row.NextStep = 'Request a current scoped roster from the group administrator.'
            }
            [pscustomobject]$row
            if ($state.Edges -ge $MaxEdges -and $queue.Count) {
                Write-AccessGap 'Membership edge limit reached.' 'Review fewer groups or provide a scoped export.' 'Capped'
                break
            }
        }
    }

    # A directory name, mail nickname or Team title is never a site association.
    $siteKey = ''
    $allowed = @{}
    $inventory = @{}
    foreach ($item in $Sites) {
        $key = Get-CollectionId $item.SiteId
        if (!$key -or $item.TenantId -ne $TenantId.ToString() -or $item.IdentityStatus -ne 'Verified' -or
            $item.IsDeleted -in 'True','1' -or $item.IsPersonalSite -in 'True','1' -or $item.SiteType -match '^(SPSPERS|OneDrive)' -or
            ($item.SiteCollectionId -and $item.SiteCollectionId -ne $key)) { continue }
        $inventory[$key] = if (!$inventory.ContainsKey($key)) { $item }
    }
    if ($SiteId) {
        foreach ($id in $SiteId) {
            $key = Get-CollectionId $id
            if ($key -and $AccessContext.Sites.ContainsKey($id)) { $allowed[$key] = $true }
        }
    } else {
        foreach ($key in $inventory.Keys) { if ($inventory[$key]) { $allowed[$key] = $true } }
    }
    if (!$allowed.Count) {
        Write-AccessGap 'No verified site identities for directory review.' 'Collect site inventory or select a verified site ID.'
        return
    }
    $bySite = @{}
    foreach ($ref in $AccessContext.Subjects.Values) {
        $key = Get-CollectionId $ref.SiteId
        if (!$key -or !$allowed[$key]) { continue }
        if (!$bySite[$key]) { $bySite[$key] = [Collections.Generic.List[object]]::new() }
        $bySite[$key].Add($ref)
    }
    $policyIndex = @{}
    foreach ($item in $Policies) {
        $key = Get-CollectionId $item.SiteId
        if (!$key -or !$allowed[$key] -or $item.TenantId -ne $TenantId.ToString() -or !$item.ObservedAtUtc -or
            [datetimeoffset]$item.ObservedAtUtc -lt [datetimeoffset]::UtcNow.AddDays(-30) -or
            [datetimeoffset]$item.ObservedAtUtc -gt [datetimeoffset]::UtcNow -or $item.Status -notin 'Imported','Observed') { continue }
        if (!$policyIndex[$key]) { $policyIndex[$key] = [Collections.Generic.List[object]]::new() }
        $policyIndex[$key].Add($item)
    }
    if ($allowed.Count -gt 25) {
        Write-AccessGap 'Only the first 25 sites in this batch can be verified.' 'Select up to 25 site IDs. Sites with supplied group evidence were considered first.' 'Capped'
    }
    $order = @($allowed.Keys | Sort-Object @{Expression={if ($bySite[$_] -or $policyIndex[$_]) { 0 } else { 1 }}}, { $_ } | Select-Object -First 25)
    foreach ($siteKey in $order) {
        if ($budget.Stop) {
            Write-AccessGap 'Remaining owner and membership checks were not performed.' 'Repeat a smaller selection.'
            continue
        }
        $item = $inventory[$siteKey]
        $facts = $policyIndex[$siteKey]
        $channel = $item.SiteType -match '^TEAMCHANNEL' -or @($facts | Where-Object { $_.SiteKind -match 'Channel' }).Count
        $groups = @(@($item.GroupId) + @($facts | ForEach-Object { $_.GroupId }) |
            Where-Object { $_ -and (Get-CollectionId $_) -eq $_ } | Sort-Object -Unique)
        if ($channel) {
            Write-AccessGap 'Channel site. Parent Team owners are not channel owners.' 'Supply the private or shared channel owner roster from Teams.' 'Unverified'
        } elseif ($groups.Count -eq 1) {
            Write-GroupOwners $groups[0]
        } elseif ($groups.Count -gt 1) {
            Write-AccessGap 'Conflicting connected group IDs.' 'Confirm the current group against the site collection ID.'
        }
        if ($AccessContext.Primary[$siteKey]) {
            $primaryAdmin = Get-UserEvidence $AccessContext.Primary[$siteKey]
            if ($primaryAdmin) { Write-OwnerList 'PrimaryAdmin' @($primaryAdmin) $true }
            else { Write-AccessGap 'Primary administrator account unresolved.' 'Verify the primary administrator in SharePoint.' }
        }
        if ($AccessContext.Admins.ContainsKey($siteKey)) {
            $admins = $AccessContext.Admins[$siteKey]
            $resolved = @(foreach ($login in $admins.Users) { Get-UserEvidence $login })
            Write-OwnerList 'SiteAdmin' $resolved ($admins.Complete -and $resolved.Count -eq $admins.Users.Count)
        }
        if ($item.OwnerPrincipalName -and $item.OwnerStatus -eq 'Reported') {
            $primary = Get-UserEvidence $item.OwnerPrincipalName
            if ($primary) {
                $person = ConvertTo-AccountFact 'Owner' $primary $primary.id
                $person.OwnerRole = 'Reported'
                $person.Reason = 'Account state checked for the usage report contact. The current owner role is unverified.'
                [pscustomobject]$person
            } else {
                Write-AccessGap 'The reported owner account could not be verified.' 'Confirm the account ID and User.Read.All or supply a dated roster.'
            }
        }
        if ($bySite[$siteKey]) { Write-Membership $bySite[$siteKey].ToArray() }
        if ($budget.Stop) { Write-AccessGap 'This directory review did not finish.' 'Repeat for fewer sites with sufficient time and request budget.' }
    }
}
