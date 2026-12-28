BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'EntraPasswordAuthChecks' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function global:Get-MgContext {
            return @{ TenantId = 'test-tenant-id' }
        }

        Mock Import-Module { }

        Mock Invoke-MgGraphRequest {
            param($Method, $Uri, $Headers, $ErrorAction)
            switch -Wildcard ($Uri) {
                '*/identitySecurityDefaultsEnforcementPolicy' {
                    return @{ isEnabled = $false }
                }
                '*/identity/conditionalAccess/policies' {
                    return @{ value = @(
                        @{
                            id           = 'ca-1'
                            displayName  = 'Require MFA for all users'
                            state        = 'enabled'
                            conditions   = @{
                                users            = @{ includeUsers = @('All') }
                                clientAppTypes   = @()
                                applications     = @{ includeApplications = @() }
                            }
                            grantControls = @{ builtInControls = @('mfa') }
                        }
                        @{
                            id           = 'ca-2'
                            displayName  = 'Block legacy auth'
                            state        = 'enabled'
                            conditions   = @{
                                users          = @{ includeUsers = @('All') }
                                clientAppTypes = @('exchangeActiveSync', 'other')
                                applications   = @{ includeApplications = @() }
                            }
                            grantControls = @{ builtInControls = @('block') }
                        }
                        @{
                            id           = 'ca-3'
                            displayName  = 'Admin MFA'
                            state        = 'enabled'
                            conditions   = @{
                                users          = @{ includeRoles = @('62e90394-69f5-4237-9190-012177145e10') }
                                clientAppTypes = @()
                                applications   = @{ includeApplications = @() }
                            }
                            grantControls = @{ builtInControls = @('mfa') }
                        }
                        @{
                            id           = 'ca-4'
                            displayName  = 'Azure Management MFA'
                            state        = 'enabled'
                            conditions   = @{
                                users          = @{ includeUsers = @('All') }
                                clientAppTypes = @()
                                applications   = @{ includeApplications = @('797f4846-ba00-4fd7-ba43-dac1f8f63013') }
                            }
                            grantControls = @{ builtInControls = @('mfa') }
                        }
                    )}
                }
                '*/policies/authenticationMethodsPolicy' {
                    return @{
                        authenticationMethodConfigurations = @(
                            @{
                                id    = 'MicrosoftAuthenticator'
                                state = 'enabled'
                                '@odata.type' = '#microsoft.graph.microsoftAuthenticatorAuthenticationMethodConfiguration'
                                # Modern Graph shape: number matching has been enforced tenant-wide
                                # since May 2023, so Graph no longer returns numberMatchingRequiredState
                                # under featureSettings. Only the admin-controllable context toggles remain.
                                featureSettings = @{
                                    displayAppInformationRequiredState = @{ state = 'enabled' }
                                    companionAppAllowedState           = @{ state = 'disabled' }
                                }
                            }
                            @{ id = 'Sms'; state = 'disabled'; '@odata.type' = '#microsoft.graph.smsAuthenticationMethodConfiguration' }
                            @{ id = 'Voice'; state = 'disabled'; '@odata.type' = '#microsoft.graph.voiceAuthenticationMethodConfiguration' }
                            @{ id = 'Email'; state = 'disabled'; '@odata.type' = '#microsoft.graph.emailAuthenticationMethodConfiguration' }
                            @{ id = 'TemporaryAccessPass'; state = 'enabled'; isUsableOnce = $true; '@odata.type' = '#microsoft.graph.temporaryAccessPassAuthenticationMethodConfiguration' }
                        )
                        registrationEnforcement = @{
                            authenticationMethodsRegistrationCampaign = @{
                                state          = 'enabled'
                                includeTargets = @( @{ id = 'all_users'; targetType = 'group' } )
                            }
                        }
                        policyMigrationState             = 'migrationComplete'
                        reportSuspiciousActivitySettings = @{ state = 'enabled' }
                        # Modern Graph shape: system-preferred MFA is GA and default-on, so Graph
                        # omits systemCredentialPreferences unless it has been explicitly changed.
                    }
                }
                '*/v1.0/groupSettings' {
                    return @{ value = @(
                        @{
                            displayName = 'Password Rule Settings'
                            values      = @(
                                @{ name = 'EnableBannedPasswordCheck'; value = 'True' }
                                @{ name = 'BannedPasswordList'; value = 'password1,letmein,welcome1' }
                                @{ name = 'LockoutThreshold'; value = '10' }
                                @{ name = 'LockoutDurationInSeconds'; value = '120' }
                                @{ name = 'EnableBannedPasswordCheckOnPremises'; value = 'True' }
                            )
                        }
                        @{
                            displayName = 'Group.Unified'
                            values      = @(
                                @{ name = 'EnableGroupCreation'; value = 'false' }
                            )
                        }
                    )}
                }
                '*/v1.0/domains' {
                    return @{ value = @(
                        @{ id = 'contoso.com'; isVerified = $true; passwordValidityPeriodInDays = 2147483647 }
                        @{ id = 'expiring.contoso.com'; isVerified = $true; passwordValidityPeriodInDays = 90 }
                        @{ id = 'federated.contoso.com'; isVerified = $true; authenticationType = 'Federated'; passwordValidityPeriodInDays = $null }
                        @{ id = 'unverified.contoso.com'; isVerified = $false; passwordValidityPeriodInDays = $null }
                    )}
                }
                '*/beta/organization' {
                    return @{ value = @(
                        @{ onPremisesSyncEnabled = $false; onPremisesLastPasswordSyncDateTime = $null }
                    )}
                }
                '*/beta/reports/authenticationMethods/userRegistrationDetails*' {
                    return @{ value = @() }
                }
                '*/v1.0/policies/authorizationPolicy' {
                    return @{ allowedToUseSSPR = $false }
                }
                default {
                    return @{ value = @() }
                }
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"

        $ctx            = Initialize-SecurityConfig
        $settings       = $ctx.Settings
        $checkIdCounter = $ctx.CheckIdCounter

        function Add-Setting {
            param([string]$Category, [string]$Setting, [string]$CurrentValue,
                  [string]$RecommendedValue, [string]$Status,
                  [string]$CheckId = '', [string]$Remediation = '')
            Add-SecuritySetting -Settings $settings -CheckIdCounter $checkIdCounter `
                -Category $Category -Setting $Setting -CurrentValue $CurrentValue `
                -RecommendedValue $RecommendedValue -Status $Status `
                -CheckId $CheckId -Remediation $Remediation
        }

        $sspr       = $null
        $orgSettings = $null
        $pwSettings  = $null

        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraPasswordAuthChecks.ps1"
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
        $validStatuses = @('Pass', 'Fail', 'Warning', 'Review', 'Info', 'NotApplicable')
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

    It 'Auth method registration campaign passes when enabled' {
        $check = $settings | Where-Object { $_.Setting -eq 'Auth Method Registration Campaign' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
        $check.CheckId | Should -BeLike 'ENTRA-SSPR-001*' -Because 'ENTRA-MFA-001 says who can use MFA (#1444)'
    }

    It 'SMS authentication passes when disabled' {
        $check = $settings | Where-Object { $_.Setting -eq 'SMS Authentication' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Email OTP authentication passes when disabled' {
        $check = $settings | Where-Object { $_.Setting -eq 'Email OTP Authentication' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Authenticator fatigue protection passes when both enabled' {
        $check = $settings | Where-Object { $_.Setting -eq 'Authenticator Fatigue Protection' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'System-preferred MFA passes when enabled' {
        $check = $settings | Where-Object { $_.Setting -eq 'System-Preferred MFA' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Authentication methods policy migration passes when complete (#1121)' {
        $check = $settings | Where-Object { $_.Setting -eq 'Authentication Methods Policy Migration' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
        $check.CheckId | Should -BeLike 'ENTRA-AUTHMETHOD-005*'
    }

    It 'Report suspicious activity passes when enabled (#1121)' {
        $check = $settings | Where-Object { $_.Setting -eq 'Report Suspicious Activity' }
        $check.Status | Should -Be 'Pass'
        $check.CheckId | Should -BeLike 'ENTRA-AUTHMETHOD-006*'
    }

    It 'Temporary Access Pass passes when enabled and single-use (#1121)' {
        ($settings | Where-Object { $_.Setting -eq 'Temporary Access Pass Enabled' }).Status | Should -Be 'Pass'
        ($settings | Where-Object { $_.Setting -eq 'Temporary Access Pass Single-Use' }).Status | Should -Be 'Pass'
    }

    It 'SSPR for administrator accounts passes when turned off (#1121)' {
        $check = $settings | Where-Object { $_.Setting -eq 'SSPR for Administrator Accounts' }
        $check.Status | Should -Be 'Pass'
        $check.CheckId | Should -BeLike 'ENTRA-SSPR-002*'
    }

    It 'Password expiration is one finding that names each domain, the worst value first (#1453)' {
        $check = @($settings | Where-Object { $_.Setting -like 'Password Expiration*' })
        $check.Count | Should -Be 1
        $check[0].Status | Should -Be 'Fail'
        $check[0].CurrentValue | Should -Be '90 days: expiring.contoso.com; Not returned by Graph (Federated domain): federated.contoso.com; Never expires: contoso.com'
    }

    It 'Password expiration skips unverified domains' {
        ($settings | Where-Object { $_.Setting -eq 'Password Expiration' }).CurrentValue | Should -Not -Match 'unverified'
    }

    It 'Custom banned password list passes when enforced' {
        $check = $settings | Where-Object { $_.Setting -eq 'Custom Banned Password List Enforced' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Security defaults do not apply, and are not recommended, when Conditional Access is in use (#1445)' {
        $check = $settings | Where-Object { $_.Setting -eq 'Security Defaults Enabled' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'NotApplicable' -Because 'the gap analysis judges whether the policies cover the same ground'
        $check.CurrentValue | Should -Match 'Conditional Access is in use \(\d+ enabled policies\)'
        $check.Remediation | Should -Match 'Leave Security Defaults off'
        $check.Remediation | Should -Not -Match 'IsEnabled \$true'
    }

    It 'Security defaults gap analysis requires verification of apparent CA coverage' {
        $check = $settings | Where-Object { $_.Setting -eq 'Security Defaults Gap Analysis' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Review'
    }

    It 'passes lockout duration, group creation and companion app checks when configured (#1150)' {
        ($settings | Where-Object { $_.Setting -eq 'Smart Lockout Duration' }).Status | Should -Be 'Pass'
        ($settings | Where-Object { $_.Setting -eq 'Smart Lockout Duration' }).CurrentValue | Should -Be '120 seconds'
        ($settings | Where-Object { $_.Setting -eq 'Microsoft 365 Group Creation Restricted' }).Status | Should -Be 'Pass'
        ($settings | Where-Object { $_.Setting -eq 'Authenticator on Companion Apps Disabled' }).Status | Should -Be 'Pass'
    }

    It 'emits the four SSPR manual checks as Review (#1151)' {
        $sspr = @($settings | Where-Object { $_.CheckId -match '^ENTRA-SSPR-00[4-7]' })
        $sspr.Count | Should -Be 4
        @($sspr | Where-Object Status -NE 'Review').Count | Should -Be 0
    }

    It 'All checks use ENTRA- prefix' {
        $withCheckId = $settings | Where-Object { $_.CheckId -and $_.CheckId.Trim() -ne '' }
        foreach ($s in $withCheckId) {
            $s.CheckId | Should -Match '^ENTRA-' `
                -Because "CheckId '$($s.CheckId)' should start with ENTRA-"
        }
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgContext -ErrorAction SilentlyContinue
        Remove-Item Function:\Add-Setting -ErrorAction SilentlyContinue
    }
}

Describe 'EntraPasswordAuthChecks - Modern schema with disabled states' {
    # Guards the #998/#999 fix against over-loosening: when Graph explicitly returns a
    # disabled state (rather than omitting the property), the checks must still Fail.
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function global:Get-MgContext {
            return @{ TenantId = 'test-tenant-id' }
        }

        Mock Import-Module { }

        Mock Invoke-MgGraphRequest {
            param($Method, $Uri, $Headers, $ErrorAction)
            switch -Wildcard ($Uri) {
                '*/identitySecurityDefaultsEnforcementPolicy' {
                    return @{ isEnabled = $false }
                }
                '*/identity/conditionalAccess/policies' {
                    return @{ value = @() }
                }
                '*/policies/authenticationMethodsPolicy' {
                    return @{
                        authenticationMethodConfigurations = @(
                            @{
                                id    = 'MicrosoftAuthenticator'
                                state = 'enabled'
                                '@odata.type' = '#microsoft.graph.microsoftAuthenticatorAuthenticationMethodConfiguration'
                                # numberMatchingRequiredState omitted (enforced), but the admin
                                # explicitly turned OFF application context display.
                                featureSettings = @{
                                    displayAppInformationRequiredState = @{ state = 'disabled' }
                                }
                            }
                        )
                        registrationEnforcement = @{
                            authenticationMethodsRegistrationCampaign = @{
                                state          = 'disabled'
                                includeTargets = @()
                            }
                        }
                        # System-preferred MFA explicitly disabled by the admin.
                        systemCredentialPreferences = @{ state = 'disabled' }
                        policyMigrationState             = 'migrationInProgress'
                        reportSuspiciousActivitySettings = @{ state = 'disabled' }
                    }
                }
                '*/beta/policies/authenticationMethodsPolicy/authenticationMethodConfigurations/MicrosoftAuthenticator' {
                    # companionAppAllowedState is beta-only (#1241); 'default' does not count as disabled
                    return @{ featureSettings = @{ companionAppAllowedState = @{ state = 'default' } } }
                }
                '*/v1.0/policies/authorizationPolicy' {
                    return @{ allowedToUseSSPR = $true }
                }
                '*/v1.0/groupSettings' { return @{ value = @() } }
                '*/v1.0/domains' {
                    return @{ value = @(
                        @{ id = 'contoso.com'; isVerified = $true; passwordValidityPeriodInDays = 2147483647 }
                    )}
                }
                '*/beta/organization' {
                    return @{ value = @(
                        @{ onPremisesSyncEnabled = $false; onPremisesLastPasswordSyncDateTime = $null }
                    )}
                }
                default { return @{ value = @() } }
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"

        $ctx            = Initialize-SecurityConfig
        $settings       = $ctx.Settings
        $checkIdCounter = $ctx.CheckIdCounter

        function Add-Setting {
            param([string]$Category, [string]$Setting, [string]$CurrentValue,
                  [string]$RecommendedValue, [string]$Status,
                  [string]$CheckId = '', [string]$Remediation = '')
            Add-SecuritySetting -Settings $settings -CheckIdCounter $checkIdCounter `
                -Category $Category -Setting $Setting -CurrentValue $CurrentValue `
                -RecommendedValue $RecommendedValue -Status $Status `
                -CheckId $CheckId -Remediation $Remediation
        }

        $sspr       = $null
        $orgSettings = $null
        $pwSettings  = $null

        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraPasswordAuthChecks.ps1"
    }

    It 'Authenticator fatigue protection fails when application context is explicitly disabled' {
        $check = $settings | Where-Object { $_.Setting -eq 'Authenticator Fatigue Protection' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail' -Because 'application context display is off even though number matching is enforced'
    }

    It 'uses Entra defaults when no directory settings exist: lockout passes, group creation fails (#1150)' {
        $lockout = $settings | Where-Object { $_.Setting -eq 'Smart Lockout Duration' }
        $lockout.Status | Should -Be 'Pass'
        $lockout.CurrentValue | Should -Match 'Entra default'
        ($settings | Where-Object { $_.Setting -eq 'Microsoft 365 Group Creation Restricted' }).Status | Should -Be 'Fail'
        ($settings | Where-Object { $_.Setting -eq 'Authenticator on Companion Apps Disabled' }).Status | Should -Be 'Fail'
    }

    It 'scores the Entra password protection defaults when no Password Rule Settings exist' {
        ($settings | Where-Object { $_.Setting -eq 'Custom Banned Password List Enforced' }).Status | Should -Be 'Warning'
        ($settings | Where-Object { $_.Setting -eq 'Custom Banned Password Count' }).Status | Should -Be 'Warning'
        $threshold = $settings | Where-Object { $_.Setting -eq 'Smart Lockout Threshold' }
        $threshold.Status | Should -Be 'Pass'
        $threshold.CurrentValue | Should -Match 'Entra default'
    }

    It 'System-preferred MFA fails when explicitly disabled' {
        $check = $settings | Where-Object { $_.Setting -eq 'System-Preferred MFA' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail' -Because 'the admin explicitly turned it off'
    }

    It 'Authentication methods policy migration fails while still in progress (#1121)' {
        ($settings | Where-Object { $_.Setting -eq 'Authentication Methods Policy Migration' }).Status | Should -Be 'Fail'
    }

    It 'Report suspicious activity fails when disabled (#1121)' {
        ($settings | Where-Object { $_.Setting -eq 'Report Suspicious Activity' }).Status | Should -Be 'Fail'
    }

    It 'Temporary Access Pass fails when absent and single-use is informational (#1121)' {
        ($settings | Where-Object { $_.Setting -eq 'Temporary Access Pass Enabled' }).Status | Should -Be 'Fail'
        ($settings | Where-Object { $_.Setting -eq 'Temporary Access Pass Single-Use' }).Status | Should -Be 'Info'
    }

    It 'SSPR for administrator accounts fails when admins can use SSPR (#1121)' {
        ($settings | Where-Object { $_.Setting -eq 'SSPR for Administrator Accounts' }).Status | Should -Be 'Fail'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgContext -ErrorAction SilentlyContinue
        Remove-Item Function:\Add-Setting -ErrorAction SilentlyContinue
    }
}

Describe 'EntraPasswordAuthChecks - Security Defaults ON' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function global:Get-MgContext {
            return @{ TenantId = 'test-tenant-id' }
        }

        Mock Import-Module { }

        Mock Invoke-MgGraphRequest {
            param($Method, $Uri, $Headers, $ErrorAction)
            switch -Wildcard ($Uri) {
                '*/identitySecurityDefaultsEnforcementPolicy' {
                    return @{ isEnabled = $true }
                }
                '*/policies/authenticationMethodsPolicy' {
                    return @{
                        authenticationMethodConfigurations = @()
                        registrationEnforcement            = @{
                            authenticationMethodsRegistrationCampaign = @{
                                state          = 'disabled'
                                includeTargets = @()
                            }
                        }
                    }
                }
                '*/v1.0/groupSettings' { return @{ value = @() } }
                '*/v1.0/domains' {
                    return @{ value = @(
                        @{ id = 'contoso.com'; isVerified = $true; passwordValidityPeriodInDays = 90 }
                    )}
                }
                '*/beta/organization' {
                    return @{ value = @(
                        @{ onPremisesSyncEnabled = $false }
                    )}
                }
                default { return @{ value = @() } }
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"

        $ctx            = Initialize-SecurityConfig
        $settings       = $ctx.Settings
        $checkIdCounter = $ctx.CheckIdCounter

        function Add-Setting {
            param([string]$Category, [string]$Setting, [string]$CurrentValue,
                  [string]$RecommendedValue, [string]$Status,
                  [string]$CheckId = '', [string]$Remediation = '')
            Add-SecuritySetting -Settings $settings -CheckIdCounter $checkIdCounter `
                -Category $Category -Setting $Setting -CurrentValue $CurrentValue `
                -RecommendedValue $RecommendedValue -Status $Status `
                -CheckId $CheckId -Remediation $Remediation
        }

        $sspr       = $null
        $orgSettings = $null
        $pwSettings  = $null

        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraPasswordAuthChecks.ps1"
    }

    It 'Security defaults passes when enabled' {
        $check = $settings | Where-Object { $_.Setting -eq 'Security Defaults Enabled' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Password expiration fails when not set to never expire' {
        $check = $settings | Where-Object { $_.Setting -eq 'Password Expiration' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgContext -ErrorAction SilentlyContinue
        Remove-Item Function:\Add-Setting -ErrorAction SilentlyContinue
    }
}

Describe 'EntraPasswordAuthChecks - Security Defaults OFF no CA' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function global:Get-MgContext {
            return @{ TenantId = 'test-tenant-id' }
        }

        Mock Import-Module { }

        Mock Invoke-MgGraphRequest {
            param($Method, $Uri, $Headers, $ErrorAction)
            switch -Wildcard ($Uri) {
                '*/identitySecurityDefaultsEnforcementPolicy' {
                    return @{ isEnabled = $false }
                }
                '*/identity/conditionalAccess/policies' {
                    return @{ value = @() }
                }
                '*/policies/authenticationMethodsPolicy' {
                    return @{
                        authenticationMethodConfigurations = @()
                        registrationEnforcement            = @{
                            authenticationMethodsRegistrationCampaign = @{
                                state          = 'disabled'
                                includeTargets = @()
                            }
                        }
                    }
                }
                '*/v1.0/groupSettings' { return @{ value = @() } }
                '*/v1.0/domains' {
                    return @{ value = @(
                        @{ id = 'contoso.com'; isVerified = $true; passwordValidityPeriodInDays = 2147483647 }
                    )}
                }
                '*/beta/organization' {
                    return @{ value = @(
                        @{ onPremisesSyncEnabled = $false; onPremisesLastPasswordSyncDateTime = $null }
                    )}
                }
                default { return @{ value = @() } }
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"

        $ctx            = Initialize-SecurityConfig
        $settings       = $ctx.Settings
        $checkIdCounter = $ctx.CheckIdCounter

        function Add-Setting {
            param([string]$Category, [string]$Setting, [string]$CurrentValue,
                  [string]$RecommendedValue, [string]$Status,
                  [string]$CheckId = '', [string]$Remediation = '')
            Add-SecuritySetting -Settings $settings -CheckIdCounter $checkIdCounter `
                -Category $Category -Setting $Setting -CurrentValue $CurrentValue `
                -RecommendedValue $RecommendedValue -Status $Status `
                -CheckId $CheckId -Remediation $Remediation
        }

        $sspr       = $null
        $orgSettings = $null
        $pwSettings  = $null

        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraPasswordAuthChecks.ps1"
    }

    It 'Security defaults enabled check fails when SD is off and no CA policies exist' {
        $check = $settings | Where-Object { $_.Setting -eq 'Security Defaults Enabled' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail' -Because 'no MFA control is active'
        $check.CurrentValue | Should -Be 'False'
    }

    It 'Security defaults gap analysis requires verification when no CA areas are proven' {
        $check = $settings | Where-Object { $_.Setting -eq 'Security Defaults Gap Analysis' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Review'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgContext -ErrorAction SilentlyContinue
        Remove-Item Function:\Add-Setting -ErrorAction SilentlyContinue
    }
}

Describe 'EntraPasswordAuthChecks - Modern schema with default states' {
    # Graph can return a control at the advancedConfigState value 'default' (Microsoft-managed)
    # instead of omitting it. For number matching and system-preferred MFA, 'default' means ON,
    # so both checks must Pass. Guards consistency between the two fixes.
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function global:Get-MgContext {
            return @{ TenantId = 'test-tenant-id' }
        }

        Mock Import-Module { }

        Mock Invoke-MgGraphRequest {
            param($Method, $Uri, $Headers, $ErrorAction)
            switch -Wildcard ($Uri) {
                '*/identitySecurityDefaultsEnforcementPolicy' {
                    return @{ isEnabled = $false }
                }
                '*/identity/conditionalAccess/policies' {
                    return @{ value = @() }
                }
                '*/policies/authenticationMethodsPolicy' {
                    return @{
                        authenticationMethodConfigurations = @(
                            @{
                                id    = 'MicrosoftAuthenticator'
                                state = 'enabled'
                                '@odata.type' = '#microsoft.graph.microsoftAuthenticatorAuthenticationMethodConfiguration'
                                # 'default' = Microsoft-managed = on. App context explicitly enabled.
                                featureSettings = @{
                                    numberMatchingRequiredState        = @{ state = 'default' }
                                    displayAppInformationRequiredState = @{ state = 'enabled' }
                                }
                            }
                            @{ id = 'TemporaryAccessPass'; state = 'enabled'; isUsableOnce = $false; '@odata.type' = '#microsoft.graph.temporaryAccessPassAuthenticationMethodConfiguration' }
                        )
                        reportSuspiciousActivitySettings = @{ state = 'default' }
                        registrationEnforcement = @{
                            authenticationMethodsRegistrationCampaign = @{
                                state          = 'disabled'
                                includeTargets = @()
                            }
                        }
                        systemCredentialPreferences = @{ state = 'default' }
                    }
                }
                '*/v1.0/groupSettings' { return @{ value = @() } }
                '*/v1.0/domains' {
                    return @{ value = @(
                        @{ id = 'contoso.com'; isVerified = $true; passwordValidityPeriodInDays = 2147483647 }
                    )}
                }
                '*/beta/organization' {
                    return @{ value = @(
                        @{ onPremisesSyncEnabled = $false; onPremisesLastPasswordSyncDateTime = $null }
                    )}
                }
                default { return @{ value = @() } }
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"

        $ctx            = Initialize-SecurityConfig
        $settings       = $ctx.Settings
        $checkIdCounter = $ctx.CheckIdCounter

        function Add-Setting {
            param([string]$Category, [string]$Setting, [string]$CurrentValue,
                  [string]$RecommendedValue, [string]$Status,
                  [string]$CheckId = '', [string]$Remediation = '')
            Add-SecuritySetting -Settings $settings -CheckIdCounter $checkIdCounter `
                -Category $Category -Setting $Setting -CurrentValue $CurrentValue `
                -RecommendedValue $RecommendedValue -Status $Status `
                -CheckId $CheckId -Remediation $Remediation
        }

        $sspr       = $null
        $orgSettings = $null
        $pwSettings  = $null

        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraPasswordAuthChecks.ps1"
    }

    It 'Report suspicious activity needs review when left Microsoft-managed (#1121)' {
        ($settings | Where-Object { $_.Setting -eq 'Report Suspicious Activity' }).Status | Should -Be 'Review'
    }

    It 'Temporary Access Pass single-use fails when passes can be reused (#1121)' {
        ($settings | Where-Object { $_.Setting -eq 'Temporary Access Pass Single-Use' }).Status | Should -Be 'Fail'
    }

    It 'Authentication methods policy migration needs review when Graph omits the state (#1121)' {
        ($settings | Where-Object { $_.Setting -eq 'Authentication Methods Policy Migration' }).Status | Should -Be 'Review'
    }

    It 'Authenticator fatigue protection passes when number matching is at default (Microsoft-managed)' {
        $check = $settings | Where-Object { $_.Setting -eq 'Authenticator Fatigue Protection' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass' -Because "'default' number matching is enforced by Microsoft"
    }

    It 'System-preferred MFA passes when at default' {
        $check = $settings | Where-Object { $_.Setting -eq 'System-Preferred MFA' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass' -Because "'default' system-preferred MFA is on"
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgContext -ErrorAction SilentlyContinue
        Remove-Item Function:\Add-Setting -ErrorAction SilentlyContinue
    }
}

Describe 'EntraPasswordAuthChecks - companion app setting unreadable (#1241)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function global:Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        Mock Import-Module { }
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri, $Headers, $ErrorAction)
            switch -Wildcard ($Uri) {
                '*/beta/policies/authenticationMethodsPolicy/authenticationMethodConfigurations/MicrosoftAuthenticator' {
                    throw 'Response status code does not indicate success: 400 (Bad Request).'
                }
                '*/policies/authenticationMethodsPolicy' {
                    return @{
                        authenticationMethodConfigurations = @(
                            @{ id = 'MicrosoftAuthenticator'; state = 'enabled'
                               featureSettings = @{ displayAppInformationRequiredState = @{ state = 'enabled' } } }
                        )
                        registrationEnforcement = @{ authenticationMethodsRegistrationCampaign = @{ state = 'enabled'; includeTargets = @() } }
                    }
                }
                default { return @{ value = @() } }
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
        $ctx      = Initialize-SecurityConfig
        $settings = $ctx.Settings
        $sspr = $null; $orgSettings = $null; $pwSettings = $null
        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraPasswordAuthChecks.ps1"
    }

    It 'reports Unknown, not Fail, when the setting cannot be read' {
        $check = $settings | Where-Object { $_.Setting -eq 'Authenticator on Companion Apps Disabled' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Unknown'
        $check.Limitations | Should -Match 'companion app setting'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgContext -ErrorAction SilentlyContinue
    }
}

Describe 'EntraPasswordAuthChecks - live run findings (#1437, #1444, #1445, #1446, #1453)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function global:Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        Mock Import-Module { }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"

        # Runs the checks and returns the settings. $Org is the beta organization object; Entra
        # leaves the password sync time out of v1.0.
        function Invoke-PasswordAuthChecks {
            param(
                [hashtable[]]$NotCapable = @(), [hashtable[]]$Capable = @(@{ id = 'ok'; userPrincipalName = 'ok@contoso.com' }),
                [string]$ReportError, [string]$Campaign = 'enabled', [hashtable[]]$DomainRow = @(), [hashtable]$Org = @{},
                [string[]]$PolicyState = @(), $OrgSettings
            )
            $script:fx = @{ NotCapable = $NotCapable; Capable = $Capable; ReportError = $ReportError; Campaign = $Campaign; Domains = $DomainRow; Org = $Org; PolicyState = $PolicyState }
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri, $Headers, $ErrorAction)
                switch -Wildcard ($Uri) {
                    '*/v1.0/reports/authenticationMethods/userRegistrationDetails*isMfaCapable eq false' {
                        if ($script:fx.ReportError) { throw $script:fx.ReportError }
                        return @{ value = @($script:fx.NotCapable) }
                    }
                    '*/v1.0/reports/authenticationMethods/userRegistrationDetails*isMfaCapable eq true' { return @{ value = @($script:fx.Capable) } }
                    '*/v1.0/users?*accountEnabled eq false*' { return @{ value = @(@{ id = 'off' }) } }
                    '*/identitySecurityDefaultsEnforcementPolicy' { return @{ isEnabled = $false } }
                    '*/identity/conditionalAccess/policies' { return @{ value = @($script:fx.PolicyState | ForEach-Object { @{ id = $_; displayName = $_; state = $_ } }) } }
                    '*/policies/authenticationMethodsPolicy' {
                        return @{ registrationEnforcement = @{ authenticationMethodsRegistrationCampaign = @{ state = $script:fx.Campaign; includeTargets = @() } } }
                    }
                    '*/v1.0/domains' { return @{ value = @($script:fx.Domains) } }
                    '*/v1.0/organization' { return @{ value = @(@{ onPremisesSyncEnabled = $script:fx.Org['onPremisesSyncEnabled'] }) } }
                    '*/beta/organization' { return @{ value = @($script:fx.Org) } }
                    default { return @{ value = @() } }
                }
            }
            $ctx = Initialize-SecurityConfig
            $settings = $ctx.Settings
            $sspr = $null; $pwSettings = $null
            . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraPasswordAuthChecks.ps1"
            $null = Complete-EvidenceGap
            $settings
        }
    }

    It 'names a member who cannot use MFA' {
        $check = Invoke-PasswordAuthChecks -NotCapable @(
            @{ id = 'u2'; userPrincipalName = 'zoe@contoso.com'; userType = 'member'; isAdmin = $true; methodsRegistered = @() }
            @{ id = 'u1'; userPrincipalName = 'adam@contoso.com'; userType = 'member'; methodsRegistered = @('email') }
        ) | Where-Object Setting -EQ 'Member Users Who Can Use MFA'
        $check.CheckId | Should -BeLike 'ENTRA-MFA-001*'
        $check.Status | Should -Be 'Fail'
        $check.CurrentValue | Should -Be '2 member account(s) cannot use MFA: adam@contoso.com, zoe@contoso.com'
        $check.Remediation | Should -Match 'never for an emergency access account'
    }

    It 'leaves out the accounts that the MFA coverage figure leaves out: <Case>' -ForEach @(
        @{ Case = 'guest'; Account = @{ id = 'g'; userPrincipalName = 'guest@contoso.com'; userType = 'guest' } }
        @{ Case = 'disabled'; Account = @{ id = 'off'; userPrincipalName = 'left@contoso.com'; userType = 'member' } }
        @{ Case = 'sync account'; Account = @{ id = 's'; userPrincipalName = 'Sync_DC01_0a1b2c3d4e5f@contoso.onmicrosoft.com'; userType = 'member' } }
    ) {
        (Invoke-PasswordAuthChecks -NotCapable @($Account) | Where-Object Setting -EQ 'Member Users Who Can Use MFA').Status | Should -Be 'Pass'
    }

    It 'shortens a long list and says how many more there are' {
        $many = @(1..12 | ForEach-Object { @{ id = "u$_"; userPrincipalName = ('user{0:d2}@contoso.com' -f $_); userType = 'member' } })
        $check = Invoke-PasswordAuthChecks -NotCapable $many | Where-Object Setting -EQ 'Member Users Who Can Use MFA'
        $check.CurrentValue | Should -Match '^12 member account\(s\)'
        $check.CurrentValue | Should -Match 'user10@contoso.com and 2 more$'
    }

    It 'is Unknown when the registration report is <Case>' -ForEach @(
        @{ Case = 'empty'; Params = @{ Capable = @() } }
        @{ Case = 'denied'; Params = @{ ReportError = 'Response status code does not indicate success: Forbidden (Forbidden).' } }
    ) {
        (Invoke-PasswordAuthChecks @Params | Where-Object Setting -EQ 'Member Users Who Can Use MFA').Status | Should -Be 'Unknown'
    }

    It 'gives <Expected> for a registration campaign that is <State>' -ForEach @(
        @{ State = 'default'; Expected = 'Pass' }
        @{ State = 'enabled'; Expected = 'Pass' }
        @{ State = 'disabled'; Expected = 'Warning' }
    ) {
        (Invoke-PasswordAuthChecks -Campaign $State | Where-Object Setting -EQ 'Auth Method Registration Campaign').Status | Should -Be $Expected
    }

    It 'passes password hash sync on the time that only the beta organization returns' {
        $check = Invoke-PasswordAuthChecks -Org @{ onPremisesSyncEnabled = $true; onPremisesLastPasswordSyncDateTime = '2026-12-01T10:00:00Z' } | Where-Object Setting -EQ 'Password Hash Sync'
        $check.Status | Should -Be 'Pass'
    }

    It 'warns when a synced tenant has no password sync time' {
        (Invoke-PasswordAuthChecks -Org @{ onPremisesSyncEnabled = $true } | Where-Object Setting -EQ 'Password Hash Sync').Status | Should -Be 'Warning'
    }

    It 'gives one password finding for six domains with the same value' {
        $rows = @(1..6 | ForEach-Object { @{ id = "d$_.contoso.com"; isVerified = $true; passwordValidityPeriodInDays = 90 } })
        $check = @(Invoke-PasswordAuthChecks -DomainRow $rows | Where-Object Setting -Like 'Password Expiration*')
        $check.Count | Should -Be 1
        $check[0].CurrentValue | Should -Be '90 days: d1.contoso.com, d2.contoso.com, d3.contoso.com, d4.contoso.com, d5.contoso.com, d6.contoso.com'
    }

    It 'still recommends security defaults to a tenant without enabled policies' {
        $check = Invoke-PasswordAuthChecks -PolicyState 'disabled' | Where-Object Setting -EQ 'Security Defaults Enabled'
        $check.Status | Should -Be 'Fail'
        $check.Remediation | Should -Match 'IsEnabled \$true'
    }

    It 'does not apply on-premises password protection to a cloud-only tenant' {
        (Invoke-PasswordAuthChecks -OrgSettings @{ onPremisesSyncEnabled = $null } | Where-Object Setting -EQ 'Password Protection On-Premises').Status | Should -Be 'NotApplicable'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgContext -ErrorAction SilentlyContinue
    }
}
