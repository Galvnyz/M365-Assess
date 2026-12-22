BeforeAll {
    $script:common = "$PSScriptRoot/../../src/M365-Assess/Common"
    . "$common/ReportSources.ps1"
    . "$common/Export-EvidencePackage.ps1"
    . "$common/Get-RedactionRules.ps1"
    . "$common/Complete-AssessmentArtifacts.ps1"
    function Write-AssessmentLog { param($Level, $Message) }
    function Get-FixtureReportData {
        param([string]$Html)
        $json = [regex]::Match($Html, '(?s)<script>\s*window\.REPORT_DATA\s*=\s*(\{.*?\});\s*</script>').Groups[1].Value
        if (-not (Test-Json -Json $json -SchemaFile "$common/../schemas/report-data.schema.json" -ErrorAction Stop)) {
            throw 'Invalid generated report data.'
        }
        return $json | ConvertFrom-Json -DateKind String
    }
    function New-AssessmentFolderFixture {
        param([string]$Path)
        $null = New-Item -Path $Path -ItemType Directory
        [pscustomobject]@{ OrgDisplayName='Fixture Corporation'; TenantId=$tenantId; DefaultDomain='example.test' } |
            Export-Csv "$Path/01-Tenant-Info.csv"
        [pscustomobject]@{CheckId='ENTRA-SECDEFAULT-001.1'; Setting='Security Defaults'; Category='Identity'; CurrentValue='Disabled'
            RecommendedValue='Enabled'; Status='Fail'; Remediation='Verify'; EvidenceSource='Graph'} |
            Export-Csv "$Path/07b-Entra-Security-Config.csv"
        @(
            '#TYPE Sample'
            'DisplayName,Reference,Notes'
            'User,000032,"First line'
            'Second line, with ""quoted"" text"'
            '"PRIVATE_SOURCE_Ω",0,"</script><script>bad()</script>"'
        ) | Set-Content "$Path/06-App-Registrations.csv" -Encoding utf8BOM
        @(
            [pscustomobject]@{Section='Tenant'; Collector='Tenant'; FileName='01-Tenant-Info.csv'; Status='Complete'; Items=1}
            [pscustomobject]@{Section='Identity'; Collector='Checks'; FileName='07b-Entra-Security-Config.csv'; Status='Complete'; Items=1}
            [pscustomobject]@{Section='Identity'; Collector='Registrations'; FileName='06-App-Registrations.csv'; Status='Partial'; Items=2}
        ) | Export-Csv "$Path/_Assessment-Summary.csv"
        'UNRELATED_DATA' | Set-Content "$Path/NOT-IN-THIS-RUN.csv"
        'STALE-BRIDGE' | Set-Content "$Path/_Assessment.json"
        'STALE-WORKBOOK' | Set-Content "$Path/_Compliance-Matrix_tenant.xlsx"
    }
    $script:tenantId = '11111111-1111-1111-1111-111111111111'
    $script:folder = Join-Path $TestDrive 'Input'
    New-AssessmentFolderFixture $folder
    '{"scope":"SAMPLE_PERMISSION","details":"owner@example.test"}' | Set-Content "$folder/_PermissionDeficits.json"
    $script:exporter = "$common/Export-AssessmentReport.ps1"
    $null = & $exporter -AssessmentFolder $folder
    $script:html = Get-Content "$folder/_Assessment-Report.html" -Raw
    $script:payload = Get-FixtureReportData $html
}

Describe 'Full and Lightweight reports' {
    It 'embeds the -LogoPath file instead of the tenant logo' {
        $run = "$TestDrive/LogoPath"
        New-AssessmentFolderFixture $run
        [IO.File]::WriteAllBytes("$run/_Tenant-Logo.png", [byte[]](0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2))
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 4 1"/>' | Set-Content "$TestDrive/own.svg"
        Push-Location $TestDrive
        try { $null = & $exporter -AssessmentFolder $run -WhiteLabel -LogoPath './own.svg' } finally { Pop-Location }
        $data = Get-FixtureReportData (Get-Content "$run/_Assessment-Report.html" -Raw)
        $data.reportLogo | Should -Be "data:image/svg+xml;base64,$([Convert]::ToBase64String([IO.File]::ReadAllBytes("$TestDrive/own.svg")))"
        $data.PSObject.Properties.Name | Should -Not -Contain 'tenantLogo'
        { & $exporter -AssessmentFolder $run -LogoPath "$TestDrive/own.svg" } | Should -Throw '*needs -WhiteLabel*'
    }

    It 'embeds the company logo in white label reports only (<_>)' -ForEach 'Full', 'Lightweight' {
        $run = "$TestDrive/Logo$_"
        New-AssessmentFolderFixture $run
        $bytes = [byte[]](0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2)
        [IO.File]::WriteAllBytes("$run/_Tenant-Logo.png", $bytes)
        $null = & $exporter -AssessmentFolder $run -ReportMode $_ -WhiteLabel
        $text = Get-Content "$run/_Assessment-Report.html" -Raw
        $logo = "data:image/png;base64,$([Convert]::ToBase64String($bytes))"
        (Get-FixtureReportData $text).tenantLogo | Should -Be $logo
        ConvertTo-RedactedReportHtml -Html $text -TenantDisplayName 'Fixture Corporation' | Should -Not -Match 'tenantLogo":'
        $null = & $exporter -AssessmentFolder $run -ReportMode $_
        Get-Content "$run/_Assessment-Report.html" -Raw | Should -Not -Match ([regex]::Escape($logo))
    }

    It 'excludes oversized and truncated SharePoint tables without changing the tenant result' {
        $run = "$TestDrive/ReviewLimits"
        New-AssessmentFolderFixture $run
        $summary = @(Import-Csv "$run/_Assessment-Summary.csv")
        $summary += [pscustomobject]@{Section='Collaboration'; Collector='Site review'; FileName='31b-SharePoint-Review.csv'; Status='Complete'; Items=1}
        $summary += [pscustomobject]@{Section='Collaboration'; Collector='Changes'; FileName='31c-SharePoint-Changes.csv'; Status='Complete'; Items=2}
        $summary | Export-Csv "$run/_Assessment-Summary.csv"
        $stream = [IO.File]::Create("$run/31b-SharePoint-Review.csv")
        try { $stream.SetLength(32MB + 1) } finally { $stream.Dispose() }
        'Kind,SiteId','Change,PRIVATE_SHAREPOINT_CANARY' | Set-Content "$run/31c-SharePoint-Changes.csv"
        $null = & $exporter -AssessmentFolder $run -ReportMode Full
        $result = Get-FixtureReportData (Get-Content "$run/_Assessment-Report.html" -Raw)
        $result.findings.Count | Should -Be $payload.findings.Count
        ($result.domainSummary | ConvertTo-Json -Compress) | Should -Be ($payload.domainSummary | ConvertTo-Json -Compress)
        $review = @($result.reportExtras.sources | Where-Object fileName -like '31*-SharePoint-*.csv')
        $review.availability | Should -Be @('Excluded','Excluded')
        $review[0].exclusionReason | Should -Match '32 MiB'
        $review[1].exclusionReason | Should -Match 'record count'
        $review | ConvertTo-Json -Depth 6 | Should -Not -Match 'PRIVATE_SHAREPOINT_CANARY'
    }

    It 'O08 keeps all original CSV positions and safely embeds only registered sources' {
        $payload.reportExtras.run.includeReportSources | Should -BeTrue
        $payload.reportExtras.run.generatedAtUtc | Should -Not -BeNullOrEmpty
        $payload.reportExtras.run.PSObject.Properties.Name | Should -Not -Contain 'collectedAtUtc'
        $payload.reportExtras.sources.Count | Should -Be 3
        $table = $payload.reportExtras.sources[2]
        $table.sha256 | Should -Be (Get-FileHash "$folder/06-App-Registrations.csv").Hash
        $table.headers | Should -Be @('DisplayName','Reference','Notes')
        $table.rows.Count | Should -Be 2
        $table.rows[0][1] | Should -BeExactly '000032'
        $table.rows[0][2] | Should -Match 'First line\r?\nSecond line, with "quoted" text'
        $table.rows[1][0] | Should -BeExactly 'PRIVATE_SOURCE_Ω'
        $table.rows[1][2] | Should -BeExactly '</script><script>bad()</script>'
        $html | Should -Not -Match 'UNRELATED_DATA|</script><script>bad\(\)</script>|STALE-BRIDGE|STALE-WORKBOOK'
        $html | Should -Not -Match '<title>(Full|Lightweight)'
    }

    It 'O03 O04 downloads exactly the newly generated companion bytes' {
        $payload.reportExtras.artifacts.Count | Should -Be 2
        foreach ($item in $payload.reportExtras.artifacts) {
            if ($item.kind -eq 'workbook' -and -not (Get-Module -ListAvailable ImportExcel)) {
                $item.availability | Should -Be 'Unavailable'
                continue
            }
            $item.availability | Should -Be 'Available'
            $bytes = [Convert]::FromBase64String($item.base64)
            $item.size | Should -Be $bytes.Length
            $item.sha256 | Should -Be ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)))
            (Get-FileHash -LiteralPath (Join-Path $folder $item.fileName)).Hash | Should -Be $item.sha256
            if ($item.kind -eq 'bridge') {
                $json = [Text.Encoding]::UTF8.GetString($bytes)
                $bridge = $json | ConvertFrom-Json
                $bridge.schemaVersion | Should -Be '1.1'
                $bridge.tenantId | Should -Be $tenantId
                $bridge.findings.Count | Should -Be $payload.findings.Count
                $json | Should -Not -Match 'PRIVATE_SOURCE_Ω'
            }
        }
    }

    It 'O08 leaves optional exports unavailable when generation fails, ignoring adjacent old files' {
        $stage = New-Item -Path "$TestDrive/Failure" -ItemType Directory
        $result = New-ReportAttachment -Kind workbook -Stage $stage.FullName -Folder $folder -FileName '_Compliance-Matrix_tenant.xlsx' `
            -Generate { throw 'Fixture failure' } -WarningAction SilentlyContinue
        $result.availability | Should -Be 'Unavailable'
        $result.Keys | Should -Not -Contain 'base64'
    }

    It 'O08 rejects conflicting selections before creating a report' {
        { & $exporter -AssessmentFolder $folder -ReportMode Lightweight -CandidateReport -IncludeReportSources } |
            Should -Throw '*Use ReportMode by itself*'
        { & $exporter -AssessmentFolder $folder -ReportMode Legacy -IncludeReportSources } |
            Should -Throw '*Use ReportMode by itself*'
    }

    It 'O08 keeps original records out of Lightweight including preview scripts' -ForEach @(
        @{ Options = @{ ReportMode = 'Lightweight' } }
        @{ Options = @{ CandidateReport = $true } }
        @{ Options = @{ IncludeReportSources = $false } }
    ) {
        { & $exporter -AssessmentFolder $folder -IncludeReportSources } | Should -Throw '*requires CandidateReport*'
        $standard = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-AssessmentFolderFixture $standard
        $null = & $exporter -AssessmentFolder $standard @Options -OutputPath "$TestDrive/standard.html"
        $regular = Get-Content "$TestDrive/standard.html" -Raw
        $regular | Should -Match '<title>Lightweight'
        $data = Get-FixtureReportData $regular
        $data.reportExtras.run.includeReportSources | Should -BeFalse
        $data.reportExtras.artifacts | Should -BeNullOrEmpty
        $data.reportExtras.sources[2].rows | Should -BeNullOrEmpty
        $regular | Should -Not -Match 'PRIVATE_SOURCE_Ω'
    }

    It 'O08 rejects unregistered and escaping file paths before output is created' -ForEach @('not-a-collector.csv','../outside.csv') {
        $badFolder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-AssessmentFolderFixture $badFolder
        [pscustomobject]@{FileName=$_;Status='Complete';Items=1} | Export-Csv "$badFolder/_Assessment-Summary.csv"
        { & $exporter -AssessmentFolder $badFolder -CandidateReport -IncludeReportSources } | Should -Throw '*unregistered*'
        Test-Path "$badFolder/_Assessment-Report.html" | Should -BeFalse
    }

    It 'D04 O08 keeps zero-row failures incomplete while excluding stale files from all private exports' {
        $run = Join-Path $TestDrive 'Zero'
        New-AssessmentFolderFixture $run
        $summary = Import-Csv "$run/_Assessment-Summary.csv"
        $summary[1].Items = 0
        $summary[1].Status = 'Failed'
        $summary[2].Items = 0
        $summary | Export-Csv "$run/_Assessment-Summary.csv"
        'CheckId,CurrentValue', 'BAD.1,PRIVATE_UNAPPROVED' | Set-Content "$run/Extra-Config.csv"
        $null = & $exporter -AssessmentFolder $run -CandidateReport -IncludeReportSources
        $private = Get-Content "$run/_Assessment-Report.html" -Raw
        $data = Get-FixtureReportData $private
        $data.collection.state | Should -Be 'Incomplete'
        $data.collection.incompleteCollectors | Should -Be 2
        $data.findings.Count | Should -Be 0
        $data.reportExtras.sources.availability | Should -Be @('Available','Excluded','Excluded')
        foreach ($source in $data.reportExtras.sources[1,2]) {
            $source.exclusionReason | Should -Match 'no records'
            $source.rows | Should -BeNullOrEmpty
            $source.sha256 | Should -BeNullOrEmpty
        }
        $private | Should -Not -Match 'PRIVATE_UNAPPROVED|PRIVATE_SOURCE_Ω'
        $zip = Export-EvidencePackage -AssessmentFolder $run -Redact -OutputPath "$TestDrive/zero.zip"
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, "$TestDrive/Empty")
        (Get-Content "$TestDrive/Empty/findings.json" -Raw).Trim() | Should -BeExactly '[]'
    }

    It 'ignores a malformed UTC collection time in a Lightweight summary' {
        $run = Join-Path $TestDrive 'InvalidSummaryDate'
        New-AssessmentFolderFixture $run
        $summaryPath = Join-Path $run '_Assessment-Summary.csv'
        $rows = Get-Content -LiteralPath $summaryPath
        @('# M365-Assess v3.1.0 -- generated 2024-02-31T12:26:00.0000000Z') + $rows | Set-Content -LiteralPath $summaryPath
        $null = & $exporter -AssessmentFolder $run -ReportMode Lightweight
        $result = Get-FixtureReportData (Get-Content "$run/_Assessment-Report.html" -Raw)
        $result.reportExtras.run.PSObject.Properties.Name | Should -Not -Contain 'collectedAtUtc'
    }

    It 'S07 validates sealed inputs and rejects wrong tenants and stale sources' {
        $run = Join-Path $TestDrive 'Sealed'
        New-AssessmentFolderFixture $run
        '  Started:  2024-02-29 12:05:00' | Set-Content "$run/_Assessment-Log.txt"
        $summaryPath = Join-Path $run '_Assessment-Summary.csv'
        $rows = Get-Content -LiteralPath $summaryPath
        @('# M365-Assess v3.1.0 -- generated 2024-02-29T12:26:00.1234567Z') + $rows | Set-Content -LiteralPath $summaryPath
        $manifest = @{tenantId=$tenantId; environment='Global'; durationSeconds=5}
        $null = Complete-AssessmentArtifacts -AssessmentFolder $run -Provenance $manifest
        $opts = @{ AssessmentFolder=$run; IncludeReportSources=$true; CandidateReport=$true }
        { & $exporter @opts -TenantId '22222222-2222-2222-2222-222222222222' } | Should -Throw '*different tenant*'
        $null = & $exporter @opts -OutputPath "$TestDrive/moved.html"
        $replay = Get-FixtureReportData (Get-Content "$TestDrive/moved.html" -Raw)
        $replay.reportExtras.run.regenerated | Should -BeTrue
        $replay.reportExtras.run.durationSeconds | Should -Be 5
        $replay.assessedAt | Should -BeExactly '2024-02-29 12:05:00'
        $replay.reportExtras.run.collectedAtUtc | Should -BeExactly '2024-02-29T12:26:00.1234567Z'
        Add-Content "$run/06-App-Registrations.csv" -Value 'Extra,000001,Stale'
        { & $exporter @opts } | Should -Throw '*hash does not match*'
    }

    It 'S07 verifies tenant identity from a single sealed log for a run without the Tenant collector' {
        $run = Join-Path $TestDrive 'WithoutTenant'
        New-AssessmentFolderFixture $run
        $entries = Import-Csv "$run/_Assessment-Summary.csv"
        $entries[1,2] | Export-Csv "$run/_Assessment-Summary.csv"
        Remove-Item -LiteralPath "$run/01-Tenant-Info.csv"
        "Connected tenant: Fixture [ID: $tenantId]" | Set-Content "$run/_Assessment-Log.txt"
        $null = Complete-AssessmentArtifacts -AssessmentFolder $run -Provenance @{tenantId=$tenantId}
        $opts = @{ AssessmentFolder=$run; IncludeReportSources=$true; CandidateReport=$true }
        $null = & $exporter @opts
        $report = Get-FixtureReportData (Get-Content "$run/_Assessment-Report.html" -Raw)
        $report.tenant.Count | Should -Be 0
        $report.reportExtras.run.tenantId | Should -Be $tenantId
        Add-Content "$run/_Assessment-Log.txt" -Value 'Domain: unrelated'
        { & $exporter @opts } | Should -Throw '*hash does not match*'
        'Domain: other' | Set-Content "$run/_Assessment-Log_other.txt"
        { & $exporter @opts } | Should -Throw '*unambiguous assessment log*'
    }

    It 'O09 includes just the verified workbook in a full package and rejects a stale file' -Skip:(-not (Get-Module -ListAvailable ImportExcel)) {
        $copy = Join-Path $TestDrive 'FullCopy'
        $null = New-Item -ItemType Directory -Path $copy
        Copy-Item -LiteralPath "$folder/_Assessment-Report.html","$folder/_Compliance-Matrix_tenant.xlsx" -Destination $copy
        $zip = Export-EvidencePackage -AssessmentFolder $copy -OutputPath "$TestDrive/full.zip"
        $extract = Join-Path $TestDrive 'FullPackage'
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, $extract)
        (Get-FileHash -LiteralPath "$extract/compliance-matrix.xlsx").Hash | Should -Be (Get-FileHash "$folder/_Compliance-Matrix_tenant.xlsx").Hash
        'STALE' | Set-Content "$copy/_Compliance-Matrix_tenant.xlsx"
        $zip = Export-EvidencePackage -AssessmentFolder $copy -OutputPath "$TestDrive/stale.zip"
        $extract = Join-Path $TestDrive 'StalePackage'
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, $extract)
        Test-Path "$extract/compliance-matrix.xlsx" | Should -BeFalse
    }

    It 'O09 closes the companion fallback for ambiguous reports and candidates without the HTML marker' -ForEach @('ambiguous','stripped') {
        $case = $_
        $run = Join-Path $TestDrive $case
        $null = New-Item -Path $run -ItemType Directory
        $page = $html.Replace(' data-report-candidate', '')
        $page | Set-Content "$run/_Assessment-Report.html"
        if ($case -eq 'ambiguous') { $html | Set-Content "$run/_Assessment-Report-2.html" }
        'CheckId,Status', 'UNRELATED_CHECK,Pass' | Set-Content "$run/Unrelated-Config.csv"
        'STALE' | Set-Content "$run/_Compliance-Matrix_tenant.xlsx"
        '{"details":"STALE_PERMISSIONS"}' | Set-Content "$run/_PermissionDeficits.json"
        $zip = Export-EvidencePackage -AssessmentFolder $run -OutputPath "$TestDrive/$case.zip"
        $extract = Join-Path $TestDrive "$case-export"
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, $extract)
        (Get-Content "$extract/findings.json" -Raw).Trim() | Should -BeExactly '[]'
        Test-Path "$extract/compliance-matrix.xlsx" | Should -BeFalse
        $permissionSummary = Get-Content "$extract/permissions-summary.json" -Raw
        $permissionSummary | Should -Not -Match 'STALE_PERMISSIONS'
        if ($case -eq 'ambiguous') {
            $permissionSummary | Should -Not -Match 'SAMPLE_PERMISSION'
            Test-Path "$extract/executive-report.html" | Should -BeFalse
            $info = Get-Content "$extract/run-metadata.json" -Raw | ConvertFrom-Json
            $info.redactionNotes -join ' ' | Should -Match 'ambiguous or linked'
        } else {
            $permissionSummary | Should -Match 'SAMPLE_PERMISSION'
            Test-Path "$extract/executive-report.html" | Should -BeTrue
        }
    }

    It 'O09 redacts older reports and rejects unknown report or metadata versions' {
        $data = Get-FixtureReportData $html
        $data.schemaVersion = '1.0'
        $page = '<script>window.REPORT_DATA = {0};</script>'
        $safe = ConvertTo-RedactedReportHtml -Html ($page -f ($data | ConvertTo-Json -Compress -Depth 50))
        $safe | Should -Not -BeNullOrEmpty
        $safe | Should -Not -Match 'PRIVATE_SOURCE_Ω|Fixture Corporation'

        $data.schemaVersion = '2.0'
        ConvertTo-RedactedReportHtml -Html ($page -f ($data | ConvertTo-Json -Compress -Depth 50)) | Should -BeNullOrEmpty
        $data.schemaVersion = '1.1'
        $data.reportExtras.schemaVersion = '2.0'
        ConvertTo-RedactedReportHtml -Html ($page -f ($data | ConvertTo-Json -Compress -Depth 50)) | Should -BeNullOrEmpty
    }

    It 'O09 drops original bytes, source tables, page markup, title and edits when redacting a private package' {
        $edited = $html.Replace('window.REPORT_OVERRIDES = null;', 'window.REPORT_OVERRIDES = {"note":"WORKING_STATE"};')
        $edited = $edited.Replace('<div id="root"></div>', '<div id="root">STALE_DOM</div>')
        $original = [regex]::Match($edited, '(?s)<script>\s*window\.REPORT_DATA\s*=\s*(\{.*?\});\s*</script>').Groups[1].Value
        $seed = [System.Text.Json.Nodes.JsonNode]::Parse($original)
        $seed['findings'][0]['decision'] = [System.Text.Json.Nodes.JsonNode]::Parse('{"owner":"PRIVATE_DECISION"}')
        $seed['findings'][0]['drillThrough'] = [System.Text.Json.Nodes.JsonNode]::Parse('{"rows":["PRIVATE_DRILL"]}')
        $seed['assessmentDecisions'] = [System.Text.Json.Nodes.JsonNode]::Parse('{"decisions":["PRIVATE_STATE"]}')
        $edited = $edited.Replace($original, $seed.ToJsonString())
        foreach ($tag in 'PRIVATE_DECISION','PRIVATE_DRILL','PRIVATE_STATE') { $edited.Contains($tag) | Should -BeTrue }
        $safe = ConvertTo-RedactedReportHtml -Html $edited
        $safe | Should -Not -BeNullOrEmpty
        $safe | Should -Not -Match 'WORKING_STATE|PRIVATE_SOURCE_Ω|Fixture Corporation|STALE_DOM|PRIVATE_DECISION|PRIVATE_DRILL|PRIVATE_STATE'
        $clean = Get-FixtureReportData $safe
        $clean.reportExtras | Should -BeNullOrEmpty
        $clean.findings.Count | Should -Be 1
        $clean.tenant.Count | Should -Be 0
        'CheckId,Status', 'PRIVATE_UNAPPROVED,Fail' | Set-Content "$folder/Other-Config.csv"
        '{"details":"STALE_PERMISSIONS"}' | Set-Content "$folder/_PermissionDeficits.json"
        $zip = Export-EvidencePackage -AssessmentFolder $folder -TenantName 'PRIVATE_TENANT' -Redact
        (Split-Path $zip -Leaf) | Should -Not -Match 'PRIVATE_TENANT'
        $extract = Join-Path $TestDrive 'Redacted'
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, $extract)
        $report = Get-Content "$extract/executive-report.html" -Raw
        $findingsJson = Get-Content "$extract/findings.json" -Raw
        $findingsJson | Should -Match 'ENTRA-SECDEFAULT-001.1'
        $findingsJson | Should -Not -Match 'PRIVATE_UNAPPROVED'
        $permissionSummary = Get-Content "$extract/permissions-summary.json" -Raw
        $permissionSummary | Should -Match 'SAMPLE_PERMISSION'
        $permissionSummary | Should -Not -Match 'STALE_PERMISSIONS|owner@example.test'
        foreach ($item in $payload.reportExtras.artifacts) {
            if ($item.base64) { $report.Contains($item.base64) | Should -BeFalse }
        }
        Test-Path "$extract/compliance-matrix.xlsx" | Should -BeFalse
        (Get-Content "$extract/run-metadata.json" -Raw | ConvertFrom-Json).redactionNotes -join ' ' | Should -Match 'without source tables'
        ConvertTo-RedactedReportHtml -Html ($html + '<script>window.REPORT_DATA = {};</script>') | Should -BeNullOrEmpty
    }
}
