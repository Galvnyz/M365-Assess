BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Get-EntAppSecurityConfig' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

        Mock Import-Module { }

        Mock Invoke-MgGraphRequest {
            param($Method, $Uri, $Body)
            # Owner lookups go in a batch; no app here has an owner.
            if ($Uri -like '*/$batch') {
                return @{ responses = @(($Body | ConvertFrom-Json).requests | ForEach-Object { @{ id = $_.id; status = 200; body = @{ value = @() } } }) }
            }
            switch -Wildcard ($Uri) {
                '*/organization' {
                    return @{ value = @(
                        @{ id = 'tenant-id-001' }
                    )}
                }
                # '?' is escaped: unescaped it is a wildcard, and the pattern then also
                # swallows per-app URIs (/servicePrincipals/{id}/...), returning this list.
                '*/servicePrincipals`?*' {
                    return @{ value = @(
                        @{
                            id                       = 'sp-001'
                            appId                    = 'app-001'
                            displayName              = 'Internal App'
                            appOwnerOrganizationId   = 'tenant-id-001'
                            servicePrincipalType     = 'Application'
                            accountEnabled           = $true
                            keyCredentials           = @(@{ keyId = 'key-1' })
                            passwordCredentials      = @()
                        }
                        @{
                            id                       = 'sp-002'
                            appId                    = 'app-002'
                            displayName              = 'Foreign Risky App'
                            appOwnerOrganizationId   = 'foreign-tenant-999'
                            servicePrincipalType     = 'Application'
                            accountEnabled           = $true
                            keyCredentials           = @()
                            passwordCredentials      = @(@{ keyId = 'pwd-1' })
                        }
                        @{
                            id                       = 'sp-003'
                            appId                    = 'app-003'
                            displayName              = 'My Managed Identity'
                            appOwnerOrganizationId   = 'tenant-id-001'
                            servicePrincipalType     = 'ManagedIdentity'
                            accountEnabled           = $true
                            keyCredentials           = @()
                            passwordCredentials      = @()
                        }
                    )}
                }
                '*/roleManagement/directory/roleAssignments*' {
                    return @{ value = @() }
                }
                '*/servicePrincipals/sp-001/appRoleAssignments' {
                    return @{ value = @() }
                }
                '*/servicePrincipals/sp-002/appRoleAssignments' {
                    return @{ value = @() }
                }
                '*/servicePrincipals/sp-003/appRoleAssignments' {
                    return @{ value = @() }
                }
                '*/servicePrincipals/*/oauth2PermissionGrants' {
                    return @{ value = @() }
                }
                '*/reports/servicePrincipalSignInActivities*' {
                    $recent = @{ lastSignInDateTime = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ssZ') }
                    return @{ value = @(
                        @{ appId = 'app-001'; lastSignInActivity = $recent }
                        @{ appId = 'app-002'; lastSignInActivity = $recent }
                        @{ appId = 'app-003'; lastSignInActivity = $recent }
                    ) }
                }
                '*/policies/defaultAppManagementPolicy' {
                    return @{ isEnabled = $false }
                }
                default {
                    return @{ value = @() }
                }
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-EntAppSecurityConfig.ps1"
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

    It 'ENTRA-ENTAPP-001 check produces a result for apps with credentials' {
        $check = $settings | Where-Object { $_.CheckId -like 'ENTRA-ENTAPP-001*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Category | Should -Be 'Enterprise Applications'
    }

    It 'ENTRA-ENTAPP-003 check produces a result for foreign app permissions' {
        $check = $settings | Where-Object { $_.CheckId -like 'ENTRA-ENTAPP-003*' }
        $check | Should -Not -BeNullOrEmpty
    }

    It 'ENTRA-ENTAPP-008 check produces a result for managed identity permissions' {
        $check = $settings | Where-Object { $_.CheckId -like 'ENTRA-ENTAPP-008*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Category | Should -Be 'Managed Identities'
    }

    It 'ENTRA-ENTAPP-009 check produces a result for managed identity roles' {
        $check = $settings | Where-Object { $_.CheckId -like 'ENTRA-ENTAPP-009*' }
        $check | Should -Not -BeNullOrEmpty
    }

    It 'Produces settings across Enterprise Applications and Managed Identities categories' {
        $categories = $settings | Select-Object -ExpandProperty Category -Unique
        $categories | Should -Contain 'Enterprise Applications'
        $categories | Should -Contain 'Managed Identities'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-EntAppSecurityConfig - ENTRA-ENTAPP-020 Microsoft tenant exclusion' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        Mock Import-Module { }

        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            switch -Wildcard ($Uri) {
                '*/organization' {
                    return @{ value = @(@{ id = 'tenant-id-001' }) }
                }
                # '?' is escaped: unescaped it is a wildcard, and the pattern then also
                # swallows per-app URIs (/servicePrincipals/{id}/...), returning this list.
                '*/servicePrincipals`?*' {
                    return @{ value = @(
                        # Legitimate Microsoft first-party SP — should NOT be flagged
                        @{
                            id                     = 'sp-ms-001'
                            appId                  = 'ms-app-001'
                            displayName            = 'Microsoft Intune Service Discovery'
                            appOwnerOrganizationId = 'f8cdef31-a31e-4b4a-93e4-5f571e91255a'
                            servicePrincipalType   = 'Application'
                            accountEnabled         = $true
                            keyCredentials         = @()
                            passwordCredentials    = @()
                        }
                        # Third-party SP with Microsoft-like name — SHOULD be flagged
                        @{
                            id                     = 'sp-evil-001'
                            appId                  = 'evil-app-001'
                            displayName            = 'Microsoft Defender Fake'
                            appOwnerOrganizationId = 'evil-tenant-999'
                            servicePrincipalType   = 'Application'
                            accountEnabled         = $true
                            keyCredentials         = @()
                            passwordCredentials    = @()
                        }
                    )}
                }
                '*/roleManagement/directory/roleAssignments*' { return @{ value = @() } }
                '*/policies/defaultAppManagementPolicy'        { return @{ isEnabled = $false } }
                default                                        { return @{ value = @() } }
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-EntAppSecurityConfig.ps1"
    }

    It 'should not flag legitimate Microsoft first-party SPs from the Microsoft tenant' {
        $check = $settings | Where-Object { $_.Setting -eq 'Foreign Apps Impersonating Microsoft Names' }
        $check | Should -Not -BeNullOrEmpty
        $check.CurrentValue | Should -Not -Match 'Microsoft Intune Service Discovery'
    }

    It 'should flag genuinely foreign SPs with Microsoft-like names' {
        $check = $settings | Where-Object { $_.Setting -eq 'Foreign Apps Impersonating Microsoft Names' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
        $check.CurrentValue | Should -Match 'Microsoft Defender Fake'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-EntAppSecurityConfig - ENTRA-ENTAPP-003 first-party classification (#1001)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        Mock Import-Module { }

        # Both a Microsoft first-party app (owner = Microsoft first-party tenant) and a
        # genuine third-party app hold the same Tier 0 Graph permission. The third-party
        # app must Fail the check; the first-party app must be classified separately
        # (surfaced in Evidence, not driving the Fail).
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            switch -Wildcard ($Uri) {
                '*/organization' {
                    return @{ value = @(@{ id = 'tenant-id-001' }) }
                }
                # Microsoft Graph resource SP: maps the tier0 app-role id to its name
                '*00000003-0000-0000-c000-000000000000*' {
                    return @{ value = @(@{
                        id = 'graph-sp-id'
                        appRoles = @(
                            @{ id = 'role-tier0-dmc'; value = 'DeviceManagementConfiguration.ReadWrite.All' }
                        )
                        oauth2PermissionScopes = @()
                    }) }
                }
                # Bulk app-role assignments from the Graph resource SP side
                '*/servicePrincipals/graph-sp-id/appRoleAssignedTo*' {
                    return @{ value = @(
                        @{ principalId = 'sp-ms-fp'; appRoleId = 'role-tier0-dmc'; resourceId = 'graph-sp-id' }
                        @{ principalId = 'sp-third'; appRoleId = 'role-tier0-dmc'; resourceId = 'graph-sp-id' }
                    )}
                }
                # '?' is escaped: unescaped it is a wildcard, and the pattern then also
                # swallows per-app URIs (/servicePrincipals/{id}/...), returning this list.
                '*/servicePrincipals`?*' {
                    return @{ value = @(
                        # Microsoft first-party app (Modern Workplace Management / Autopatch).
                        # Owner tenant is deliberately NOT one of the well-known Microsoft
                        # tenants, so classification relies on the AppId being in the allowlist
                        # JSON - this exercises the AppId detection path and the JSON addition.
                        @{
                            id                     = 'sp-ms-fp'
                            appId                  = '789997c7-d888-4475-a0a0-35014494de85'
                            displayName            = 'Modern Workplace Management'
                            appOwnerOrganizationId = 'unlisted-tenant-777'
                            servicePrincipalType   = 'Application'
                            accountEnabled         = $true
                            keyCredentials         = @()
                            passwordCredentials    = @()
                        }
                        # Genuine third-party app with the same Tier 0 permission
                        @{
                            id                     = 'sp-third'
                            appId                  = 'third-app-001'
                            displayName            = 'Third Party Risky App'
                            appOwnerOrganizationId = 'foreign-tenant-999'
                            servicePrincipalType   = 'Application'
                            accountEnabled         = $true
                            keyCredentials         = @()
                            passwordCredentials    = @()
                        }
                    )}
                }
                '*/roleManagement/directory/roleAssignments*' { return @{ value = @() } }
                '*/policies/defaultAppManagementPolicy'       { return @{ isEnabled = $false } }
                default                                       { return @{ value = @() } }
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-EntAppSecurityConfig.ps1"
    }

    It 'flags the third-party app with Tier 0 permissions' {
        $check = $settings | Where-Object { $_.Setting -eq 'Foreign Apps with Tier 0 Permissions (GA Escalation)' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
        $check.CurrentValue | Should -Match 'Third Party Risky App'
    }

    It 'does not flag the Microsoft first-party app as a Tier 0 finding' {
        $check = $settings | Where-Object { $_.Setting -eq 'Foreign Apps with Tier 0 Permissions (GA Escalation)' }
        $check.CurrentValue | Should -Not -Match 'Modern Workplace Management'
    }

    It 'names the app by ID in Evidence so the report can open its inventory row (#1319)' {
        $check = $settings | Where-Object { $_.Setting -eq 'Foreign Apps with Tier 0 Permissions (GA Escalation)' }
        @($check.Evidence.AppIds) | Should -Be @('third-app-001')
    }

    It 'still reports the first-party app separately in Evidence' {
        $check = $settings | Where-Object { $_.Setting -eq 'Foreign Apps with Tier 0 Permissions (GA Escalation)' }
        ($check.Evidence.MicrosoftFirstParty -join '; ') | Should -Match 'Modern Workplace Management'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-EntAppSecurityConfig - sign-in activity from the usage report (#1084)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        Mock Import-Module { }

        # These apps hold a Tier 0 permission and a client secret:
        #   active-app  - signed in yesterday
        #   stale-app   - last signed in 200 days ago
        #   recent-app  - last signed in 33 days ago, inside the 90-day window (#1282)
        #   silent-app  - absent from the report (no recorded sign-in)
        #   ms-app      - Microsoft first-party, last signed in 2022 (#1283)
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            switch -Wildcard ($Uri) {
                '*/organization' { return @{ value = @(@{ id = 'tenant-id-001' }) } }
                '*00000003-0000-0000-c000-000000000000*' {
                    return @{ value = @(@{
                        id = 'graph-sp-id'
                        appRoles = @(@{ id = 'role-tier0'; value = 'RoleManagement.ReadWrite.Directory' })
                        oauth2PermissionScopes = @()
                    }) }
                }
                '*/servicePrincipals/graph-sp-id/appRoleAssignedTo*' {
                    return @{ value = @(
                        @{ principalId = 'sp-active'; appRoleId = 'role-tier0'; resourceId = 'graph-sp-id' }
                        @{ principalId = 'sp-stale';  appRoleId = 'role-tier0'; resourceId = 'graph-sp-id' }
                        @{ principalId = 'sp-silent'; appRoleId = 'role-tier0'; resourceId = 'graph-sp-id' }
                        @{ principalId = 'sp-recent'; appRoleId = 'role-tier0'; resourceId = 'graph-sp-id' }
                        @{ principalId = 'sp-ms';     appRoleId = 'role-tier0'; resourceId = 'graph-sp-id' }
                    ) }
                }
                '*/reports/servicePrincipalSignInActivities*' {
                    return @{ value = @(
                        @{ appId = 'active-app'; lastSignInActivity = @{ lastSignInDateTime = (Get-Date).AddDays(-1).ToString('o') } }
                        @{ appId = 'stale-app';  lastSignInActivity = @{ lastSignInDateTime = (Get-Date).AddDays(-200).ToString('o') } }
                        @{ appId = 'recent-app'; lastSignInActivity = @{ lastSignInDateTime = (Get-Date).AddDays(-33).ToString('o') } }
                        @{ appId = 'ms-app';     lastSignInActivity = @{ lastSignInDateTime = '2022-03-01T12:00:00Z' } }
                    ) }
                }
                '*/servicePrincipals`?*' {
                    $secret = @(@{ keyId = 'pwd'; endDateTime = (Get-Date).AddDays(300).ToString('o') })
                    return @{ value = @(
                        @{ id = 'sp-active'; appId = 'active-app'; displayName = 'Active App'; appOwnerOrganizationId = 'tenant-id-001'; servicePrincipalType = 'Application'; accountEnabled = $true; keyCredentials = @(); passwordCredentials = $secret }
                        @{ id = 'sp-stale';  appId = 'stale-app';  displayName = 'Stale App';  appOwnerOrganizationId = 'tenant-id-001'; servicePrincipalType = 'Application'; accountEnabled = $true; keyCredentials = @(); passwordCredentials = $secret }
                        @{ id = 'sp-silent'; appId = 'silent-app'; displayName = 'Silent App'; appOwnerOrganizationId = 'tenant-id-001'; servicePrincipalType = 'Application'; accountEnabled = $true; keyCredentials = @(); passwordCredentials = $secret }
                        @{ id = 'sp-recent'; appId = 'recent-app'; displayName = 'Recent App'; appOwnerOrganizationId = 'tenant-id-001'; servicePrincipalType = 'Application'; accountEnabled = $true; keyCredentials = @(); passwordCredentials = $secret }
                        @{ id = 'sp-ms'; appId = 'ms-app'; displayName = 'Microsoft Old App'; appOwnerOrganizationId = 'f8cdef31-a31e-4b4a-93e4-5f571e91255a'; servicePrincipalType = 'Application'; accountEnabled = $true; keyCredentials = @(); passwordCredentials = $secret }
                    ) }
                }
                '*/policies/defaultAppManagementPolicy' { return @{ isEnabled = $false } }
                default { return @{ value = @() } }
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-EntAppSecurityConfig.ps1"
    }

    It 'should flag only the stale and silent apps as inactive with credentials' {
        $check = $settings | Where-Object { $_.Setting -eq 'Inactive Apps with Credentials' }
        $check.Status | Should -Be 'Fail'
        $check.CurrentValue | Should -Match '^2 app'
        $check.CurrentValue | Should -Match 'Silent App \(no recorded sign-in\); Stale App \(last sign-in \d{4}-\d{2}-\d{2}\)'
    }

    It 'should keep Microsoft first-party apps out of <Setting> and list them in the evidence (#1283)' -ForEach @(
        @{ Setting = 'Inactive Apps with Credentials' }
        @{ Setting = 'Tier 0 Apps with No Sign-In Activity' }
    ) {
        $check = $settings | Where-Object { $_.Setting -eq $Setting }
        $check.CurrentValue | Should -Not -Match 'Microsoft Old App'
        $check.CurrentValue | Should -Match '1 inactive Microsoft first-party app'
        $check.Evidence.Count | Should -Be 2
        $check.Evidence.MicrosoftFirstParty | Should -Be 'Microsoft Old App (last sign-in 2022-03-01)'
    }

    It 'should warn about Tier 0 apps with no sign-in for 90 days (#1282)' {
        $check = $settings | Where-Object { $_.Setting -eq 'Tier 0 Apps with No Sign-In Activity' }
        $check.Status | Should -Be 'Warning'
        $check.CurrentValue | Should -Match 'Silent App \(no recorded sign-in\); Stale App \(last sign-in \d{4}-\d{2}-\d{2}\)'
        $check.CurrentValue | Should -Not -Match 'Active App|Recent App'
    }

    It 'should read sign-in activity once, not per app' {
        Should -Invoke Invoke-MgGraphRequest -Times 1 -Exactly -Scope Describe -ParameterFilter { $Uri -like '*servicePrincipalSignInActivities*' }
        Should -Invoke Invoke-MgGraphRequest -Times 0 -Exactly -Scope Describe -ParameterFilter { $Uri -like '*select=signInActivity*' }
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-EntAppSecurityConfig - sign-in activity report in sovereign clouds (#1247)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-MgContext { return @{ TenantId = 'test-tenant-id'; Environment = 'USGov' } }
        Mock Import-Module { }
        Mock Write-Warning { }

        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            switch -Wildcard ($Uri) {
                '*/organization' { return @{ value = @(@{ id = 'tenant-id-001' }) } }
                '*/reports/servicePrincipalSignInActivities*' {
                    throw "Response status code does not indicate success: BadRequest (Bad Request). Resource not found for the segment 'servicePrincipalSignInActivities'."
                }
                '*/servicePrincipals`?*' {
                    $secret = @(@{ keyId = 'pwd'; endDateTime = (Get-Date).AddDays(300).ToString('o') })
                    return @{ value = @(
                        @{ id = 'sp-one'; appId = 'app-one'; displayName = 'App One'; appOwnerOrganizationId = 'tenant-id-001'; servicePrincipalType = 'Application'; accountEnabled = $true; keyCredentials = @(); passwordCredentials = $secret }
                    ) }
                }
                '*/policies/defaultAppManagementPolicy' { return @{ isEnabled = $false } }
                default { return @{ value = @() } }
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-EntAppSecurityConfig.ps1"
    }

    It 'reports inactive-app and unused-Tier-0 checks as NotApplicable' {
        foreach ($name in 'Inactive Apps with Credentials', 'Tier 0 Apps with No Sign-In Activity') {
            $check = $settings | Where-Object { $_.Setting -eq $name }
            $check.Status | Should -Be 'NotApplicable'
            $check.CurrentValue | Should -Match 'not available in the USGov cloud'
        }
    }

    It 'does not warn about the sign-in activity report' {
        Should -Invoke Write-Warning -Times 0 -Exactly -Scope Describe -ParameterFilter { $Message -like '*sign-in activity*' }
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-EntAppSecurityConfig - ENTRA-ENTAPP-005 excludes the assessment app' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        # App-only sign-in as an outside assessor's multi-tenant app
        function Get-MgContext { return [PSCustomObject]@{ TenantId = 'tenant-id-001'; AuthType = 'AppOnly'; ClientId = 'assessor-app-001' } }
        Mock Import-Module { }

        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            switch -Wildcard ($Uri) {
                '*/organization' {
                    return @{ value = @(@{ id = 'tenant-id-001' }) }
                }
                '*/servicePrincipals`?*' {
                    return @{ value = @(
                        @{
                            id                     = 'sp-assessor'
                            appId                  = 'assessor-app-001'
                            displayName            = 'Assessor - M365 Security Assessment'
                            appOwnerOrganizationId = 'assessor-tenant-777'
                            servicePrincipalType   = 'Application'
                            accountEnabled         = $true
                            keyCredentials         = @()
                            passwordCredentials    = @()
                        }
                        @{
                            id                     = 'sp-other'
                            appId                  = 'other-app-001'
                            displayName            = 'Other Vendor App'
                            appOwnerOrganizationId = 'other-tenant-888'
                            servicePrincipalType   = 'Application'
                            accountEnabled         = $true
                            keyCredentials         = @()
                            passwordCredentials    = @()
                        }
                    )}
                }
                '*/roleManagement/directory/roleAssignments*' {
                    return @{ value = @(
                        @{ principalId = 'sp-assessor'; roleDefinitionId = 'f2ef992c-3afb-46b9-b7cf-a126ee74c451' }
                        @{ principalId = 'sp-assessor'; roleDefinitionId = '5d6b6bb7-de71-4623-b4af-96380a352509' }
                    )}
                }
                '*/policies/defaultAppManagementPolicy' { return @{ isEnabled = $false } }
                default                                 { return @{ value = @() } }
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-EntAppSecurityConfig.ps1"
    }

    It 'passes when only the app running the assessment holds directory roles' {
        $check = $settings | Where-Object { $_.Setting -eq 'Foreign Apps with Directory Roles' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'reports the assessment app separately in the current value and evidence' {
        $check = $settings | Where-Object { $_.Setting -eq 'Foreign Apps with Directory Roles' }
        $check.CurrentValue | Should -Match 'Assessment app running this scan: Assessor - M365 Security Assessment \(2 role\(s\)\)'
        @($check.Evidence.AssessmentApp).Count | Should -Be 1
        $check.Evidence.Count | Should -Be 0
        @($check.Evidence.AppIds) | Should -BeNullOrEmpty
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-EntAppSecurityConfig - outside apps that can read everyone''s mail, chats or files' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        Mock Import-Module { }

        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            switch -Wildcard ($Uri) {
                '*/organization' { return @{ value = @(@{ id = 'tenant-id-001' }) } }
                '*00000003-0000-0000-c000-000000000000*' {
                    return @{ value = @(@{
                        id = 'graph-sp-id'
                        appRoles = @(
                            @{ id = 'role-mail'; value = 'Mail.Read' }
                            @{ id = 'role-files'; value = 'Files.Read.All' }
                            @{ id = 'role-basic'; value = 'Mail.ReadBasic.All' }
                            @{ id = 'role-items'; value = 'MailboxItem.Export.All' }
                            @{ id = 'role-chats'; value = 'Chat.ReadWrite.All' }
                        )
                        oauth2PermissionScopes = @()
                    }) }
                }
                '*/servicePrincipals/graph-sp-id/appRoleAssignedTo*' {
                    return @{ value = @(
                        @{ principalId = 'sp-backup'; appRoleId = 'role-mail'; resourceId = 'graph-sp-id' }
                        @{ principalId = 'sp-backup'; appRoleId = 'role-files'; resourceId = 'graph-sp-id' }
                        @{ principalId = 'sp-basic'; appRoleId = 'role-basic'; resourceId = 'graph-sp-id' }
                        @{ principalId = 'sp-archive'; appRoleId = 'role-items'; resourceId = 'graph-sp-id' }
                        @{ principalId = 'sp-archive'; appRoleId = 'role-chats'; resourceId = 'graph-sp-id' }
                        @{ principalId = 'sp-own'; appRoleId = 'role-mail'; resourceId = 'graph-sp-id' }
                    ) }
                }
                '*/reports/servicePrincipalSignInActivities*' {
                    return @{ value = @(@{ appId = 'backup-app'; lastSignInActivity = @{ lastSignInDateTime = '2026-12-20T08:00:00Z' } }) }
                }
                '*/servicePrincipals`?*' {
                    return @{ value = @(
                        @{ id = 'sp-backup'; appId = 'backup-app'; displayName = 'Backup Vendor'; appOwnerOrganizationId = 'vendor-tenant'; servicePrincipalType = 'Application'; accountEnabled = $true; keyCredentials = @(); passwordCredentials = @() }
                        @{ id = 'sp-basic'; appId = 'basic-app'; displayName = 'Signature Vendor'; appOwnerOrganizationId = 'vendor-tenant'; servicePrincipalType = 'Application'; accountEnabled = $true; keyCredentials = @(); passwordCredentials = @() }
                        @{ id = 'sp-archive'; appId = 'archive-app'; displayName = 'Archive Vendor'; appOwnerOrganizationId = 'vendor-tenant'; servicePrincipalType = 'Application'; accountEnabled = $true; keyCredentials = @(); passwordCredentials = @() }
                        @{ id = 'sp-own'; appId = 'own-app'; displayName = 'Own App'; appOwnerOrganizationId = 'tenant-id-001'; servicePrincipalType = 'Application'; accountEnabled = $true; keyCredentials = @(); passwordCredentials = @() }
                    ) }
                }
                '*/oauth2PermissionGrants*' {
                    return @{ value = @(
                        1..18 | ForEach-Object { @{ clientId = 'sp-backup'; consentType = 'Principal'; principalId = "user-$_"; scope = 'openid Mail.ReadWrite' } }
                        @{ clientId = 'sp-basic'; consentType = 'AllPrincipals'; principalId = $null; scope = 'Files.ReadWrite.All Mail.ReadWrite' }
                        @{ clientId = 'sp-basic'; consentType = 'Principal'; principalId = 'user-1'; scope = 'Mail.ReadWrite' }
                        @{ clientId = 'sp-archive'; consentType = 'AllPrincipals'; principalId = $null; scope = 'AllSites.FullControl AllSites.Read' }
                    ) }
                }
                '*/policies/defaultAppManagementPolicy' { return @{ isEnabled = $false } }
                default { return @{ value = @() } }
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-EntAppSecurityConfig.ps1"
        $script:evidence = ($settings | Where-Object { $_.CheckId -like 'ENTRA-ENTAPP-011*' }).Evidence
        $script:delegated = $settings | Where-Object { $_.CheckId -like 'ENTRA-ENTAPP-004*' }
    }

    It 'should list an app that 18 people consented to once, with the number of users (#1453)' {
        $script:delegated.Status | Should -Be 'Fail'
        $script:delegated.CurrentValue | Should -Match '^3 app\(s\): '
        $script:delegated.CurrentValue | Should -Match 'Backup Vendor: Mail\.ReadWrite \(18 users consented\)'
        ([regex]::Matches($script:delegated.CurrentValue, 'Backup Vendor')).Count | Should -Be 1
    }

    It 'should say when an administrator consented for everyone (#1453)' {
        $script:delegated.CurrentValue | Should -Match 'Signature Vendor: Files\.ReadWrite\.All \(consented for everyone\)'
        $script:delegated.CurrentValue | Should -Match 'Signature Vendor: Mail\.ReadWrite \(consented for everyone, 1 user consented\)'
    }

    It 'should know the names that SharePoint uses itself (#1497)' {
        $script:delegated.CurrentValue | Should -Match 'Archive Vendor: AllSites\.FullControl \(consented for everyone\)'
        $script:delegated.CurrentValue | Should -Not -Match 'AllSites\.Read'
    }

    It 'should list only the outside apps that can read everything, with their last sign-in' {
        $readers = ($script:evidence | ConvertFrom-Json -DateKind String).DataReaders
        @($readers.Name) | Should -Be @('Backup Vendor', 'Archive Vendor')
        $readers[0].Name | Should -Be 'Backup Vendor'
        $readers[0].Permissions | Should -Be @('Files.Read.All', 'Mail.Read')
        $readers[0].LastSignIn | Should -Be '2026-12-20T08:00:00Z'
        $readers[0].IsAssessmentApp | Should -BeFalse
    }

    It 'should know the mailbox item and chat permissions (#1411)' {
        $saved = $script:evidence | ConvertFrom-Json -DateKind String
        $saved.DataReaders[1].Permissions | Should -Be @('Chat.ReadWrite.All', 'MailboxItem.Export.All')
        $saved.Findings | Should -Be @('Archive Vendor: Chat.ReadWrite.All') -Because 'an export only reads'
    }

    It 'should keep the apps as a list, which the report expects' {
        $script:evidence | Should -Match '"DataReaders":\[\{'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'ENTRA-ENTAPP-013 reads both places a credential can live (#1314)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        function Invoke-MgGraphRequest { param($Method, $Uri, $Body, $ErrorAction) }
        Mock Import-Module { }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        $script:past = (Get-Date).AddDays(-30).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $script:future = (Get-Date).AddDays(300).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $script:registrations = @(
            @{ id = 'reg-1'; appId = 'app-1'; displayName = 'Backup Job'; passwordCredentials = @(@{ endDateTime = $script:past }, @{ endDateTime = $script:future }); keyCredentials = @() }
            @{ id = 'reg-2'; appId = 'app-2'; displayName = 'Portal'; passwordCredentials = @(); keyCredentials = @(@{ endDateTime = $script:future }) }
        )
        $script:principals = @(
            @{ id = 'sp-1'; appId = 'app-1'; displayName = 'Backup Job'; appOwnerOrganizationId = 'tenant-id-001'; servicePrincipalType = 'Application'; accountEnabled = $true; keyCredentials = @(); passwordCredentials = @() }
            @{ id = 'sp-3'; appId = 'app-3'; displayName = 'SAML App'; appOwnerOrganizationId = 'vendor-tenant'; servicePrincipalType = 'Application'; accountEnabled = $true; keyCredentials = @(@{ endDateTime = $script:past }); passwordCredentials = @() }
            @{ id = 'sp-4'; appId = 'app-4'; displayName = 'Microsoft Service'; appOwnerOrganizationId = 'f8cdef31-a31e-4b4a-93e4-5f571e91255a'; servicePrincipalType = 'Application'; accountEnabled = $true; keyCredentials = @(@{ endDateTime = $script:past }); passwordCredentials = @() }
        )
        $script:registrationsReadable = $true
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*/organization') { return @{ value = @(@{ id = 'tenant-id-001' }) } }
            if ($Uri -like '*/v1.0/applications*') {
                if (-not $script:registrationsReadable) { throw 'Forbidden' }
                return @{ value = $script:registrations }
            }
            if ($Uri -like '*/servicePrincipals`?$select=id,appId*') { return @{ value = $script:principals } }
            @{ value = @() }
        }
    }

    It 'names the app registration and the enterprise app, and leaves out Microsoft apps' {
        $csv = Join-Path $TestDrive 'entapp.csv'
        $null = . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-EntAppSecurityConfig.ps1" -OutputPath $csv
        $row = Import-Csv -Path $csv | Where-Object { $_.CheckId -like 'ENTRA-ENTAPP-013*' }
        $row.Status | Should -Be 'Warning'
        $row.CurrentValue | Should -Match '^2 app object\(s\)'
        $row.CurrentValue | Should -Match 'Backup Job \(app registration, expired'
        $row.CurrentValue | Should -Match 'SAML App \(enterprise app, expired'
        $row.CurrentValue | Should -Not -Match 'Microsoft Service'
        $saved = $row.Evidence | ConvertFrom-Json
        $saved.Findings.App | Should -Be @('Backup Job', 'SAML App')
        $saved.MicrosoftFirstParty | Should -Be @('Microsoft Service')
        ((Import-Csv -Path $csv).Evidence -join ' ') | Should -Not -Match 'System\.Object\[\]|@\{'
    }

    It 'does not pass when the app registrations could not be read' {
        $script:registrationsReadable = $false
        $kept = $script:principals
        $script:principals = @($kept[0])
        try { . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-EntAppSecurityConfig.ps1" }
        finally { $script:registrationsReadable = $true; $script:principals = $kept }
        @($settings | Where-Object { $_.CheckId -like 'ENTRA-ENTAPP-013*' })[0].Status | Should -Be 'Unknown'
    }

    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
}

Describe 'Credentials and owners on the app registration count too (#1423)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        function Invoke-MgGraphRequest { param($Method, $Uri, $Body, $Headers, $ContentType, $ErrorAction) }
        Mock Import-Module { }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"

        # One app that holds Global Administrator and a Tier 0 permission. Its two objects
        # share the appId; each test says what sits on which object.
        # The parameter names must not match a variable of the collector, which runs in this
        # scope and would inherit their types.
        function Get-AppRow {
            param([hashtable]$OnRegistration = @{}, [hashtable]$OnPrincipal = @{}, [hashtable]$OwnedAt = @{}, [string]$DenyUri = 'none', [switch]$NoPrincipal)
            $script:registration = @{ id = 'reg-1'; appId = 'app-1'; displayName = 'Backup Job'; passwordCredentials = @(); keyCredentials = @() }
            $script:principal = @{ id = 'sp-1'; appId = 'app-1'; displayName = 'Backup Job'; appOwnerOrganizationId = 'tenant-id-001'; servicePrincipalType = 'Application'; accountEnabled = $true; passwordCredentials = @(); keyCredentials = @() }
            foreach ($key in $OnRegistration.Keys) { $script:registration[$key] = $OnRegistration[$key] }
            foreach ($key in $OnPrincipal.Keys) { $script:principal[$key] = $OnPrincipal[$key] }
            $script:principalList = @(if (-not $NoPrincipal) { $script:principal })
            $script:ownersByPath = $OwnedAt
            $script:denyUri = $DenyUri
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri, $Body)
                if ($Uri -like $script:denyUri) { throw 'Response status code does not indicate success: Forbidden (Forbidden).' }
                if ($Uri -like '*/$batch') {
                    return @{ responses = @(foreach ($request in ($Body | ConvertFrom-Json).requests) {
                        $path = ($request.url -split '\?')[0]
                        if ($path -like $script:denyUri) { @{ id = $request.id; status = 403; body = @{ error = @{ code = 'Forbidden' } } } }
                        else { @{ id = $request.id; status = 200; body = @{ value = @($script:ownersByPath[$path] | Where-Object { $_ }) } } }
                    }) }
                }
                switch -Wildcard ($Uri) {
                    '*/organization' { return @{ value = @(@{ id = 'tenant-id-001' }) } }
                    '*00000003-0000-0000-c000-000000000000*' { return @{ value = @(@{ id = 'graph-sp'; appRoles = @(@{ id = 'role-1'; value = 'RoleManagement.ReadWrite.Directory' }); oauth2PermissionScopes = @() }) } }
                    '*/graph-sp/appRoleAssignedTo*' { return @{ value = @(@{ principalId = 'sp-1'; appRoleId = 'role-1'; resourceId = 'graph-sp' }) } }
                    '*/roleManagement/directory/roleAssignments*' { return @{ value = @(@{ principalId = 'sp-1'; roleDefinitionId = '62e90394-69f5-4237-9190-012177145e10' }) } }
                    '*/v1.0/applications`?*' { return @{ value = @($script:registration) } }
                    '*/servicePrincipals`?$select=id,appId*' { return @{ value = $script:principalList } }
                    default { return @{ value = @() } }
                }
            }
            $null = . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-EntAppSecurityConfig.ps1" 3>$null
            $rows = @{}
            foreach ($row in $settings) { $rows[($row.CheckId -replace '\.\d+$', '' -replace '^ENTRA-ENTAPP-', '')] = $row }
            $rows
        }
        $script:secret = @(@{ keyId = 'secret-1' })
        $script:certificate = @(@{ keyId = 'cert-1' })
        $script:owner = @(@{ id = 'user-1'; displayName = 'Alex Owner' })
    }
    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }

    It 'finds a secret on <Case>' -ForEach @(
        @{ Case = 'the app registration only'; Registration = $true; Principal = $false }
        @{ Case = 'the enterprise app only'; Registration = $false; Principal = $true }
        @{ Case = 'both'; Registration = $true; Principal = $true }
    ) {
        $params = @{}
        if ($Registration) { $params.OnRegistration = @{ passwordCredentials = $script:secret } }
        if ($Principal) { $params.OnPrincipal = @{ passwordCredentials = $script:secret } }
        $rows = Get-AppRow @params
        $rows['001'].CurrentValue | Should -Match '^1 enabled app'
        $rows['002'].Status | Should -Be 'Fail'
        $rows['012'].Status | Should -Be 'Warning'
        $rows['012'].CurrentValue | Should -Be '1 app(s): Backup Job'
        $rows['015'].Status | Should -Be 'Fail'
        $rows['018'].Status | Should -Be 'Warning'
    }

    It 'combines a secret and a certificate that sit on different objects' {
        $rows = Get-AppRow -OnRegistration @{ passwordCredentials = $script:secret } -OnPrincipal @{ keyCredentials = $script:certificate }
        $rows['012'].Status | Should -Be 'Pass'
        $rows['014'].Status | Should -Be 'Info'
        $rows['014'].CurrentValue | Should -Be '1 app(s): Backup Job'
    }

    It 'finds the only owner on the <Object>' -ForEach @(
        @{ Object = 'app registration'; Path = '/applications/reg-1/owners' }
        @{ Object = 'enterprise app'; Path = '/servicePrincipals/sp-1/owners' }
    ) {
        $rows = Get-AppRow -OnRegistration @{ passwordCredentials = $script:secret } -OwnedAt @{ $Path = $script:owner }
        $rows['016'].Status | Should -Be 'Fail'
        $rows['016'].CurrentValue | Should -Match "Alex Owner on $Object"
        $rows['017'].Status | Should -Be 'Warning'
        $rows['017'].CurrentValue | Should -Match "Alex Owner on $Object"
        $rows['018'].Status | Should -Be 'Pass'
    }

    It 'reads the owners of an app once for all three checks' {
        $null = Get-AppRow -OnRegistration @{ passwordCredentials = $script:secret }
        Should -Invoke Invoke-MgGraphRequest -Times 1 -Exactly -ParameterFilter { $Uri -like '*/$batch' }
    }

    It 'passes when the app has no credentials and no owners' {
        $rows = Get-AppRow
        '001', '002', '012', '014', '015', '016', '017', '018' | ForEach-Object { $rows[$_].Status | Should -Be 'Pass' -Because "ENTRA-ENTAPP-$_ has nothing to report" }
    }

    It 'counts an app registration that has no enterprise app' {
        $rows = Get-AppRow -NoPrincipal -OnRegistration @{ passwordCredentials = $script:secret }
        $rows['012'].CurrentValue | Should -Be '1 app(s): Backup Job'
        $rows['018'].Status | Should -Be 'Warning'
        $rows['015'].Status | Should -Be 'Pass'
    }

    Context 'when a source can not be read' {
        It 'ENTRA-ENTAPP-<_> is Unknown without the app registrations' -ForEach '001', '002', '012', '014', '015', '016', '017', '018' {
            (Get-AppRow -DenyUri '*/v1.0/applications`?*')[$_].Status | Should -Be 'Unknown'
        }

        It 'ENTRA-ENTAPP-<_> is Unknown without the enterprise apps' -ForEach '001', '002', '012', '014', '015', '016', '017', '018' {
            $rows = Get-AppRow -DenyUri '*/servicePrincipals`?$select=id,appId*' -OnRegistration @{ passwordCredentials = $script:secret; keyCredentials = $script:certificate }
            $rows[$_].Status | Should -Be 'Unknown'
        }

        It 'keeps what the enterprise app alone proves' {
            $rows = Get-AppRow -DenyUri '*/v1.0/applications`?*' -OnPrincipal @{ passwordCredentials = $script:secret } -OwnedAt @{ '/servicePrincipals/sp-1/owners' = $script:owner }
            $rows['002'].Status | Should -Be 'Fail'
            $rows['015'].Status | Should -Be 'Fail'
            $rows['016'].Status | Should -Be 'Fail'
            $rows['017'].Status | Should -Be 'Warning'
            $rows['012'].Status | Should -Be 'Unknown' -Because 'the app registration could hold a certificate'
        }

        It 'does not call an app ownerless when the owners of its registration are unread' {
            $rows = Get-AppRow -DenyUri '/applications/reg-1/owners' -OnRegistration @{ passwordCredentials = $script:secret }
            '016', '017', '018' | ForEach-Object { $rows[$_].Status | Should -Be 'Unknown' }
        }

        It 'still reports the owner that was read' {
            $rows = Get-AppRow -DenyUri '/applications/reg-1/owners' -OnRegistration @{ passwordCredentials = $script:secret } -OwnedAt @{ '/servicePrincipals/sp-1/owners' = $script:owner }
            $rows['016'].Status | Should -Be 'Fail'
            $rows['017'].Status | Should -Be 'Warning'
        }
    }
}
