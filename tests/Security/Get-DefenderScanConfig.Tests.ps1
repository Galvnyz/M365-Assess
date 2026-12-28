Describe 'Get-DefenderScanConfig' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"

        $script:toGroup = @(@{ target = @{ '@odata.type' = '#microsoft.graph.groupAssignmentTarget' } })
        $script:excludeOnly = @(@{ target = @{ '@odata.type' = '#microsoft.graph.exclusionGroupAssignmentTarget' } })
        $script:settingId = 'device_vendor_msft_policy_config_defender_allowrealtimemonitoring'

        function New-FakeCatalogPolicy {
            param([string]$Id, [object[]]$Assignment = $script:toGroup, [string]$Family = 'endpointSecurityAntivirus')
            @{ id = $Id; name = "Policy $Id"; platforms = 'windows10'; assignments = $Assignment; templateReference = @{ templateFamily = $Family } }
        }

        function Get-ScanResult {
            param([object[]]$Configuration = @(), [object[]]$CatalogPolicy = @(), [hashtable]$Option = @{}, [object[]]$Intent = @(), [string]$Denied = 'none')
            $script:fake = @{ Configuration = $Configuration; Policy = $CatalogPolicy; Option = $Option; Intent = $Intent; Denied = $Denied }
            Mock Invoke-MgGraphRequest {
                if ($Uri -match $script:fake.Denied) { throw '403 Forbidden' }
                if ($Uri -match 'deviceConfigurations') { return @{ value = $script:fake.Configuration } }
                if ($Uri -match 'configurationPolicies/([^/]+)/settings') {
                    $choice = $script:fake.Option[$Matches[1]]
                    if ($null -eq $choice) { return @{ value = @() } }
                    return @{ value = @(@{ settingInstance = @{ settingDefinitionId = $script:settingId; choiceSettingValue = @{ value = "$($script:settingId)_$choice"; children = @() } } }) }
                }
                if ($Uri -match 'configurationPolicies') { return @{ value = $script:fake.Policy } }
                @{ value = $script:fake.Intent }
            }
            $null = . "$PSScriptRoot/../../src/M365-Assess/Security/Get-DefenderScanConfig.ps1"
            $settings | Where-Object { $_.CheckId -like 'DEFENDER-REALTIMESCAN-001*' }
        }
    }

    It 'passes for an assigned antivirus policy that turns the setting on' {
        $check = Get-ScanResult -CatalogPolicy (New-FakeCatalogPolicy -Id 'av') -Option @{ av = 1 }
        @($check).Count | Should -Be 1
        $check.CheckId | Should -Match '^DEFENDER-REALTIMESCAN-001\.\d+$'
        $check.Status | Should -Be 'Pass'
        $check.CurrentValue | Should -Match 'Policy av'
    }

    It 'passes for an assigned device restriction profile that requires it' {
        (Get-ScanResult -Configuration @{ '@odata.type' = '#microsoft.graph.windows10GeneralConfiguration'; displayName = 'Restrictions'
            defenderRequireRealTimeMonitoring = $true; assignments = $script:toGroup }).Status | Should -Be 'Pass'
    }

    It 'fails when the policy is <Case>' -ForEach @(
        @{ Case = 'not assigned'; Assigned = 'none'; Choice = 1; Text = 'without an assignment: Policy av' }
        @{ Case = 'only assigned to an excluded group'; Assigned = 'exclude'; Choice = 1; Text = 'without an assignment: Policy av' }
        @{ Case = 'turning the setting off'; Assigned = 'group'; Choice = 0; Text = 'Turned off by the assigned policy: Policy av' }
        @{ Case = 'silent about the setting'; Assigned = 'group'; Choice = $null; Text = 'No Intune policy sets it' }
    ) {
        $target = @{ none = @(); exclude = $script:excludeOnly; group = $script:toGroup }[$Assigned]
        $check = Get-ScanResult -CatalogPolicy (New-FakeCatalogPolicy -Id 'av' -Assignment $target) -Option @{ av = $Choice }
        $check.Status | Should -Be 'Fail'
        $check.CurrentValue | Should -Match $Text
    }

    # A policy name proves nothing (#1436).
    It 'asks for a review when only an older antivirus policy exists' {
        $check = Get-ScanResult -Intent @{ templateId = 'old'; displayName = 'Defender Antivirus'; isAssigned = $true }
        $check.Status | Should -Be 'Review'
        $check.CurrentValue | Should -Match 'Defender Antivirus'
    }

    It 'fails when no policy exists' {
        (Get-ScanResult).Status | Should -Be 'Fail'
    }

    It 'gives no verdict when a source cannot be read, unless another one proves the setting' {
        (Get-ScanResult -Denied 'configurationPolicies').Status | Should -Be 'Unknown'
        (Get-ScanResult -Denied 'deviceConfigurations' -CatalogPolicy (New-FakeCatalogPolicy -Id 'av') -Option @{ av = 1 }).Status | Should -Be 'Pass'
    }

    It 'reads antivirus policies first and stops at the first proof' {
        $null = Get-ScanResult -CatalogPolicy (New-FakeCatalogPolicy -Id 'other' -Family 'none'), (New-FakeCatalogPolicy -Id 'av') -Option @{ av = 1 }
        Should -Invoke Invoke-MgGraphRequest -Times 0 -Exactly -ParameterFilter { $Uri -match 'configurationPolicies/other' }
    }

    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
}
