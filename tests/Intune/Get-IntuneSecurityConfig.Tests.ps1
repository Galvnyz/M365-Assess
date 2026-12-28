BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Get-IntuneSecurityConfig' {
    BeforeAll {
        # Stub the progress function so Add-Setting's guard passes
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        # Mock Invoke-MgGraphRequest with realistic Intune data
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            switch -Wildcard ($Uri) {
                '*/deviceManagement/settings' {
                    return @{ secureByDefault = $true; deviceComplianceCheckinThresholdDays = 60 }
                }
                '*/deviceManagement/deviceEnrollmentConfigurations' {
                    return @{ value = @(
                        @{
                            '@odata.type' = '#microsoft.graph.deviceEnrollmentPlatformRestrictionsConfiguration'
                            iosRestriction = @{ personalDeviceEnrollmentBlocked = $true }
                            androidRestriction = @{ personalDeviceEnrollmentBlocked = $true }
                            windowsRestriction = @{ personalDeviceEnrollmentBlocked = $true }
                        }
                    )}
                }
                default {
                    return @{ value = @() }
                }
            }
        }

        # Run the collector by dot-sourcing it
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Intune/Get-IntuneSecurityConfig.ps1"
    }

    It 'Returns a non-empty settings list' {
        $settings.Count | Should -BeGreaterThan 0
    }

    It 'All settings have required properties' {
        foreach ($s in $settings) {
            $s.PSObject.Properties.Name | Should -Contain 'Category'
            $s.PSObject.Properties.Name | Should -Contain 'Setting'
            $s.PSObject.Properties.Name | Should -Contain 'Status'
            $s.PSObject.Properties.Name | Should -Contain 'CurrentValue'
            $s.PSObject.Properties.Name | Should -Contain 'RecommendedValue'
            $s.PSObject.Properties.Name | Should -Contain 'CheckId'
        }
    }

    It 'All Status values are valid' {
        $validStatuses = @('Pass', 'Fail', 'Warning', 'Review', 'Info', 'N/A')
        foreach ($s in $settings) {
            $s.Status | Should -BeIn $validStatuses `
                -Because "Setting '$($s.Setting)' has status '$($s.Status)'"
        }
    }

    It 'All non-empty CheckIds follow naming convention' {
        $withCheckId = $settings | Where-Object { $_.CheckId -and $_.CheckId.Trim() -ne '' }
        $withCheckId.Count | Should -BeGreaterThan 0
        foreach ($s in $withCheckId) {
            $s.CheckId | Should -Match '^[A-Z]+(-[A-Z0-9]+)+-\d{3}(\.\d+)?$' `
                -Because "CheckId '$($s.CheckId)' should follow convention"
        }
    }

    It 'All CheckIds use the INTUNE- prefix' {
        $withCheckId = $settings | Where-Object { $_.CheckId -and $_.CheckId.Trim() -ne '' }
        foreach ($s in $withCheckId) {
            $s.CheckId | Should -Match '^INTUNE-' `
                -Because "CheckId '$($s.CheckId)' should use INTUNE- prefix"
        }
    }

    It 'Passes when devices without a policy are marked not compliant, whatever the check-in threshold (#1426)' {
        $complianceCheck = $settings | Where-Object {
            $_.CheckId -like 'INTUNE-COMPLIANCE-001*' -and $_.Setting -eq 'Devices Without a Compliance Policy Marked Not Compliant'
        }
        $complianceCheck | Should -Not -BeNullOrEmpty
        $complianceCheck.Status | Should -Be 'Pass'
        $complianceCheck.CurrentValue | Should -Match 'Not compliant'
    }

    It 'Personal device enrollment check passes when blocked on all platforms' {
        $enrollCheck = $settings | Where-Object {
            $_.CheckId -like 'INTUNE-ENROLL-001*' -and $_.Setting -eq 'Personal Device Enrollment Blocked'
        }
        $enrollCheck | Should -Not -BeNullOrEmpty
        $enrollCheck.Status | Should -Be 'Pass'
    }

    It 'Returns exactly 5 checks' {
        $settings.Count | Should -Be 5
    }

    It 'Fails encryption, update ring and script execution checks when no policy exists (#1125)' {
        foreach ($name in 'Windows BitLocker Encryption Required', 'Windows Update Ring Assigned', 'PowerShell Execution Policy Restricted') {
            ($settings | Where-Object Setting -EQ $name).Status | Should -Be 'Fail' -Because $name
        }
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-IntuneSecurityConfig - Personal Devices Allowed' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            switch -Wildcard ($Uri) {
                '*/deviceManagement/settings' {
                    return @{ secureByDefault = $false; deviceComplianceCheckinThresholdDays = 30 }
                }
                '*/deviceManagement/deviceEnrollmentConfigurations' {
                    return @{ value = @(
                        @{
                            '@odata.type' = '#microsoft.graph.deviceEnrollmentPlatformRestrictionsConfiguration'
                            iosRestriction = @{ personalDeviceEnrollmentBlocked = $false }
                            androidRestriction = @{ personalDeviceEnrollmentBlocked = $true }
                            windowsRestriction = @{ personalDeviceEnrollmentBlocked = $true }
                        }
                    )}
                }
                default {
                    return @{ value = @() }
                }
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Intune/Get-IntuneSecurityConfig.ps1"
    }

    It 'Fails when devices without a policy are marked compliant, even with a 30 day check-in threshold (#1426)' {
        $complianceCheck = $settings | Where-Object {
            $_.CheckId -like 'INTUNE-COMPLIANCE-001*'
        }
        $complianceCheck | Should -Not -BeNullOrEmpty
        $complianceCheck.Status | Should -Be 'Fail'
    }

    It 'Personal device enrollment check fails when allowed on any platform' {
        $enrollCheck = $settings | Where-Object {
            $_.CheckId -like 'INTUNE-ENROLL-001*'
        }
        $enrollCheck | Should -Not -BeNullOrEmpty
        $enrollCheck.Status | Should -Be 'Fail'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-IntuneSecurityConfig - secureByDefault not returned (#1426)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*/deviceManagement/settings') { return @{ deviceComplianceCheckinThresholdDays = 30 } }
            return @{ value = @() }
        }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Intune/Get-IntuneSecurityConfig.ps1"
    }

    It 'Reports Unknown instead of judging the check-in threshold' {
        $compliance = @($settings | Where-Object { $_.CheckId -like 'INTUNE-COMPLIANCE-001*' })
        $compliance.Count | Should -Be 1
        $compliance[0].Status | Should -Be 'Unknown'
        $compliance[0].Setting | Should -Be 'Devices Without a Compliance Policy Marked Not Compliant'
    }

    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
}

Describe 'Get-IntuneSecurityConfig - Enrollment permission denied' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        Mock Invoke-MgGraphRequest { throw '403 Forbidden - Authorization_RequestDenied' }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Intune/Get-IntuneSecurityConfig.ps1"
    }

    It 'Reports Unknown and the service configuration permission for enrollment' {
        $enrollment = @($settings | Where-Object { $_.CheckId -like 'INTUNE-ENROLL-001*' })
        $enrollment.Count | Should -Be 1
        $enrollment[0].Status | Should -Be 'Unknown'
        $enrollment[0].PermissionRequired | Should -Match 'DeviceManagementServiceConfig\.Read\.All'
        $enrollment[0].PermissionRequired | Should -Not -Match 'DeviceManagementConfiguration\.Read\.All'
    }

    It 'Preserves the configuration permission guidance for compliance' {
        $compliance = $settings | Where-Object { $_.CheckId -like 'INTUNE-COMPLIANCE-001*' }
        $compliance.Status | Should -Be 'Unknown'
        $compliance.PermissionRequired | Should -Match 'DeviceManagementConfiguration\.Read\.All'
    }

    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
}

Describe 'Get-IntuneSecurityConfig - Windows encryption, update rings and script execution (#1125)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }

        function Invoke-IntuneCheck {
            param([ValidateSet('Good', 'Weak', 'Denied')][string]$Mode)
            $script:fxMode = $Mode
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                $good = $script:fxMode -eq 'Good'
                $assigned = @(@{ id = 'a1'; target = @{ '@odata.type' = '#microsoft.graph.allDevicesAssignmentTarget' } })
                if ($script:fxMode -eq 'Denied' -and $Uri -match 'deviceCompliancePolicies|deviceConfigurations|configurationPolicies') {
                    throw '403 Forbidden - Authorization_RequestDenied'
                }
                switch -Wildcard ($Uri) {
                    '*/deviceManagement/settings' { return @{ secureByDefault = $true; deviceComplianceCheckinThresholdDays = 14 } }
                    '*/deviceManagement/deviceCompliancePolicies*' {
                        return @{ value = @(
                            @{ '@odata.type' = '#microsoft.graph.windows10CompliancePolicy'; displayName = 'Windows baseline'; bitLockerEnabled = $good; assignments = $assigned }
                        ) }
                    }
                    '*/deviceManagement/deviceConfigurations*' {
                        return @{ value = @(
                            @{ '@odata.type' = '#microsoft.graph.windowsUpdateForBusinessConfiguration'; displayName = 'Broad ring'
                               qualityUpdatesDeferralPeriodInDays = $(if ($good) { 3 } else { 14 }); featureUpdatesDeferralPeriodInDays = 30
                               qualityUpdatesPaused = $false; assignments = $assigned }
                        ) }
                    }
                    '*/deviceManagement/configurationPolicies/p1/settings' {
                        $value = if ($good) { 'device_vendor_msft_policy_config_admx_powershellexecutionpolicy_enablescripts_executionpolicy_allsigned' } else { 'device_vendor_msft_policy_config_admx_powershellexecutionpolicy_enablescripts_executionpolicy_unrestricted' }
                        return @{ value = @(@{ settingInstance = @{
                            settingDefinitionId = 'device_vendor_msft_policy_config_admx_powershellexecutionpolicy_enablescripts'
                            choiceSettingValue  = @{ value = 'device_vendor_msft_policy_config_admx_powershellexecutionpolicy_enablescripts_1'
                                children = @(@{ choiceSettingValue = @{ value = $value } }) }
                        } }) }
                    }
                    '*/deviceManagement/configurationPolicies*' {
                        return @{ value = @(
                            @{ id = 'p1'; name = 'PowerShell hardening'; platforms = 'windows10'; technologies = 'mdm'; isAssigned = $true; templateReference = @{ templateFamily = 'none' } }
                        ) }
                    }
                    default { return @{ value = @() } }
                }
            }
            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            $null = . "$PSScriptRoot/../../src/M365-Assess/Intune/Get-IntuneSecurityConfig.ps1" 3>$null
            $script:lastGaps = $ctx.EvidenceGaps
            , $settings
        }

        $script:good = Invoke-IntuneCheck -Mode Good
        $script:weak = Invoke-IntuneCheck -Mode Weak
        $script:denied = Invoke-IntuneCheck -Mode Denied
    }

    It 'passes BitLocker when an assigned compliance policy requires it' {
        $check = $script:good | Where-Object Setting -EQ 'Windows BitLocker Encryption Required'
        $check.CheckId | Should -BeLike 'INTUNE-ENCRYPTION-001*'
        $check.Status | Should -Be 'Pass'
        $check.CurrentValue | Should -Match 'compliance: Windows baseline'
    }

    It 'fails BitLocker when no assigned policy requires it' {
        ($script:weak | Where-Object Setting -EQ 'Windows BitLocker Encryption Required').Status | Should -Be 'Fail'
    }

    It 'passes an assigned update ring with quality deferral of 7 days or less' {
        $check = $script:good | Where-Object Setting -EQ 'Windows Update Ring Assigned'
        $check.CheckId | Should -BeLike 'INTUNE-UPDATE-001*'
        $check.Status | Should -Be 'Pass'
    }

    It 'warns when the assigned ring defers quality updates longer than 7 days' {
        $check = $script:weak | Where-Object Setting -EQ 'Windows Update Ring Assigned'
        $check.Status | Should -Be 'Warning'
        $check.CurrentValue | Should -Match 'quality 14d'
    }

    It 'passes AllSigned and fails Unrestricted script execution' {
        $good = $script:good | Where-Object Setting -EQ 'PowerShell Execution Policy Restricted'
        $good.CheckId | Should -BeLike 'INTUNE-MOBILECODE-001*'
        $good.Status | Should -Be 'Pass'
        $good.CurrentValue | Should -Be 'PowerShell hardening: allsigned'
        ($script:weak | Where-Object Setting -EQ 'PowerShell Execution Policy Restricted').Status | Should -Be 'Fail'
    }

    It 'reports the three checks as Unknown when Intune policies cannot be read' {
        foreach ($name in 'Windows BitLocker Encryption Required', 'Windows Update Ring Assigned', 'PowerShell Execution Policy Restricted') {
            ($script:denied | Where-Object Setting -EQ $name).Status | Should -Be 'Unknown' -Because $name
        }
    }

    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
}
