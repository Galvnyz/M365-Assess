# What one assessment run hands to the next: saved baselines and module state.
Describe 'Invoke-M365Assessment - manual baseline (#1442)' {
    BeforeAll {
        $src = "$PSScriptRoot/../../src/M365-Assess"
        Get-ChildItem -Path "$src/Orchestrator" -Filter '*.ps1' | ForEach-Object { . $_.FullName }
        . "$src/Common/Resolve-TenantIdentity.ps1"
        . "$src/Invoke-M365Assessment.ps1"
        $script:oldRegistry = $global:M365AssessRegistry
        # No collectors: only the baseline step matters here.
        function Get-AssessmentMaps {
            @{ SectionServiceMap = @{ Tenant = @(); Hybrid = @() }; SectionScopeMap = @{}; SectionModuleMap = @{}
               CollectorMap = [ordered]@{ Tenant = @(); Hybrid = @() }; DnsCollector = @{} }
        }
        Mock Resolve-TenantIdentity {
            @{ Guid = '11111111-1111-1111-1111-111111111111'; DisplayName = 'Contoso'; PrimaryDomain = 'contoso.com'; Environment = 'commercial' }
        }
        Mock Test-BlockedScripts { $true }
        Mock Connect-RequiredService { throw 'This test must never connect.' }
        Mock Write-Host { }
        $run = @{
            TenantId = 'contoso.com'; Section = 'Tenant', 'Hybrid'; M365Environment = 'commercial'; SkipConnection = $true
            NonInteractive = $true; SaveBaseline = $true; BaselineLabel = 'first'; OutputFolder = "$TestDrive/runs"
        }
        Invoke-M365Assessment @run -WarningAction SilentlyContinue | Out-Null
        $script:manifest = Get-ChildItem -LiteralPath "$TestDrive/runs/Baselines" -Recurse -Filter manifest.json | Get-Content -Raw | ConvertFrom-Json
    }

    AfterAll {
        if (Get-Command -Name Complete-CheckProgress -ErrorAction SilentlyContinue) { Complete-CheckProgress }
        $global:M365AssessRegistry = $script:oldRegistry
    }

    It 'lists the sections the run covered' {
        $script:manifest.Label | Should -Be 'first'
        $script:manifest.Sections | Should -Be @('Tenant', 'Hybrid')
    }
}
