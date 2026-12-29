Describe 'Batched automatic SharePoint review' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/Invoke-SharePointReview.ps1"
        function Get-MgContext { }
        function Invoke-MgGraphRequest { [CmdletBinding()]param($Uri,$Method) }
        $tenant = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
        $web = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
        function New-SiteInventory([int]$Count) {
            $script:sites = @(foreach ($i in 1..$Count) {
                $guid = '11111111-1111-1111-1111-{0:d12}' -f $i
                [pscustomobject]@{
                    TenantId=$tenant; SiteId="contoso.sharepoint.com,$guid,$web"; SiteCollectionId=$guid
                    SiteUrl="https://contoso.sharepoint.com/sites/private-$i"; SiteName="Secret $i"
                    IdentityStatus='Verified'; IsDeleted=$false
                    OwnerStatus='Reported'; OwnerPrincipalName="person$i@example.org"
                    ReportRefreshDate=[datetime]::UtcNow.AddDays(-1).ToString('yyyy-MM-dd')
                    SitePrivacy=if ($i -eq $Count-1) { 'Public' }
                }
            })
            $script:sites | Export-Csv -LiteralPath "$output/31-SharePoint-Inventory.csv"
            $summary[0].Items = $Count
        }
    }
    BeforeEach {
        $output = (New-Item -Path (Join-Path $TestDrive ([guid]::NewGuid())) -ItemType Directory).FullName
        $summary = [Collections.Generic.List[pscustomobject]]::new()
        $summary.Add([pscustomobject]@{ FileName='31-SharePoint-Inventory.csv'; Status='Complete'; Items=0 })
        $script:params = @{ TenantId=$tenant; AssessmentFolder=$output; SummaryResults=$summary; WarningAction='SilentlyContinue' }
        $script:file = "$output/31b-SharePoint-Review.csv"
        $script:index = "$output/_SharePoint-Scan.csv"
        $script:mode = ''
        $script:active = $tenant
        $script:reads = [Collections.Generic.List[string]]::new()
        $script:owners = [Collections.Generic.List[string]]::new()
        $script:driveCalls = 0
        Mock Get-MgContext { @{TenantId=$script:active; Environment='Global'; Account='reviewer@example.org'} }
        Mock Start-Sleep { }
        Mock Invoke-MgGraphRequest {
            if ($Method -ne 'GET') { throw 'Unexpected method' }
            $path = $Uri.Split('?')[0]
            if ($path -match '^/v1.0/sites/([^/]+)$') {
                $id = $Matches[1]
                $script:reads.Add($id)
                if ($script:reads.Count -eq 1) {
                    if ($script:mode -eq 'deny') { throw '403 private-canary' }
                    if ($script:mode -eq 'cancel') { throw [OperationCanceledException]::new('private-canary') }
                    if ($script:mode -eq 'throttle') { throw '429 private-canary' }
                }
                if ($script:mode -eq 'omitted') {
                    $item = $script:sites | Where-Object SiteId -EQ $id
                    return @{
                        id = $id
                        webUrl = if ($item.SiteName -eq 'Secret 2') { $item.SiteUrl + '/Moved' } else { $item.SiteUrl }
                        sharepointIds = @{tenantId=$tenant;siteId=$item.SiteCollectionId;webId=$web}
                    }
                }
                return @{ id=$id; isPersonalSite=$false }
            }
            if ($path -like '/v1.0/sites/*/drives') {
                $script:driveCalls++
                if ($script:mode -eq 'switch') { $script:active = $web }
                if ($script:mode -eq 'slow') { [Threading.Thread]::Sleep(1100) }
                return @{ value=@() }
            }
            if ($path -match '^/v1.0/users/person([0-9]+)%40example.org$') {
                $script:owners.Add($Matches[1])
                return @{ id=$web; userPrincipalName=[uri]::UnescapeDataString($path.Split('/')[-1]); userType='Member'; accountEnabled=$true }
            }
            throw 'Unexpected read'
        }
    }

    It 'tracks the selected queue across batches and keeps the bar open through final verification' {
        $script:progress = [Collections.Generic.List[object]]::new()
        Mock Write-Progress {
            $script:progress.Add([pscustomobject]@{ Status = $Status; Percent = $PercentComplete; Completed = [bool]$Completed })
        }
        New-SiteInventory 8
        $script:mode = 'deny'
        Invoke-SharePointReview @params -InspectSites 5 -BatchSize 2 -ResolveAccess

        $scans = @($script:progress | Where-Object Status -Like 'Batch *')
        $scans.Percent | Should -Be @(0,20,40,60,80)
        $scans[2].Status | Should -Match 'Batch 2 .*2/5 sites attempted.*1 failed'
        $script:progress[-2].Status | Should -Match 'Verifying batch 3 .*5/5 sites attempted'
        $script:progress[-2].Percent | Should -BeLessThan 100
        $script:progress[-1].Completed | Should -BeTrue
        ($script:progress.Status -join ' ') | Should -Not -Match 'private-|Secret|@example|sharepoint\.com'
    }

    It 'continues across batches when the flag is omitted, excluding a moved site from drive and owner reads' {
        New-SiteInventory 3
        $script:mode = 'omitted'
        Invoke-SharePointReview @params -InspectAll -BatchSize 1 -ResolveAccess
        $queue = @(Import-Csv $index)
        $queue.Count | Should -Be 3
        $queue[2].BatchNumber | Should -Be 3
        ($queue | Where-Object Status -EQ Failed).Reason | Should -Be SiteAddressMismatch
        $script:driveCalls | Should -Be 2
        $script:owners.ToArray() | Should -Be @('1','3')
        $summary[-1].Status | Should -Be Partial
        (Get-Content -LiteralPath $file -Raw) | Should -Not -Match 'private-|/Moved|https:'
    }

    It 'reads all 53 distinct sites in risk order, imports once and records batch boundaries without raw addresses' {
        New-SiteInventory 53
        $inputs = (New-Item -Path "$output/inputs" -ItemType Directory).FullName
        $last = $script:sites[-1]
        @(
            'Tenant ID,Site ID,Number of users having access,Guest user permissions,Anyone link count,EEEU permission count,Items with unique permissions count,Report date'
            "$tenant,$($last.SiteCollectionId),100,0,2,0,0,$($last.ReportRefreshDate)"
        ) | Set-Content -LiteralPath "$inputs/sharing.csv"
        Invoke-SharePointReview @params -InspectAll -ReportPath $inputs
        $script:reads.Count | Should -Be 53
        $script:driveCalls | Should -Be 53
        ($script:reads | Sort-Object -Unique).Count | Should -Be 53
        $script:reads[0] | Should -Be $last.SiteId
        $script:reads[1] | Should -Be $script:sites[-2].SiteId
        $rows = @(Import-Csv -LiteralPath $file)
        @($rows | Where-Object Kind -EQ Snapshot).Count | Should -Be 1
        $coverage = @($rows | Where-Object ScopeType -EQ Site)
        $coverage[0].ReviewPriority | Should -Be High
        $coverage[0].ReviewReason | Should -Match 'Anyone'
        $coverage[25].BatchNumber | Should -Be 2
        $coverage[52].BatchNumber | Should -Be 3
        $coverage[52].ScanOrder | Should -Be 53
        $coverage[52].ReviewPriority | Should -Be Unranked
        $rows[-1].Reason | Should -Match '53 of 53.*3 batches'
        $summary[-1].Items | Should -Be $rows.Count
        $summary[-1].Status | Should -Be Complete
        @(Import-Csv -LiteralPath $index).Count | Should -Be 53
        (Get-Content $index -Raw) | Should -Not -Match 'private-|https:|Secret|@example'
    }

    It 'uses only recent same-tenant baseline observations for ordering and never replays a previous grant (<case>)' -ForEach @(
        @{case='anyone'; preferred=3}, @{case='broad'; preferred=3}, @{case='foreign'; preferred=2},
        @{case='stale'; preferred=2}, @{case='expired'; preferred=2}, @{case='incomplete'; preferred=2}
    ) {
        New-SiteInventory 3
        $root = Join-Path $output 'Baselines'
        $prior = New-Item -ItemType Directory -Path "$root/auto_2026-01-01_$tenant" -Force
        $group = 'B'*64
        $route = @{ Site=$script:sites[2].SiteCollectionId; Group=$group; LinkScope='anonymous' }
        $scope = @{ Status='Comparable'; When=[datetime]::UtcNow.AddDays(-3).ToString('o') }
        $before = @{
            SchemaVersion=1; Status='Complete'; TenantId=$tenant; CapturedUtc=[datetime]::UtcNow.AddDays(-2).ToString('o')
            Routes=@{ ('A'*64)=$route }; Scopes=@{ $group=$scope }
        }
        switch ($case) {
            'broad' { $route.LinkScope=''; $route.Broad=$true }
            'foreign' { $before.TenantId=$web }
            'stale' { $scope.When=[datetime]::UtcNow.AddDays(-60).ToString('o') }
            'expired' { $route.ExpiresUtc=[datetime]::UtcNow.AddDays(-1).ToString('o') }
            'incomplete' { $scope.Status='MissingLibraryCoverage' }
        }
        $before | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath "$prior/_SharePoint-Review.json"
        Invoke-SharePointReview @params -InspectSites 1 -BaselineRoot $root
        $script:reads.ToArray() | Should -Be @($script:sites[$preferred-1].SiteId)
        $rows = @(Import-Csv -LiteralPath $file)
        $rows.Kind | Should -Not -Contain Grant
        if ($preferred -eq 3) { $rows[0].ReviewReason | Should -Match 'last automatic assessment' }
    }

    It 'honors a count above 25 and verifies only confirmed owners within each new batch' {
        New-SiteInventory 28
        $script:mode = 'deny'
        Invoke-SharePointReview @params -InspectSites 26 -BatchSize 10 -ResolveAccess
        $script:reads.Count | Should -Be 26
        $script:owners.Count | Should -Be 25
        $script:owners | Should -Not -Contain '27'
        $script:owners | Should -Not -Contain '28'
        $script:owners | Should -Contain '25'
        $queue = @(Import-Csv $index)
        $queue[0].Status | Should -Be Failed
        $queue[25].BatchNumber | Should -Be 3
        $summary[-1].Status | Should -Be Partial
    }

    It 'rolls the read budget over to the next untouched site and keeps its comparison identity stable' {
        New-SiteInventory 4
        Invoke-SharePointReview @params -InspectAll -MaxRequests 2
        $first = @(Import-Csv $file | Where-Object ScopeType -EQ Site)
        $first.BatchNumber | Should -Be @('1','2','3','4')
        $script:driveCalls | Should -Be 4
        $params.AssessmentFolder = (New-Item -Path "$output/recheck" -ItemType Directory).FullName
        $summary.RemoveAt(1)
        Copy-Item "$output/31-SharePoint-Inventory.csv" -Destination $params.AssessmentFolder
        Invoke-SharePointReview @params -InspectAll -BatchSize 3
        $next = @(Import-Csv "$output/recheck/31b-SharePoint-Review.csv" | Where-Object ScopeType -EQ Site)
        $next.BatchNumber | Should -Be @('1','1','1','2')
        $first.Filters | Should -Be $next.Filters
    }

    It 'checks the owners of a batch that used up its <Limit> while reading files (#1403)' -ForEach @(
        @{ Limit = 'requests'; Budget = @{ MaxRequests = 2 }; Mode = '' }
        @{ Limit = 'time'; Budget = @{ MaxSeconds = 1 }; Mode = 'slow' }
    ) {
        New-SiteInventory 1
        $script:mode = $Mode
        Invoke-SharePointReview @params -InspectAll -ResolveAccess @Budget
        $script:driveCalls | Should -Be 1
        $script:owners.ToArray() | Should -Be @('1')
        @(Import-Csv $file | Where-Object Reason -Match 'Directory review stopped').Count | Should -Be 0
    }

    It 'marks capped sites and advances the queue even if no site can finish in budget' {
        Mock Write-Progress { }
        New-SiteInventory 4
        Invoke-SharePointReview @params -InspectAll -MaxRequests 1
        Should -Invoke Write-Progress -Times 1 -Exactly -ParameterFilter { $Status -like 'Batch 4 *3/4 sites attempted*3 capped*' }
        $script:reads.Count | Should -Be 4
        $script:driveCalls | Should -Be 0
        @(Import-Csv $index | Where-Object Status -EQ Capped).Count | Should -Be 4
        $summary[-1].Status | Should -Be Partial
    }

    It 'propagates <mode> across batches without starting more sites' -ForEach @(
        @{mode='cancel'; reason='Cancelled'}
        @{mode='switch'; reason='TenantChanged'}
        @{mode='throttle'; reason='Throttled'}
    ) {
        Mock Write-Progress { }
        New-SiteInventory 5
        $script:mode = $mode
        if ($mode -eq 'throttle') { $params.MaxRequests = 1 }
        Invoke-SharePointReview @params -InspectAll -BatchSize 1
        Should -Invoke Write-Progress -Times 1 -Exactly -ParameterFilter { $Completed -and $Activity -eq 'SharePoint review' }
        Should -Invoke Write-Progress -Times 0 -Exactly -ParameterFilter { $PercentComplete -eq 100 }
        $script:reads.Count | Should -Be 1
        $queue = @(Import-Csv $index)
        @($queue | Where-Object Status -EQ NotStarted).Count | Should -Be 4
        $summary[-1].Status | Should -Be Partial
        (Import-Csv $file)[-1].Reason | Should -Match $reason
        (Get-Content $file -Raw) | Should -Not -Match 'private-canary'
    }
}
