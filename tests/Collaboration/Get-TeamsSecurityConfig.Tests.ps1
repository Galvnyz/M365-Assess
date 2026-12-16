BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Get-TeamsSecurityConfig' {
    BeforeAll {
        # Stub the progress function so Add-Setting's guard passes
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        # Stub Get-MgContext so the connection check passes (delegated auth)
        function Get-MgContext {
            return @{
                TenantId = 'test-tenant-id'
                AuthType = 'Delegated'
                Account  = 'admin@contoso.com'
            }
        }

        # Stub Get-MgSubscribedSku to return a Teams-capable license
        function Get-MgSubscribedSku {
            return @(
                @{
                    SkuPartNumber = 'SPE_E5'
                    ConsumedUnits = 5
                    ServicePlans  = @(
                        @{ ServicePlanId = '57ff2da0-773e-42df-b2af-ffb7a2317929'; ProvisioningStatus = 'Success' }
                    )
                }
            )
        }

        # Mock Invoke-MgGraphRequest with realistic Teams data
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            switch -Wildcard ($Uri) {
                '*/v1.0/teamwork/teamsAppSettings' {
                    return @{
                        isChatResourceSpecificConsentEnabled = $false
                    }
                }
                '*/beta/teamwork/teamsClientConfiguration' {
                    return @{
                        allowTeamsConsumer        = $false
                        allowTeamsConsumerInbound = $false
                        allowDropBox              = $false
                        allowBox                  = $false
                        allowGoogleDrive          = $false
                        allowShareFile            = $false
                        allowEgnyte               = $false
                        allowEmailIntoChannel     = $false
                        allowFederatedUsers       = $false
                        allowedDomains            = @()
                        allowPublicUsers          = $false
                        allowGuestUser            = $false
                    }
                }
                '*/beta/teamwork/teamsMeetingPolicy' {
                    return @{
                        allowAnonymousUsersToJoinMeeting            = $false
                        allowAnonymousUsersToStartMeeting           = $false
                        autoAdmittedUsers                           = 'EveryoneInCompanyExcludingGuests'
                        allowPSTNUsersToBypassLobby                 = $false
                        allowExternalParticipantGiveRequestControl  = $false
                        meetingChatEnabledType                      = 'EnabledExceptAnonymous'
                        designatedPresenterRoleMode                 = 'OrganizerOnlyUserOverride'
                        allowExternalNonTrustedMeetingChat          = $false
                        allowCloudRecording                         = $false
                    }
                }
                '*/v1.0/teamwork' {
                    return @{ id = 'teamwork' }
                }
                default {
                    return @{ value = @() }
                }
            }
        }

        # Run the collector by dot-sourcing it
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-TeamsSecurityConfig.ps1"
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

    It 'All CheckIds use the TEAMS- prefix' {
        $withCheckId = $settings | Where-Object { $_.CheckId -and $_.CheckId.Trim() -ne '' }
        foreach ($s in $withCheckId) {
            $s.CheckId | Should -Match '^TEAMS-' `
                -Because "CheckId '$($s.CheckId)' should use TEAMS- prefix"
        }
    }

    It 'Chat resource-specific consent passes when disabled' {
        $appCheck = $settings | Where-Object {
            $_.CheckId -like 'TEAMS-APPS-001*' -and $_.Setting -eq 'Chat Resource-Specific Consent'
        }
        $appCheck | Should -Not -BeNullOrEmpty
        $appCheck.Status | Should -Be 'Pass'
    }

    It 'Communication with unmanaged Teams users passes when disabled' {
        $consumerCheck = $settings | Where-Object {
            $_.CheckId -like 'TEAMS-EXTACCESS-001*' -and $_.Setting -eq 'Communication with Unmanaged Teams Users'
        }
        $consumerCheck | Should -Not -BeNullOrEmpty
        $consumerCheck.Status | Should -Be 'Pass'
    }

    It 'Anonymous users join meeting passes when disabled' {
        $anonCheck = $settings | Where-Object {
            $_.CheckId -like 'TEAMS-MEETING-001*' -and $_.Setting -eq 'Anonymous Users Can Join Meeting'
        }
        $anonCheck | Should -Not -BeNullOrEmpty
        $anonCheck.Status | Should -Be 'Pass'
    }

    It 'Third-party cloud storage passes when all disabled' {
        $cloudCheck = $settings | Where-Object {
            $_.CheckId -like 'TEAMS-CLIENT-001*' -and $_.Setting -eq 'Third-Party Cloud Storage'
        }
        $cloudCheck | Should -Not -BeNullOrEmpty
        $cloudCheck.Status | Should -Be 'Pass'
    }

    It 'External domain access passes when disabled' {
        $extDomain = $settings | Where-Object {
            $_.CheckId -like 'TEAMS-EXTACCESS-003*' -and $_.Setting -eq 'External Domain Access'
        }
        $extDomain | Should -Not -BeNullOrEmpty
        $extDomain.Status | Should -Be 'Pass'
    }

    It 'Default presenter role passes when OrganizerOnlyUserOverride' {
        $presenterCheck = $settings | Where-Object {
            $_.CheckId -like 'TEAMS-MEETING-007*' -and $_.Setting -eq 'Default Presenter Role'
        }
        $presenterCheck | Should -Not -BeNullOrEmpty
        $presenterCheck.Status | Should -Be 'Pass'
    }

    It 'Guest access to Teams passes when off (#1124)' {
        $check = $settings | Where-Object { $_.Setting -eq 'Guest Access to Teams' }
        $check | Should -Not -BeNullOrEmpty
        $check.CheckId | Should -BeLike 'TEAMS-GUEST-001*'
        $check.Status | Should -Be 'Pass'
        $check.CurrentValue | Should -Be 'Off'
    }

    It 'Produces settings across multiple categories' {
        $categories = $settings | Select-Object -ExpandProperty Category -Unique
        $categories.Count | Should -BeGreaterOrEqual 3
    }

    # Exact set (#1053): a count floor still passed when checks vanished.
    It 'emits exactly the expected checks' {
        $expected = @(
            'TEAMS-APPS-001'
            'TEAMS-APPS-002'
            'TEAMS-CLIENT-001'
            'TEAMS-CLIENT-002'
            'TEAMS-EXTACCESS-001'
            'TEAMS-EXTACCESS-002'
            'TEAMS-EXTACCESS-003'
            'TEAMS-EXTACCESS-004'
            'TEAMS-GUEST-001'
            'TEAMS-INFO-001'
            'TEAMS-MEETING-001'
            'TEAMS-MEETING-002'
            'TEAMS-MEETING-003'
            'TEAMS-MEETING-004'
            'TEAMS-MEETING-005'
            'TEAMS-MEETING-006'
            'TEAMS-MEETING-007'
            'TEAMS-MEETING-008'
            'TEAMS-MEETING-009'
            'TEAMS-REPORTING-001'
        )
        $actual = @($settings | ForEach-Object { $_.CheckId -replace '\.\d+$', '' } | Where-Object { $_ } | Sort-Object -Unique)
        $actual | Should -Be $expected
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-TeamsSecurityConfig - sovereign-cloud endpoint gaps emit Skipped (#940)' {
    # In GCC High the beta /teamwork/teamsClientConfiguration and
    # /teamwork/teamsMeetingPolicy endpoints return 400 (no v1.0 equivalent exists,
    # confirmed against Microsoft's Graph v1.0 Teams API reference). Rather than
    # WARN-and-omit, the dependent checks must emit Skipped so they appear in the
    # report's not-assessed group. The v1.0 endpoints (teamsAppSettings, teamwork)
    # still return data and their checks must still run.
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }
        function global:Get-MgContext {
            return @{ TenantId = 'test-tenant-id'; AuthType = 'Delegated'; Account = 'admin@contoso.com' }
        }
        function global:Get-MgSubscribedSku {
            return @(
                @{
                    SkuPartNumber = 'SPE_E5_USGOV_GCCHIGH'
                    ConsumedUnits = 5
                    ServicePlans  = @(
                        @{ ServicePlanId = '9953b155-8aef-4c56-92f3-72b0487fce41'; ProvisioningStatus = 'Success' }
                    )
                }
            )
        }
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            switch -Wildcard ($Uri) {
                '*teamsClientConfiguration*' { throw 'Response status code does not indicate success: BadRequest (Bad Request).' }
                '*teamsMeetingPolicy*'       { throw 'Response status code does not indicate success: BadRequest (Bad Request).' }
                '*/v1.0/teamwork/teamsAppSettings' { return @{ isChatResourceSpecificConsentEnabled = $false } }
                '*/v1.0/teamwork'                  { return @{ id = 'teamwork' } }
                default                            { return @{ value = @() } }
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-TeamsSecurityConfig.ps1"
    }

    It 'emits Skipped for every meeting-policy check when the endpoint 400s' {
        $meeting = $settings | Where-Object { $_.CheckId -like 'TEAMS-MEETING-*' }
        $meeting | Should -Not -BeNullOrEmpty
        ($meeting | Where-Object { $_.Status -ne 'Skipped' }) | Should -BeNullOrEmpty
    }

    It 'emits Skipped for every client-configuration check when the endpoint 400s' {
        $clientChecks = $settings | Where-Object {
            $_.CheckId -like 'TEAMS-EXTACCESS-*' -or $_.CheckId -like 'TEAMS-CLIENT-*' -or $_.CheckId -like 'TEAMS-GUEST-*'
        }
        $clientChecks | Should -Not -BeNullOrEmpty
        ($clientChecks | Where-Object { $_.Status -ne 'Skipped' }) | Should -BeNullOrEmpty
    }

    It 'still runs checks from v1.0 endpoints that work (teamsAppSettings -> Pass)' {
        $apps = $settings | Where-Object { $_.CheckId -like 'TEAMS-APPS-001*' }
        $apps | Should -Not -BeNullOrEmpty
        $apps.Status | Should -Be 'Pass'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgContext -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgSubscribedSku -ErrorAction SilentlyContinue
    }
}

Describe 'Get-TeamsSecurityConfig - App-Only Auth' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        # Every check the collector reports. When Teams cannot be assessed at all,
        # each one must still appear with a reason instead of silently vanishing (#1049).
        $script:expectedTeamsChecks = @(
            'TEAMS-APPS-001', 'TEAMS-EXTACCESS-001', 'TEAMS-EXTACCESS-002', 'TEAMS-CLIENT-001',
            'TEAMS-CLIENT-002', 'TEAMS-EXTACCESS-003', 'TEAMS-EXTACCESS-004', 'TEAMS-GUEST-001',
            'TEAMS-MEETING-001', 'TEAMS-MEETING-002', 'TEAMS-MEETING-003', 'TEAMS-MEETING-004',
            'TEAMS-MEETING-005', 'TEAMS-MEETING-006', 'TEAMS-MEETING-007', 'TEAMS-MEETING-008',
            'TEAMS-MEETING-009', 'TEAMS-INFO-001', 'TEAMS-APPS-002', 'TEAMS-REPORTING-001'
        )

        # Stub Get-MgContext as app-only auth (no Account, has AppName)
        function Get-MgContext {
            return @{
                TenantId = 'test-tenant-id'
                AuthType = 'AppOnly'
                AppName  = 'TestApp'
            }
        }
        Mock Invoke-MgGraphRequest { throw 'Graph must not be called under app-only auth' }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        $raw = . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-TeamsSecurityConfig.ps1" 3>&1
        $script:warnings = @($raw | Where-Object { $_ -is [System.Management.Automation.WarningRecord] })
        $script:collectorOutput = @($raw | Where-Object { $_ -isnot [System.Management.Automation.WarningRecord] })
    }

    Context 'when Teams settings cannot be read with an app-only token' {
        It 'should report every Teams check instead of returning nothing' {
            $ids = @($script:collectorOutput | ForEach-Object { $_.CheckId -replace '\.\d+$', '' })
            $ids | Sort-Object | Should -Be ($script:expectedTeamsChecks | Sort-Object)
        }

        It 'should mark every check Skipped with the reason and next step' {
            $script:collectorOutput | ForEach-Object {
                $_.Status | Should -Be 'Skipped'
                $_.CurrentValue | Should -Be 'Not assessed'
                $_.Remediation | Should -Match 'delegated \(interactive\)'
            }
        }

        It 'should warn with the GraphCollectionIncomplete marker so the run records the collector as Partial' {
            $marked = @($script:warnings | Where-Object { $_.Message -like 'GraphCollectionIncomplete:*' })
            $marked.Count | Should -Be 1
            New-CollectionIssue -Message $marked[0].Message -Section Collaboration -Collector 'Teams Security Config' |
                Should -Not -BeNullOrEmpty
        }

        It 'should not call Graph' {
            Should -Invoke Invoke-MgGraphRequest -Times 0 -Exactly
        }
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-TeamsSecurityConfig - Sovereign Cloud Teams Licenses (#940 gate)' {
    # The 2026-06-12 GCC High live run showed the license gate false-negativing on a
    # tenant with 5 assigned SPE_E5_USGOV_GCCHIGH seats: the gate only knew the
    # commercial TEAMS1 plan id (plus a GUID that is actually WHITEBOARD_PLAN3).
    # Sovereign clouds use distinct Teams service plans, verified against Microsoft's
    # licensing-service-plan-reference CSV:
    #   GCC      TEAMS_GOV         304767db-7d23-49e8-a945-4a7eb65f9f28
    #   GCC High TEAMS_AR_GCCHIGH  9953b155-8aef-4c56-92f3-72b0487fce41
    #   DoD      TEAMS_AR_DOD      fd500458-c24c-478e-856c-a6067a8376cd

    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function global:Get-MgContext {
            return @{
                TenantId = 'test-tenant-id'
                AuthType = 'Delegated'
                Account  = 'admin@contoso.com'
            }
        }

        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            return @{ value = @() }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
    }

    It 'should proceed with Teams checks when the tenant has <CloudName> licensing' -ForEach @(
        @{ CloudName = 'GCC';      SkuPart = 'M365_G5_GOV';          PlanId = '304767db-7d23-49e8-a945-4a7eb65f9f28' }
        @{ CloudName = 'GCC High'; SkuPart = 'SPE_E5_USGOV_GCCHIGH'; PlanId = '9953b155-8aef-4c56-92f3-72b0487fce41' }
        @{ CloudName = 'DoD';      SkuPart = 'SPE_E5_USGOV_DOD';     PlanId = 'fd500458-c24c-478e-856c-a6067a8376cd' }
    ) {
        $localSkuPart = $SkuPart
        $localPlanId  = $PlanId
        function global:Get-MgSubscribedSku {
            return @(
                @{
                    SkuPartNumber = $localSkuPart
                    ConsumedUnits = 5
                    ServicePlans  = @(
                        @{ ServicePlanId = $localPlanId; ProvisioningStatus = 'Success' }
                    )
                }
            )
        }

        $output = . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-TeamsSecurityConfig.ps1"

        # The license gate must not skip — the collector should reach the checks
        # and emit settings (mocked Graph responses produce Review/Fail results).
        @($output).Count | Should -BeGreaterThan 0 `
            -Because "a $CloudName tenant with an assigned Teams service plan must not be skipped"
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgContext -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgSubscribedSku -ErrorAction SilentlyContinue
    }
}

Describe 'Get-TeamsSecurityConfig - No Teams License' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        $script:expectedTeamsChecks = @(
            'TEAMS-APPS-001', 'TEAMS-EXTACCESS-001', 'TEAMS-EXTACCESS-002', 'TEAMS-CLIENT-001',
            'TEAMS-CLIENT-002', 'TEAMS-EXTACCESS-003', 'TEAMS-EXTACCESS-004', 'TEAMS-GUEST-001',
            'TEAMS-MEETING-001', 'TEAMS-MEETING-002', 'TEAMS-MEETING-003', 'TEAMS-MEETING-004',
            'TEAMS-MEETING-005', 'TEAMS-MEETING-006', 'TEAMS-MEETING-007', 'TEAMS-MEETING-008',
            'TEAMS-MEETING-009', 'TEAMS-INFO-001', 'TEAMS-APPS-002', 'TEAMS-REPORTING-001'
        )

        # Stub Get-MgContext as delegated auth
        function Get-MgContext {
            return @{
                TenantId = 'test-tenant-id'
                AuthType = 'Delegated'
                Account  = 'admin@contoso.com'
            }
        }

        # Return SKUs with no Teams service plans
        function Get-MgSubscribedSku {
            return @(
                @{
                    SkuPartNumber = 'EXCHANGESTANDARD'
                    ConsumedUnits = 5
                    ServicePlans  = @(
                        @{ ServicePlanId = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'; ProvisioningStatus = 'Success' }
                    )
                }
            )
        }
        Mock Invoke-MgGraphRequest { throw 'Graph must not be called without a Teams licence' }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        $raw = . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-TeamsSecurityConfig.ps1" 3>&1
        $script:warnings = @($raw | Where-Object { $_ -is [System.Management.Automation.WarningRecord] })
        $script:collectorOutput = @($raw | Where-Object { $_ -isnot [System.Management.Automation.WarningRecord] })
    }

    Context 'when the tenant has no assigned Teams service plan' {
        It 'should report every Teams check as NotLicensed' {
            $ids = @($script:collectorOutput | ForEach-Object { $_.CheckId -replace '\.\d+$', '' })
            $ids | Sort-Object | Should -Be ($script:expectedTeamsChecks | Sort-Object)
            $script:collectorOutput | ForEach-Object { $_.Status | Should -Be 'NotLicensed' }
        }

        It 'should not mark the collector incomplete, because licensing was determined' {
            @($script:warnings | Where-Object { $_.Message -like 'GraphCollectionIncomplete:*' }).Count | Should -Be 0
            foreach ($w in $script:warnings) {
                New-CollectionIssue -Message $w.Message -Section Collaboration -Collector 'Teams Security Config' |
                    Should -BeNullOrEmpty
            }
        }
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}
