Describe 'SharePoint review in a parallel worker' {
    BeforeAll {
        $script:src = (Resolve-Path "$PSScriptRoot/../../src/M365-Assess").Path
        . "$script:src/Orchestrator/ParallelCollection.ps1"
        . "$script:src/Orchestrator/AssessmentHelpers.ps1"
        . "$script:src/Orchestrator/Invoke-SharePointReview.ps1"
        function Write-AssessmentLog { param($Level, $Message, $Section, $Collector, $Detail) }

        $script:root = Join-Path $TestDrive 'root'
        $null = New-Item -ItemType Directory -Path "$script:root/Fake"
        Copy-Item -Path "$script:src/Orchestrator", "$script:src/Common", "$script:src/Collaboration", "$script:src/Setup", "$script:src/controls" -Destination $script:root -Recurse
        $script:tenant = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'

        # Stand-in tenant, used by the worker and by the sequential comparison.
        $script:graph = @'
function global:Get-MgContext { [CmdletBinding()]param() @{ TenantId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'; Environment = 'Global'; ClientId = 'app' } }
function global:Invoke-MgGraphRequest {
    [CmdletBinding()]param($Method, $Uri)
    $path = ([string]$Uri).Split('?')[0]
    if ($path -match '^/v1.0/sites/([^/]+)$') { return @{ id = $Matches[1]; isPersonalSite = $false } }
    if ($path -match '-(\d{12}),[^/]+/drives$') { return @{ value = @(@{ id = "drive$($Matches[1])" }) } }
    if ($path -like '*/root') { return @{ id = 'root1' } }
    if ($path -like '*/children') { return @{ value = @() } }
    if ($path -like '*/permissions') { return @{ value = @(@{ id = 'p1'; roles = @('write'); link = @{ scope = 'anonymous'; type = 'edit' } }) } }
    throw 'Unexpected read'
}
'@
        Set-Content -Path "$script:root/Common/Connect-Service.ps1" -Value ("param(`$Service, `$TenantId, `$ClientId, `$M365Environment, [securestring]`$ClientSecret)`n" + $script:graph)
        Set-Content -Path "$script:root/Fake/Get-Inventory.ps1" -Value @'
param([switch]$Warn, [switch]$Crash)
if ($Crash) { [Environment]::Exit(7) }
if ($Warn) { Write-Warning 'Could not read some sites' }
foreach ($i in 1..3) {
    $guid = '11111111-1111-1111-1111-{0:d12}' -f $i
    [pscustomobject]@{
        TenantId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'; SiteId = "contoso.sharepoint.com,$guid,bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"; SiteCollectionId = $guid
        SiteUrl = "https://contoso.sharepoint.com/sites/site-$i"; SiteName = "Site $i"; IdentityStatus = 'Verified'; IsDeleted = $false
        ReportRefreshDate = [datetime]::UtcNow.AddDays(-1).ToString('yyyy-MM-dd'); SitePrivacy = if ($i -eq 2) { 'Public' }
    }
}
'@
        function Get-ReviewParameter {
            param([string]$Folder, [string]$Tenant = $script:tenant)
            @{
                AssessmentFolder = $Folder; TenantId = $Tenant; InspectAll = $true; InspectSites = 0; SelectSites = $false
                BatchSize = 2; ResolveAccess = $false; ReadSitePolicy = $false; IncludeFiles = $false; MaxItems = 50; MaxRequests = 100; MaxSeconds = 60
            }
        }
        function Start-Review {
            param([hashtable]$Parameter, [hashtable]$Inventory = @{}, [int]$Graph = 1)
            $plan = @([PSCustomObject]@{ Name = '31-SharePoint-Inventory'; Section = 'Inventory'; Service = 'Graph'; Collector = @{ Script = 'Fake/Get-Inventory.ps1' }; Parameters = $Inventory })
            $plan += New-ParallelReviewJob -Plan $plan -Parameter $Parameter
            $connection = @{ TenantId = 'ok'; ClientId = 'app'; M365Environment = 'commercial'; ClientSecret = (ConvertTo-SecureString 'p@ss' -AsPlainText -Force) }
            Start-ParallelCollection -Plan $plan -WorkerCount ([ordered]@{ Graph = $Graph; SharePointReview = 1 }) -ProjectRoot $script:root -Connection $connection
        }
        function Wait-File {
            param([string]$Path)
            $until = (Get-Date).AddSeconds(60)
            while (-not (Test-Path -LiteralPath $Path)) { if ((Get-Date) -gt $until) { throw "Timed out waiting for $Path" }; Start-Sleep -Milliseconds 100 }
        }
        function Get-StableText { param([string]$Path) (Get-Content -LiteralPath $Path -Raw) -replace '\d{4}-\d\d-\d\dT[\d:.]+Z', 'TIME' }
    }
    BeforeEach {
        $script:folder = (New-Item -ItemType Directory -Path (Join-Path $TestDrive ([guid]::NewGuid()))).FullName
        $script:summary = [System.Collections.Generic.List[PSCustomObject]]::new()
    }

    It 'saves the same files and summary as a sequential review (partial inventory: <Warn>)' -ForEach @{ Warn = $false }, @{ Warn = $true } {
        $parameter = Get-ReviewParameter $folder
        $state = Start-Review -Parameter $parameter -Inventory @{ Warn = $Warn }
        try {
            Wait-File "$($state.QueuePath)/31b-SharePoint-Review.result"
            Receive-ParallelSharePointReview -State $state -Parameter $parameter -AssessmentFolder $folder -SummaryResults $summary 6>$null 3>$null | Should -BeTrue
        }
        finally { $messages = Stop-ParallelCollection -State $state -GraceSeconds 20 }
        $messages | Should -BeNullOrEmpty
        Get-ChildItem -LiteralPath $folder -Force | ForEach-Object Name | Sort-Object | Should -Be @('_SharePoint-Scan.csv', '31b-SharePoint-Review.csv')

        $serial = (New-Item -ItemType Directory -Path (Join-Path $TestDrive ([guid]::NewGuid()))).FullName
        . ([scriptblock]::Create($script:graph))
        try {
            $rows = @(& "$script:root/Fake/Get-Inventory.ps1")
            $rows | Export-Csv -LiteralPath "$serial/31-SharePoint-Inventory.csv"
            $serialSummary = [System.Collections.Generic.List[PSCustomObject]]::new()
            $serialSummary.Add([pscustomobject]@{ FileName = '31-SharePoint-Inventory.csv'; Status = $Warn ? 'Partial' : 'Complete'; Items = 3 })
            $serialParameter = Get-ReviewParameter $serial
            Invoke-SharePointReview @serialParameter -SummaryResults $serialSummary 6>$null 3>$null
        }
        finally { Remove-Item Function:\Get-MgContext, Function:\Invoke-MgGraphRequest -ErrorAction SilentlyContinue }

        foreach ($name in '31b-SharePoint-Review.csv', '_SharePoint-Scan.csv') { Get-StableText "$folder/$name" | Should -Be (Get-StableText "$serial/$name") }
        $summary.Count | Should -Be 1
        foreach ($field in 'Section', 'Collector', 'FileName', 'Status', 'Items', 'Error') { $summary[0].$field | Should -Be $serialSummary[1].$field }
        $summary[0].Status | Should -Be ($Warn ? 'Partial' : 'Complete')
    }

    It 'leaves the review to the main session when that collected the inventory' {
        $parameter = Get-ReviewParameter $folder
        $state = Start-Review -Parameter $parameter -Graph 0
        try {
            Receive-ParallelCollectorOutput -State $state -Name '31-SharePoint-Inventory' -Label 'Inventory' -Parameter @{} | Should -BeNullOrEmpty
            $state.Workers[0].Process.WaitForExit(60000) | Should -BeTrue
            Receive-ParallelSharePointReview -State $state -Parameter $parameter -AssessmentFolder $folder -SummaryResults $summary | Should -BeFalse
        }
        finally { Stop-ParallelCollection -State $state | Should -BeNullOrEmpty }
        $summary.Count | Should -Be 0
        Get-ChildItem -LiteralPath $folder -Force | Should -BeNullOrEmpty
    }

    It 'hands the review back when its worker stops halfway, and leaves nothing behind' {
        $parameter = Get-ReviewParameter $folder
        $state = Start-Review -Parameter $parameter
        try {
            Wait-File "$($state.QueuePath)/31b-SharePoint-Review.claim"
            $review = $state.Workers | Where-Object Service -EQ 'SharePointReview'
            $review.Process.Kill($true)
            $null = $review.Process.WaitForExit(20000)
            Remove-Item "$($state.QueuePath)/31b-SharePoint-Review.result" -ErrorAction SilentlyContinue
            Receive-ParallelSharePointReview -State $state -Parameter $parameter -AssessmentFolder $folder -SummaryResults $summary | Should -BeFalse
        }
        finally { $null = Stop-ParallelCollection -State $state }
        Get-ChildItem -LiteralPath $folder -Force | Should -BeNullOrEmpty
    }

    It 'stays in the main session when <Case>' -ForEach @(
        @{ Case = 'it reads site policies'; Change = @{ ReadSitePolicy = $true }; Name = '31-SharePoint-Inventory' }
        @{ Case = 'it opens the site picker'; Change = @{ SelectSites = $true }; Name = '31-SharePoint-Inventory' }
        @{ Case = 'no worker collects the inventory'; Change = @{}; Name = '30-Teams-Inventory' }
    ) {
        New-ParallelReviewJob -Plan @([PSCustomObject]@{ Name = $Name }) -Parameter $Change | Should -BeNullOrEmpty
    }

    It 'waits for the OneDrive inventory too, because both use the SharePoint limit' {
        $plan = '31-SharePoint-Inventory', '32-OneDrive-Inventory', '04-Admin-Roles' | ForEach-Object { [PSCustomObject]@{ Name = $_ } }
        (New-ParallelReviewJob -Plan $plan -Parameter @{}).WaitFor | Should -Be @('31-SharePoint-Inventory', '32-OneDrive-Inventory')
    }
}
