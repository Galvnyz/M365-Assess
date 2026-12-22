# Historical observations can order an automatic scan. Never copy them into
# current grants, use them as targets or assume a link still works.
function Get-SharePointPriorSignals {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$BaselineRoot, [Parameter(Mandatory)][guid]$TenantId)

    if ($TenantId -eq [guid]::Empty -or !(Test-Path -LiteralPath $BaselineRoot -PathType Container)) { return }
    $previous = Get-ChildItem -LiteralPath $BaselineRoot -Directory -Filter "auto_*_$TenantId" -ErrorAction Stop |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (!$previous -or ($previous.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return }
    $file = Join-Path -Path $previous.FullName -ChildPath '_SharePoint-Review.json'
    if (!(Test-Path -LiteralPath $file -PathType Leaf)) { return }
    $info = Get-Item -LiteralPath $file -ErrorAction Stop
    if (($info.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $info.Length -gt 32MB) { return }
    $before = Get-Content -LiteralPath $file -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable -DateKind String -ErrorAction Stop
    if ($before.SchemaVersion -ne 1 -or $before.TenantId -ne $TenantId.ToString() -or $before.Status -notin 'Complete','Partial' -or
        $before.Routes -isnot [Collections.IDictionary] -or $before.Scopes -isnot [Collections.IDictionary]) { return }
    foreach ($route in $before.Routes.Values) {
        if ($route.Site -isnot [string] -or !($route.Site -as [guid]) -or $route.Group -notmatch '^[0-9a-f]{64}\z') { continue }
        $scope = $before.Scopes[$route.Group]
        if ($scope.Status -notin 'Comparable','LimitedSource','UnclearRoutes' -or !$scope.When -or $route.Unclear) { continue }
        if ($route.LinkScope -notin 'anonymous','organization' -and ($route.Broad -isnot [bool] -or !$route.Broad)) { continue }
        [pscustomobject]@{
            TenantId = $TenantId.ToString(); SiteId = $route.Site; Kind = 'Previous'; Status = 'Observed'
            ObservedAtUtc = $scope.When; GeneratedUtc = $before.CapturedUtc; ExpiresUtc = $route.ExpiresUtc
            LinkScope = $route.LinkScope; Broad = $route.Broad
        }
    }
}

# Keep operational access routes out of the CheckId baseline. No customer labels,
# titles, account names, links, raw subjects, filenames or export ordinals survive.
function Get-SharePointReviewSnapshot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$AssessmentFolder,
        [Parameter(Mandatory)][string]$BaselineFolder,
        [Parameter(Mandatory)][guid]$TenantId,
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$SummaryResults
    )
    if ($TenantId -eq [guid]::Empty) { throw 'SharePoint review requires a tenant GUID.' }
    $manifestPath = Join-Path -Path $BaselineFolder -ChildPath 'manifest.json'
    if (Test-Path -LiteralPath $manifestPath -PathType Leaf) {
        $manifest = Get-Content -LiteralPath $manifestPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        $binding = if ($manifest.TenantGuid) { $manifest.TenantGuid } else { $manifest.TenantId -as [guid] }
        if ($binding -and $binding -ne $TenantId) { throw 'SharePoint baseline tenant mismatch.' }
    }
    $snapshot = @{
        SchemaVersion = 1; TenantId = $TenantId.ToString(); Status = 'Unavailable'
        CapturedUtc = [datetime]::UtcNow.ToString('o')
        Scopes = @{}; Routes = @{}; Sites = @{}; Context = @{}
    }
    $name = '31b-SharePoint-Review.csv'
    $review = @($SummaryResults | Where-Object FileName -EQ $name)
    $path = Join-Path -Path $AssessmentFolder -ChildPath $name
    if ($review.Count -ne 1 -or $review[0].Status -notin 'Complete','Partial' -or
        -not (Test-Path -LiteralPath $path -PathType Leaf)) { return $snapshot }
    $rows = @(Import-Csv -LiteralPath $path -ErrorAction Stop)
    if ($rows.Count -eq 0) { return $snapshot }
    $snapshot.Status = if ($review[0].Status -eq 'Complete' -and $review[0].Items -eq $rows.Count) { 'Complete' } else { 'Partial' }

    function Get-ReviewDigest([string[]]$Parts) {
        [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes(($Parts -join [char]0))))
    }

    $rank = @{Read=1; Write=2; Owner=3}
    $visibleLibraries = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($row in $rows) {
        if ($row.Kind -eq 'Coverage' -and $row.ScopeType -eq 'Library' -and
            $row.Source -eq 'GraphDrivePermissions' -and $row.Status -eq 'CallerLimited') {
            $null = $visibleLibraries.Add("$($row.SiteId)|$($row.LibraryId)|$($row.Filters)")
        }
    }
    foreach ($row in $rows) {
        if ($row.TenantId -and $row.TenantId -ne $TenantId) { throw 'SharePoint review tenant mismatch.' }
        if ($row.Status -in 'Duplicate','Excluded') { continue }
        $limited = $row.Status -notin 'Observed','Imported','CallerLimited','Complete' -or
            $row.Capped -notin '','False','0',$null -or $row.Failed -notin '','0',$null
        if ($limited) { $snapshot.Status = 'Partial' }
        if ($row.Kind -notin 'Grant','Snapshot','Policy') { continue }
        $siteParts = $row.SiteId -split ','
        $siteGuid = if ($siteParts.Count -eq 3) { $siteParts[1] -as [guid] } else { $row.SiteId -as [guid] }
        if (-not $siteGuid -or $siteGuid -eq [guid]::Empty -or $row.TenantId -ne $TenantId) {
            $snapshot.Status = 'Partial'
            continue
        }
        $site = $siteGuid.ToString()
        if (-not $snapshot.Sites.ContainsKey($site)) { $snapshot.Sites[$site] = @{} }
        $info = $snapshot.Sites[$site]
        # Independent site context may help an operator prioritize a review. It
        # never changes the identity of a path or establishes that access ended.
        if ($row.Kind -eq 'Policy') {
            $info.PolicyKey = Get-ReviewDigest -Parts @($row.SharingCapability,$row.DefaultLinkType,
                $row.RestrictedAccessControl,$row.RestrictedContentDiscovery)
            continue
        }
        if ($row.Kind -eq 'Snapshot') {
            if ($row.Owner) { $info.OwnerKey = Get-ReviewDigest -Parts @($TenantId,$row.Owner) }
            if ($row.UserCount -match '^\d{1,15}$') { $info.PermissionedUsers = [long]$row.UserCount }
            continue
        }
        # A site sharing CSV is inherently incomplete. Like the Graph provider
        # it can confirm an observed path, never the disappearance of one.
        $graph = $row.Source -eq 'GraphDrivePermissions'
        $mode = if ($graph) { 'Graph' }
            elseif ($row.ReportType -eq 'Everyone detail' -and $row.PrincipalType -in 'Everyone','EEEU') { $row.PrincipalType }
            elseif ($row.ReportType -eq 'Site sharing') { 'SiteSharing' }
            elseif ($row.ReportType -eq 'Scoped assignment') { 'Assignment' }
            else { $snapshot.Status = 'Partial'; continue }
        $library = if ($graph) { $row.LibraryId } else { '' }
        $group = Get-ReviewDigest -Parts @($TenantId,$site,$mode,$library)
        $filter = Get-ReviewDigest -Parts @($row.Filters,$row.Workload,$row.ReportType,$row.RowLimit)
        $when = if ($row.ObservedAtUtc) { $row.ObservedAtUtc } else { $row.GeneratedUtc }
        $date = [datetimeoffset]::MinValue
        $stamp = if ([datetimeoffset]::TryParse($when, [ref]$date)) { $date.UtcDateTime.ToString('o') } else { '' }
        if (-not $snapshot.Scopes.ContainsKey($group)) {
            $snapshot.Scopes[$group] = @{
                Filter = $filter; When = $stamp; Status = 'Comparable'
                CanVerifyAbsence = ($mode -in 'EEEU','Everyone')
            }
        }
        $scope = $snapshot.Scopes[$group]
        if (-not $stamp -or $date -gt [datetimeoffset]::UtcNow -or $date -lt [datetimeoffset]::UtcNow.AddDays(-30)) {
            $scope.Status = 'MissingOrStaleDate'
        } elseif ($scope.When -ne $stamp -or $scope.Filter -ne $filter) {
            $scope.Status = 'MixedSources'
        }
        # Other sites can be compared after one source is cut short, never this one.
        if ($limited) { $scope.Status = 'LimitedSource' }
        if ($graph -and -not $visibleLibraries.Contains("$($row.SiteId)|$($row.LibraryId)|$($row.Filters)")) {
            $scope.Status = 'MissingLibraryCoverage'
        }
        if (-not $row.ScopeId -or -not $row.PrincipalType -or $row.PrincipalType -in 'Unknown','Unresolved' -or
            ($row.PrincipalType -notin 'Everyone','EEEU','Link' -and -not $row.PrincipalId) -or
            ($row.PrincipalType -eq 'Link' -and -not $row.GrantId) -or
            ($mode -in 'Everyone','EEEU' -and -not $row.GrantId -and -not $row.ParentId -and $row.Inheritance -ne 'Direct') -or
            ($row.Inheritance -eq 'Indirect' -and -not $row.ParentId) -or
            ($graph -and (-not $row.GrantId -or -not $row.LibraryId))) {
            $scope.Status = 'AmbiguousIdentity'
            continue
        }
        # ScopeId is the granting scope. Many inherited items can share it.
        $subject = Get-ReviewDigest -Parts @($TenantId,$site,$row.WebId,$row.LibraryId,$row.ScopeId,$row.PrincipalType,$row.PrincipalId)
        $key = Get-ReviewDigest -Parts @($group,$subject,$row.GrantId,$row.ParentId,$row.Inheritance)
        $role = switch ($row.Role) {
            { $_ -in 'Read','View','Viewer','View Only' } { 'Read' }
            { $_ -in 'Write','Edit','Contribute','Contributor' } { 'Write' }
            { $_ -in 'Owner','Full Control','FullControl' } { 'Owner' }
            default { 'Unknown' }
        }
        $link = if ($row.LinkScope -in 'anonymous','organization','users','existingAccess') { $row.LinkScope } else { '' }
        $unclear = $role -eq 'Unknown' -or ($row.PrincipalType -eq 'Link' -and -not $link)
        $previous = $snapshot.Routes[$key]
        if ($previous) {
            $unclear = $unclear -or $previous.Unclear -or $previous.LinkScope -ne $link -or
                (!$graph -and $previous.Role -ne $role)
            # Graph lists each role of one permission. The highest one decides the access.
            if ($graph -and !$unclear -and $rank[$previous.Role] -gt $rank[$role]) { $role = $previous.Role }
        }
        # One unclear grant says nothing about the others in its library. Only a
        # missing route needs every grant in the scope to be clear.
        if ($unclear -and $scope.Status -eq 'Comparable') { $scope.Status = 'UnclearRoutes' }
        # Count other routes for the same subject even when the scope differs.
        $actor = if ($row.SubjectKey -match '^[0-9a-f]{64}$') { Get-ReviewDigest -Parts @($TenantId,$site,$row.SubjectKey) }
            else { $subject }
        $snapshot.Routes[$key] = @{
            Site = $site; Group = $group; Subject = $actor; Role = $role; LinkScope = $link; Unclear = $unclear
            Broad = ($row.PrincipalType -in 'Everyone','EEEU')
            ExpiresUtc = if ($link -and $row.ExpiresUtc) {
                $expiry = [datetimeoffset]::MinValue
                if ([datetimeoffset]::TryParse($row.ExpiresUtc, [ref]$expiry)) { $expiry.UtcDateTime.ToString('o') }
                else { [datetime]::MinValue.ToString('o') }
            }
            IsGroup = ($row.PrincipalType -in 'Group','SharePointGroup' -and $row.SubjectKey -match '^[0-9a-f]{64}$')
        }
    }
    # A site policy, a verified owner list and a grant can change independently.
    # Hash comparable facts, never identities, labels or source filenames.
    $contextRows = @{}
    foreach ($row in $rows) {
        if ($row.Kind -notin 'Owner','OwnerRoster','Policy' -or $row.Status -in 'Duplicate','Excluded') { continue }
        $type = if ($row.Kind -eq 'Policy') { 'SitePolicy' } else { $row.OwnerRole }
        if ($type -notin 'SitePolicy','GroupOwner','ChannelOwner','SiteAdmin','PrimaryAdmin') { continue }
        $parts = $row.SiteId -split ','
        $id = if ($parts.Count -eq 3) { $parts[1] -as [guid] } else { $row.SiteId -as [guid] }
        if (!$id -or $id -eq [guid]::Empty -or $row.TenantId -ne $TenantId.ToString()) { continue }
        $site = $id.ToString()
        $key = Get-ReviewDigest -Parts @($TenantId,$site,$type)
        if (!$contextRows[$key]) {
            $contextRows[$key] = @{
                Site=$site; Type=$type; When=$row.ObservedAtUtc; Source=$row.Source; Filters=$row.Filters
                Count=0; Valid=$true; Facts=@{}
            }
        }
        $entry = $contextRows[$key]
        if ($row.ObservedAtUtc -ne $entry.When -or $row.Source -ne $entry.Source -or $row.Filters -ne $entry.Filters -or
            $row.Status -notin 'Observed','Imported' -or $row.Capped -notin '','False','0',$null) {
            $entry.Valid = $false
        }
        if ($row.Kind -eq 'Policy') {
            $entry.Count++
            foreach ($property in 'SharingCapability','DefaultLinkType','DefaultLinkPermission','DomainRestriction',
                'RestrictedContentDiscovery','RestrictedAccessControl','RestrictedSharePointSearch','MembersCanShare',
                'OverrideGuestExpiry','OverrideLinkExpiry','LinkExpiryDays','GuestExpiryDays','SiteSensitivity','LockState',
                'ArchiveStatus','DlpMode','DlpScope','SiteKind','GroupId') {
                if ($row.$property -and $row.$property -ne 'Unknown') { $entry.Facts[$property] = $row.$property }
            }
            if (!$entry.Facts.Count) { $entry.Valid = $false }
        } elseif ($row.Kind -eq 'OwnerRoster') {
            $entry.Count++
            $entry.Valid = $entry.Valid -and $row.RosterStatus -eq 'Complete' -and $row.ExpectedCount -match '^\d{1,7}$'
            $entry.Expected = $row.ExpectedCount
        } else {
            if ($row.SubjectKey -notmatch '^[0-9a-f]{64}$' -or $row.AccountState -notin 'Enabled','Disabled','Deleted' -or
                ($entry.Facts[$row.SubjectKey] -and $entry.Facts[$row.SubjectKey] -ne $row.AccountState)) {
                $entry.Valid = $false
                continue
            }
            $entry.Facts[$row.SubjectKey] = $row.AccountState
        }
    }
    foreach ($key in $contextRows.Keys) {
        $entry = $contextRows[$key]
        $when = [datetimeoffset]::MinValue
        $stamp = if ([datetimeoffset]::TryParse($entry.When,[ref]$when)) { $when.UtcDateTime.ToString('o') } else { '' }
        $policy = $entry.Type -eq 'SitePolicy'
        $fields = @($entry.Facts.Keys | Sort-Object)
        $provider = if ($entry.Source -in 'GraphDirectory','SharePointOnline') { $entry.Source } else { 'Import' }
        $snapshot.Context[$key] = @{
            Site=$entry.Site; Type=$entry.Type; When=$stamp
            Valid=($entry.Valid -and $entry.Count -eq 1 -and ($policy -or [int]$entry.Expected -eq $fields.Count) -and
                $when -ge [datetimeoffset]::UtcNow.AddDays(-30) -and $when -le [datetimeoffset]::UtcNow)
            Scope=Get-ReviewDigest -Parts @($provider,$entry.Filters,$(if ($policy) { $fields -join '|' }))
            Value=Get-ReviewDigest -Parts (@($TenantId,$entry.Site) + @(foreach ($field in $fields) { $field; $entry.Facts[$field] }))
        }
    }
    # Reconstruct only comparable, tenant-bound paths. The persisted snapshot
    # contains hashes of subjects, group chains and scopes, never member lists.
    $lists = @{}
    foreach ($r in $rows) {
        if ($r.Kind -notin 'GroupRoster','Member' -or $r.GroupKey -notmatch '^[0-9a-f]{64}$') { continue }
        $siteKey = ([string]$r.SiteId -split ',')
        $siteKey = if ($siteKey.Count -eq 3) { $siteKey[1] } else { $siteKey[0] }
        if ($r.TenantId -ne $TenantId -or $siteKey -notin $snapshot.Sites.Keys) { continue }
        $id = Get-ReviewDigest -Parts @($TenantId,$siteKey,$r.GroupKey)
        if (!$lists[$id]) {
            $lists[$id] = @{ Count = 0; Members = @{}; Valid = $true; When = $r.ObservedAtUtc; Source = $r.Source; Filters = $r.Filters }
        }
        $list = $lists[$id]
        if ($r.Source -ne $list.Source -or $r.Filters -ne $list.Filters -or $r.ObservedAtUtc -ne $list.When -or !$r.ObservedAtUtc -or
            $r.Status -notin 'Observed','Imported' -or $r.Capped -notin '','0','False',$null) { $list.Valid = $false }
        if ($r.Kind -eq 'GroupRoster') {
            $list.Count++
            $list.Valid = $list.Valid -and $r.RosterStatus -eq 'Complete' -and $r.ExpectedCount -match '^\d{1,7}$'
            $list.Expected = $r.ExpectedCount
        } elseif ($r.SubjectKey -match '^[0-9a-f]{64}$' -and $r.PrincipalType -in 'User','Guest','Group','SharePointGroup','ExternalParticipant') {
            $member = Get-ReviewDigest -Parts @($TenantId,$siteKey,$r.SubjectKey)
            if ($list.Members.ContainsKey($member) -and $list.Members[$member] -ne $r.PrincipalType) { $list.Valid = $false }
            $list.Members[$member] = $r.PrincipalType
        } else { $list.Valid = $false }
    }
    $edgeCount = 0
    foreach ($grant in @($snapshot.Routes.Keys | Sort-Object)) {
        $root = $snapshot.Routes[$grant]
        if (!$root.IsGroup) { continue }
        $origin = $snapshot.Scopes[$root.Group]
        $group = Get-ReviewDigest -Parts @('Membership',$grant)
        $rootStatus = if ($origin.Status -ne 'UnclearRoutes') { $origin.Status }
            elseif ($root.Unclear) { 'UnclearGrant' }
            else { 'Comparable' }
        $scope = @{
            Status = $rootStatus; When = $origin.When; Last = $origin.When
            CanVerifyAbsence = $true; Filter = $origin.Filter; Dimension = 'Membership'
        }
        $snapshot.Scopes[$group] = $scope
        $queue = [Collections.Generic.Queue[object]]::new()
        $queue.Enqueue(@($root.Subject))
        $sources = @{}
        while ($queue.Count) {
            $chain = $queue.Dequeue()
            $parent = $chain[-1]
            $list = $lists[$parent]
            if (!$list -or !$list.Valid -or $list.Count -ne 1 -or $list.Members.Count -ne [int]$list.Expected) {
                $scope.Status = 'UnverifiedMembership'
                continue
            }
            $observed = [datetimeoffset]::MinValue
            if (![datetimeoffset]::TryParse($list.When,[ref]$observed) -or $observed -lt [datetimeoffset]::UtcNow.AddDays(-30) -or
                $observed -gt [datetimeoffset]::UtcNow) { $scope.Status = 'UnverifiedMembership'; continue }
            $when = $observed.UtcDateTime.ToString('o')
            if ($when -lt $scope.When) { $scope.When = $when }
            if ($when -gt $scope.Last) { $scope.Last = $when }
            $provider = if ($list.Source -in 'GraphDirectory','SharePointOnline') { $list.Source } else { 'Roster' }
            $sources[(Get-ReviewDigest -Parts @($provider,$list.Filters))] = $true
            foreach ($subject in $list.Members.Keys) {
                if (++$edgeCount -gt 10000) { $scope.Status = 'PathLimit'; break }
                if ($list.Members[$subject] -in 'Group','SharePointGroup') {
                    if ($chain.Count -ge 8 -or $subject -in $chain) { $scope.Status = 'UnverifiedMembership'; continue }
                    $queue.Enqueue(@($chain) + $subject)
                } else {
                    $pathKey = Get-ReviewDigest -Parts (@($grant,$subject) + $chain)
                    $snapshot.Routes[$pathKey] = @{
                        Site = $root.Site; Group = $group; Subject = $subject; Role = $root.Role; LinkScope = ''
                    }
                }
            }
            if ($edgeCount -gt 10000) { break }
        }
        $scope.Filter = Get-ReviewDigest -Parts (@($origin.Filter) + @($sources.Keys | Sort-Object))
    }
    return $snapshot
}

function Save-SharePointReviewBaseline {
    <#
    .SYNOPSIS
        Save minimized access routes alongside a named or automatic baseline.
    .DESCRIPTION
        Replacing a label also records unavailable data so stale routes cannot be reused.
    .EXAMPLE
        Save-SharePointReviewBaseline -AssessmentFolder $work -BaselineFolder $saved -TenantId $id -SummaryResults $results
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$AssessmentFolder,
        [Parameter(Mandatory)][string]$BaselineFolder,
        [Parameter(Mandatory)][guid]$TenantId,
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$SummaryResults
    )
    $snapshot = Get-SharePointReviewSnapshot @PSBoundParameters
    $file = Join-Path -Path $BaselineFolder -ChildPath '_SharePoint-Review.json'
    $snapshot | ConvertTo-Json -Depth 6 -Compress | Set-Content -LiteralPath $file -Encoding utf8 -ErrorAction Stop
}

function Compare-SharePointReviewBaseline {
    <#
    .SYNOPSIS
        Compare compatible observations of SharePoint grants, preserving evidence gaps.
    .DESCRIPTION
        A removed route describes only one assignment for one subject and scope.
        An omitted site, expired activity window or caller-limited read is insufficient.
        An incomplete review still confirms paths that both reviews recorded.
    .EXAMPLE
        Compare-SharePointReviewBaseline -AssessmentFolder $work -BaselineFolder $saved -TenantId $id -SummaryResults $results
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][string]$AssessmentFolder,
        [Parameter(Mandatory)][string]$BaselineFolder,
        [Parameter(Mandatory)][guid]$TenantId,
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$SummaryResults
    )

    function New-ReviewChange([string]$Status,[string]$Reason) {
        [pscustomobject]@{
            Kind = 'Change'; SiteId = ''; Status = $Status; Reason = $Reason
            NextStep = 'Repeat the same site, library and report selection with a fresh, complete export. Check filters and caller access.'
            ObservedAtUtc = ''; PreviousUtc = ''; RouteKey = ''; PreviousRole = ''; Role = ''
            PreviousLinkScope = ''; LinkScope = ''; OtherRoutes = $null; Dimension = 'Grant'
        }
    }

    $current = Get-SharePointReviewSnapshot @PSBoundParameters
    $file = Join-Path -Path $BaselineFolder -ChildPath '_SharePoint-Review.json'
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        New-ReviewChange -Status NotComparable -Reason 'No SharePoint review in this baseline.'
        return
    }
    try {
        $before = Get-Content -LiteralPath $file -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable -DateKind String -ErrorAction Stop
        if ($before.SchemaVersion -ne 1 -or $before.Routes -isnot [Collections.IDictionary] -or
            $before.Scopes -isnot [Collections.IDictionary] -or -not $before.TenantId) { throw 'Invalid baseline' }
        # Snapshot exports can be a month apart. Judge freshness when each
        # assessment captured the data. Legacy files lack a trusted run date.
        $captured = [datetimeoffset]::UtcNow
        if ($before.Contains('CapturedUtc') -and
            ($before.CapturedUtc -notmatch '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{7}Z\z' -or
             ![datetimeoffset]::TryParse($before.CapturedUtc,[ref]$captured) -or $captured -gt [datetimeoffset]::UtcNow)) {
            throw 'Invalid baseline time'
        }
        foreach ($key in $before.Routes.Keys) {
            $route = $before.Routes[$key]
            $scope = $before.Scopes[$route.Group]
            if ($key -notmatch '^[0-9a-f]{64}\z' -or -not ($route.Site -as [guid]) -or $route.Role -isnot [string] -or
                $route.LinkScope -isnot [string] -or $scope.When -isnot [string] -or
                $route.Role -notin 'Read','Write','Owner','Unknown' -or
                $route.LinkScope -notin '','anonymous','organization','users','existingAccess' -or
                -not $scope -or ($scope.When -and $scope.When -notmatch '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{7}Z\z')) {
                throw 'Invalid route'
            }
        }
    } catch {
        New-ReviewChange -Status NotComparable -Reason 'Invalid or unsupported SharePoint review baseline.'
        return
    }
    if ($before.TenantId -ne $TenantId) { throw 'SharePoint baseline tenant mismatch.' }
    # Older snapshots lack the optional context section. Their grant comparison
    # remains usable. Never translate an owner or discovery change into a fix.
    if ($before.Context -is [Collections.IDictionary]) {
        $labels = @{ SitePolicy='Site policy'; GroupOwner='Group owners'; ChannelOwner='Channel owners'
            SiteAdmin='Site administrators'; PrimaryAdmin='Primary administrator' }
        $contextKeys = @($current.Context.Keys) + @($before.Context.Keys) | Sort-Object -Unique
        foreach ($key in $contextKeys) {
            $prior = $before.Context[$key]
            $now = $current.Context[$key]
            $item = if ($now) { $now } else { $prior }
            if ($key -notmatch '^[0-9a-f]{64}\z' -or $item.Type -notin $labels.Keys -or !($item.Site -as [guid])) { continue }
            $change = New-ReviewChange -Status CoverageChanged -Reason 'The site context is missing or the source, properties or roster coverage changed.'
            $change.SiteId = ([guid]$item.Site).ToString()
            $change.Dimension = $labels[$item.Type]
            $change.RouteKey = $key
            $change.ObservedAtUtc = $now.When
            $priorTime = [datetimeoffset]::MinValue
            if ([datetimeoffset]::TryParse([string]$prior.When,[ref]$priorTime)) {
                $change.PreviousUtc = $priorTime.UtcDateTime.ToString('o')
            }
            if ($prior.Valid -eq $true -and $now.Valid -eq $true -and $prior.Scope -eq $now.Scope -and
                $prior.Type -eq $now.Type -and $prior.Site -eq $now.Site -and $prior.Value -match '^[0-9a-f]{64}\z' -and
                $before.Status -eq 'Complete' -and $current.Status -eq 'Complete') {
                if ($priorTime -lt $captured.AddDays(-30) -or $priorTime -gt $captured -or $now.When -le $change.PreviousUtc) {
                    $change.Status = 'NotComparable'
                    $change.Reason = 'The prior site observation is stale or the evidence was reused.'
                } elseif ($prior.Value -eq $now.Value) { continue }
                else {
                    $change.Status = 'ContextChanged'
                    $change.Reason = if ($item.Type -eq 'SitePolicy') {
                        'A site setting changed. Review the current policy and permissions independently.'
                    } else {
                        'The verified owner list or account state changed. Confirm the responsible owner and backup.'
                    }
                    $change.NextStep = 'Compare both dated source records. This change cannot verify removal of a grant.'
                }
            }
            $change
        }
    }
    if ($current.Status -eq 'Unavailable' -or $before.Status -eq 'Unavailable' -or
        ($before.Routes.Count -eq 0 -and $current.Routes.Count -eq 0)) {
        New-ReviewChange -Status NotComparable -Reason 'Current or previous review lacks usable grant evidence.'
        return
    }
    $roleRank = @{Read=1; Write=2; Owner=3}
    $reachRank = @{existingAccess=0; users=1; organization=2; anonymous=3}
    $counts = @{}
    foreach ($route in $current.Routes.Values) { $counts[$route.Subject]++ }
    # One capped site leaves a whole review partial. A grant that both reviews
    # recorded in fully read scopes can still be compared. Its absence cannot,
    # because the missing part of the review could hold it.
    $partial = $current.Status -ne 'Complete' -or $before.Status -ne 'Complete'
    $keys = @($before.Routes.Keys) + @($current.Routes.Keys) | Sort-Object -Unique
    foreach ($key in $keys) {
        $old = $before.Routes[$key]
        $new = $current.Routes[$key]
        $route = if ($new) { $new } else { $old }
        $left = $before.Scopes[$route.Group]
        $right = $current.Scopes[$route.Group]
        $change = New-ReviewChange -Status NotComparable -Reason 'Coverage was incomplete, capped, denied or excluded.'
        $change.RouteKey = $key
        if ($left.Dimension -eq 'Membership' -or $right.Dimension -eq 'Membership') { $change.Dimension = 'Membership' }
        $change.SiteId = ([guid]$route.Site).ToString()
        $change.PreviousUtc = $left.When
        $change.ObservedAtUtc = $right.When
        $change.PreviousRole = $old.Role
        $change.Role = $new.Role
        $change.PreviousLinkScope = $old.LinkScope
        $change.LinkScope = $new.LinkScope
        $change.OtherRoutes = [int]$counts[$route.Subject] - [int][bool]$new

        if ($partial -and (-not $new -or -not $old)) {
            $change.Status = 'CoverageChanged'
        } elseif (-not $left -or -not $right) {
            $change.Status = 'CoverageChanged'
            $change.Reason = 'Site, library, principal population or report source is missing from one review.'
        } elseif ($left.Filter -ne $right.Filter) {
            $change.Status = 'CoverageChanged'
            $change.Reason = 'The filters or caller changed between reviews.'
        } elseif ($left.Status -eq 'MissingLibraryCoverage' -or $right.Status -eq 'MissingLibraryCoverage') {
            $change.Status = 'CoverageChanged'
            $change.Reason = 'Library coverage is missing for one or both Graph observations.'
        } elseif ($left.Status -eq 'LimitedSource' -or $right.Status -eq 'LimitedSource') {
            $change.Status = 'CoverageChanged'
        } elseif ($left.Status -notin 'Comparable','UnclearRoutes' -or $right.Status -notin 'Comparable','UnclearRoutes' -or
            $old.Unclear -or $new.Unclear -or
            ((-not $new -or -not $old) -and 'UnclearRoutes' -in $left.Status,$right.Status)) {
            $change.Reason = 'The snapshot contains ambiguous grants, unknown privileges, mixed observations or stale dates.'
        } elseif (-not $left.When -or -not $right.When -or $right.When -le $left.When -or
            ($left.Last -and $right.When -le $left.Last) -or [datetimeoffset]$left.When -lt $captured.AddDays(-30) -or
            [datetimeoffset]$left.When -gt $captured) {
            $change.Reason = 'The observation was stale or unavailable at capture, or the new evidence is no newer than the baseline.'
        } elseif (-not $new -or -not $old) {
            if ($left.CanVerifyAbsence -ne $true -or $right.CanVerifyAbsence -ne $true) {
                $change.Reason = 'Caller-limited or site sharing evidence cannot verify absence.'
            } elseif ($new) {
                $change.Status = 'New'
                $change.Reason = 'A new granting route appears in the same report scope.'
            } else {
                $change.Status = 'Removed'
                $change.Reason = 'This route is absent from a newer, comparable detailed permissions snapshot.'
            }
        } else {
            $privilege = $roleRank[$new.Role] - $roleRank[$old.Role]
            $reach = $reachRank[$new.LinkScope] - $reachRank[$old.LinkScope]
            if ([bool]$new.LinkScope -ne [bool]$old.LinkScope -or ($privilege * $reach) -lt 0) {
                $change.Reason = 'Link scope is missing or access dimensions changed in opposite directions.'
            } else {
                $change.Status = if ($privilege -gt 0 -or $reach -gt 0) { 'Expanded' }
                    elseif ($privilege -lt 0 -or $reach -lt 0) { 'Narrowed' }
                    else { 'Persistent' }
                $change.Reason = 'Compared the same subject, granting scope and route in two fresh observations.'
                if ($partial) { $change.Reason += ' A review was incomplete elsewhere, so other paths can be missing.' }
            }
        }
        if ($change.Dimension -eq 'Membership' -and $change.Status -eq 'Removed') {
            $change.Reason = 'One membership path disappeared from newer complete rosters. The group grant remains. Check the other paths for this account.'
        }
        if ($change.Status -in 'Removed','Narrowed') {
            $change.NextStep = 'Verify remaining routes for this subject, including group and direct grants, before closing the review.'
        } elseif ($change.Status -in 'New','Expanded','Persistent') {
            $change.NextStep = 'Confirm the required role and audience with the site owner, then repeat the same permissions review.'
        }
        $change
    }
}
