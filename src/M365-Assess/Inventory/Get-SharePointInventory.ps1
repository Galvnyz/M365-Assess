<#
.SYNOPSIS
    Generates a per-site SharePoint inventory with storage usage and activity.
.DESCRIPTION
    Reads getAllSites across geographies with an application identity (Sites.Read.All).
    Both delegated and application identities can read getSharePointSiteUsageDetail
    with Reports.Read.All. Usage alone is a dated report, not a tenant-wide census.

    A reported owner is the primary owner listed by the usage report. No active
    group owner, channel owner or business contact is inferred from a drive, URL
    or display name. Blank activity and ownership fields are unknown.

    InventoryStatus is Partial when something is missing. Each cause writes its own
    warning with what is affected and how to fix it (#1300).
.PARAMETER OutputPath
    Optional CSV path. Otherwise returns rows to the pipeline.
.PARAMETER ActivityWindowDays
    Usage reporting period, in days. Defaults to 180. LastActivityDate is the
    service's reported date and never a substitute for site modification time.
.PARAMETER SkipDriveLookup
    Avoid the per-site default-library quota request when storage is unavailable.
.PARAMETER DiscoverSites
    For delegated site selection, try a caller-visible Graph site search when usage
    supplies no site addresses with collection IDs. Search results are always partial.
.PARAMETER MaxPages
    Maximum number of site enumeration or search pages to read.
.EXAMPLE
    PS> .\Inventory\Get-SharePointInventory.ps1 -ActivityWindowDays 90 -SkipDriveLookup

    Collects site and usage metadata without requesting individual drives.
.EXAMPLE
    PS> .\Inventory\Get-SharePointInventory.ps1 -OutputPath '.\sharepoint-inventory.csv'

    Exports inventory from the active Graph connection to CSV.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath,

    [Parameter()]
    [ValidateSet(7, 30, 90, 180)]
    [int]$ActivityWindowDays = 180,

    [Parameter()]
    [switch]$SkipDriveLookup,

    [Parameter()]
    [switch]$DiscoverSites,

    [Parameter()]
    [ValidateRange(1, 1000)]
    [int]$MaxPages = 100
)
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')

$ErrorActionPreference = 'Stop'
if (-not (Assert-GraphConnection)) { return }
$graphContext = Get-MgContext
$tenantId = [string]$graphContext.TenantId
$observedAtUtc = [datetime]::UtcNow.ToString('o')
$appOnly = $graphContext.AuthType -in 'AppOnly','ManagedIdentity'
# What makes the inventory partial, counted per cause. Any count makes it Partial.
$gap = @{ Usage = 0; SiteList = 0; Search = 0; Concealed = 0; NoAddress = 0; UsageOnly = 0
    Dates = 0; Quota = 0; Conflict = 0; Identity = 0; OtherTenant = 0 }

function ConvertTo-SpoInventoryGuid {
    param([string]$Value)
    # Concealed IDs can look like 32 hex digits. Do not coerce them to GUIDs.
    $parsed = [guid]::Empty
    if ([guid]::TryParseExact($Value, 'D', [ref]$parsed) -and $parsed -ne [guid]::Empty) {
        return $parsed.ToString()
    }
}

function ConvertTo-SpoInventoryDate {
    param([string]$Value)
    $date = [datetime]::MinValue
    if ([datetime]::TryParseExact($Value, 'yyyy-MM-dd', [cultureinfo]::InvariantCulture, 'None', [ref]$date)) {
        return $date.ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture)
    }
}

function ConvertTo-SpoInventorySize {
    param($Bytes)
    $size = 0L
    if ([long]::TryParse([string]$Bytes, [ref]$size) -and $size -ge 0) {
        return [math]::Round($size / 1MB, 2)
    }
}

function Get-SpoInventoryRowTemplate {
    param([string]$Source, [string]$CollectionId, [string]$Url)
    [PSCustomObject]@{
        SiteUrl              = $Url
        SiteId               = $CollectionId
        OwnerDisplayName     = $null
        OwnerPrincipalName   = $null
        IsDeleted            = $null
        StorageUsedMB        = $null
        StorageAllocatedMB   = $null
        FileCount            = $null
        ActiveFileCount      = $null
        PageViewCount        = $null
        AnonymousLinkCount   = $null
        CompanyLinkCount     = $null
        GuestLinkCount       = $null
        ExternalSharing      = $null
        LastActivityDate     = $null
        SiteType             = $null
        TenantId             = $tenantId
        SiteCollectionId     = $CollectionId
        WebId                = $null
        GroupId              = $null
        SiteName             = $null
        SitePrivacy          = $null
        SiteSensitivity      = $null
        CreatedDateTime      = $null
        LastModifiedDateTime = $null
        ObservedAtUtc        = $observedAtUtc
        ActivitySource       = 'Unknown'
        ActivityWindowDays   = $ActivityWindowDays
        ReportRefreshDate    = $null
        OwnerSource          = 'Unknown'
        OwnerStatus          = 'Unknown'
        IdentityStatus       = if ($CollectionId -and $tenantId) { 'Verified' } else { 'Unknown' }
        InventoryStatus      = $null
        InventorySource      = $Source
        ConcealedUsageRows   = 0
        UsageNameStatus      = $null
        ExcludedPersonalRows = 0
        StorageSource        = 'Unknown'
        LockState            = $null
        ArchiveStatus        = $null
    }
}

# One tenant per invocation. Keep the original Graph ID for existing consumers
# and the collection and web GUIDs separately. Never match on name or URL.
$rows = [System.Collections.Generic.List[object]]::new()
$byId = @{}
$excludedPersonal = 0
$concealedRows = 0
$hashedRows = 0
$readableRows = 0
$usageFailed = $false
# Usage is independent evidence. Never use lastModifiedDateTime for activity
# or a drive owner for site ownership. Preserve valid sites after a report error.
$usage = @()
# The site usage report is a Global-only API. Do not turn an unsupported
# cloud into a consent failure or discard valid application inventory.
$usageUnsupported = $graphContext.Environment -in 'USGov','USGovDoD','China'
if ($usageUnsupported) {
    if (!$appOnly -and !$DiscoverSites) {
        throw 'SharePoint usage reports are unavailable in this Graph cloud. Use site discovery, application inventory or a site URL.'
    }
    Write-Warning 'SharePoint usage reports are unavailable in this Graph cloud. Activity and reported owners are unknown.'
}
else {
    $tempFile = [System.IO.Path]::GetTempFileName()
    try {
        $reportUri = "/v1.0/reports/getSharePointSiteUsageDetail(period='D$ActivityWindowDays')"
        Invoke-SafeGraphRequest -Uri $reportUri -OutputFilePath $tempFile -Verbose:$false
        $usage = @(Import-Csv -LiteralPath $tempFile)
        if ($usage.Count -and $usage[0].PSObject.Properties.Name -notcontains 'Site Id') {
            throw 'Missing site usage columns.'
        }
    }
    catch {
        $usageFailed = $true
        $gap.Usage++
        $usage = @()
        Write-Warning ('GraphCollectionIncomplete: The SharePoint site usage report was unavailable. Activity and owner details are unknown. ' +
            'To fix: grant Reports.Read.All, and a reporting role such as Reports Reader to a signed-in account, then run the assessment again.')
    }
    finally {
        Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue
    }
}

# Only the picker and automatic permission review request delegated search.
# Search independently of masked usage, without attempting to undo concealment.
$searchSites = $DiscoverSites -and !$appOnly
if ($searchSites) {
    foreach ($record in $usage) {
        if ((!$record.'Tenant Id' -or $record.'Tenant Id' -eq $tenantId) -and
            $record.'Site URL' -match '^https://[^/?#@]+(?:/[^?#]*)?$' -and
            (ConvertTo-SpoInventoryGuid -Value $record.'Site Id')) {
            $searchSites = $false
            break
        }
    }
}

if ($appOnly -or $searchSites) {
    $graphHost = switch ($graphContext.Environment) {
        'USGov'    { 'graph.microsoft.us' }
        'USGovDoD' { 'dod-graph.microsoft.us' }
        'China'    { 'microsoftgraph.chinacloudapi.cn' }
        'Global'   { 'graph.microsoft.com' }
        default    { $null }
    }
    $fields = 'id,name,displayName,webUrl,createdDateTime,lastModifiedDateTime,isPersonalSite,sharepointIds'
    if ($searchSites) {
        $gap.Search++
        $source = 'Search'
        $uri = '/v1.0/sites?search=*&$select=' + $fields
        $continuation = '^(?:https://(?<origin>[a-z0-9.-]+))?/v1\.0/sites\?[^#\s]+$'
    } else {
        $source = 'Sites'
        $uri = '/v1.0/sites/getAllSites?$select=' + $fields
        $continuation = '^(?:https://(?<origin>[a-z0-9.-]+))?/v1\.0/sites/(?:oneDrive\.)?getAllSites\?[^#\s]+$'
    }
    $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    try {
        do {
            if ($seen.Count -ge $MaxPages -or -not $seen.Add($uri)) { throw 'Page bound or repeated continuation.' }
            if ($searchSites -and (Get-MgContext).TenantId -ne $tenantId) { throw 'Tenant changed.' }
            $page = Invoke-SafeGraphRequest -Method GET -Uri $uri -ExpectCollection -FirstPageOnly -IncludeNextLink -Verbose:$false
            foreach ($site in $page.value) {
                if ($site.isPersonalSite -eq $true -or $site.webUrl -match '^https://[^/]+/personal/') {
                    $excludedPersonal++
                    continue
                }
                if ($site.sharepointIds.tenantId -and $site.sharepointIds.tenantId -ne $tenantId) {
                    $gap.OtherTenant++
                    continue
                }
                $parts = [string]$site.id -split ','
                $collectionId = ConvertTo-SpoInventoryGuid -Value $parts[1]
                $webId = ConvertTo-SpoInventoryGuid -Value $parts[2]
                if ($parts.Count -ne 3 -or -not $collectionId -or -not $webId -or
                    $parts[0] -notmatch '^[a-z0-9.-]+$' -or $site.webUrl -notmatch '^https://[^/?#@]+(?:/[^?#]*)?$') {
                    $gap.Identity++
                    continue
                }
                if ($byId.ContainsKey($collectionId)) {
                    if ($byId[$collectionId].WebId -ne $webId) {
                        $byId[$collectionId].IdentityStatus = 'Conflict'
                    }
                    continue
                }
                $row = Get-SpoInventoryRowTemplate -Source $source -CollectionId $collectionId -Url $site.webUrl
                $row.SiteId = $site.id
                $row.WebId = $webId
                $row.SiteName = if ($site.displayName) { $site.displayName } else { $site.name }
                $row.CreatedDateTime = $site.createdDateTime
                $row.LastModifiedDateTime = $site.lastModifiedDateTime
                $row.IsDeleted = $false
                if (($site.sharepointIds.siteId -and $site.sharepointIds.siteId -ne $collectionId) -or
                    ($site.sharepointIds.webId -and $site.sharepointIds.webId -ne $webId)) {
                    $row.IdentityStatus = 'Conflict'
                }
                $rows.Add($row)
                $byId[$collectionId] = $row
            }
            # Microsoft can return oneDrive.getAllSites in the continuation.
            # Never follow another cloud, arbitrary resource or non-HTTPS URL.
            $uri = $page.'@odata.nextLink'
            if ($null -ne $uri) {
                if ($uri -isnot [string] -or $uri -notmatch $continuation -or
                    ($Matches.origin -and $Matches.origin -ne $graphHost)) {
                    throw 'Unexpected site continuation.'
                }
            }
        } while ($uri)
    }
    catch {
        $gap.SiteList++
        Write-Warning ('GraphCollectionIncomplete: The SharePoint site list stopped early, so sites may be missing. Sites read before that are kept. ' +
            'To fix: check that Sites.Read.All is granted, then run the assessment again.')
    }
}

if ($usageFailed -and !$rows.Count) {
    throw 'SharePoint inventory unavailable. Check Reports.Read.All and the reporting role or Sites.Read.All for site discovery.'
}

$masked = '^[0-9a-f]{16,}$'
$siteCount = $rows.Count
foreach ($record in $usage) {
    if ($record.'Tenant Id' -and $record.'Tenant Id' -ne $tenantId) {
        $gap.OtherTenant++
        continue
    }
    $url = ([string]$record.'Site URL').Trim()
    $id = ConvertTo-SpoInventoryGuid -Value $record.'Site Id'
    # The report privacy setting replaces the site ID with zeros, blanks the URL and
    # hashes owners. A blank URL alone proves nothing: Microsoft can omit it anyway.
    if ($id -or $url -match '^https://') { $readableRows++ }
    elseif (@($record.'Site Id',$url,$record.'Owner Display Name',$record.'Owner Principal Name') -match $masked) { $hashedRows++ }
    if ($record.'Root Web Template' -like 'SPSPERS*' -or $url -match '^https://[^/]+/personal/') {
        $excludedPersonal++
        continue
    }
    # Match a record without a URL to its enumerated site by collection ID.
    $enumerated = $id -and $byId.ContainsKey($id) -and $byId[$id].InventorySource -like 'Sites*'
    $concealed = $record.'Site Id' -match $masked -or $url -match $masked -or (!$url -and !$enumerated)
    if ($concealed) {
        $concealedRows++
        # A masked usage record could refer to any enumerated site. Counting
        # both inflates site totals and matching the hash would defeat privacy.
        if ($siteCount) {
            $gap.NoAddress++
            continue
        }
    }
    if ($concealed -or ($url -and $url -notmatch '^https://[^/?#@]+(?:/[^?#]*)?$')) {
        $url = $null
        $id = $null
    }
    if ($id -and $byId.ContainsKey($id)) {
        $row = $byId[$id]
        if ($row.IdentityStatus -eq 'Conflict' -or $row.InventorySource -ne 'Sites') {
            $row.IdentityStatus = 'Conflict'
            continue
        }
        $row.InventorySource = 'SitesAndUsage'
    }
    else {
        $row = Get-SpoInventoryRowTemplate -Source 'Usage' -CollectionId $id -Url $url
        if ($concealed) { $row.IdentityStatus = 'Concealed' }
        if ($id) { $byId[$id] = $row }
        $rows.Add($row)
    }

    $deleted = $false
    if ([bool]::TryParse([string]$record.'Is Deleted', [ref]$deleted)) { $row.IsDeleted = $deleted }
    if ($appOnly -and $row.InventorySource -eq 'Usage' -and -not $row.IsDeleted) {
        if ($concealed) { $gap.NoAddress++ } else { $gap.UsageOnly++ }
    }
    $row.SiteType = $record.'Root Web Template'
    $row.GroupId = ConvertTo-SpoInventoryGuid -Value $record.'Group Id'
    $row.SitePrivacy = $record.'Site Privacy'
    $row.SiteSensitivity = $record.'Site Sensitivity Label Id'
    $row.LockState = $record.'Lock State'
    $row.ArchiveStatus = $record.'Archive Status'
    $row.ReportRefreshDate = ConvertTo-SpoInventoryDate -Value $record.'Report Refresh Date'
    $row.LastActivityDate = ConvertTo-SpoInventoryDate -Value $record.'Last Activity Date'
    if (-not $row.ReportRefreshDate -or $record.'Report Period' -notin "$ActivityWindowDays","D$ActivityWindowDays" -or
        ($record.'Last Activity Date' -and -not $row.LastActivityDate) -or $row.LastActivityDate -gt $row.ReportRefreshDate) {
        $row.LastActivityDate = $null
        $gap.Dates++
    }
    else {
        $row.ActivitySource = 'SharePointSiteUsageDetail'
        $row.ActiveFileCount = $record.'Active File Count'
        $row.PageViewCount = $record.'Page View Count'
        # Optional usage fields count sharing events. A missing column is
        # unknown, and even a positive count cannot establish a current grant.
        if (!$concealed) {
            $eventFields = @{
                AnonymousLinkCount = 'Anonymous Link Count'
                CompanyLinkCount = 'Company Link Count'
                GuestLinkCount = 'Secure Link For Guest Count'
            }
            foreach ($field in $eventFields.Keys) {
                $n = [string]$record.($eventFields[$field])
                if ($n -match '^[0-9]{1,15}\z') { $row.$field = [long]$n }
            }
            $sharing = [string]$record.'External Sharing'
            if ($sharing -in 'Anyone','ExternalUserAndGuestSharing','ExternalUserSharingOnly','ExistingExternalUserSharingOnly',
                'Enabled','On','True','Disabled','Off','False') { $row.ExternalSharing = $sharing }
        }
    }
    $row.StorageUsedMB = ConvertTo-SpoInventorySize -Bytes $record.'Storage Used (Byte)'
    $row.StorageAllocatedMB = ConvertTo-SpoInventorySize -Bytes $record.'Storage Allocated (Byte)'
    if ($null -ne $row.StorageUsedMB -or $null -ne $row.StorageAllocatedMB) { $row.StorageSource = 'SharePointSiteUsageDetail' }
    $row.FileCount = $record.'File Count'
    if ($concealed -or $record.'Owner Display Name' -match $masked -or $record.'Owner Principal Name' -match $masked) {
        $row.OwnerStatus = 'Concealed'
    }
    elseif ($record.'Owner Principal Name' -or $record.'Owner Display Name') {
        $row.OwnerDisplayName = $record.'Owner Display Name'
        $row.OwnerPrincipalName = $record.'Owner Principal Name'
        $row.OwnerSource = 'SharePointSiteUsageDetail'
        $row.OwnerStatus = 'Reported'
    }
}

$byUrl = @{}
foreach ($row in $rows) {
    if (-not $row.SiteUrl) { continue }
    $key = $row.SiteUrl.TrimEnd('/')
    if ($byUrl.ContainsKey($key)) {
        $row.IdentityStatus = 'Conflict'
        $byUrl[$key].IdentityStatus = 'Conflict'
    }
    $byUrl[$key] = $row
}
if (-not $SkipDriveLookup -and !$searchSites) {
    foreach ($row in $rows) {
        if (-not $row.WebId -or $row.IdentityStatus -ne 'Verified' -or $row.IsDeleted -or $row.StorageSource -ne 'Unknown') { continue }
        try {
            $quota = (Invoke-SafeGraphRequest -Uri ('/v1.0/sites/' + $row.SiteId + '/drive?$select=quota') -Verbose:$false -WarningAction SilentlyContinue).quota
            $row.StorageUsedMB = ConvertTo-SpoInventorySize -Bytes $quota.used
            $row.StorageAllocatedMB = ConvertTo-SpoInventorySize -Bytes $quota.total
            if ($quota) { $row.StorageSource = 'DefaultDriveQuota' }
        }
        catch {
            $gap.Quota++
        }
    }
}

$usageNameStatus = if ($hashedRows -gt $readableRows) { 'Concealed' } elseif ($readableRows) { 'Visible' } else { 'Unknown' }
# A signed-in account can get hidden names because of its role, so only an
# application run can point to the tenant's report privacy setting.
if ($appOnly -and $usageNameStatus -eq 'Concealed') {
    $gap.Concealed = $gap.NoAddress
    $gap.NoAddress = 0
}
$gap.Conflict = @($rows | Where-Object IdentityStatus -EQ 'Conflict').Count
$coverage = if (@($gap.Values | Where-Object { $_ }).Count) { 'Partial' } elseif ($appOnly) { 'Complete' } else { 'UsageOnly' }

# Leave out what another cause already explains: sites missing from a list that
# stopped early, and records without an address when a search replaced them.
if ($gap.SiteList) { $gap.UsageOnly = 0 }
if ($gap.Search) { $gap.NoAddress = 0 }
# One warning per cause. The text after "To fix:" becomes the action in the issues log.
$gapNotes = [ordered]@{
    Search      = 'The usage report had no usable site IDs and addresses, so sites came from a search. It lists only sites the signed-in account can open. ' +
        'To fix: run with an app registration that has Sites.Read.All to list every site.'
    Concealed   = "Microsoft 365 hides names in usage reports, so $($gap.Concealed) usage record(s) could not be matched to sites. Reported owners and activity are unknown. The site list is not affected. " +
        'To fix: if your privacy rules allow it, open Settings > Org settings > Services > Reports in the Microsoft 365 admin center, clear "Conceal user, group, and site names in all reports", then run the assessment again.'
    NoAddress   = "$($gap.NoAddress) usage record(s) have no site address or known site ID, so their owner and activity could not be matched to a site. " +
        'To fix: run the assessment again after the usage report refreshes. Microsoft sometimes leaves the address out.'
    UsageOnly   = "$($gap.UsageOnly) site(s) are in the usage report but not in the site list, so their current details are unknown. " +
        'To fix: look them up in the SharePoint admin center. The usage report can be a few days behind.'
    Dates       = "$($gap.Dates) usage record(s) have a missing or unexpected report date or period, so their activity is unknown. " +
        'To fix: run the assessment again after the usage report refreshes.'
    Quota       = "Storage could not be read for $($gap.Quota) site(s). " +
        'To fix: check that Sites.Read.All is granted and that the sites are not locked, then run the assessment again.'
    Conflict    = "$($gap.Conflict) inventory record(s) have conflicting site IDs or addresses and were not merged. " +
        'To fix: compare the records marked Conflict with the SharePoint admin center.'
    Identity    = "$($gap.Identity) site(s) were returned without a usable ID or address and were left out. " +
        'To fix: run the assessment again, then compare the number of sites with the SharePoint admin center.'
    OtherTenant = "$($gap.OtherTenant) record(s) name another tenant and were left out. " +
        'To fix: check that the run is connected to the right tenant.'
}
foreach ($cause in $gapNotes.Keys) {
    if ($gap[$cause]) { Write-Warning "GraphCollectionIncomplete: $($gapNotes[$cause])" }
}
Write-Verbose "SharePoint inventory retained $($rows.Count) records. Excluded $excludedPersonal personal site records."
foreach ($row in $rows) {
    $row.UsageNameStatus = $usageNameStatus
    if ($usageUnsupported) { $row.ActivitySource = 'UnsupportedCloud' }
    $row.InventoryStatus = $coverage
    $row.ConcealedUsageRows = $concealedRows
    $row.ExcludedPersonalRows = $excludedPersonal
}
$results = @($rows | Sort-Object -Property SiteUrl, SiteId)
if ($OutputPath) {
    $results | Export-Csv -LiteralPath $OutputPath -Encoding UTF8
    Write-Output "Exported SharePoint inventory ($($results.Count) sites) to $OutputPath"
}
else {
    Write-Output $results
}
