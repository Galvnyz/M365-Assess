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
                '*/beta/teamwork/teamsAppSettings' {
                    return @{
                        isChatResourceSpecificConsentEnabled = $false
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

        # Teams PowerShell (MicrosoftTeams) reads with secure Global settings
        function Get-CsTenantFederationConfiguration {
            [PSCustomObject]@{
                AllowTeamsConsumer = $false; AllowTeamsConsumerInbound = $false
                AllowFederatedUsers = $false; AllowedDomains = $null; AllowPublicUsers = $false
            }
        }
        function Get-CsTeamsClientConfiguration {
            param($Identity)
            [PSCustomObject]@{
                AllowDropBox = $false; AllowBox = $false; AllowGoogleDrive = $false; AllowShareFile = $false
                AllowEgnyte = $false; AllowEmailIntoChannel = $false; AllowGuestUser = $false
            }
        }
        function Get-CsTeamsMeetingPolicy {
            param($Identity)
            [PSCustomObject]@{
                AllowAnonymousUsersToJoinMeeting = $false; AllowAnonymousUsersToStartMeeting = $false
                AutoAdmittedUsers = 'EveryoneInCompanyExcludingGuests'; AllowPSTNUsersToBypassLobby = $false
                AllowExternalParticipantGiveRequestControl = $false; MeetingChatEnabledType = 'EnabledExceptAnonymous'
                DesignatedPresenterRoleMode = 'OrganizerOnlyUserOverride'; AllowExternalNonTrustedMeetingChat = $false
                AllowCloudRecording = $false
            }
        }
        function Get-CsTeamsMessagingPolicy {
            param($Identity)
            [PSCustomObject]@{ AllowSecurityEndUserReporting = $true }
        }
        # Unified app management org-wide settings: third-party and custom apps off
        function Get-M365UnifiedTenantSettings {
            param([string[]]$SettingNames)
            @(
                [PSCustomObject]@{ SettingName = 'GlobalApp'; SettingValue = 'None' }
                [PSCustomObject]@{ SettingName = 'PrivateApp'; SettingValue = 'None' }
            )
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

    It 'Third-party and custom apps pass when both are off by default (CIS 8.4.1)' {
        $row = $settings | Where-Object Setting -EQ 'Third-Party App Permission Policies'
        $row.Status | Should -Be 'Pass'
        $row.CurrentValue | Should -Be 'Third-party apps available by default: None; custom apps available by default: None'
    }

    It 'Report a security concern passes when the Global messaging policy allows it' {
        ($settings | Where-Object Setting -EQ 'Report a Security Concern Enabled').Status | Should -Be 'Pass'
    }

    It 'Every meeting-policy check is evaluated from Teams PowerShell' {
        $meeting = @($settings | Where-Object { $_.CheckId -like 'TEAMS-MEETING-*' })
        $meeting.Count | Should -Be 9
        ($meeting | Where-Object Status -NE 'Pass') | Should -BeNullOrEmpty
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

Describe 'Get-TeamsSecurityConfig - Teams PowerShell not available' {
    # External access, client configuration, meeting and messaging settings have no
    # Graph API; they come from the MicrosoftTeams module. Without it (not installed,
    # declined, or the connection failed) those checks are not evaluated, with the
    # reason, while the Graph-based checks still run.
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
                    SkuPartNumber = 'SPE_E5'
                    ConsumedUnits = 5
                    ServicePlans  = @(
                        @{ ServicePlanId = '57ff2da0-773e-42df-b2af-ffb7a2317929'; ProvisioningStatus = 'Success' }
                    )
                }
            )
        }
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            switch -Wildcard ($Uri) {
                '*/beta/teamwork/teamsAppSettings' { return @{ isChatResourceSpecificConsentEnabled = $false } }
                '*/v1.0/teamwork'                  { return @{ id = 'teamwork' } }
                default                            { return @{ value = @() } }
            }
        }
        # Make sure no Teams PowerShell cmdlet is visible, as on a machine without the module.
        Mock Get-Command { $null } -ParameterFilter { $Name -like 'Get-Cs*' }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-TeamsSecurityConfig.ps1"
        $script:psChecks = @($settings | Where-Object {
            $_.CheckId -match '^TEAMS-(EXTACCESS|CLIENT|GUEST|MEETING|REPORTING)-'
        })
    }

    It 'reports all 17 Teams PowerShell checks as not evaluated' {
        $script:psChecks.Count | Should -Be 17
        ($script:psChecks | Where-Object Status -NE 'Unknown') | Should -BeNullOrEmpty
    }

    It 'names the MicrosoftTeams module in the limitation' {
        foreach ($row in $script:psChecks) {
            $row.Limitations | Should -Match 'MicrosoftTeams'
        }
    }

    It 'never calls the retired /beta/teamwork client configuration or meeting policy paths' {
        Should -Invoke Invoke-MgGraphRequest -Times 0 -Exactly -ParameterFilter { $Uri -match 'teamsClientConfiguration|teamsMeetingPolicy' }
    }

    It 'reports the app availability check as not evaluated without the module' {
        $row = $settings | Where-Object { $_.CheckId -like 'TEAMS-APPS-002*' }
        $row.Status | Should -Be 'Unknown'
        $row.Limitations | Should -Match 'MicrosoftTeams'
    }

    It 'still runs checks from Graph endpoints that work (teamsAppSettings -> Pass)' {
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

Describe 'Get-TeamsSecurityConfig - insecure Teams PowerShell settings' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }
        function global:Get-MgContext {
            return @{ TenantId = 'test-tenant-id'; AuthType = 'Delegated'; Account = 'admin@contoso.com' }
        }
        function global:Get-MgSubscribedSku {
            return @(@{ SkuPartNumber = 'SPE_E5'; ConsumedUnits = 5
                ServicePlans = @(@{ ServicePlanId = '57ff2da0-773e-42df-b2af-ffb7a2317929'; ProvisioningStatus = 'Success' }) })
        }
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            switch -Wildcard ($Uri) {
                '*/beta/teamwork/teamsAppSettings' { return @{ isChatResourceSpecificConsentEnabled = $true } }
                '*/v1.0/teamwork'                  { return @{ id = 'teamwork' } }
                default                            { return @{ value = @() } }
            }
        }
        function Get-CsTenantFederationConfiguration {
            [PSCustomObject]@{
                AllowTeamsConsumer = $true; AllowTeamsConsumerInbound = $true
                AllowFederatedUsers = $true; AllowedDomains = [PSCustomObject]@{ AllowedDomain = @() }; AllowPublicUsers = $true
            }
        }
        function Get-CsTeamsClientConfiguration {
            param($Identity)
            [PSCustomObject]@{
                AllowDropBox = $true; AllowBox = $false; AllowGoogleDrive = $true; AllowShareFile = $false
                AllowEgnyte = $false; AllowEmailIntoChannel = $true; AllowGuestUser = $true
            }
        }
        function Get-CsTeamsMeetingPolicy {
            param($Identity)
            [PSCustomObject]@{
                AllowAnonymousUsersToJoinMeeting = $true; AllowAnonymousUsersToStartMeeting = $true
                AutoAdmittedUsers = 'Everyone'; AllowPSTNUsersToBypassLobby = $true
                AllowExternalParticipantGiveRequestControl = $true; MeetingChatEnabledType = 'Enabled'
                DesignatedPresenterRoleMode = 'EveryoneUserOverride'; AllowExternalNonTrustedMeetingChat = $true
                AllowCloudRecording = $true
            }
        }
        function Get-CsTeamsMessagingPolicy {
            param($Identity)
            [PSCustomObject]@{ AllowSecurityEndUserReporting = $false }
        }
        # Older module without Get-M365UnifiedTenantSettings: the Global app
        # permission policy is read instead.
        function Get-CsTeamsAppPermissionPolicy {
            param($Identity)
            [PSCustomObject]@{ GlobalCatalogAppsType = 'BlockedAppList'; PrivateCatalogAppsType = 'AllowedAppList' }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-TeamsSecurityConfig.ps1"
    }

    It '<Setting> is <Expected>' -ForEach @(
        @{ Setting = 'Communication with Unmanaged Teams Users'; Expected = 'Fail' }
        @{ Setting = 'External Unmanaged Users Can Initiate Conversations'; Expected = 'Fail' }
        @{ Setting = 'External Domain Access'; Expected = 'Fail' }
        @{ Setting = 'Skype for Business/Consumer Interop'; Expected = 'Fail' }
        @{ Setting = 'Third-Party Cloud Storage'; Expected = 'Fail' }
        @{ Setting = 'Email Into Channel'; Expected = 'Fail' }
        @{ Setting = 'Guest Access to Teams'; Expected = 'Review' }
        @{ Setting = 'Anonymous Users Can Join Meeting'; Expected = 'Fail' }
        @{ Setting = 'Anonymous Users Can Start Meeting'; Expected = 'Fail' }
        @{ Setting = 'Auto-Admitted Users (Lobby Bypass)'; Expected = 'Fail' }
        @{ Setting = 'Dial-in Users Bypass Lobby'; Expected = 'Fail' }
        @{ Setting = 'External Participants Can Give/Request Control'; Expected = 'Warning' }
        @{ Setting = 'Meeting Chat for Anonymous Users'; Expected = 'Fail' }
        @{ Setting = 'Default Presenter Role'; Expected = 'Fail' }
        @{ Setting = 'External Meeting Chat (Non-Trusted)'; Expected = 'Fail' }
        @{ Setting = 'Cloud Recording'; Expected = 'Fail' }
        @{ Setting = 'Report a Security Concern Enabled'; Expected = 'Fail' }
        @{ Setting = 'Chat Resource-Specific Consent'; Expected = 'Review' }
        @{ Setting = 'Third-Party App Permission Policies'; Expected = 'Fail' }
    ) {
        $row = @($settings | Where-Object { $_.Setting -eq $Setting })
        $row.Count | Should -Be 1
        $row[0].Status | Should -Be $Expected
    }

    It 'names the enabled storage providers' {
        ($settings | Where-Object Setting -EQ 'Third-Party Cloud Storage').CurrentValue | Should -Be 'Enabled: DropBox, GoogleDrive'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgContext -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgSubscribedSku -ErrorAction SilentlyContinue
    }
}

Describe 'Get-TeamsSecurityConfig - external domain allow list' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function global:Get-MgContext { return @{ TenantId = 't'; AuthType = 'Delegated'; Account = 'admin@contoso.com' } }
        function global:Get-MgSubscribedSku {
            return @(@{ SkuPartNumber = 'SPE_E5'; ConsumedUnits = 5
                ServicePlans = @(@{ ServicePlanId = '57ff2da0-773e-42df-b2af-ffb7a2317929'; ProvisioningStatus = 'Success' }) })
        }
        Mock Invoke-MgGraphRequest { return @{ value = @() } }
        function Get-CsTenantFederationConfiguration {
            [PSCustomObject]@{
                AllowTeamsConsumer = $false; AllowTeamsConsumerInbound = $true
                # No AllowPublicUsers: current MicrosoftTeams builds stopped returning it.
                AllowFederatedUsers = $true
                AllowedDomains = [PSCustomObject]@{ AllowedDomain = @([PSCustomObject]@{ Domain = 'partner.example' }, [PSCustomObject]@{ Domain = 'vendor.example' }) }
            }
        }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-TeamsSecurityConfig.ps1" 3>$null
    }

    It 'passes federation restricted to named domains' {
        $row = $settings | Where-Object Setting -EQ 'External Domain Access'
        $row.Status | Should -Be 'Pass'
        $row.CurrentValue | Should -Be 'Restricted to 2 domains'
    }

    It 'reports Skype interop as not applicable when Teams no longer returns it' {
        $row = $settings | Where-Object Setting -EQ 'Skype for Business/Consumer Interop'
        $row.Status | Should -Be 'NotApplicable'
        $row.CurrentValue | Should -Match 'retired'
    }

    It 'passes inbound unmanaged chat when unmanaged accounts are off altogether' {
        ($settings | Where-Object Setting -EQ 'External Unmanaged Users Can Initiate Conversations').Status | Should -Be 'Pass'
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

        # Stub Get-MgContext as app-only auth (no Account, has AppName)
        function Get-MgContext {
            return @{
                TenantId = 'test-tenant-id'
                AuthType = 'AppOnly'
                AppName  = 'TestApp'
            }
        }
        function Get-MgSubscribedSku {
            return @(@{ SkuPartNumber = 'SPE_E5'; ConsumedUnits = 5
                ServicePlans = @(@{ ServicePlanId = '57ff2da0-773e-42df-b2af-ffb7a2317929'; ProvisioningStatus = 'Success' }) })
        }
        Mock Invoke-MgGraphRequest { throw 'Graph Teams APIs must not be called under app-only auth' }
        # Teams PowerShell accepts certificate auth, so these still read.
        function Get-CsTenantFederationConfiguration {
            [PSCustomObject]@{ AllowTeamsConsumer = $false; AllowTeamsConsumerInbound = $false; AllowFederatedUsers = $false; AllowPublicUsers = $false }
        }
        function Get-CsTeamsClientConfiguration { param($Identity) [PSCustomObject]@{ AllowEmailIntoChannel = $false; AllowGuestUser = $false } }
        function Get-CsTeamsMeetingPolicy {
            param($Identity)
            [PSCustomObject]@{
                AllowAnonymousUsersToJoinMeeting = $false; AllowAnonymousUsersToStartMeeting = $false
                AutoAdmittedUsers = 'OrganizerOnly'; AllowPSTNUsersToBypassLobby = $false
                AllowExternalParticipantGiveRequestControl = $false; MeetingChatEnabledType = 'Disabled'
                DesignatedPresenterRoleMode = 'OrganizerOnlyUserOverride'; AllowExternalNonTrustedMeetingChat = $false
                AllowCloudRecording = $false
            }
        }
        function Get-CsTeamsMessagingPolicy { param($Identity) [PSCustomObject]@{ AllowSecurityEndUserReporting = $true } }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        $raw = . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-TeamsSecurityConfig.ps1" 3>&1
        $script:collectorOutput = @($raw | Where-Object { $_ -isnot [System.Management.Automation.WarningRecord] })
    }

    It 'reports the two Graph-only checks as not evaluated with the reason' {
        foreach ($id in @('TEAMS-APPS-001', 'TEAMS-INFO-001')) {
            $row = @($script:collectorOutput | Where-Object { $_.CheckId -like "$id*" })
            $row.Count | Should -Be 1
            $row[0].Status | Should -Be 'Unknown'
            $row[0].Limitations | Should -Match 'app-only'
        }
    }

    It 'still evaluates the Teams PowerShell checks with certificate auth' {
        $psRows = @($script:collectorOutput | Where-Object { $_.CheckId -match '^TEAMS-(EXTACCESS|CLIENT|GUEST|MEETING|REPORTING)-' })
        $psRows.Count | Should -Be 17
        ($psRows | Where-Object Status -EQ 'Unknown') | Should -BeNullOrEmpty
    }

    # People from trusted outside organizations are outside people (#1434).
    It 'gives <Expected> when <Admitted> can bypass the lobby' -ForEach @(
        @{ Admitted = 'EveryoneInCompanyExcludingGuests'; Expected = 'Pass' }
        @{ Admitted = 'OrganizerOnly'; Expected = 'Pass' }
        @{ Admitted = 'InvitedUsers'; Expected = 'Pass' }
        @{ Admitted = 'EveryoneInCompany'; Expected = 'Fail' }
        @{ Admitted = 'EveryoneInSameAndFederatedCompany'; Expected = 'Fail' }
        @{ Admitted = 'Everyone'; Expected = 'Fail' }
    ) {
        $script:admitted = $Admitted
        function Get-CsTeamsMeetingPolicy { param($Identity) [PSCustomObject]@{ AutoAdmittedUsers = $script:admitted } }
        $rows = . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-TeamsSecurityConfig.ps1" 3> $null
        @($rows | Where-Object { $_.CheckId -like 'TEAMS-MEETING-003*' }).Status | Should -Be $Expected
    }

    It 'should not call Graph Teams APIs' {
        Should -Invoke Invoke-MgGraphRequest -Times 0 -Exactly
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
