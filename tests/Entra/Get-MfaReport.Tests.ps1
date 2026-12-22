BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Get-MfaReport' {
    BeforeAll {
        # Stub Get-MgContext so the connection check passes
        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        # Stub Graph cmdlet so Pester can mock it without the module installed
        function Get-MgReportAuthenticationMethodUserRegistrationDetail { }

        # Stub Import-Module to prevent actual module loading
        Mock Import-Module { }

        # MFA scope lookups (disabled accounts, sync role) find nothing
        function Invoke-MgGraphRequest { param($Method, $Uri, $Headers, $Body, $OutputFilePath) }
        Mock Invoke-MgGraphRequest { @{ value = @() } }

        # Mock Get-MgReportAuthenticationMethodUserRegistrationDetail with realistic data
        Mock Get-MgReportAuthenticationMethodUserRegistrationDetail {
            return @(
                [PSCustomObject]@{
                    UserPrincipalName     = 'user1@contoso.com'
                    UserDisplayName       = 'User One'
                    IsMfaRegistered       = $true
                    IsMfaCapable          = $true
                    IsPasswordlessCapable = $false
                    IsSsprRegistered      = $true
                    IsSsprCapable         = $true
                    MethodsRegistered     = @('microsoftAuthenticatorPush', 'softwareOneTimePasscode')
                    DefaultMfaMethod      = 'microsoftAuthenticatorPush'
                    IsAdmin               = $false
                },
                [PSCustomObject]@{
                    UserPrincipalName     = 'admin@contoso.com'
                    UserDisplayName       = 'Admin User'
                    IsMfaRegistered       = $true
                    IsMfaCapable          = $true
                    IsPasswordlessCapable = $true
                    IsSsprRegistered      = $true
                    IsSsprCapable         = $true
                    MethodsRegistered     = @('microsoftAuthenticatorPush', 'fido2')
                    DefaultMfaMethod      = 'microsoftAuthenticatorPush'
                    IsAdmin               = $true
                },
                [PSCustomObject]@{
                    UserPrincipalName     = 'nomfa@contoso.com'
                    UserDisplayName       = 'No MFA User'
                    IsMfaRegistered       = $false
                    IsMfaCapable          = $false
                    IsPasswordlessCapable = $false
                    IsSsprRegistered      = $false
                    IsSsprCapable         = $false
                    MethodsRegistered     = @()
                    DefaultMfaMethod      = ''
                    IsAdmin               = $false
                }
            )
        }

        # Run the collector
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        $result = & "$PSScriptRoot/../../src/M365-Assess/Entra/Get-MfaReport.ps1"
    }

    It 'Returns a non-empty MFA report' {
        $result | Should -Not -BeNullOrEmpty
    }

    It 'Output has expected properties' {
        $first = $result | Select-Object -First 1
        $first.PSObject.Properties.Name | Should -Contain 'UserPrincipalName'
        $first.PSObject.Properties.Name | Should -Contain 'IsMfaRegistered'
        $first.PSObject.Properties.Name | Should -Contain 'IsMfaCapable'
        $first.PSObject.Properties.Name | Should -Contain 'MethodsRegistered'
        $first.PSObject.Properties.Name | Should -Contain 'DefaultMfaMethod'
        $first.PSObject.Properties.Name | Should -Contain 'IsAdmin'
    }

    It 'Returns one row per user' {
        @($result).Count | Should -Be 3
    }

    It 'Joins methods into semicolon-delimited string' {
        $user1 = $result | Where-Object { $_.UserPrincipalName -eq 'user1@contoso.com' }
        $user1.MethodsRegistered | Should -Match 'microsoftAuthenticatorPush'
        $user1.MethodsRegistered | Should -Match ';'
    }

    It 'Output has MfaStrength property' {
        $first = $result | Select-Object -First 1
        $first.PSObject.Properties.Name | Should -Contain 'MfaStrength'
    }

    It 'Classifies phishing-resistant MFA correctly' {
        $admin = $result | Where-Object { $_.UserPrincipalName -eq 'admin@contoso.com' }
        $admin.MfaStrength | Should -Be 'Phishing-Resistant'
    }

    It 'Classifies standard MFA correctly' {
        $user1 = $result | Where-Object { $_.UserPrincipalName -eq 'user1@contoso.com' }
        $user1.MfaStrength | Should -Be 'Standard'
    }

    It 'Classifies no-MFA users as None' {
        $noMfa = $result | Where-Object { $_.UserPrincipalName -eq 'nomfa@contoso.com' }
        $noMfa.MfaStrength | Should -Be 'None'
    }
}

Describe 'Get-MfaMethodStrength' {
    BeforeAll {
        # Stub dependencies so we can dot-source for the function definition
        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        function Get-MgReportAuthenticationMethodUserRegistrationDetail { }
        Mock Import-Module { }
        Mock Get-MgReportAuthenticationMethodUserRegistrationDetail { return @() }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-MfaReport.ps1"
    }

    It 'Returns Phishing-Resistant for FIDO2' {
        Get-MfaMethodStrength -Methods @('fido2') | Should -Be 'Phishing-Resistant'
    }

    It 'Returns Phishing-Resistant for Windows Hello' {
        Get-MfaMethodStrength -Methods @('windowsHelloForBusiness') | Should -Be 'Phishing-Resistant'
    }

    It 'Returns Phishing-Resistant when mixed with weaker methods' {
        Get-MfaMethodStrength -Methods @('mobilePhone', 'fido2', 'softwareOneTimePasscode') | Should -Be 'Phishing-Resistant'
    }

    It 'Returns Standard for Authenticator push' {
        Get-MfaMethodStrength -Methods @('microsoftAuthenticatorPush') | Should -Be 'Standard'
    }

    It 'Returns Standard for TOTP' {
        Get-MfaMethodStrength -Methods @('softwareOneTimePasscode') | Should -Be 'Standard'
    }

    It 'Returns Weak for SMS only' {
        Get-MfaMethodStrength -Methods @('mobilePhone') | Should -Be 'Weak'
    }

    It 'Returns None for empty array' {
        Get-MfaMethodStrength -Methods @() | Should -Be 'None'
    }

    It 'Returns None for null' {
        Get-MfaMethodStrength -Methods $null | Should -Be 'None'
    }

    It 'Returns Unknown for unrecognized method' {
        Get-MfaMethodStrength -Methods @('someNewMethod') | Should -Be 'Unknown'
    }
}

Describe 'Get-MfaReport - Edge Cases' {
    BeforeAll {
        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        function Get-MgReportAuthenticationMethodUserRegistrationDetail { }
        Mock Import-Module { }
    }

    Context 'when no MFA registration details are returned' {
        BeforeAll {
            Mock Get-MgReportAuthenticationMethodUserRegistrationDetail { return @() }
            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            $result = & "$PSScriptRoot/../../src/M365-Assess/Entra/Get-MfaReport.ps1"
        }

        It 'Returns empty result without error' {
            $result | Should -BeNullOrEmpty
        }
    }
}

Describe 'Get-MfaReport - MFA scope' {
    BeforeAll {
        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        function Get-MgReportAuthenticationMethodUserRegistrationDetail { }
        function Invoke-MgGraphRequest { param($Method, $Uri, $Headers, $Body, $OutputFilePath) }
        Mock Import-Module { }

        function New-RegistrationDetail {
            param([string]$Id, [string]$Upn)
            [PSCustomObject]@{
                Id                    = $Id
                UserPrincipalName     = $Upn
                UserDisplayName       = $Upn
                IsMfaRegistered       = $false
                IsMfaCapable          = $false
                IsPasswordlessCapable = $false
                IsSsprRegistered      = $false
                IsSsprCapable         = $false
                MethodsRegistered     = @()
                DefaultMfaMethod      = ''
                IsAdmin               = $false
            }
        }
        Mock Get-MgReportAuthenticationMethodUserRegistrationDetail {
            @(
                New-RegistrationDetail 'u-active' 'active@contoso.com'
                New-RegistrationDetail 'u-shared' 'shared@contoso.com'
                New-RegistrationDetail 'u-sync' 'adsync@contoso.com'
                New-RegistrationDetail 'u-legacy-sync' 'Sync_SERVER01_abc123@contoso.onmicrosoft.com'
                New-RegistrationDetail 'u-guest' 'guest_fabrikam.com#EXT#@contoso.onmicrosoft.com'
                New-RegistrationDetail 'u-health' 'HealthMailbox0a1b2c3d4e5f60718293a4b5c6d7e8f9@contoso.com'
            )
        }
    }

    Context 'when the scope lookups succeed' {
        BeforeAll {
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -match 'accountEnabled eq false') { return @{ value = @(@{ id = 'u-shared' }) } }
                if ($Uri -match 'directoryRoles') {
                    return @{ value = @(
                        @{ id = 'u-sync'; '@odata.type' = '#microsoft.graph.user' }
                        @{ id = 'sp-sync'; '@odata.type' = '#microsoft.graph.servicePrincipal' }
                    ) }
                }
                @{ value = @() }
            }
            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            $result = @(& "$PSScriptRoot/../../src/M365-Assess/Entra/Get-MfaReport.ps1")
        }

        It 'Keeps every record in the report' {
            $result.Count | Should -Be 6
        }

        It 'Excludes disabled accounts' {
            $row = $result | Where-Object { $_.UserPrincipalName -eq 'shared@contoso.com' }
            $row.MfaScope | Should -Be 'Excluded'
            $row.MfaScopeReason | Should -Be 'Disabled account'
        }

        It 'Excludes members of the Directory Synchronization Accounts role' {
            $row = $result | Where-Object { $_.UserPrincipalName -eq 'adsync@contoso.com' }
            $row.MfaScope | Should -Be 'Excluded'
            $row.MfaScopeReason | Should -Be 'Directory sync account'
        }

        It 'Excludes Entra Connect Sync_ accounts by name' {
            $row = $result | Where-Object { $_.UserPrincipalName -like 'Sync_*' }
            $row.MfaScope | Should -Be 'Excluded'
            $row.MfaScopeReason | Should -Be 'Directory sync account'
        }

        It 'Excludes Exchange health mailboxes (#1318)' {
            $row = $result | Where-Object { $_.UserPrincipalName -like 'HealthMailbox*' }
            $row.MfaScope | Should -Be 'Excluded'
            $row.MfaScopeReason | Should -Be 'Exchange health mailbox'
        }

        It 'Keeps enabled members and guests in scope' {
            foreach ($upn in 'active@contoso.com', 'guest_fabrikam.com#EXT#@contoso.onmicrosoft.com') {
                $row = $result | Where-Object { $_.UserPrincipalName -eq $upn }
                $row.MfaScope | Should -Be 'Included'
                $row.MfaScopeReason | Should -Be ''
            }
        }
    }

    Context 'when the scope lookups fail' {
        BeforeAll {
            Mock Invoke-MgGraphRequest { throw 'Authorization_RequestDenied' }
            Mock Write-Warning { }
            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            $result = @(& "$PSScriptRoot/../../src/M365-Assess/Entra/Get-MfaReport.ps1")
        }

        It 'Keeps accounts in scope rather than hiding them' {
            $row = $result | Where-Object { $_.UserPrincipalName -eq 'shared@contoso.com' }
            $row.MfaScope | Should -Be 'Included'
        }

        It 'Still excludes Sync_ accounts by name' {
            $row = $result | Where-Object { $_.UserPrincipalName -like 'Sync_*' }
            $row.MfaScope | Should -Be 'Excluded'
        }

        It 'Warns that disabled accounts could not be read' {
            Should -Invoke Write-Warning -Scope Context -ParameterFilter { $Message -match 'disabled accounts' }
        }
    }
}
