<#
.SYNOPSIS
    Build two fictional SharePoint reviews through the real report and baseline paths.
.DESCRIPTION
    Uses local CSVs only. The input directory is kept outside the generated assessment.
.PARAMETER Folder
    New directory for the synthetic inputs, baseline and offline HTML reports.
.EXAMPLE
    ./tests/JavaScript/spo-fixture.ps1 -Folder ./spo-example
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Folder)

$ErrorActionPreference = 'Stop'
if (Test-Path -LiteralPath $Folder) { throw 'Use a fresh directory for this sample.' }
$src = "$PSScriptRoot/../../src/M365-Assess"
. "$src/Orchestrator/AssessmentHelpers.ps1"
. "$src/Orchestrator/Invoke-SharePointReview.ps1"
. "$src/Orchestrator/SharePointReviewBaseline.ps1"
. "$src/Common/Get-RedactionRules.ps1"
$markers = 'private-canary|Project Atlas|Former partner|HR operations|Project sponsor|Partner team|eeeeeeee-1111|Publishing lead|Atlas visitors|Legal workspace'
$referenceScore = $null
$tenant = 'aaaaaaaa-1111-2222-3333-444444444444'
$web = 'bbbbbbbb-1111-2222-3333-444444444444'
$folderId = 'cccccccc-1111-2222-3333-444444444444'
$names = @('HR operations','Project Atlas','Legal workspace','Research archive','Employee handbook')
$owners = @('HR systems','Project sponsor','Legal operations','','Internal communications')
$baseline = Join-Path -Path $Folder -ChildPath 'Baseline'
$null = New-Item -Path $baseline -ItemType Directory -Force
$now = [datetime]::UtcNow.Date
foreach ($pass in 'Initial','Recheck') {
    $run = (New-Item -Path (Join-Path $Folder $pass) -ItemType Directory).FullName
    $exports = (New-Item -Path (Join-Path $Folder "Inputs-$pass") -ItemType Directory).FullName
    $when = if ($pass -eq 'Initial') { $now.AddDays(-8) } else { $now.AddDays(-1) }
    $stamp = $when.ToString('yyyy-MM-dd')
    $summary = [Collections.Generic.List[pscustomobject]]::new()
    $sites = @(for ($i=0; $i -lt $names.Count; $i++) {
        $id = "dddddddd-1111-2222-3333-44444444444$i"
        [pscustomobject]@{
            SiteId = "example.sharepoint.com,$id,$web"; TenantId = $tenant; SiteCollectionId = $id
            SiteName = $names[$i]; SiteUrl = "https://example.sharepoint.com/sites/pilot$i"
            SiteType = if ($i -eq 4) { 'Communication site' } else { 'Team site' }
            SitePrivacy = if ($i -ne 4) { 'Private' }
            OwnerDisplayName = $owners[$i]; OwnerStatus = if ($owners[$i]) { 'Reported' } else { 'Unknown' }
            LastActivityDate = if ($i -eq 3) { $when.AddDays(-300).ToString('yyyy-MM-dd') } else { $stamp }
            ActivitySource = 'SharePointSiteUsageDetail'; ReportRefreshDate = $stamp
            IdentityStatus = 'Verified'; InventoryStatus = if ($i -eq 3) { 'Partial' } else { 'Complete' }; IsDeleted = $false
        }
    })
    $sites | Export-Csv -LiteralPath "$run/31-SharePoint-Inventory.csv"
    [pscustomobject]@{TenantId=$tenant; OrgDisplayName='Contoso · Fictional pilot'; DefaultDomain='example.invalid'} |
        Export-Csv -LiteralPath "$run/01-Tenant-Info.csv"
    @(
        'CheckId,Category,Setting,CurrentValue,Status,RecommendedValue,Remediation'
        'SPO-SHARING-001.1,External Sharing,SharePoint external sharing,Anyone,Fail,Existing guests,Review the organization setting and site exceptions.'
        'SPO-SHARING-004.1,External Sharing,Default sharing link,Specific people,Pass,Specific people,Keep this default.'
        'SPO-SITE-002.1,External Sharing,Sensitive site external sharing,Manual verification required,Review,Confirm intended audience,Check the site permissions and classification.'
    ) | Set-Content -LiteralPath "$run/20b-SharePoint-Security-Config.csv"
    foreach ($file in '01-Tenant-Info','31-SharePoint-Inventory','20b-SharePoint-Security-Config') {
        $summary.Add([pscustomobject]@{
            Section = if ($file -like '01-*') { 'Tenant' } else { 'Collaboration' }
            Collector = $file; FileName = "$file.csv"; Status = 'Complete'
            Items = @(Import-Csv -LiteralPath "$run/$file.csv").Count; Duration = '00:01'; Error = ''
        })
    }
    $hr,$project,$legal,$archive,$handbook = $sites.SiteCollectionId
    $role = if ($pass -eq 'Initial') { 'Edit' } else { 'Read' }
    @(
        'Tenant ID,Site ID,Number of users having access,Guest user permissions,Anyone link count,EEEU permission count,Items with unique permissions count,Report date'
        "$tenant,$hr,2500,0,0,1,2,$stamp"
        "$tenant,$project,40,1,0,0,6,$stamp"
        "$tenant,$legal,12,0,3,0,2,$stamp"
        "$tenant,$handbook,2500,0,0,1,0,$stamp"
    ) | Set-Content -LiteralPath "$exports/permissions.csv"
    @(
        'TenantId,SiteId,WebId,ScopeId,ItemType,Item Url,Role definition,Recipient,ParentGroupName,ParentGroupType,ReportDate'
        "$tenant,$hr,$web,$folderId,Folder,/sites/pilot0/private-canary,$role,Everyone except external users,,,$stamp"
        "$tenant,$handbook,$web,$web,Web,/sites/pilot4,Read,Everyone except external users,,,$stamp"
    ) | Set-Content -LiteralPath "$exports/broad.csv"
    @('Site ID,Files with sensitivity label,Label name,Report Date',"$legal,5,Confidential,$stamp") |
        Set-Content -LiteralPath "$exports/labels.csv"
    @('TenantId,SiteId,ObservedAtUtc,SharingCapability,DefaultLinkType,RestrictedContentDiscovery,RestrictedAccessControl',
        "$tenant,$hr,$($when.ToString('o')),Disabled,Direct,True,False") | Set-Content -LiteralPath "$exports/policy.csv"
    # A guest can reach Project Atlas both directly and through two groups.
    # The second run removes the inner membership only. The file grant remains.
    $person = 'eeeeeeee-1111-2222-3333-444444444441'
    $outer = 'eeeeeeee-1111-2222-3333-444444444442'
    $inner = 'eeeeeeee-1111-2222-3333-444444444443'
    $first = 'eeeeeeee-1111-2222-3333-444444444444'
    $second = 'eeeeeeee-1111-2222-3333-444444444445'
    $lead = 'eeeeeeee-1111-2222-3333-444444444446'
    $backup = 'eeeeeeee-1111-2222-3333-444444444447'
    $facts = @(
        @{ SiteId=$hr; AccessRecord='OwnerRoster'; OwnerRole='GroupOwner'; RosterStatus='Complete'; ExpectedCount=2 }
        @{ SiteId=$hr; AccessRecord='Owner'; OwnerRole='GroupOwner'; PrincipalType='User'; PrincipalId=$lead; PrincipalLabel='HR systems'; AccountState='Enabled' }
        @{ SiteId=$hr; AccessRecord='Owner'; OwnerRole='GroupOwner'; PrincipalType='User'; PrincipalId=$backup; PrincipalLabel='People operations'; AccountState='Enabled' }
        @{ SiteId=$project; AccessRecord='OwnerRoster'; OwnerRole='GroupOwner'; RosterStatus='Complete'; ExpectedCount=1 }
        @{ SiteId=$project; AccessRecord='Owner'; OwnerRole='GroupOwner'; PrincipalType='User'; PrincipalId=$lead; PrincipalLabel='Project sponsor'; AccountState='Disabled' }
        @{ SiteId=$project; AccessRecord='Assignment'; ScopeType='Web'; ScopeId=$web; GrantId=$first; PrincipalType='SharePointGroup'; PrincipalId=$outer; Inheritance='Direct'; Role='Read' }
        @{ SiteId=$project; AccessRecord='Assignment'; ScopeType='File'; ScopeId=$folderId; GrantId=$second; PrincipalType='Guest'; PrincipalId=$person; PrincipalLabel='Former partner'; Inheritance='Direct'; Role='Read'; AccountState='Enabled' }
        @{ SiteId=$project; AccessRecord='GroupRoster'; GroupId=$outer; GroupKind='SharePointGroup'; GroupLabel='Atlas visitors'; RosterStatus='Complete'; ExpectedCount=1 }
        @{ SiteId=$project; AccessRecord='Member'; GroupId=$outer; GroupKind='SharePointGroup'; PrincipalType='Group'; PrincipalId=$inner }
        @{ SiteId=$project; AccessRecord='GroupRoster'; GroupId=$inner; GroupKind='Group'; GroupLabel='Partner team'; RosterStatus='Complete'; ExpectedCount=[int]($pass -eq 'Initial') }
        if ($pass -eq 'Initial') {
            @{ SiteId=$project; AccessRecord='Member'; GroupId=$inner; GroupKind='Group'; PrincipalType='Guest'; PrincipalId=$person; PrincipalLabel='Former partner'; AccountState='Enabled' }
        }
        @{ SiteId=$project; AccessRecord='Eligibility'; PrincipalType='Guest'; PrincipalId=$person; Eligibility='Ineligible' }
        @{ SiteId=$legal; AccessRecord='OwnerRoster'; OwnerRole='ChannelOwner'; RosterStatus='Complete'; ExpectedCount=1 }
        @{ SiteId=$legal; AccessRecord='Owner'; OwnerRole='ChannelOwner'; PrincipalType='User'; PrincipalId=$backup; PrincipalLabel='Legal operations'; AccountState='Enabled' }
        # The new export omits the archived project's file grant entirely.
        # A missing observation must not turn into a reported removal.
        if ($pass -eq 'Initial') {
            @{ SiteId=$archive; AccessRecord='Assignment'; ScopeType='File'; ScopeId=$folderId; GrantId=$second; PrincipalType='User'; PrincipalId=$backup; Inheritance='Direct'; Role='Read'; AccountState='Enabled' }
        }
        @{ SiteId=$archive; AccessRecord='OwnerRoster'; OwnerRole='SiteAdmin'; RosterStatus='Denied'; ExpectedCount=0 }
        @{ SiteId=$handbook; AccessRecord='OwnerRoster'; OwnerRole='SiteAdmin'; RosterStatus='Complete'; ExpectedCount=2 }
        @{ SiteId=$handbook; AccessRecord='Owner'; OwnerRole='SiteAdmin'; PrincipalType='User'; PrincipalId=$lead; PrincipalLabel='Internal communications'; AccountState='Enabled' }
        @{ SiteId=$handbook; AccessRecord='Owner'; OwnerRole='SiteAdmin'; PrincipalType='User'; PrincipalId=$backup; PrincipalLabel='Publishing team'; AccountState='Enabled' }
    )
    $headers = @($facts.Keys | Sort-Object -Unique)
    $facts | ForEach-Object {
        $fact = $_
        $out = [ordered]@{TenantId=$tenant;ObservedAtUtc=$when.ToString('o')}
        foreach ($field in $headers) { $out[$field] = $fact[$field] }
        [pscustomobject]$out
    } | Export-Csv "$exports/rosters.csv"
    @('TenantId,SiteId,ObservedAtUtc,SiteKind,RestrictedAccessControl,DlpScope,DlpMode,RestrictedSharePointSearch',
        "$tenant,$project,$stamp,Group,True,Included,Simulation,OutOfScope",
        "$tenant,$legal,$stamp,PrivateChannel,False,Excluded,Unknown,Unknown") | Set-Content "$exports/scope.csv"
    @('Site ID,Items shared with EEEU,Report Date,WindowDays',
        "$archive,8,$($now.AddDays(-42).ToString('yyyy-MM-dd')),7") | Set-Content "$exports/stale.csv"
    $options = @{AssessmentFolder=$run; SummaryResults=$summary; TenantId=$tenant}
    Invoke-SharePointReview @options -ReportPath $exports
    $expected = if ($pass -eq 'Initial') { 30 } else { 28 }
    if ($summary[-1].Status -ne 'Complete' -or $summary[-1].Items -ne $expected) { throw 'Expected all synthetic sources to be recognized.' }
    if ($pass -eq 'Initial') {
        Save-SharePointReviewBaseline @options -BaselineFolder $baseline
        if ((Get-Content "$baseline/_SharePoint-Review.json" -Raw) -match $markers) { throw 'Private label in baseline.' }
    } else {
        $changes = @(Compare-SharePointReviewBaseline @options -BaselineFolder $baseline)
        if ($changes.Status -notcontains 'Narrowed') { throw 'Expected an edit-to-read change.' }
        $lost = @($changes | Where-Object { $_.Dimension -eq 'Membership' -and $_.Status -eq 'Removed' })
        if ($lost.Count -ne 1 -or $lost[0].OtherRoutes -ne 1) { throw 'Expected membership removal with one remaining direct route.' }
        $missing = @($changes | Where-Object { $_.SiteId -eq $archive -and $_.Dimension -eq 'Grant' })
        if ($missing.Count -ne 1 -or $missing[0].Status -ne 'CoverageChanged') { throw 'A missing export is a coverage gap.' }
        $changes | Export-Csv -LiteralPath "$run/31c-SharePoint-Changes.csv"
        $summary.Add([pscustomobject]@{Section='Collaboration'; Collector='SharePoint permission changes'
            FileName='31c-SharePoint-Changes.csv'; Status='Complete'; Items=$changes.Count; Duration='00:01'; Error=''})
    }
    # The report dates evidence against the times a real run records in its log and summary.
    "  Started:  $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" | Set-Content -LiteralPath "$run/_Assessment-Log.txt"
    $version = (Import-PowerShellDataFile -Path "$src/M365-Assess.psd1").ModuleVersion
    @("# M365-Assess v$version -- generated $([datetime]::UtcNow.ToString('o'))") + ($summary | ConvertTo-Csv) |
        Set-Content -LiteralPath "$run/_Assessment-Summary.csv"
    foreach ($mode in 'Full','Lightweight') {
        $output = "$run/SharePoint-$mode.html"
        & "$src/Common/Export-AssessmentReport.ps1" -AssessmentFolder $run -TenantId $tenant -OutputPath $output -ReportMode $mode
        $html = Get-Content -LiteralPath $output -Raw
        # Seed the same scoped owner decision as a saved Full working copy.
        # Keep Lightweight free of private task data until files are attached.
        if ($mode -eq 'Full') {
            $taskKey = ConvertTo-Json -InputObject @($handbook,'broad','Everyone detail',$web,$null,$web,'Web',
                $null,'EEEU',$null,$null,$null,'Read',$null,$null,$null,'Direct') -Compress
            $review = @{
                owner='Internal communications'; profile='Published resource'; approver='Publishing lead'
                rationale='All staff need Read access to the handbook.'; expires=$now.AddDays(90).ToString('yyyy-MM-dd')
            }
            $state = @{siteReviews=@{ $taskKey=$review }} | ConvertTo-Json -Depth 5 -Compress
            $html = $html.Replace('window.REPORT_OVERRIDES = null;', "window.REPORT_OVERRIDES = $state;")
            [IO.File]::WriteAllText($output,$html)
        }
        if ($html -match 'private-canary' -or ($mode -eq 'Lightweight' -and $html -match 'HR operations')) {
            throw 'Unexpected review data in report.'
        }
        $json = [regex]::Match($html, '(?s)<script>\s*window\.REPORT_DATA\s*=\s*(\{.*?\});\s*</script>').Groups[1].Value
        if (!(Test-Json -Json $json -SchemaFile "$src/schemas/report-data.schema.json")) { throw 'Invalid report schema.' }
        $report = $json | ConvertFrom-Json -DateKind String
        $score = $report.domainSummary | ConvertTo-Json -Depth 8 -Compress
        if (!$score -or $report.findings.Count -ne 3 -or ($referenceScore -and $score -ne $referenceScore)) {
            throw 'A site observation changed the tenant totals.'
        }
        $referenceScore = $score
        $redacted = ConvertTo-RedactedReportHtml -Html $html
        if (!$redacted -or $redacted -match $markers) { throw 'Missing or unsafe redacted report.' }
    }
    if ((Get-Content "$run/_Assessment.json" -Raw) -match $markers) { throw 'Private label in bridge JSON.' }
    $workbook = [IO.Compression.ZipFile]::OpenRead((Get-ChildItem "$run/*.xlsx" | Select-Object -First 1).FullName)
    try {
        foreach ($file in $workbook.Entries) {
            $reader = [IO.StreamReader]::new($file.Open())
            try { if ($reader.ReadToEnd() -match $markers) { throw 'Private label in workbook.' } }
            finally { $reader.Dispose() }
        }
    } finally { $workbook.Dispose() }
}
