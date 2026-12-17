param([switch]$PackageValidation, [string]$RetainFolder, [string]$RetainModule)

# Explicit opt-in from scripts/Test-ReportPackage.ps1. A normal Pester run
# must remain possible without importing all Graph modules.
Describe 'Local report package rehearsal' -Tag 'ReleaseValidation' -Skip:(-not $PackageValidation) {
    BeforeAll {
        $script:repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
        $script:sample = Join-Path $script:repo 'docs/sample-report'
        $script:files = @(Get-ChildItem -LiteralPath $script:sample -File -Filter '*.csv' | Where-Object Name -NotLike '_*')
        $script:expected = @($script:files | ForEach-Object { Import-Csv -LiteralPath $_.FullName } | Where-Object CheckId)
        $script:oldRegistry = $global:M365AssessRegistry
        $source = Join-Path $script:repo 'src/M365-Assess'
        $manifest = Import-PowerShellDataFile -Path "$source/M365-Assess.psd1"
        $script:frameworks = @(Get-ChildItem -LiteralPath "$source/controls/frameworks" -File -Filter '*.json')
        $stage = New-Item -Path "$TestDrive/package/M365-Assess" -ItemType Directory
        # Use only declared files. Full-tree packaging can mask undeclared
        # dependencies on local assets and data.
        foreach ($entry in @('M365-Assess.psd1') + $manifest.FileList) {
            $destination = Join-Path $stage.FullName $entry
            $null = New-Item -Path (Split-Path -Parent $destination) -ItemType Directory -Force
            Copy-Item -LiteralPath (Join-Path $source $entry) -Destination $destination
        }
        Compress-PSResource -Path $stage.FullName -DestinationPath $TestDrive -ErrorAction Stop
        $nupkg = @(Get-ChildItem -LiteralPath $TestDrive -Filter '*.nupkg')
        $nupkg.Count | Should -Be 1
        $script:moduleRoot = Join-Path $TestDrive "modules/M365-Assess/$($manifest.ModuleVersion)"
        [IO.Compression.ZipFile]::ExtractToDirectory($nupkg[0].FullName, $script:moduleRoot)
        $script:modulePath = Join-Path $script:moduleRoot 'M365-Assess.psd1'
        $null = Test-ModuleManifest -Path $script:modulePath -ErrorAction Stop
        $script:packageModule = Import-Module -Name $script:modulePath -PassThru -ErrorAction Stop
        $script:packageModule.ModuleBase | Should -Be $script:moduleRoot
        $script:exporter = Join-Path $script:moduleRoot 'Common/Export-AssessmentReport.ps1'
        $fixtureScripts = New-Item -Path "$TestDrive/modules/tests/Release" -ItemType Directory
        Copy-Item -LiteralPath "$PSScriptRoot/Sample-Collector.ps1" -Destination $fixtureScripts.FullName

        function Read-PackageReport {
            param([string]$Folder, [switch]$Candidate)
            $html = Get-Content -LiteralPath "$Folder/_Assessment-Report_contoso.html" -Raw
            ($html -match '<html[^>]*\bdata-report-candidate\b') | Should -Be ([bool]$Candidate)
            $match = [regex]::Match($html, '(?s)<script>\s*window\.REPORT_DATA\s*=\s*(\{.*?\});\s*</script>')
            $match.Success | Should -BeTrue
            $json = $match.Groups[1].Value
            Test-Json -Json $json -SchemaFile "$script:moduleRoot/schemas/report-data.schema.json" -ErrorAction Stop | Should -BeTrue
            $report = $json | ConvertFrom-Json -DateKind String
            $report.findings.Count | Should -Be $script:expected.Count
            $report.frameworks.Count | Should -Be $script:frameworks.Count
            $report.cmmcHandoff | Should -Not -BeNullOrEmpty
            return $report
        }

        function Assert-OriginalAttachments {
            param([object]$Report, [string]$Folder)
            $Report.reportExtras.artifacts.Count | Should -Be 2
            foreach ($artifact in $Report.reportExtras.artifacts) {
                $artifact.availability | Should -Be 'Available'
                $hash = (Get-FileHash -LiteralPath (Join-Path $Folder $artifact.fileName) -Algorithm SHA256).Hash
                $artifact.sha256 | Should -Be $hash
                $bytes = [Convert]::FromBase64String($artifact.base64)
                [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)) | Should -Be $hash
            }
        }

        function New-PackageDecisions {
            $decisions = foreach ($id in 'ENTRA-APPREG-001.1','ENTRA-PERUSER-001.1') {
                $observation = $script:expected | Where-Object CheckId -EQ $id
                [ordered]@{
                    checkId = $id -replace '\.\d+$',''
                    setting = $observation.Setting
                    observedValue = $observation.CurrentValue
                    type = if ($observation.Status -eq 'Review') { 'ManualAttestation' } else { 'AcceptedRisk' }
                    justification = 'Package test only'
                    approvedBy = 'Synthetic assessor'
                    approvedAt = [datetime]::UtcNow.AddDays(-1).ToString('o')
                    expiresAt = [datetime]::UtcNow.AddDays(30).ToString('o')
                    evidence = 'PRIVATE_PACKAGE_DECISION'
                }
            }
            [ordered]@{ schemaVersion = '1.0'; tenantId = '11111111-1111-1111-1111-111111111111'; decisions = $decisions }
        }

        function Assert-PackageDecisions {
            param([string]$Folder, [object]$Report, [string[]]$States)
            $bridge = Get-Content -LiteralPath "$Folder/_Assessment_contoso.json" -Raw | ConvertFrom-Json -DateKind String
            $workbook = Join-Path $Folder '_Compliance-Matrix_contoso.xlsx'
            $matrix = @(Import-Excel -Path $workbook -WorksheetName 'Compliance Matrix' -StartRow 2)
            $decisions = @(Import-Excel -Path $workbook -WorksheetName 'Assessor Decisions')
            $decisions.Count | Should -Be 2
            $Report.assessmentDecisions.decisions.Count | Should -Be 2
            $bridge.assessmentDecisions.decisions.Count | Should -Be 2
            $ids = @('ENTRA-APPREG-001.1','ENTRA-PERUSER-001.1')
            for ($i = 0; $i -lt $ids.Count; $i++) {
                $id = $ids[$i]
                $observation = $script:expected | Where-Object CheckId -EQ $id
                $htmlRow = $Report.findings | Where-Object checkId -EQ $id
                $bridgeRow = $bridge.findings | Where-Object checkId -EQ $id
                $matrixRow = $matrix | Where-Object CheckId -EQ $id
                foreach ($row in $htmlRow, $bridgeRow, $matrixRow) {
                    $row.status | Should -BeExactly $observation.Status
                    $row.actionable | Should -Be ($States[$i] -ne 'Active')
                }
                $htmlRow.current | Should -BeExactly $observation.CurrentValue
                $bridgeRow.currentValue | Should -BeExactly $observation.CurrentValue
                [string]$matrixRow.CurrentValue | Should -BeExactly $observation.CurrentValue
                $htmlRow.decision.state | Should -Be $States[$i]
                $bridgeRow.decision.state | Should -Be $States[$i]
                $matrixRow.Decision_state | Should -Be $States[$i]
                $audit = $decisions | Where-Object setting -EQ $observation.Setting
                $audit.EvaluationState | Should -Be $States[$i]
                $audit.evidence | Should -BeExactly 'PRIVATE_PACKAGE_DECISION'
            }
        }

        function Assert-PackageProvenance {
            param([string]$Folder)
            $provenance = Get-Content -LiteralPath "$Folder/_Assessment-Provenance.json" -Raw | ConvertFrom-Json
            $provenance.outputArtifacts.Count | Should -Be (@(Get-ChildItem -LiteralPath $Folder -File).Count - 1)
            foreach ($artifact in $provenance.outputArtifacts) {
                $artifact.sha256 | Should -Be (Get-FileHash -LiteralPath (Join-Path $Folder $artifact.name)).Hash
            }
        }
    }

    AfterAll {
        if ($script:packageModule) { Remove-Module -ModuleInfo $script:packageModule -Force }
        $global:M365AssessRegistry = $script:oldRegistry
        if ($RetainModule -and $script:packageModule) {
            $destination = New-Item -Path $RetainModule -ItemType Directory -ErrorAction Stop
            Get-ChildItem -LiteralPath $script:moduleRoot -Force |
                Copy-Item -Destination $destination.FullName -Recurse -Force -ErrorAction Stop
            $manifest = Import-PowerShellDataFile -Path $script:modulePath
            foreach ($entry in @('M365-Assess.psd1') + $manifest.FileList) {
                $sourceHash = (Get-FileHash -LiteralPath (Join-Path $script:moduleRoot $entry)).Hash
                (Get-FileHash -LiteralPath (Join-Path $destination.FullName $entry)).Hash | Should -Be $sourceHash
            }
        }
    }

    Context 'Packaged orchestrator' {
        BeforeEach {
            # The fixture script lives outside the installed module. No service or
            # cloud discovery is needed, and a missing mock fails before execution.
            Mock Get-AssessmentMaps -ModuleName M365-Assess {
                $collectors = @($script:files | ForEach-Object {
                    @{ Name = $_.BaseName; Label = $_.BaseName; Script = '../../tests/Release/Sample-Collector.ps1'
                        Params = @{ FixturePath = $_.FullName } }
                })
                @{ SectionServiceMap = @{ Tenant = @() }; SectionScopeMap = @{}
                   SectionModuleMap = @{}; CollectorMap = [ordered]@{ Tenant = $collectors }; DnsCollector = @{} }
            }
            Mock Resolve-TenantIdentity -ModuleName M365-Assess {
                @{ Guid = '11111111-1111-1111-1111-111111111111'; DisplayName = 'Contoso Corporation'
                   PrimaryDomain = 'contoso.com'; Environment = 'commercial' }
            }
            Mock Test-BlockedScripts -ModuleName M365-Assess { $true }
            Mock Connect-RequiredService -ModuleName M365-Assess { throw 'Fixture attempted a service connection.' }
            Mock Resolve-M365Environment -ModuleName M365-Assess { throw 'Fixture attempted service discovery.' }
            Mock Write-Host -ModuleName M365-Assess { }
            $map = & $script:packageModule { Get-AssessmentMaps }
            $map.CollectorMap.Tenant.Count | Should -Be $script:files.Count
            @($map.CollectorMap.Tenant.Script | Select-Object -Unique) | Should -Be @('../../tests/Release/Sample-Collector.ps1')
            Mock Clear-Host -ModuleName M365-Assess { }
            Mock Read-Host -ModuleName M365-Assess {
                if (-not $script:answers.Count) { throw 'Unexpected wizard input prompt.' }
                $script:answers.Dequeue()
            }
            Mock Test-ModuleCompatibility -ModuleName M365-Assess { throw 'Offline fixture must skip connection.' }
        }

        AfterEach {
            Should -Invoke Connect-RequiredService -ModuleName M365-Assess -Times 0 -Exactly
            Should -Invoke Resolve-M365Environment -ModuleName M365-Assess -Times 0 -Exactly
        }

        It 'O08 O11 honors explicit <mode> at the packaged entry point' -ForEach @(
            @{ mode = 'Lightweight' }
            @{ mode = 'Legacy' }
        ) {
            $output = Join-Path $TestDrive $mode
            M365-Assess\Invoke-M365Assessment -Section Tenant -TenantId 'contoso.com' -SkipConnection -NonInteractive -M365Environment commercial -OutputFolder $output -ReportMode $mode | Out-Null
            $folder = (Get-ChildItem -LiteralPath $output -Directory -Filter 'Assessment_*').FullName
            $report = Read-PackageReport -Folder $folder -Candidate:($mode -eq 'Lightweight')
            if ($mode -eq 'Lightweight') {
                $report.reportExtras.run.includeReportSources | Should -BeFalse
                $report.reportExtras.artifacts | Should -BeNullOrEmpty
                @($report.reportExtras.sources | Where-Object { $_.rows }).Count | Should -Be 0
            } else {
                $report.reportExtras | Should -BeNullOrEmpty
            }
            Assert-PackageProvenance -Folder $folder
        }

        It 'O08 O11 runs the packaged entry point on synthetic collectors and seals all private exports' {
            $parameters = @{
                Section = 'Tenant'; TenantId = 'contoso.com'; M365Environment = 'commercial'
                SkipConnection = $true; NonInteractive = $true; OutputFolder = "$TestDrive/assessments"
            }
            M365-Assess\Invoke-M365Assessment @parameters | Out-Null
            $folders = @(Get-ChildItem -LiteralPath $parameters.OutputFolder -Directory -Filter 'Assessment_*')
            $folders.Count | Should -Be 1
            $folder = $folders[0].FullName
            $report = Read-PackageReport -Folder $folder -Candidate
            $report.reportExtras.sources.Count | Should -Be $script:files.Count
            foreach ($source in $report.reportExtras.sources) {
                $source.availability | Should -Be 'Available' -Because $source.fileName
                $source.rows.Count | Should -Be @(Import-Csv -LiteralPath (Join-Path $folder $source.fileName)).Count
            }
            Assert-OriginalAttachments -Report $report -Folder $folder
            if ($RetainFolder) {
                Get-ChildItem -LiteralPath $folder -File | Copy-Item -Destination $RetainFolder -ErrorAction Stop
                $folder = $RetainFolder
            }
            Assert-PackageProvenance -Folder $folder
        }

        It 'N04 A06 O12 runs the real wizard, keeps Lightweight source files external, and recovers a sealed assessment with decisions' {
            # Preselect the section and test folder, answer the real wizard,
            # and keep the explicit compact opt-out even when toggled on.
            $inputPath = Join-Path $TestDrive 'source-decisions.json'
            New-PackageDecisions | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $inputPath
            $output = Join-Path $TestDrive 'wizard'
            $script:answers = [Collections.Generic.Queue[string]]::new([string[]]@('contoso.com','4','1 2 3','',''))
            M365-Assess\Invoke-M365Assessment -Section Tenant -OutputFolder $output -M365Environment commercial -CompactReport:$false -AssessmentDecisionsPath $inputPath | Out-Null
            $script:answers.Count | Should -Be 0
            $folders = @(Get-ChildItem -LiteralPath $output -Directory -Filter 'Assessment_*')
            $folders.Count | Should -Be 1
            $sealed = $folders[0].FullName
            $standard = Read-PackageReport -Folder $sealed -Candidate
            $standard.reportExtras.run.quickScan | Should -BeTrue
            $standard.reportExtras.run.compact | Should -BeFalse
            $standard.reportExtras.run.includeReportSources | Should -BeFalse
            $standard.reportExtras.artifacts | Should -BeNullOrEmpty
            @($standard.reportExtras.sources | Where-Object { $_.rows }).Count | Should -Be 0
            Assert-PackageProvenance -Folder $sealed
            Assert-PackageDecisions -Folder $sealed -Report $standard -States 'Active','Active'

            # Reapply the supported decision document from the generated
            # payload. The source assessment and its signed-off files are
            # never regeneration targets, even for the original renderer.
            $replay = Join-Path $TestDrive 'replayed-decisions.json'
            $standard.assessmentDecisions | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $replay
            foreach ($mode in 'Rollback','Private','Invalidated') {
                $folder = Join-Path $TestDrive $mode
                Copy-Item -LiteralPath $sealed -Destination $folder -Recurse
                $private = $mode -ne 'Rollback'
                $states = @('Active','Active')
                if ($mode -eq 'Invalidated') {
                    $changed = Get-Content -LiteralPath $replay -Raw | ConvertFrom-Json -DateKind String
                    $changed.decisions[0].observedValue = 'Earlier value'
                    $changed.decisions[1].approvedAt = '2020-01-01T00:00:00Z'
                    $changed.decisions[1].expiresAt = '2020-03-01T00:00:00Z'
                    $changed | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $replay
                    $states = @('EvidenceChanged','Expired')
                }
                $null = & $script:exporter -AssessmentFolder $folder -CandidateReport:$private -IncludeReportSources:$private -AssessmentDecisionsPath $replay
                $report = Read-PackageReport -Folder $folder -Candidate:$private
                Assert-PackageDecisions -Folder $folder -Report $report -States $states
                if ($private) { Assert-OriginalAttachments -Report $report -Folder $folder }
                ($report.domainStats | ConvertTo-Json -Depth 8 -Compress) | Should -BeExactly ($standard.domainStats | ConvertTo-Json -Depth 8 -Compress)
            }
            Assert-PackageProvenance -Folder $sealed
        }

        It 'stops at wizard cancellation without writing any assessment' {
            $output = Join-Path $TestDrive 'aborted'
            $script:answers = [Collections.Generic.Queue[string]]::new([string[]]@('contoso.com','4','','Q'))
            M365-Assess\Invoke-M365Assessment -Section Tenant -OutputFolder $output -M365Environment commercial -CandidateReport -IncludeReportSources | Out-Null
            $script:answers.Count | Should -Be 0
            Test-Path -LiteralPath $output | Should -BeFalse
            Should -Invoke Resolve-TenantIdentity -ModuleName M365-Assess -Times 0 -Exactly
        }
    }

    It 'D01 O12 replays the historical sample in both modes and restores every legacy field on rollback' {
        $fixture = New-Item -Path "$TestDrive/replay" -ItemType Directory
        $folder = $fixture.FullName
        Get-ChildItem -LiteralPath $script:sample -File | Where-Object Extension -In '.csv','.txt' | Copy-Item -Destination $folder
        $options = @{ AssessmentFolder = $folder }
        $null = & $script:exporter @options -ReportMode Legacy
        $legacy = Read-PackageReport -Folder $folder
        $legacy.reportExtras | Should -BeNullOrEmpty
        $baseline = [System.Text.Json.Nodes.JsonNode]::Parse(($legacy | ConvertTo-Json -Depth 40 -Compress))
        $bridgePath = Join-Path $folder '_Assessment_contoso.json'
        $bridge = [System.Text.Json.Nodes.JsonNode]::Parse((Get-Content -LiteralPath $bridgePath -Raw))
        $matrixPath = Join-Path $folder '_Compliance-Matrix_contoso.xlsx'
        $matrix = @(Import-Excel -Path $matrixPath -WorksheetName 'Compliance Matrix' -StartRow 2)
        $matrix.Count | Should -Be $script:expected.Count
        foreach ($mode in 'Lightweight','Full','Legacy') {
            $candidate = $mode -ne 'Legacy'
            $private = $mode -eq 'Full'
            if ($private) { $null = & $script:exporter @options }
            else { $null = & $script:exporter @options -ReportMode $mode }
            $report = Read-PackageReport -Folder $folder -Candidate:$candidate
            if ($candidate) {
                $report.reportExtras.run.includeReportSources | Should -Be $private
                if ($private) {
                    Assert-OriginalAttachments -Report $report -Folder $folder
                } else {
                    $report.reportExtras.artifacts | Should -BeNullOrEmpty
                    @($report.reportExtras.sources | Where-Object { $_.rows }).Count | Should -Be 0
                }
                $report.PSObject.Properties.Remove('reportExtras')
            } else {
                $report.reportExtras | Should -BeNullOrEmpty
            }
            $current = [System.Text.Json.Nodes.JsonNode]::Parse(($report | ConvertTo-Json -Depth 40 -Compress))
            [System.Text.Json.Nodes.JsonNode]::DeepEquals($baseline, $current) | Should -BeTrue -Because "$mode preserves all original report data"
            $currentBridge = [System.Text.Json.Nodes.JsonNode]::Parse((Get-Content -LiteralPath $bridgePath -Raw))
            [System.Text.Json.Nodes.JsonNode]::DeepEquals($bridge, $currentBridge) | Should -BeTrue -Because "$mode preserves the bridge"
            $currentMatrix = @(Import-Excel -Path $matrixPath -WorksheetName 'Compliance Matrix' -StartRow 2)
            ($currentMatrix | ConvertTo-Json -Depth 6 -Compress) | Should -BeExactly ($matrix | ConvertTo-Json -Depth 6 -Compress)
        }
    }
}
