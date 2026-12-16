Describe 'EntraCopilotChecks (#1139)' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        Mock Import-Module { }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/Invoke-SafeGraphRequest.ps1"

        # Licensed: an enterprise Copilot SKU plus a business SKU, both detected by service plan.
        # Unlicensed: only an E3-style SKU. Denied: subscribedSkus returns 403.
        function Invoke-CopilotLicenseCheck {
            param([ValidateSet('Licensed', 'Unlicensed', 'Denied')][string]$Scenario)
            $script:fxScenario = $Scenario

            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($script:fxScenario -eq 'Denied') {
                    throw 'Response status code does not indicate success: Forbidden (Forbidden).'
                }
                $e3 = @{ skuPartNumber = 'SPE_E3'; capabilityStatus = 'Enabled'; consumedUnits = 40
                         prepaidUnits = @{ enabled = 50 }
                         servicePlans = @(@{ servicePlanId = '57ff2da0-773e-42df-b2af-ffb7a2317929'; servicePlanName = 'TEAMS1' }) }
                $skus = @($e3)
                if ($script:fxScenario -eq 'Licensed') {
                    $skus += @{ skuPartNumber = 'Microsoft_365_Copilot'; capabilityStatus = 'Enabled'; consumedUnits = 8
                                prepaidUnits = @{ enabled = 10 }
                                servicePlans = @(@{ servicePlanId = 'a62f8878-de10-42f3-b68f-6149a25ceb97'; servicePlanName = 'M365_COPILOT_APPS' }) }
                    $skus += @{ skuPartNumber = 'Microsoft_365_Copilot_Business'; capabilityStatus = 'Warning'; consumedUnits = 2
                                prepaidUnits = @{ enabled = 5 }
                                servicePlans = @(@{ servicePlanId = '3f30311c-6b1e-48a4-ab79-725b469da960'; servicePlanName = 'M365_COPILOT_BUSINESS_CHAT' }) }
                }
                return @{ value = $skus }
            }

            $ctx            = Initialize-SecurityConfig
            $settings       = $ctx.Settings
            $checkIdCounter = $ctx.CheckIdCounter
            $null = . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraCopilotChecks.ps1" 3>$null
            $script:lastGaps = $ctx.EvidenceGaps
            , $settings
        }

        $script:licensed   = Invoke-CopilotLicenseCheck -Scenario Licensed
        $script:unlicensed = Invoke-CopilotLicenseCheck -Scenario Unlicensed
        $script:denied     = Invoke-CopilotLicenseCheck -Scenario Denied
        $script:deniedGaps = $script:lastGaps
    }

    It 'counts seats across every SKU that carries a Copilot service plan' {
        $check = $script:licensed | Where-Object Setting -EQ 'Microsoft 365 Copilot Licences'
        $check.CheckId | Should -BeLike 'COPILOT-LICENSE-001*'
        $check.Status | Should -Be 'Info'
        $check.CurrentValue | Should -Match '^10 of 15 Copilot seats assigned'
        $check.CurrentValue | Should -Match 'Microsoft_365_Copilot \(Enabled\)'
        $check.CurrentValue | Should -Match 'Microsoft_365_Copilot_Business \(Warning\)'
        $check.CurrentValue | Should -Not -Match 'SPE_E3'
    }

    It 'reports no Copilot licences when no SKU carries a Copilot plan' {
        $check = $script:unlicensed | Where-Object Setting -EQ 'Microsoft 365 Copilot Licences'
        $check.Status | Should -Be 'Info'
        $check.CurrentValue | Should -Be 'No Microsoft 365 Copilot licences'
    }

    It 'registers an evidence gap when subscribed SKUs cannot be read' {
        @($script:deniedGaps['COPILOT-LICENSE-001']).Count | Should -Be 1
        $script:deniedGaps['COPILOT-LICENSE-001'][0].PermissionRequired | Should -Be 'Organization.Read.All'
    }
}
