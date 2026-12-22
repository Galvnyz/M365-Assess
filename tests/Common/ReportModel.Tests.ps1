BeforeAll {
    $common = "$PSScriptRoot/../../src/M365-Assess/Common"
    . "$common/Build-ReportData.ps1"
    . "$common/Export-AssessmentBridgeJson.ps1"

    function ConvertTo-FixtureData {
        param([hashtable]$Options)
        $assignment = Build-ReportDataJson @Options
        $assignment.Substring('window.REPORT_DATA = '.Length).TrimEnd(';') | ConvertFrom-Json -DateKind String
    }

    $schemaPath = "$common/../schemas/report-data.schema.json"
    $script:extrasSchema = (Get-Content $schemaPath -Raw | ConvertFrom-Json).properties.reportExtras | ConvertTo-Json -Depth 30
    $AssessmentFolder = $TestDrive
    $script:controlRegistry = @{}
    $script:allFrameworks = @()
    $script:cisFrameworkId = 'cis-m365-v6'
    $summary = @(
        foreach ($status in 'Complete', 'Partial', 'Failed', 'Skipped') {
            [pscustomobject]@{
                Section = 'Identity'
                Collector = "Test $status"
                FileName = "$status.csv"
                Status = $status
                Items = 4
            }
        }
    )
    # Record 1 has no check ID, record 2 spans lines, record 3 is an
    # indicator and record 4 repeats record 2's check ID and exact setting.
    foreach ($item in $summary) {
        @(
            'CheckId,Category,Setting,CurrentValue,RecommendedValue,Status,Remediation,Private'
            ',Test,Header,0,0,Info,None,NEVER_ATTACH'
            'CA-DEMO-001.1,Test,Control,"First'
            'line",Enabled,Fail,Fix,NEVER_ATTACH'
            'IOC-DEMO-001.1,Test,Sample,1,0,Warning,Review,NEVER_ATTACH'
            'CA-DEMO-001.1,Test,Control,Second,Enabled,Warning,Fix,NEVER_ATTACH'
        ) | Set-Content -LiteralPath (Join-Path $AssessmentFolder $item.FileName) -Encoding utf8BOM
    }

    . "$common/Build-SectionHtml.ps1" -SkipWorkbook
    $script:legacy = ConvertTo-FixtureData @{ AllFindings = $allCisFindings; SectionData = $sectionData }
    . "$common/Build-SectionHtml.ps1" -SkipWorkbook -IncludeReportExtras
    $options = @{
        AllFindings = $allCisFindings
        SectionData = $sectionData
        IncludeReportExtras = $true
        CompactReport = $false
        QuickScan = $true
    }
    $candidate = ConvertTo-FixtureData $options
    $script:metadata = $candidate.reportExtras
}

Describe 'Report assembly and source associations' {
    It 'D01 preserves every default field and omits metadata unless enabled' {
        $legacy.PSObject.Properties.Name | Should -Not -Contain 'reportExtras'
        # compactReport / quickScan are run flags both renderers read; they are not collected data.
        $withoutMetadata = $candidate | Select-Object -Property * -ExcludeProperty reportExtras, compactReport, quickScan
        ($withoutMetadata | ConvertTo-Json -Depth 30 -Compress) | Should -BeExactly ($legacy | ConvertTo-Json -Depth 30 -Compress)
        (Get-ChildItem $TestDrive -Filter '*.xlsx') | Should -BeNullOrEmpty
        (Build-ReportDataJson @options) | Should -Not -Match 'NEVER_ATTACH'
        $metadata.run.compact | Should -BeFalse
        $metadata.run.quickScan | Should -BeTrue
        $candidate.compactReport | Should -BeFalse
        $candidate.quickScan | Should -BeTrue
    }

    It 'D02 retains partial, failed and skipped collectors with the original logical ordinal' {
        $metadata.sources.Count | Should -Be 4
        $candidate.findings.Count | Should -Be 8
        $candidate.indicators.Count | Should -Be 4
        $metadata.references.Count | Should -Be 12
        $metadata.sources.status | Should -Be @('Complete', 'Partial', 'Failed', 'Skipped')
        $metadata.sources[0].rowCount | Should -Be 4
        $metadata.sources[0].sha256 | Should -Be (Get-FileHash "$TestDrive/Complete.csv").Hash
        $metadata.sources[0].headers | Should -Contain 'CheckId'
        $metadata.references.ordinal | Should -Be @(2,3,4,2,3,4,2,3,4,2,3,4)
        $metadata.references.index | Should -Be @(0,0,1,2,1,3,4,2,5,6,3,7)
        foreach ($link in $metadata.references) {
            $source = $metadata.sources | Where-Object sourceId -EQ $link.sourceId
            $record = @(Import-Csv -LiteralPath (Join-Path $TestDrive $source.fileName))[$link.ordinal - 1]
            $finding = $candidate.($link.kind)[$link.index]
            $finding.current | Should -BeExactly $record.CurrentValue
            $finding.checkId | Should -BeExactly $record.CheckId
            $finding.setting | Should -BeExactly $record.Setting
        }
    }

    It 'D02 carries source identity when enriched results are reordered before serialization' {
        $reversed = @($allCisFindings)
        [array]::Reverse($reversed)
        $payload = ConvertTo-FixtureData @{ AllFindings = $reversed; SectionData = $sectionData; IncludeReportExtras = $true }
        $payload.findings[0].current | Should -BeExactly 'Second'
        $payload.reportExtras.references[0].ordinal | Should -Be 4
        $payload.reportExtras.references[0].sourceId | Should -BeExactly 's4'
    }

    It 'D04 publishes report data 1.1 with independently versioned 1.0 metadata' {
        $legacy.schemaVersion | Should -BeExactly '1.2'
        $candidate.schemaVersion | Should -BeExactly '1.2'
        $metadata.schemaVersion | Should -BeExactly '1.0'
        Test-Json -Json ($candidate | ConvertTo-Json -Depth 30) -SchemaFile $schemaPath | Should -BeTrue
        Test-Json -Json ($metadata | ConvertTo-Json -Depth 30) -Schema $extrasSchema | Should -BeTrue
        $copy = ($metadata | ConvertTo-Json -Depth 30 | ConvertFrom-Json)
        $copy.references[0].ordinal = 0
        Test-Json -Json ($copy | ConvertTo-Json -Depth 30) -Schema $extrasSchema -ErrorAction SilentlyContinue | Should -BeFalse
        $empty = ConvertTo-FixtureData @{ IncludeReportExtras = $true }
        $empty.reportExtras.sources.Count | Should -Be 0
        $empty.reportExtras.references.Count | Should -Be 0
        $empty.reportExtras.run.PSObject.Properties.Name | Should -BeNullOrEmpty
    }

    It 'D04 distinguishes unavailable sources and excludes untrusted paths and stale output' {
        'CheckId,Status' | Set-Content "$TestDrive/empty.csv"
        'CheckId,CheckId', 'DEMO,DEMO' | Set-Content "$TestDrive/bad.csv"
        $mixed = @(
            foreach ($name in 'gone.csv','../outside.csv','empty.csv','bad.csv','Complete.csv') {
                [pscustomobject]@{ FileName = $name; Status = 'Complete'; Items = 1 }
            }
            [pscustomobject]@{ FileName = 'Skipped.csv'; Status = 'Skipped'; Items = 0 }
        )
        $run = Get-ReportSectionData -AssessmentFolder $TestDrive -Summary $mixed -ControlRegistry @{} -IncludeReportExtras
        $sources = $run.SectionData['report-sources']
        $sources.availability | Should -Be @('Missing','Blocked','Empty','Unreadable','Available','Excluded')
        $sources[1].fileName | Should -BeNullOrEmpty
        $sources[2].rowCount | Should -Be 0
        $run.Findings.Count | Should -Be 3
    }

    It 'O04 keeps the original bridge schema and excludes internal record references' {
        $path = Join-Path $TestDrive 'bridge.json'
        $null = Export-AssessmentBridgeJson -AllFindings $allCisFindings -TenantId 'fixture' -OutputPath $path
        $bridge = Get-Content $path -Raw
        Test-Json -Json $bridge -SchemaFile "$common/../schemas/assessment-bridge.schema.json" | Should -BeTrue
        $bridge | Should -Not -Match 'SourceRecord|reportExtras|NEVER_ATTACH|Complete\.csv'
        ($bridge | ConvertFrom-Json).findings.Count | Should -Be 12
    }
}
