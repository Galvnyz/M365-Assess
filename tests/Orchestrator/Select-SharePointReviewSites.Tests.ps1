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

    It 'breaks ties by collection GUID and preserves original rows and identifiers' {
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

    Context 'automatic inspection order' {
        BeforeEach {
            $sites = @(1..60 | ForEach-Object { New-InventorySite $_ -Usage:($_ % 2 -eq 0) })
            $now = [datetime]::UtcNow
            $script:prioritySnapshot = @{
                TenantId = $tenant; SiteId = $sites[58].SiteId; Workload = 'SharePoint'
                Kind = 'Snapshot'; Status = 'Imported'; GeneratedUtc = $now.AddDays(-1).ToString('o')
                AnyoneLinks = '2'; Capped = $false
            }
        }

        It 'ranks all eligible sites before limiting the selection, with a deterministic tie break' {
            $sites[0].IsDeleted = 'True'
            $other = $script:prioritySnapshot.Clone()
            $other.SiteId = $sites[50].SiteCollectionId
            $options = @{Sites=$sites; TenantId=$tenant; Evidence=@($script:prioritySnapshot, $other, $script:prioritySnapshot)}
            $all = @(Select-SharePointReviewSites @options -InspectAll)
            $all.Count | Should -Be 59
            $all[0].SiteId | Should -Be $sites[50].SiteId
            $all[1].SiteId | Should -Be $sites[58].SiteId
            $all[2].SiteId | Should -Be $sites[1].SiteId
            $all[-1].SiteId | Should -Be $sites[59].SiteId
            $all[0].ReviewPriority | Should -Be 'High'
            $all[0].ReviewReason | Should -Match 'Anyone link'
            $limited = @(Select-SharePointReviewSites @options -InspectSites 51)
            $limited.SiteId | Should -Be $all[0..50].SiteId
            Should -Invoke Read-Host -Exactly -Times 0
        }

        It 'orders reported access ahead of sharing activity, policy and public privacy' {
            $evidence = @(
                @{Kind='Policy'; SharingCapability='ExternalUserAndGuestSharing'}
                @{Kind='Activity'; LinkScope='anonymous'; ActivityCount=1}
                @{Kind='Snapshot'; ExternalPermissions='9'}
                @{Kind='Grant'; LinkScope='organization'; Role='View'}
                @{Kind='Snapshot'; EeeuPermissions='1'}
                @{Kind='Grant'; PrincipalType='Everyone'; Role='Edit'}
                $script:prioritySnapshot
            )
            for ($i = 0; $i -lt $evidence.Count; $i++) {
                $evidence[$i].SiteId = $sites[$i + 2].SiteId
                $evidence[$i].ObservedAtUtc = $now.AddDays(-2).ToString('o')
                $evidence[$i].TenantId = $tenant
                $evidence[$i].Status = 'Imported'
            }
            $sites[1] | Add-Member -NotePropertyMembers @{SitePrivacy='Public'; ReportRefreshDate=$now.ToString('yyyy-MM-dd')}
            $picked = @(Select-SharePointReviewSites -Sites $sites -TenantId $tenant -InspectSites 9 -Evidence $evidence)
            $picked.SiteId | Should -Be $sites[8..0].SiteId
            $picked.ReviewPriority | Should -Be @('High','High','High','Elevated','Elevated','Elevated','Context','Context','Unranked')
            $picked[1].ReviewReason | Should -Match 'edit permission'
            $picked[5].ReviewReason | Should -Match 'activity'
        }

        It 'uses valid usage signals as context without assuming permissions or using file volume' {
            $metadata = @(
                @{FileCount=100000; PageViewCount=1000000; OwnerStatus='Unknown'; SiteSensitivity='Sensitive'}
                @{AnonymousLinkCount=500; ActivitySource='Unknown'}
                @{CompanyLinkCount=100; ReportRefreshDate=$now.AddDays(-31).ToString('yyyy-MM-dd')}
                @{ExternalSharing='ExternalUserSharingOnly'}
                @{GuestLinkCount=10}
                @{CompanyLinkCount=5}
                @{AnonymousLinkCount=1}
            )
            for ($i = 0; $i -lt $metadata.Count; $i++) {
                if (!$metadata[$i].ReportRefreshDate) { $metadata[$i].ReportRefreshDate = $now.ToString('yyyy-MM-dd') }
                if (!$metadata[$i].ActivitySource) { $metadata[$i].ActivitySource = 'SharePointSiteUsageDetail' }
                $sites[$i] | Add-Member -NotePropertyMembers $metadata[$i]
            }
            $picked = @(Select-SharePointReviewSites -Sites $sites -TenantId $tenant -InspectAll -Evidence $script:prioritySnapshot)
            $picked[0..7].SiteId | Should -Be $sites[58,6,5,4,3,0,1,2].SiteId
            $picked[1..3].ReviewPriority | Should -Be @('Elevated','Elevated','Elevated')
            $picked[4].ReviewPriority | Should -Be Context
            $picked[5..7].ReviewPriority | Should -Be @('Unranked','Unranked','Unranked')
        }

        It 'does not rank unverified, stale, expired, conflicting or malformed observations' {
            $invalid = @(
                @{TenantId=$web}, @{Workload='OneDrive'}, @{SiteCollectionId=$web}, @{Status='Rejected'},
                @{Status='Capped'}, @{Capped='True'}, @{GeneratedUtc=''}, @{GeneratedUtc='not a date'},
                @{GeneratedUtc=$now.AddDays(1).ToString('o')}, @{ObservedAtUtc=$now.AddDays(-31).ToString('o')},
                @{ExpiresUtc=$now.AddHours(-1).ToString('o')}, @{ExpiresUtc='unknown'},
                @{GeneratedUtc=$now.AddHours(2).ToString('o'); ObservedAtUtc=$now.AddHours(-2).ToString('o')},
                @{ObservedAtUtc=$now.AddHours(-2).ToString('o')},
                @{AnyoneLinks='-1'}, @{AnyoneLinks='Unknown'}, @{AnyoneLinks='0000'},
                @{SiteId=$script:prioritySnapshot.SiteId.Replace('example.', 'different.')}, @{Kind='Coverage'}
            )
            $rows = foreach ($override in $invalid) {
                $row = $script:prioritySnapshot.Clone()
                foreach ($field in $override.Keys) { $row[$field] = $override[$field] }
                $row
            }
            $picked = @(Select-SharePointReviewSites -Sites $sites -TenantId $tenant -InspectAll -Evidence $rows)
            $picked.SiteId | Should -Be $sites.SiteId
            $picked[58].ReviewPriority | Should -Be 'Unranked'
        }

        It 'uses the newest observation for a grant while keeping simultaneous permissions and independent routes' {
            $first = @{
                TenantId = $tenant; SiteId = $sites[50].SiteId; Kind = 'Grant'; Status = 'Observed'
                ObservedAtUtc = $now.AddDays(-2).ToString('o'); PrincipalType = 'Everyone'
                ScopeId = 'folder1'; Role = 'Edit'
            }
            $newer = $first.Clone()
            $newer.ObservedAtUtc = $now.AddDays(-1).ToString('o')
            $newer.Role = 'Read'
            $options = @{Sites=$sites; TenantId=$tenant; InspectSites=1}
            $picked = Select-SharePointReviewSites @options -Evidence @($newer,$first)
            $picked.ReviewReason | Should -Not -Match 'edit'
            $picked.ReviewPriority | Should -Be High
            $first.ObservedAtUtc = $newer.ObservedAtUtc
            $picked = Select-SharePointReviewSites @options -Evidence @($newer,$first)
            $picked.ReviewReason | Should -Match 'edit'
            $newer.ScopeId = 'folder2'
            $newer.ObservedAtUtc = $now.ToString('o')
            $picked = Select-SharePointReviewSites @options -Evidence @($first,$newer)
            $picked.ReviewReason | Should -Match 'edit'
        }

        It 'honors a newer zero, rejects simultaneous contradictory counts and never copies source text' {
            $script:prioritySnapshot.Reason = 'PrivateAlias'
            $newer = $script:prioritySnapshot.Clone()
            $newer.AnyoneLinks = 0
            $newer.GeneratedUtc = $now.ToString('o')
            foreach ($stamp in $now.ToString('o'),$script:prioritySnapshot.GeneratedUtc) {
                $newer.GeneratedUtc = $stamp
                $all = @(Select-SharePointReviewSites -Sites $sites -TenantId $tenant -InspectAll -Evidence @($newer,$script:prioritySnapshot))
                $all[58].ReviewPriority | Should -Be 'Unranked'
            }
            $newer.AnyoneLinks = 1
            $all = @(Select-SharePointReviewSites -Sites $sites -TenantId $tenant -InspectAll -Evidence @($newer,$script:prioritySnapshot))
            $all[58].ReviewPriority | Should -Be 'Unranked'
            $capped = $script:prioritySnapshot.Clone()
            $capped.Capped = $true
            foreach ($rows in @($script:prioritySnapshot,$capped),@($capped,$script:prioritySnapshot)) {
                $all = @(Select-SharePointReviewSites -Sites $sites -TenantId $tenant -InspectAll -Evidence $rows)
                $all[58].ReviewPriority | Should -Be 'Unranked'
            }
            $picked = Select-SharePointReviewSites -Sites $sites -TenantId $tenant -InspectSites 1 -Evidence $script:prioritySnapshot
            $picked.ReviewReason | Should -Not -Match 'PrivateAlias|https:|33333333'
        }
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
        { Select-SharePointReviewSites -Sites $site -TenantId $tenant -InspectAll -InspectSites 1 } | Should -Throw
        { Select-SharePointReviewSites -Sites $site -TenantId $tenant -InspectAll -SelectSites } | Should -Throw
        { Select-SharePointReviewSites -Sites $site -TenantId $tenant -InspectSites -1 } | Should -Throw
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
