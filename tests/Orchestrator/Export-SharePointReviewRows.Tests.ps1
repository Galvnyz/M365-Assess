Describe 'Export-SharePointReviewRows' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/Export-SharePointReviewRows.ps1"
    }

    BeforeEach {
        $folder = (New-Item -Path (Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))) -ItemType Directory).FullName
        $primary = Join-Path $folder '31b-SharePoint-Review.csv'
        $script:reviewPart2 = Join-Path $folder '_SharePoint-Review-000002.csv'
        $script:reviewPart3 = Join-Path $folder '_SharePoint-Review-000003.csv'
        $state = @{ Count=0; Partial=$false; Truncated=$false; Overflow=0; Summary='' }
        $script:rowExport = @{
            Path = $primary
            Started = [datetime]::UtcNow
            ProgressState = $state
            Columns = @(
                'Kind','SiteId','Status','Source','Reason','NextStep','EvidenceVersion','IngestedUtc',
                'BatchNumber','ScanOrder','ReviewPriority','ReviewReason'
            )
        }
    }

    It 'keeps the original projection, overriding evidence version and ingestion time' {
        [pscustomobject]@{
            Kind='Grant'; Status='Observed'; EvidenceVersion='untrusted'; IngestedUtc='yesterday'
            Reason='Quoted, "visible"'; Secret='canary'
        } | Export-SharePointReviewRows @rowExport
        $rows = @(Import-Csv -LiteralPath $primary)
        $rows.Count | Should -Be 1
        $rows[0].PSObject.Properties.Name | Should -Be $rowExport.Columns
        $rows[0].EvidenceVersion | Should -Be '2'
        $rows[0].IngestedUtc | Should -BeExactly $rowExport.Started.ToString('o')
        $rows[0].Reason | Should -BeExactly 'Quoted, "visible"'
        Get-Content -LiteralPath $primary -Raw | Should -Not -Match 'canary|Secret|untrusted|yesterday'
        $state.Count | Should -Be 1
        $state.Partial | Should -BeFalse
    }

    It 'treats <Status> as incomplete evidence' -ForEach @(
        'Failed','Partial','Capped','Rejected','Unmatched','Skipped','Empty' | ForEach-Object { @{Status=$_} }
    ) {
        $state.Summary = 'One site selected.'
        [pscustomobject]@{Kind='Coverage'; Status=$Status} | Export-SharePointReviewRows @rowExport -Automatic
        $state.Partial | Should -BeTrue
        $state.Truncated | Should -BeFalse
        $rows = @(Import-Csv -LiteralPath $primary)
        $rows[-1].Status | Should -Be 'Partial'
        $rows[-1].Reason | Should -BeExactly $state.Summary
    }

    It 'reads the final scan summary after consuming the pipeline, even at the exact row limit' {
        & {
            [pscustomobject]@{Kind='Grant'; SiteId='one'; Status='Observed'}
            $state.Summary = 'One eligible site inspected.'
        } | Export-SharePointReviewRows @rowExport -Automatic -RowLimit 1
        $rows = @(Import-Csv -LiteralPath $primary)
        $rows.Count | Should -Be 2
        $state.Count | Should -Be $rows.Count
        $state.Partial | Should -BeFalse
        $rows[-1].Kind | Should -Be 'Coverage'
        $rows[-1].SiteId | Should -BeNullOrEmpty
        $rows[-1].Source | Should -Be 'Site scan'
        $rows[-1].Status | Should -Be 'Complete'
        $rows[-1].Reason | Should -BeExactly $state.Summary
        Test-Path -LiteralPath $reviewPart2 | Should -BeFalse
    }

    It 'writes an automatic summary even when there are no data rows' {
        $state.Partial = $true
        & { $state.Summary = 'No eligible sites.' } | Export-SharePointReviewRows @rowExport -Automatic
        $state.Count | Should -Be 1
        (Import-Csv -LiteralPath $primary).Reason | Should -Be 'No eligible sites.'
    }

    It 'keeps ordinary capped reviews to the data limit plus one warning and no private files' {
        1..5 | ForEach-Object { [pscustomobject]@{Kind='Grant'; SiteId="site$_"} } |
            Export-SharePointReviewRows @rowExport -RowLimit 2
        $rows = @(Import-Csv -LiteralPath $primary)
        $state.Count | Should -Be 3
        $state.Truncated | Should -BeTrue
        $state.Partial | Should -BeTrue
        $state.Overflow | Should -Be 0
        $rows.Count | Should -Be 3
        $rows[-1].Source | Should -Be 'Report limit'
        $rows[-1].Status | Should -Be 'Failed'
        Test-Path -LiteralPath $reviewPart2 | Should -BeFalse
    }

    It 'streams every normalized row in order into bounded private files with consistent headers' {
        $state.Summary = 'Five eligible sites inspected.'
        1..5 | ForEach-Object {
            [pscustomobject]@{
                Kind='Coverage'; SiteId="site$_"; BatchNumber=1; ScanOrder=$_
                ReviewPriority='Elevated'; ReviewReason='Broad read'; Private='canary'
            }
        } | Export-SharePointReviewRows @rowExport -Automatic -RowLimit 2
        $rows = @(Import-Csv -LiteralPath $primary)
        $state.Count | Should -Be 3
        $state.Overflow | Should -Be 3
        $state.Truncated | Should -BeTrue
        $state.Partial | Should -BeTrue
        $rows[-1].Status | Should -Be 'Partial'
        $rows[-1].Reason | Should -Match '3 additional records'
        $rows[-1].NextStep | Should -Match '_SharePoint-Review-000002.csv'
        $header = Get-Content -LiteralPath $primary -First 1
        foreach ($part in $reviewPart2, $reviewPart3) {
            Get-Content -LiteralPath $part -First 1 | Should -BeExactly $header
            Get-Content -LiteralPath $part -Raw | Should -Not -Match 'Private|canary'
        }
        $second = @(Import-Csv -LiteralPath $reviewPart2)
        $second.SiteId | Should -Be @('site3','site4')
        $second[0].ReviewReason | Should -Be 'Broad read'
        $second[0].IngestedUtc | Should -BeExactly $rows[0].IngestedUtc
        $third = @(Import-Csv -LiteralPath $reviewPart3)
        $third.Count | Should -Be 1
        $third[0].ScanOrder | Should -Be '5'
        $third[0].SiteId | Should -Be 'site5'
    }

    It 'names each site whose grants went to a private file, once, without counting other records' {
        $state.Summary = 'Three eligible sites inspected.'
        & {
            foreach ($id in 'kept','split','split','split','split','moved') {
                [pscustomobject]@{Kind='Grant'; TenantId='tenant'; SiteId=$id; Status='Observed'}
            }
            [pscustomobject]@{Kind='Coverage'; SiteId='kept'; Status='CallerLimited'}
        } | Export-SharePointReviewRows @rowExport -Automatic -RowLimit 2
        $rows = @(Import-Csv -LiteralPath $primary)
        $state.Count | Should -Be $rows.Count
        $state.Overflow | Should -Be 5
        $notes = @($rows | Where-Object Source -EQ 'Report limit')
        $notes.SiteId | Should -Be @('split','moved')
        $notes.Kind | Should -Be @('Coverage','Coverage')
        $notes.Status | Should -Be @('Partial','Partial')
        $notes[0].Reason | Should -Match '^3 permission records'
        $notes[0].NextStep | Should -Match '_SharePoint-Review-000002.csv to _SharePoint-Review-000003.csv'
        $notes[1].NextStep | Should -Match 'Filter _SharePoint-Review-000003.csv in .* by site ID moved,'
        $rows[-1].Source | Should -Be 'Site scan'
    }

    It 'keeps the site notices within the file size limit and always writes the closing record' {
        $state.Summary = 'Many eligible sites inspected.'
        1..200 | ForEach-Object { [pscustomobject]@{Kind='Grant'; SiteId="site$_"; Status='Observed'} } |
            Export-SharePointReviewRows @rowExport -Automatic -RowLimit 1 -ByteLimit 8192
        $rows = @(Import-Csv -LiteralPath $primary)
        (Get-Item -LiteralPath $primary).Length | Should -BeLessThan 8192
        $state.Count | Should -Be $rows.Count
        $rows.Count | Should -BeGreaterThan 2
        $rows.Count | Should -BeLessThan 200
        $rows[-1].Source | Should -Be 'Site scan'
        $rows[-1].Reason | Should -Match '199 additional records'
    }

    It 'uses UTF-8 byte counts including quotes and multiline fields for every file' {
        $text = ('雪"' * 480) + [Environment]::NewLine + 'tail'
        1..3 | ForEach-Object { [pscustomobject]@{Kind='Coverage'; Reason=$text} } |
            Export-SharePointReviewRows @rowExport -Automatic -ByteLimit 4096
        $state.Count | Should -Be 2
        $state.Overflow | Should -Be 2
        foreach ($file in $primary, $reviewPart2, $reviewPart3) {
            (Get-Item -LiteralPath $file).Length | Should -BeLessThan 4096
            @(Import-Csv -LiteralPath $file)[0].Reason | Should -BeExactly $text
        }
    }

    It 'does not overwrite the prior table or leave temporary records if one row is too large to retain' {
        Set-Content -LiteralPath $primary -Value 'prior'
        { [pscustomobject]@{Reason='x' * 4096} | Export-SharePointReviewRows @rowExport -Automatic -ByteLimit 4096 } |
            Should -Throw '*individual SharePoint record*'
        Get-Content -LiteralPath $primary | Should -Be 'prior'
        @(Get-ChildItem -LiteralPath $folder -Force).Count | Should -Be 1
    }

    It 'keeps the preceding assessment intact when collection fails mid-stream' {
        Set-Content -LiteralPath $primary -Value 'prior'
        {
            & {
                [pscustomobject]@{Kind='Grant'}
                [pscustomobject]@{Kind='Coverage'}
                throw 'stopped'
            } | Export-SharePointReviewRows @rowExport -RowLimit 1 -Automatic
        } | Should -Throw '*stopped*'
        Get-Content -LiteralPath $primary | Should -Be 'prior'
        @(Get-ChildItem -LiteralPath $folder -Force).Count | Should -Be 1
    }

    It 'refuses to mix private files from different assessments' {
        Set-Content -LiteralPath $reviewPart3 -Value 'prior'
        { [pscustomobject]@{Kind='Coverage'} | Export-SharePointReviewRows @rowExport -Automatic } |
            Should -Throw '*existing private*'
        Get-Content -LiteralPath $reviewPart3 | Should -Be 'prior'
        @(Get-ChildItem -LiteralPath $folder -Force).Count | Should -Be 1
    }

    It 'never writes through a linked assessment directory' {
        $kind = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        try {
            $link = New-Item -Path (Join-Path $TestDrive 'linked') -ItemType $kind -Target $folder -ErrorAction Stop
        } catch [UnauthorizedAccessException], [ComponentModel.Win32Exception] {
            if ($_.Exception -is [ComponentModel.Win32Exception] -and $_.Exception.NativeErrorCode -notin 5,1314) { throw }
            Set-ItResult -Skipped -Because 'This host cannot create a temporary link.'
            return
        }
        $rowExport.Path = Join-Path $link.FullName '31b-SharePoint-Review.csv'
        { [pscustomobject]@{Kind='Coverage'} | Export-SharePointReviewRows @rowExport } | Should -Throw '*Linked*'
        Test-Path -LiteralPath $primary | Should -BeFalse
    }
}
