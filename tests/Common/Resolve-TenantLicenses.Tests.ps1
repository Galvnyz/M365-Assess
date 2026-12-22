BeforeAll {
    . "$PSScriptRoot/../../src/M365-Assess/Common/Resolve-TenantLicenses.ps1"
}

Describe 'Resolve-TenantLicenses' {
    Context 'when tenant has licensed SKUs with provisioned plans' {
        BeforeAll {
            Mock Get-MgSubscribedSku {
                return @(
                    [PSCustomObject]@{
                        SkuPartNumber = 'SPE_E5'
                        ServicePlans  = @(
                            [PSCustomObject]@{ ServicePlanName = 'AAD_PREMIUM_P2'; ProvisioningStatus = 'Success' }
                            [PSCustomObject]@{ ServicePlanName = 'INTUNE_A'; ProvisioningStatus = 'Success' }
                            [PSCustomObject]@{ ServicePlanName = 'DISABLED_PLAN'; ProvisioningStatus = 'Disabled' }
                        )
                    }
                    [PSCustomObject]@{
                        SkuPartNumber = 'EMS'
                        ServicePlans  = @(
                            [PSCustomObject]@{ ServicePlanName = 'MFA_PREMIUM'; ProvisioningStatus = 'Success' }
                        )
                    }
                )
            }
            $script:result = Resolve-TenantLicenses
        }

        It 'should return a hashtable' {
            $result | Should -BeOfType [hashtable]
        }

        It 'should contain ActiveServicePlans key' {
            $result.ContainsKey('ActiveServicePlans') | Should -Be $true
        }

        It 'should contain SkuPartNumbers key' {
            $result.ContainsKey('SkuPartNumbers') | Should -Be $true
        }

        It 'should include plans with Success provisioning status' {
            $result.ActiveServicePlans.Contains('AAD_PREMIUM_P2') | Should -Be $true
            $result.ActiveServicePlans.Contains('INTUNE_A') | Should -Be $true
            $result.ActiveServicePlans.Contains('MFA_PREMIUM') | Should -Be $true
        }

        It 'should exclude plans with non-Success provisioning status' {
            $result.ActiveServicePlans.Contains('DISABLED_PLAN') | Should -Be $false
        }

        It 'should include SKU part numbers' {
            $result.SkuPartNumbers.Contains('SPE_E5') | Should -Be $true
            $result.SkuPartNumbers.Contains('EMS') | Should -Be $true
        }
    }

    Context 'when case-insensitive lookup is used' {
        BeforeAll {
            Mock Get-MgSubscribedSku {
                return @(
                    [PSCustomObject]@{
                        SkuPartNumber = 'SPE_E5'
                        ServicePlans  = @(
                            [PSCustomObject]@{ ServicePlanName = 'AAD_PREMIUM_P2'; ProvisioningStatus = 'Success' }
                        )
                    }
                )
            }
            $script:result = Resolve-TenantLicenses
        }

        It 'should find plan using mixed case lookup' {
            $result.ActiveServicePlans.Contains('aad_premium_p2') | Should -Be $true
        }

        It 'should find SKU using mixed case lookup' {
            $result.SkuPartNumbers.Contains('spe_e5') | Should -Be $true
        }
    }

    Context 'when some subscriptions have ended' {
        BeforeAll {
            Mock Get-MgSubscribedSku {
                foreach ($entry in @('A', 'Enabled', 'PLAN_1'), @('B', 'Warning', 'PLAN_1'), @('C', 'Suspended', 'PLAN_2'), @('D', 'LockedOut', 'PLAN_3'), @('E', $null, 'PLAN_4')) {
                    [PSCustomObject]@{ SkuPartNumber = $entry[0]; CapabilityStatus = $entry[1]; ServicePlans = @([PSCustomObject]@{ ServicePlanName = $entry[2]; ProvisioningStatus = 'Success' }) }
                }
            }
            $script:result = Resolve-TenantLicenses
        }

        It 'should count only subscriptions that still give access' {
            $result.ActiveServicePlans | Sort-Object | Should -Be 'PLAN_1', 'PLAN_4'
            $result.SkuPartNumbers | Sort-Object | Should -Be 'A', 'B', 'E'
        }

        It 'should record every product that supplies a plan' {
            $result.PlanSkus['PLAN_1'] | Should -Be 'A', 'B'
            $result.PlanSkus.ContainsKey('PLAN_2') | Should -BeFalse
            $result.Resolved | Should -BeTrue
        }
    }

    Context 'when Get-MgSubscribedSku throws an exception' {
        BeforeAll {
            Mock Get-MgSubscribedSku { throw 'Graph connection error' }
            $script:result = Resolve-TenantLicenses
        }

        It 'should not throw -- returns empty result instead' {
            # The function should have returned without throwing
            $result | Should -Not -BeNullOrEmpty
        }

        It 'should say that the licenses were not read' {
            $result.Resolved | Should -BeFalse
        }

        It 'should return hashtable with ActiveServicePlans key' {
            $result.ContainsKey('ActiveServicePlans') | Should -Be $true
        }

        It 'should return empty ActiveServicePlans HashSet on exception' {
            $result.ActiveServicePlans.Count | Should -Be 0
        }

        It 'should return empty SkuPartNumbers HashSet on exception' {
            $result.SkuPartNumbers.Count | Should -Be 0
        }
    }

    Context 'when tenant has no licensed SKUs' {
        BeforeAll {
            Mock Get-MgSubscribedSku { return @() }
            $script:result = Resolve-TenantLicenses
        }

        It 'should return hashtable' {
            $result | Should -BeOfType [hashtable]
        }

        It 'should return empty ActiveServicePlans' {
            $result.ActiveServicePlans.Count | Should -Be 0
        }

        It 'should return empty SkuPartNumbers' {
            $result.SkuPartNumbers.Count | Should -Be 0
        }
    }
}
