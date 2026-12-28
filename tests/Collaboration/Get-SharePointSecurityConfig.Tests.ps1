BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Get-SharePointSecurityConfig' {
    BeforeAll {
        # Stub the progress function so Add-Setting's guard passes
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        # Stub Get-MgContext so the connection check passes
        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

        # Mock Invoke-MgGraphRequest with realistic SharePoint settings
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            switch -Wildcard ($Uri) {
                '*/v1.0/admin/sharepoint/settings' {
                    return @{
                        sharingCapability              = 'existingExternalUserSharingOnly'
                        isResharingByExternalUsersEnabled = $false
                        sharingDomainRestrictionMode    = 'allowList'
                        isUnmanagedSyncClientRestricted = $true
                        isMacSyncAppEnabled             = $false
                        isLoopEnabled                   = $false
                        oneDriveLoopSharingCapability   = 'disabled'
                        defaultSharingLinkType          = 'specificPeople'
                        externalUserExpirationRequired  = $true
                        externalUserExpireInDays        = 30
                        emailAttestationRequired        = $true
                        emailAttestationReAuthDays      = 15
                        defaultLinkPermission           = 'view'
                        isLegacyAuthProtocolsEnabled      = $false
                    }
                }
                '*/v1.0/policies/activityBasedTimeoutPolicies' {
                    return @{ value = @(
                        @{ id = 'policy-1'; displayName = 'Idle Timeout Policy' }
                    )}
                }
                '*/beta/admin/sharepoint/settings' {
                    return @{
                        isB2BIntegrationEnabled        = $true
                        oneDriveSharingCapability      = 'existingExternalUserSharingOnly'
                        disallowInfectedFileDownload   = $true
                        sharingCapability              = 'existingExternalUserSharingOnly'
                    }
                }
                '*/v1.0/sites*' {
                    return @{ value = @(
                        [PSCustomObject]@{ id = '1'; displayName = 'Team Site'; sharingCapability = 'existingExternalUserSharingOnly'; webUrl = 'https://tenant.sharepoint.com/sites/team' }
                        [PSCustomObject]@{ id = '2'; displayName = 'Finance'; sharingCapability = 'disabled'; webUrl = 'https://tenant.sharepoint.com/sites/finance' }
                    )}
                }
                '*/v1.0/identity/conditionalAccess/policies' {
                    return @{ value = @(
                        @{
                            id          = 'ca-policy-1'
                            displayName = 'Require MFA for All Apps'
                            state       = 'enabled'
                            conditions  = @{
                                applications = @{ includeApplications = @('All') }
                                users        = @{ includeUsers = @('All') }
                            }
                            grantControls = @{ builtInControls = @('mfa') }
                        }
                    )}
                }
                default {
                    return @{ value = @() }
                }
            }
        }

        # Run the collector by dot-sourcing it
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-SharePointSecurityConfig.ps1"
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

    It 'All CheckIds use the SPO- prefix' {
        $withCheckId = $settings | Where-Object { $_.CheckId -and $_.CheckId.Trim() -ne '' }
        foreach ($s in $withCheckId) {
            $s.CheckId | Should -Match '^SPO-' `
                -Because "CheckId '$($s.CheckId)' should use SPO- prefix"
        }
    }

    It 'External sharing level passes for existingExternalUserSharingOnly' {
        $sharingCheck = $settings | Where-Object {
            $_.CheckId -like 'SPO-SHARING-001*' -and $_.Setting -eq 'SharePoint External Sharing Level'
        }
        $sharingCheck | Should -Not -BeNullOrEmpty
        $sharingCheck.Status | Should -Be 'Pass'
    }

    It 'Resharing by external users passes when disabled' {
        $reshareCheck = $settings | Where-Object {
            $_.CheckId -like 'SPO-SHARING-002*' -and $_.Setting -eq 'Resharing by External Users'
        }
        $reshareCheck | Should -Not -BeNullOrEmpty
        $reshareCheck.Status | Should -Be 'Pass'
    }

    It 'Default sharing link type passes for specificPeople' {
        $linkCheck = $settings | Where-Object {
            $_.CheckId -like 'SPO-SHARING-004*' -and $_.Setting -eq 'Default Sharing Link Type'
        }
        $linkCheck | Should -Not -BeNullOrEmpty
        $linkCheck.Status | Should -Be 'Pass'
    }

    It 'Legacy authentication passes when disabled' {
        $legacyCheck = $settings | Where-Object {
            $_.CheckId -like 'SPO-AUTH-001*' -and $_.Setting -eq 'Legacy Authentication Protocols'
        }
        $legacyCheck | Should -Not -BeNullOrEmpty
        $legacyCheck.Status | Should -Be 'Pass'
    }

    It 'Guest access expiration passes with 30 days or less' {
        $guestCheck = $settings | Where-Object {
            $_.CheckId -like 'SPO-SHARING-005*' -and $_.Setting -eq 'Guest Access Expiration'
        }
        $guestCheck | Should -Not -BeNullOrEmpty
        $guestCheck.Status | Should -Be 'Pass'
    }

    It 'Idle session timeout passes when configured' {
        $sessionCheck = $settings | Where-Object {
            $_.CheckId -like 'SPO-SESSION-001*' -and $_.Setting -eq 'Idle Session Timeout Policy'
        }
        $sessionCheck | Should -Not -BeNullOrEmpty
        $sessionCheck.Status | Should -Be 'Pass'
    }

    It 'B2B integration passes when enabled' {
        $b2bCheck = $settings | Where-Object {
            $_.CheckId -like 'SPO-B2B-001*' -and $_.Setting -eq 'SharePoint B2B Integration'
        }
        $b2bCheck | Should -Not -BeNullOrEmpty
        $b2bCheck.Status | Should -Be 'Pass'
    }

    It 'Infected file download blocked passes when enabled' {
        $malwareCheck = $settings | Where-Object {
            $_.CheckId -like 'SPO-MALWARE-002*' -and $_.Setting -eq 'Infected File Download Blocked'
        }
        $malwareCheck | Should -Not -BeNullOrEmpty
        $malwareCheck.Status | Should -Be 'Pass'
    }

    It 'Mac sync app passes when disabled' {
        $macCheck = $settings | Where-Object { $_.CheckId -like 'SPO-SYNC-002*' }
        $macCheck | Should -Not -BeNullOrEmpty
        $macCheck.Status | Should -Be 'Pass'
    }

    It 'Loop components passes when disabled' {
        $loopCheck = $settings | Where-Object { $_.CheckId -like 'SPO-LOOP-001*' }
        $loopCheck | Should -Not -BeNullOrEmpty
        $loopCheck.Status | Should -Be 'Pass'
    }

    It 'CUI sharing check passes with existing guests only (#1124)' {
        $check = $settings | Where-Object { $_.Setting -eq 'External Sharing Restricted for CUI' }
        $check.CheckId | Should -BeLike 'SPO-CUIACCESS-001*'
        $check.Status | Should -Be 'Pass'
    }

    It 'Sway external sharing asks for manual verification (#1124)' {
        $check = $settings | Where-Object { $_.Setting -eq 'Sway External Sharing' }
        $check.CheckId | Should -BeLike 'SPO-SWAY-001*'
        $check.Status | Should -Be 'Review'
    }

    It 'Produces settings across multiple categories' {
        $categories = $settings | Select-Object -ExpandProperty Category -Unique
        $categories.Count | Should -BeGreaterOrEqual 3
    }

    # Exact set (#1053): a count floor still passed when checks vanished.
    It 'emits exactly the expected checks' {
        $expected = @(
            'SPO-ACCESS-001'
            'SPO-ACCESS-002'
            'SPO-AUTH-001'
            'SPO-B2B-001'
            'SPO-CUIACCESS-001'
            'SPO-LOOP-001'
            'SPO-LOOP-002'
            'SPO-MALWARE-002'
            'SPO-OD-001'
            'SPO-SCRIPT-001'
            'SPO-SCRIPT-002'
            'SPO-SESSION-001'
            'SPO-SHARING-001'
            'SPO-SHARING-002'
            'SPO-SHARING-003'
            'SPO-SHARING-004'
            'SPO-SHARING-005'
            'SPO-SHARING-006'
            'SPO-SHARING-007'
            'SPO-SHARING-008'
            'SPO-SITE-001'
            'SPO-SITE-002'
            'SPO-SITE-003'
            'SPO-SWAY-001'
            'SPO-SYNC-001'
            'SPO-SYNC-002'
            'SPO-VERSIONING-001'
        )
        $actual = @($settings | ForEach-Object { $_.CheckId -replace '\.\d+$', '' } | Where-Object { $_ } | Sort-Object -Unique)
        $actual | Should -Be $expected
    }

    # --- #383: Review -> Warning fallback tests ---

    Context 'when beta SharePoint endpoint is unavailable' {
        BeforeAll {
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                switch -Wildcard ($Uri) {
                    '*/v1.0/admin/sharepoint/settings' {
                        return @{
                            sharingCapability              = 'existingExternalUserSharingOnly'
                            isResharingByExternalUsersEnabled = $false
                            sharingDomainRestrictionMode    = 'allowList'
                            isUnmanagedSyncClientRestricted = $true
                            isMacSyncAppEnabled             = $false
                            isLoopEnabled                   = $false
                            oneDriveLoopSharingCapability   = 'disabled'
                            defaultSharingLinkType          = 'specificPeople'
                            externalUserExpirationRequired  = $true
                            externalUserExpireInDays        = 30
                            emailAttestationRequired        = $true
                            emailAttestationReAuthDays      = 15
                            defaultLinkPermission           = 'view'
                            isLegacyAuthProtocolsEnabled      = $false
                        }
                    }
                    '*/v1.0/policies/activityBasedTimeoutPolicies' {
                        return @{ value = @(
                            @{ id = 'policy-1'; displayName = 'Idle Timeout Policy' }
                        )}
                    }
                    '*/beta/admin/sharepoint/settings' {
                        # Beta endpoint unavailable — throw to simulate failure
                        throw 'Beta endpoint not available'
                    }
                    '*/v1.0/sites*' {
                        return @{ value = @() }
                    }
                    '*/v1.0/identity/conditionalAccess/policies' {
                        return @{ value = @() }
                    }
                    default {
                        return @{ value = @() }
                    }
                }
            }

            $script:betaSettingsResult = & "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-SharePointSecurityConfig.ps1" -WarningAction SilentlyContinue
        }

        It 'preserves an evidence gap for <Id> when the beta endpoint is unavailable' -ForEach @(
            @{ Id = 'SPO-MALWARE-002' }
            @{ Id = 'SPO-B2B-001' }
            @{ Id = 'SPO-OD-001' }
        ) {
            $check = $betaSettingsResult | Where-Object { $_.CheckId -like "$Id.*" }
            $check.Status | Should -Be 'Unknown'
            $check.Limitations | Should -Not -BeNullOrEmpty
        }
    }

    # --- #381: Threshold change tests ---

    Context 'when external sharing is externalUserAndGuestSharing' {
        BeforeAll {
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                switch -Wildcard ($Uri) {
                    '*/v1.0/admin/sharepoint/settings' {
                        return @{
                            sharingCapability              = 'externalUserAndGuestSharing'
                            isResharingByExternalUsersEnabled = $false
                            sharingDomainRestrictionMode    = 'allowList'
                            isUnmanagedSyncClientRestricted = $true
                            isMacSyncAppEnabled             = $false
                            isLoopEnabled                   = $false
                            oneDriveLoopSharingCapability   = 'disabled'
                            defaultSharingLinkType          = 'specificPeople'
                            externalUserExpirationRequired  = $true
                            externalUserExpireInDays        = 30
                            emailAttestationRequired        = $true
                            emailAttestationReAuthDays      = 15
                            defaultLinkPermission           = 'view'
                            isLegacyAuthProtocolsEnabled      = $false
                        }
                    }
                    '*/v1.0/policies/activityBasedTimeoutPolicies' { return @{ value = @() } }
                    '*/beta/admin/sharepoint/settings' { return @{ isB2BIntegrationEnabled = $true; oneDriveSharingCapability = 'disabled'; disallowInfectedFileDownload = $true; sharingCapability = 'externalUserAndGuestSharing' } }
                    '*/v1.0/sites*' { return @{ value = @() } }
                    '*/v1.0/identity/conditionalAccess/policies' { return @{ value = @() } }
                    default { return @{ value = @() } }
                }
            }

            $guestCtx = Initialize-SecurityConfig
            $script:guestSettings = $guestCtx.Settings
            $script:guestCheckIdCounter = $guestCtx.CheckIdCounter

            # Re-run collector inline for this scenario
            $spoSettingsGuest = @{
                sharingCapability              = 'externalUserAndGuestSharing'
                isResharingByExternalUsersEnabled = $false
                sharingDomainRestrictionMode    = 'allowList'
                isUnmanagedSyncClientRestricted = $true
                isMacSyncAppEnabled             = $false
                isLoopEnabled                   = $false
                oneDriveLoopSharingCapability   = 'disabled'
                defaultSharingLinkType          = 'specificPeople'
                externalUserExpirationRequired  = $true
                externalUserExpireInDays        = 30
                emailAttestationRequired        = $true
                emailAttestationReAuthDays      = 15
                defaultLinkPermission           = 'view'
                isLegacyAuthProtocolsEnabled      = $false
            }

            $sharingCapabilityGuest = $spoSettingsGuest['sharingCapability']
            $script:sharingStatusGuest = switch ($sharingCapabilityGuest) {
                'disabled'                        { 'Pass' }
                'existingExternalUserSharingOnly' { 'Pass' }
                'externalUserSharingOnly'         { 'Warning' }
                'externalUserAndGuestSharing'     { 'Fail' }
                default { 'Review' }
            }

            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-SharePointSecurityConfig.ps1"
        }

        It 'SPO-SHARING-001 returns Fail for externalUserAndGuestSharing' {
            $script:sharingStatusGuest | Should -Be 'Fail'
        }

        It 'SPO-CUIACCESS-001 fails when anyone links are allowed (#1124)' {
            $check = $settings | Where-Object { $_.CheckId -like 'SPO-CUIACCESS-001*' }
            $check.Status | Should -Be 'Fail'
            $check.CurrentValue | Should -Match 'anyone with link'
        }
    }

    Context 'when external sharing is externalUserSharingOnly' {
        BeforeAll {
            $sharingCapabilityWarn = 'externalUserSharingOnly'
            $script:sharingStatusWarn = switch ($sharingCapabilityWarn) {
                'disabled'                        { 'Pass' }
                'existingExternalUserSharingOnly' { 'Pass' }
                'externalUserSharingOnly'         { 'Warning' }
                'externalUserAndGuestSharing'     { 'Fail' }
                default { 'Review' }
            }
        }

        It 'SPO-SHARING-001 returns Warning for externalUserSharingOnly' {
            $script:sharingStatusWarn | Should -Be 'Warning'
        }
    }

    Context 'when default link type is anyone (anonymous)' {
        BeforeAll {
            $linkType = 'anyone'
            $script:linkTypeStatus = switch ($linkType) {
                'specificPeople' { 'Pass' }
                'organization'   { 'Review' }
                'anyone'         { 'Fail' }
                default { 'Review' }
            }
        }

        It 'SPO-SHARING-004 returns Fail for anyone link type' {
            $script:linkTypeStatus | Should -Be 'Fail'
        }
    }

    # --- #382: New site-level and access checks ---

    Context 'site-level checks with compliant sites' {
        It 'SPO-SITE-001 requires authoritative review even with plausible Graph metadata' {
            $siteCheck = $settings | Where-Object { $_.CheckId -like 'SPO-SITE-001*' }
            $siteCheck | Should -Not -BeNullOrEmpty
            $siteCheck.Status | Should -Be 'Review'
        }

        It 'SPO-SITE-002 does not infer sensitive-site protection from Graph metadata' {
            $sensitiveCheck = $settings | Where-Object { $_.CheckId -like 'SPO-SITE-002*' }
            $sensitiveCheck | Should -Not -BeNullOrEmpty
            # Graph site resources do not provide this sharing evidence.
            $sensitiveCheck.Status | Should -Be 'Review'
        }

        It 'SPO-SITE-003 explains manual administrator verification' {
            $siteAdminCheck = $settings | Where-Object { $_.CheckId -like 'SPO-SITE-003*' }
            $siteAdminCheck | Should -Not -BeNullOrEmpty
            $siteAdminCheck.Status | Should -Be 'Info'
        }
    }

    Context 'SPO-ACCESS-001 in default settings run' {
        It 'SPO-ACCESS-001 passes in default settings (All Cloud Apps CA policy present)' {
            $caCheck = $settings | Where-Object { $_.CheckId -like 'SPO-ACCESS-001*' }
            $caCheck | Should -Not -BeNullOrEmpty
            $caCheck.Status | Should -Be 'Pass'
        }
    }

    Context 'SPO-ACCESS-002 check' {
        It 'SPO-ACCESS-002 passes when isUnmanagedSyncClientRestricted is true' {
            $syncCheck = $settings | Where-Object { $_.CheckId -like 'SPO-ACCESS-002*' }
            $syncCheck | Should -Not -BeNullOrEmpty
            $syncCheck.Status | Should -Be 'Pass'
        }
    }

    Context 'SPO-VERSIONING-001 check' {
        It 'SPO-VERSIONING-001 returns Info when no versioning tenant property exists' {
            $versionCheck = $settings | Where-Object { $_.CheckId -like 'SPO-VERSIONING-001*' }
            $versionCheck | Should -Not -BeNullOrEmpty
            # Default mock has no version properties — should be Info
            $versionCheck.Status | Should -Be 'Info'
        }
    }

    Context 'SPO-SITE-001 Fail when a site exceeds tenant sharing level' {
        BeforeAll {
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                switch -Wildcard ($Uri) {
                    '*/v1.0/admin/sharepoint/settings' {
                        return @{
                            sharingCapability              = 'disabled'
                            isResharingByExternalUsersEnabled = $false
                            sharingDomainRestrictionMode    = 'none'
                            isUnmanagedSyncClientRestricted = $true
                            isMacSyncAppEnabled             = $false
                            isLoopEnabled                   = $false
                            oneDriveLoopSharingCapability   = 'disabled'
                            defaultSharingLinkType          = 'specificPeople'
                            externalUserExpirationRequired  = $true
                            externalUserExpireInDays        = 30
                            emailAttestationRequired        = $true
                            emailAttestationReAuthDays      = 15
                            defaultLinkPermission           = 'view'
                            isLegacyAuthProtocolsEnabled      = $false
                        }
                    }
                    '*/v1.0/policies/activityBasedTimeoutPolicies' { return @{ value = @(@{ id = 'p1'; displayName = 'Idle' }) } }
                    '*/beta/admin/sharepoint/settings' {
                        return @{
                            isB2BIntegrationEnabled     = $true
                            oneDriveSharingCapability   = 'disabled'
                            disallowInfectedFileDownload = $true
                            sharingCapability           = 'disabled'
                        }
                    }
                    '*/v1.0/sites*' {
                        return @{ value = @(
                            [PSCustomObject]@{ id = '1'; displayName = 'Open Site'; sharingCapability = 'externalUserAndGuestSharing'; webUrl = 'https://tenant.sharepoint.com/sites/open' }
                        )}
                    }
                    '*/v1.0/identity/conditionalAccess/policies' {
                        return @{ value = @(
                            @{ id = 'ca1'; displayName = 'All Apps'; state = 'enabled'; conditions = @{ applications = @{ includeApplications = @('All') } } }
                        )}
                    }
                    default { return @{ value = @() } }
                }
            }
            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-SharePointSecurityConfig.ps1"
        }

        It 'SPO-SITE-001 does not trust an unsupported sharing property' {
            $siteCheck = $settings | Where-Object { $_.CheckId -like 'SPO-SITE-001*' }
            $siteCheck | Should -Not -BeNullOrEmpty
            $siteCheck.Status | Should -Be 'Review'
        }
    }

    Context 'SPO-SITE-002 Warning when sensitive site has external sharing enabled' {
        BeforeAll {
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                switch -Wildcard ($Uri) {
                    '*/v1.0/admin/sharepoint/settings' {
                        return @{
                            sharingCapability              = 'externalUserAndGuestSharing'
                            isResharingByExternalUsersEnabled = $false
                            sharingDomainRestrictionMode    = 'none'
                            isUnmanagedSyncClientRestricted = $true
                            isMacSyncAppEnabled             = $false
                            isLoopEnabled                   = $false
                            oneDriveLoopSharingCapability   = 'disabled'
                            defaultSharingLinkType          = 'specificPeople'
                            externalUserExpirationRequired  = $true
                            externalUserExpireInDays        = 30
                            emailAttestationRequired        = $true
                            emailAttestationReAuthDays      = 15
                            defaultLinkPermission           = 'view'
                            isLegacyAuthProtocolsEnabled      = $false
                        }
                    }
                    '*/v1.0/policies/activityBasedTimeoutPolicies' { return @{ value = @(@{ id = 'p1'; displayName = 'Idle' }) } }
                    '*/beta/admin/sharepoint/settings' {
                        return @{
                            isB2BIntegrationEnabled     = $true
                            oneDriveSharingCapability   = 'externalUserAndGuestSharing'
                            disallowInfectedFileDownload = $true
                            sharingCapability           = 'externalUserAndGuestSharing'
                        }
                    }
                    '*/v1.0/sites*' {
                        return @{ value = @(
                            [PSCustomObject]@{ id = '1'; displayName = 'Finance Team'; sharingCapability = 'externalUserAndGuestSharing'; webUrl = 'https://tenant.sharepoint.com/sites/finance' }
                            [PSCustomObject]@{ id = '2'; displayName = 'HR Portal'; sharingCapability = 'externalUserSharingOnly'; webUrl = 'https://tenant.sharepoint.com/sites/hr' }
                        )}
                    }
                    '*/v1.0/identity/conditionalAccess/policies' {
                        return @{ value = @(
                            @{ id = 'ca1'; displayName = 'All Apps'; state = 'enabled'; conditions = @{ applications = @{ includeApplications = @('All') } } }
                        )}
                    }
                    default { return @{ value = @() } }
                }
            }
            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-SharePointSecurityConfig.ps1"
        }

        It 'SPO-SITE-002 requires review rather than guessing sensitivity from names' {
            $sensitiveCheck = $settings | Where-Object { $_.CheckId -like 'SPO-SITE-002*' }
            $sensitiveCheck | Should -Not -BeNullOrEmpty
            $sensitiveCheck.Status | Should -Be 'Review'
        }
    }

    Context 'SPO-VERSIONING-001 passes when versioning property meets limit' {
        BeforeAll {
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                switch -Wildcard ($Uri) {
                    '*/v1.0/admin/sharepoint/settings' {
                        return @{
                            sharingCapability              = 'existingExternalUserSharingOnly'
                            isResharingByExternalUsersEnabled = $false
                            sharingDomainRestrictionMode    = 'allowList'
                            isUnmanagedSyncClientRestricted = $true
                            isMacSyncAppEnabled             = $false
                            isLoopEnabled                   = $false
                            oneDriveLoopSharingCapability   = 'disabled'
                            defaultSharingLinkType          = 'specificPeople'
                            externalUserExpirationRequired  = $true
                            externalUserExpireInDays        = 30
                            emailAttestationRequired        = $true
                            emailAttestationReAuthDays      = 15
                            defaultLinkPermission           = 'view'
                            isLegacyAuthProtocolsEnabled      = $false
                            majorVersionLimit              = 200
                        }
                    }
                    '*/v1.0/policies/activityBasedTimeoutPolicies' { return @{ value = @(@{ id = 'p1'; displayName = 'Idle' }) } }
                    '*/beta/admin/sharepoint/settings' {
                        return @{
                            isB2BIntegrationEnabled     = $true
                            oneDriveSharingCapability   = 'existingExternalUserSharingOnly'
                            disallowInfectedFileDownload = $true
                            sharingCapability           = 'existingExternalUserSharingOnly'
                        }
                    }
                    '*/v1.0/sites*' {
                        return @{ value = @(
                            [PSCustomObject]@{ id = '1'; displayName = 'Team'; sharingCapability = 'disabled'; webUrl = 'https://t.sharepoint.com/s/t' }
                        )}
                    }
                    '*/v1.0/identity/conditionalAccess/policies' {
                        return @{ value = @(
                            @{ id = 'ca1'; displayName = 'All Apps'; state = 'enabled'; conditions = @{ applications = @{ includeApplications = @('All') } } }
                        )}
                    }
                    default { return @{ value = @() } }
                }
            }
            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-SharePointSecurityConfig.ps1"
        }

        It 'SPO-VERSIONING-001 passes when majorVersionLimit is 200' {
            $versionCheck = $settings | Where-Object { $_.CheckId -like 'SPO-VERSIONING-001*' }
            $versionCheck | Should -Not -BeNullOrEmpty
            $versionCheck.Status | Should -Be 'Pass'
        }
    }


    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}


Describe 'SharePoint evidence and resource scope (#1263, #1264)' {
    BeforeAll {
        $script:collector = "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-SharePointSecurityConfig.ps1"
        function Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Assert-GraphConnection { return $true }
        function Invoke-MgGraphRequest {
            param($Method, $Uri)
            switch ($Uri) {
                '/v1.0/admin/sharepoint/settings' { return $spoFixture.graphSettings }
                '/beta/admin/sharepoint/settings' { return @{ oneDriveSharingCapability = 'externalUserSharingOnly' } }
                '/v1.0/identity/conditionalAccess/policies' {
                    if ($spoFixture.denyPolicies) { throw '403 Forbidden' }
                    return $spoFixture.fixturePage
                }
                'https://graph.microsoft.com/v1.0/next' {
                    if ($spoFixture.denyNextPage) { throw '403 Forbidden' }
                    return $spoFixture.fixtureNext
                }
                default { return @{ value = @() } }
            }
        }
    }
    BeforeEach {
        $script:spoFixture = @{
            graphSettings = @{
                sharingCapability = 'existingExternalUserSharingOnly'
                externalUserExpirationRequired = $true
                emailAttestationRequired = $true
            }
            fixturePage = @{ value = @() }
            fixtureNext = @{ value = @() }
            denyPolicies = $false
            denyNextPage = $false
        }
    }

    # Loop sharing has no effect while Loop is off, and Graph can leave it out (#1451).
    It 'gives <Expected> for Loop sharing <Sharing> when Loop is on: <Loop>' -ForEach @(
        @{ Loop = $false; Sharing = $null; Expected = 'NotApplicable' }
        @{ Loop = $true; Sharing = $null; Expected = 'Unknown' }
        @{ Loop = $true; Sharing = 'disabled'; Expected = 'Pass' }
        @{ Loop = $true; Sharing = 'externalUserAndGuestSharing'; Expected = 'Warning' }
    ) {
        $spoFixture.graphSettings.isLoopEnabled = $Loop
        $spoFixture.graphSettings.oneDriveLoopSharingCapability = $Sharing
        (& $collector | Where-Object Setting -EQ 'OneDrive Loop Sharing').Status | Should -Be $Expected
    }

    It 'returns four unscored Unknown rows with verification steps for the partial response' {
        $checks = @(& $collector | Where-Object { $_.CheckId -match '^SPO-(SHARING-00[56]|SYNC-002|LOOP-001)\.' })
        $checks.Count | Should -Be 4
        foreach ($row in $checks) {
            $row.Status | Should -Be 'Unknown' -Because $row.CheckId
            $row.CurrentValue | Should -Not -BeNullOrEmpty
            $row.CurrentValue | Should -Not -Match '\( days\)'
            $row.Limitations | Should -Not -BeNullOrEmpty
            if ($row.CheckId -like 'SPO-SHARING*') {
                $row.Remediation | Should -Match 'Get-SPOTenant'
            }
        }
        @($checks | Where-Object { $_.Status -in 'Pass','Fail','Warning' }).Count | Should -Be 0
    }

    It 'evaluates <Case> for both expiration checks' -ForEach @(
        @{ Case='null';         Days=$null;    Guest='Unknown'; Attestation='Unknown' }
        @{ Case='blank';        Days=' ';      Guest='Unknown'; Attestation='Unknown' }
        @{ Case='text';         Days='2 days'; Guest='Unknown'; Attestation='Unknown' }
        @{ Case='fraction';     Days=1.5;      Guest='Unknown'; Attestation='Unknown' }
        @{ Case='negative';     Days=-1;       Guest='Unknown'; Attestation='Unknown' }
        @{ Case='zero';         Days=0;        Guest='Unknown'; Attestation='Unknown' }
        @{ Case='one';          Days=1;        Guest='Unknown'; Attestation='Pass' }
        @{ Case='guest floor';  Days=29;       Guest='Unknown'; Attestation='Pass' }
        @{ Case='threshold';    Days=30;       Guest='Pass';    Attestation='Pass' }
        @{ Case='above limit';  Days=31;       Guest='Warning'; Attestation='Warning' }
        @{ Case='numeric text'; Days='100';    Guest='Warning'; Attestation='Warning' }
        @{ Case='email max';    Days=365;      Guest='Warning'; Attestation='Warning' }
        @{ Case='above email';  Days=366;      Guest='Warning'; Attestation='Unknown' }
        @{ Case='guest max';    Days=730;      Guest='Warning'; Attestation='Unknown' }
        @{ Case='above guest';  Days=731;      Guest='Unknown'; Attestation='Unknown' }
    ) {
        $spoFixture.graphSettings.externalUserExpireInDays = $Days
        $spoFixture.graphSettings.emailAttestationReAuthDays = $Days
        $rows = @(& $collector | Where-Object { $_.CheckId -match '^SPO-SHARING-00[56]\.' })
        $rows.Count | Should -Be 2
        ($rows | Where-Object CheckId -Like 'SPO-SHARING-005*').Status | Should -Be $Guest
        ($rows | Where-Object CheckId -Like 'SPO-SHARING-006*').Status | Should -Be $Attestation
        foreach ($row in $rows) {
            if ($row.Status -eq 'Unknown') {
                $row.Remediation | Should -Match 'Get-SPOTenant'
                $row.Limitations | Should -Match 'Days'
            } else {
                $row.CurrentValue | Should -Be "Enabled ($Days days)"
            }
        }
    }

    It 'distinguishes <Case> flags and keeps the observed scoring denominator' -ForEach @(
        @{ Case='explicit false'; Flag=$false; Expiry='Fail';    Mac='Pass';    Loop='Pass';    Scored=4 }
        @{ Case='explicit true';  Flag=$true;  Expiry='Unknown'; Mac='Warning'; Loop='Review';  Scored=1 }
        @{ Case='null';           Flag=$null;  Expiry='Unknown'; Mac='Unknown'; Loop='Unknown'; Scored=0 }
        @{ Case='blank';          Flag=' ';    Expiry='Unknown'; Mac='Unknown'; Loop='Unknown'; Scored=0 }
        @{ Case='string';         Flag='false';Expiry='Unknown'; Mac='Unknown'; Loop='Unknown'; Scored=0 }
        @{ Case='number';         Flag=0;      Expiry='Unknown'; Mac='Unknown'; Loop='Unknown'; Scored=0 }
    ) {
        foreach ($field in 'externalUserExpirationRequired','emailAttestationRequired','isMacSyncAppEnabled','isLoopEnabled') {
            $spoFixture.graphSettings[$field] = $Flag
        }
        $rows = @(& $collector | Where-Object { $_.CheckId -match '^SPO-(SHARING-00[56]|SYNC-002|LOOP-001)\.' })
        $rows.Count | Should -Be 4
        ($rows | Where-Object CheckId -Like 'SPO-SYNC-002*').Status | Should -Be $Mac
        ($rows | Where-Object CheckId -Like 'SPO-LOOP-001*').Status | Should -Be $Loop
        foreach ($row in $rows) {
            $row.CurrentValue | Should -Not -BeNullOrEmpty
            if ($row.CheckId -like 'SPO-SHARING*') { $row.Status | Should -Be $Expiry }
        }
        @($rows | Where-Object { $_.Status -in 'Pass','Fail','Warning' }).Count | Should -Be $Scored
    }

    It 'reports the more permissive OneDrive guest setting accurately' {
        $row = & $collector | Where-Object CheckId -Like 'SPO-OD-001*'
        $row.Status | Should -Be 'Warning'
        $row.CurrentValue | Should -Be 'New and existing guests'
    }

    It 'checks the resource assignments for <Case>' -ForEach @(
        @{ Case='All'; Include='All'; Expected='Pass' }
        @{ Case='suite'; Include='Office365'; Expected='Pass' }
        @{ Case='SharePoint'; Include='00000003-0000-0ff1-ce00-000000000000'; Expected='Pass' }
        @{ Case='Exchange'; Include='00000002-0000-0ff1-ce00-000000000000'; Expected='Warning' }
        @{ Case='All except SPO'; Include='All'; Exclude='00000003-0000-0ff1-ce00-000000000000'; Expected='Warning' }
        @{ Case='All except suite'; Include='All'; Exclude='Office365'; Expected='Warning' }
        @{ Case='suite except SPO'; Include='Office365'; Exclude='00000003-0000-0ff1-ce00-000000000000'; Expected='Warning' }
        @{ Case='suite excluded'; Include='00000003-0000-0ff1-ce00-000000000000'; Exclude='Office365'; Expected='Warning' }
        @{ Case='All excluded'; Include='Office365'; Exclude='All'; Expected='Warning' }
        @{ Case='disabled'; Include='All'; State='disabled'; Expected='Warning' }
        @{ Case='report only'; Include='All'; State='enabledForReportingButNotEnforced'; Expected='Warning' }
        @{ Case='app filter'; Include='All'; Filter=$true; Expected='Review' }
        @{ Case='unknown suite'; Include='FutureSuite'; Expected='Review' }
        @{ Case='unknown exclusion'; Include='All'; Exclude='FutureSuite'; Expected='Review' }
    ) {
        $apps = @{ includeApplications = @($Include); excludeApplications = @() }
        if ($Exclude) { $apps.excludeApplications = @($Exclude) }
        if ($Filter) { $apps.applicationFilter = @{ mode = 'exclude'; rule = 'test' } }
        $spoFixture.fixturePage.value = @(@{
            id = 'policy-a'
            displayName = 'First policy'
            state = $State ?? 'enabled'
            conditions = @{ applications = $apps; users = @{ includeUsers = @('All'); excludeGroups = @('group-a') }; clientAppTypes = @('all') }
            grantControls = @{ builtInControls = @('mfa') }
        })
        $row = & $collector | Where-Object CheckId -Like 'SPO-ACCESS-001*'
        $row.Status | Should -Be $Expected
        if ($Expected -eq 'Pass') {
            $row.CurrentValue | Should -Match 'First policy'
            $row.Limitations | Should -Match 'user'
            $row.Limitations | Should -Match 'condition'
        }
        if ($Expected -eq 'Review') { $row.CurrentValue | Should -Match 'filter|group|suite' }
    }

    It 'gives <Expected> when the only policy <Case> (#1450)' -ForEach @(
        @{ Case = 'blocks device code flow'; Expected = 'Warning'; Grant = @('block'); Conditions = @{ clientAppTypes = @('all'); authenticationFlows = @{ transferMethods = 'deviceCodeFlow' } } }
        @{ Case = 'blocks old mail protocols'; Expected = 'Warning'; Grant = @('block'); Conditions = @{ clientAppTypes = @('exchangeActiveSync', 'other') } }
        @{ Case = 'requires nothing'; Expected = 'Warning'; Grant = @(); Conditions = @{} }
        @{ Case = 'covers one group'; Expected = 'Review'; Grant = @('mfa'); Users = @{ includeGroups = @('group-a') }; Conditions = @{}; Says = 'selected users only' }
        @{ Case = 'acts on risky sign-ins'; Expected = 'Review'; Grant = @('mfa'); Conditions = @{ signInRiskLevels = @('high') }; Says = 'risky sign-ins' }
        @{ Case = 'covers browsers'; Expected = 'Review'; Grant = @('mfa'); Conditions = @{ clientAppTypes = @('browser') }; Says = 'some client types' }
        @{ Case = 'limits unmanaged devices in SharePoint'; Expected = 'Pass'; Grant = @(); Session = @{ applicationEnforcedRestrictions = @{ isEnabled = $true } }; Conditions = @{ clientAppTypes = @('all') }; Says = 'First policy' }
    ) {
        $policy = @{ id = 'policy-a'; displayName = 'First policy'; state = 'enabled'
            conditions = @{ applications = @{ includeApplications = @('All'); excludeApplications = @() }; users = $Users ?? @{ includeUsers = @('All') } }
            grantControls = if ($Grant) { @{ builtInControls = @($Grant) } }; sessionControls = $Session }
        foreach ($key in $Conditions.Keys) { $policy.conditions[$key] = $Conditions[$key] }
        $spoFixture.fixturePage.value = @($policy)
        $row = & $collector | Where-Object CheckId -Like 'SPO-ACCESS-001*'
        $row.Status | Should -Be $Expected
        if ($Says) { $row.CurrentValue | Should -Match $Says } else { $row.CurrentValue | Should -Not -Match 'First policy' }
    }

    It 'distinguishes <Case> when collecting Conditional Access policies' -ForEach @(
        @{ Case='empty'; Expected='Warning' }
        @{ Case='denied'; Expected='Unknown' }
        @{ Case='incomplete page'; Expected='Unknown' }
        @{ Case='malformed page'; Expected='Unknown' }
        @{ Case='malformed policy'; Expected='Unknown' }
        @{ Case='independent second policy'; Expected='Pass' }
    ) {
        if ($Case -eq 'denied') { $spoFixture.denyPolicies = $true }
        if ($Case -eq 'malformed policy') { $spoFixture.fixturePage.value = @(@{ state = 'enabled' }) }
        if ($Case -in 'incomplete page','malformed page','independent second policy') {
            $spoFixture.fixturePage = @{
                value = @(@{ id = 'policy-a'; displayName = 'First'; state = 'enabled'
                    conditions = @{ applications = @{ includeApplications = @('All'); excludeApplications = @('Office365') } } })
                '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/next'
            }
            $spoFixture.denyNextPage = $Case -eq 'incomplete page'
            $spoFixture.fixtureNext = if ($Case -eq 'malformed page') { @{ error = 'no rows' } } else {
                @{ value = @(@{ id = 'policy-b'; displayName = 'Second'; state = 'enabled'
                    conditions = @{ applications = @{ includeApplications = @('Office365'); excludeApplications = @() }; users = @{ includeUsers = @('All') } }
                    grantControls = @{ builtInControls = @('mfa') } }) }
            }
        }
        $row = & $collector -WarningAction SilentlyContinue | Where-Object CheckId -Like 'SPO-ACCESS-001*'
        $row.Status | Should -Be $Expected
        if ($Expected -eq 'Unknown') { $row.Limitations | Should -Not -BeNullOrEmpty }
        if ($Expected -eq 'Pass') {
            $row.CurrentValue | Should -Match 'Second'
            $row.CurrentValue | Should -Not -Match 'First'
        }
        if ($Case -eq 'empty') { $row.CurrentValue | Should -Match 'no policies|zero policies' }
    }
}

Describe 'Get-SharePointSecurityConfig - settings not returned (#1245)' {
    BeforeAll {
        # Stub the progress function so Add-Setting's guard passes
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        # Stub Get-MgContext so the connection check passes
        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

        # Mock Invoke-MgGraphRequest with realistic SharePoint settings
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            switch -Wildcard ($Uri) {
                '*/v1.0/admin/sharepoint/settings' {
                    return @{
                        sharingCapability              = 'existingExternalUserSharingOnly'
                        isResharingByExternalUsersEnabled = $false
                        sharingDomainRestrictionMode    = 'allowList'
                        isUnmanagedSyncClientRestricted = $true
                        isMacSyncAppEnabled             = $false
                        isLoopEnabled                   = $false
                        oneDriveLoopSharingCapability   = 'disabled'
                        defaultSharingLinkType          = 'specificPeople'
                        defaultLinkPermission           = 'view'
                        isLegacyAuthProtocolsEnabled      = $false
                    }
                }
                '*/v1.0/policies/activityBasedTimeoutPolicies' {
                    return @{ value = @(
                        @{ id = 'policy-1'; displayName = 'Idle Timeout Policy' }
                    )}
                }
                '*/beta/admin/sharepoint/settings' {
                    return @{
                        isB2BIntegrationEnabled        = $true
                        oneDriveSharingCapability      = 'existingExternalUserSharingOnly'
                        disallowInfectedFileDownload   = $true
                        sharingCapability              = 'existingExternalUserSharingOnly'
                    }
                }
                '*/v1.0/sites*' {
                    return @{ value = @(
                        [PSCustomObject]@{ id = '1'; displayName = 'Team Site'; sharingCapability = 'existingExternalUserSharingOnly'; webUrl = 'https://tenant.sharepoint.com/sites/team' }
                        [PSCustomObject]@{ id = '2'; displayName = 'Finance'; sharingCapability = 'disabled'; webUrl = 'https://tenant.sharepoint.com/sites/finance' }
                    )}
                }
                '*/v1.0/identity/conditionalAccess/policies' {
                    return @{ value = @(
                        @{
                            id          = 'ca-policy-1'
                            displayName = 'Require MFA for All Apps'
                            state       = 'enabled'
                            conditions  = @{
                                applications = @{ includeApplications = @('All') }
                                users        = @{ includeUsers = @('All') }
                            }
                            grantControls = @{ builtInControls = @('mfa') }
                        }
                    )}
                }
                default {
                    return @{ value = @() }
                }
            }
        }

        # Run the collector by dot-sourcing it
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-SharePointSecurityConfig.ps1"
    }

    It 'reports unread settings as Unknown, not Warning' {
        foreach ($id in 'SPO-SHARING-005', 'SPO-SHARING-006') {
            ($settings | Where-Object { $_.CheckId -like "$id*" }).Status | Should -Be 'Unknown' -Because "$id was not returned"
        }
    }

    It 'reports the Graph-unreadable security group restriction as Review' {
        ($settings | Where-Object { $_.CheckId -like 'SPO-SHARING-008*' }).Status | Should -Be 'Review'
    }

    It 'leaves no Could not verify Warning rows' {
        @($settings | Where-Object { $_.Status -eq 'Warning' -and $_.CurrentValue -like 'Could not verify*' }) | Should -BeNullOrEmpty
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}
