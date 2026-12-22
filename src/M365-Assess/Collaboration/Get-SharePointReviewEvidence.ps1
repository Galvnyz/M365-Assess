function Get-SharePointReviewEvidence {
    <#
    .SYNOPSIS
        Inspect caller-visible sharing permissions in explicitly selected SharePoint libraries.
    .DESCRIPTION
        Serial, read-only metadata review using the current Graph connection. A non-owner
        can see only a subset of permissions. This cannot certify absence, resolve site
        roles or expand SharePoint group membership. For those questions have an authorized
        owner review Site permissions and supply a scoped role/group export separately.
        The site usage sharing CSV also omits Anyone links and group members.
    .PARAMETER SiteId
        Up to 25 composite Graph IDs (SharePoint hostname, site collection GUID, web GUID).
    .PARAMETER SiteUrl
        HTTPS site URLs resolved to composite IDs using the current Graph connection.
    .PARAMETER ExpectedCollections
        Collection GUIDs keyed by discovered URL. Protects against site address reuse.
    .PARAMETER ExpectedSiteUrls
        Visible inventory addresses keyed by composite Graph ID for discovered sites.
    .PARAMETER TenantId
        Expected tenant GUID, checked against the active Graph context before any request.
    .PARAMETER LibraryId
        Optional case-sensitive drive IDs. Only matching libraries in selected sites are read.
    .PARAMETER IncludeFiles
        Also inspect file permissions. No file contents, titles or sharing URLs are retained.
    .PARAMETER SkipInherited
        List each library once and read permissions only for its root and for items that
        Graph marks as having their own. The rest inherit, and are counted as skipped.
        If Graph does not mark them, every item is read as without this switch.
    .PARAMETER MaxItems
        Maximum new roots, folders and items examined, including skipped items.
    .PARAMETER MaxRequests
        Maximum Graph calls across all sites, including pages and retries.
    .PARAMETER MaxSeconds
        Wall-clock budget, checked before each Graph call, retry delay and item.
    .PARAMETER ResumeState
        Optional empty hashtable retained in memory by the caller. Pass the same table
        after interruption. Discovery is replayed, successful permission checks reused
        and incomplete pages retried. Start fresh to verify a remediation.
    .EXAMPLE
        Get-SharePointReviewEvidence -TenantId $tenant -SiteId $selectedSite -LibraryId $drive
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [ValidateNotNullOrEmpty()][ValidateCount(1, 25)][string[]]$SiteId,
        [ValidateNotNullOrEmpty()][ValidateCount(1, 25)][string[]]$SiteUrl,
        [hashtable]$ExpectedCollections = @{},
        [hashtable]$ExpectedSiteUrls = @{},
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TenantId,
        [ValidateCount(1, 50)][string[]]$LibraryId,
        [switch]$IncludeFiles,
        [switch]$SkipInherited,
        [ValidateRange(1, 20000)][int]$MaxItems = 500,
        [ValidateRange(1, 25000)][int]$MaxRequests = 1000,
        [ValidateRange(1, 1800)][int]$MaxSeconds = 120,
        [hashtable]$ResumeState = @{},
        [hashtable]$AccessContext
    )

    . (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')
    . (Join-Path $PSScriptRoot 'SharePointReviewGraph.ps1')
    if (($SiteId.Count + $SiteUrl.Count) -notin 1..25) { throw 'Select one to 25 site URLs or IDs.' }
    $addresses = [ordered]@{}
    foreach ($url in $SiteUrl) {
        $address = ConvertTo-ReviewSiteAddress -Value $url
        $addresses[$address] = $ExpectedCollections[$url]
    }
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $budget = @{ Requests = 0; Items = 0; Stop = '' }
    if ($AccessContext) {
        $clock = $AccessContext.Clock
        $budget = $AccessContext.Budget
    }
    $guidPattern = '[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}'
    $sitePattern = '^[a-z0-9][a-z0-9-]{0,62}\.sharepoint(?:-mil)?\.(?:com|us|cn|de),' + $guidPattern + ',' + $guidPattern + '\z'
    $opaquePattern = '^[a-zA-Z0-9_][a-zA-Z0-9_!-]{0,255}\z'
    if ($TenantId -notmatch ('^' + $guidPattern + '\z') -or $TenantId -eq [guid]::Empty) { throw 'Expected a tenant GUID.' }
    foreach ($id in $SiteId) {
        if ($id -notmatch $sitePattern) { throw 'Expected a composite Graph SharePoint site ID.' }
    }
    foreach ($id in $LibraryId) {
        if ($id -cnotmatch $opaquePattern) { throw 'Invalid SharePoint library ID.' }
    }
    $context = Get-MgContext -ErrorAction Stop
    if ($TenantId -ne $context.TenantId) { throw 'The active Graph tenant does not match this review.' }
    $budget.GraphHost = Get-ReviewGraphHost $context.Environment
    $budget.Clock = $clock
    # Resolve each distinct address once, through Graph in the active cloud.
    # Reuse its site metadata for policy and drive reads. No supplied URL is
    # used as a request origin or retained in a grant, checkpoint or error.
    $siteFields = '?$select=id,isPersonalSite,webUrl,sharepointIds'
    $resolved = @{}
    $failures = @()
    $ordinal = 0
    foreach ($address in $addresses.Keys) {
        $ordinal++
        $expected = $addresses[$address]
        try {
            $siteInfo = Read-ReviewGraph -Uri ("/v1.0/sites/$address" + $siteFields)
            if ($siteInfo.id -isnot [string] -or $siteInfo.id -notmatch $sitePattern) { throw 'SiteIdMismatch' }
            Assert-ReviewSiteIdentity -Site $siteInfo -Id $siteInfo.id -TenantId $TenantId -ExpectedAddress $address -ExpectedCollection $expected
            $resolved[$siteInfo.id] = $siteInfo
        } catch {
            $failures += @{ Ordinal = $ordinal; Expected = $expected; Code = $_.Exception.Message }
        }
    }
    $siteKeys = @(@($SiteId) + @($resolved.Keys) | Where-Object { $_ } |
        ForEach-Object { $_.ToLowerInvariant() } | Sort-Object -Unique)
    $binding = Get-ReviewKey -Value (@(
        '1', $TenantId, $context.Environment, $context.ClientId, $context.Account, $context.AuthType,
        ($siteKeys -join ';'), ($LibraryId -join ';'), $IncludeFiles.IsPresent
        # Added only when used, so earlier baselines stay comparable.
        if ($SkipInherited) { 'SkipInherited' }
    ) -join '|')
    if ($ResumeState.Count -eq 0) {
        $ResumeState.Binding = $binding
        $ResumeState.Completed = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $ResumeState.Grants = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    } elseif ($ResumeState.Binding -cne $binding) {
        throw 'Use a new checkpoint for a different tenant, caller or review scope.'
    }
    # Replaying previously checked folders must not consume a new item slot.
    $frontierLimit = $MaxItems + $ResumeState.Completed.Count
    $coverage = [Collections.Generic.List[object]]::new()
    $observed = [datetime]::UtcNow.ToString('o')

    function Get-ReviewRowTemplate([string]$Kind, [string]$ScopeType, [string]$Drive) {
        [pscustomobject]@{
            Kind = $Kind; TenantId = $TenantId; SiteId = $siteKey; WebId = ($siteKey -split ',')[2]; LibraryId = $Drive
            ScopeId = ''; ParentScopeId = ''; ScopeType = $ScopeType; PrincipalId = ''; PrincipalType = ''; Role = ''
            Inheritance = ''; LinkScope = ''; LinkType = ''; ExpiresUtc = ''; GrantId = ''
            SubjectKey = ''; ObservedAtUtc = $observed; Source = 'GraphDrivePermissions'; Status = 'Observed'
            Filters = $binding; Workload = 'SharePoint'; ReportType = 'DrivePermissions'
            Reason = ''; NextStep = ''; Inspected = 0; Skipped = 0; Failed = 0; Capped = 0
        }
    }

    function Register-ReviewFailure($Row, [string]$Code) {
        if ($Code -in 'ItemLimit', 'RequestLimit', 'TimeLimit') {
            $Row.Capped = 1
        } else {
            $Row.Failed++
        }
        $Row.Reason = if ($Code -in 'ItemLimit', 'RequestLimit', 'TimeLimit', 'AccessDenied',
            'Cancelled', 'Throttled', 'ServiceFailure', 'UnsafeContinuation', 'InvalidResponse',
            'SiteIdMismatch', 'SiteAddressMismatch', 'SiteIdentityIncomplete', 'SiteFlagInvalid',
            'PersonalSite', 'DriveListInvalid', 'DriveIdInvalid') { $Code } else { 'RequestFailed' }
    }

    function Complete-ReviewCoverage($Row) {
        $Row.Status = if ($Row.Capped) { 'Capped' }
            elseif ($Row.Failed -and $Row.Inspected) { 'Partial' }
            elseif ($Row.Failed) { 'Failed' }
            elseif ($Row.Skipped -and -not $Row.Inspected) { 'Skipped' }
            else { 'CallerLimited' }
        if (-not $Row.Reason) { $Row.Reason = 'CallerVisiblePermissionsOnly' }
        $Row.NextStep = if ($Row.Capped -or $Row.Reason -in 'Throttled', 'ServiceFailure', 'Cancelled') {
            'Resume the same selection with sufficient budget, or select fewer libraries.'
        } elseif ($Row.Reason -in 'SiteIdMismatch','SiteAddressMismatch','SiteIdentityIncomplete','SiteFlagInvalid') {
            'Verify the current site address and tenant, collection and web IDs. Graph could not confirm this SharePoint site.'
        } elseif ($Row.Reason -in 'DriveListInvalid','DriveIdInvalid') {
            'Check the Graph drive listing for this site before retrying permission collection.'
        } elseif ($Row.Status -eq 'Skipped') {
            'Verify the selected site and library IDs with the site owner.'
        } elseif ($Row.Reason -eq 'InheritedItemsNotRead') {
            'Items without their own permissions inherit from the nearest folder or library listed. Run without -SharePointSkipInherited to read each one.'
        } else {
            'Ask a site owner for a scoped permissions and group membership export. Verify inheritance and other access paths.'
        }
        $coverage.Add($Row)
    }

    function ConvertFrom-ReviewPermission($Permission, $Node, [string]$ScopeKey) {
        if (-not $Permission.id -or -not $Permission.roles) { throw 'InvalidResponse' }
        $permissionKey = Get-ReviewKey -Value "$ScopeKey|$($Permission.id)"
        $principals = if ($Permission.link) { @{} }
            elseif ($Permission.grantedToIdentitiesV2) { $Permission.grantedToIdentitiesV2 }
            elseif ($Permission.grantedToV2) { $Permission.grantedToV2 }
            else { @{} }
        foreach ($principal in $principals) {
            $grant = Get-ReviewRowTemplate -Kind Grant -ScopeType $Node.Type -Drive $driveKey
            $grant.ScopeId = $ScopeKey
            $grant.GrantId = $permissionKey
            $grant.PrincipalType = 'Unknown'
            $grant.Inheritance = 'Unknown'
            # Graph marks an inherited entry with this property, often without an ID.
            if ($null -ne $Permission.inheritedFrom) { $grant.Inheritance = 'Inherited' }
            if ($Permission.inheritedFrom.id) {
                $grant.ParentScopeId = Get-ReviewScopeKey $Permission.inheritedFrom.id
            }
            if ($Permission.link) {
                $grant.PrincipalType = 'Link'
                if ($Permission.link.scope -cin 'anonymous','organization','users','existingAccess') {
                    $grant.LinkScope = $Permission.link.scope
                }
                if ($Permission.link.type -cin 'view','edit','embed','blocksDownload','review','createOnly','addressBar','adminDefault') {
                    $grant.LinkType = $Permission.link.type
                }
            } else {
                $claim = [string]$principal.siteUser.loginName
                if ($claim -eq "c:0-.f|rolemanager|spo-grid-all-users/$TenantId") { $grant.PrincipalType = 'EEEU' }
                elseif ($claim -eq 'c:0(.s|true') { $grant.PrincipalType = 'Everyone' }
                # SharePoint marks the owners of a Microsoft 365 group with this suffix.
                # The group facet beside it has the same ID as a grant to all members, so only
                # the subject changes. PrincipalId stays stable for saved baselines.
                $ownersOnly = $claim -match '^c:0o\.c\|federateddirectoryclaimprovider\|[0-9a-f-]{36}_o$'
                foreach ($facet in 'sharePointGroup','group','siteGroup','user','siteUser','application') {
                    if (-not $principal.$facet) { continue }
                    if ($grant.PrincipalType -eq 'Unknown') {
                        $grant.PrincipalType = switch ($facet) {
                            'group' { 'Group' }
                            'siteGroup' { 'SharePointGroup' }
                            'sharePointGroup' { 'SharePointGroup' }
                            'application' { 'Application' }
                            default { 'User' }
                        }
                    }
                    if ($principal.$facet.id) {
                        $objectId = [string]$principal.$facet.id
                        $subjectType = if ($ownersOnly -and $facet -eq 'group') { 'GroupOwners' } else { $grant.PrincipalType }
                        $grant.PrincipalId = Get-ReviewKey -Value "$siteKey|$facet|$objectId"
                        if ($facet -in 'group','siteGroup','sharePointGroup','user' -and $grant.PrincipalType -in 'User','Group','SharePointGroup') {
                            # Rosters name a SharePoint group by its number in the site. The ID of
                            # the sharePointGroup facet is a different, opaque value.
                            if ($grant.PrincipalType -eq 'SharePointGroup') {
                                $number = @($principal.siteGroup.id, $principal.sharePointGroup.principalId) -match '^[1-9]\d{0,9}$'
                                if ($number) { $objectId = [string]$number[0] }
                            }
                            $grant.SubjectKey = Get-ReviewSubjectKey $TenantId $siteKey $subjectType $objectId
                            if ($grant.SubjectKey -and $AccessContext) {
                                $ref = "$siteKey|$($grant.SubjectKey)"
                                $AccessContext.Subjects[$ref] = @{
                                    SiteId = $siteKey; Id = $objectId; Type = $subjectType; Key = $grant.SubjectKey
                                    LocalId = [string]$principal.siteGroup.id
                                }
                            }
                        }
                    }
                    break
                }
            }
            $expires = [datetimeoffset]::MinValue
            if ($Permission.expirationDateTime -and
                [datetimeoffset]::TryParse($Permission.expirationDateTime, [ref]$expires) -and $expires -gt [datetimeoffset]::MinValue) {
                $grant.ExpiresUtc = $expires.UtcDateTime.ToString('o')
            }
            foreach ($role in $Permission.roles) {
                $grant.Role = if ($role -cin 'read','write','owner','member','manage','fullcontrol') { $role } else { 'Unknown' }
                $key = "$permissionKey|$($grant.PrincipalType)|$($grant.PrincipalId)|$($grant.Role)"
                if (-not $ResumeState.Grants.ContainsKey($key)) { $ResumeState.Grants[$key] = $grant.PSObject.Copy() }
            }
        }
    }

    function Get-ReviewScopeKey([string]$ItemId) {
        Get-ReviewKey -Value "$TenantId|$siteKey|$driveKey|$ItemId"
    }

    function Read-ReviewItem($Node, $Summary) {
        $permissionFields = 'id,roles,grantedToV2,grantedToIdentitiesV2,inheritedFrom,link,expirationDateTime'
        $scopeKey = Get-ReviewScopeKey $Node.Id
        if ($ResumeState.Completed.Contains($scopeKey)) {
            if ($Node.Type -eq 'Skip') { $Summary.Skipped++ } else { $Summary.Inspected++ }
            return
        }
        if ($budget.Items -ge $MaxItems) { $budget.Stop = 'ItemLimit'; throw 'ItemLimit' }
        $budget.Items++
        if ($Node.Type -eq 'Skip') {
            $Summary.Skipped++
            $null = $ResumeState.Completed.Add($scopeKey)
            return
        }
        try {
            Read-ReviewCollection -Path "$basePath/items/$($Node.Id)/permissions" -Fields $permissionFields | ForEach-Object {
                ConvertFrom-ReviewPermission -Permission $_ -Node $Node -ScopeKey $scopeKey
            }
            $null = $ResumeState.Completed.Add($scopeKey)
            $Summary.Inspected++
        } catch {
            if ($budget.Stop) { throw }
            Register-ReviewFailure -Row $Summary -Code $_.Exception.Message
        }
    }

    # Returns $false when Graph cannot tell inherited items apart, so the caller
    # reads every item. Items are read as pages arrive: a cap keeps what was found.
    function Read-ReviewUniqueItem($RootId, $Summary) {
        $state = @{ Marked = $false; Listed = $false }
        $read = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $inherited = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $listing = @{
            Path = "$basePath/root/delta"
            Fields = 'id,folder,file,remoteItem,shared,deleted'
            PageSize = 1000
            Headers = @{ Prefer = 'hierarchicalsharing' }
        }
        try {
            Read-ReviewCollection @listing | ForEach-Object {
                if ([string]$_.id -cnotmatch $opaquePattern) { throw 'InvalidResponse' }
                if ($_.id -ceq $RootId) {
                    if ($null -ne $_.shared) { $state.Marked = $true }
                    return
                }
                if ($null -ne $_.deleted -or $read.Contains($_.id)) { return }
                # The property can be empty. The root and some folders repeat across pages.
                if ($null -eq $_.shared) { $null = $inherited.Add($_.id); return }
                $state.Marked = $true
                $null = $inherited.Remove($_.id)
                $null = $read.Add($_.id)
                $type = if ($_.remoteItem) { 'Skip' }
                    elseif ($null -ne $_.folder) { 'Folder' }
                    elseif ($IncludeFiles -and $null -ne $_.file) { 'File' }
                    else { 'Skip' }
                Read-ReviewItem -Node @{Id = $_.id; Type = $type} -Summary $Summary
            }
            $state.Listed = $true
        } catch {
            if ($budget.Stop) { throw }
            Write-Verbose 'The library could not be listed in one pass. Reading every item.'
        }
        if (-not $state.Listed -or -not $state.Marked) { return $false }
        $Summary.Skipped += $inherited.Count
        if ($inherited.Count -and -not $Summary.Reason) { $Summary.Reason = 'InheritedItemsNotRead' }
        return $true
    }

    function Read-ReviewLibrary($Summary) {
        $basePath = "/v1.0/drives/$driveKey"
        $root = Read-ReviewGraph -Uri ($basePath + '/root?$select=id')
        if ($root.id -cnotmatch $opaquePattern) { throw 'InvalidResponse' }
        if ($SkipInherited) {
            Read-ReviewItem -Node @{Id = $root.id; Type = 'Library'} -Summary $Summary
            if (Read-ReviewUniqueItem -RootId $root.id -Summary $Summary) { return }
            # Items already read are kept and counted again below.
            $Summary.Inspected = 0; $Summary.Skipped = 0; $Summary.Failed = 0; $Summary.Reason = ''
        }
        $queue = [Collections.Generic.Queue[object]]::new()
        $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $null = $seen.Add($root.id)
        $queue.Enqueue(@{Id = $root.id; Type = 'Library'})
        while ($queue.Count) {
            if ($budget.Stop) { throw $budget.Stop }
            if ($clock.Elapsed.TotalSeconds -ge $MaxSeconds) { $budget.Stop = 'TimeLimit'; throw 'TimeLimit' }
            $node = $queue.Dequeue()
            Read-ReviewItem -Node $node -Summary $Summary
            if ($node.Type -notin 'Folder', 'Library') { continue }
            try {
                Read-ReviewCollection -Path "$basePath/items/$($node.Id)/children" -Fields 'id,folder,file,remoteItem' -PageSize ([Math]::Min(200, $MaxItems)) | ForEach-Object {
                    if ([string]$_.id -cnotmatch $opaquePattern) { throw 'InvalidResponse' }
                    if ($seen.Add($_.id)) {
                        # Bound the frontier even when one folder has many pages.
                        if ($queue.Count -ge $frontierLimit) { throw 'ItemLimit' }
                        $type = if ($_.remoteItem) { 'Skip' }
                            elseif ($null -ne $_.folder) { 'Folder' }
                            elseif ($IncludeFiles -and $null -ne $_.file) { 'File' }
                            else { 'Skip' }
                        $queue.Enqueue(@{Id = $_.id; Type = $type})
                    }
                }
            } catch {
                if ($budget.Stop) { throw }
                Register-ReviewFailure -Row $Summary -Code $_.Exception.Message
            }
        }
    }

    foreach ($failure in $failures) {
        $siteKey = [string]$failure.Expected
        $summary = Get-ReviewRowTemplate -Kind Coverage -ScopeType Site -Drive ''
        Register-ReviewFailure -Row $summary -Code $failure.Code
        Complete-ReviewCoverage -Row $summary
        $summary.Reason = "Site lookup $($failure.Ordinal) failed ($($summary.Reason))."
        if (!$summary.Capped) {
            $summary.NextStep = 'Verify the current site address, collection identity and Sites.Read.All access.'
        }
    }
    foreach ($siteKey in $siteKeys) {
        $summary = Get-ReviewRowTemplate -Kind Coverage -ScopeType Site -Drive ''
        try {
            $siteInfo = $resolved[$siteKey]
            if (!$siteInfo) {
                $siteInfo = Read-ReviewGraph -Uri ("/v1.0/sites/$siteKey" + $siteFields)
                # An explicit non-personal flag is sufficient for an ID-only
                # response. Validate any returned URL against visible inventory.
                $expectedAddress = if ($siteInfo.webUrl -and $ExpectedSiteUrls[$siteKey]) {
                    ConvertTo-ReviewSiteAddress -Value $ExpectedSiteUrls[$siteKey]
                }
                Assert-ReviewSiteIdentity -Site $siteInfo -Id $siteKey -TenantId $TenantId -ExpectedAddress $expectedAddress
            }
            if ($AccessContext) { $AccessContext.Sites[$siteKey] = $siteInfo }
            $drives = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            Read-ReviewCollection -Path "/v1.0/sites/$siteKey/drives" -Fields 'id' -PageSize 100 | ForEach-Object {
                $driveKey = [string]$_.id
                if ($driveKey -cnotmatch $opaquePattern) { throw 'DriveIdInvalid' }
                if ((-not $LibraryId -or $LibraryId -ccontains $driveKey) -and $drives.Add($driveKey)) {
                    $lib = Get-ReviewRowTemplate -Kind Coverage -ScopeType Library -Drive $driveKey
                    try { Read-ReviewLibrary -Summary $lib }
                    catch { Register-ReviewFailure -Row $lib -Code $_.Exception.Message }
                    Complete-ReviewCoverage -Row $lib
                    foreach ($metric in 'Inspected','Skipped','Failed','Capped') { $summary.$metric += $lib.$metric }
                    if ($lib.Failed -or $lib.Capped -or
                        ($lib.Reason -eq 'InheritedItemsNotRead' -and -not $summary.Reason)) { $summary.Reason = $lib.Reason }
                    if ($budget.Stop) { throw $budget.Stop }
                }
            }
            foreach ($requested in ($LibraryId | Sort-Object -CaseSensitive -Unique)) {
                if (-not $drives.Contains($requested)) {
                    $summary.Skipped++
                    $summary.Reason = 'LibraryNotVisible'
                    $absent = Get-ReviewRowTemplate -Kind Coverage -ScopeType Library -Drive $requested
                    $absent.Skipped++
                    $absent.Reason = 'LibraryNotVisible'
                    Complete-ReviewCoverage -Row $absent
                }
            }
        } catch {
            if ($_.Exception.Message -eq 'PersonalSite') {
                $summary.Skipped++
                $summary.Reason = 'PersonalSite'
            } elseif (-not $budget.Stop -or $summary.Reason -ne $budget.Stop) {
                Register-ReviewFailure -Row $summary -Code $_.Exception.Message
            }
        } finally {
            Complete-ReviewCoverage -Row $summary
        }
    }
    foreach ($grant in $ResumeState.Grants.Values) { $grant.PSObject.Copy() }
    $coverage
}
