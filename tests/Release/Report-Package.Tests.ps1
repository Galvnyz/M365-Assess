param([switch]$PackageValidation, [string]$RetainFolder)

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
    }

    AfterAll {
        if ($script:packageModule) { Remove-Module -ModuleInfo $script:packageModule -Force }
        $global:M365AssessRegistry = $script:oldRegistry
    }

    It 'runs the packaged entry point on synthetic collectors and seals all private exports' {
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

        $parameters = @{
            Section = 'Tenant'; TenantId = 'contoso.com'; M365Environment = 'commercial'
            SkipConnection = $true; NonInteractive = $true; OutputFolder = "$TestDrive/assessments"
            CandidateReport = $true; IncludeReportSources = $true
        }
        M365-Assess\Invoke-M365Assessment @parameters | Out-Null
        Should -Invoke Connect-RequiredService -ModuleName M365-Assess -Times 0 -Exactly
        Should -Invoke Resolve-M365Environment -ModuleName M365-Assess -Times 0 -Exactly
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
        $provenance = Get-Content -LiteralPath "$folder/_Assessment-Provenance.json" -Raw | ConvertFrom-Json
        $provenance.outputArtifacts.Count | Should -Be (@(Get-ChildItem -LiteralPath $folder -File).Count - 1)
        if ($RetainFolder) {
            Get-ChildItem -LiteralPath $folder -File | Copy-Item -Destination $RetainFolder -ErrorAction Stop
            $folder = $RetainFolder
        }
        foreach ($artifact in $provenance.outputArtifacts) {
            $artifact.sha256 | Should -Be (Get-FileHash -LiteralPath (Join-Path $folder $artifact.name)).Hash
        }
    }

    It 'replays the historical sample in both modes and restores every legacy field on rollback' {
        $fixture = New-Item -Path "$TestDrive/replay" -ItemType Directory
        $folder = $fixture.FullName
        Get-ChildItem -LiteralPath $script:sample -File | Where-Object Extension -In '.csv','.txt' | Copy-Item -Destination $folder
        $options = @{ AssessmentFolder = $folder }
        $null = & $script:exporter @options
        $legacy = Read-PackageReport -Folder $folder
        $legacy.reportExtras | Should -BeNullOrEmpty
        $baseline = [System.Text.Json.Nodes.JsonNode]::Parse(($legacy | ConvertTo-Json -Depth 40 -Compress))
        $bridgePath = Join-Path $folder '_Assessment_contoso.json'
        $bridge = [System.Text.Json.Nodes.JsonNode]::Parse((Get-Content -LiteralPath $bridgePath -Raw))
        $matrixPath = Join-Path $folder '_Compliance-Matrix_contoso.xlsx'
        $matrix = @(Import-Excel -Path $matrixPath -WorksheetName 'Compliance Matrix' -StartRow 2)
        $matrix.Count | Should -Be $script:expected.Count
        foreach ($mode in 'Candidate','Private','Rollback') {
            $candidate = $mode -ne 'Rollback'
            $private = $mode -eq 'Private'
            $null = & $script:exporter @options -CandidateReport:$candidate -IncludeReportSources:$private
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
