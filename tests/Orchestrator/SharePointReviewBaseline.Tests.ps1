Describe 'SharePoint review baseline' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/SharePointReviewBaseline.ps1"
        $tenant = '11111111-1111-1111-1111-111111111111'
        $collection = '22222222-2222-2222-2222-222222222222'
        $web = '33333333-3333-3333-3333-333333333333'
        $site = "example.sharepoint.com,$collection,$web"
        $older = [datetime]::UtcNow.AddDays(-3).ToString('o')
        $script:freshObservation = [datetime]::UtcNow.AddDays(-1).ToString('o')
        function New-TestGrant([string]$Id,[string]$Role = 'Read',[string]$When = $older) {
            [pscustomobject]@{
                Kind='Grant'; TenantId=$tenant; SiteId=$site; WebId=$web; LibraryId='hidden-library'
                ScopeId='private-scope'; ScopeType='Folder'; SiteName='Private Title'; Owner='canary@example.test'
                PrincipalType='EEEU'; PrincipalId='sensitive-identity'; ParentId=''; Inheritance='Direct'
                GrantId=$Id; Role=$Role; LinkScope=''; Source='CSV 001'; SourceRow=1; ReportType='Everyone detail'
                ObservedAtUtc=$When; GeneratedUtc=$When; Status='Imported'; Filters=''; Reason='Secret text'
                Workload='SharePoint'; Inspected=''; Failed=''; Skipped=''; Capped='False'
            }
        }
        function Write-TestReview([object[]]$Rows) {
            $Rows | Export-Csv -LiteralPath $script:sourceReview
            $script:compareParams.SummaryResults[0].Items = $Rows.Count
        }
    }

    BeforeEach {
        $work = (New-Item -Path (Join-Path $TestDrive ([guid]::NewGuid())) -ItemType Directory).FullName
        $baseline = (New-Item -Path (Join-Path $work 'baseline') -ItemType Directory).FullName
        $script:sourceReview = Join-Path $work '31b-SharePoint-Review.csv'
        $script:baselineFile = Join-Path $baseline '_SharePoint-Review.json'
        $script:compareParams = @{
            AssessmentFolder=$work; BaselineFolder=$baseline; TenantId=$tenant
            SummaryResults=@([pscustomobject]@{FileName='31b-SharePoint-Review.csv'; Status='Complete'; Items=0})
        }
        Write-TestReview -Rows @((New-TestGrant 'grant-a'),(New-TestGrant 'grant-b' 'Edit'))
    }

    It 'compares a changed policy and owner separately from the same unchanged grant' {
        $grant = New-TestGrant 'grant-a'
        $policy = New-TestGrant 'policy'
        $policy.Kind = 'Policy'
        $policy | Add-Member RestrictedContentDiscovery 'False'
        $owner = New-TestGrant 'owner'
        $owner.Kind = 'Owner'
        $owner | Add-Member -NotePropertyMembers @{ OwnerRole='GroupOwner'; SubjectKey='A'*64; AccountState='Enabled' }
        $head = New-TestGrant 'owners'
        $head.Kind = 'OwnerRoster'
        $head | Add-Member -NotePropertyMembers @{ OwnerRole='GroupOwner'; RosterStatus='Complete'; ExpectedCount='1' }
        $all = @($grant,$policy,$owner,$head)
        $fields = @($all | ForEach-Object { $_.PSObject.Properties.Name } | Sort-Object -Unique)
        Write-TestReview -Rows ($all | Select-Object -Property $fields)
        Save-SharePointReviewBaseline @script:compareParams
        Get-Content $script:baselineFile -Raw | Should -Not -Match ('A'*64 + '|canary|CSV 001|sensitive-identity')
        foreach ($row in $all) { $row.ObservedAtUtc = $script:freshObservation; $row.Source='CSV 8' }
        $owner.AccountState = 'Disabled'
        $policy.RestrictedContentDiscovery = 'True'
        Write-TestReview -Rows ($all | Select-Object -Property $fields)
        $changes = @(Compare-SharePointReviewBaseline @script:compareParams)
        ($changes | Where-Object Dimension -EQ Grant).Status | Should -Be 'Persistent'
        @($changes | Where-Object Status -EQ ContextChanged).Count | Should -Be 2
        $changes.Dimension | Should -Contain 'Site policy'
        $changes.Dimension | Should -Contain 'Group owners'
        $head.RosterStatus = 'Denied'
        $policy.RestrictedContentDiscovery = ''
        Write-TestReview -Rows ($all | Select-Object -Property $fields)
        $changes = @(Compare-SharePointReviewBaseline @script:compareParams)
        @($changes | Where-Object Status -EQ CoverageChanged).Count | Should -Be 2
        $changes.Status | Should -Not -Contain 'Removed'
    }

    It 'requires a complete consistent new roster to remove a membership after <case>' -ForEach @(
        @{case='complete'}, @{case='hidden'}, @{case='missing edge'}, @{case='incomplete page'},
        @{case='stale'}, @{case='changed filter'}, @{case='repeat'}, @{case='cycle'}
    ) {
        $grant = New-TestGrant 'grant-a'
        $grant.PrincipalType = 'Group'
        $grant.ReportType = 'Scoped assignment'
        $grant | Add-Member -NotePropertyMembers @{SubjectKey='A'*64;GroupKey='';ExpectedCount='';RosterStatus=''}
        $roster = $grant.PSObject.Copy()
        $roster.Kind = 'GroupRoster'
        $roster.GroupKey = 'A'*64
        $roster.RosterStatus = 'Complete'
        $roster.ExpectedCount = 1
        $member = $roster.PSObject.Copy()
        $member.Kind = 'Member'
        $member.SubjectKey = 'B'*64
        $member.PrincipalType = 'Guest'
        Write-TestReview -Rows @($grant,$roster,$member)
        Save-SharePointReviewBaseline @script:compareParams
        $grant.ObservedAtUtc = $script:freshObservation
        $roster.ObservedAtUtc = $script:freshObservation
        $roster.ExpectedCount = 0
        $set = @($grant,$roster)
        switch ($case) {
            'hidden' { $roster.RosterStatus = 'Hidden' }
            'missing edge' { $roster.ExpectedCount = 1 }
            'incomplete page' { $roster.Status='Partial' }
            'stale' { $roster.ObservedAtUtc = [datetime]::UtcNow.AddDays(-50).ToString('o') }
            'changed filter' { $roster.Filters = 'other' }
            'repeat' { $roster.ObservedAtUtc = $older }
            'cycle' {
                $roster.ExpectedCount = 1
                $member.ObservedAtUtc = $script:freshObservation
                $member.SubjectKey = 'A'*64
                $member.PrincipalType = 'Group'
                $set += $member
            }
        }
        Write-TestReview -Rows $set
        $changes = @(Compare-SharePointReviewBaseline @script:compareParams)
        $delta = @($changes | Where-Object Dimension -EQ 'Membership')
        $delta.Count | Should -Be 1
        if ($case -eq 'complete') { $delta[0].Status | Should -Be 'Removed' }
        else { $delta[0].Status | Should -BeIn 'NotComparable','CoverageChanged' }
    }

    It 'does not report members as removed when an owner grant now expands to the owners' {
        $grant = New-TestGrant 'grant-a' 'Owner'
        $grant.PrincipalType = 'Group'
        $grant.ReportType = 'Scoped assignment'
        $grant | Add-Member -NotePropertyMembers @{SubjectKey='A'*64;GroupKey='';ExpectedCount='';RosterStatus=''}
        $roster = $grant.PSObject.Copy()
        $roster.Kind = 'GroupRoster'; $roster.GroupKey = 'A'*64; $roster.RosterStatus = 'Complete'; $roster.ExpectedCount = 1
        $member = $roster.PSObject.Copy()
        $member.Kind = 'Member'; $member.SubjectKey = 'B'*64; $member.PrincipalType = 'User'
        Write-TestReview -Rows @($grant,$roster,$member)
        Save-SharePointReviewBaseline @script:compareParams
        $grant.SubjectKey = 'C'*64
        $roster.GroupKey = 'C'*64; $member.GroupKey = 'C'*64; $member.SubjectKey = 'D'*64
        $roster.Filters = 'GroupOwners'; $member.Filters = 'GroupOwners'
        foreach ($row in $grant,$roster,$member) { $row.ObservedAtUtc = $script:freshObservation }
        Write-TestReview -Rows @($grant,$roster,$member)
        $changes = @(Compare-SharePointReviewBaseline @script:compareParams)
        @($changes | Where-Object Dimension -EQ 'Grant').Status | Should -Be 'Persistent'
        @($changes | Where-Object Dimension -EQ 'Membership').Status | Should -Be @('CoverageChanged','CoverageChanged')
    }

    It 'stores only minimized versioned state and matches stable grants after a rename or reorder' {
        Save-SharePointReviewBaseline @script:compareParams
        $raw = Get-Content -LiteralPath $script:baselineFile -Raw
        $raw | Should -Not -Match 'Private|canary|sensitive|grant-a|hidden|sharepoint.com|Secret|CSV 001'
        ($raw | ConvertFrom-Json).SchemaVersion | Should -Be 1
        $rows = @((New-TestGrant 'grant-b' 'Edit' $script:freshObservation),(New-TestGrant 'grant-a' 'Read' $script:freshObservation))
        foreach ($row in $rows) { $row.SiteName='Renamed'; $row.Source='CSV 007'; $row.SourceRow=5 }
        Write-TestReview -Rows $rows
        $changes = @(Compare-SharePointReviewBaseline @script:compareParams)
        $changes.Count | Should -Be 2
        $changes.Status | Should -Be @('Persistent', 'Persistent')
        $changes[0].SiteId | Should -Be $collection
        ($changes | ConvertTo-Json) | Should -Not -Match 'Private|Secret|canary|hidden|sensitive|grant-a'
    }

    It 'reports newly seen, expanded and narrowed routes without counting role changes as removals' {
        Save-SharePointReviewBaseline @script:compareParams
        Write-TestReview -Rows @(
            (New-TestGrant 'grant-a' 'Edit' $script:freshObservation)
            (New-TestGrant 'grant-b' 'Read' $script:freshObservation)
            (New-TestGrant 'grant-c' 'Read' $script:freshObservation)
        )
        $changes = @(Compare-SharePointReviewBaseline @script:compareParams)
        $changes.Count | Should -Be 3
        $changes.Status | Should -Contain 'Expanded'
        $changes.Status | Should -Contain 'Narrowed'
        $changes.Status | Should -Contain 'New'
    }

    It 'verifies only a removed route, preserving alternative access' {
        Save-SharePointReviewBaseline @script:compareParams
        Write-TestReview -Rows @((New-TestGrant 'grant-a' 'Read' $script:freshObservation))
        $changes = @(Compare-SharePointReviewBaseline @script:compareParams)
        $changes.Status | Should -Contain 'Persistent'
        $removed = $changes | Where-Object Status -EQ Removed
        $removed.OtherRoutes | Should -Be 1
        $removed.NextStep | Should -Match 'other|remaining|alternate'
        ($changes | ConvertTo-Json) | Should -Not -Match 'fixed|resolved'
    }

    It 'does not infer removal after <problem>' -ForEach @(
        @{problem='denied'}, @{problem='partial'}, @{problem='missing site'}, @{problem='changed filters'},
        @{problem='different report'}, @{problem='stale'}, @{problem='repeated import'}, @{problem='cap'},
        @{problem='changed principal type'}, @{problem='activity only'}, @{problem='duplicate conflict'}
    ) {
        Save-SharePointReviewBaseline @script:compareParams
        $row = New-TestGrant 'grant-a' 'Read' $script:freshObservation
        $rows = @($row)
        switch ($problem) {
            'denied' { $row.Kind='Coverage'; $row.Status='Failed'; $row.Failed=1 }
            'partial' { $script:compareParams.SummaryResults[0].Status='Partial' }
            'missing site' { $row.SiteId=[guid]::NewGuid().ToString() }
            'changed filters' { $row.Filters='Sensitive Filter' }
            'different report' { $row.ReportType='SiteSharing' }
            'stale' { $row.Status='Stale' }
            'repeated import' { $row.GeneratedUtc=$older; $row.ObservedAtUtc=$older }
            'cap' { $row.Capped='True' }
            'changed principal type' { $row.PrincipalType='Everyone' }
            'activity only' { $row.Kind='Activity' }
            'duplicate conflict' { $rows += New-TestGrant 'grant-a' 'Edit' $script:freshObservation }
        }
        Write-TestReview -Rows $rows
        $changes = @(Compare-SharePointReviewBaseline @script:compareParams)
        $changes.Count | Should -BeGreaterThan 0
        $changes.Status | Should -Not -Contain 'Removed'
        @($changes | Where-Object Status -In 'NotComparable', 'CoverageChanged').Count | Should -BeGreaterThan 0
    }

    It 'never treats disappearance in a caller-limited Graph response as verified removal' {
        $a = New-TestGrant 'a'
        $b = New-TestGrant 'b'
        $coverage = New-TestGrant ''
        $coverage.Kind='Coverage'; $coverage.ScopeType='Library'; $coverage.Status='CallerLimited'
        foreach ($row in $a,$b,$coverage) { $row.Source='GraphDrivePermissions'; $row.ReportType='DrivePermissions' }
        Write-TestReview -Rows @($a,$b,$coverage)
        Save-SharePointReviewBaseline @script:compareParams
        foreach ($row in $a,$coverage) { $row.ObservedAtUtc=$script:freshObservation; $row.GeneratedUtc=$script:freshObservation }
        Write-TestReview -Rows @($a,$coverage)
        $changes = @(Compare-SharePointReviewBaseline @script:compareParams)
        $changes.Status | Should -Contain 'Persistent'
        $changes.Status | Should -Contain 'NotComparable'
        $changes.Status | Should -Not -Contain 'Removed'
    }

    It 'returns an actionable gap for old snapshots and missing current results' {
        (Compare-SharePointReviewBaseline @script:compareParams).Status | Should -Be 'NotComparable'
        Save-SharePointReviewBaseline @script:compareParams
        $script:compareParams.SummaryResults = @()
        $changes = @(Compare-SharePointReviewBaseline @script:compareParams)
        $changes[0].Status | Should -Be 'NotComparable'
        $changes[0].NextStep | Should -Not -BeNullOrEmpty
    }

    It 'rejects cross-tenant files and mismatched manifests' {
        Save-SharePointReviewBaseline @script:compareParams
        $script:compareParams.TenantId = [guid]::NewGuid().ToString()
        { Compare-SharePointReviewBaseline @script:compareParams } | Should -Throw
        { Save-SharePointReviewBaseline @script:compareParams } | Should -Throw
        $script:compareParams.TenantId = $tenant
        @{TenantGuid=[guid]::NewGuid()} | ConvertTo-Json | Set-Content (Join-Path $baseline 'manifest.json')
        { Compare-SharePointReviewBaseline @script:compareParams } | Should -Throw
    }

    It 'allows monthly snapshots only if the prior data was fresh when collected' {
        Save-SharePointReviewBaseline @script:compareParams
        $previous = Get-Content $script:baselineFile -Raw | ConvertFrom-Json -AsHashtable -DateKind String
        $previous.CapturedUtc = [datetime]::UtcNow.AddDays(-33).ToString('o')
        foreach ($scope in $previous.Scopes.Values) { $scope.When = [datetime]::UtcNow.AddDays(-35).ToString('o') }
        $previous | ConvertTo-Json -Depth 6 | Set-Content $script:baselineFile
        Write-TestReview -Rows @((New-TestGrant 'grant-a' 'Edit' $script:freshObservation))
        $changes = @(Compare-SharePointReviewBaseline @script:compareParams)
        $changes.Status | Should -Contain Expanded
        $changes.Status | Should -Contain Removed

        $previous.Remove('CapturedUtc')
        $previous | ConvertTo-Json -Depth 6 | Set-Content $script:baselineFile
        $changes = @(Compare-SharePointReviewBaseline @script:compareParams)
        $changes.Status | Should -Not -Contain Removed
        $changes.Status | Should -Contain NotComparable

        $previous.CapturedUtc = [datetime]::UtcNow.AddDays(10).ToString('o')
        $previous | ConvertTo-Json -Depth 6 | Set-Content $script:baselineFile
        (Compare-SharePointReviewBaseline @script:compareParams).Status | Should -Be NotComparable
    }

    It 'detects an older-than-30-day export without relying on the free-form reason' {
        $first = New-TestGrant 'grant-a' 'Read' ([datetime]::UtcNow.AddDays(-90).ToString('o'))
        Write-TestReview -Rows @($first)
        Save-SharePointReviewBaseline @script:compareParams
        Write-TestReview -Rows @((New-TestGrant 'grant-a' 'Edit' $script:freshObservation))
        (Compare-SharePointReviewBaseline @script:compareParams).Status | Should -Be NotComparable
    }

    It 'keeps an incomplete baseline from implying new access after coverage recovers' {
        $script:compareParams.SummaryResults[0].Status = 'Partial'
        Save-SharePointReviewBaseline @script:compareParams
        $script:compareParams.SummaryResults[0].Status = 'Complete'
        Write-TestReview -Rows @((New-TestGrant 'grant-c' 'Read' $script:freshObservation))
        $changes = @(Compare-SharePointReviewBaseline @script:compareParams)
        $changes.Status | Should -Not -Contain New
        $changes.Status | Should -Not -Contain Removed
        $changes.Status | Should -Contain CoverageChanged
    }

    It 'compares fully read libraries when <which> cut short elsewhere' -ForEach @(
        @{which='the earlier review was'; partial=@('Partial','Complete')}
        @{which='the later review was'; partial=@('Complete','Partial')}
        @{which='both reviews were'; partial=@('Partial','Partial')}
    ) {
        $other = "example.sharepoint.com,$([guid]::NewGuid()),$web"
        function New-LibraryRead([string]$Site,[string]$Library,[object[]]$Grants,[string]$Status,[string]$When) {
            $coverage = New-TestGrant '' 'Read' $When
            $coverage.Kind='Coverage'; $coverage.ScopeType='Library'; $coverage.Status=$Status
            foreach ($row in @($Grants) + $coverage) {
                $row.SiteId=$Site; $row.LibraryId=$Library; $row.Source='GraphDrivePermissions'
                $row.ReportType='DrivePermissions'; $row
            }
        }
        $script:compareParams.SummaryResults[0].Status = $partial[0]
        Write-TestReview -Rows @(
            New-LibraryRead $site 'full' @((New-TestGrant 'kept'),(New-TestGrant 'lowered' 'Edit'),(New-TestGrant 'gone')) CallerLimited $older
            New-LibraryRead $other 'capped' @((New-TestGrant 'unsure')) Capped $older
        )
        Save-SharePointReviewBaseline @script:compareParams
        $script:compareParams.SummaryResults[0].Status = $partial[1]
        $new = $script:freshObservation
        Write-TestReview -Rows @(
            New-LibraryRead $site 'full' @((New-TestGrant 'kept' 'Read' $new),(New-TestGrant 'lowered' 'Read' $new),(New-TestGrant 'added' 'Read' $new)) CallerLimited $new
            New-LibraryRead $other 'capped' @((New-TestGrant 'unsure' 'Edit' $new)) Capped $new
        )
        $changes = @(Compare-SharePointReviewBaseline @script:compareParams)
        $changes.Count | Should -Be 5
        $seen = @($changes | Where-Object SiteId -EQ $collection)
        @($seen | Where-Object Status -EQ Persistent).Count | Should -Be 1
        $narrowed = @($seen | Where-Object Status -EQ Narrowed)
        $narrowed.Count | Should -Be 1
        $narrowed[0].Reason | Should -Match 'other paths can be missing'
        # One review cannot show that access is new or gone.
        @($seen | Where-Object Status -EQ CoverageChanged).Count | Should -Be 2
        @($changes | Where-Object SiteId -NE $collection).Status | Should -Be 'CoverageChanged'
    }

    It 'keeps one unclear grant from blocking the others in its library' {
        function Write-LibraryRead([string]$When,[object[]]$Grants) {
            $coverage = New-TestGrant '' 'Read' $When
            $coverage.Kind='Coverage'; $coverage.ScopeType='Library'; $coverage.Status='CallerLimited'
            $rows = @($Grants) + $coverage
            foreach ($row in $rows) { $row.Source='GraphDrivePermissions'; $row.ReportType='DrivePermissions' }
            Write-TestReview -Rows $rows
        }
        $new = $script:freshObservation
        # Graph returns both roles of one permission as separate records.
        Write-LibraryRead $older @((New-TestGrant 'clear'),(New-TestGrant 'odd' 'Unknown'),(New-TestGrant 'two' 'Read'),(New-TestGrant 'two' 'Edit'),(New-TestGrant 'gone'))
        Save-SharePointReviewBaseline @script:compareParams
        Write-LibraryRead $new @((New-TestGrant 'clear' 'Read' $new),(New-TestGrant 'odd' 'Read' $new),(New-TestGrant 'two' 'Edit' $new),(New-TestGrant 'two' 'Read' $new))
        $changes = @(Compare-SharePointReviewBaseline @script:compareParams)
        $changes.Count | Should -Be 4
        $same = @($changes | Where-Object Status -EQ Persistent)
        $same.Role | Sort-Object | Should -Be @('Read','Write')
        @($changes | Where-Object Status -EQ NotComparable).Count | Should -Be 2
    }

    It 'does not infer a removal while another grant in the same report is unclear' {
        Write-TestReview -Rows @((New-TestGrant 'grant-a'),(New-TestGrant 'grant-b'),(New-TestGrant 'odd' 'Unknown'))
        Save-SharePointReviewBaseline @script:compareParams
        $new = $script:freshObservation
        Write-TestReview -Rows @((New-TestGrant 'grant-a' 'Read' $new),(New-TestGrant 'odd' 'Unknown' $new))
        $changes = @(Compare-SharePointReviewBaseline @script:compareParams)
        @($changes | Where-Object Status -EQ Persistent).Count | Should -Be 1
        @($changes | Where-Object Status -EQ NotComparable).Count | Should -Be 2
        $changes.Status | Should -Not -Contain Removed
    }

    It 'does not compare a grant from a source that was itself cut short' {
        $row = New-TestGrant 'grant-a'
        $row.Capped = 'True'
        Write-TestReview -Rows @($row)
        Save-SharePointReviewBaseline @script:compareParams
        $row.ObservedAtUtc = $row.GeneratedUtc = $script:freshObservation
        Write-TestReview -Rows @($row)
        (Compare-SharePointReviewBaseline @script:compareParams).Status | Should -Be 'CoverageChanged'
    }

    It 'does not compare unknown parent assignments as verified direct routes' {
        Save-SharePointReviewBaseline @script:compareParams
        $current = New-TestGrant '' 'Read' $script:freshObservation
        $current.Inheritance = ''
        Write-TestReview -Rows @($current)
        $rows = @(Compare-SharePointReviewBaseline @script:compareParams)
        $rows.Status | Should -Not -Contain 'Removed'
        $rows.Status | Should -Not -Contain 'New'
    }

    It 'requires Graph coverage for every library that emitted grant rows' {
        $grant = New-TestGrant 'a'
        $grant.Source = 'GraphDrivePermissions'
        $grant.ReportType = 'DrivePermissions'
        Write-TestReview -Rows @($grant)
        Save-SharePointReviewBaseline @script:compareParams
        $grant.ObservedAtUtc = $script:freshObservation
        $grant.Role = 'Edit'
        Write-TestReview -Rows @($grant)
        $change = Compare-SharePointReviewBaseline @script:compareParams
        $change.Status | Should -BeIn 'CoverageChanged','NotComparable'
    }

    It 'reports reach changes only for a stable route and comparable audience' {
        $grant = New-TestGrant 'a'
        $grant.LinkScope = 'organization'
        Write-TestReview -Rows @($grant)
        Save-SharePointReviewBaseline @script:compareParams
        $grant.ObservedAtUtc = $script:freshObservation
        $grant.LinkScope = 'anonymous'
        Write-TestReview -Rows @($grant)
        $change = Compare-SharePointReviewBaseline @script:compareParams
        $change.Status | Should -Be 'Expanded'
        $change.PreviousLinkScope | Should -Be 'organization'
        $grant.LinkScope = 'users'
        $grant.Role = 'Edit'
        Write-TestReview -Rows @($grant)
        (Compare-SharePointReviewBaseline @script:compareParams).Status | Should -Be 'NotComparable'
    }
}
