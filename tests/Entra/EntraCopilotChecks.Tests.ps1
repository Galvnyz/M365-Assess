Describe 'EntraCopilotChecks (#1139, #1141, #1142, #1143)' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        Mock Import-Module { }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/Invoke-SafeGraphRequest.ps1"

        # Licence: Licensed (enterprise + business Copilot SKUs), Unlicensed (E3 only), Denied (403).
        # Policy: map of setting ID to a value, 'e422' (group-scoped) or 'e403'.
        # Catalog: Mixed, MicrosoftOnly, Agent365 (licence 403) or Denied.
        function Invoke-CopilotCheck {
            param(
                [ValidateSet('Licensed', 'Unlicensed', 'Denied')][string]$Scenario = 'Licensed',
                [string]$AuthType = 'Delegated',
                [hashtable]$Policy = @{},
                [ValidateSet('Mixed', 'MicrosoftOnly', 'Agent365', 'Denied', 'BadRequest')][string]$Catalog = 'MicrosoftOnly',
                [string]$Environment = 'Global'
            )
            $script:fxScenario = $Scenario
            $script:fxPolicy = $Policy
            $script:fxCatalog = $Catalog
            $script:fxAuthType = $AuthType
            $script:fxEnvironment = $Environment

            # Local stub: the collector is dot-sourced below, so it resolves this one.
            function Get-MgContext { [CmdletBinding()] param() [PSCustomObject]@{ AuthType = $script:fxAuthType; Environment = $script:fxEnvironment } }
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*/subscribedSkus*') {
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
                if ($Uri -like '*/copilot/admin/policySettings/*') {
                    $id = ($Uri -split '/')[-1]
                    $v = $script:fxPolicy[$id]
                    if ($v -eq 'e422') { throw 'Response status code does not indicate success: 422 (Unprocessable Content). groupScopedSettingNotSupported' }
                    if ($v -eq 'e404') { throw 'Response status code does not indicate success: NotFound (Not Found). unsupportedSetting' }
                    if ($v -eq 'e403') { throw 'Response status code does not indicate success: Forbidden (Forbidden).' }
                    return @{ id = $id; value = $v; policyId = $null }
                }
                if ($Uri -like '*/copilot/admin/catalog/packages*') {
                    switch ($script:fxCatalog) {
                        'Agent365' { throw 'Forbidden: Customer must be a licensed for Agent 365 in order to use Agent 365 Graph APIs' }
                        'Denied'   { throw 'Response status code does not indicate success: Forbidden (Forbidden).' }
                        'BadRequest' { throw 'Response status code does not indicate success: BadRequest (Bad Request).' }
                    }
                    $pkgs = @(@{ displayName = 'Researcher'; type = 'microsoft'; publisher = 'Microsoft'; isBlocked = $false; availableTo = 'allowedForAll' })
                    if ($script:fxCatalog -eq 'Mixed') {
                        $pkgs += @{ displayName = 'HR Helper'; type = 'custom'; publisher = 'Contoso'; isBlocked = $false; availableTo = 'allowedForSome' }
                        $pkgs += @{ displayName = 'Vendor Bot'; type = 'external'; publisher = 'Fabrikam'; isBlocked = $false; availableTo = 'allowedForAll' }
                        $pkgs += @{ displayName = 'Blocked Bot'; type = 'external'; publisher = 'Litware'; isBlocked = $true; availableTo = 'allowedForNone' }
                    }
                    return @{ value = $pkgs }
                }
                throw "Unexpected URI $Uri"
            }

            $ctx            = Initialize-SecurityConfig
            $settings       = $ctx.Settings
            $checkIdCounter = $ctx.CheckIdCounter
            $null = . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraCopilotChecks.ps1" 3>$null
            $script:lastGaps = $ctx.EvidenceGaps
            , $settings
        }

        $goodPolicy = @{ 'microsoft.copilot.allowwebsearch' = '0'; 'microsoft.copilot.blockaccesstoopenfiles' = '1'; 'microsoft.copilot.harmfulcontentprotections' = '1' }
        $script:licensed   = Invoke-CopilotCheck -Scenario Licensed -Policy $goodPolicy -Catalog Mixed
        $script:unlicensed = Invoke-CopilotCheck -Scenario Unlicensed -Catalog MicrosoftOnly
        $script:denied     = Invoke-CopilotCheck -Scenario Denied -Catalog Denied
        $script:deniedGaps = $script:lastGaps
        $script:mixedPolicy = Invoke-CopilotCheck -Scenario Licensed -Catalog Agent365 -Policy @{
            'microsoft.copilot.allowwebsearch'            = $null
            'microsoft.copilot.blockaccesstoopenfiles'    = 'e422'
            'microsoft.copilot.harmfulcontentprotections' = '0'
        }
        $script:appOnly     = Invoke-CopilotCheck -Scenario Licensed -AuthType AppOnly -Catalog MicrosoftOnly
        $script:appOnlyGaps = $script:lastGaps
        $script:policyDenied = Invoke-CopilotCheck -Scenario Licensed -Policy @{ 'microsoft.copilot.allowwebsearch' = 'e403'; 'microsoft.copilot.harmfulcontentprotections' = 'e404' }
        $script:policyDeniedGaps = $script:lastGaps
        $script:gccHigh     = Invoke-CopilotCheck -Scenario Unlicensed -Catalog BadRequest -Environment USGov
        $script:gccHighGaps = $script:lastGaps
        $script:commercialBad = Invoke-CopilotCheck -Scenario Unlicensed -Catalog BadRequest -Environment Global
    }

    Context 'Licence inventory' {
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

    Context 'Copilot policy settings (#1141)' {
        It 'passes each setting at its recommended tenant value' {
            ($script:licensed | Where-Object Setting -EQ 'Copilot Web Search (Web Grounding)').Status | Should -Be 'Pass'
            ($script:licensed | Where-Object Setting -EQ 'Copilot Access to Open Files').Status | Should -Be 'Pass'
            ($script:licensed | Where-Object Setting -EQ 'Copilot Harmful Content Protections').Status | Should -Be 'Pass'
        }

        It 'warns when web search is not configured, because unset means on' {
            $row = $script:mixedPolicy | Where-Object Setting -EQ 'Copilot Web Search (Web Grounding)'
            $row.Status | Should -Be 'Warning'
            $row.CurrentValue | Should -Match 'Not configured'
        }

        It 'reports a group-scoped setting as Review, not as unset' {
            $row = $script:mixedPolicy | Where-Object Setting -EQ 'Copilot Access to Open Files'
            $row.Status | Should -Be 'Review'
            $row.CurrentValue | Should -Match 'group-scoped'
        }

        It 'fails when harmful content protections are off' {
            ($script:mixedPolicy | Where-Object Setting -EQ 'Copilot Harmful Content Protections').Status | Should -Be 'Fail'
        }

        It 'reports NotLicensed without Copilot seats' {
            foreach ($name in 'Copilot Web Search (Web Grounding)', 'Copilot Access to Open Files', 'Copilot Harmful Content Protections') {
                ($script:unlicensed | Where-Object Setting -EQ $name).Status | Should -Be 'NotLicensed'
            }
        }

        It 'registers a delegated-permission gap on app-only runs and never passes' {
            foreach ($id in 'COPILOT-WEBSEARCH-001', 'COPILOT-OPENFILES-001', 'COPILOT-HARMFUL-001') {
                @($script:appOnlyGaps[$id]).Count | Should -Be 1
                $script:appOnlyGaps[$id][0].PermissionRequired | Should -Match 'delegated'
            }
            @($script:appOnly | Where-Object { $_.CheckId -like 'COPILOT-WEBSEARCH-001*' -and $_.Status -eq 'Pass' }).Count | Should -Be 0
        }

        It 'registers an evidence gap when a setting read is denied' {
            @($script:policyDeniedGaps['COPILOT-WEBSEARCH-001']).Count | Should -Be 1
        }

        It 'explains a setting ID the API does not support yet' {
            $script:policyDeniedGaps['COPILOT-HARMFUL-001'][0].Reason | Should -Match 'does not support'
        }
    }

    Context 'Agent inventory (#1142) and agent controls (#1143)' {
        It 'lists unblocked custom and third-party agents for review' {
            $row = $script:licensed | Where-Object Setting -EQ 'Copilot Agent Inventory'
            $row.Status | Should -Be 'Review'
            $row.CurrentValue | Should -Match 'HR Helper \(Contoso\)'
            $row.CurrentValue | Should -Match 'Vendor Bot \(Fabrikam\)'
            $row.CurrentValue | Should -Not -Match 'Blocked Bot'
            $row.CurrentValue | Should -Match '2 unblocked non-Microsoft'
        }

        It 'passes when only Microsoft agents are available' {
            ($script:unlicensed | Where-Object Setting -EQ 'Copilot Agent Inventory').Status | Should -Be 'Pass'
        }

        It 'reports NotLicensed when the catalog needs an Agent 365 licence' {
            ($script:mixedPolicy | Where-Object Setting -EQ 'Copilot Agent Inventory').Status | Should -Be 'NotLicensed'
        }

        It 'reports NotApplicable when GCC High / DoD answer 400 for the catalog (#1244)' {
            $row = $script:gccHigh | Where-Object Setting -EQ 'Copilot Agent Inventory'
            $row.Status | Should -Be 'NotApplicable'
            $row.CurrentValue | Should -Match 'not available in the USGov cloud'
            $script:gccHighGaps.ContainsKey('COPILOT-AGENTS-001') | Should -BeFalse
        }

        It 'keeps an evidence gap for a 400 in the commercial cloud' {
            ($script:commercialBad | Where-Object Setting -EQ 'Copilot Agent Inventory').Status | Should -Not -Be 'NotApplicable'
        }

        It 'registers an evidence gap when the catalog read is denied' {
            @($script:deniedGaps['COPILOT-AGENTS-001']).Count | Should -Be 1
        }

        It 'always reports agent publishing and sharing controls for manual review' {
            foreach ($run in $script:licensed, $script:unlicensed, $script:denied) {
                ($run | Where-Object Setting -EQ 'Copilot Agent Publishing and Sharing Controls').Status | Should -Be 'Review'
            }
        }
    }
}
