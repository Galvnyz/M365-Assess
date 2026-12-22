# Synthetic catalogs and policies only. Never paste content from a CIS build kit here.
BeforeAll {
    function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
    $script:collector = "$PSScriptRoot/../../src/M365-Assess/Intune/Get-IntuneBaselineConformance.ps1"
    . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"

    # One catalog per benchmark, with one Level 1 and one Level 2 rule.
    $script:catalogs = Join-Path -Path $TestDrive -ChildPath 'baselines'
    $null = New-Item -Path $script:catalogs -ItemType Directory
    foreach ($id in 'cis-intune-win11-v5', 'cis-intune-defender-av-v1', 'cis-edge-v5', 'cis-office-enterprise-v2') {
        $rules = foreach ($level in 'L1', 'L2') {
            @{
                controlId = "1.$level"; title = "Rule $level of $id"; section = 'Synthetic'; profile = $level
                evaluation = 'settingsCatalog'; settingDefinitionId = "device_test_${id}_$level".ToLowerInvariant()
                test = @{ op = 'in'; values = @('1') }
            }
        }
        if ($id -eq 'cis-intune-win11-v5') {
            $rules = @($rules) + @{
                controlId = '9.1'; title = 'Compliance rule'; section = 'Synthetic'; profile = 'BL'
                evaluation = 'compliancePolicy'; compliancePolicyProperty = 'bitLockerEnabled'; test = @{ op = 'equals'; value = $true }
            }
        }
        @{ frameworkId = $id; label = "Label $id"; userScope = ($id -eq 'cis-edge-v5'); rules = @($rules) } |
            ConvertTo-Json -Depth 6 | Set-Content -Path (Join-Path -Path $script:catalogs -ChildPath "$id.json")
    }

    $script:tenant = @{ Policies = @(); Settings = @{}; Compliance = @(); Uris = [System.Collections.Generic.List[string]]::new() }
    $script:everyone = @(@{ target = @{ '@odata.type' = '#microsoft.graph.allDevicesAssignmentTarget' } })
    $script:excludeOnly = @(@{ target = @{ '@odata.type' = '#microsoft.graph.exclusionGroupAssignmentTarget' } })

    function Get-TestPolicy {
        param([string]$Id, [object[]]$Assignments, [string]$Platform = 'windows10')
        @{ id = $Id; name = "Policy $Id"; platforms = $Platform; assignments = $Assignments }
    }
    function Get-TestSetting {
        param([string]$Id, [string]$Option)
        @{
            settingInstance = @{ settingDefinitionId = $Id; choiceSettingValue = @{ value = "${Id}_$Option"; children = @() } }
            settingDefinitions = @(@{ id = $Id; options = @(@{ itemId = "${Id}_0"; displayName = 'Disabled' }, @{ itemId = "${Id}_1"; displayName = 'Enabled' }) })
        }
    }
    function Invoke-Collector {
        param([hashtable]$Parameter = @{})
        & $script:collector -BaselinePath $script:catalogs @Parameter
    }
}

AfterAll { Remove-Item -Path Function:\Update-CheckProgress -ErrorAction SilentlyContinue }

Describe 'Get-IntuneBaselineConformance' {
    BeforeEach {
        $tenant.Policies = @(); $tenant.Settings = @{}; $tenant.Compliance = @(); $tenant.Uris.Clear()
        $fixture = $tenant
        Mock Invoke-MgGraphRequest {
            $fixture.Uris.Add([string]$Uri)
            if ($Uri -match '/configurationPolicies/([^/]+)/settings') { return @{ value = @($fixture.Settings[$Matches[1]]) } }
            if ($Uri -match '/configurationPolicies\?') { return @{ value = @($fixture.Policies) } }
            if ($Uri -match '/deviceCompliancePolicies\?') { return @{ value = @($fixture.Compliance) } }
            throw "Unexpected request: $Uri"
        }
    }

    It 'returns one check per benchmark profile, all Review in a tenant without policies' {
        $rows = @(Invoke-Collector)
        $rows.Count | Should -Be 9
        ($rows | Where-Object { $_.CheckId -notlike 'INTUNE-BASELINE-003*' }).Status | Select-Object -Unique | Should -Be 'Review'
        ($rows | Where-Object { $_.CheckId -like 'INTUNE-BASELINE-003*' }).Status | Should -Be 'Fail' -Because 'only Intune can set a compliance requirement'
    }

    It 'scores each profile from assigned policies' {
        $tenant.Policies = @((Get-TestPolicy 'a' $everyone), (Get-TestPolicy 'b' $everyone))
        $tenant.Settings = @{
            a = @((Get-TestSetting 'device_test_cis-intune-win11-v5_l1' '1'), (Get-TestSetting 'device_test_cis-intune-win11-v5_l2' '0'))
            b = @(Get-TestSetting 'user_test_cis-edge-v5_l1' '1')
        }
        $tenant.Compliance = @(@{ '@odata.type' = '#microsoft.graph.windows10CompliancePolicy'; displayName = 'Compliance'; bitLockerEnabled = $true; assignments = $everyone })
        $status = @{}
        foreach ($row in Invoke-Collector) { $status[$row.CheckId -replace '\.\d+$'] = $row.Status }
        $status['INTUNE-BASELINE-001'] | Should -Be 'Pass'
        $status['INTUNE-BASELINE-002'] | Should -Be 'Fail'
        $status['INTUNE-BASELINE-003'] | Should -Be 'Pass'
        $status['INTUNE-BASELINE-006'] | Should -Be 'Pass' -Because 'the Edge catalog accepts user settings'
        $status['INTUNE-BASELINE-008'] | Should -Be 'Review'
    }

    It 'treats a policy that only excludes groups as unassigned' {
        $tenant.Policies = @(Get-TestPolicy 'a' $excludeOnly)
        $tenant.Settings = @{ a = @(Get-TestSetting 'device_test_cis-intune-win11-v5_l1' '1') }
        (Invoke-Collector | Where-Object { $_.CheckId -like 'INTUNE-BASELINE-001*' }).Status | Should -Be 'Review'
    }

    It 'does not read settings of other platforms' {
        $tenant.Policies = @(Get-TestPolicy 'mac' $everyone 'macOS')
        $null = Invoke-Collector
        $tenant.Uris | Should -Not -Contain "/beta/deviceManagement/configurationPolicies/mac/settings?`$expand=settingDefinitions&`$top=1000"
        @($tenant.Uris -match '/settings\?').Count | Should -Be 0
    }

    It 'writes one row per recommendation, without a CheckId column' {
        $tenant.Policies = @(Get-TestPolicy 'a' $everyone)
        $tenant.Settings = @{ a = @(Get-TestSetting 'device_test_cis-intune-win11-v5_l1' '0') }
        $path = Join-Path -Path $TestDrive -ChildPath 'detail.csv'
        $null = Invoke-Collector @{ RecommendationPath = $path }
        $rows = @(Import-Csv -Path $path)
        $rows.Count | Should -Be 9
        # The report reads every table with a CheckId column as scored findings.
        $rows[0].PSObject.Properties.Name | Should -Not -Contain 'CheckId'
        $row = $rows | Where-Object { $_.Benchmark -eq 'Label cis-intune-win11-v5' -and $_.Profile -eq 'L1' }
        $row.Status | Should -Be 'Fail'
        $row.CurrentValue | Should -Be 'Disabled'
        $row.Policies | Should -Be 'Policy a'
        $row.BaselineCheckId | Should -Be 'INTUNE-BASELINE-001'
    }

    It 'says that Office settings can come from Cloud Policy' {
        $path = Join-Path -Path $TestDrive -ChildPath 'office.csv'
        $rows = @(Invoke-Collector @{ RecommendationPath = $path })
        ($rows | Where-Object { $_.CheckId -like 'INTUNE-BASELINE-008*' }).Limitations | Should -Match 'Cloud Policy'
        ($rows | Where-Object { $_.CheckId -like 'INTUNE-BASELINE-006*' }).Limitations | Should -Not -Match 'Cloud Policy'
        @(Import-Csv -Path $path | Where-Object { $_.Benchmark -like '*office*' })[0].Reason | Should -Match 'config\.office\.com'
    }

    It 'gives no verdict and writes no list when one policy cannot be read' {
        $fixture = $tenant
        $tenant.Policies = @((Get-TestPolicy 'a' $everyone), (Get-TestPolicy 'b' $everyone))
        $tenant.Settings = @{ a = @(Get-TestSetting 'device_test_cis-intune-win11-v5_l1' '1') }
        Mock Invoke-MgGraphRequest {
            if ($Uri -match '/configurationPolicies/b/settings') { throw '403 Forbidden' }
            if ($Uri -match '/configurationPolicies/([^/]+)/settings') { return @{ value = @($fixture.Settings[$Matches[1]]) } }
            return @{ value = @($fixture.Policies) }
        }
        $path = Join-Path -Path $TestDrive -ChildPath 'gap.csv'
        $rows = @(Invoke-Collector @{ RecommendationPath = $path } 3>$null)
        $rows.Count | Should -Be 9
        $rows.Status | Select-Object -Unique | Should -Be 'Unknown'
        ($rows | Where-Object { $_.CheckId -like 'INTUNE-BASELINE-004*' }).Setting | Should -Be 'CIS Defender Antivirus Level 1 Baseline'
        $rows[0].PermissionRequired | Should -Be 'DeviceManagementConfiguration.Read.All'
        Test-Path -Path $path | Should -BeFalse
    }
}

Describe 'Shipped baseline catalogs' {
    BeforeDiscovery {
        $controls = "$PSScriptRoot/../../src/M365-Assess/controls"
        $registry = Get-Content -Path "$controls/registry.json" -Raw | ConvertFrom-Json
        $script:baselineChecks = @($registry.checks | Where-Object { $_.checkId -like 'INTUNE-BASELINE-*' } | ForEach-Object {
            @{ CheckId = $_.checkId; Catalog = $_.baseline.frameworkId; Profile = $_.baseline.profile }
        })
    }

    BeforeAll {
        $script:source = Get-Content -Path $collector -Raw
    }

    It '<CheckId> scores the catalog and profile that the registry names' -ForEach $baselineChecks {
        $source | Should -Match "CheckId = '$CheckId'; Setting = '[^']+'; Catalog = '$Catalog'; Profile = '$Profile'"
    }

    It 'only uses tests and evaluations that this version knows' {
        . "$PSScriptRoot/../../src/M365-Assess/Common/IntuneBaseline.ps1"
        $anyValue = [pscustomobject]@{ Id = 'x'; Values = @('x'); Entries = @() }
        $rules = @(Get-ChildItem -Path "$PSScriptRoot/../../src/M365-Assess/controls/baselines" -Filter '*.json' |
            ForEach-Object { (Get-Content -Path $_.FullName -Raw | ConvertFrom-Json).rules })
        $rules.Count | Should -BeGreaterThan 800
        foreach ($rule in $rules) {
            { Get-BaselineResult -Rule $rule -Index @{} } | Should -Not -Throw
            if ($rule.evaluation -eq 'settingsCatalog') { { Test-BaselineValue -Test $rule.test -Setting $anyValue } | Should -Not -Throw }
        }
    }
}
