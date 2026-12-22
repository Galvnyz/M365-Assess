# tests/Behavior/Evidence-Schema.Tests.ps1 -- D1 #785
#
# Static regression guard: asserts the helper's output contract still includes
# the eight structured evidence fields. If a refactor accidentally drops one,
# the report appendix and XLSX evidence sheet would silently lose data -- this
# test catches it before merge.

BeforeAll {
    . (Join-Path $PSScriptRoot '../../src/M365-Assess/Common/SecurityConfigHelper.ps1')

    # Authoritative list -- update if the schema changes (and update docs/EVIDENCE-MODEL.md).
    $script:evidenceFields = @(
        'ObservedValue', 'ExpectedValue', 'EvidenceSource', 'EvidenceTimestamp',
        'CollectionMethod', 'PermissionRequired', 'Confidence', 'Limitations'
    )
}

Describe 'Evidence schema contract (D1 #785)' {

    Context 'Add-SecuritySetting output PSCustomObject' {
        It 'includes every field declared in the evidence schema' {
            $ctx = Initialize-SecurityConfig
            Add-SecuritySetting -Settings $ctx.Settings -CheckIdCounter $ctx.CheckIdCounter `
                -Category 'Test' -Setting 'schema regression' -CurrentValue 'x' `
                -RecommendedValue 'y' -Status 'Pass' -CheckId 'TEST-001'
            $row = $ctx.Settings[0]
            foreach ($field in $script:evidenceFields) {
                $row.PSObject.Properties[$field] | Should -Not -BeNullOrEmpty -Because "field '$field' must remain on the helper output (docs/EVIDENCE-MODEL.md)"
            }
        }

        It 'preserves the legacy free-form Evidence parameter alongside the structured fields' {
            # Backwards-compat: collectors that pre-date the schema still emit Evidence.
            $ctx = Initialize-SecurityConfig
            Add-SecuritySetting -Settings $ctx.Settings -CheckIdCounter $ctx.CheckIdCounter `
                -Category 'Test' -Setting 'legacy blob' -CurrentValue 'x' `
                -RecommendedValue 'y' -Status 'Pass' -CheckId 'TEST-001' `
                -Evidence ([PSCustomObject]@{ legacy = $true })
            $ctx.Settings[0].Evidence.legacy | Should -BeTrue
        }
    }

    Context 'structured evidence on export (#1317)' {
        BeforeAll {
            $ctx = Initialize-SecurityConfig
            $evidence = @(
                [PSCustomObject]@{ Findings = @('App one', 'App two'); Count = 2; Nested = @{ Ids = @('a', 'b') } }
                '{"already":"json"}'
                $null
            )
            foreach ($item in $evidence) {
                $rowParams = @{ Category = 'Test'; Setting = 'evidence'; CurrentValue = 'x'; RecommendedValue = 'y'; Status = 'Pass'; CheckId = 'TEST-001'; Evidence = $item }
                Add-Setting @rowParams
            }
            $path = Join-Path $TestDrive 'evidence.csv'
            $null = Export-SecurityConfigReport -Settings $ctx.Settings -OutputPath $path -ServiceLabel 'Test'
            $script:csvRows = @(Import-Csv -Path $path)
            $script:pipelineRows = @(Export-SecurityConfigReport -Settings $ctx.Settings -ServiceLabel 'Test')
        }

        It 'writes nested evidence as JSON, to CSV and to the pipeline' {
            foreach ($row in $script:csvRows[0], $script:pipelineRows[0]) {
                $saved = $row.Evidence | ConvertFrom-Json
                $saved.Findings | Should -Be @('App one', 'App two')
                $saved.Nested.Ids | Should -Be @('a', 'b')
            }
        }

        It 'does not encode text a second time' {
            $script:csvRows[1].Evidence | Should -Be '{"already":"json"}'
            $script:csvRows[2].Evidence | Should -BeNullOrEmpty
        }

        It 'never writes a PowerShell cast of an object' {
            ($script:csvRows.Evidence -join ' ') | Should -Not -Match 'System\.Object\[\]|@\{'
        }

        It 'covers every collector that records structured evidence' {
            # Evidence objects only become JSON in Export-SecurityConfigReport. The
            # check fragments return their rows through the collector that loads them.
            $root = Join-Path $PSScriptRoot '../../src/M365-Assess'
            $collectors = @(Get-ChildItem -Path $root -Recurse -Filter 'Get-*Config.ps1') + @(Get-Item (Join-Path $root 'Security/Get-StrykerIncidentReadiness.ps1'))
            $missing = @($collectors | Where-Object {
                $text = Get-Content -Path $_.FullName -Raw
                $text -match '(?m)Evidence\s*=\s*\[PSCustomObject\]' -and $text -notmatch 'Export-SecurityConfigReport'
            } | ForEach-Object { $_.Name })
            $missing | Should -BeNullOrEmpty
        }
    }

    Context 'Build-ReportData output' {
        BeforeAll {
            . (Join-Path $PSScriptRoot '../../src/M365-Assess/Common/Build-ReportData.ps1')
        }

        It 'omits the evidence object entirely when no field is populated' {
            $finding = [PSCustomObject]@{
                CheckId          = 'TEST-001.1'
                Category         = 'Test'
                Setting          = 'no evidence'
                CurrentValue     = 'x'
                RecommendedValue = 'y'
                Status           = 'Pass'
                Remediation      = ''
                Section          = 'Test'
            }
            $json = Build-ReportDataJson -AllFindings @($finding)
            $payload = $json -replace '^window\.REPORT_DATA\s*=\s*' -replace ';\s*$'
            $data = $payload | ConvertFrom-Json
            $data.findings[0].evidence | Should -BeNullOrEmpty
        }

        It 'emits a structured object when at least one field is populated' {
            $finding = [PSCustomObject]@{
                CheckId            = 'TEST-001.1'
                Category           = 'Test'
                Setting            = 'with evidence'
                CurrentValue       = 'x'
                RecommendedValue   = 'y'
                Status             = 'Pass'
                Remediation        = ''
                Section            = 'Test'
                EvidenceSource     = '/test/endpoint'
                PermissionRequired = 'Test.Read.All'
                Confidence         = 1.0
            }
            $json = Build-ReportDataJson -AllFindings @($finding)
            $payload = $json -replace '^window\.REPORT_DATA\s*=\s*' -replace ';\s*$'
            $data = $payload | ConvertFrom-Json
            $data.findings[0].evidence                    | Should -Not -BeNullOrEmpty
            $data.findings[0].evidence.evidenceSource     | Should -Be '/test/endpoint'
            $data.findings[0].evidence.permissionRequired | Should -Be 'Test.Read.All'
            $data.findings[0].evidence.confidence         | Should -Be 1.0
        }
    }
}
