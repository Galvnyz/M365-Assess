BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Get-CASecurityConfig' {
    BeforeAll {
        # Stub the progress function so Add-Setting's guard passes
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        # Stub Get-MgContext so the connection check passes
        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

        # Default mock for all Graph API calls
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            # Security Defaults disabled (CA policies are active)
            if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') {
                return @{ isEnabled = $false }
            }
            # Return CA policies that cover all 12 checks
            return @{ value = @(
                # Policy 1: MFA for admin roles (check 1) + sign-in frequency (check 4)
                @{
                    id = 'ca-1'
                    displayName = 'MFA for Admins'
                    state = 'enabled'
                    conditions = @{
                        users = @{
                            includeUsers = @()
                            includeRoles = @('62e90394-69f5-4237-9190-012177145e10')
                        }
                        clientAppTypes = @('browser', 'mobileAppsAndDesktopClients')
                    }
                    grantControls = @{
                        builtInControls = @('mfa')
                    }
                    sessionControls = @{
                        signInFrequency = @{ isEnabled = $true; value = 4; type = 'hours' }
                        persistentBrowser = @{ mode = 'never' }
                    }
                }
                # Policy 2: MFA for all users (check 2)
                @{
                    id = 'ca-2'
                    displayName = 'MFA for All Users'
                    state = 'enabled'
                    conditions = @{
                        users = @{
                            includeUsers = @('All')
                        }
                        applications = @{ includeApplications = @('All') }
                        clientAppTypes = @('browser', 'mobileAppsAndDesktopClients')
                    }
                    grantControls = @{
                        builtInControls = @('mfa')
                    }
                    sessionControls = @{}
                }
                # Policy 3: Block legacy auth (check 3)
                @{
                    id = 'ca-3'
                    displayName = 'Block Legacy Auth'
                    state = 'enabled'
                    conditions = @{
                        users = @{ includeUsers = @('All') }
                        applications = @{ includeApplications = @('All') }
                        clientAppTypes = @('exchangeActiveSync', 'other')
                    }
                    grantControls = @{
                        builtInControls = @('block')
                    }
                    sessionControls = @{}
                }
                # Policy 4: Phishing-resistant MFA for admins (check 5)
                @{
                    id = 'ca-4'
                    displayName = 'Phish-Resistant MFA'
                    state = 'enabled'
                    conditions = @{
                        users = @{
                            includeRoles = @('62e90394-69f5-4237-9190-012177145e10')
                        }
                    }
                    grantControls = @{
                        authenticationStrength = @{ id = 'phishing-resistant' }
                    }
                    sessionControls = @{}
                }
                # Policy 5: User risk policy (check 6)
                @{
                    id = 'ca-5'
                    displayName = 'User Risk Policy'
                    state = 'enabled'
                    conditions = @{
                        users = @{ includeUsers = @('All') }
                        userRiskLevels = @('high')
                    }
                    grantControls = @{
                        builtInControls = @('mfa')
                    }
                    sessionControls = @{}
                }
                # Policy 6: Sign-in risk policy (checks 7 + 8)
                @{
                    id = 'ca-6'
                    displayName = 'Sign-in Risk Policy'
                    state = 'enabled'
                    conditions = @{
                        users = @{ includeUsers = @('All') }
                        signInRiskLevels = @('medium', 'high')
                    }
                    grantControls = @{
                        builtInControls = @('mfa')
                    }
                    sessionControls = @{}
                }
                # Policy 7: Compliant device required (check 9)
                @{
                    id = 'ca-7'
                    displayName = 'Require Compliant Device'
                    state = 'enabled'
                    conditions = @{
                        users = @{ includeUsers = @('All') }
                    }
                    grantControls = @{
                        builtInControls = @('compliantDevice')
                    }
                    sessionControls = @{}
                }
                # Policy 8: Managed device for security info registration (check 10)
                @{
                    id = 'ca-8'
                    displayName = 'Managed Device for Security Info'
                    state = 'enabled'
                    conditions = @{
                        users = @{ includeUsers = @('All') }
                        applications = @{
                            includeUserActions = @('urn:user:registersecurityinfo')
                        }
                    }
                    grantControls = @{
                        builtInControls = @('compliantDevice')
                    }
                    sessionControls = @{}
                }
                # Policy 9: Sign-in frequency for Intune enrollment (check 11)
                @{
                    id = 'ca-9'
                    displayName = 'Intune Enrollment Frequency'
                    state = 'enabled'
                    conditions = @{
                        users = @{ includeUsers = @('All') }
                        applications = @{
                            includeApplications = @('d4ebce55-015a-49b5-a083-c84d1797ae8c')
                        }
                    }
                    grantControls = @{}
                    sessionControls = @{
                        signInFrequency = @{ isEnabled = $true; type = $null; value = $null; frequencyInterval = 'everyTime' }
                    }
                }
                # Policy 10: Device code flow blocked (check 12)
                @{
                    id = 'ca-10'
                    displayName = 'Block Device Code Flow'
                    state = 'enabled'
                    conditions = @{
                        users = @{ includeUsers = @('All') }
                        authenticationFlows = @{
                            transferMethods = 'deviceCodeFlow'
                        }
                    }
                    grantControls = @{
                        builtInControls = @('block')
                    }
                    sessionControls = @{}
                }
            )}
        }

        # Run the collector by dot-sourcing it
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CASecurityConfig.ps1"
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
        $validStatuses = @('Pass', 'Fail', 'Warning', 'Review', 'Info', 'NotLicensed')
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

    It 'All CheckIds use the CA- prefix' {
        $withCheckId = $settings | Where-Object { $_.CheckId -and $_.CheckId.Trim() -ne '' }
        foreach ($s in $withCheckId) {
            $s.CheckId | Should -Match '^CA-' `
                -Because "CheckId '$($s.CheckId)' should start with CA-"
        }
    }

    It 'MFA for admin roles check passes' {
        $check = $settings | Where-Object { $_.Setting -eq 'MFA Required for Admin Roles' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass' -Because $check.CurrentValue
    }

    It 'MFA for all users check passes' {
        $check = $settings | Where-Object { $_.Setting -eq 'MFA Required for All Users' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass' -Because $check.CurrentValue
    }

    It 'Legacy auth blocked check passes' {
        $check = $settings | Where-Object { $_.Setting -eq 'Legacy Authentication Blocked' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass' -Because $check.CurrentValue
    }

    # Exact set (#1053): a count floor still passed when checks vanished.
    It 'emits exactly the expected checks' {
        $expected = @(
            'CA-AGENTRISK-001'
            'CA-AUTHTRANSFER-001'
            'CA-DEVICE-001'
            'CA-DEVICE-002'
            'CA-DEVICECODE-001'
            'CA-FALLBACK-001'
            'CA-GEOBLOCK-001'
            'CA-INSIDERRISK-001'
            'CA-INTUNE-001'
            'CA-LEGACYAUTH-001'
            'CA-LOCKOUT-001'
            'CA-MFA-ADMIN-001'
            'CA-MFA-ALL-001'
            'CA-NAMEDLOC-001'
            'CA-NAMEDLOC-002'
            'CA-NAMEDLOC-003'
            'CA-PHISHRES-001'
            'CA-REPORTONLY-001'
            'CA-RISKPOLICY-001'
            'CA-ROLECOVERAGE-001'
            'CA-SESSION-001'
            'CA-SIGNIN-FREQ-001'
            'CA-SIGNIN-FREQ-002'
            'CA-SIGNINRISK-001'
            'CA-SIGNINRISK-002'
            'CA-STALEREF-001'
            'CA-TOKENPROT-001'
            'CA-USERRISK-001'
        )
        $actual = @($settings | ForEach-Object { $_.CheckId -replace '\.\d+$', '' } | Where-Object { $_ } | Sort-Object -Unique)
        $actual | Should -Be $expected
    }

    It 'CA-FALLBACK-001 passes when all enabled policies have include targets' {
        $check = $settings | Where-Object { $_.Setting -eq 'CA Policies with Empty Include Targets' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass' -Because $check.CurrentValue
    }

    It 'CA-STALEREF-001 passes when no referenced groups are deleted' {
        $check = $settings | Where-Object { $_.Setting -eq 'Stale Group References in CA Policies' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass' -Because $check.CurrentValue
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-CASecurityConfig - No Policies' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

        # Return no CA policies and Security Defaults disabled
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') {
                return @{ isEnabled = $false }
            }
            return @{ value = @() }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CASecurityConfig.ps1"
    }

    It 'Returns settings even with no policies' {
        $settings.Count | Should -BeGreaterThan 0
    }

    It 'All checks should Fail or Pass-by-absence when no policies exist and SD is off' {
        # Checks that correctly Pass when no policies exist (absence is the desired state)
        $passOnAbsence = @('Report-Only Policies', 'Persistent Browser Without Device Compliance',
            'Combined Risk Policy Anti-Pattern', 'Trusted IP Named Locations',
            'Tier-0 Role Coverage in CA Policies',
            'CA Policies with Empty Include Targets',
            'Stale Group References in CA Policies',
            'Administrator Lockout Risk in Block Policies')
        # This tenant has no licenses, so these two can't be used
        $needsLicense = @('Insider Risk Blocked', 'High-Risk AI Agents Blocked')
        foreach ($s in $settings) {
            if ($s.Setting -in $needsLicense) { $s.Status | Should -Be 'NotLicensed' }
            elseif ($s.Setting -in $passOnAbsence) {
                $s.Status | Should -BeIn @('Pass', 'Review') -Because "Setting '$($s.Setting)' should pass or review when no problematic policies exist"
            }
            else {
                $s.Status | Should -Be 'Fail' -Because "Setting '$($s.Setting)' should fail with no CA policies and SD off"
            }
        }
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-CASecurityConfig - Security Defaults Enabled' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

        # Security Defaults on, no CA policies (typical for SD-enabled tenants)
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') {
                return @{ isEnabled = $true }
            }
            return @{ value = @() }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CASecurityConfig.ps1"
    }

    It 'Returns settings with Security Defaults enabled' {
        $settings.Count | Should -BeGreaterThan 0
    }

    It 'SD-covered checks are Info when Security Defaults is enabled' {
        $sdCoveredSettings = @(
            'MFA Required for Admin Roles'
            'MFA Required for All Users'
            'Legacy Authentication Blocked'
            'Sign-in Risk Blocks Medium+High'
        )
        foreach ($settingName in $sdCoveredSettings) {
            $check = $settings | Where-Object { $_.Setting -eq $settingName }
            $check | Should -Not -BeNullOrEmpty -Because "$settingName should exist"
            $check.Status | Should -Be 'Info' `
                -Because "$settingName should be Info when covered by Security Defaults"
            $check.CurrentValue | Should -Match 'Security Defaults' `
                -Because "$settingName should mention Security Defaults"
        }
    }

    It 'Non-SD checks still Fail when Security Defaults is enabled' {
        $nonSdSettings = @(
            'User Risk Policy Configured'
            'Managed Device Required'
            'Device Code Flow Blocked'
        )
        foreach ($settingName in $nonSdSettings) {
            $check = $settings | Where-Object { $_.Setting -eq $settingName }
            $check | Should -Not -BeNullOrEmpty -Because "$settingName should exist"
            $check.Status | Should -Be 'Fail' `
                -Because "$settingName is not covered by Security Defaults"
        }
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-CASecurityConfig - CA-REPORTONLY-001 Warning path' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

        # One report-only policy present; security defaults off
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') {
                return @{ isEnabled = $false }
            }
            if ($Uri -like '*namedLocations*') {
                return @{ value = @() }
            }
            return @{
                value = @(
                    @{
                        id              = 'ca-ro-1'
                        displayName     = 'Audit Only Policy'
                        state           = 'enabledForReportingButNotEnforced'
                        conditions      = @{ users = @{ includeUsers = @('All') }; clientAppTypes = @('browser') }
                        grantControls   = @{ builtInControls = @('mfa') }
                        sessionControls = @{}
                    }
                )
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CASecurityConfig.ps1"
    }

    It 'CA-REPORTONLY-001 returns Warning when report-only policies exist' {
        $check = $settings | Where-Object { $_.Setting -eq 'Report-Only Policies' }
        $check | Should -Not -BeNullOrEmpty -Because 'Report-Only Policies setting should always be emitted'
        $check.Status | Should -Be 'Warning'
    }

    It 'CA-REPORTONLY-001 Warning CurrentValue includes policy count and name' {
        $check = $settings | Where-Object { $_.Setting -eq 'Report-Only Policies' }
        $check.CurrentValue | Should -Match '1'
        $check.CurrentValue | Should -Match 'Audit Only Policy'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-CASecurityConfig - CA-NAMEDLOC-001 Review path' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

        # Trusted IP-based named location present; no CA policies so other checks pass trivially
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') {
                return @{ isEnabled = $false }
            }
            if ($Uri -like '*namedLocations*') {
                return @{
                    value = @(
                        @{
                            '@odata.type' = '#microsoft.graph.ipNamedLocation'
                            id            = 'loc-1'
                            displayName   = 'Corporate HQ'
                            isTrusted     = $true
                            ipRanges      = @(@{ cidrAddress = '203.0.113.0/24' })
                        }
                    )
                }
            }
            return @{ value = @() }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CASecurityConfig.ps1"
    }

    It 'CA-NAMEDLOC-001 returns Review when trusted IP locations exist' {
        $check = $settings | Where-Object { $_.Setting -eq 'Trusted IP Named Locations' }
        $check | Should -Not -BeNullOrEmpty -Because 'Trusted IP Named Locations setting should always be emitted'
        $check.Status | Should -Be 'Review'
    }

    It 'CA-NAMEDLOC-001 Review CurrentValue includes location name' {
        $check = $settings | Where-Object { $_.Setting -eq 'Trusted IP Named Locations' }
        $check.CurrentValue | Should -Match 'Corporate HQ'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-CASecurityConfig - CA-SESSION-001 Warning path' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

        # One enabled policy with persistent browser=always without device compliance
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') {
                return @{ isEnabled = $false }
            }
            if ($Uri -like '*namedLocations*') {
                return @{ value = @() }
            }
            return @{
                value = @(
                    @{
                        id              = 'ca-sess-1'
                        displayName     = 'Persistent Session Policy'
                        state           = 'enabled'
                        conditions      = @{ users = @{ includeUsers = @('All') }; clientAppTypes = @('browser') }
                        grantControls   = @{ builtInControls = @('mfa') }
                        sessionControls = @{
                            persistentBrowser = @{ mode = 'always'; isEnabled = $true }
                        }
                    }
                )
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CASecurityConfig.ps1"
    }

    It 'CA-SESSION-001 returns Warning when persistent browser sessions exist without device compliance' {
        $check = $settings | Where-Object { $_.Setting -eq 'Persistent Browser Without Device Compliance' }
        $check | Should -Not -BeNullOrEmpty -Because 'Persistent Browser setting should always be emitted'
        $check.Status | Should -Be 'Warning'
    }

    It 'CA-SESSION-001 Warning CurrentValue includes policy name' {
        $check = $settings | Where-Object { $_.Setting -eq 'Persistent Browser Without Device Compliance' }
        $check.CurrentValue | Should -Match 'Persistent Session Policy'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-CASecurityConfig - CA-FALLBACK-001 Warning path' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

        # One enabled policy with no include targets at all
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') {
                return @{ isEnabled = $false }
            }
            if ($Uri -like '*namedLocations*') {
                return @{ value = @() }
            }
            if ($Uri -like '*roleAssignments*') {
                return @{ value = @() }
            }
            return @{
                value = @(
                    @{
                        id              = 'ca-empty-1'
                        displayName     = 'Orphaned Policy'
                        state           = 'enabled'
                        conditions      = @{
                            users           = @{ includeUsers = @('None'); includeGroups = @(); includeRoles = @() }
                            clientAppTypes  = @('browser')
                        }
                        grantControls   = @{ builtInControls = @('mfa') }
                        sessionControls = @{}
                    }
                )
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CASecurityConfig.ps1"
    }

    It 'CA-FALLBACK-001 returns Warning when enabled policies have no include targets' {
        $check = $settings | Where-Object { $_.Setting -eq 'CA Policies with Empty Include Targets' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Warning'
    }

    It 'CA-FALLBACK-001 Warning CurrentValue includes the policy name' {
        $check = $settings | Where-Object { $_.Setting -eq 'CA Policies with Empty Include Targets' }
        $check.CurrentValue | Should -Match 'Orphaned Policy'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-CASecurityConfig - CA-NAMEDLOC-002 Fail path' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

        # Policy references a location ID not in the named locations list
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') {
                return @{ isEnabled = $false }
            }
            if ($Uri -like '*namedLocations*') {
                return @{ value = @(
                    @{ id = 'loc-existing-001'; '@odata.type' = '#microsoft.graph.countryNamedLocation'; displayName = 'US Offices'; isTrusted = $false }
                )}
            }
            if ($Uri -like '*roleAssignments*') {
                return @{ value = @() }
            }
            return @{
                value = @(
                    @{
                        id              = 'ca-stale-loc-1'
                        displayName     = 'Policy With Deleted Location'
                        state           = 'enabled'
                        conditions      = @{
                            users     = @{ includeUsers = @('All') }
                            locations = @{
                                includeLocations = @('loc-deleted-999')
                                excludeLocations = @()
                            }
                        }
                        grantControls   = @{ builtInControls = @('mfa') }
                        sessionControls = @{}
                    }
                )
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CASecurityConfig.ps1"
    }

    It 'CA-NAMEDLOC-002 returns Fail when policies reference deleted named locations' {
        $check = $settings | Where-Object { $_.Setting -eq 'Stale Named Location References in CA Policies' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'CA-NAMEDLOC-002 Fail CurrentValue includes the affected policy name' {
        $check = $settings | Where-Object { $_.Setting -eq 'Stale Named Location References in CA Policies' }
        $check.CurrentValue | Should -Match 'Policy With Deleted Location'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-CASecurityConfig - CA-STALEREF-001 Fail path' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

        $staleGroupId = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'

        # Policy references a group that returns 404
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') {
                return @{ isEnabled = $false }
            }
            if ($Uri -like '*namedLocations*') {
                return @{ value = @() }
            }
            if ($Uri -like '*roleAssignments*') {
                return @{ value = @() }
            }
            if ($Uri -like '*directoryObjects/getByIds*') {
                # Graph returns only the objects that exist; the deleted group is absent.
                return @{ value = @() }
            }
            return @{
                value = @(
                    @{
                        id              = 'ca-stale-grp-1'
                        displayName     = 'Policy With Deleted Group'
                        state           = 'enabled'
                        conditions      = @{
                            users = @{
                                includeUsers  = @()
                                includeGroups = @($staleGroupId)
                                excludeGroups = @()
                            }
                        }
                        grantControls   = @{ builtInControls = @('mfa') }
                        sessionControls = @{}
                    }
                )
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CASecurityConfig.ps1"
    }

    It 'CA-STALEREF-001 returns Fail when policies reference deleted groups' {
        $check = $settings | Where-Object { $_.Setting -eq 'Stale Group References in CA Policies' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'CA-STALEREF-001 Fail CurrentValue includes the affected policy name' {
        $check = $settings | Where-Object { $_.Setting -eq 'Stale Group References in CA Policies' }
        $check.CurrentValue | Should -Match 'Policy With Deleted Group'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-CASecurityConfig - Admin MFA via All-Users policy (#1000)' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

        # Security Defaults off, a single enabled policy that requires MFA for All Users
        # (no policy explicitly targets admin directory roles). Admins are covered because
        # they are part of the All-Users assignment.
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') {
                return @{ isEnabled = $false }
            }
            if ($Uri -like '*conditionalAccess/policies*') {
                return @{ value = @(
                    @{
                        id = 'ca-allusers-mfa'
                        displayName = 'Require MFA for all users'
                        state = 'enabled'
                        conditions = @{
                            users = @{
                                includeUsers  = @('All')
                                includeRoles  = @()
                                excludeRoles  = @()
                                excludeUsers  = @()
                                excludeGroups = @()
                            }
                            applications = @{ includeApplications = @('All') }
                            clientAppTypes = @('all')
                        }
                        grantControls = @{ builtInControls = @('mfa') }
                        sessionControls = @{}
                    }
                )}
            }
            return @{ value = @() }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CASecurityConfig.ps1"
    }

    It 'MFA for admin roles passes when only an All-Users MFA policy exists' {
        $check = $settings | Where-Object { $_.Setting -eq 'MFA Required for Admin Roles' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass' -Because 'admins are included in the All-Users MFA policy'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-CASecurityConfig - Admin MFA All-Users policy excludes admins (#1000)' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

        # Security Defaults off, one enabled All-Users MFA policy that EXCLUDES the Global
        # Administrator role. Surface the exception without claiming full coverage.
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') {
                return @{ isEnabled = $false }
            }
            if ($Uri -like '*conditionalAccess/policies*') {
                return @{ value = @(
                    @{
                        id = 'ca-allusers-excl-admin'
                        displayName = 'MFA for all users except admins'
                        state = 'enabled'
                        conditions = @{
                            users = @{
                                includeUsers  = @('All')
                                includeRoles  = @()
                                excludeRoles  = @('62e90394-69f5-4237-9190-012177145e10')
                                excludeUsers  = @()
                                excludeGroups = @()
                            }
                            applications = @{ includeApplications = @('All') }
                            clientAppTypes = @('all')
                        }
                        grantControls = @{ builtInControls = @('mfa') }
                        sessionControls = @{}
                    }
                )}
            }
            return @{ value = @() }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CASecurityConfig.ps1"
    }

    It 'identifies the excluded role on an enabled policy instead of claiming the policy is absent' {
        $check = $settings | Where-Object { $_.Setting -eq 'MFA Required for Admin Roles' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Review'
        $check.CurrentValue | Should -Match 'MFA for all users except admins \(excludes 1 role\)'
        ($check.Evidence | ConvertFrom-Json).PolicyScopes[0].Exclusions.Roles | Should -Be @('62e90394-69f5-4237-9190-012177145e10')
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-CASecurityConfig - All-Users MFA under operator OR (#1000 review)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

        # One All-Users policy whose grant is "MFA OR compliant device" (operator OR).
        # MFA is NOT actually required, so it must not count as admin MFA coverage.
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') { return @{ isEnabled = $false } }
            if ($Uri -like '*conditionalAccess/policies*') {
                return @{ value = @(
                    @{
                        id = 'ca-or'
                        displayName = 'MFA or compliant device for all users'
                        state = 'enabled'
                        conditions = @{ users = @{ includeUsers = @('All'); includeRoles = @(); excludeRoles = @(); excludeUsers = @(); excludeGroups = @() }; applications = @{ includeApplications = @('All') }; clientAppTypes = @('all') }
                        grantControls = @{ builtInControls = @('mfa', 'compliantDevice'); operator = 'OR' }
                        sessionControls = @{}
                    }
                )}
            }
            return @{ value = @() }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CASecurityConfig.ps1"
    }

    It 'does not treat an OR-combined mfa-or-device policy as admin MFA' {
        $check = $settings | Where-Object { $_.Setting -eq 'MFA Required for Admin Roles' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail' -Because 'MFA is not required when a compliant device is an OR alternative'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-CASecurityConfig - All-Users MFA under operator AND (#1000 review)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

        # "MFA AND compliant device" (operator AND) DOES require MFA, so it still passes.
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') { return @{ isEnabled = $false } }
            if ($Uri -like '*conditionalAccess/policies*') {
                return @{ value = @(
                    @{
                        id = 'ca-and'
                        displayName = 'MFA and compliant device for all users'
                        state = 'enabled'
                        conditions = @{ users = @{ includeUsers = @('All'); includeRoles = @(); excludeRoles = @(); excludeUsers = @(); excludeGroups = @() }; applications = @{ includeApplications = @('All') }; clientAppTypes = @('all') }
                        grantControls = @{ builtInControls = @('mfa', 'compliantDevice'); operator = 'AND' }
                        sessionControls = @{}
                    }
                )}
            }
            return @{ value = @() }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CASecurityConfig.ps1"
    }

    It 'passes when an AND-combined policy requires MFA for all users' {
        $check = $settings | Where-Object { $_.Setting -eq 'MFA Required for Admin Roles' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass' -Because 'MFA is required under operator AND'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-CASecurityConfig - All-Users MFA with group exclusion (#1000 review)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

        # One All-Users MFA policy that excludes a group. We cannot resolve group membership,
        # so admins might be carved out; the control must report Review, not Pass.
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') { return @{ isEnabled = $false } }
            if ($Uri -like '*conditionalAccess/policies*') {
                return @{ value = @(
                    @{
                        id = 'ca-allusers-exclgroup'
                        displayName = 'MFA for all users except a group'
                        state = 'enabled'
                        conditions = @{ users = @{ includeUsers = @('All'); includeRoles = @(); excludeRoles = @(); excludeUsers = @(); excludeGroups = @('11111111-2222-3333-4444-555555555555') }; applications = @{ includeApplications = @('All') }; clientAppTypes = @('all') }
                        grantControls = @{ builtInControls = @('mfa') }
                        sessionControls = @{}
                    }
                )}
            }
            return @{ value = @() }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CASecurityConfig.ps1"
    }

    It 'reports Review when the only coverage is an All-Users policy excluding a group' {
        $check = $settings | Where-Object { $_.Setting -eq 'MFA Required for Admin Roles' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Review' -Because 'the excluded group might contain administrators'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

# #1050: All-Users MFA and legacy-auth policies count only when they reach every
# user and every app; "MFA OR compliant device" does not require MFA.
Describe 'Get-CASecurityConfig - policy scope (#1050)' {
    BeforeAll {
        # Directory roles that CIS Microsoft 365 v6.0.1 names in 5.2.2.1, 5.2.2.4 and 5.2.2.5
        $script:cisRoles = @(
            '9b895d92-2cd3-44c7-9d02-a6ac2d5ea5c3'  # Application Administrator
            'c4e39bd9-1100-46d3-8c65-fb160da0071f'  # Authentication Administrator
            'b0f54661-2d74-4c50-afa3-1ec803f12efe'  # Billing Administrator
            '158c047a-c907-4556-b7ef-446551a6b5f7'  # Cloud Application Administrator
            'b1be1c3e-b65d-4f19-8427-f6fa0d97feb9'  # Conditional Access Administrator
            '29232cdf-9323-42fd-ade2-1d097af3e4de'  # Exchange Administrator
            '62e90394-69f5-4237-9190-012177145e10'  # Global Administrator
            'f2ef992c-3afb-46b9-b7cf-a126ee74c451'  # Global Reader
            '729827e3-9c14-49f7-bb1b-9608f156bbb8'  # Helpdesk Administrator
            '966707d0-3269-4727-9be2-8c3a10f19b9d'  # Password Administrator
            '7be44c8a-adaf-4e2a-84d6-ab2649e08a13'  # Privileged Authentication Administrator
            'e8611ab8-c189-46e8-94e1-60213ab1f814'  # Privileged Role Administrator
            '194ae4cb-b126-40b2-bd5b-6091b380977d'  # Security Administrator
            'f28a1f50-f6e7-4571-818b-6a12f2af6b6c'  # SharePoint Administrator
            'fe930be7-5e62-47db-91af-98c3a49a38b1'  # User Administrator
        )
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

        function script:New-ScopePolicy {
            param([string]$Name, [string[]]$Grant, [string]$Operator = 'OR', [string[]]$ClientApps = @('all'),
                  [string[]]$IncludeUsers = @('All'), [string[]]$ExcludeUsers = @(), [string[]]$IncludeApps = @('All'),
                  [string[]]$ExcludeApps = @())
            @{
                id = $Name; displayName = $Name; state = 'enabled'
                conditions = @{
                    users = @{ includeUsers = $IncludeUsers; includeRoles = @(); excludeRoles = @(); excludeUsers = $ExcludeUsers; excludeGroups = @() }
                    applications = @{ includeApplications = $IncludeApps; excludeApplications = $ExcludeApps }
                    clientAppTypes = $ClientApps
                }
                grantControls = @{ builtInControls = $Grant; operator = $Operator }
                sessionControls = @{}
            }
        }

        function script:Invoke-CaWithPolicies {
            param([object[]]$Policies)
            $script:scopePolicies = $Policies
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') { return @{ isEnabled = $false } }
                if ($Uri -like '*conditionalAccess/policies*') { return @{ value = $script:scopePolicies } }
                return @{ value = @() }
            }
            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            $null = . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CASecurityConfig.ps1"
            $settings
        }
    }

    It 'does not count "MFA OR compliant device" as requiring MFA' {
        $result = Invoke-CaWithPolicies -Policies @(New-ScopePolicy -Name 'mfa-or-device' -Grant @('mfa', 'compliantDevice'))
        ($result | Where-Object { $_.Setting -eq 'MFA Required for All Users' }).Status | Should -Be 'Fail'
    }

    It 'reports Review for an All-Users MFA policy with excluded users' {
        $result = Invoke-CaWithPolicies -Policies @(New-ScopePolicy -Name 'mfa-excl' -Grant @('mfa') -ExcludeUsers @('u1', 'u2'))
        $check = $result | Where-Object { $_.Setting -eq 'MFA Required for All Users' }
        $check.Status | Should -Be 'Review'
        $check.CurrentValue | Should -Match 'excludes 2 user'
        $scope = ($check.Evidence | ConvertFrom-Json).PolicyScopes[0]
        $scope.PolicyId | Should -Be 'mfa-excl'
        $scope.Exclusions.Users | Should -Be @('u1','u2')
    }

    It 'distinguishes exclusions from other limits and preserves the evidence through CSV' {
        $policy = New-ScopePolicy -Name 'legacy' -Grant @('block') -ClientApps @('exchangeActiveSync','other') -ExcludeUsers @('u1') -ExcludeApps @('app1')
        $policy.conditions.users.excludeGroups = @('g1','g2')
        $policy.conditions.users.excludeGuestsOrExternalUsers = @{ guestOrExternalUserTypes = 'b2bCollaborationGuest' }
        $policy.conditions.locations = @{ includeLocations = @('All'); excludeLocations = @('trusted') }
        $result = Invoke-CaWithPolicies -Policies @($policy)
        $check = $result | Where-Object { $_.Setting -eq 'Legacy Authentication Blocked' }
        $check.Status | Should -Be 'Review'
        $check.CurrentValue | Should -Match 'Enabled with exclusions.*excludes 1 user.*excludes 2 groups'
        $check.Remediation | Should -Match 'Verify each exclusion'
        $evidence = ($check | ConvertTo-Csv | ConvertFrom-Csv).Evidence | ConvertFrom-Json
        $evidence.ReviewReason | Should -Be 'Exclusions'
        $evidence.PolicyScopes[0].Exclusions.Groups | Should -Be @('g1','g2')
        $evidence.PolicyScopes[0].Exclusions.Apps | Should -Be @('app1')
        $evidence.PolicyScopes[0].Exclusions.Guests | Should -Be @('b2bCollaborationGuest')
        $evidence.PolicyScopes[0].Exclusions.Locations | Should -Be @('trusted')
    }

    It 'retains other gaps alongside exclusions without merging same-name policies' {
        $one = New-ScopePolicy -Name 'one' -Grant @('block') -ClientApps @('exchangeActiveSync') -ExcludeUsers @('u1')
        $two = New-ScopePolicy -Name 'two' -Grant @('block') -ClientApps @('other') -ExcludeUsers @('u2')
        $two.displayName = $one.displayName
        $check = Invoke-CaWithPolicies -Policies @($one,$two) | Where-Object { $_.Setting -eq 'Legacy Authentication Blocked' }
        $evidence = $check.Evidence | ConvertFrom-Json
        $evidence.ReviewReason | Should -Be 'ScopeAndExclusions'
        $evidence.PolicyScopes.PolicyId | Should -Be @('one','two')
        $evidence.PolicyScopes[0].OtherGaps | Should -Match 'other clients'
        $evidence.PolicyScopes[1].Exclusions.Users | Should -Be @('u2')
    }

    It 'does not count the guest selector as one user' {
        $p = New-ScopePolicy -Name 'guests' -Grant @('mfa') -ExcludeUsers @('GuestsOrExternalUsers')
        $check = Invoke-CaWithPolicies -Policies @($p) | Where-Object { $_.Setting -eq 'MFA Required for All Users' }
        $check.Status | Should -Be 'Review'
        $check.CurrentValue | Should -Match 'excludes guests or external users'
        $check.CurrentValue | Should -Not -Match '1 user'
    }

    It 'prefers full enabled coverage and ignores a report-only policy' {
        $partial = New-ScopePolicy -Name 'partial' -Grant @('mfa') -ExcludeUsers @('u1')
        $full = New-ScopePolicy -Name 'full' -Grant @('mfa')
        $result = Invoke-CaWithPolicies -Policies @($partial,$full)
        ($result | Where-Object { $_.Setting -eq 'MFA Required for All Users' }).Status | Should -Be 'Pass'
        ($result | Where-Object { $_.Setting -eq 'MFA Required for Admin Roles' }).Status | Should -Be 'Pass'
        $full.state = 'enabledForReportingButNotEnforced'
        $result = Invoke-CaWithPolicies -Policies @($partial,$full)
        ($result | Where-Object { $_.Setting -eq 'MFA Required for All Users' }).Status | Should -Be 'Review'
        ($result | Where-Object { $_.Setting -eq 'MFA Required for Admin Roles' }).Status | Should -Be 'Review'
    }

    It 'keeps group exclusions visible on role-targeted policies' {
        $policy = New-ScopePolicy -Name 'admin' -Grant @('mfa') -IncludeUsers @()
        $policy.conditions.users.includeRoles = $script:cisRoles
        $policy.conditions.users.excludeGroups = @('group1')
        $result = Invoke-CaWithPolicies -Policies @($policy)
        $check = $result | Where-Object { $_.Setting -eq 'MFA Required for Admin Roles' }
        $check.Status | Should -Be 'Review'
        $check.CurrentValue | Should -Match 'admin \(excludes 1 group\)'
        ($result | Where-Object { $_.Setting -eq 'MFA Required for All Users' }).Status | Should -Be 'Fail'
    }

    It 'reports Review for an All-Users MFA policy limited to selected apps' {
        $result = Invoke-CaWithPolicies -Policies @(New-ScopePolicy -Name 'mfa-apps' -Grant @('mfa') -IncludeApps @('00000002-0000-0ff1-ce00-000000000000'))
        $check = $result | Where-Object { $_.Setting -eq 'MFA Required for All Users' }
        $check.Status | Should -Be 'Review'
        $check.CurrentValue | Should -Match 'selected apps only'
    }

    It 'passes an All-Users MFA policy that covers every user and app' {
        $result = Invoke-CaWithPolicies -Policies @(New-ScopePolicy -Name 'mfa-full' -Grant @('mfa'))
        ($result | Where-Object { $_.Setting -eq 'MFA Required for All Users' }).Status | Should -Be 'Pass'
    }

    It 'keeps a narrower client policy from hiding an exclusion on the broader MFA policy' {
        $browser = New-ScopePolicy -Name 'browser' -Grant @('mfa') -ClientApps @('browser')
        $except = New-ScopePolicy -Name 'except' -Grant @('mfa') -ExcludeUsers @('u1')
        $check = Invoke-CaWithPolicies -Policies @($browser,$except) | Where-Object { $_.Setting -eq 'MFA Required for All Users' }
        $check.Status | Should -Be 'Review'
        $check.CurrentValue | Should -Match 'mobile and desktop clients.*excludes 1 user'
    }

    It 'does not treat risk-limited blocks as blanket legacy coverage' {
        $policy = New-ScopePolicy -Name 'high risk only' -Grant @('block')
        $policy.conditions.signInRiskLevels = @('high')
        $check = Invoke-CaWithPolicies -Policies @($policy) | Where-Object { $_.Setting -eq 'Legacy Authentication Blocked' }
        $check.Status | Should -Be 'Review'
        ($check.Evidence | ConvertFrom-Json).ReviewReason | Should -Be 'Scope'
        $check.CurrentValue | Should -Match 'specific risk levels'
    }

    It 'does not list a device code block under legacy sign-in (#1450)' {
        $flow = New-ScopePolicy -Name 'block device code' -Grant @('block') -ClientApps @('all')
        $flow.conditions.authenticationFlows = @{ transferMethods = 'deviceCodeFlow,authenticationTransfer' }
        $result = Invoke-CaWithPolicies -Policies @($flow)
        $check = $result | Where-Object { $_.Setting -eq 'Legacy Authentication Blocked' }
        $check.Status | Should -Be 'Fail'
        $check.CurrentValue | Should -Not -Match 'device code'
    }

    It 'reads transferMethods as the comma-separated text that Graph returns: <Flows> gives <Expected> (#1425)' -ForEach @(
        @{ Flows = 'deviceCodeFlow'; Expected = 'Pass' }
        @{ Flows = 'deviceCodeFlow,authenticationTransfer'; Expected = 'Pass' }
        @{ Flows = 'authenticationTransfer'; Expected = 'Fail' }
        @{ Flows = 'none'; Expected = 'Fail' }
    ) {
        $flow = New-ScopePolicy -Name 'flows' -Grant @('block') -ClientApps @('all')
        $flow.conditions.authenticationFlows = @{ transferMethods = $Flows }
        (Invoke-CaWithPolicies -Policies @($flow) | Where-Object { $_.Setting -eq 'Device Code Flow Blocked' }).Status | Should -Be $Expected
    }

    It 'gives <Expected> for Intune enrollment with a sign-in frequency of <Case> (#1425)' -ForEach @(
        @{ Case = 'every time'; Frequency = @{ isEnabled = $true; type = $null; value = $null; frequencyInterval = 'everyTime' }; Expected = 'Pass' }
        @{ Case = '8 hours'; Frequency = @{ isEnabled = $true; type = 'hours'; value = 8; frequencyInterval = 'timeBased' }; Expected = 'Fail' }
    ) {
        $policy = New-ScopePolicy -Name 'enrollment' -Grant @('mfa') -IncludeApps @('d4ebce55-015a-49b5-a083-c84d1797ae8c')
        $policy.sessionControls = @{ signInFrequency = $Frequency }
        (Invoke-CaWithPolicies -Policies @($policy) | Where-Object { $_.Setting -eq 'Sign-in Frequency for Intune Enrollment' }).Status | Should -Be $Expected
    }

    It 'gives <Expected> for <Setting> with <Case>' -ForEach @(
        foreach ($setting in 'Sign-in Frequency for Intune Enrollment', 'Sign-in Frequency for All Users') {
            @{ Setting = $setting; Case = 'a policy for every sign-in'; Change = {}; Expected = 'Pass'; Text = '^Yes \(1 policy: every time\)$' }
            @{ Setting = $setting; Case = 'a policy for risky sign-ins only'; Change = { $policy.conditions.signInRiskLevels = @('high', 'medium', 'low') }; Expected = 'Fail'; Text = 'Not counted: every time \(requires specific risk levels\)' }
            @{ Setting = $setting; Case = 'a policy for risky users only'; Change = { $policy.conditions.userRiskLevels = @('high') }; Expected = 'Fail'; Text = 'Not counted: every time' }
            @{ Setting = $setting; Case = 'a policy for one sign-in flow'; Change = { $policy.conditions.authenticationFlows = @{ transferMethods = 'deviceCodeFlow' } }; Expected = 'Fail'; Text = 'Not counted: every time' }
            @{ Setting = $setting; Case = 'an excluded group'; Change = { $policy.conditions.users.excludeGroups = @('g1') }; Expected = 'Review'; Text = 'Enabled with exclusions' }
            @{ Setting = $setting; Case = 'one platform'; Change = { $policy.conditions.platforms = @{ includePlatforms = @('iOS') } }; Expected = 'Review'; Text = 'selected platforms only' }
        }
        @{ Setting = 'Sign-in Frequency for Intune Enrollment'; Case = 'selected users'; Change = { $policy.conditions.users.includeUsers = @('u1') }; Expected = 'Review'; Text = 'selected users only' }
        @{ Setting = 'Sign-in Frequency for Intune Enrollment'; Case = 'another app excluded'; Change = { $policy.conditions.applications.excludeApplications = @('other-app') }; Expected = 'Pass'; Text = '^Yes' }
        @{ Setting = 'Sign-in Frequency for Intune Enrollment'; Case = 'Intune enrollment excluded'; Change = { $policy.conditions.applications.excludeApplications = @('d4ebce55-015a-49b5-a083-c84d1797ae8c') }; Expected = 'Review'; Text = 'excludes 1 app' }
        @{ Setting = 'Sign-in Frequency for All Users'; Case = 'one app'; Change = { $policy.conditions.applications.includeApplications = @('one-app') }; Expected = 'Review'; Text = 'selected apps only' }
    ) {
        $policy = New-ScopePolicy -Name 'every time' -Grant @('mfa') -ClientApps @('all')
        $policy.sessionControls = @{ signInFrequency = @{ isEnabled = $true; frequencyInterval = 'everyTime' } }
        . $Change
        $check = Invoke-CaWithPolicies -Policies @($policy) | Where-Object { $_.Setting -eq $Setting }
        $check.Status | Should -Be $Expected -Because $check.CurrentValue
        $check.CurrentValue | Should -Match $Text
    }

    It 'reports Review for a legacy-auth block aimed at selected users' {
        $policy = New-ScopePolicy -Name 'legacy-some' -Grant @('block') -ClientApps @('exchangeActiveSync', 'other') -IncludeUsers @('u1')
        $check = Invoke-CaWithPolicies -Policies @($policy) | Where-Object { $_.Setting -eq 'Legacy Authentication Blocked' }
        $check.Status | Should -Be 'Review'
        $check.CurrentValue | Should -Match 'selected users only'
    }

    It 'reports Review for a legacy-auth block missing the Other clients type' {
        $policy = New-ScopePolicy -Name 'legacy-eas' -Grant @('block') -ClientApps @('exchangeActiveSync')
        $check = Invoke-CaWithPolicies -Policies @($policy) | Where-Object { $_.Setting -eq 'Legacy Authentication Blocked' }
        $check.Status | Should -Be 'Review'
        $check.CurrentValue | Should -Match 'other clients'
    }

    It 'passes a legacy-auth block for all users, all apps and both client types' {
        $policy = New-ScopePolicy -Name 'legacy-full' -Grant @('block') -ClientApps @('exchangeActiveSync', 'other')
        (Invoke-CaWithPolicies -Policies @($policy) | Where-Object { $_.Setting -eq 'Legacy Authentication Blocked' }).Status | Should -Be 'Pass'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

# #1050: every referenced group is checked, not the first 50.
Describe 'Get-CASecurityConfig - CA-STALEREF-001 reads every referenced group (#1050)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

        # 60 referenced groups; only the 60th is deleted. A 50-group sample missed it.
        $script:refGroups = @(1..60 | ForEach-Object { '00000000-0000-0000-0000-{0:D12}' -f $_ })
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri, $Body)
            if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') { return @{ isEnabled = $false } }
            if ($Uri -like '*directoryObjects/getByIds*') {
                return @{ value = @($Body.ids | Where-Object { $_ -ne $script:refGroups[59] } | ForEach-Object { @{ id = $_ } }) }
            }
            if ($Uri -like '*conditionalAccess/policies*') {
                return @{ value = @(
                    @{
                        id = 'ca-many'; displayName = 'Many groups'; state = 'enabled'
                        conditions = @{ users = @{ includeGroups = $script:refGroups } }
                        grantControls = @{ builtInControls = @('mfa') }
                    }
                ) }
            }
            return @{ value = @() }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CASecurityConfig.ps1"
    }

    It 'finds a deleted group beyond the first 50' {
        $check = $settings | Where-Object { $_.Setting -eq 'Stale Group References in CA Policies' }
        $check.Status | Should -Be 'Fail'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-CASecurityConfig - CIS v7 additions (#1149)' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

        # Policies that satisfy every v7 check; beta endpoint adds token protection.
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') {
                return @{ isEnabled = $false }
            }
            if ($Uri -like '*namedLocations*') {
                return @{ value = @(
                    @{ '@odata.type' = '#microsoft.graph.countryNamedLocation'; id = 'loc-allowed'; displayName = 'Allowed countries'; isTrusted = $false }
                    @{ '@odata.type' = '#microsoft.graph.ipNamedLocation'; id = 'loc-office'; displayName = 'Head office'; isTrusted = $true }
                ) }
            }
            $policies = @(
                @{ id = 'p-freq'; displayName = 'All users reauth'; state = 'enabled'
                   conditions = @{ users = @{ includeUsers = @('All') }; applications = @{ includeApplications = @('All') } }
                   grantControls = @{ builtInControls = @('mfa') }
                   sessionControls = @{ signInFrequency = @{ isEnabled = $true; value = 12; type = 'hours' } } }
                @{ id = 'p-geo'; displayName = 'Block outside allowed countries'; state = 'enabled'
                   conditions = @{ users = @{ includeUsers = @('All') }; locations = @{ includeLocations = @('All'); excludeLocations = @('loc-allowed') } }
                   grantControls = @{ builtInControls = @('block') }; sessionControls = @{} }
                @{ id = 'p-transfer'; displayName = 'Block authentication transfer'; state = 'enabled'
                   conditions = @{ users = @{ includeUsers = @('All') }; authenticationFlows = @{ transferMethods = 'authenticationTransfer' } }
                   grantControls = @{ builtInControls = @('block') }; sessionControls = @{} }
            )
            if ($Uri -like '*/beta/*') {
                $policies += @{ id = 'p-token'; displayName = 'Token protection'; state = 'enabled'
                                conditions = @{ users = @{ includeUsers = @('All') } }
                                sessionControls = @{ secureSignInSession = @{ isEnabled = $true } } }
            }
            return @{ value = $policies }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CASecurityConfig.ps1"
    }

    It 'passes Sign-in Frequency for All Users' {
        $check = $settings | Where-Object { $_.Setting -eq 'Sign-in Frequency for All Users' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass' -Because $check.CurrentValue
    }

    It 'passes Trusted Named Locations Defined' {
        $check = $settings | Where-Object { $_.Setting -eq 'Trusted Named Locations Defined' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass' -Because $check.CurrentValue
    }

    It 'passes Geographic Access Restriction Policy' {
        $check = $settings | Where-Object { $_.Setting -eq 'Geographic Access Restriction Policy' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass' -Because $check.CurrentValue
    }

    It 'passes Authentication Transfer Blocked' {
        $check = $settings | Where-Object { $_.Setting -eq 'Authentication Transfer Blocked' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass' -Because $check.CurrentValue
    }

    It 'passes Token Protection for Sign-in Sessions' {
        $check = $settings | Where-Object { $_.Setting -eq 'Token Protection for Sign-in Sessions' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass' -Because $check.CurrentValue
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Sign-in risk blocking coverage' {
    BeforeAll {
        function Get-MgContext { @{ TenantId = 'offline' } }
        function Update-CheckProgress {}
        function Invoke-MgGraphRequest {
            param($Uri, $Method, $Headers, $Body, $OutputType, $ErrorAction)
            if ($Uri -match 'identitySecurityDefaultsEnforcementPolicy') { return @{ isEnabled = $false } }
            if ($Uri -match '/conditionalAccess/policies') { return @{ value = @($riskPolicies) } }
            return @{ value = @() }
        }
        function Get-RiskVerdict {
            $rows = & "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CASecurityConfig.ps1" -WarningAction SilentlyContinue
            ($rows | Where-Object CheckId -like 'CA-SIGNINRISK-002.*').Status
        }
    }
    BeforeEach {
        $risk = @{
            state = 'enabled'; displayName = 'Fixture'
            conditions = @{
                users = @{ includeUsers = @('All') }
                applications = @{ includeApplications = @('All') }
                clientAppTypes = @('all')
                signInRiskLevels = @('medium', 'high')
            }
            grantControls = @{ builtInControls = @('block') }
        }
        $riskPolicies = @($risk)
    }

    It 'accepts full blocks for both levels together or separately' {
        Get-RiskVerdict | Should -Be 'Pass'
        $other = $risk.Clone()
        $other.conditions = $risk.conditions.Clone()
        $risk.conditions.signInRiskLevels = @('high')
        Get-RiskVerdict | Should -Be 'Warning'
        $other.conditions.signInRiskLevels = @('medium')
        $riskPolicies += $other
        Get-RiskVerdict | Should -Be 'Pass'
    }

    It 'does not credit high-risk MFA for one group as blocking' {
        $risk.conditions.signInRiskLevels = @('high')
        $risk.conditions.users = @{ includeGroups = @('selected') }
        $risk.grantControls.builtInControls = @('mfa')
        Get-RiskVerdict | Should -Be 'Fail'
    }

    It 'reports limited scope and ignores report-only grants' {
        $risk.conditions.users.excludeGroups = @('exception')
        Get-RiskVerdict | Should -Be 'Warning'
        $risk.state = 'enabledForReportingButNotEnforced'
        Get-RiskVerdict | Should -Be 'Fail'
    }
}

Describe 'Policy audience: risk coverage (#1316) and lockout risk (#1326)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-MgContext { @{ TenantId = 'offline' } }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"

        function Get-AudienceResult {
            param([hashtable[]]$CaPolicy, [string]$CheckId, [string]$DenyUri = 'none')
            $script:audiencePolicies = $CaPolicy
            $script:denyUri = $DenyUri
            . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CASecurityConfig.ps1" 3>$null | Where-Object { $_.CheckId -like "$CheckId*" }
        }
        function Get-TestPolicy {
            param([string]$Name, [hashtable]$Users, [hashtable]$Conditions = @{}, [string[]]$Grant, [string]$Operator = 'AND')
            if (-not $PSBoundParameters.ContainsKey('Grant')) { $Grant = if ($Conditions.ContainsKey('userRiskLevels')) { 'mfa', 'passwordChange' } else { 'mfa' } }
            $all = @{ users = $Users; applications = @{ includeApplications = @('All') }; clientAppTypes = @('all') }
            foreach ($key in $Conditions.Keys) { $all[$key] = $Conditions[$key] }
            @{ id = $Name; displayName = $Name; state = 'enabled'; conditions = $all; grantControls = @{ operator = $Operator; builtInControls = @($Grant) } }
        }

        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like $script:denyUri) { throw 'Response status code does not indicate success: Forbidden (Forbidden).' }
            switch -Wildcard ($Uri) {
                '*identitySecurityDefaultsEnforcementPolicy*' { return @{ isEnabled = $false } }
                '*conditionalAccess/policies*' { return @{ value = @($script:audiencePolicies) } }
                '*roleAssignments*' { return @{ value = @(
                    @{ roleDefinitionId = '62e90394-69f5-4237-9190-012177145e10'; principalId = 'admin1'; directoryScopeId = '/'; principal = @{ '@odata.type' = '#microsoft.graph.user' } }
                    @{ roleDefinitionId = '62e90394-69f5-4237-9190-012177145e10'; principalId = 'bg1'; directoryScopeId = '/'; principal = @{ '@odata.type' = '#microsoft.graph.user' } }
                ) } }
                '*groups/riskgroup/*' { return @{ value = @(@{ id = 'user1' }) } }
                '*groups/breakglass/*' { return @{ value = @(@{ id = 'bg1' }) } }
                '*/users?*accountEnabled eq true*' { return @{ value = @(
                    @{ id = 'admin1'; displayName = 'Admin One'; userPrincipalName = 'admin1@contoso.com'; userType = 'Member' }
                    @{ id = 'bg1'; displayName = 'Break Glass 1'; userPrincipalName = 'bg1@contoso.com'; userType = 'Member' }
                    @{ id = 'user1'; displayName = 'User One'; userPrincipalName = 'user1@contoso.com'; userType = 'Member' }
                    @{ id = 'user2'; displayName = 'User Two'; userPrincipalName = 'user2@contoso.com'; userType = 'Member' }
                ) } }
                default { return @{ value = @() } }
            }
        }
    }
    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }

    Context '<CheckId>' -ForEach @(
        @{ CheckId = 'CA-USERRISK-001'; Risk = @{ userRiskLevels = @('high') }; Other = 'signInRiskLevels'; OtherText = 'also requires sign-in risk' }
        @{ CheckId = 'CA-SIGNINRISK-001'; Risk = @{ signInRiskLevels = @('medium', 'high') }; Other = 'userRiskLevels'; OtherText = 'also requires user risk' }
    ) {
        It 'does not count a policy that also waits for <_>' -ForEach 'the other risk', 'a country', 'an app' {
            $narrow = $Risk.Clone()
            $text = switch ($_) {
                'the other risk' { $narrow[$Other] = @('high', 'none'); $OtherText }
                'a country' { $narrow.locations = @{ includeLocations = @('abroad') }; 'targets selected locations only' }
                'an app' { $narrow.applications = @{ includeApplications = @('app1') }; 'targets selected apps only' }
            }
            $row = Get-AudienceResult -CheckId $CheckId -CaPolicy (Get-TestPolicy 'Narrow' @{ includeUsers = @('All') } $narrow)
            $row.Status | Should -Be 'Warning'
            $row.CurrentValue | Should -Be "No policy acts on this risk in every case. Not counted, because they apply only in some cases: Narrow ($text)"

            $row = Get-AudienceResult -CheckId $CheckId -CaPolicy (Get-TestPolicy 'Narrow' @{ includeUsers = @('All') } $narrow), (Get-TestPolicy 'Risk' @{ includeUsers = @('All'); excludeUsers = @('admin1') } $Risk)
            $row.Status | Should -Be 'Warning' -Because 'the narrow policy must not hide the administrator that the risk policy leaves out'
            $row.CurrentValue | Should -BeLike 'Yes (1 policy: Risk). Covers 3 of 4 enabled member accounts. 1 administrator(s) not covered: Admin One. Not counted*'
        }

        It 'treats a list of every level as no condition' {
            $all = @{ $Other = @('none', 'low', 'medium', 'high') }
            $row = Get-AudienceResult -CheckId $CheckId -CaPolicy (Get-TestPolicy 'Risk' @{ includeUsers = @('All') } ($Risk + $all))
            $row.Status | Should -Be 'Pass'
            $only = @{ $(@($Risk.Keys)[0]) = @('none', 'low', 'medium', 'high') }
            (Get-AudienceResult -CheckId $CheckId -CaPolicy (Get-TestPolicy 'Everyone' @{ includeUsers = @('All') } $only)).Status | Should -Be 'Fail'
        }

        It 'names what a counted policy leaves out' {
            $conditions = $Risk + @{ applications = @{ includeApplications = @('All'); excludeApplications = @('app1') } }
            $row = Get-AudienceResult -CheckId $CheckId -CaPolicy (Get-TestPolicy 'Risk' @{ includeUsers = @('All') } $conditions)
            $row.Status | Should -Be 'Pass'
            $row.CurrentValue | Should -BeLike '*Risk excludes 1 app(s)'
        }

        It 'passes when everyone but the emergency access account is covered' {
            $row = Get-AudienceResult -CheckId $CheckId -CaPolicy (Get-TestPolicy 'Risk' @{ includeUsers = @('All'); excludeGroups = @('breakglass') } $Risk)
            $row.Status | Should -Be 'Pass'
            $row.CurrentValue | Should -Be 'Yes (1 policy: Risk). Covers 3 of 3 enabled member accounts, including every administrator; 1 emergency access account(s) left out'
        }

        It 'warns with the numbers when the policy targets a group, and names the administrators it misses' {
            $row = Get-AudienceResult -CheckId $CheckId -CaPolicy (Get-TestPolicy 'Microsoft-managed: risk' @{ includeGroups = @('riskgroup') } $Risk)
            $row.Status | Should -Be 'Warning'
            $row.CurrentValue | Should -BeLike '*Covers 1 of 3 enabled member accounts. 1 administrator(s) not covered: Admin One'
            ($row.Evidence | ConvertFrom-Json).NotCovered | Should -Be @('admin1@contoso.com', 'user2@contoso.com')
        }

        It 'is Unknown, not Pass, when <_> can not be read' -ForEach '*/users?*accountEnabled eq true*', '*groups/riskgroup/*' {
            $row = Get-AudienceResult -CheckId $CheckId -DenyUri $_ -CaPolicy (Get-TestPolicy 'Risk' @{ includeGroups = @('riskgroup') } $Risk)
            $row.Status | Should -Be 'Unknown'
        }
    }

    # A policy that names a risk but does nothing about it used to pass (#1424).
    Context 'when a risk policy does not act on the risk (#1424)' {
        It '<CheckId> is <Expected> for <Case>' -ForEach @(
            @{ CheckId = 'CA-USERRISK-001'; Case = 'a session control only'; Levels = 'high'; Grant = @(); Expected = 'Fail'; Says = 'no grant control' }
            @{ CheckId = 'CA-SIGNINRISK-001'; Case = 'a session control only'; Levels = 'medium', 'high'; Grant = @(); Expected = 'Fail'; Says = 'no grant control' }
            @{ CheckId = 'CA-USERRISK-001'; Case = 'low risk only'; Levels = @('low'); Grant = 'mfa', 'passwordChange'; Expected = 'Fail'; Says = 'high risk' }
            @{ CheckId = 'CA-SIGNINRISK-001'; Case = 'low risk only'; Levels = @('low'); Grant = @('mfa'); Expected = 'Fail'; Says = 'high risk' }
            @{ CheckId = 'CA-SIGNINRISK-001'; Case = 'MFA or a compliant device'; Levels = 'medium', 'high'; Grant = 'mfa', 'compliantDevice'; Operator = 'OR'; Expected = 'Fail'; Says = 'no grant control' }
            @{ CheckId = 'CA-SIGNINRISK-001'; Case = 'high risk without medium'; Levels = @('high'); Grant = @('mfa'); Expected = 'Warning'; Says = 'medium' }
            @{ CheckId = 'CA-USERRISK-001'; Case = 'MFA without a password change'; Levels = @('high'); Grant = @('mfa'); Expected = 'Warning'; Says = 'password' }
            @{ CheckId = 'CA-USERRISK-001'; Case = 'a grant control Graph did not name'; Levels = @('high'); Grant = @('unknownFutureValue'); Expected = 'Warning'; Says = 'did not name' }
            @{ CheckId = 'CA-USERRISK-001'; Case = 'MFA and a password change'; Levels = @('high'); Grant = 'mfa', 'passwordChange'; Expected = 'Pass'; Says = 'Yes' }
            @{ CheckId = 'CA-USERRISK-001'; Case = 'risk remediation'; Levels = @('high'); Grant = 'mfa', 'riskRemediation'; Expected = 'Pass'; Says = 'Yes' }
            @{ CheckId = 'CA-USERRISK-001'; Case = 'a block'; Levels = @('high'); Grant = @('block'); Expected = 'Pass'; Says = 'Yes' }
            @{ CheckId = 'CA-SIGNINRISK-001'; Case = 'MFA on medium and high'; Levels = 'medium', 'high'; Grant = @('mfa'); Expected = 'Pass'; Says = 'Yes' }
        ) {
            $kind = if ($CheckId -eq 'CA-USERRISK-001') { 'userRiskLevels' } else { 'signInRiskLevels' }
            $policy = Get-TestPolicy -Name 'Risk' -Users @{ includeUsers = @('All') } -Conditions @{ $kind = @($Levels) } -Grant $Grant -Operator ($Operator ?? 'AND')
            if (-not $Grant) {
                $policy.grantControls = $null
                $policy.sessionControls = @{ signInFrequency = @{ isEnabled = $true; frequencyInterval = 'everyTime' } }
            }
            $row = Get-AudienceResult -CheckId $CheckId -CaPolicy $policy
            $row.Status | Should -Be $Expected
            $row.CurrentValue | Should -Match $Says
        }

        It 'accepts one policy for high and another for medium sign-in risk' {
            $high = Get-TestPolicy -Name 'Block high' -Users @{ includeUsers = @('All') } -Conditions @{ signInRiskLevels = @('high') } -Grant 'block'
            $medium = Get-TestPolicy -Name 'MFA medium' -Users @{ includeUsers = @('All') } -Conditions @{ signInRiskLevels = @('medium') } -Grant 'mfa'
            (Get-AudienceResult -CheckId 'CA-SIGNINRISK-001' -CaPolicy $high, $medium).Status | Should -Be 'Pass'
        }

        It 'warns when medium sign-in risk is covered for one group only (levels: <Levels>)' -ForEach @(
            @{ Levels = @('medium') }
            @{ Levels = 'medium', 'high' }
        ) {
            $high = Get-TestPolicy -Name 'High for all' -Users @{ includeUsers = @('All') } -Conditions @{ signInRiskLevels = @('high') }
            $pilot = Get-TestPolicy -Name 'Pilot' -Users @{ includeGroups = @('riskgroup') } -Conditions @{ signInRiskLevels = @($Levels) }
            $row = Get-AudienceResult -CheckId 'CA-SIGNINRISK-001' -CaPolicy $high, $pilot
            $row.Status | Should -Be 'Warning'
            $row.CurrentValue | Should -Match 'medium sign-in risk'
        }

        It 'counts the accounts that a separate medium-risk policy leaves out: <Case>' -ForEach @(
            @{ Case = 'an administrator'; Exclude = @{ excludeUsers = @('admin1') }; Expected = 'Warning'; Says = '1 account\(s\) not covered for medium sign-in risk: Admin One' }
            @{ Case = 'emergency access'; Exclude = @{ excludeGroups = @('breakglass') }; Expected = 'Pass'; Says = '^Yes' }
        ) {
            $everyone = @{ includeUsers = @('All'); excludeGroups = @('breakglass') }
            $high = Get-TestPolicy -Name 'High' -Users $everyone -Conditions @{ signInRiskLevels = @('high') }
            $medium = Get-TestPolicy -Name 'Medium' -Users (@{ includeUsers = @('All') } + $Exclude) -Conditions @{ signInRiskLevels = @('medium') }
            $row = Get-AudienceResult -CheckId 'CA-SIGNINRISK-001' -CaPolicy $high, $medium
            $row.Status | Should -Be $Expected
            $row.CurrentValue | Should -Match $Says
        }

        It 'does not count a medium-risk policy whose control Graph did not name' {
            $high = Get-TestPolicy -Name 'High' -Users @{ includeUsers = @('All') } -Conditions @{ signInRiskLevels = @('high') }
            $medium = Get-TestPolicy -Name 'Medium' -Users @{ includeUsers = @('All') } -Conditions @{ signInRiskLevels = @('medium') } -Grant 'unknownFutureValue'
            (Get-AudienceResult -CheckId 'CA-SIGNINRISK-001' -CaPolicy $high, $medium).Status | Should -Be 'Warning'
        }

        It 'names the apps that a separate medium-risk policy leaves out' {
            $high = Get-TestPolicy -Name 'High' -Users @{ includeUsers = @('All') } -Conditions @{ signInRiskLevels = @('high') }
            $medium = Get-TestPolicy -Name 'Medium' -Users @{ includeUsers = @('All') } -Conditions @{ signInRiskLevels = @('medium'); applications = @{ includeApplications = @('All'); excludeApplications = @('app1') } }
            (Get-AudienceResult -CheckId 'CA-SIGNINRISK-001' -CaPolicy $high, $medium).CurrentValue | Should -Match 'Medium excludes 1 app\(s\)'
        }

        It 'does not let a policy with no effect hide one that works' {
            $works = Get-TestPolicy -Name 'Works' -Users @{ includeUsers = @('All') } -Conditions @{ userRiskLevels = @('high') }
            $idle = Get-TestPolicy -Name 'Idle' -Users @{ includeUsers = @('All') } -Conditions @{ userRiskLevels = @('low') }
            $row = Get-AudienceResult -CheckId 'CA-USERRISK-001' -CaPolicy $idle, $works
            $row.Status | Should -Be 'Pass'
            $row.CurrentValue | Should -Match '^Yes \(1 policy: Works\)'
        }
    }

    Context 'CA-LOCKOUT-001' {
        It '<Expected> when a block policy <Case>' -ForEach @(
            @{ Case = 'excludes nobody'; Expected = 'Fail'; Users = @{ includeUsers = @('All') } }
            @{ Case = 'excludes only a deleted account'; Expected = 'Fail'; Users = @{ includeUsers = @('All'); excludeUsers = @('gone') } }
            @{ Case = 'excludes an ordinary account'; Expected = 'Warning'; Users = @{ includeUsers = @('All'); excludeUsers = @('user1') } }
            @{ Case = 'excludes an emergency access account'; Expected = 'Pass'; Users = @{ includeUsers = @('All'); excludeUsers = @('bg1') } }
            @{ Case = 'excludes a group with an emergency access account'; Expected = 'Pass'; Users = @{ includeUsers = @('All'); excludeGroups = @('breakglass') } }
            @{ Case = 'targets selected users'; Expected = 'Pass'; Users = @{ includeUsers = @('user1') } }
        ) {
            $row = Get-AudienceResult -CheckId 'CA-LOCKOUT-001' -CaPolicy (Get-TestPolicy 'Allowed countries only' $Users @{ locations = @{ includeLocations = @('All'); excludeLocations = @('home') } } 'block')
            $row.Status | Should -Be $Expected
            if ($Expected -ne 'Pass') { $row.CurrentValue | Should -BeLike '*Allowed countries only*' }
        }

        It 'ignores a block policy limited to <Case>' -ForEach @(
            @{ Case = 'legacy clients'; Conditions = @{ clientAppTypes = @('exchangeActiveSync', 'other') } }
            @{ Case = 'device code flow'; Conditions = @{ authenticationFlows = @{ transferMethods = 'deviceCodeFlow' } } }
            @{ Case = 'risky sign-ins'; Conditions = @{ signInRiskLevels = @('high') } }
            @{ Case = 'named platforms'; Conditions = @{ platforms = @{ includePlatforms = @('linux') } } }
        ) {
            $row = Get-AudienceResult -CheckId 'CA-LOCKOUT-001' -CaPolicy (Get-TestPolicy 'Narrow' @{ includeUsers = @('All') } $Conditions 'block')
            $row.Status | Should -Be 'Pass'
        }

        It 'is Unknown when the excluded group can not be read' {
            $row = Get-AudienceResult -CheckId 'CA-LOCKOUT-001' -DenyUri '*groups/breakglass/*' -CaPolicy (Get-TestPolicy 'Allowed countries only' @{ includeUsers = @('All'); excludeGroups = @('breakglass') } @{} 'block')
            $row.Status | Should -Be 'Unknown'
        }

        It 'does not read accounts when no policy needs them' {
            $null = Get-AudienceResult -CheckId 'CA-LOCKOUT-001' -CaPolicy (Get-TestPolicy 'MFA' @{ includeUsers = @('All') })
            Should -Invoke Invoke-MgGraphRequest -Times 0 -Exactly -ParameterFilter { $Uri -like '*accountEnabled eq true*' }
        }
    }
}

Describe 'Get-CASecurityConfig - policies must give the protection they name (#1424)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        # Directory roles that CIS Microsoft 365 v6.0.1 names in 5.2.2.1, 5.2.2.4 and 5.2.2.5
        $script:cisRoles = @(
            '9b895d92-2cd3-44c7-9d02-a6ac2d5ea5c3'  # Application Administrator
            'c4e39bd9-1100-46d3-8c65-fb160da0071f'  # Authentication Administrator
            'b0f54661-2d74-4c50-afa3-1ec803f12efe'  # Billing Administrator
            '158c047a-c907-4556-b7ef-446551a6b5f7'  # Cloud Application Administrator
            'b1be1c3e-b65d-4f19-8427-f6fa0d97feb9'  # Conditional Access Administrator
            '29232cdf-9323-42fd-ade2-1d097af3e4de'  # Exchange Administrator
            '62e90394-69f5-4237-9190-012177145e10'  # Global Administrator
            'f2ef992c-3afb-46b9-b7cf-a126ee74c451'  # Global Reader
            '729827e3-9c14-49f7-bb1b-9608f156bbb8'  # Helpdesk Administrator
            '966707d0-3269-4727-9be2-8c3a10f19b9d'  # Password Administrator
            '7be44c8a-adaf-4e2a-84d6-ab2649e08a13'  # Privileged Authentication Administrator
            'e8611ab8-c189-46e8-94e1-60213ab1f814'  # Privileged Role Administrator
            '194ae4cb-b126-40b2-bd5b-6091b380977d'  # Security Administrator
            'f28a1f50-f6e7-4571-818b-6a12f2af6b6c'  # SharePoint Administrator
            'fe930be7-5e62-47db-91af-98c3a49a38b1'  # User Administrator
        )
        $script:globalAdmin = '62e90394-69f5-4237-9190-012177145e10'
        $script:billingAdmin = 'b0f54661-2d74-4c50-afa3-1ec803f12efe'

        # A policy in the shape Graph returns: all users, all apps and MFA unless told otherwise.
        function New-CaFixture {
            param([string]$Name = 'Fixture', [string[]]$Roles, [string[]]$Users, [string[]]$Apps = @('All'), [string[]]$UserActions = @(),
                  [string[]]$ExcludeGroups = @(), [string[]]$Grant = @('mfa'), [string]$Operator = 'OR', $Strength, $Session)
            if (-not $Roles -and -not $Users) { $Users = @('All') }
            @{
                id = $Name; displayName = $Name; state = 'enabled'
                conditions = @{
                    users = @{ includeUsers = @($Users); includeRoles = @($Roles); includeGroups = @(); excludeUsers = @(); excludeGroups = $ExcludeGroups; excludeRoles = @() }
                    applications = @{ includeApplications = $Apps; excludeApplications = @(); includeUserActions = $UserActions }
                    clientAppTypes = @('all')
                }
                grantControls = @{ operator = $Operator; builtInControls = $Grant; termsOfUse = @(); customAuthenticationFactors = @(); authenticationStrength = $Strength }
                sessionControls = $Session
            }
        }

        function Get-CaRow {
            # Not named Policy: the collector runs in this scope and would inherit the type.
            param([hashtable[]]$CaPolicy, [string]$CheckId)
            $script:fixturePolicies = $CaPolicy
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') { return @{ isEnabled = $false } }
                if ($Uri -like '*conditionalAccess/policies*') { return @{ value = @($script:fixturePolicies) } }
                return @{ value = @() }
            }
            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            $null = . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CASecurityConfig.ps1"
            $settings | Where-Object { $_.CheckId -like "$CheckId.*" }
        }
        function New-SessionControl {
            param($Value, [string]$Type, [string]$Interval = 'timeBased', [string]$Browser = 'never')
            @{
                signInFrequency   = @{ isEnabled = $true; value = $Value; type = $Type; frequencyInterval = $Interval }
                persistentBrowser = @{ isEnabled = $true; mode = $Browser }
            }
        }
        $script:resistant = @{ id = '00000000-0000-0000-0000-000000000004'; displayName = 'Phishing-resistant MFA'; allowedCombinations = @('windowsHelloForBusiness', 'fido2', 'x509CertificateMultiFactor') }
    }
    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }

    Context 'when a policy covers only some administrator roles' {
        BeforeAll {
            # What each check needs besides the roles
            $script:adminChecks = @{
                'CA-MFA-ADMIN-001'   = @{}
                'CA-SIGNIN-FREQ-001' = @{ Session = New-SessionControl -Value 4 -Type 'hours' }
                'CA-PHISHRES-001'    = @{ Grant = @(); Strength = $script:resistant }
            }
        }

        It '<_> fails when Global Administrator is left out' -ForEach 'CA-MFA-ADMIN-001', 'CA-SIGNIN-FREQ-001', 'CA-PHISHRES-001' {
            $need = $script:adminChecks[$_]
            $row = Get-CaRow -CheckId $_ -CaPolicy (New-CaFixture -Roles $script:billingAdmin @need)
            $row.Status | Should -Be 'Fail'
            $row.CurrentValue | Should -Match 'Global Administrator'
        }

        It '<_> warns and names the roles when only Global Administrator is covered' -ForEach 'CA-MFA-ADMIN-001', 'CA-SIGNIN-FREQ-001', 'CA-PHISHRES-001' {
            $need = $script:adminChecks[$_]
            $row = Get-CaRow -CheckId $_ -CaPolicy (New-CaFixture -Roles $script:globalAdmin @need)
            $row.Status | Should -Be 'Warning'
            $row.CurrentValue | Should -Match '14 of 15'
            $row.CurrentValue | Should -Match 'Security Administrator'
        }

        It 'says why a policy counts only in part when roles are missing' {
            $row = Get-CaRow -CheckId 'CA-MFA-ADMIN-001' -CaPolicy (New-CaFixture -Name 'One app' -Roles $script:globalAdmin -Apps 'app1')
            $row.CurrentValue | Should -Match 'Policies: One app \(targets selected apps only\)$'
        }

        It 'names the role that only a policy with an exclusion covers' {
            $globalReader = 'f2ef992c-3afb-46b9-b7cf-a126ee74c451'
            $template = New-CaFixture -Name 'Template' -Roles ($script:cisRoles | Where-Object { $_ -ne $globalReader })
            $row = Get-CaRow -CheckId 'CA-MFA-ADMIN-001' -CaPolicy $template, (New-CaFixture -Name 'Everyone' -ExcludeGroups 'g1')
            $row.CurrentValue | Should -Match '^Enabled with exclusions for 1 of 15 administrator roles \(Global Reader\)'
            $row.Remediation | Should -Match 'add these roles to a policy that covers every sign-in'
        }

        It '<_> names the role that only a limited policy covers' -ForEach 'CA-MFA-ADMIN-001', 'CA-SIGNIN-FREQ-001', 'CA-PHISHRES-001' {
            # Microsoft's template for administrators has every CIS role except Global Reader
            $need = $script:adminChecks[$_]
            $globalReader = 'f2ef992c-3afb-46b9-b7cf-a126ee74c451'
            $template = New-CaFixture -Name 'Template' -Roles ($script:cisRoles | Where-Object { $_ -ne $globalReader }) @need
            $oneApp = New-CaFixture -Name 'One app' -Apps 'app1' @need
            $row = Get-CaRow -CheckId $_ -CaPolicy $template, $oneApp
            $row.Status | Should -Be 'Review'
            $row.CurrentValue | Should -Match '^Enabled with limited scope for 1 of 15 administrator roles \(Global Reader\)'
            $row.Remediation | Should -Match 'add these roles to a policy that covers every sign-in'
        }

        It '<_> passes when two policies cover all the roles together' -ForEach 'CA-MFA-ADMIN-001', 'CA-SIGNIN-FREQ-001', 'CA-PHISHRES-001' {
            $need = $script:adminChecks[$_]
            $one = New-CaFixture -Name 'One' -Roles $script:cisRoles[0..6] @need
            $two = New-CaFixture -Name 'Two' -Roles $script:cisRoles[7..14] @need
            (Get-CaRow -CheckId $_ -CaPolicy $one, $two).Status | Should -Be 'Pass'
        }

        It '<_> passes with a policy for all users' -ForEach 'CA-MFA-ADMIN-001', 'CA-SIGNIN-FREQ-001', 'CA-PHISHRES-001' {
            $need = $script:adminChecks[$_]
            (Get-CaRow -CheckId $_ -CaPolicy (New-CaFixture @need)).Status | Should -Be 'Pass'
        }

        It '<_> asks for a review when a group is excluded' -ForEach 'CA-MFA-ADMIN-001', 'CA-SIGNIN-FREQ-001', 'CA-PHISHRES-001' {
            $need = $script:adminChecks[$_]
            $row = Get-CaRow -CheckId $_ -CaPolicy (New-CaFixture -Roles $script:cisRoles -ExcludeGroups 'g1' @need)
            $row.Status | Should -Be 'Review'
            $row.CurrentValue | Should -Match 'excludes 1 group'
        }

        It '<_> fails when the policy covers only a user action, not an app' -ForEach 'CA-MFA-ADMIN-001', 'CA-SIGNIN-FREQ-001', 'CA-PHISHRES-001' {
            $need = $script:adminChecks[$_]
            $row = Get-CaRow -CheckId $_ -CaPolicy (New-CaFixture -Roles $script:cisRoles -Apps @() -UserActions 'urn:user:registersecurityinfo' @need)
            $row.Status | Should -Be 'Fail'
        }
    }

    It 'sign-in frequency of <Case> is <Expected>' -ForEach @(
        @{ Case = '365 days'; Value = 365; Type = 'days'; Expected = 'Fail' }
        @{ Case = '1 day'; Value = 1; Type = 'days'; Expected = 'Fail' }
        @{ Case = '5 hours'; Value = 5; Type = 'hours'; Expected = 'Fail' }
        @{ Case = '4 hours'; Value = 4; Type = 'hours'; Expected = 'Pass' }
        @{ Case = 'every time'; Interval = 'everyTime'; Expected = 'Pass' }
    ) {
        $session = New-SessionControl -Value $Value -Type $Type -Interval ($Interval ?? 'timeBased')
        $row = Get-CaRow -CheckId 'CA-SIGNIN-FREQ-001' -CaPolicy (New-CaFixture -Roles $script:cisRoles -Session $session)
        $row.Status | Should -Be $Expected
        if ($Expected -eq 'Fail') { $row.CurrentValue | Should -Match "$Value $($Type.TrimEnd('s'))" }
    }

    It 'authentication strength with <Case> is <Expected>' -ForEach @(
        @{ Case = 'the built-in MFA strength'; Strength = @{ id = '00000000-0000-0000-0000-000000000002'; displayName = 'Multifactor authentication'; allowedCombinations = @('fido2', 'password,sms') }; Expected = 'Fail' }
        @{ Case = 'the built-in MFA strength without its methods'; Strength = @{ id = '00000000-0000-0000-0000-000000000002' }; Expected = 'Fail' }
        @{ Case = 'the built-in passwordless strength without its methods'; Strength = @{ id = '00000000-0000-0000-0000-000000000003' }; Expected = 'Fail' }
        @{ Case = 'the built-in phishing-resistant strength'; Strength = @{ id = '00000000-0000-0000-0000-000000000004'; displayName = 'Phishing-resistant MFA' }; Expected = 'Pass' }
        @{ Case = 'a custom strength that allows only security keys'; Strength = @{ id = 'custom'; displayName = 'Keys'; allowedCombinations = @('fido2') }; Expected = 'Pass' }
        @{ Case = 'a custom strength that also allows push'; Strength = @{ id = 'custom'; displayName = 'Mixed'; allowedCombinations = @('fido2', 'password,microsoftAuthenticatorPush') }; Expected = 'Fail' }
        @{ Case = 'a custom strength whose methods were not returned'; Strength = @{ id = 'custom'; displayName = 'Opaque' }; Expected = 'Unknown' }
        @{ Case = 'the phishing-resistant strength or a compliant device'; Strength = @{ id = '00000000-0000-0000-0000-000000000004' }; Grant = @('compliantDevice'); Expected = 'Fail' }
    ) {
        $row = Get-CaRow -CheckId 'CA-PHISHRES-001' -CaPolicy (New-CaFixture -Roles $script:cisRoles -Grant @($Grant | Where-Object { $_ }) -Strength $Strength)
        $row.Status | Should -Be $Expected
    }

    It 'an authentication strength that was not read does not hide <Case>' -ForEach @(
        @{ Case = 'a policy that covers everyone'; Other = @{}; Expected = 'Pass' }
        @{ Case = 'roles that no policy covers'; Other = @{ Roles = '62e90394-69f5-4237-9190-012177145e10' }; Expected = 'Warning' }
    ) {
        $proven = New-CaFixture -Name 'Proven' -Grant @() -Strength $script:resistant @Other
        $opaque = New-CaFixture -Name 'Opaque' -Roles $script:billingAdmin -Grant @() -Strength @{ id = 'custom'; displayName = 'Opaque' }
        (Get-CaRow -CheckId 'CA-PHISHRES-001' -CaPolicy $opaque, $proven).Status | Should -Be $Expected
    }

    It 'managed device with <Case> is <Expected>' -ForEach @(
        @{ Case = 'one user'; With = @{ Users = 'u1'; Grant = 'compliantDevice' }; Expected = 'Warning'; Says = 'selected users only' }
        @{ Case = 'MFA as an alternative'; With = @{ Grant = 'mfa', 'compliantDevice' }; Expected = 'Fail'; Says = 'other control' }
        @{ Case = 'one app'; With = @{ Apps = 'app1'; Grant = 'compliantDevice' }; Expected = 'Review'; Says = 'selected apps only' }
        @{ Case = 'an excluded group'; With = @{ ExcludeGroups = 'g1'; Grant = 'compliantDevice' }; Expected = 'Review'; Says = 'excludes 1 group' }
        @{ Case = 'compliant or hybrid joined for everyone'; With = @{ Grant = 'compliantDevice', 'domainJoinedDevice' }; Expected = 'Pass'; Says = 'Yes' }
        @{ Case = 'MFA and a compliant device for everyone'; With = @{ Grant = 'mfa', 'compliantDevice'; Operator = 'AND' }; Expected = 'Pass'; Says = 'Yes' }
    ) {
        $row = Get-CaRow -CheckId 'CA-DEVICE-001' -CaPolicy (New-CaFixture @With)
        $row.Status | Should -Be $Expected
        $row.CurrentValue | Should -Match $Says
    }

    It 'managed device for security info registration with <Case> is <Expected>' -ForEach @(
        @{ Case = 'one user'; With = @{ Users = 'u1'; Grant = 'compliantDevice' }; Expected = 'Warning'; Says = 'selected users only' }
        @{ Case = 'MFA as an alternative'; With = @{ Grant = 'mfa', 'compliantDevice' }; Expected = 'Fail'; Says = 'other control' }
        @{ Case = 'an excluded group'; With = @{ ExcludeGroups = 'g1'; Grant = 'compliantDevice' }; Expected = 'Review'; Says = 'excludes 1 group' }
        @{ Case = 'compliant or hybrid joined for everyone'; With = @{ Grant = 'compliantDevice', 'domainJoinedDevice' }; Expected = 'Pass'; Says = 'Yes' }
    ) {
        $row = Get-CaRow -CheckId 'CA-DEVICE-002' -CaPolicy (New-CaFixture -Apps @() -UserActions 'urn:user:registersecurityinfo' @With)
        $row.Status | Should -Be $Expected
        $row.CurrentValue | Should -Match $Says
    }
}

Describe 'Risk signals: insider risk (#1214) and AI agents (#1485)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-MgContext { @{ TenantId = 'offline'; Environment = $script:signalCloud } }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"

        function Get-SignalResult {
            param(
                [string]$CheckId, [hashtable[]]$CaPolicy = @(), [string]$DenyUri = 'none', [string]$Cloud = 'Global',
                [string[]]$Plan = @('AAD_PREMIUM_P2', 'INSIDER_RISK', 'AGENT_365')
            )
            $script:signalPolicies = $CaPolicy
            $script:signalDeny = $DenyUri
            $script:signalCloud = $Cloud
            $script:signalPlans = $Plan
            . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CASecurityConfig.ps1" 3>$null | Where-Object { $_.CheckId -like "$CheckId*" }
        }
        function Get-InsiderPolicy {
            param([string]$Level = 'elevated', [string]$State = 'enabled', [string[]]$Grant = 'block', [hashtable]$Users = @{ includeUsers = @('All') }, [hashtable]$More = @{})
            $conditions = @{ users = $Users; applications = @{ includeApplications = @('All') }; clientAppTypes = @('all'); insiderRiskLevels = $Level }
            foreach ($key in $More.Keys) { $conditions[$key] = $More[$key] }
            @{ id = 'insider'; displayName = 'Insider'; state = $State; conditions = $conditions; grantControls = @{ operator = 'OR'; builtInControls = @($Grant) } }
        }
        function Get-AgentPolicy {
            param([string]$Level = 'high', [string]$State = 'enabled', [string[]]$Grant = 'block', [string[]]$Agent = 'All', [string[]]$Except = @(), [string[]]$App = 'All')
            @{
                id = 'agent'; displayName = 'Agents'; state = $State
                conditions = @{
                    clientApplications = @{ includeAgentIdServicePrincipals = @($Agent); excludeAgentIdServicePrincipals = @($Except) }
                    applications = @{ includeApplications = @($App) }; agentIdRiskLevels = $Level
                }
                grantControls = @{ operator = 'OR'; builtInControls = @($Grant) }
            }
        }

        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like $script:signalDeny) { throw 'Response status code does not indicate success: Forbidden (Forbidden).' }
            switch -Wildcard ($Uri) {
                '*identitySecurityDefaultsEnforcementPolicy*' { return @{ isEnabled = $false } }
                '*conditionalAccess/policies*' { return @{ value = @($script:signalPolicies) } }
                '*subscribedSkus*' { return @{ value = @(
                    @{ capabilityStatus = 'Enabled'; servicePlans = @($script:signalPlans | ForEach-Object { @{ servicePlanName = $_; provisioningStatus = 'Success' } }) }
                    @{ capabilityStatus = 'Suspended'; servicePlans = @(@{ servicePlanName = 'AAD_PREMIUM_P2'; provisioningStatus = 'Success' }) }
                ) } }
                default { return @{ value = @() } }
            }
        }
    }
    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }

    Context 'CA-INSIDERRISK-001' {
        It 'names the exceptions next to the other gaps' {
            $row = Get-SignalResult 'CA-INSIDERRISK-001' (Get-InsiderPolicy -State 'enabledForReportingButNotEnforced' -Users @{ includeUsers = @('All'); excludeUsers = @('one') })
            $row.Status | Should -Be 'Warning'
            $row.CurrentValue | Should -Match '\(report-only, excludes 1 user\)$'
        }

        It 'passes for an enabled block on elevated risk, and names what it leaves out' {
            $row = Get-SignalResult 'CA-INSIDERRISK-001' (Get-InsiderPolicy -Level 'moderate,elevated')
            $row.Status | Should -Be 'Pass'
            $row.CurrentValue | Should -Be 'Yes (1 policy: Insider)'
            $row = Get-SignalResult 'CA-INSIDERRISK-001' (Get-InsiderPolicy -Users @{ includeUsers = @('All'); excludeGroups = @('breakglass') })
            $row.Status | Should -Be 'Pass'
            $row.CurrentValue | Should -Be 'Yes (1 policy: Insider, which excludes 1 group)'
        }

        It 'warns when the policy <Text>' -ForEach @(
            @{ Text = 'report-only'; Change = @{ State = 'enabledForReportingButNotEnforced' } }
            @{ Text = 'does not block access or require a managed device'; Change = @{ Grant = 'mfa' } }
            @{ Text = 'targets selected users only'; Change = @{ Users = @{ includeGroups = @('leavers') } } }
            @{ Text = 'also requires user or sign-in risk'; Change = @{ More = @{ userRiskLevels = @('high') } } }
        ) {
            $row = Get-SignalResult 'CA-INSIDERRISK-001' (Get-InsiderPolicy @Change)
            $row.Status | Should -Be 'Warning'
            $row.CurrentValue | Should -BeLike "*Insider ($Text)"
        }

        It 'fails without a policy for elevated risk' {
            (Get-SignalResult 'CA-INSIDERRISK-001').Status | Should -Be 'Fail'
            (Get-SignalResult 'CA-INSIDERRISK-001' (Get-InsiderPolicy -Level 'minor')).Status | Should -Be 'Fail'
            (Get-SignalResult 'CA-INSIDERRISK-001' (Get-InsiderPolicy -State 'disabled')).Status | Should -Be 'Fail'
        }

        It 'is not licensed when <Missing> is missing' -ForEach @(
            @{ Missing = 'Entra ID P2'; Plan = @('INSIDER_RISK') }
            @{ Missing = 'Insider Risk Management'; Plan = @('AAD_PREMIUM_P2') }
        ) {
            (Get-SignalResult 'CA-INSIDERRISK-001' -Plan $Plan).Status | Should -Be 'NotLicensed'
        }

        It 'does not call it missing when the licenses or the policies are unreadable' {
            (Get-SignalResult 'CA-INSIDERRISK-001' -DenyUri '*subscribedSkus*').Status | Should -Be 'Unknown'
            (Get-SignalResult 'CA-INSIDERRISK-001' (Get-InsiderPolicy) -DenyUri '*subscribedSkus*').Status | Should -Be 'Pass'
            (Get-SignalResult 'CA-INSIDERRISK-001' -DenyUri '*v1.0/identity/conditionalAccess/policies*').Status | Should -Be 'Unknown'
        }

        It 'keeps an insider risk policy out of the checks for every sign-in' {
            (Get-SignalResult 'CA-LOCKOUT-001' (Get-InsiderPolicy)).Status | Should -Be 'Pass'
            $row = Get-SignalResult 'CA-MFA-ALL-001' (Get-InsiderPolicy -Grant 'mfa')
            $row.Status | Should -Be 'Review'
            $row.CurrentValue | Should -BeLike '*requires specific risk levels*'
        }
    }

    Context 'CA-AGENTRISK-001' {
        It 'passes for an enabled block on all agents at high risk' {
            (Get-SignalResult 'CA-AGENTRISK-001' (Get-AgentPolicy)).Status | Should -Be 'Pass'
            (Get-SignalResult 'CA-AGENTRISK-001' (Get-AgentPolicy -Level 'medium,high')).Status | Should -Be 'Pass'
        }

        It 'warns when the policy <Text>' -ForEach @(
            @{ Text = 'report-only'; Change = @{ State = 'enabledForReportingButNotEnforced' } }
            @{ Text = 'targets selected agents only'; Change = @{ Agent = 'agent-1' } }
            @{ Text = 'excludes 1 agent'; Change = @{ Except = 'agent-1' } }
            @{ Text = 'targets selected apps only'; Change = @{ App = 'app-1' } }
        ) {
            $row = Get-SignalResult 'CA-AGENTRISK-001' (Get-AgentPolicy @Change)
            $row.Status | Should -Be 'Warning'
            $row.CurrentValue | Should -BeLike "*Agents ($Text)"
        }

        It 'counts a policy that blocks every agent, whatever the risk' {
            (Get-SignalResult 'CA-AGENTRISK-001' (Get-AgentPolicy -Level '')).Status | Should -Be 'Pass'
            (Get-SignalResult 'CA-AGENTRISK-001' (Get-AgentPolicy -Level '' -Except 'approved')).Status | Should -Be 'Warning'
        }

        It 'fails without a policy for high agent risk' {
            (Get-SignalResult 'CA-AGENTRISK-001').Status | Should -Be 'Fail'
            (Get-SignalResult 'CA-AGENTRISK-001' (Get-AgentPolicy -Level 'low')).Status | Should -Be 'Fail'
        }

        It 'does not call the policy, or one for guests, a policy without a target' {
            $guests = Get-InsiderPolicy -Users @{ includeUsers = @(); includeGuestsOrExternalUsers = @{ guestOrExternalUserTypes = 'b2bCollaborationGuest' } }
            (Get-SignalResult 'CA-FALLBACK-001' (Get-AgentPolicy), $guests).Status | Should -Be 'Pass'
            $empty = Get-InsiderPolicy -Users @{ includeUsers = @('None') } -More @{ agents = @{ includeAgentUsers = @() }; clientApplications = @{ includeServicePrincipals = @() } }
            (Get-SignalResult 'CA-FALLBACK-001' $empty).Status | Should -Be 'Warning'
        }

        It 'is not licensed without Agent 365, and not applicable in GCC High' {
            (Get-SignalResult 'CA-AGENTRISK-001' -Plan 'AAD_PREMIUM_P2').Status | Should -Be 'NotLicensed'
            (Get-SignalResult 'CA-AGENTRISK-001' -Cloud 'USGov').Status | Should -Be 'NotApplicable'
        }

        It 'is unknown when the beta policies or the licenses are unreadable' {
            (Get-SignalResult 'CA-AGENTRISK-001' (Get-AgentPolicy) -DenyUri '*beta/identity*').Status | Should -Be 'Unknown'
            (Get-SignalResult 'CA-AGENTRISK-001' -DenyUri '*subscribedSkus*').Status | Should -Be 'Unknown'
        }
    }
}
