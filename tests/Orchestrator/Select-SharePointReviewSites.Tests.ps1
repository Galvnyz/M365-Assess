Describe 'Select-SharePointReviewSites' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Collaboration/SharePointReviewGraph.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/Select-SharePointReviewSites.ps1"
        $tenant = '11111111-1111-1111-1111-111111111111'
        $web = '22222222-2222-2222-2222-222222222222'
        function New-InventorySite([int]$Number, [switch]$Usage) {
            $collection = '33333333-3333-3333-3333-{0:d12}' -f $Number
            [pscustomobject]@{
                TenantId = $tenant
                SiteCollectionId = $collection
                SiteId = if ($Usage) { $collection } else { "example.sharepoint.com,$collection,$web" }
                WebId = if (!$Usage) { $web }
                SiteUrl = "https://example.sharepoint.com/sites/team$Number"
                SiteName = if (!$Usage) { "Team $Number" }
                SiteType = 'GROUP#0'
                IdentityStatus = 'Verified'
                InventorySource = if ($Usage) { 'Usage' } else { 'Sites' }
                IsDeleted = 'False'
                IsPersonalSite = ''
                LockState = ''
                ArchiveStatus = ''
            }
        }
    }

    BeforeEach {
        $script:answers = [Collections.Generic.Queue[string]]::new()
        Mock Read-Host { $script:answers.Dequeue() }
        Mock Write-Host {}
    }

    It 'selects the first N unique collections in GUID order, preserving original rows and identifiers' {
        $first = New-InventorySite 1 -Usage
        $second = New-InventorySite 2
        $second.LockState = 'Unlock'
        $second.ArchiveStatus = 'Active'
        $sites = @((New-InventorySite 3), $second, $first)
        $picked = @(Select-SharePointReviewSites -Sites $sites -TenantId $tenant -InspectSites 2)
        $picked.Count | Should -Be 2
        [object]::ReferenceEquals($picked[0], $first) | Should -BeTrue
        [object]::ReferenceEquals($picked[1], $second) | Should -BeTrue
        Should -Invoke Read-Host -Exactly -Times 0
    }

    It 'accepts hidden site addresses only for verified non-personal composite IDs' {
        $app = New-InventorySite 1
        $app.SiteUrl = ''
        $usage = New-InventorySite 2 -Usage
        $usage.SiteUrl = 'abcdef0123456789'
        $unknown = New-InventorySite 3
        $unknown.SiteUrl = ''
        $unknown.InventorySource = ''
        $personal = New-InventorySite 4
        $personal.SiteUrl = ''
        $personal.SiteId = $personal.SiteId.Replace('example.', 'example-my.')
        $sites = @($usage, $app, $personal, $unknown)
        $picked = @(Select-SharePointReviewSites -Sites $sites -TenantId $tenant -InspectSites 25)
        $picked.Count | Should -Be 1
        $picked[0].SiteId | Should -Be $app.SiteId
    }

    It 'excludes <Field> = <Value> before applying the count' -ForEach @(
        @{ Field = 'TenantId'; Value = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' }
        @{ Field = 'SiteCollectionId'; Value = '' }
        @{ Field = 'SiteId'; Value = 'not-a-site-id' }
        @{ Field = 'WebId'; Value = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' }
        @{ Field = 'IdentityStatus'; Value = 'Conflict' }
        @{ Field = 'IdentityStatus'; Value = 'Concealed' }
        @{ Field = 'IdentityStatus'; Value = '' }
        @{ Field = 'SiteType'; Value = 'SPSPERS#10' }
        @{ Field = 'IsPersonalSite'; Value = 'True' }
        @{ Field = 'IsDeleted'; Value = '1' }
        @{ Field = 'LockState'; Value = 'ReadOnly' }
        @{ Field = 'LockState'; Value = 'NoAccess' }
        @{ Field = 'ArchiveStatus'; Value = 'RecentlyArchived' }
        @{ Field = 'SiteUrl'; Value = 'https://example.sharepoint.com/personal/user' }
        @{ Field = 'SiteUrl'; Value = 'https://example.sharepoint.com/sites/team?secret=value' }
        @{ Field = 'SiteUrl'; Value = 'https://other.sharepoint.com/sites/team' }
    ) {
        $bad = New-InventorySite 1
        $bad.$Field = $Value
        $good = New-InventorySite 2
        $picked = @(Select-SharePointReviewSites -Sites @($bad, $good) -TenantId $tenant -InspectSites 1)
        $picked.Count | Should -Be 1
        $picked[0].SiteId | Should -Be $good.SiteId
    }

    It 'excludes every row for a repeated ID or conflicting canonical address' {
        $first = New-InventorySite 1
        $second = New-InventorySite 2
        $third = New-InventorySite 3 -Usage
        $third.SiteUrl = $second.SiteUrl.ToUpperInvariant() + '/'
        $sites = @($first, $second, $first, $third)
        @(Select-SharePointReviewSites -Sites $sites -TenantId $tenant -SelectSites).Count | Should -Be 0
        Should -Invoke Read-Host -Exactly -Times 0
    }

    It 'does not select any site without an active mode, a tenant or eligible inventory' {
        $site = New-InventorySite 1
        @(Select-SharePointReviewSites -Sites @() -TenantId $tenant -SelectSites).Count | Should -Be 0
        @(Select-SharePointReviewSites -Sites $site -TenantId $tenant).Count | Should -Be 0
        @(Select-SharePointReviewSites -Sites $site -TenantId ([guid]::Empty) -SelectSites).Count | Should -Be 0
        { Select-SharePointReviewSites -Sites $site -TenantId $tenant -InspectSites 1 -SelectSites } | Should -Throw
        { Select-SharePointReviewSites -Sites $site -TenantId $tenant -InspectSites 26 } | Should -Throw
        Should -Invoke Read-Host -Exactly -Times 0
    }

    It 'uses stable site numbers across pages and accepts a selection spanning pages' {
        $sites = @(26..1 | ForEach-Object { New-InventorySite $_ -Usage })
        foreach ($answer in 'n','P','26, 1') { $script:answers.Enqueue($answer) }
        $picked = @(Select-SharePointReviewSites -Sites $sites -TenantId $tenant -InspectSites 0 -SelectSites)
        $picked.SiteUrl | Should -Be @($sites[0].SiteUrl, $sites[25].SiteUrl)
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like '*26. *sites/team26' }
        Should -Invoke Read-Host -Times 3 -Exactly
    }

    It 're-prompts on invalid, duplicate or excessive selections without emitting partial results' {
        $sites = @(1..26 | ForEach-Object { New-InventorySite $_ })
        foreach ($answer in '1,0','1,27','1,1','1,2.5','3,', (1..26 -join ','), '2') { $script:answers.Enqueue($answer) }
        $picked = @(Select-SharePointReviewSites -Sites $sites -TenantId $tenant -SelectSites)
        $picked.Count | Should -Be 1
        $picked[0].SiteId | Should -Be $sites[1].SiteId
        Should -Invoke Read-Host -Times 7 -Exactly
    }

    It 'filters by name or URL locally and accepts only numbers from the current list' {
        $sites = @(1..40 | ForEach-Object { New-InventorySite $_ })
        $sites[38].SiteName = 'HR - Benefits'
        foreach ($answer in '/benefits','/missing','2','/','/TEAM40','1') { $script:answers.Enqueue($answer) }
        $picked = @(Select-SharePointReviewSites -Sites $sites -TenantId $tenant -SelectSites)
        $picked.SiteId | Should -Be $sites[39].SiteId
        Should -Invoke Write-Host -Times 3 -Exactly -ParameterFilter { $Object -like '*1. HR - Benefits*' }
    }

    It 'cancels on blank input and keeps site names on a single line' {
        $site = New-InventorySite 1
        $site.SiteName = "Finance$([char]10)Team"
        $script:answers.Enqueue('  ')
        @(Select-SharePointReviewSites -Sites $site -TenantId $tenant -SelectSites).Count | Should -Be 0
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like '*Finance Team*sites/team1' }
        Should -Invoke Read-Host -Times 1 -Exactly
    }
}
