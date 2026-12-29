BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Get-SOC2SecurityControls - Full Pass Scenario' {
    BeforeAll {
        # Stub external cmdlets so Pester Mock can intercept them
        function Invoke-MgGraphRequest { param($Method, $Uri, $ErrorAction) }
        function Get-MgContext { }
        function Get-AdminAuditLogConfig { }
        function Get-Command { param($Name, $ErrorAction) }

        # Mock connection guard — return a valid context
        Mock Get-MgContext {
            return [PSCustomObject]@{
                TenantId = '00000000-0000-0000-0000-000000000001'
                Account  = 'admin@contoso.com'
            }
        }

        # Single unified mock — routes by URI substring matching
        # Note: no param() block; Pester binds $Uri from the call parameters automatically
        Mock Invoke-MgGraphRequest {

            if ($Uri -match 'conditionalAccess/policies') {
                return @{
                    value = @(
                        @{
                            displayName   = 'Require MFA for All Users'
                            state         = 'enabled'
                            grantControls = @{
                                builtInControls    = @('mfa')
                                authenticationStrength = $null
                            }
                            conditions    = @{
                                users            = @{ includeUsers = @('All') }
                                signInRiskLevels = @()
                                userRiskLevels   = @()
                            }
                        }
                        @{
                            displayName   = 'Sign-in Risk Policy'
                            state         = 'enabled'
                            grantControls = @{
                                builtInControls    = @('mfa')
                                authenticationStrength = $null
                            }
                            conditions    = @{
                                users            = @{ includeUsers = @('All') }
                                signInRiskLevels = @('medium', 'high')
                                userRiskLevels   = @()
                            }
                        }
                        @{
                            displayName   = 'User Risk Policy'
                            state         = 'enabled'
                            grantControls = @{
                                builtInControls    = @('mfa')
                                authenticationStrength = $null
                            }
                            conditions    = @{
                                users            = @{ includeUsers = @('All') }
                                signInRiskLevels = @()
                                userRiskLevels   = @('high')
                            }
                        }
                    )
                }
            }

            if ($Uri -match 'identitySecurityDefaultsEnforcementPolicy') {
                return @{ isEnabled = $false }
            }

            # Directory roles list — must match exactly /directoryRoles (no sub-path)
            if ($Uri -match '/directoryRoles$') {
                return @{
                    value = @(
                        @{ id = 'role-ga-001'; displayName = 'Global Administrator' }
                    )
                }
            }

            # GA role members
            if ($Uri -match 'directoryRoles/.+/members') {
                return @{
                    value = @(
                        @{ id = 'user-001'; '@odata.type' = '#microsoft.graph.user' }
                        @{ id = 'user-002'; '@odata.type' = '#microsoft.graph.user' }
                        @{ id = 'user-003'; '@odata.type' = '#microsoft.graph.user' }
                    )
                }
            }

            # Auth registration details — FIDO2 for all users. Graph rejects $filter on
            # id with HTTP 400, so only a by-id read in the path returns a record.
            if ($Uri -match 'userRegistrationDetails') {
                if ($Uri -match '\?') { throw 'Response status code does not indicate success: BadRequest (Bad Request).' }
                return @{ id = ($Uri -split '/')[-1]; methodsRegistered = @('fido2SecurityKey', 'microsoftAuthenticatorPush') }
            }

            # Directory events alone must never pass S-06
            if ($Uri -match 'auditLogs/directoryAudits') {
                return @{
                    value = @(
                        @{ id = 'audit-entry-1'; activityDisplayName = 'UserLoggedIn' }
                    )
                }
            }

            # Defender alerts (S-07 / S-08)
            if ($Uri -match 'security/alerts_v2') {
                return @{
                    value = @(
                        @{ id = 'alert-001'; status = 'new'; severity = 'medium' }
                        @{ id = 'alert-002'; status = 'resolved'; severity = 'low' }
                    )
                }
            }

            # Default: return empty
            return @{ value = @() }
        }

        # S-06: directory events are insufficient when EXO is unavailable
        Mock Get-Command {
            param($Name, $ErrorAction)
            return $null
        }

        Mock Get-AdminAuditLogConfig {
            throw 'Get-AdminAuditLogConfig : The term is not recognized'
        }

        # Run the collector
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/SOC2/Get-SOC2SecurityControls.ps1"
    }

    It 'Returns a non-empty results list' {
        $results.Count | Should -BeGreaterThan 0
    }

    It 'Returns exactly 8 controls' {
        $results.Count | Should -Be 8
    }

    It 'All controls have required properties' {
        foreach ($r in $results) {
            $props = $r.PSObject.Properties.Name
            $props | Should -Contain 'TrustPrinciple'
            $props | Should -Contain 'TSCReference'
            $props | Should -Contain 'ControlId'
            $props | Should -Contain 'ControlName'
            $props | Should -Contain 'CurrentValue'
            $props | Should -Contain 'ExpectedValue'
            $props | Should -Contain 'Status'
            $props | Should -Contain 'Severity'
            $props | Should -Contain 'Evidence'
            $props | Should -Contain 'Remediation'
        }
    }

    It 'All Status values are valid' {
        $validStatuses = @('Pass', 'Fail', 'Warning', 'Review', 'Error', 'Info', 'N/A')
        foreach ($r in $results) {
            $r.Status | Should -BeIn $validStatuses `
                -Because "ControlId '$($r.ControlId)' has status '$($r.Status)'"
        }
    }

    It 'All Severity values are valid' {
        $validSeverities = @('Critical', 'High', 'Medium', 'Low', 'Info')
        foreach ($r in $results) {
            $r.Severity | Should -BeIn $validSeverities `
                -Because "ControlId '$($r.ControlId)' has severity '$($r.Severity)'"
        }
    }

    It 'All ControlIds follow S-## naming convention' {
        foreach ($r in $results) {
            $r.ControlId | Should -Match '^S-\d{2}$' `
                -Because "ControlId '$($r.ControlId)' should follow S-## pattern"
        }
    }

    It 'All controls belong to Security trust principle' {
        foreach ($r in $results) {
            $r.TrustPrinciple | Should -Be 'Security'
        }
    }

    It 'All TSCReferences are non-empty' {
        foreach ($r in $results) {
            $r.TSCReference | Should -Not -BeNullOrEmpty
        }
    }

    It 'All ControlNames are non-empty strings' {
        foreach ($r in $results) {
            $r.ControlName | Should -Not -BeNullOrEmpty
        }
    }

    It 'S-01 MFA check passes with CA policy for all users' {
        $check = $results | Where-Object { $_.ControlId -eq 'S-01' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'S-01 TSCReference is CC6.1' {
        $check = $results | Where-Object { $_.ControlId -eq 'S-01' }
        $check.TSCReference | Should -Be 'CC6.1'
    }

    It 'S-02 sign-in risk policy check passes' {
        $check = $results | Where-Object { $_.ControlId -eq 'S-02' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'S-03 user risk policy check passes' {
        $check = $results | Where-Object { $_.ControlId -eq 'S-03' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'S-04 check is populated with admin count from directory' {
        $check = $results | Where-Object { $_.ControlId -eq 'S-04' }
        $check | Should -Not -BeNullOrEmpty
        # Verify the check ran and counted admins (status may be Pass/Fail depending on auth method mock)
        $check.CurrentValue | Should -Be '3 of 3 Global Admins use phishing-resistant MFA'
        $check.TSCReference | Should -Be 'CC6.2'
        $check.Status | Should -Be 'Pass'
    }

    It 'S-05 least privilege check passes with 3 Global Admins' {
        $check = $results | Where-Object { $_.ControlId -eq 'S-05' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'S-05 TSCReference is CC6.3' {
        $check = $results | Where-Object { $_.ControlId -eq 'S-05' }
        $check.TSCReference | Should -Be 'CC6.3'
    }

    It 'S-06 requires Exchange evidence even when the directory audit log is readable' {
        $check = $results | Where-Object { $_.ControlId -eq 'S-06' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Review'
    }

    It 'S-07 Defender alerts check passes' {
        $check = $results | Where-Object { $_.ControlId -eq 'S-07' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'S-08 alert triage check passes with resolved alerts present' {
        $check = $results | Where-Object { $_.ControlId -eq 'S-08' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'S-08 TSCReference is CC7.2' {
        $check = $results | Where-Object { $_.ControlId -eq 'S-08' }
        $check.TSCReference | Should -Be 'CC7.2'
    }
}

Describe 'Get-SOC2SecurityControls - Fail Scenario' {
    BeforeAll {
        function Invoke-MgGraphRequest { param($Method, $Uri, $ErrorAction) }
        function Get-MgContext { }
        function Get-AdminAuditLogConfig { }
        function Get-Command { param($Name, $ErrorAction) }

        Mock Get-MgContext {
            return [PSCustomObject]@{
                TenantId = '00000000-0000-0000-0000-000000000002'
                Account  = 'admin@fail-tenant.com'
            }
        }

        Mock Invoke-MgGraphRequest {
            if ($Uri -match 'conditionalAccess/policies') {
                return @{ value = @() }
            }

            if ($Uri -match 'identitySecurityDefaultsEnforcementPolicy') {
                return @{ isEnabled = $false }
            }

            if ($Uri -match '/directoryRoles$') {
                return @{
                    value = @(@{ id = 'role-ga-002'; displayName = 'Global Administrator' })
                }
            }

            # 7 GA members — S-05 fails (exceeds max of 4)
            if ($Uri -match 'directoryRoles/.+/members') {
                return @{
                    value = @(
                        @{ id = 'u1'; '@odata.type' = '#microsoft.graph.user' }
                        @{ id = 'u2'; '@odata.type' = '#microsoft.graph.user' }
                        @{ id = 'u3'; '@odata.type' = '#microsoft.graph.user' }
                        @{ id = 'u4'; '@odata.type' = '#microsoft.graph.user' }
                        @{ id = 'u5'; '@odata.type' = '#microsoft.graph.user' }
                        @{ id = 'u6'; '@odata.type' = '#microsoft.graph.user' }
                        @{ id = 'u7'; '@odata.type' = '#microsoft.graph.user' }
                    )
                }
            }

            # No phishing-resistant methods — S-04 fails
            if ($Uri -match 'userRegistrationDetails') {
                if ($Uri -match '\?') { throw 'Response status code does not indicate success: BadRequest (Bad Request).' }
                return @{ id = ($Uri -split '/')[-1]; methodsRegistered = @('microsoftAuthenticatorPush') }
            }

            if ($Uri -match 'auditLogs/directoryAudits') {
                return @{ value = @(@{ id = 'audit-1' }) }
            }

            if ($Uri -match 'security/alerts_v2') {
                return @{ value = @() }
            }

            return @{ value = @() }
        }

        Mock Get-Command {
            param($Name, $ErrorAction)
            return $null
        }

        Mock Get-AdminAuditLogConfig {
            throw 'Get-AdminAuditLogConfig : The term is not recognized'
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/SOC2/Get-SOC2SecurityControls.ps1"
    }

    It 'reports empty detection and triage samples as unverified' {
        ($results | Where-Object ControlId -eq 'S-07').Status | Should -Be 'Review'
        ($results | Where-Object ControlId -eq 'S-08').Status | Should -Be 'Review'
    }

    It 'Still returns 8 controls in fail scenario' {
        $results.Count | Should -Be 8
    }

    It 'S-01 fails with no MFA policy and Security Defaults off' {
        $check = $results | Where-Object { $_.ControlId -eq 'S-01' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'S-02 fails with no sign-in risk policies' {
        $check = $results | Where-Object { $_.ControlId -eq 'S-02' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'S-03 fails with no user risk policies' {
        $check = $results | Where-Object { $_.ControlId -eq 'S-03' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'S-04 fails when no admins have phishing-resistant MFA' {
        $check = $results | Where-Object { $_.ControlId -eq 'S-04' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'S-05 fails with 7 Global Admins (exceeds maximum of 4)' {
        $check = $results | Where-Object { $_.ControlId -eq 'S-05' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'All controls still have required properties in fail scenario' {
        foreach ($r in $results) {
            $r.PSObject.Properties.Name | Should -Contain 'Status'
            $r.PSObject.Properties.Name | Should -Contain 'ControlId'
        }
    }
}

Describe 'Get-SOC2SecurityControls - No Graph Connection' {
    BeforeAll {
        function Invoke-MgGraphRequest { param($Method, $Uri, $ErrorAction) }
        function Get-MgContext { }
        function Get-AdminAuditLogConfig { }
        function Get-Command { param($Name, $ErrorAction) }

        # Simulate no Graph connection
        Mock Get-MgContext { return $null }

        Mock Invoke-MgGraphRequest {
            throw 'Should not be called when not connected'
        }

        try {
            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            . "$PSScriptRoot/../../src/M365-Assess/SOC2/Get-SOC2SecurityControls.ps1" -ErrorAction SilentlyContinue
        }
        catch {
            # Expected — collector calls Write-Error when not connected
        }
    }

    It 'Does not call Graph API when not connected' {
        Should -Invoke Invoke-MgGraphRequest -Times 0 -Scope Describe
    }
}

Describe 'Get-SOC2SecurityControls - S-04 admin missing from the registration report' {
    BeforeAll {
        function Invoke-MgGraphRequest { param($Method, $Uri, $ErrorAction) }
        function Get-MgContext { }
        function Get-AdminAuditLogConfig { }
        function Get-Command { param($Name, $ErrorAction) }

        Mock Get-MgContext {
            return [PSCustomObject]@{ TenantId = '00000000-0000-0000-0000-000000000001'; Account = 'admin@contoso.com' }
        }

        Mock Invoke-MgGraphRequest {
            if ($Uri -match '/directoryRoles$') {
                return @{ value = @(@{ id = 'role-ga-001'; displayName = 'Global Administrator' }) }
            }
            if ($Uri -match 'directoryRoles/.+/members') {
                return @{ value = @(
                    @{ id = 'user-001'; '@odata.type' = '#microsoft.graph.user' }
                    @{ id = 'user-002'; '@odata.type' = '#microsoft.graph.user' }
                ) }
            }
            if ($Uri -match 'userRegistrationDetails/user-001$') {
                return @{ id = 'user-001'; methodsRegistered = @('passKeyDeviceBound') }
            }
            if ($Uri -match 'userRegistrationDetails') {
                throw 'Response status code does not indicate success: NotFound (Not Found).'
            }
            return @{ value = @() }
        }

        Mock Get-Command { return $null }
        Mock Get-AdminAuditLogConfig { throw 'Get-AdminAuditLogConfig : The term is not recognized' }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/SOC2/Get-SOC2SecurityControls.ps1"
    }

    It 'reports Review, not Pass or Fail, when an admin cannot be evaluated' {
        $check = $results | Where-Object { $_.ControlId -eq 'S-04' }
        $check.Status | Should -Be 'Review'
        $check.CurrentValue | Should -Be '1 of 2 Global Admins use phishing-resistant MFA (1 could not be read from the registration report)'
    }
}

Describe 'SOC 2 authoritative audit and alert evidence' {
    BeforeAll {
        function Get-MgContext { @{ TenantId = 'offline' } }
        function Invoke-MgGraphRequest {
            param($Uri, $Method, $Headers, $Body, $OutputType, $ErrorAction)
            if ($Uri -match 'alerts_v2') { return @{ value = $alertSample } }
            return @{ value = @() }
        }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        $collector = "$PSScriptRoot/../../src/M365-Assess/SOC2/Get-SOC2SecurityControls.ps1"
    }

    It 'uses the captured Exchange value <Flag> for S-06' -ForEach @(
        @{Flag=$true; Expected='Pass'}
        @{Flag=$false; Expected='Fail'}
        @{Flag='False'; Expected='Review'}
        @{Flag=$null; Expected='Review'}
    ) {
        $audit = [pscustomobject]@{ Enabled=$Flag; Source='Exchange Online'; CollectedAt='2026-01-10T00:00:00Z' }
        $rows = & $collector -AuditConfigEvidence $audit -WarningAction SilentlyContinue
        ($rows | Where-Object ControlId -eq 'S-06').Status | Should -Be $Expected
    }

    It 'counts only explicit triage states and keeps activity separate from triage' {
        $alertSample = @(@{ id='1'; status='new' })
        $rows = & $collector -AuditConfigEvidence @{Error='Unavailable'} -WarningAction SilentlyContinue
        ($rows | Where-Object ControlId -eq 'S-07').Status | Should -Be 'Pass'
        ($rows | Where-Object ControlId -eq 'S-08').Status | Should -Be 'Fail'
        $alertSample += @{ id='2'; status='unknownFutureValue' }
        $rows = & $collector -AuditConfigEvidence @{Error='Unavailable'} -WarningAction SilentlyContinue
        ($rows | Where-Object ControlId -eq 'S-08').Status | Should -Be 'Review'
        $alertSample += @{ id='3'; status='inProgress' }
        $rows = & $collector -AuditConfigEvidence @{Error='Unavailable'} -WarningAction SilentlyContinue
        ($rows | Where-Object ControlId -eq 'S-08').CurrentValue | Should -Match '^1 of 3'
    }
}

Describe 'Get-SOC2SecurityControls - Global Administrators this tenant cannot see (#1405)' {
    BeforeAll {
        function Invoke-MgGraphRequest { param($Method, $Uri, $ErrorAction) }
        function Get-MgContext { }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        Mock Get-MgContext { [PSCustomObject]@{ TenantId = '00000000-0000-0000-0000-000000000001'; Account = 'admin@contoso.com' } }
        Mock Invoke-MgGraphRequest {
            switch -Regex ($Uri) {
                '/directoryRoles$' { return @{ value = @(@{ id = 'role-ga'; displayName = 'Global Administrator' }) } }
                'directoryRoles/.+/members' {
                    return @{ value = @(
                            @{ id = 'u1'; '@odata.type' = '#microsoft.graph.user' }
                            @{ id = 'g1'; displayName = 'Admins'; '@odata.type' = '#microsoft.graph.group' }
                        ) }
                }
                '/groups/g1/transitiveMembers' { return @{ value = @(@{ id = 'u2' }) } }
                'roleAssignments' {
                    if ($script:assignmentError) { throw $script:assignmentError }
                    return @{ value = @($script:assignments) }
                }
                'userRegistrationDetails' { return @{ id = ($Uri -split '/')[-1]; methodsRegistered = @('fido2SecurityKey') } }
                default { return @{ value = @() } }
            }
        }
        function Get-AdminControl {
            $results = . "$PSScriptRoot/../../src/M365-Assess/SOC2/Get-SOC2SecurityControls.ps1"
            @{ S04 = $results | Where-Object ControlId -EQ 'S-04'; S05 = $results | Where-Object ControlId -EQ 'S-05' }
        }
    }

    BeforeEach { $script:assignments = @(); $script:assignmentError = $null }

    It 'counts the people who hold the role through a group' {
        $controls = Get-AdminControl
        $controls.S04.Status | Should -Be 'Pass'
        $controls.S04.CurrentValue | Should -Be '2 of 2 Global Admins use phishing-resistant MFA'
        $controls.S05.Status | Should -Be 'Pass'
        $controls.S05.CurrentValue | Should -Be '2 Global Administrators'
    }

    It 'asks for a review when a partner group holds the role' {
        $script:assignments = @(@{ roleDefinitionId = '62e90394-69f5-4237-9190-012177145e10'; principalId = 'partner'; principalOrganizationId = 'other-tenant' })
        $controls = Get-AdminControl
        foreach ($control in $controls.S04, $controls.S05) {
            $control.Status | Should -Be 'Review'
            $control.CurrentValue | Should -Match 'not checked: 1 partner group'
        }
    }

    It 'asks for a review when partner groups cannot be read' {
        $script:assignmentError = '403 (Forbidden)'
        $controls = Get-AdminControl
        foreach ($control in $controls.S04, $controls.S05) {
            $control.Status | Should -Be 'Review'
            $control.CurrentValue | Should -Match 'partner groups could not be read'
        }
    }
}
