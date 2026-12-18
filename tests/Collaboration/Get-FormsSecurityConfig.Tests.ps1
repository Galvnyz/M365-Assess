BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Get-FormsSecurityConfig' {
    BeforeAll {
        # Stub the progress function so Add-Setting's guard passes
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        # Stub Get-MgContext so the connection check passes
        function Get-MgContext {
            return @{
                TenantId = 'test-tenant-id'
                AuthType = 'Delegated'
                Account  = 'admin@contoso.com'
            }
        }

        # Mock Invoke-MgGraphRequest with secure Forms settings data
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            switch -Wildcard ($Uri) {
                '*/beta/admin/forms/settings' {
                    return @{
                        isExternalSendFormEnabled            = $false
                        isExternalShareCollaborationEnabled  = $false
                        isExternalShareResultEnabled         = $false
                        isInOrgFormsPhishingScanEnabled      = $true
                        isRecordIdentityByDefaultEnabled     = $true
                        isBingImageSearchEnabled             = $false
                    }
                }
                default {
                    return @{ value = @() }
                }
            }
        }

        # Run the collector by dot-sourcing it
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-FormsSecurityConfig.ps1"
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

    It 'All CheckIds use the FORMS- prefix' {
        $withCheckId = $settings | Where-Object { $_.CheckId -and $_.CheckId.Trim() -ne '' }
        foreach ($s in $withCheckId) {
            $s.CheckId | Should -Match '^FORMS-' `
                -Because "CheckId '$($s.CheckId)' should use FORMS- prefix"
        }
    }

    It 'External users cannot respond passes when disabled' {
        $check = $settings | Where-Object { $_.CheckId -like 'FORMS-CONFIG-001*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'External collaboration passes when disabled' {
        $check = $settings | Where-Object { $_.CheckId -like 'FORMS-CONFIG-002*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'External result viewing passes when disabled' {
        $check = $settings | Where-Object { $_.CheckId -like 'FORMS-CONFIG-003*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Phishing protection passes when enabled' {
        $check = $settings | Where-Object { $_.CheckId -like 'FORMS-CONFIG-004*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Record respondent identity passes when enabled' {
        $check = $settings | Where-Object { $_.CheckId -like 'FORMS-CONFIG-005*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Bing search passes when disabled' {
        $check = $settings | Where-Object { $_.CheckId -like 'FORMS-CONFIG-006*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Produces settings across multiple categories' {
        $categories = $settings | Select-Object -ExpandProperty Category -Unique
        $categories.Count | Should -BeGreaterOrEqual 2
    }

    # Exact set (#1053): a count floor still passed when checks vanished.
    It 'emits exactly the expected checks' {
        $expected = @(
            'FORMS-CONFIG-001'
            'FORMS-CONFIG-002'
            'FORMS-CONFIG-003'
            'FORMS-CONFIG-004'
            'FORMS-CONFIG-005'
            'FORMS-CONFIG-006'
        )
        $actual = @($settings | ForEach-Object { $_.CheckId -replace '\.\d+$', '' } | Where-Object { $_ } | Sort-Object -Unique)
        $actual | Should -Be $expected
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-FormsSecurityConfig - Insecure Settings Fail' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function Get-MgContext {
            return @{
                TenantId = 'test-tenant-id'
                AuthType = 'Delegated'
                Account  = 'admin@contoso.com'
            }
        }

        # Return insecure Forms settings
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            switch -Wildcard ($Uri) {
                '*/beta/admin/forms/settings' {
                    return @{
                        isExternalSendFormEnabled            = $true
                        isExternalShareCollaborationEnabled  = $true
                        isExternalShareResultEnabled         = $true
                        isInOrgFormsPhishingScanEnabled      = $false
                        isRecordIdentityByDefaultEnabled     = $false
                        isBingImageSearchEnabled             = $true
                    }
                }
                default { return @{ value = @() } }
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-FormsSecurityConfig.ps1"
    }

    It 'External users can respond fails when enabled' {
        $check = $settings | Where-Object { $_.CheckId -like 'FORMS-CONFIG-001*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'Phishing protection fails when disabled' {
        $check = $settings | Where-Object { $_.CheckId -like 'FORMS-CONFIG-004*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-FormsSecurityConfig - Sovereign Cloud API Gap (#941)' {
    # The /beta/admin/forms/settings endpoint returns BadRequest in GCC High
    # (live run 2026-06-12). Before the fix the collector emitted only a bare
    # Write-Warning and recorded no result, so the check vanished from the report.
    # #1248: it is a known cloud limitation, so all six checks are NotApplicable
    # and the API is not called.
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function global:Get-MgContext {
            return @{
                TenantId    = 'test-tenant-id'
                AuthType    = 'Delegated'
                Account     = 'admin@contoso.onmicrosoft.us'
                Environment = 'USGov'
            }
        }

        Mock Invoke-MgGraphRequest {
            throw 'Response status code does not indicate success: BadRequest (Bad Request).'
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-FormsSecurityConfig.ps1"
    }

    It 'reports all six Forms checks as NotApplicable (#1248)' {
        $forms = @($settings | Where-Object { $_.CheckId -like 'FORMS-CONFIG-*' })
        $forms.Count | Should -Be 6
        @($forms | Where-Object Status -NE 'NotApplicable') | Should -BeNullOrEmpty
    }

    It 'names the sovereign cloud in the message' {
        $formsCheck = $settings | Where-Object { $_.CheckId -like 'FORMS-CONFIG-001*' }
        $formsCheck.CurrentValue | Should -Match 'not available in the USGov cloud'
    }

    It 'does not call the API it knows is not served' {
        Should -Invoke Invoke-MgGraphRequest -Times 0 -Exactly -Scope Describe
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgContext -ErrorAction SilentlyContinue
    }
}

Describe 'Get-FormsSecurityConfig - Not Connected' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function Get-MgContext {
            return $null
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        $script:collectorOutput = . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-FormsSecurityConfig.ps1"
    }

    It 'Returns nothing when not connected' {
        @($script:collectorOutput).Count | Should -Be 0
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}
