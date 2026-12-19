# Operator-supplied access facts have their own strict schema. An owner or
# membership list is never complete just because it has at least one row.
function ConvertTo-SharePointAccessRecord {
    param([Collections.IDictionary]$Raw, [Collections.IDictionary]$Data, [hashtable]$AccessContext)

    if (!$Data.ObservedAtUtc -or $Raw.AccessRecord -cnotin 'Owner','OwnerRoster','Member','GroupRoster','Assignment','Eligibility') {
        throw 'Unsupported access record'
    }
    $kind = $Raw.AccessRecord
    $Data.Kind = $kind
    $Data.ReportType = 'Access evidence'
    $Data.Reason = 'Administrator-supplied observation. Verify the source date and review scope.'
    if ($kind -in 'Owner','OwnerRoster') {
        if ($Raw.OwnerRole -cnotin 'SiteAdmin','GroupOwner','ChannelOwner','PrimaryAdmin','BusinessContact') { throw 'Owner role' }
        $Data.OwnerRole = $Raw.OwnerRole
    }
    if ($kind -in 'GroupRoster','Member') {
        if ($Raw.GroupKind -cnotin 'Group','SharePointGroup','DynamicGroup','HiddenGroup','Microsoft365Group') { throw 'Parent group' }
        $Data.GroupKind = $Raw.GroupKind
        $Data.GroupKey = Get-ReviewSubjectKey $Data.TenantId $Data.SiteId $Raw.GroupKind $Raw.GroupId
        if (!$Data.GroupKey) { throw 'Group ID' }
        $Data.GroupLabel = Get-ReviewLabel $Raw.GroupLabel
    }
    if ($kind -in 'OwnerRoster','GroupRoster') {
        if ($Raw.ExpectedCount -notmatch '^\d{1,7}$' -or $Raw.RosterStatus -cnotin 'Complete','Partial','Denied','Hidden') {
            throw 'Missing roster totals'
        }
        $Data.ExpectedCount = [int]$Raw.ExpectedCount
        $Data.RosterStatus = $Raw.RosterStatus
        return
    }
    $types = @('User','Guest','ExternalParticipant')
    if ($kind -in 'Member','Assignment') { $types += 'Group','SharePointGroup' }
    if ($Raw.PrincipalType -cnotin $types) { throw 'Unsupported principal' }
    $Data.PrincipalType = $Raw.PrincipalType
    $Data.SubjectKey = Get-ReviewSubjectKey $Data.TenantId $Data.SiteId $Raw.PrincipalType $Raw.PrincipalId
    if (!$Data.SubjectKey) { throw 'Principal ID' }
    $Data.PrincipalLabel = Get-ReviewLabel $Raw.PrincipalLabel
    if ($Raw.AccountState -and $Raw.AccountState -cnotin 'Enabled','Disabled','Deleted','Unknown') { throw 'Account state' }
    if ($Raw.PrincipalType -in 'User','Guest','ExternalParticipant') {
        $Data.AccountState = if ($Raw.AccountState) { $Raw.AccountState } else { 'Unknown' }
    }
    if ($kind -eq 'Eligibility') {
        if ($Raw.Eligibility -cnotin 'Eligible','Ineligible','Unknown') { throw 'RAC status' }
        $Data.Eligibility = $Raw.Eligibility
    }
    if ($kind -eq 'Assignment') {
        $Data.Kind = 'Grant'
        $Data.ReportType = 'Scoped assignment'
        foreach ($id in 'GrantId','ScopeId','ParentScopeId','WebId','LibraryId','ItemId') {
            if (!$Raw[$id]) { continue }
            $guid = [guid]::Empty
            if (![guid]::TryParseExact($Raw[$id],'D',[ref]$guid) -or $guid -eq [guid]::Empty) { throw 'Scope identifier' }
            $Data[$id] = $guid.ToString()
        }
        if (!$Data.ScopeId -or !$Data.GrantId -or $Raw.ScopeType -cnotin 'Site','Web','Library','Folder','File','Item' -or
            $Raw.Inheritance -cnotin 'Direct','Inherited','Unknown' -or ($Raw.Inheritance -eq 'Inherited' -and !$Data.ParentScopeId)) {
            throw 'Incomplete assignment'
        }
        $Data.PrincipalId = $Data.SubjectKey
        $Data.Role = Get-ReviewLabel $Raw.Role
        if (!$Data.Role) { throw 'Role' }
        $Data.ScopeType = $Raw.ScopeType
        $Data.Inheritance = $Raw.Inheritance
    }
    # Only a current assignment authorizes live expansion. An unrelated imported
    # member row must never seed a directory lookup.
    if ($AccessContext -and $Raw.PrincipalType -eq 'Group' -and $kind -eq 'Assignment' -and !$Data.Capped -and
        [datetimeoffset]$Data.ObservedAtUtc -ge [datetimeoffset]::UtcNow.AddDays(-30)) {
        $AccessContext.Subjects["$($Data.SiteId)|$($Data.SubjectKey)"] = @{
            SiteId = $Data.SiteId; Id = $Raw.PrincipalId; Type = 'Group'; Key = $Data.SubjectKey
        }
    }
}

function ConvertTo-SharePointSitePolicy {
    param([Collections.IDictionary]$Raw, [Collections.IDictionary]$Data)
    $allowed = @{
        SiteKind = @('Communication','Group','PrivateChannel','SharedChannel','Channel','Classic')
        DefaultLinkPermission = @('View','Edit','None','Inherit')
        DomainRestriction = @('None','AllowList','BlockList')
        RestrictedSharePointSearch = @('InScope','OutOfScope','Disabled','Unknown')
        DlpScope = @('Included','Excluded','Unknown')
        DlpMode = @('Enforced','Simulation','Disabled','Unknown')
        LockState = @('Unlock','ReadOnly','NoAccess','NoAdditions')
        ArchiveStatus = @('Active','Archived','Reactivating','RecentlyArchived','FullyArchived')
    }
    foreach ($field in $allowed.Keys) {
        if (!$Raw[$field]) { continue }
        if ($Raw[$field] -notin $allowed[$field]) { throw 'Unknown policy option' }
        $Data[$field] = $Raw[$field]
    }
    foreach ($field in 'OverrideGuestExpiry','OverrideLinkExpiry','MembersCanShare') {
        if (!$Raw[$field]) { continue }
        if ($Raw[$field] -notin 'True','False') { throw 'Invalid policy flag' }
        $Data[$field] = $Raw[$field] -eq 'True'
    }
    foreach ($field in 'GuestExpiryDays','LinkExpiryDays') {
        if (!$Raw[$field]) { continue }
        if ($Raw[$field] -notmatch '^\d{1,4}$') { throw 'Invalid expiry' }
        $Data[$field] = [int]$Raw[$field]
    }
    if ($Raw.GroupId) {
        $Data.GroupId = Get-SiteGuid -Value $Raw.GroupId
        if (!$Data.GroupId -or $Raw.GroupId.Contains(',') -or $Raw.SiteKind -ne 'Group') { throw 'Ambiguous connected group' }
    }
}
