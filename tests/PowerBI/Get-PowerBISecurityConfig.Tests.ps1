BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Get-PowerBISecurityConfig' {
    BeforeAll {
        # Stub progress function so Add-Setting's guard passes
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        # Stub Import-Module to prevent actual module loading
        Mock Import-Module { }

        # Stub Power BI commands so connection check and mocking works
        function Connect-PowerBIServiceAccount { }
        function Get-PowerBIAccessToken { return @{ 'Authorization' = 'Bearer test-token' } }
        function Invoke-PowerBIRestMethod { param($Url, $Method) }

        # Mock Invoke-RestMethod for the Fabric tenant settings call (#1238):
        # { value: [ { settingName, enabled, ... } ] }
        Mock Invoke-RestMethod {
            return (@{
                value = @(
                    @{ settingName = 'AllowExternalDataSharingSwitch'; enabled = $false; title = 'External sharing' }
                    @{ settingName = 'AllowGuestUserToAccessSharedContent'; enabled = $false; title = 'Guest access to content' }
                    @{ settingName = 'AllowGuestLookup'; enabled = $false; title = 'Guest user access' }
                    @{ settingName = 'ElevatedGuestsTenant'; enabled = $false; title = 'External invitations' }
                    @{ settingName = 'PublishToWeb'; enabled = $false; title = 'Publish to web' }
                    @{ settingName = 'RScriptVisual'; enabled = $false; title = 'R and Python visuals' }
                    @{ settingName = 'EimInformationProtectionEdit'; enabled = $true; title = 'Sensitivity labels' }
                    @{ settingName = 'ShareLinkToEntireOrg'; enabled = $false; title = 'Shareable links' }
                    @{ settingName = 'BlockResourceKeyAuthentication'; enabled = $true; title = 'Block ResourceKey Auth' }
                    @{ settingName = 'ServicePrincipalAccess'; enabled = $false; title = 'Service Principal API access' }
                    @{ settingName = 'AllowServicePrincipalsCreateAndUseProfiles'; enabled = $false; title = 'Service Principal profiles' }
                    @{ settingName = 'ServicePrincipalCreateWorkspace'; enabled = $true; title = 'Service principals can create workspaces, connections, and deployment pipelines'
                       enabledSecurityGroups = @(@{ graphId = 'g1'; name = 'Fabric Automation' }) }
                )
            } | ConvertTo-Json -Depth 5 | ConvertFrom-Json)
        }

        # Run the collector by dot-sourcing it
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/PowerBI/Get-PowerBISecurityConfig.ps1"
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
        $validStatuses = @('Pass', 'Fail', 'Warning', 'Review', 'Info', 'N/A', 'Unknown')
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

    # Exact set (#1053): a count floor still passed when checks vanished.
    It 'emits exactly the expected checks' {
        $expected = @(
            'POWERBI-AUTH-001'
            'POWERBI-AUTH-002'
            'POWERBI-AUTH-003'
            'POWERBI-GUEST-001'
            'POWERBI-GUEST-002'
            'POWERBI-GUEST-003'
            'POWERBI-INFOPROT-001'
            'POWERBI-SERVICEPRINCIPAL-001'
            'POWERBI-SHARING-001'
            'POWERBI-SHARING-002'
            'POWERBI-SHARING-003'
            'POWERBI-SHARING-004'
        )
        $actual = @($settings | ForEach-Object { $_.CheckId -replace '\.\d+$', '' } | Where-Object { $_ } | Sort-Object -Unique)
        $actual | Should -Be $expected
    }

    It 'Guest access restriction check produces correct status' {
        $guestCheck = $settings | Where-Object {
            $_.CheckId -like 'POWERBI-GUEST-001*' -and $_.Setting -eq 'Guest User Access Restricted'
        }
        $guestCheck | Should -Not -BeNullOrEmpty
        $guestCheck.Status | Should -Be 'Pass'
    }

    It 'Publish to web restriction check produces correct status' {
        $publishCheck = $settings | Where-Object {
            $_.CheckId -like 'POWERBI-SHARING-001*' -and $_.Setting -eq 'Publish to Web Restricted'
        }
        $publishCheck | Should -Not -BeNullOrEmpty
        $publishCheck.Status | Should -Be 'Pass'
    }

    It 'Service principal access restriction check produces correct status' {
        $spCheck = $settings | Where-Object {
            $_.CheckId -like 'POWERBI-AUTH-002*' -and $_.Setting -eq 'Service Principal API Access Restricted'
        }
        $spCheck | Should -Not -BeNullOrEmpty
        $spCheck.Status | Should -Be 'Pass'
    }

    It 'Service principal workspace creation passes when limited to a security group (#1124)' {
        $check = $settings | Where-Object { $_.CheckId -like 'POWERBI-SERVICEPRINCIPAL-001*' }
        $check.Status | Should -Be 'Pass'
        $check.CurrentValue | Should -Be 'Enabled for 1 security group(s): Fabric Automation'
    }

    It 'Block ResourceKey authentication check produces correct status' {
        $resKeyCheck = $settings | Where-Object {
            $_.CheckId -like 'POWERBI-AUTH-001*' -and $_.Setting -eq 'Block ResourceKey Authentication'
        }
        $resKeyCheck | Should -Not -BeNullOrEmpty
        $resKeyCheck.Status | Should -Be 'Pass'
    }

    It 'Sensitivity labels enabled check produces correct status' {
        $labelsCheck = $settings | Where-Object {
            $_.CheckId -like 'POWERBI-INFOPROT-001*' -and $_.Setting -eq 'Sensitivity Labels Enabled'
        }
        $labelsCheck | Should -Not -BeNullOrEmpty
        $labelsCheck.Status | Should -Be 'Pass'
    }

    It 'calls the Fabric admin tenantsettings endpoint (#1238)' {
        Should -Invoke Invoke-RestMethod -Scope Describe -ParameterFilter { $Uri -eq 'https://api.fabric.microsoft.com/v1/admin/tenantsettings' }
    }

    It 'uses the Fabric settingName for each check (#1238)' {
        foreach ($id in 'POWERBI-SHARING-001', 'POWERBI-SHARING-002', 'POWERBI-INFOPROT-001', 'POWERBI-SHARING-004', 'POWERBI-AUTH-003') {
            ($settings | Where-Object { $_.CheckId -like "$id*" }).Status | Should -Be 'Pass' -Because "$id should read its Fabric setting"
        }
    }

    It 'R and Python visuals disabled check produces correct status' {
        $rCheck = $settings | Where-Object {
            $_.CheckId -like 'POWERBI-SHARING-002*' -and $_.Setting -eq 'R and Python Visuals Disabled'
        }
        $rCheck | Should -Not -BeNullOrEmpty
        $rCheck.Status | Should -Be 'Pass'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-PowerBISecurityConfig - Edge Cases' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        Mock Import-Module { }

        function Connect-PowerBIServiceAccount { }
        function Get-PowerBIAccessToken { return @{ 'Authorization' = 'Bearer test-token' } }
        function Invoke-PowerBIRestMethod { param($Url, $Method) }
    }

    Context 'when tenant settings API returns empty response' {
        BeforeAll {
            Mock Invoke-RestMethod {
                return (@{ value = @() } | ConvertTo-Json -Depth 5 | ConvertFrom-Json)
            }

            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            . "$PSScriptRoot/../../src/M365-Assess/PowerBI/Get-PowerBISecurityConfig.ps1"
        }

        It 'should not throw and returns settings' {
            $settings | Should -Not -BeNullOrEmpty
        }

        It 'all checks should have Review status when settings are missing' {
            foreach ($s in $settings) {
                $s.Status | Should -Be 'Review' `
                    -Because "Setting '$($s.Setting)' should be Review when tenant setting is not found"
            }
        }
    }

    Context 'when all settings are insecure' {
        BeforeAll {
            Mock Invoke-RestMethod {
                return (@{
                    value = @(
                        @{ settingName = 'AllowExternalDataSharingSwitch'; enabled = $true; title = 'External sharing' }
                        @{ settingName = 'AllowGuestUserToAccessSharedContent'; enabled = $true; title = 'Guest access to content' }
                        @{ settingName = 'AllowGuestLookup'; enabled = $true; title = 'Guest user access' }
                        @{ settingName = 'ElevatedGuestsTenant'; enabled = $true; title = 'External invitations' }
                        @{ settingName = 'PublishToWeb'; enabled = $true; title = 'Publish to web' }
                        @{ settingName = 'RScriptVisual'; enabled = $true; title = 'R and Python visuals' }
                        @{ settingName = 'EimInformationProtectionEdit'; enabled = $false; title = 'Sensitivity labels' }
                        @{ settingName = 'ShareLinkToEntireOrg'; enabled = $true; title = 'Shareable links' }
                        @{ settingName = 'BlockResourceKeyAuthentication'; enabled = $false; title = 'Block ResourceKey Auth' }
                        @{ settingName = 'ServicePrincipalAccess'; enabled = $true; title = 'Service Principal API access' }
                        @{ settingName = 'AllowServicePrincipalsCreateAndUseProfiles'; enabled = $true; title = 'Service Principal profiles' }
                        @{ settingName = 'ServicePrincipalCreateWorkspace'; enabled = $true; title = 'Service principals can create workspaces' }
                    )
                } | ConvertTo-Json -Depth 5 | ConvertFrom-Json)
            }

            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            . "$PSScriptRoot/../../src/M365-Assess/PowerBI/Get-PowerBISecurityConfig.ps1"
        }

        It 'all checks should have Fail status when settings are insecure' {
            foreach ($s in $settings) {
                $s.Status | Should -Be 'Fail' `
                    -Because "Setting '$($s.Setting)' should be Fail when configured insecurely"
            }
        }
    }

    Context 'when Power BI connection is not established' {
        BeforeAll {
            # Remove locally-scoped functions from outer BeforeAll so global overrides take effect
            Remove-Item -Path Function:\Get-PowerBIAccessToken -ErrorAction SilentlyContinue
            Remove-Item -Path Function:\Invoke-RestMethod -ErrorAction SilentlyContinue
            function global:Update-CheckProgress { param($CheckId, $Status) }
            function global:Import-Module { }
            function global:Get-PowerBIAccessToken { throw 'Not connected to Power BI service. Run Connect-PowerBIServiceAccount first.' }
            function global:Invoke-PowerBIRestMethod { }

            $errorOutput = $null
            try {
                . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
                . $PSScriptRoot/../../src/M365-Assess/PowerBI/Get-PowerBISecurityConfig.ps1
            }
            catch {
                $errorOutput = $_.Exception.Message
            }
        }

        It 'should fail with connection error' {
            $errorOutput | Should -Not -BeNullOrEmpty
            $errorOutput | Should -Match 'connection check failed|Not connected'
        }

        AfterAll {
            Remove-Item -Path Function:\Update-CheckProgress -ErrorAction SilentlyContinue
            Remove-Item -Path Function:\Import-Module -ErrorAction SilentlyContinue
            Remove-Item -Path Function:\Get-PowerBIAccessToken -ErrorAction SilentlyContinue
            Remove-Item -Path Function:\Invoke-RestMethod -ErrorAction SilentlyContinue
        }
    }

    Context 'when tenant settings API returns 403 Forbidden' {
        BeforeAll {
            # Remove locally-scoped functions from outer BeforeAll so global overrides take effect
            Remove-Item -Path Function:\Get-PowerBIAccessToken -ErrorAction SilentlyContinue
            Remove-Item -Path Function:\Invoke-RestMethod -ErrorAction SilentlyContinue
            function global:Update-CheckProgress { param($CheckId, $Status) }
            function global:Import-Module { }
            function global:Get-PowerBIAccessToken { return @{ 'Authorization' = 'Bearer test' } }
            function global:Invoke-RestMethod { throw '403 Forbidden' }

            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            . $PSScriptRoot/../../src/M365-Assess/PowerBI/Get-PowerBISecurityConfig.ps1
        }

        It 'reports every check as Unknown (evidence gap), not Review or Warning (#1238)' {
            $settings | Should -Not -BeNullOrEmpty
            @($settings | Where-Object { $_.Status -ne 'Unknown' }) | Should -BeNullOrEmpty
            @($settings | Where-Object { -not $_.CheckId }) | Should -BeNullOrEmpty
        }

        It 'names the access problem in Limitations' {
            $settings[0].Limitations | Should -Match 'Access denied'
            $settings[0].Limitations | Should -Match 'read-only admin APIs' -Because 'an app registration cannot hold the admin role'
        }

        AfterAll {
            Remove-Item -Path Function:\Update-CheckProgress -ErrorAction SilentlyContinue
            Remove-Item -Path Function:\Import-Module -ErrorAction SilentlyContinue
            Remove-Item -Path Function:\Get-PowerBIAccessToken -ErrorAction SilentlyContinue
            Remove-Item -Path Function:\Invoke-RestMethod -ErrorAction SilentlyContinue
        }
    }

    Context 'when tenant settings API returns 404 Not Found' {
        BeforeAll {
            # Remove locally-scoped functions from outer BeforeAll so global overrides take effect
            Remove-Item -Path Function:\Get-PowerBIAccessToken -ErrorAction SilentlyContinue
            Remove-Item -Path Function:\Invoke-RestMethod -ErrorAction SilentlyContinue
            function global:Update-CheckProgress { param($CheckId, $Status) }
            function global:Import-Module { }
            function global:Get-PowerBIAccessToken { return @{ 'Authorization' = 'Bearer test' } }
            function global:Invoke-RestMethod { throw '404 Not Found' }

            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            . $PSScriptRoot/../../src/M365-Assess/PowerBI/Get-PowerBISecurityConfig.ps1
        }

        It 'reports every check as Unknown (evidence gap) on 404 (#1238)' {
            $settings | Should -Not -BeNullOrEmpty
            @($settings | Where-Object { $_.Status -ne 'Unknown' }) | Should -BeNullOrEmpty
        }

        It 'does not blame the admin role for a 404' {
            $settings[0].Limitations | Should -Match 'Could not read Fabric tenant settings'
        }

        AfterAll {
            Remove-Item -Path Function:\Update-CheckProgress -ErrorAction SilentlyContinue
            Remove-Item -Path Function:\Import-Module -ErrorAction SilentlyContinue
            Remove-Item -Path Function:\Get-PowerBIAccessToken -ErrorAction SilentlyContinue
            Remove-Item -Path Function:\Invoke-RestMethod -ErrorAction SilentlyContinue
        }
    }

    Context 'when Power BI API is unavailable (generic error)' {
        BeforeAll {
            Remove-Item -Path Function:\Get-PowerBIAccessToken -ErrorAction SilentlyContinue
            Remove-Item -Path Function:\Invoke-RestMethod -ErrorAction SilentlyContinue
            function global:Update-CheckProgress { param($CheckId, $Status) }
            function global:Import-Module { }
            function global:Get-PowerBIAccessToken { return @{ 'Authorization' = 'Bearer test' } }
            function global:Invoke-RestMethod { throw 'API unavailable' }

            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            . $PSScriptRoot/../../src/M365-Assess/PowerBI/Get-PowerBISecurityConfig.ps1
            $script:failResult = @($settings)
        }

        It 'returns at least one setting instead of empty result' {
            $script:failResult.Count | Should -BeGreaterThan 0
        }
        It 'returns only Unknown rows when the API is unavailable' {
            @($script:failResult | Where-Object { $_.Status -ne 'Unknown' }) | Should -BeNullOrEmpty
        }

        AfterAll {
            Remove-Item -Path Function:\Update-CheckProgress -ErrorAction SilentlyContinue
            Remove-Item -Path Function:\Import-Module -ErrorAction SilentlyContinue
            Remove-Item -Path Function:\Get-PowerBIAccessToken -ErrorAction SilentlyContinue
            Remove-Item -Path Function:\Invoke-RestMethod -ErrorAction SilentlyContinue
        }
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-PowerBISecurityConfig - Fabric paging and clouds (#1238)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        Mock Import-Module { }
        function Get-PowerBIAccessToken { return @{ 'Authorization' = 'Bearer test-token' } }
    }

    Context 'when the settings come back on two pages' {
        BeforeAll {
            Mock Invoke-RestMethod -ParameterFilter { $Uri -notlike '*continuationToken*' } {
                [PSCustomObject]@{ value = @([PSCustomObject]@{ settingName = 'AllowGuestLookup'; enabled = $false }); continuationToken = 'tok/2' }
            }
            Mock Invoke-RestMethod -ParameterFilter { $Uri -like '*continuationToken=tok%2F2' } {
                [PSCustomObject]@{ value = @([PSCustomObject]@{ settingName = 'PublishToWeb'; enabled = $true }) }
            }
            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            . "$PSScriptRoot/../../src/M365-Assess/PowerBI/Get-PowerBISecurityConfig.ps1"
        }

        It 'reads settings from both pages' {
            ($settings | Where-Object { $_.CheckId -like 'POWERBI-GUEST-001*' }).Status | Should -Be 'Pass'
            ($settings | Where-Object { $_.CheckId -like 'POWERBI-SHARING-001*' }).Status | Should -Be 'Fail'
        }
    }

    Context 'on a government cloud without a confirmed Fabric host' {
        BeforeAll {
            Mock Invoke-RestMethod { throw 'should not be called' }
            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            . "$PSScriptRoot/../../src/M365-Assess/PowerBI/Get-PowerBISecurityConfig.ps1" -M365Environment gcc
        }

        It 'does not call a guessed host' {
            Should -Invoke Invoke-RestMethod -Times 0 -Exactly -Scope Context
        }

        It 'reports Unknown with the reason' {
            @($settings | Where-Object { $_.Status -ne 'Unknown' }) | Should -BeNullOrEmpty
            $settings[0].Limitations | Should -Match "'gcc' cloud is not confirmed"
        }
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}
