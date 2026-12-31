BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Get-ExoSecurityConfig' {
    BeforeAll {
        # Stub the progress function so Add-Setting's guard passes
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        # Stub EXO cmdlets so Mock can find them
        function Get-OrganizationConfig { }
        function Get-ExternalInOutlook { }
        function Get-RemoteDomain { }
        function Get-OwaMailboxPolicy { }
        function Get-SharingPolicy { }
        function Get-MailboxAuditBypassAssociation { }
        function Get-TransportConfig { }
        function Get-CASMailbox { [CmdletBinding()] param($ResultSize) }
        function Get-RoleAssignmentPolicy { }
        function Get-HostedConnectionFilterPolicy { }
        function Get-TransportRule { [CmdletBinding()] param($ResultSize) }
        function Get-Mailbox { [CmdletBinding()] param($RecipientTypeDetails, $ResultSize, $Filter, $Identity) }
        function Get-InboundConnector { }
        function Get-EXOMailbox { [CmdletBinding()] param($RecipientTypeDetails, $ResultSize, $Filter, $Properties) }
        function Get-DistributionGroup { [CmdletBinding()] param($ResultSize) }
        function Get-DynamicDistributionGroup { [CmdletBinding()] param($ResultSize) }
        function Get-DistributionGroupMember { [CmdletBinding()] param($Identity, $ResultSize) }
        function Get-DynamicDistributionGroupMember { [CmdletBinding()] param($Identity, $ResultSize) }
        function Get-Recipient { [CmdletBinding()] param($Identity) }
        function Invoke-MgGraphRequest { param($Method, $Uri, $OutputType) }

        # Mock all Exchange Online cmdlets with realistic data
        Mock Get-OrganizationConfig {
            return [PSCustomObject]@{
                OAuth2ClientProfileEnabled          = $true
                AuditDisabled                       = $false
                CustomerLockBoxEnabled              = $true
                MailTipsAllTipsEnabled               = $true
                MailTipsExternalRecipientsTipsEnabled = $true
                MailTipsGroupMetricsEnabled          = $true
                MailTipsLargeAudienceThreshold       = 25
                BookingsEnabled                      = $false
                RejectDirectSend                     = $true
                EwsEnabled                           = $false
            }
        }

        Mock Get-ExternalInOutlook {
            return [PSCustomObject]@{ Enabled = $true }
        }

        Mock Get-RemoteDomain {
            return [PSCustomObject]@{ Name = 'Default'; DomainName = '*'; AutoForwardEnabled = $false }
        }

        Mock Get-OwaMailboxPolicy {
            return @([PSCustomObject]@{
                Name                             = 'OwaMailboxPolicy-Default'
                AdditionalStorageProvidersAvailable = $false
                PersonalAccountsEnabled          = $false
                PersonalAccountCalendarsEnabled  = $true
            })
        }

        Mock Get-SharingPolicy {
            return @([PSCustomObject]@{
                Default = $true
                Domains = @('contoso.com: CalendarSharingFreeBusySimple')
            })
        }

        Mock Get-MailboxAuditBypassAssociation {
            return @()
        }

        Mock Get-TransportConfig {
            return [PSCustomObject]@{
                SmtpClientAuthenticationDisabled = $true
            }
        }

        Mock Get-CASMailbox { [PSCustomObject]@{ PrimarySmtpAddress = 'user1@contoso.com'; SmtpClientAuthenticationDisabled = $null } }

        Mock Get-RoleAssignmentPolicy {
            return @([PSCustomObject]@{
                Name          = 'Default Role Assignment Policy'
                IsDefault     = $true
                AssignedRoles = @('MyBaseOptions', 'MyContactInformation')
            })
        }

        Mock Get-HostedConnectionFilterPolicy {
            return @([PSCustomObject]@{
                Name           = 'Default'
                IPAllowList    = @()
                EnableSafeList = $false
            })
        }

        Mock Get-TransportRule {
            return @()
        }

        Mock Get-Mailbox {
            return @(
                [PSCustomObject]@{ UserPrincipalName = 'user1@contoso.com'; AuditEnabled = $true }
                [PSCustomObject]@{ UserPrincipalName = 'user2@contoso.com'; AuditEnabled = $true }
            )
        }

        # Mock Get-Command to indicate Get-InboundConnector is available
        Mock Get-Command {
            param($Name, $ErrorAction)
            if ($Name -eq 'Get-InboundConnector') {
                return [PSCustomObject]@{ Name = 'Get-InboundConnector' }
            }
            if ($Name -eq 'Update-CheckProgress') {
                return [PSCustomObject]@{ Name = 'Update-CheckProgress' }
            }
            return $null
        }

        Mock Get-InboundConnector {
            return @([PSCustomObject]@{
                Name                       = 'Partner Connector'
                Enabled                    = $true
                RequireTls                 = $true
                RestrictDomainsToIPAddresses = $true
            })
        }

        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*/subscribedSkus*') {
                return @{ value = @(
                    @{ skuId = '06ebc4ee-1bb5-47dd-8120-11324bc54e06'; skuPartNumber = 'SPE_E5'; capabilityStatus = 'Enabled' }
                )}
            }
            return @{ accountEnabled = $false }
        }

        # Shared mailboxes mock - no shared mailboxes to keep simple
        # The collector calls Get-Mailbox with -RecipientTypeDetails SharedMailbox too
        # We need to handle both calls via parameter filter
        Mock Get-Mailbox -ParameterFilter { $RecipientTypeDetails -eq 'SharedMailbox' } {
            return @()
        }

        Mock Get-Mailbox -ParameterFilter { $RecipientTypeDetails -eq 'UserMailbox' } {
            return @(
                [PSCustomObject]@{ UserPrincipalName = 'user1@contoso.com'; AuditEnabled = $true }
                [PSCustomObject]@{ UserPrincipalName = 'user2@contoso.com'; AuditEnabled = $true }
            )
        }

        # Run the collector by dot-sourcing it
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1"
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

    It 'fails personal accounts when personal calendars stay allowed (#1152)' {
        $check = $settings | Where-Object { $_.Setting -eq 'Personal Accounts and Calendars (OwaMailboxPolicy-Default)' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
        $check.CurrentValue | Should -Match 'PersonalAccountCalendarsEnabled: True'
    }

    It 'All CheckIds use the EXO- prefix' {
        # ENTRA-ORGSETTING-004 (CIS 1.3.9 shared Bookings) is an org setting whose
        # only read path is Exchange, so this collector emits it.
        $withCheckId = $settings | Where-Object { $_.CheckId -and $_.CheckId.Trim() -ne '' -and $_.CheckId -notlike 'ENTRA-ORGSETTING-004*' }
        foreach ($s in $withCheckId) {
            $s.CheckId | Should -Match '^EXO-' `
                -Because "CheckId '$($s.CheckId)' should start with EXO-"
        }
    }

    It 'Modern authentication check passes' {
        $check = $settings | Where-Object { $_.Setting -eq 'Modern Authentication Enabled' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'SMTP AUTH disabled check passes' {
        $check = $settings | Where-Object { $_.Setting -like 'SMTP AUTH Disabled*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Auto-forward to external check passes' {
        $check = $settings | Where-Object { $_.Setting -like 'Auto-Forward*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Produces settings across multiple categories' {
        $categories = $settings | Select-Object -ExpandProperty Category -Unique
        $categories.Count | Should -BeGreaterOrEqual 3
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }

    It 'scores domain bypass rules in <State> and <Mode> as <Expected>' -ForEach @(
        @{ State = 'Enabled'; Mode = 'Audit'; Expected = 'Pass' }
        @{ State = 'Enabled'; Mode = 'AuditAndNotify'; Expected = 'Pass' }
        @{ State = 'Disabled'; Mode = 'Enforce'; Expected = 'Pass' }
        @{ State = 'Enabled'; Mode = 'Enforce'; Expected = 'Fail' }
        @{ State = 'Enabled'; Mode = $null; Expected = 'Unknown' }
    ) {
        $rule = @{ Name = 'Bypass'; State = $State; Mode = $Mode; SetSCL = -1; SenderDomainIs = 'example.org' }
        Mock Get-TransportRule { $rule }
        . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1"
        ($settings | Where-Object CheckId -like 'EXO-TRANSPORT-001*').Status | Should -Be $Expected
    }

    # Issue #1050: MyBaseOptions is in every default policy and is not an add-in role.
    Context 'Outlook add-in roles' {
        It 'passes a default policy that has only base roles' {
            . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1"
            ($settings | Where-Object { $_.CheckId -like 'EXO-ADDINS-001*' }).Status | Should -Be 'Pass'
        }

        It 'flags the add-in roles by name' {
            Mock Get-RoleAssignmentPolicy {
                return @([PSCustomObject]@{ Name = 'Default Role Assignment Policy'; IsDefault = $true
                    AssignedRoles = @('MyBaseOptions', 'My Marketplace Apps', 'My Custom Apps') })
            }
            . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1"
            $check = $settings | Where-Object { $_.CheckId -like 'EXO-ADDINS-001*' }
            $check.Status | Should -Be 'Fail'
            $check.CurrentValue | Should -Be 'User add-ins allowed: My Marketplace Apps, My Custom Apps'
        }
    }

    # A named remote domain has its own setting (#1440).
    Context 'forwarding to remote domains' {
        It 'gives <Expected> when Default allows forwarding: <Default>, and a named domain: <Named>' -ForEach @(
            @{ Default = $false; Named = $false; Expected = 'Pass'; Text = '^Blocked by default$' }
            @{ Default = $false; Named = $true; Expected = 'Warning'; Text = 'allowed to: vendor\.example' }
            @{ Default = $true; Named = $false; Expected = 'Fail'; Text = 'every outside domain' }
        ) {
            Mock Get-RemoteDomain {
                [PSCustomObject]@{ Name = 'Vendor'; DomainName = 'vendor.example'; AutoForwardEnabled = $Named }
                [PSCustomObject]@{ Name = 'Default'; DomainName = '*'; AutoForwardEnabled = $Default }
            }.GetNewClosure()
            . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1"
            $check = $settings | Where-Object { $_.Setting -like 'Auto-Forward*' }
            $check.Status | Should -Be $Expected
            $check.CurrentValue | Should -Match $Text
        }
    }

    Context 'Direct Send (#1431)' {
        It 'gives <Expected> for RejectDirectSend <Value> in the <Cloud> cloud' -ForEach @(
            @{ Value = $true; Cloud = 'Global'; Expected = 'Pass' }
            @{ Value = $false; Cloud = 'Global'; Expected = 'Fail' }
            @{ Value = $null; Cloud = 'Global'; Expected = 'Unknown' }
            @{ Value = $false; Cloud = 'USGov'; Expected = 'NotApplicable' }
        ) {
            function Get-MgContext { }
            $script:fakeCloud = $Cloud
            $script:fakeReject = $Value
            Mock Get-MgContext { [PSCustomObject]@{ Environment = $script:fakeCloud } }
            Mock Get-OrganizationConfig { [PSCustomObject]@{ BookingsEnabled = $false; RejectDirectSend = $script:fakeReject } }
            . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1"
            $check = @($settings | Where-Object { $_.Setting -eq 'Direct Send Rejected' })
            $check.Count | Should -Be 1
            $check[0].Status | Should -Be $Expected
            $check[0].CheckId | Should -Match '^EXO-DIRECTSEND-001\.'
            if ($Expected -eq 'Fail') { $check[0].Remediation | Should -Match 'printers' }
        }
    }

    Context 'calendar sharing with everyone (#1451)' {
        It 'gives <Expected> for <Domains>' -ForEach @(
            @{ Domains = @('contoso.com: CalendarSharingFreeBusyReviewer'); Expected = 'Pass' }
            @{ Domains = @('*:CalendarSharingFreeBusySimple'); Expected = 'Warning' }
            @{ Domains = @('Anonymous:CalendarSharingFreeBusySimple', '*:CalendarSharingFreeBusySimple'); Expected = 'Warning' }
            @{ Domains = @('Anonymous:CalendarSharingFreeBusyReviewer', '*:CalendarSharingFreeBusySimple'); Expected = 'Fail' }
            @{ Domains = @('*:CalendarSharingFreeBusyDetail, ContactsSharing'); Expected = 'Fail' }
        ) {
            $script:fakeDomains = $Domains
            Mock Get-SharingPolicy { [PSCustomObject]@{ Default = $true; Enabled = $true; Domains = $script:fakeDomains } }
            . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1"
            ($settings | Where-Object { $_.CheckId -like 'EXO-SHARING-001*' }).Status | Should -Be $Expected
        }

        It 'passes a sharing policy that is turned off' {
            Mock Get-SharingPolicy { [PSCustomObject]@{ Default = $true; Enabled = $false; Domains = @('*:CalendarSharingFreeBusyReviewer') } }
            . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1"
            ($settings | Where-Object { $_.CheckId -like 'EXO-SHARING-001*' }).Status | Should -Be 'Pass'
        }
    }

    # Issue #1050: the mailbox audit check reads 50 mailboxes and must say so.
    Context 'mailbox audit sample' {
        It 'states the 50-mailbox sample in CurrentValue and Limitations' {
            Mock Get-Mailbox -ParameterFilter { $RecipientTypeDetails -eq 'UserMailbox' } {
                return @(1..50 | ForEach-Object { [PSCustomObject]@{ UserPrincipalName = "user$_@contoso.com"; AuditEnabled = $true } })
            }
            . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1"
            $check = $settings | Where-Object { $_.CheckId -like 'EXO-AUDIT-003*' }
            $check.CurrentValue | Should -Match 'first 50 only'
            $check.Limitations | Should -Match 'only the first 50 user mailboxes'
        }

        It 'does not call a smaller tenant a sample' {
            Mock Get-Mailbox -ParameterFilter { $RecipientTypeDetails -eq 'UserMailbox' } {
                return @([PSCustomObject]@{ UserPrincipalName = 'user1@contoso.com'; AuditEnabled = $true })
            }
            . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1"
            $check = $settings | Where-Object { $_.CheckId -like 'EXO-AUDIT-003*' }
            $check.Limitations | Should -Be 'All 1 user mailboxes were checked.'
        }
    }

    # Issue #1323: one outside message to an open all-staff list reaches everyone.
    Context 'mailing lists open to outside senders (EXO-GROUPSENDER-001)' {
        BeforeAll {
            function Get-OpenListCheck {
                param([object[]]$Static = @(), [object[]]$Dynamic = @(), [hashtable]$Size = @{})
                $script:lists = $Static
                $script:dynamicLists = $Dynamic
                $script:listSizes = $Size
                Mock Get-DistributionGroup { $script:lists }
                Mock Get-DynamicDistributionGroup { $script:dynamicLists }
                Mock Get-DistributionGroupMember { Get-FakeMember -Of $Identity }
                Mock Get-DynamicDistributionGroupMember { Get-FakeMember -Of $Identity }
                $null = . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1"
                $settings | Where-Object { $_.CheckId -like 'EXO-GROUPSENDER-001*' }
            }
            function Get-FakeMember {
                param([string]$Of)
                $size = [int]$script:listSizes[$Of]
                if ($size -lt 0) { throw 'not found' }
                for ($i = 0; $i -lt $size; $i++) { "member$i" }
            }
            function Get-FakeList {
                param([string]$Name, [bool]$InsideOnly = $false, [bool]$Moderated = $false, [string[]]$AllowedSenders = @())
                [PSCustomObject]@{
                    DisplayName = $Name; PrimarySmtpAddress = "$($Name -replace ' ')@contoso.com"; RequireSenderAuthenticationEnabled = $InsideOnly
                    ModerationEnabled = $Moderated; AcceptMessagesOnlyFromSendersOrMembers = $AllowedSenders
                }
            }
        }

        It 'passes and reads no members when every list is for inside senders' {
            $check = Get-OpenListCheck -Static (Get-FakeList 'All Staff' -InsideOnly $true)
            $check.Status | Should -Be 'Pass'
            Should -Invoke Get-DistributionGroupMember -Times 0 -Exactly -Scope It
        }

        It 'fails on an all-staff list whatever its size, and names it first' {
            $check = Get-OpenListCheck -Static (Get-FakeList 'Alpha Project'), (Get-FakeList 'All Staff') -Size @{ 'AllStaff@contoso.com' = 12; 'AlphaProject@contoso.com' = 3 }
            $check.Status | Should -Be 'Fail'
            $check.CurrentValue | Should -Be '2 mailing list(s) accept mail from outside senders, 1 of them large or for all staff: All Staff (12 members); Alpha Project (3 members)'
        }

        It 'fails on a large list, including a dynamic one' {
            $check = Get-OpenListCheck -Dynamic (Get-FakeList 'Region West') -Size @{ 'RegionWest@contoso.com' = 50 }
            $check.Status | Should -Be 'Fail'
            $check.Evidence.OpenLists[0].Kind | Should -Be 'Dynamic distribution list'
        }

        It 'warns on small lists and points out finance ones' {
            $check = Get-OpenListCheck -Static (Get-FakeList 'Accounts Payable') -Size @{ 'AccountsPayable@contoso.com' = 1 }
            $check.Status | Should -Be 'Warning'
            $check.CurrentValue | Should -Match 'Accounts Payable \(1 member, finance\)'
        }

        It 'does not read ordinary words as all-staff names' {
            $check = Get-OpenListCheck -Static (Get-FakeList 'Staffing Requests'), (Get-FakeList 'Hall Users') -Size @{}
            $check.Status | Should -Be 'Warning'
            @($check.Evidence.Broad) | Should -BeNullOrEmpty
        }

        It 'leaves out lists that restrict senders, and reports moderated ones apart' {
            $check = Get-OpenListCheck -Static (Get-FakeList 'Everyone' -AllowedSenders 'HR'), (Get-FakeList 'All Hands' -Moderated $true)
            $check.Status | Should -Be 'Pass'
            $check.CurrentValue | Should -Be 'No mailing list accepts mail from outside senders. 1 list(s) hold outside mail for approval'
        }

        It 'says when a list size could not be read' {
            $check = Get-OpenListCheck -Static (Get-FakeList 'Partners') -Size @{ 'Partners@contoso.com' = -1 }
            $check.Status | Should -Be 'Warning'
            $check.CurrentValue | Should -Match 'Partners \(size not read\)'
            $check.Limitations | Should -Match 'size of 1 list'
        }

        It 'gives no result when the lists cannot be read' {
            Mock Get-DistributionGroup { throw 'access denied' }
            Mock Get-DynamicDistributionGroup { }
            . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1" 3> $null
            @($settings | Where-Object { $_.CheckId -like 'EXO-GROUPSENDER-001*' }).Count | Should -Be 0
        }
    }

    # Issue #1327: business mail in a personal account is a finding even when the owner set it up.
    Context 'mail forwarded to personal mail services (EXO-PERSONALMAIL-001)' {
        BeforeAll {
            function Get-PersonalForwardCheck {
                param([object[]]$Boxes = @(), [object[]]$FlowRules = @())
                $script:fakeBoxes = $Boxes
                $script:fakeRules = $FlowRules
                Mock Get-EXOMailbox { if ($Properties -contains 'ForwardingSmtpAddress') { $script:fakeBoxes } }
                Mock Get-TransportRule { $script:fakeRules }
                $null = . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1" 3> $null
                $settings | Where-Object { $_.CheckId -like 'EXO-PERSONALMAIL-001*' }
            }
            function Get-FakeBox {
                param([string]$Upn, [string]$Smtp, [string]$Contact)
                [PSCustomObject]@{ UserPrincipalName = $Upn; ForwardingSmtpAddress = $Smtp; ForwardingAddress = $Contact }
            }
            Mock Get-Recipient { [PSCustomObject]@{ ExternalEmailAddress = 'SMTP:owner@icloud.com'; PrimarySmtpAddress = 'contact@contoso.com' } }
        }

        It 'fails and names the mailbox, the mail flow rule and where the mail goes' {
            $check = Get-PersonalForwardCheck -Boxes (Get-FakeBox 'ana@contoso.com' 'smtp:ana@gmail.com'), (Get-FakeBox 'ben@contoso.com' '' 'Ben home') -FlowRules (
                [PSCustomObject]@{ Name = 'Copy to owner'; State = 'Enabled'; BlindCopyTo = 'owner@yahoo.com' })
            $check.Status | Should -Be 'Fail'
            $check.CurrentValue | Should -Be "3 forward(s) send mail to a personal mail service: Mailbox forwarding 'ana@contoso.com' to ana@gmail.com; Mailbox forwarding 'ben@contoso.com' to owner@icloud.com; Mail flow rule 'Copy to owner' to owner@yahoo.com"
            @($check.Evidence.Forwards).Count | Should -Be 3
        }

        It 'passes for vendor forwards and disabled rules, and says that inbox rules are not included' {
            $check = Get-PersonalForwardCheck -Boxes (Get-FakeBox 'ana@contoso.com' 'smtp:desk@vendor.example') -FlowRules (
                [PSCustomObject]@{ Name = 'Old copy'; State = 'Disabled'; BlindCopyTo = 'owner@yahoo.com' })
            $check.Status | Should -Be 'Pass'
            $check.Limitations | Should -Match 'Inbox rules are not included'
        }

        It 'does not pass when a recipient could not be looked up' {
            Mock Get-Recipient { throw 'not found' }
            $check = Get-PersonalForwardCheck -Boxes (Get-FakeBox 'ben@contoso.com' '' 'Ben home')
            $check.Status | Should -Be 'Unknown'
            $check.Limitations | Should -Match '1 recipient\(s\) could not be looked up'
        }

        It 'keeps a finding when another recipient could not be looked up' {
            Mock Get-Recipient { throw 'not found' }
            (Get-PersonalForwardCheck -Boxes (Get-FakeBox 'ana@contoso.com' 'smtp:ana@gmail.com'), (Get-FakeBox 'ben@contoso.com' '' 'Ben home')).Status | Should -Be 'Fail'
        }

        It 'gives no result when mail flow rules cannot be read' {
            Mock Get-TransportRule { throw 'access denied' }
            $null = . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1" 3> $null
            @($settings | Where-Object { $_.CheckId -like 'EXO-PERSONALMAIL-001*' }).Count | Should -Be 0
        }
    }

    # CIS 1.3.9: shared Bookings pages are read from Exchange instead of a
    # manual review.
    Context 'shared Bookings pages (ENTRA-ORGSETTING-004)' {
        It 'passes when the default OWA policy blocks Bookings mailbox creation' {
            Mock Get-OrganizationConfig { [PSCustomObject]@{ BookingsEnabled = $true } }
            Mock Get-OwaMailboxPolicy { @([PSCustomObject]@{ Name = 'OwaMailboxPolicy-Default'; IsDefault = $true; BookingsMailboxCreationEnabled = $false }) }
            . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1"
            $check = $settings | Where-Object { $_.Setting -eq 'Shared Bookings Pages Restricted' }
            $check.Status | Should -Be 'Pass'
        }

        It 'passes when Bookings is off for the organization' {
            Mock Get-OrganizationConfig { [PSCustomObject]@{ BookingsEnabled = $false } }
            Mock Get-OwaMailboxPolicy { @([PSCustomObject]@{ Name = 'OwaMailboxPolicy-Default'; IsDefault = $true; BookingsMailboxCreationEnabled = $true }) }
            . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1"
            $check = $settings | Where-Object { $_.Setting -eq 'Shared Bookings Pages Restricted' }
            $check.Status | Should -Be 'Pass'
            $check.CurrentValue | Should -Be 'Bookings disabled for the organization'
        }

        It 'fails when Bookings is on and the default policy allows shared Bookings mailboxes' {
            Mock Get-OrganizationConfig { [PSCustomObject]@{ BookingsEnabled = $true } }
            Mock Get-OwaMailboxPolicy { @([PSCustomObject]@{ Name = 'OwaMailboxPolicy-Default'; IsDefault = $true; BookingsMailboxCreationEnabled = $true }) }
            . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1"
            $check = $settings | Where-Object { $_.Setting -eq 'Shared Bookings Pages Restricted' }
            $check.Status | Should -Be 'Fail'
        }

        It 'emits no verdict row when neither Bookings value can be read' {
            Mock Get-OrganizationConfig { throw 'connection lost' }
            Mock Get-OwaMailboxPolicy { throw 'connection lost' }
            . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1"
            @($settings | Where-Object { $_.CheckId -like 'ENTRA-ORGSETTING-004*' -and $_.Status -in 'Pass', 'Fail' }).Count | Should -Be 0
        }
    }

    Context 'Customer Lockbox is off (#1409)' {
        BeforeAll {
            Mock Get-OrganizationConfig { [PSCustomObject]@{ CustomerLockBoxEnabled = $false; BookingsEnabled = $false } }
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*/subscribedSkus*') {
                    return @{ value = @(@{ skuPartNumber = 'Microsoft_365_E7'; capabilityStatus = 'Enabled'; servicePlans = @(@{ servicePlanName = $script:lockboxPlan; provisioningStatus = 'Success' }) }) }
                }
                return @{ accountEnabled = $false }
            }
        }

        It 'gives <Expected> with the service plan <Plan>' -ForEach @(
            @{ Plan = 'LOCKBOX_ENTERPRISE'; Expected = 'Fail' }
            @{ Plan = 'LOCKBOX_ENTERPRISE_GOV'; Expected = 'Fail' }
            @{ Plan = 'EXCHANGE_S_ENTERPRISE'; Expected = 'Review' }
        ) {
            $script:lockboxPlan = $Plan
            . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1"
            ($settings | Where-Object { $_.Setting -eq 'Customer Lockbox Enabled' }).Status | Should -Be $Expected
        }
    }

    # Issue #1048 / #1050: shared mailbox sign-in must read every mailbox and
    # never count an unread account as disabled.
    Context 'shared mailbox account lookups' {
        BeforeAll {
            Mock Get-Mailbox -ParameterFilter { $RecipientTypeDetails -eq 'SharedMailbox' } {
                return @(
                    [PSCustomObject]@{ UserPrincipalName = 'shared1@contoso.com' }
                    [PSCustomObject]@{ UserPrincipalName = 'shared2@contoso.com' }
                )
            }
        }

        It 'reads every shared mailbox, not a sample' {
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*/subscribedSkus*') { return @{ value = @() } }
                return @{ accountEnabled = $false }
            }
            . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1"
            Should -Invoke Get-Mailbox -ParameterFilter { $RecipientTypeDetails -eq 'SharedMailbox' -and $ResultSize -eq 'Unlimited' } -Scope It
            $check = $settings | Where-Object { $_.Setting -eq 'Shared Mailbox Sign-In Blocked' }
            $check.Status | Should -Be 'Pass'
            $check.CurrentValue | Should -Be 'All 2 shared mailbox accounts disabled'
        }

        It 'reports Unknown, not Pass, when account lookups fail' {
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*/users/*') { throw 'Response status code does not indicate success: Forbidden (Forbidden).' }
                return @{ value = @() }
            }
            . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1"
            $check = $settings | Where-Object { $_.CheckId -like 'EXO-SHAREDMBX-001*' }
            $check | Should -Not -BeNullOrEmpty
            $check.Status | Should -Be 'Unknown'
            $check.Limitations | Should -Match 'shared mailbox'
        }

        It 'keeps a Fail when one account is enabled even if another lookup fails' {
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*/users/shared1*') { return @{ accountEnabled = $true } }
                if ($Uri -like '*/users/*') { throw 'Response status code does not indicate success: Forbidden (Forbidden).' }
                return @{ value = @() }
            }
            . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1"
            $check = $settings | Where-Object { $_.CheckId -like 'EXO-SHAREDMBX-001*' }
            $check.Status | Should -Be 'Fail'
            $check.CurrentValue | Should -Match 'shared1@contoso.com'
        }
    }

    Context 'mailboxes allowed to use SMTP AUTH (EXO-SMTPAUTH-001) (#1482)' {
        BeforeAll {
            function New-CasMailbox { param($Name, $Disabled) [PSCustomObject]@{ Name = $Name; DisplayName = $Name; PrimarySmtpAddress = "$Name@contoso.com"; SmtpClientAuthenticationDisabled = $Disabled } }
            function Get-SmtpResult {
                $null = . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1" 3>$null
                $settings | Where-Object { $_.CheckId -like 'EXO-SMTPAUTH-001*' }
            }
        }

        It 'names a mailbox that has it on while the organization has it off' {
            Mock Get-CASMailbox { @((New-CasMailbox 'scanner' $false), (New-CasMailbox 'user' $null), (New-CasMailbox 'blocked' $true)) }
            $check = Get-SmtpResult
            $check.Status | Should -Be 'Warning'
            $check.CurrentValue | Should -Be 'SMTP AUTH is off for the organization, but 1 mailbox has it turned on: scanner@contoso.com'
            $check.Evidence.Allowed | Should -Be 1
            $check.Evidence.TurnedOn[0].Address | Should -Be 'scanner@contoso.com'
            $check.Limitations | Should -Match 'who may use SMTP AUTH, not who does'
        }

        It 'passes when nobody may use it' {
            Mock Get-CASMailbox { @((New-CasMailbox 'user' $null), (New-CasMailbox 'blocked' $true)) }
            (Get-SmtpResult).Status | Should -Be 'Pass'
        }

        It 'counts the mailboxes that follow an organization that has it on' {
            Mock Get-TransportConfig { [PSCustomObject]@{ SmtpClientAuthenticationDisabled = $false } }
            Mock Get-CASMailbox { @((New-CasMailbox 'scanner' $false), (New-CasMailbox 'user' $null), (New-CasMailbox 'blocked' $true)) }
            $check = Get-SmtpResult
            $check.Status | Should -Be 'Warning'
            $check.CurrentValue | Should -Be '2 of 3 mailboxes may use SMTP AUTH, 1 of them because it is on for the organization'
            $check.Evidence.OrganizationAllows | Should -BeTrue
        }

        It 'is Unknown, never Pass, when <Case>' -ForEach @(
            @{ Case = 'the mailboxes cannot be read'; Break = { Mock Get-CASMailbox { throw 'Access denied' } } }
            @{ Case = 'the mailboxes come without the setting'; Break = { Mock Get-CASMailbox { [PSCustomObject]@{ Name = 'user' } } } }
            @{ Case = 'the organization setting has no value'; Break = { Mock Get-TransportConfig { [PSCustomObject]@{ SmtpClientAuthenticationDisabled = $null } }; Mock Get-CASMailbox { New-CasMailbox 'user' $null } } }
        ) {
            . $Break
            (Get-SmtpResult).Status | Should -Be 'Unknown'
        }
    }

    Context 'Exchange Web Services (EXO-EWS-001) (#1481)' {
        BeforeAll {
            function Get-EwsResult {
                $null = . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-ExoSecurityConfig.ps1" 3>$null
                $settings | Where-Object { $_.CheckId -like 'EXO-EWS-001*' }
            }
        }

        It 'gives <Expected> and state <State> for EwsEnabled "<Enabled>" and the list "<List>"' -ForEach @(
            @{ Enabled = $false; List = $null; Expected = 'Pass'; State = 'Off'; Text = '^Off$' }
            @{ Enabled = $true; List = 'BBBBBBBB-0000-0000-0000-000000000002,aaaaaaaa-0000-0000-0000-000000000001'; Expected = 'Review'; State = 'Listed'; Text = '^On for 2 allowed apps$' }
            @{ Enabled = $true; List = ''; Expected = 'Review'; State = 'NoList'; Text = 'blocks every app' }
            @{ Enabled = $null; List = $null; Expected = 'Warning'; State = 'NotSet'; Text = '^Not set' }
        ) {
            $script:ews = @{ Enabled = $Enabled; List = $List }
            Mock Get-OrganizationConfig { [PSCustomObject]@{ EwsEnabled = $script:ews.Enabled; EwsAllowedAppIDs = $script:ews.List } }
            $check = Get-EwsResult
            $check.Status | Should -Be $Expected
            $check.Evidence.State | Should -Be $State
            $check.CurrentValue | Should -Match $Text
            if ($State -eq 'Listed') { $check.Evidence.AllowedAppIds | Should -Be 'aaaaaaaa-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000002' }
        }

        It 'is Unknown, never Pass, when Exchange returns <Case>' -ForEach @(
            @{ Case = 'no EwsEnabled'; Config = [PSCustomObject]@{ AuditDisabled = $false } }
            @{ Case = 'no allow list'; Config = [PSCustomObject]@{ EwsEnabled = $true } }
        ) {
            $script:ewsConfig = $Config
            Mock Get-OrganizationConfig { $script:ewsConfig }
            (Get-EwsResult).Status | Should -Be 'Unknown'
        }

        It 'is Unknown when the organization settings cannot be read' {
            Mock Get-OrganizationConfig { throw 'Access denied' }
            (Get-EwsResult).Status | Should -Be 'Unknown'
        }
    }
}
