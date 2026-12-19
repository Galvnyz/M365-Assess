# Bind the requested organization before a reused connection can produce
# inventory or grant evidence for a different customer.
function Resolve-SharePointReviewTenant {
    [CmdletBinding()]
    [OutputType([string])]
    param([string]$TenantId)

    try { $active = (Get-MgContext -ErrorAction Stop).TenantId -as [guid] }
    catch { $active = $null }
    if (!$active -or $active -eq [guid]::Empty) {
        throw 'SharePoint review requires an active Graph connection with a tenant ID.'
    }
    if (!$TenantId) { return $active.ToString() }
    if ($TenantId -as [guid]) {
        $matchesTenant = $active -eq [guid]$TenantId
    }
    else {
        try {
            $org = Get-MgOrganization -Property Id,VerifiedDomains -ErrorAction Stop | Select-Object -First 1
            $matchesTenant = ($org.Id -as [guid]) -eq $active -and
                $TenantId -in @($org.VerifiedDomains | ForEach-Object { $_.Name })
        }
        catch { throw 'Cannot verify the requested domain. Use the tenant GUID or allow reading the organization.' }
    }
    if (!$matchesTenant) { throw 'The active Graph connection is for a different tenant. Verify the tenant before collecting SharePoint data.' }
    return $active.ToString()
}

# Operational evidence is deliberately separate from scored settings. The report
# source catalog stages only this projection, never the supplied folder or ZIP.
function Invoke-SharePointReview {
    <#
    .SYNOPSIS
        Collects selected SharePoint evidence without starting new tenant jobs.
    .DESCRIPTION
        Imports the caller's local reports and/or reads explicitly selected libraries.
        Keep successes when an independent optional source fails.
    .EXAMPLE
        Invoke-SharePointReview -AssessmentFolder $folder -SummaryResults $summary -TenantId $id -ReportPath $exports
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$AssessmentFolder,
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.List[PSCustomObject]]$SummaryResults,
        [string]$TenantId,
        [string]$ReportPath,
        [string[]]$SiteId,
        [string[]]$SiteUrl,
        [switch]$SelectSites,
        [int]$InspectSites,
        [string[]]$LibraryId,
        [switch]$IncludeFiles,
        [switch]$ResolveAccess,
        [switch]$ReadSitePolicy,
        [int]$MaxItems = 500,
        [int]$MaxRequests = 1000,
        [int]$MaxSeconds = 120
    )
    $started = Get-Date
    $target = '31b-SharePoint-Review.csv'
    $root = Join-Path -Path $PSScriptRoot -ChildPath '../Collaboration'
    $columns = @(
        'Kind','TenantId','SiteId','SiteName','SiteType','Owner','SitePrivacy','SiteSensitivity',
        'UserCount','GuestPermissions','ExternalPermissions','GroupPermissions','UniqueItems',
        'FileCount','AnyoneLinks','OrganizationLinks','EeeuPermissions','EveryonePermissions',
        'LabelCount','LabelName','ActivityCount','WindowDays','DirectItems','IndirectItems','SiteShared',
        'SharingCapability','DefaultLinkType','RestrictedContentDiscovery','RestrictedAccessControl',
        'WebId','LibraryId','ScopeId','ParentScopeId','ScopeType','PrincipalId','PrincipalType','Role','Inheritance',
        'LinkScope','LinkType','ExpiresUtc','GrantId','ParentId','ParentName','ParentType','ItemId','ListItemId',
        'ObservedAtUtc','Source','SourceRow','Status','Reason','NextStep','Inspected','Skipped','Failed','Capped',
        'Workload','ReportType','GeneratedUtc','Filters','RowLimit','EvidenceVersion','IngestedUtc',
        'SubjectKey','PrincipalLabel','GroupKey','GroupKind','GroupLabel','AccountState','OwnerRole',
        'ExpectedCount','RosterStatus','SiteKind','GroupId','DefaultLinkPermission','MembersCanShare',
        'DomainRestriction','GuestExpiryDays','OverrideGuestExpiry','LinkExpiryDays','OverrideLinkExpiry',
        'LockState','ArchiveStatus','RestrictedSharePointSearch','DlpScope','DlpMode','Eligibility'
    )
    $progressState = @{ Count = 0; Partial = $false; Truncated = $false }
    $diagnostic = {
        param($Source,$Reason,$NextStep)
        [pscustomobject]@{ Kind = 'Coverage'; Source = $Source; Status = 'Failed'; Reason = $Reason; NextStep = $NextStep }
    }
    $collect = {
        if (!$TenantId -or ($TenantId -as [guid]) -in @($null,[guid]::Empty)) {
            & $diagnostic 'Tenant' 'Tenant identity unavailable.' 'Verify the tenant GUID and run the review again.'
            return
        }
        $discovery = $SelectSites -or $InspectSites
        $targeted = $discovery -or $SiteId -or $SiteUrl
        $sites = @()
        $policies = [Collections.Generic.List[object]]::new()
        $access = if ($ResolveAccess -or $ReadSitePolicy) {
            @{
                Subjects = @{}; Sites = @{}; Admins = @{}; Primary = @{}
                Budget = @{ Requests = 0; Items = 0; Stop = '' }
                Clock = [Diagnostics.Stopwatch]::StartNew()
                ReadSitePolicy = [bool]$ReadSitePolicy
            }
        }
        if ($ReportPath -or $ResolveAccess -or $discovery) {
            try {
                $inventory = @($SummaryResults | Where-Object {
                    $_.FileName -eq '31-SharePoint-Inventory.csv' -and $_.Items -gt 0 -and $_.Status -in 'Complete','Partial'
                })
                if ($inventory.Count -eq 1) {
                    $sites = @(Import-Csv -LiteralPath (Join-Path $AssessmentFolder '31-SharePoint-Inventory.csv') -ErrorAction Stop)
                }
                if ($ReportPath) {
                    . (Join-Path -Path $root -ChildPath 'Import-SharePointReviewEvidence.ps1')
                    Import-SharePointReviewEvidence -Path $ReportPath -TenantId $TenantId -Sites $sites -AccessContext $access -ErrorAction Stop |
                        ForEach-Object { if ($_.Kind -eq 'Policy') { $policies.Add($_) }; $_ }
                }
            } catch {
                & $diagnostic 'Import' 'Could not read the selected reports.' 'Check the folder, supported schema and tenant binding.'
            }
        }
        $selectedIds = $SiteId
        $selectedUrls = $SiteUrl
        $expectedCollections = @{}
        if ($discovery) {
            . (Join-Path $root 'SharePointReviewGraph.ps1')
            . (Join-Path $PSScriptRoot 'Select-SharePointReviewSites.ps1')
            $found = @(Select-SharePointReviewSites -Sites $sites -TenantId $TenantId -InspectSites $InspectSites -SelectSites:$SelectSites)
            if (!$found.Count) {
                & $diagnostic 'Site selection' 'No eligible sites were selected for inspection.' 'Check inventory coverage and concealed identities, or select a site with -SharePointSiteUrl.'
                return
            }
            $selectedIds = @()
            $selectedUrls = @()
            foreach ($row in $found) {
                if ($row.SiteId -like '*,*') {
                    $selectedIds += $row.SiteId
                } else {
                    # Usage rows lack a web ID. A recycled URL must never select
                    # a different collection from the one in this inventory.
                    $selectedUrls += $row.SiteUrl
                    $expectedCollections[$row.SiteUrl] = $row.SiteCollectionId
                }
            }
            Write-Host "SharePoint review selected $($found.Count) site(s) from $($sites.Count) inventory rows."
            # Time spent waiting for operator input is outside the read budget.
            if ($access) { $access.Clock.Restart() }
        }
        if ($targeted) {
            try {
                . (Join-Path -Path $root -ChildPath 'Get-SharePointReviewEvidence.ps1')
                $options = @{
                    TenantId = $TenantId
                    MaxItems = $MaxItems
                    MaxRequests = $MaxRequests
                    MaxSeconds = $MaxSeconds
                    IncludeFiles = [bool]$IncludeFiles
                    AccessContext = $access
                }
                if ($selectedIds) { $options.SiteId = $selectedIds }
                if ($selectedUrls) {
                    $options.SiteUrl = $selectedUrls
                    $options.ExpectedCollections = $expectedCollections
                }
                if ($LibraryId) { $options.LibraryId = $LibraryId }
                Get-SharePointReviewEvidence @options -ErrorAction Stop
            } catch {
                & $diagnostic 'GraphDrivePermissions' 'Targeted read failed.' 'Verify the Graph context, selected sites and permissions.'
            }
            # An empty filter means inventory-wide owner verification. Never
            # expand a selection when Graph could not confirm any of its sites.
            if ($access) {
                if (!$access.Sites.Count) { return }
                $selectedIds = @($access.Sites.Keys)
            }
        }
        # ItemLimit applies only to library traversal. Keep its coverage rows
        # and the shared time/request counters for independent owner and policy reads.
        if ($access -and $access.Budget.Stop -eq 'ItemLimit') { $access.Budget.Stop = '' }
        $limits = @{ TenantId = $TenantId; AccessContext = $access; MaxRequests = $MaxRequests; MaxSeconds = $MaxSeconds }
        if ($ReadSitePolicy) {
            try {
                . (Join-Path $root 'Get-SharePointSiteReview.ps1')
                Get-SharePointSiteReview @limits -ResolveAccess:$ResolveAccess -ErrorAction Stop |
                    ForEach-Object { if ($_.Kind -eq 'Policy') { $policies.Add($_) }; $_ }
            } catch {
                & $diagnostic 'SharePointOnline' 'Site properties unavailable.' 'Verify the SharePoint admin session or supply dated policy evidence.'
            }
        }
        if ($ResolveAccess) {
            try {
                . (Join-Path $root 'Resolve-SharePointReviewAccess.ps1')
                Resolve-SharePointReviewAccess @limits -Sites $sites -Policies $policies.ToArray() -SiteId $selectedIds -ErrorAction Stop
            } catch {
                & $diagnostic 'GraphDirectory' 'Owner or group lookup incomplete.' 'Check GroupMember.Read.All, User.Read.All and the active Graph context.'
            }
        }
    }
    $path = Join-Path -Path $AssessmentFolder -ChildPath $target
    $status = 'Complete'
    $message = ''
    try {
        # Select-Object supplies missing columns on every row. Keep normalized CSV
        # values as strings so local hash verification and Full mode agree.
        & $collect | ForEach-Object {
            if ($progressState.Count -lt 25000) {
                if ($_.Status -in 'Failed','Partial','Capped','Rejected','Unmatched','Skipped','Empty') {
                    $progressState.Partial = $true
                }
                $progressState.Count++
                $_
            } elseif (!$progressState.Truncated) {
                $progressState.Partial = $true
                $progressState.Truncated = $true
                $progressState.Count++
                & $diagnostic 'Report limit' 'Review limited to 25,000 rows.' 'Split the review by site and repeat.'
            }
        } | Select-Object -Property ($columns | ForEach-Object {
            switch ($_) {
                'EvidenceVersion' { @{ Name = 'EvidenceVersion'; Expression = { '2' } } }
                'IngestedUtc' { @{ Name = 'IngestedUtc'; Expression = { $started.ToUniversalTime().ToString('o') } } }
                default { $_ }
            }
        }) | Export-Csv -LiteralPath $path -Encoding utf8 -ErrorAction Stop
        if (!$progressState.Count) {
            $status = 'Partial'
            $message = 'No SharePoint review records returned. Verify the selected scope.'
        } elseif ($progressState.Partial) {
            $status = 'Partial'
            $message = 'Some SharePoint evidence was unavailable. See SharePoint > Coverage.'
        }
    } catch {
        $status = 'Failed'
        $progressState.Count = 0
        $message = 'Could not save the SharePoint review evidence.'
    }
    if ($message) { Write-Warning $message }
    $SummaryResults.Add([pscustomobject]@{
        Section = 'Collaboration'
        Collector = 'SharePoint review'
        FileName = $target
        Status = $status
        Items = $progressState.Count
        Duration = '{0:mm\:ss}' -f ((Get-Date) - $started)
        Error = $message
    })
}
