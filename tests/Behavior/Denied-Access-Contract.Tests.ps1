# Issues #1048 / #1053: a collector must never turn "we could not look" into a
# verdict. Each case below runs a real collector with its service calls mocked,
# denies some or all of them, and asserts that no check which depends on the
# denied data reports Pass, Fail, Warning or Review.
#
# Controls are part of the contract. A collector that answered Unknown to
# everything would pass the denial cases, so every collector also has:
#   - a positive control (readable data still produces scored verdicts), and
#   - an independence control (a result from a source that WAS read survives).
#
# To add a collector: add a Describe that mocks Invoke-MgGraphRequest to throw,
# dot-sources the collector, and asserts the exact expected CheckId set.

BeforeAll {
    $script:srcRoot = "$PSScriptRoot/../../src/M365-Assess"
    $script:conclusive = @('Pass', 'Fail', 'Warning', 'Review')
    $script:denied = 'Response status code does not indicate success: Forbidden (403).'

    function Get-BaseCheckId {
        param([Parameter(ValueFromPipeline)]$Row)
        process { $Row.CheckId -replace '\.\d+$', '' }
    }

    $script:caPolicyChecks = @(
        'CA-MFA-ADMIN-001', 'CA-MFA-ALL-001', 'CA-LEGACYAUTH-001', 'CA-SIGNIN-FREQ-001',
        'CA-PHISHRES-001', 'CA-USERRISK-001', 'CA-SIGNINRISK-001', 'CA-SIGNINRISK-002',
        'CA-DEVICE-001', 'CA-DEVICE-002', 'CA-INTUNE-001', 'CA-DEVICECODE-001',
        'CA-REPORTONLY-001', 'CA-SESSION-001', 'CA-RISKPOLICY-001', 'CA-ROLECOVERAGE-001',
        'CA-FALLBACK-001', 'CA-NAMEDLOC-002', 'CA-STALEREF-001',
        'CA-SIGNIN-FREQ-002', 'CA-GEOBLOCK-001', 'CA-AUTHTRANSFER-001', 'CA-LOCKOUT-001',
        'CA-INSIDERRISK-001'
    )
    $script:caAllChecks = @($script:caPolicyChecks + 'CA-NAMEDLOC-001' + 'CA-NAMEDLOC-003' + 'CA-TOKENPROT-001' + 'CA-AGENTRISK-001')

    $script:entAppAllChecks = @(
        1..21 | ForEach-Object { 'ENTRA-ENTAPP-{0:d3}' -f $_ }
    ) + @('ENTRA-APPREG-002', 'ENTRA-APPREG-003', 'ENTRA-APPREG-004')
}

Describe 'Denied access: Conditional Access collector' {
    Context 'every Graph request is denied' {
        BeforeAll {
            function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
            function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
            Mock Invoke-MgGraphRequest { throw $script:denied }

            . "$script:srcRoot/Orchestrator/AssessmentHelpers.ps1"
            . "$script:srcRoot/Entra/Get-CASecurityConfig.ps1" 3>$null
        }

        It 'reports no conclusion for any check' {
            $bad = @($settings | Where-Object { $_.Status -in $script:conclusive })
            $bad | ForEach-Object { "$($_.CheckId)=$($_.Status)" } | Should -BeNullOrEmpty
        }

        It 'reports every check as Unknown rather than dropping it' {
            $ids = @($settings | Get-BaseCheckId | Sort-Object -Unique)
            $ids | Should -Be @($script:caAllChecks | Sort-Object)
            @($settings | Where-Object { $_.Status -ne 'Unknown' }) | Should -BeNullOrEmpty
        }

        It 'explains what could not be read on every row' {
            foreach ($row in $settings) {
                $row.Limitations | Should -Match 'Evidence unavailable' -Because $row.CheckId
                $row.CurrentValue | Should -Match '^Not evaluated' -Because $row.CheckId
            }
        }

        It 'offers no remediation for the tenant setting' {
            foreach ($row in $settings) {
                $row.Remediation | Should -Match 'No conclusion can be drawn' -Because $row.CheckId
            }
        }

        AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
    }

    Context 'only the policy list is denied' {
        BeforeAll {
            function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
            function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') { return @{ isEnabled = $false } }
                if ($Uri -like '*conditionalAccess/policies*') { throw $script:denied }
                return @{ value = @() }
            }

            . "$script:srcRoot/Orchestrator/AssessmentHelpers.ps1"
            . "$script:srcRoot/Entra/Get-CASecurityConfig.ps1" 3>$null
        }

        It 'reports Unknown for every check that reads policies' {
            foreach ($id in $script:caPolicyChecks) {
                $rows = @($settings | Where-Object { ($_ | Get-BaseCheckId) -eq $id })
                $rows.Count | Should -BeGreaterThan 0 -Because "$id must not vanish"
                $rows.Status | Should -Not -BeIn $script:conclusive -Because $id
            }
        }

        It 'keeps the named-locations result, which was read successfully' {
            $row = $settings | Where-Object { $_.Setting -eq 'Trusted IP Named Locations' }
            $row.Status | Should -Be 'Pass'
            $row.Limitations | Should -BeNullOrEmpty
        }

        AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
    }

    Context 'the policy list is readable and empty (control)' {
        BeforeAll {
            function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
            function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') { return @{ isEnabled = $false } }
                return @{ value = @() }
            }

            . "$script:srcRoot/Orchestrator/AssessmentHelpers.ps1"
            . "$script:srcRoot/Entra/Get-CASecurityConfig.ps1" 3>$null
        }

        It 'still fails a tenant that verifiably has no MFA policy' {
            ($settings | Where-Object { $_.Setting -eq 'MFA Required for All Users' }).Status | Should -Be 'Fail'
        }

        It 'still passes an absence check on a verified empty list' {
            ($settings | Where-Object { $_.Setting -eq 'Report-Only Policies' }).Status | Should -Be 'Pass'
        }

        It 'emits no Unknown rows' {
            @($settings | Where-Object { $_.Status -eq 'Unknown' }) | Should -BeNullOrEmpty
        }

        AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
    }

    Context 'only named locations are denied' {
        BeforeAll {
            function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
            function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') { return @{ isEnabled = $false } }
                if ($Uri -like '*namedLocations*') { throw $script:denied }
                return @{ value = @() }
            }

            . "$script:srcRoot/Orchestrator/AssessmentHelpers.ps1"
            . "$script:srcRoot/Entra/Get-CASecurityConfig.ps1" 3>$null
        }

        It 'reports both named-location checks as Unknown' {
            foreach ($id in 'CA-NAMEDLOC-001', 'CA-NAMEDLOC-002') {
                $rows = @($settings | Where-Object { ($_ | Get-BaseCheckId) -eq $id })
                $rows.Count | Should -Be 1 -Because $id
                $rows[0].Status | Should -Be 'Unknown' -Because $id
            }
        }

        It 'leaves policy-based checks scored' {
            ($settings | Where-Object { $_.Setting -eq 'MFA Required for All Users' }).Status | Should -Be 'Fail'
        }

        AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
    }

    Context 'the Security Defaults lookup is denied and no policy matches' {
        BeforeAll {
            function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
            function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') { throw $script:denied }
                return @{ value = @() }
            }

            . "$script:srcRoot/Orchestrator/AssessmentHelpers.ps1"
            . "$script:srcRoot/Entra/Get-CASecurityConfig.ps1" 3>$null
        }

        It 'does not fail checks that Security Defaults might satisfy' {
            foreach ($name in 'MFA Required for Admin Roles', 'MFA Required for All Users', 'Legacy Authentication Blocked') {
                ($settings | Where-Object { $_.Setting -eq $name }).Status | Should -Be 'Unknown' -Because $name
            }
        }

        It 'still fails checks Security Defaults cannot satisfy' {
            ($settings | Where-Object { $_.Setting -like '*Phishing-Resistant*' }).Status | Should -Be 'Fail'
        }

        AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
    }

    Context 'a referenced group cannot be looked up' {
        BeforeAll {
            function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
            function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') { return @{ isEnabled = $false } }
                if ($Uri -like '*/groups/*' -or $Uri -like '*getByIds*') { throw $script:denied }
                if ($Uri -like '*conditionalAccess/policies*') {
                    return @{ value = @(
                        @{
                            id = 'ca-1'; displayName = 'Group policy'; state = 'enabled'
                            conditions = @{ users = @{ includeGroups = @('11111111-1111-1111-1111-111111111111') } }
                            grantControls = @{ builtInControls = @('mfa') }
                        }
                    ) }
                }
                return @{ value = @() }
            }

            . "$script:srcRoot/Orchestrator/AssessmentHelpers.ps1"
            . "$script:srcRoot/Entra/Get-CASecurityConfig.ps1" 3>$null
        }

        It 'does not report the group reference as clean' {
            $row = $settings | Where-Object { $_.Setting -eq 'Stale Group References in CA Policies' }
            $row.Status | Should -Be 'Unknown'
            $row.Limitations | Should -Match 'group lookups'
        }

        AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
    }
}

Describe 'Denied access: enterprise application collector' {
    Context 'every Graph request is denied' {
        BeforeAll {
            function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
            function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
            Mock Import-Module { }
            Mock Invoke-MgGraphRequest { throw $script:denied }

            . "$script:srcRoot/Orchestrator/AssessmentHelpers.ps1"
            . "$script:srcRoot/Entra/Get-EntAppSecurityConfig.ps1" 3>$null
        }

        It 'reports no conclusion for any check' {
            $bad = @($settings | Where-Object { $_.Status -in ($script:conclusive + 'Info') })
            $bad | ForEach-Object { "$($_.CheckId)=$($_.Status)" } | Should -BeNullOrEmpty
        }

        It 'reports every check as Unknown rather than dropping it' {
            $ids = @($settings | Get-BaseCheckId | Sort-Object -Unique)
            $ids | Should -Be @($script:entAppAllChecks | Sort-Object)
        }

        It 'does not claim that no app holds Tier 0 permissions' {
            $row = $settings | Where-Object { $_.CheckId -like 'ENTRA-ENTAPP-003*' }
            $row.Status | Should -Be 'Unknown'
            $row.CurrentValue | Should -Not -Match 'No third-party apps'
        }

        AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
    }

    Context 'only delegated permission grants are denied' {
        BeforeAll {
            function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
            function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
            Mock Import-Module { }
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*oauth2PermissionGrants*') { throw $script:denied }
                if ($Uri -like '*/organization') { return @{ value = @(@{ id = 'tenant-id-001' }) } }
                if ($Uri -like "*appId eq '00000003-0000-0000-c000-000000000000'*") {
                    return @{ value = @(@{ id = 'graph-sp'; appRoles = @(); oauth2PermissionScopes = @() }) }
                }
                if ($Uri -like '*defaultAppManagementPolicy') { return @{ isEnabled = $true } }
                return @{ value = @() }
            }

            . "$script:srcRoot/Orchestrator/AssessmentHelpers.ps1"
            . "$script:srcRoot/Entra/Get-EntAppSecurityConfig.ps1" 3>$null
        }

        It 'reports only the delegated-permission check as Unknown' {
            $unknown = @($settings | Where-Object { $_.Status -eq 'Unknown' } | Get-BaseCheckId)
            $unknown | Should -Be @('ENTRA-ENTAPP-004')
        }

        It 'keeps verdicts that rest on data that was read' {
            ($settings | Where-Object { $_.CheckId -like 'ENTRA-ENTAPP-003*' }).Status | Should -Be 'Pass'
            ($settings | Where-Object { $_.CheckId -like 'ENTRA-ENTAPP-007*' }).Status | Should -Be 'Pass'
        }

        AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
    }

    Context 'per-app lookups are denied' {
        BeforeAll {
            function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
            function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
            Mock Import-Module { }
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*/owners*' -or $Uri -like '*SignInActivit*') { throw $script:denied }
                if ($Uri -like '*/organization') { return @{ value = @(@{ id = 'tenant-id-001' }) } }
                if ($Uri -like "*appId eq '00000003-0000-0000-c000-000000000000'*") {
                    return @{ value = @(@{ id = 'graph-sp'; appRoles = @(); oauth2PermissionScopes = @() }) }
                }
                if ($Uri -like '*/servicePrincipals?*') {
                    return @{ value = @(
                        @{
                            id = 'sp-001'; appId = 'app-001'; displayName = 'Internal App'
                            appOwnerOrganizationId = 'tenant-id-001'; servicePrincipalType = 'Application'
                            accountEnabled = $true; keyCredentials = @(); passwordCredentials = @(@{ keyId = 'pwd-1' })
                        }
                    ) }
                }
                return @{ value = @() }
            }

            . "$script:srcRoot/Orchestrator/AssessmentHelpers.ps1"
            . "$script:srcRoot/Entra/Get-EntAppSecurityConfig.ps1" 3>$null
        }

        It 'does not pass the inactive-credentials check when sign-in activity is unreadable' {
            ($settings | Where-Object { $_.CheckId -like 'ENTRA-ENTAPP-002*' }).Status | Should -Be 'Unknown'
        }

        It 'does not judge Tier 0 app usage when sign-in activity is unreadable (#1084)' {
            ($settings | Where-Object { $_.CheckId -like 'ENTRA-ENTAPP-019*' }).Status | Should -Be 'Unknown'
        }

        It 'does not pass the orphaned-apps check when owners are unreadable' {
            ($settings | Where-Object { $_.CheckId -like 'ENTRA-ENTAPP-018*' }).Status | Should -Be 'Unknown'
        }

        It 'keeps checks that need no per-app lookup' {
            ($settings | Where-Object { $_.CheckId -like 'ENTRA-ENTAPP-012*' }).Status | Should -Be 'Warning'
        }

        AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
    }
}
