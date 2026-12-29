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
            $org = Get-MgOrganization -Property Id,VerifiedDomains -ErrorAction Stop -ProgressAction SilentlyContinue | Select-Object -First 1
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
        [ValidateRange(0,2147483647)][int]$InspectSites,
        [switch]$InspectAll,
        [ValidateRange(1,25)][int]$BatchSize = 25,
        [string]$BaselineRoot,
        [string[]]$LibraryId,
        [switch]$IncludeFiles,
        [switch]$SkipInherited,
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
        'BatchNumber','ScanOrder','ReviewPriority','ReviewReason',
        'LockState','ArchiveStatus','RestrictedSharePointSearch','DlpScope','DlpMode','Eligibility'
    )
    $automatic = $InspectAll -or $InspectSites
    $discovery = $SelectSites -or $automatic
    $targeted = $discovery -or $SiteId -or $SiteUrl
    $progressState = @{ Count = 0; Partial = $false; Truncated = $false; Overflow = 0; Summary = '' }
    $diagnostic = {
        param($Source,$Reason,$NextStep)
        [pscustomobject]@{ Kind = 'Coverage'; Source = $Source; Status = 'Failed'; Reason = $Reason; NextStep = $NextStep }
    }
    $newContext = {
        @{
            Subjects = @{}; Sites = @{}; Admins = @{}; Primary = @{}
            Budget = @{ Requests = 0; Items = 0; Stop = '' }
            Clock = [Diagnostics.Stopwatch]::StartNew()
        }
    }
    . (Join-Path $root 'Get-SharePointReviewEvidence.ps1')
    if ($ResolveAccess) { . (Join-Path $root 'Resolve-SharePointReviewAccess.ps1') }
    if ($ReadSitePolicy) { . (Join-Path $root 'Get-SharePointSiteReview.ps1') }

    # Automatic scans call the provider once per site. This preserves priority
    # and keeps the baseline identity independent of batch neighbors.
    $inventoryUrls = @{}
    $inspect = {
        param($Context, $Ids, $Urls, $Expected)
        $options = @{
            TenantId = $TenantId
            MaxItems = $MaxItems
            MaxRequests = $MaxRequests
            MaxSeconds = $MaxSeconds
            IncludeFiles = [bool]$IncludeFiles
            SkipInherited = [bool]$SkipInherited
            AccessContext = $Context
        }
        if ($Ids) {
            $options.SiteId = $Ids
            if ($inventoryUrls.Count) { $options.ExpectedSiteUrls = $inventoryUrls }
        }
        if ($Urls) {
            $options.SiteUrl = $Urls
            $options.ExpectedCollections = $Expected
        }
        if ($LibraryId) { $options.LibraryId = $LibraryId }
        try { Get-SharePointReviewEvidence @options -ErrorAction Stop }
        catch {
            & $diagnostic 'GraphDrivePermissions' 'Targeted read failed.' 'Verify the Graph context, selected sites and permissions.'
        }
    }
    # Reading files can use up the whole budget of an automatic batch. The checks after it
    # start with their own, or the sites that matter most would lose their owner checks
    # (#1403). A manual selection keeps one request and time limit for everything, and a
    # stop that Graph or the operator asked for stays.
    $renewBudget = {
        param($Context)
        if ($Context.Budget.Stop -eq 'ItemLimit') { $Context.Budget.Stop = '' }
        if (!$automatic -or $Context.Budget.RetryBlocked) { return }
        if ($Context.Budget.Stop -in 'RequestLimit','TimeLimit') { $Context.Budget.Stop = '' }
        $Context.Budget.Requests = 0
        $Context.Clock.Restart()
    }
    $verify = {
        param($Context, $InventoryRows, $PolicyRows)
        if (!$ResolveAccess -and !$ReadSitePolicy) { return }
        # Empty means inventory-wide in the directory provider. Never widen a
        # selection if none of its sites could be verified.
        if ($targeted -and !$Context.Sites.Count) { return }
        $verifiedIds = if ($targeted) { @($Context.Sites.Keys) }
        $limits = @{ TenantId = $TenantId; AccessContext = $Context; MaxRequests = $MaxRequests; MaxSeconds = $MaxSeconds }
        if ($ReadSitePolicy) {
            & $renewBudget $Context
            try {
                Get-SharePointSiteReview @limits -ResolveAccess:$ResolveAccess -ErrorAction Stop |
                    ForEach-Object { if ($_.Kind -eq 'Policy') { $PolicyRows.Add($_) }; $_ }
            } catch {
                & $diagnostic 'SharePointOnline' 'Site properties unavailable.' 'Verify the SharePoint admin session or supply dated policy evidence.'
            }
        }
        if ($ResolveAccess) {
            & $renewBudget $Context
            try {
                Resolve-SharePointReviewAccess @limits -Sites $InventoryRows -Policies $PolicyRows.ToArray() -SiteId $verifiedIds -ErrorAction Stop
            } catch {
                & $diagnostic 'GraphDirectory' 'Owner or group lookup incomplete.' 'Check GroupMember.Read.All, User.Read.All and the active Graph context.'
            }
        }
    }

    $collect = {
        if (!$TenantId -or ($TenantId -as [guid]) -in @($null,[guid]::Empty)) {
            & $diagnostic 'Tenant' 'Tenant identity unavailable.' 'Verify the tenant GUID and run the review again.'
            return
        }
        $sites = @()
        $policies = [Collections.Generic.List[object]]::new()
        $evidence = [Collections.Generic.List[object]]::new()
        $access = if ($ResolveAccess -or $ReadSitePolicy) { & $newContext }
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
                        ForEach-Object {
                            if ($_.Kind -eq 'Policy') { $policies.Add($_) }
                            if ($automatic -and $_.Kind -in 'Snapshot','Grant','Activity','Policy') { $evidence.Add($_) }
                            $_
                        }
                }
            } catch {
                & $diagnostic 'Import' 'Could not read the selected reports or inventory.' 'Check the folder, supported schema and tenant binding.'
            }
        }
        if ($discovery) {
            . (Join-Path $root 'SharePointReviewGraph.ps1')
            . (Join-Path $PSScriptRoot 'Select-SharePointReviewSites.ps1')
            if ($automatic -and $BaselineRoot) {
                . (Join-Path $PSScriptRoot 'SharePointReviewBaseline.ps1')
                try {
                    $history = @(Get-SharePointPriorSignals -BaselineRoot $BaselineRoot -TenantId $TenantId -ErrorAction Stop)
                    $evidence.AddRange($history)
                } catch { Write-Verbose 'No usable prior SharePoint observations. Ranking from current evidence only.' }
            }
            $selection = @{
                Sites = $sites; TenantId = $TenantId; InspectSites = $InspectSites
                InspectAll = $InspectAll; SelectSites = $SelectSites; Evidence = $evidence.ToArray()
            }
            $found = @(Select-SharePointReviewSites @selection)
            if (!$found.Count) {
                & $diagnostic 'Site selection' 'No eligible sites were selected for inspection.' 'Check inventory coverage and concealed identities, or select a site with -SharePointSiteUrl.'
                return
            }
            foreach ($row in $found) {
                if ($row.SiteId -like '*,*' -and $row.SiteUrl -like 'https://*') { $inventoryUrls[$row.SiteId] = $row.SiteUrl }
            }
            Write-Host "SharePoint review selected $($found.Count) site(s) from $($sites.Count) inventory rows."
        }
        if (!$automatic) {
            $ids = $SiteId
            $urls = $SiteUrl
            $expected = @{}
            if ($SelectSites) {
                $ids = @()
                $urls = @()
                foreach ($row in $found) {
                    if ($row.SiteId -like '*,*') { $ids += $row.SiteId }
                    else {
                        $urls += $row.SiteUrl
                        $expected[$row.SiteUrl] = $row.SiteCollectionId
                    }
                }
                if ($access) { $access.Clock.Restart() }
            }
            if ($targeted) { & $inspect $access $ids $urls $expected }
            & $verify $access $sites $policies
            return
        }

        # Index already tenant-bound imports once. Pass only the current batch
        # to owner and group resolution so cost stays linear in inventory size.
        $subjectsBySite = @{}
        $policiesBySite = @{}
        foreach ($subject in $access.Subjects.Values) {
            if (!$subjectsBySite[$subject.SiteId]) { $subjectsBySite[$subject.SiteId] = @{} }
            $subjectsBySite[$subject.SiteId]["$($subject.SiteId)|$($subject.Key)"] = $subject
        }
        foreach ($policy in $policies) {
            if (!$policiesBySite[$policy.SiteId]) { $policiesBySite[$policy.SiteId] = [Collections.Generic.List[object]]::new() }
            $policiesBySite[$policy.SiteId].Add($policy)
        }
        $queue = [Collections.Generic.List[object]]::new()
        foreach ($site in $found) {
            $queue.Add([pscustomobject]@{
                ScanOrder = $queue.Count + 1; SiteId = $site.SiteCollectionId
                ReviewPriority = $site.ReviewPriority; ReviewReason = $site.ReviewReason
                BatchNumber = $null; Status = 'NotStarted'; Inspected = 0; Reason = ''
            })
        }
        $position = 0
        $number = 0
        $limited = 0
        $failed = 0
        $showProgress = {
            param([string]$Phase)
            # Batch size can shrink with the read budget. Only the site total is known.
            $percent = [math]::Min(99, [math]::Floor(100.0 * $position / $queue.Count))
            $status = "$Phase $number | $position/$($queue.Count) sites attempted | $limited capped | $failed failed, partial or skipped"
            $progressState.ShowingSites = $true
            Write-Progress -Id 52 -Activity 'SharePoint review' -Status $status -PercentComplete $percent
        }
        $halt = ''
        $stopCodes = 'Cancelled','Throttled','TenantChanged'
        while ($position -lt $found.Count -and !$halt) {
            $batch = & $newContext
            $budget = $batch.Budget
            $batchSites = [Collections.Generic.List[object]]::new()
            $batchPolicies = [Collections.Generic.List[object]]::new()
            while ($position -lt $found.Count -and $batchSites.Count -lt $BatchSize) {
                # Roll over before touching the next site. Never retry an
                # already capped site indefinitely or reset a service stop.
                if ($batchSites.Count -and ($budget.Stop -or $budget.Items -ge $MaxItems -or
                    $budget.Requests -ge $MaxRequests -or $batch.Clock.Elapsed.TotalSeconds -ge $MaxSeconds)) { break }
                try { $activeTenant = (Get-MgContext -ErrorAction Stop).TenantId } catch { $activeTenant = $null }
                if ($activeTenant -ne $TenantId) { $halt = 'TenantChanged'; break }
                if (!$batchSites.Count) {
                    $number++
                    Write-Host "SharePoint batch $number starting at site $($position + 1) of $($found.Count)."
                }
                & $showProgress 'Batch'
                $site = $found[$position]
                $entry = $queue[$position]
                $entry.BatchNumber = $number
                $batchSites.Add($site)
                if ($subjectsBySite[$site.SiteId]) { $batch.Subjects += $subjectsBySite[$site.SiteId] }
                if ($policiesBySite[$site.SiteId]) { $batchPolicies.AddRange($policiesBySite[$site.SiteId]) }
                $id = $null
                $url = $null
                $expected = @{}
                if ($site.SiteId -like '*,*') { $id = $site.SiteId }
                else {
                    $url = $site.SiteUrl
                    $expected[$url] = $site.SiteCollectionId
                }
                & $inspect $batch $id $url $expected | ForEach-Object {
                    if ($_.Kind -eq 'Coverage' -and ($_.ScopeType -eq 'Site' -or !$_.ScopeType)) {
                        if (!$_.SiteId) { $_ | Add-Member -NotePropertyName SiteId -NotePropertyValue $entry.SiteId -Force }
                        $_ | Add-Member -NotePropertyMembers @{
                            BatchNumber = $number; ScanOrder = $entry.ScanOrder
                            ReviewPriority = $entry.ReviewPriority; ReviewReason = $entry.ReviewReason
                        }
                        $entry.Status = $_.Status
                        $entry.Reason = $_.Reason
                        $entry.Inspected = [int]$_.Inspected
                    }
                    $_
                }
                $position++
                if ($entry.Status -eq 'Capped') { $limited++ }
                elseif ($entry.Status -in 'Failed','Partial','Skipped') { $failed++ }
                if ($budget.RetryBlocked) { $halt = $budget.RetryBlocked; break }
                if ($budget.Stop -in $stopCodes) { $halt = $budget.Stop; break }
            }
            if (!$halt) {
                if (($ResolveAccess -or $ReadSitePolicy) -and $batch.Sites.Count) {
                    & $showProgress 'Verifying batch'
                }
                & $verify $batch $batchSites.ToArray() $batchPolicies
                if ($budget.RetryBlocked) { $halt = $budget.RetryBlocked }
                elseif ($budget.Stop -in $stopCodes) { $halt = $budget.Stop }
            }
        }
        $batchLabel = if ($number -eq 1) { 'batch' } else { 'batches' }
        $summary = "Attempted $position of $($queue.Count) selected sites in $number $batchLabel. $limited capped, $failed failed, partial or skipped. See _SharePoint-Scan.csv for the order and reasons."
        if ($halt) {
            $progressState.Partial = $true
            $summary += " Stopped ($halt). $($queue.Count - $position) sites were not started."
        }
        if ($inventory[0].Status -eq 'Partial') {
            $progressState.Partial = $true
            $summary += ' Inventory was partial.'
        }
        $progressState.Summary = $summary
        Write-Host $summary
        $queue | Export-Csv -LiteralPath (Join-Path $AssessmentFolder '_SharePoint-Scan.csv') -NoClobber -Encoding utf8 -ErrorAction Stop
    }
    $path = Join-Path -Path $AssessmentFolder -ChildPath $target
    $status = 'Complete'
    $message = ''
    try {
        . (Join-Path $PSScriptRoot 'Export-SharePointReviewRows.ps1')
        $outputArgs = @{
            Path = $path; Columns = $columns; Started = $started
            ProgressState = $progressState; Automatic = $automatic
        }
        & $collect | Export-SharePointReviewRows @outputArgs -ErrorAction Stop
        if (!$progressState.Count) {
            $status = 'Partial'
            $message = 'No SharePoint review records returned. Verify the selected scope.'
        } elseif ($progressState.Partial) {
            $status = 'Partial'
            $message = 'Some SharePoint evidence was unavailable. See SharePoint > Coverage.'
            if ($progressState.Overflow) {
                $message += " $($progressState.Overflow) additional records are in private _SharePoint-Review-*.csv files outside the report and baseline."
            }
        }
    } catch {
        $status = 'Failed'
        $progressState.Count = 0
        $message = 'Could not save the SharePoint review evidence.'
    } finally {
        if ($progressState.ShowingSites) {
            Write-Progress -Id 52 -Activity 'SharePoint review' -Completed
        }
    }
    if ($message) { Write-Warning $message }
    $SummaryResults.Add([pscustomobject]@{
        Section = 'Collaboration'
        Collector = 'SharePoint review'
        FileName = $target
        Status = $status
        Items = $progressState.Count
        Duration = Format-ElapsedTime -Duration ((Get-Date) - $started)
        Error = $message
    })
}
