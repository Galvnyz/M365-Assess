BeforeAll {
    $script:common = "$PSScriptRoot/../../src/M365-Assess/Common"
    . "$common/../Orchestrator/Compare-AssessmentBaseline.ps1"
    . "$common/Get-BaselineTrend.ps1"
    . "$common/Resolve-TenantIdentity.ps1"

    function New-ComparisonRow {
        param([string]$Id, [string]$Setting, [string]$Status, [string]$Value)
        [pscustomobject]@{ CheckId=$Id; Setting=$Setting; Status=$Status; CurrentValue=$Value; Category='Fixture' }
    }

    $script:tenant = '11111111-1111-1111-1111-111111111111'
    $script:domain = 'sample.example'
    $script:currentFolder = Join-Path $TestDrive 'Current'
    $script:previousFolder = Join-Path $TestDrive "Baselines/Prior_$tenant"
    $null = New-Item -ItemType Directory -Path $previousFolder, $currentFolder -Force
    $previous = @(
        New-ComparisonRow 'CA-A.1' 'First' Pass 'Before'
        New-ComparisonRow 'CA-A.2' 'Second' Fail 'Before'
        New-ComparisonRow 'CA-B.1' 'Retired' Pass 'Before'
        New-ComparisonRow 'CA-C.1' 'Same setting' Pass 'No difference'
        New-ComparisonRow 'CA-C.2' 'Same setting' Review 'Before'
        New-ComparisonRow 'CA-D.1' 'Removed' Warning 'Before'
        New-ComparisonRow 'CA-E.1' 'Old name' Pass 'Before'
        New-ComparisonRow 'CA-F.1' 'Stable' Pass 'Before'
        New-ComparisonRow 'CA-G.1' 'Stable' Pass 'Before'
        New-ComparisonRow 'CA-G.2' 'Previous' Fail 'Gone'
    )
    $current = @(
        New-ComparisonRow '' 'Context only' Info ''
        New-ComparisonRow 'CA-A.1' 'Second' Pass 'Now'
        New-ComparisonRow 'CA-A.2' 'First' Fail 'Now'
        New-ComparisonRow 'CA-C.3' 'Same setting' Pass 'No difference'
        New-ComparisonRow 'CA-C.4' 'Same setting' Review 'After'
        New-ComparisonRow 'CA-E.2' 'New name' Unknown 'No signal'
        New-ComparisonRow 'CA-F.1' 'Stable' Pass 'Before'
        New-ComparisonRow 'CA-F.2' 'Added' Pass 'Configured'
        New-ComparisonRow 'CA-G.1' 'Stable' Pass 'Before'
        New-ComparisonRow 'CA-H.1' 'New check' Pass 'Now'
    )
    $previous | ConvertTo-Json | Set-Content "$previousFolder/Checks.json"
    $current | Export-Csv "$currentFolder/Checks.csv"
    [pscustomobject]@{TenantId=$tenant; DefaultDomain=$domain; OrgDisplayName='Fixture'} | Export-Csv "$currentFolder/01-Tenant-Info.csv"
    [pscustomobject]@{Section='Identity'; Collector='Checks'; Status='Complete'; FileName='Checks.csv'; Items=$current.Count} |
        Export-Csv "$currentFolder/_Assessment-Summary.csv"
    @{ Label='Prior'; SavedAt='2025-01-01T00:00:00Z'; TenantGuid=$tenant; RegistryVersion='1'; CheckCount=$previous.Count; AssessmentVersion='Old' } |
        ConvertTo-Json | Set-Content "$previousFolder/manifest.json"
    @{decisions=@(@{checkId='CA-F'; setting='Stable'; approvedBy='Analyst'})} |
        ConvertTo-Json -Depth 5 | Set-Content "$previousFolder/_Assessment-Decisions.json"

    $script:params = @{
        AssessmentFolder=$currentFolder; BaselineFolder=$previousFolder
        RegistryVersion='2'; RegistryCheckIds=@('CA-A','CA-C','CA-D','CA-E','CA-F','CA-G','CA-H')
    }
    $script:context = @{mode='named'}
    $script:changes = @(Compare-AssessmentBaseline @params -ComparisonContext $context -TenantGuid $tenant)
}

Describe 'Candidate baseline comparisons' {
    It 'H01 restricts trends to matching GUID and legacy domain folders, never counting decision files' {
        $legacy = Join-Path $TestDrive "Baselines/Legacy_$domain"
        $wrong = Join-Path $TestDrive "Baselines/Wrong_$tenant"
        $null = New-Item -ItemType Directory -Path $legacy,$wrong -Force
        @{Label='Legacy'; TenantId=$domain; SavedAt='2024-01-01T00:00:00Z'; Version='Legacy'} |
            ConvertTo-Json | Set-Content "$legacy/manifest.json"
        @{Label='Wrong'; TenantGuid='22222222-2222-2222-2222-222222222222'; SavedAt='2026-01-01T00:00:00Z'} |
            ConvertTo-Json | Set-Content "$wrong/manifest.json"
        @(New-ComparisonRow 'CA-A' 'Unknown' NotLicensed '') | ConvertTo-Json | Set-Content "$legacy/checks.json"
        $snapshots = @(Get-BaselineTrend -BaselinesRoot "$TestDrive/Baselines" -TenantId $domain -TenantGuid $tenant)
        $snapshots.Label | Should -Be @('Legacy','Prior')
        $snapshots.Version | Should -Be @('Legacy','Old')
        $snapshots.Total | Should -Be @(1,10)
        $snapshots[0].NotLicensed | Should -Be 1
        Resolve-BaselineFolder -OutputFolder $TestDrive -TenantGuid $tenant -TenantId $domain -Label 'Prior' | Should -Be $previousFolder
        Resolve-BaselineFolder -OutputFolder $TestDrive -TenantGuid $tenant -TenantId $domain -Label 'Legacy' | Should -Be $legacy
    }

    It 'H02 rejects conflicting tenant metadata before reading prior observations' {
        $other = @{}
        $rows = @(Compare-AssessmentBaseline @params -ComparisonContext $other -TenantGuid '22222222-2222-2222-2222-222222222222' -WarningAction SilentlyContinue)
        $rows.Count | Should -Be 0
        $other.unsupported | Should -Be 'TenantMismatch'
        $other.incomplete | Should -BeTrue
        $other.matches.Count | Should -Be 0
    }

    It 'H03 preserves all eight production change types, including decision and value changes' {
        $plain = @(Compare-AssessmentBaseline @params)
        ($changes | ConvertTo-Json -Depth 5) | Should -BeExactly ($plain | ConvertTo-Json -Depth 5)
        ($changes.ChangeType | Sort-Object -Unique) | Should -Be @(
            'AssuranceLost','Improved','Modified','New','Regressed','Removed','SchemaNew','SchemaRemoved'
        )
        $changes[0].Category | Should -Be 'Assessor decision'
        $changes[0].PreviousValue | Should -Match 'Analyst'
        $changes[0].ChangeType | Should -Be 'Modified'
        $context.previousRegistryVersion | Should -Be '1'
        $context.currentRegistryVersion | Should -Be '2'
        $context.incomplete | Should -BeFalse
    }

    It 'H04 tracks unchanged rows, repeated keys, sub-number reorder and unique renames at the original record ordinal' {
        $context.matches.Count | Should -Be 9
        ($context.matches | Where-Object ordinal -EQ 2).previousCheckId | Should -Be 'CA-A.2'
        ($context.matches | Where-Object ordinal -EQ 4).basis | Should -Be 'Occurrence'
        ($context.matches | Where-Object ordinal -EQ 4).changeIndex | Should -BeNullOrEmpty
        $repeat = $context.matches | Where-Object ordinal -EQ 5
        $repeat.fileName | Should -Be 'Checks.csv'
        $repeat.basis | Should -Be 'Occurrence'
        $changes[$repeat.changeIndex].ChangeType | Should -Be 'Modified'
        $changes[$repeat.changeIndex].CurrentValue | Should -BeExactly 'After'
        ($context.matches | Where-Object ordinal -EQ 6).basis | Should -Be 'Rename'
        ($context.matches | Where-Object ordinal -EQ 8).basis | Should -Be 'Unmatched'
    }

    It 'H02 H03 sends identical change rows to candidate HTML and the workbook with aggregate trends disabled' {
        $null = & "$common/Export-AssessmentReport.ps1" -AssessmentFolder $currentFolder -CandidateReport -DriftReport $changes `
            -DriftContext $context -DriftBaselineLabel 'Prior' -DriftBaselineTimestamp '2025-01-01T00:00:00Z'
        $html = Get-Content "$currentFolder/_Assessment-Report.html" -Raw
        $raw = [regex]::Match($html, '(?s)window\.REPORT_DATA\s*=\s*(\{.*?\});\s*</script>').Groups[1].Value
        Test-Json -Json $raw -SchemaFile "$common/../schemas/report-data.schema.json" | Should -BeTrue
        $data = ConvertFrom-Json $raw -DateKind String
        $data.trendOptIn | Should -BeFalse
        $drift = $data.reportExtras.drift
        $drift.label | Should -Be 'Prior'
        $drift.timestamp | Should -BeExactly '2025-01-01T00:00:00Z'
        $drift.matches.Count | Should -Be 9
        $drift.changes.CheckId | Should -Be $changes.CheckId
        $drift.changes.ChangeType | Should -Be $changes.ChangeType
        if (Get-Module -ListAvailable ImportExcel) {
            $sheet = @(Import-Excel -Path "$currentFolder/_Compliance-Matrix_tenant.xlsx" -WorksheetName Drift)
            $sheet.CheckId | Should -Be $changes.CheckId
            $sheet.ChangeType | Should -Be $changes.ChangeType
            $sheet.Count | Should -Be $drift.changes.Count
        }
    }
}
