BeforeAll {
    $script:collectorPath = Join-Path $PSScriptRoot '../../src/M365-Assess/Compromise/Get-CompromiseIndicators.ps1'

    function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }

    # Stubs so Pester can mock Exchange Online and Graph without the modules.
    function Get-AcceptedDomain { param($ErrorAction) }
    function Get-EXOMailbox { param($ResultSize, $Properties, $ErrorAction) }
    function Get-InboxRule { param($Mailbox, [switch]$IncludeHidden, $ErrorAction) }
    function Get-Recipient { param($Identity, $RecipientTypeDetails, $ResultSize, $ErrorAction, $WarningAction) }
    function Get-OutboundConnector { param($ErrorAction) }
    function Get-InboundConnector { param($ErrorAction) }
    function Get-TransportRule { param($ResultSize, $ErrorAction) }
    function Search-UnifiedAuditLog { param($StartDate, $EndDate, $RecordType, $Operations, $UserIds, $ResultSize, $SessionId, $SessionCommand, $ErrorAction) }
    function Get-MessageTraceV2 { param($RecipientAddress, $StartDate, $EndDate, $ResultSize, $StartingRecipientAddress, $ErrorAction, $WarningAction) }
    function Invoke-MgGraphRequest { param($Method, $Uri, $Body, $Headers, $OutputFilePath, $ErrorAction) }

    function New-TestMailbox {
        param([string]$Upn, [string]$ForwardingSmtpAddress = '', [string]$ForwardingAddress = '', [bool]$KeepCopy = $false)
        [PSCustomObject]@{
            UserPrincipalName          = $Upn
            PrimarySmtpAddress         = $Upn
            Identity                   = $Upn
            ForwardingSmtpAddress      = $ForwardingSmtpAddress
            ForwardingAddress          = $ForwardingAddress
            DeliverToMailboxAndForward = $KeepCopy
        }
    }

    function New-TestRule {
        param(
            [string]$Name = 'Rule', [bool]$Enabled = $true, [string[]]$ForwardTo = @(), [string[]]$RedirectTo = @(),
            [string[]]$ForwardAsAttachmentTo = @(), [bool]$DeleteMessage = $false, [bool]$SoftDeleteMessage = $false, [string]$MoveToFolder = '',
            [string[]]$SubjectContainsWords = @()
        )
        [PSCustomObject]@{
            Name = $Name; Enabled = $Enabled; ForwardTo = $ForwardTo; RedirectTo = $RedirectTo
            ForwardAsAttachmentTo = $ForwardAsAttachmentTo; DeleteMessage = $DeleteMessage; SoftDeleteMessage = $SoftDeleteMessage; MoveToFolder = $MoveToFolder
            SubjectContainsWords = $SubjectContainsWords; BodyContainsWords = @(); SubjectOrBodyContainsWords = @()
            FromAddressContainsWords = @()
        }
    }

    function New-TestAuditEvent {
        param([string]$Activity, [string]$Actor = 'admin@contoso.com', [string]$Target = 'Target', [hashtable[]]$Modified = @())
        @{
            activityDateTime    = '2026-11-10T09:15:00Z'
            activityDisplayName = $Activity
            result              = 'success'
            initiatedBy         = @{ user = @{ userPrincipalName = $Actor; ipAddress = '203.0.113.7' } }
            targetResources     = @(@{ displayName = $Target; modifiedProperties = $Modified })
        }
    }

    function Get-Finding {
        param([object[]]$Results, [string]$Setting)
        @($Results | Where-Object { $_.Setting -eq $Setting })[0]
    }
}

AfterAll {
    Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    Remove-Variable -Name IocTestRuleCalls, IocTestRoleLog -Scope Global -ErrorAction SilentlyContinue
}

Describe 'Get-CompromiseIndicators mailbox scope' {
    BeforeAll {
        Mock Start-Sleep { }
        Mock Write-Progress { }
    }

    Context 'when every mailbox is clean and fully examined' {
        BeforeAll {
            Mock Get-AcceptedDomain { @([PSCustomObject]@{ DomainName = 'contoso.com' }) }
            Mock Get-EXOMailbox { @((New-TestMailbox -Upn 'a@contoso.com'), (New-TestMailbox -Upn 'b@contoso.com')) }
            Mock Get-InboxRule {
                @(New-TestRule -Name 'Internal forward' -ForwardTo '"Colleague" [SMTP:c@contoso.com]', '"Team" [EX:/o=ExchangeLabs/cn=team]')
            }
            Mock Get-Recipient { [PSCustomObject]@{ PrimarySmtpAddress = 'team@contoso.com'; ExternalEmailAddress = $null } }
            $script:results = @(& $script:collectorPath -Scope Mailbox)
        }

        It 'should emit the four mailbox checks' {
            $script:results.Count | Should -Be 4
            $script:results.CheckId | Should -Be @('IOC-INBOXRULE-001.1', 'IOC-INBOXRULE-002.1', 'IOC-FORWARD-001.1', 'IOC-TRANSPORT-001.1')
        }

        It 'should pass <Setting>' -ForEach @(
            @{ Setting = 'Inbox rules forwarding to external domains' }
            @{ Setting = 'Inbox rules that hide mail' }
            @{ Setting = 'Mailbox forwarding to external addresses' }
            @{ Setting = 'Transport rules sending mail to external addresses' }
        ) {
            (Get-Finding -Results $script:results -Setting $Setting).Status | Should -Be 'Pass'
        }

        It 'should state that both mailboxes were examined' {
            (Get-Finding -Results $script:results -Setting 'Inbox rules forwarding to external domains').CurrentValue |
                Should -Match 'examined 2 of 2 mailboxes'
        }

        It 'should ask for hidden rules' {
            Should -Invoke Get-InboxRule -Times 2 -Exactly -Scope Context -ParameterFilter { $IncludeHidden }
        }

        It 'should look up a colleague once, not once per rule' {
            Should -Invoke Get-Recipient -Times 1 -Exactly -Scope Context
        }
    }

    # Issue #1441: a mail contact is listed as a directory entry and can have an outside address.
    Context 'when a rule sends to an entry in the directory' {
        BeforeAll {
            Mock Get-AcceptedDomain { @([PSCustomObject]@{ DomainName = 'contoso.com' }) }
            Mock Get-EXOMailbox { @(New-TestMailbox -Upn 'ana@contoso.com') }
        }

        It 'should fail a rule that forwards to a mail contact with an outside address' {
            Mock Get-InboxRule { @(New-TestRule -Name 'Contact' -ForwardTo '"Desk" [EX:/o=ExchangeLabs/cn=desk]') }
            Mock Get-Recipient { [PSCustomObject]@{ PrimarySmtpAddress = ''; ExternalEmailAddress = 'SMTP:drop@evil.example' } } -ParameterFilter { $Identity -eq '/o=ExchangeLabs/cn=desk' }
            $finding = Get-Finding -Results @(& $script:collectorPath -Scope Mailbox) -Setting 'Inbox rules forwarding to external domains'
            $finding.Status | Should -Be 'Fail'
            ("$($finding.Evidence)" | ConvertFrom-Json).events[0].Addresses | Should -Be 'drop@evil.example'
        }

        It 'should warn about a recipient that Exchange does not have, and not call it external' {
            Mock Get-InboxRule { @(New-TestRule -Name 'Gone' -ForwardTo '"old@fabrikam.example" [EX:/o=ExchangeLabs/cn=gone]') }
            Mock Get-Recipient { throw "The operation couldn't be performed because object '/o=ExchangeLabs/cn=gone' couldn't be found." } -ParameterFilter { $Identity }
            $finding = Get-Finding -Results @(& $script:collectorPath -Scope Mailbox) -Setting 'Inbox rules forwarding to external domains'
            $finding.Status | Should -Be 'Warning'
            $row = ("$($finding.Evidence)" | ConvertFrom-Json).events[0]
            $row.Detail | Should -Match 'does not have in its directory'
            $row.Addresses | Should -BeExactly ''
        }

        It 'should not pass when the lookup is refused' {
            Mock Get-InboxRule { @(New-TestRule -Name 'Team' -ForwardTo '"Team" [EX:/o=ExchangeLabs/cn=team]') }
            Mock Get-Recipient { throw 'Access denied.' }
            $finding = Get-Finding -Results @(& $script:collectorPath -Scope Mailbox) -Setting 'Inbox rules forwarding to external domains'
            $finding.Status | Should -Be 'Unknown'
            $finding.Limitations | Should -Match "rule 'Team' could not be looked up"
        }
    }

    # Issue #1327: say who is likely to be at the other end of a forward.
    Context 'when forwards go to different kinds of places' {
        BeforeAll {
            Mock Get-AcceptedDomain { @([PSCustomObject]@{ DomainName = 'contoso.com' }) }
            Mock Get-EXOMailbox { @(New-TestMailbox -Upn 'ana@contoso.com' -ForwardingSmtpAddress 'smtp:desk@vendor.example') }
            Mock Get-InboxRule {
                @(
                    New-TestRule -Name 'Home copy' -ForwardTo '"Me" [SMTP:ana@gmail.com]'
                    New-TestRule -Name 'Both' -ForwardTo '"Me" [SMTP:ana@gmail.com]', '"Desk" [SMTP:desk@vendor.example]'
                    New-TestRule -Name 'Elsewhere' -RedirectTo 'drop@unseen.example'
                )
            }
            Mock Get-Recipient { [PSCustomObject]@{ ExternalEmailAddress = 'SMTP:guest@vendor.example' } }
            $script:results = @(& $script:collectorPath -Scope Mailbox)
            $script:ruleEvents = ("$((Get-Finding -Results $script:results -Setting 'Inbox rules forwarding to external domains').Evidence)" | ConvertFrom-Json).events
            $script:forwardEvents = ("$((Get-Finding -Results $script:results -Setting 'Mailbox forwarding to external addresses').Evidence)" | ConvertFrom-Json).events
        }

        It 'should name a personal mail service' {
            $script:ruleEvents[0].Destination | Should -Be 'Personal mail'
            $script:ruleEvents[0].Detail | Should -Match 'ana@gmail\.com\. Personal mail service'
        }

        It 'should separate the addresses of a rule that sends to both' {
            $script:ruleEvents[1].Destination | Should -Be 'Personal mail'
            $script:ruleEvents[1].Detail | Should -Match 'Personal mail service: ana@gmail\.com\. Domain also seen among guests: desk@vendor\.example'
        }

        It 'should say when a domain was seen nowhere else' {
            $script:ruleEvents[2].Destination | Should -Be 'Other'
            $script:ruleEvents[2].Detail | Should -Match 'Domain not seen among guests or connectors'
        }

        It 'should recognise a domain that guests come from, and list guests once' {
            $script:forwardEvents[0].Destination | Should -Be 'Known domain'
            Should -Invoke Get-Recipient -Times 1 -Exactly -Scope Context -ParameterFilter { $RecipientTypeDetails -eq 'GuestMailUser' }
        }

        It 'should say that a domain belongs to a partner that administers the tenant (#1448)' {
            Mock Invoke-MgGraphRequest { @{ value = @(@{ id = '11111111-1111-1111-1111-111111111111' }) } } -ParameterFilter { $Uri -match '/organization' }
            Mock Invoke-MgGraphRequest { @{ defaultDomainName = 'Unseen.example' } } -ParameterFilter { $Uri -match 'findTenantInformationByTenantId' }
            Mock Invoke-MgGraphRequest {
                @{ value = @(
                        @{ principalOrganizationId = '22222222-2222-2222-2222-222222222222'; principal = @{ displayName = 'Tier 1 support' } }
                        @{ principalOrganizationId = '11111111-1111-1111-1111-111111111111'; principal = @{ displayName = 'Own group' } }
                    ) }
            } -ParameterFilter { $Uri -match 'roleAssignments' }
            $finding = Get-Finding -Results @(& $script:collectorPath -Scope Mailbox) -Setting 'Inbox rules forwarding to external domains'
            $rows = ("$($finding.Evidence)" | ConvertFrom-Json).events
            $rows[2].Destination | Should -Be 'Known domain'
            $rows[2].Detail | Should -Match 'Domain of a partner that administers this tenant through granular delegated admin access \(GDAP\)'
            $rows[1].Detail | Should -Match 'Domain also seen among guests: desk@vendor\.example'
            $finding.Status | Should -Be 'Fail'
        }

        It 'should not claim that a domain is unseen when guests cannot be read' {
            Mock Get-Recipient { throw 'Access denied.' }
            $finding = Get-Finding -Results @(& $script:collectorPath -Scope Mailbox) -Setting 'Inbox rules forwarding to external domains'
            "$($finding.Evidence)" | Should -Not -Match 'not seen among'
        }
    }

    Context 'when a rule forwards to an external domain' {
        BeforeAll {
            Mock Get-AcceptedDomain { @([PSCustomObject]@{ DomainName = 'contoso.com' }) }
            Mock Get-EXOMailbox { @(New-TestMailbox -Upn 'victim@contoso.com') }
            Mock Get-InboxRule {
                @(
                    New-TestRule -Name '.' -ForwardTo '"x" [SMTP:drop@evil.example]'
                    New-TestRule -Name 'Redirect' -Enabled $false -RedirectTo 'bare@other.example'
                )
            }
            $script:results = @(& $script:collectorPath -Scope Mailbox)
            $script:finding = Get-Finding -Results $script:results -Setting 'Inbox rules forwarding to external domains'
            $script:evidence = "$($script:finding.Evidence)" | ConvertFrom-Json
        }

        It 'should fail the external forwarding check' {
            $script:finding.Status | Should -Be 'Fail'
        }

        It 'should record one event per rule with mailbox, rule and target' {
            $script:evidence.total | Should -Be 2
            $script:evidence.events[0].Actor | Should -Be 'victim@contoso.com'
            $script:evidence.events[0].Target | Should -Be '.'
            $script:evidence.events[0].Detail | Should -Match 'drop@evil\.example'
        }

        It 'should include disabled rules and say they are disabled' {
            $script:evidence.events[1].Detail | Should -Match '\(disabled\).*bare@other\.example'
        }
    }

    Context 'when rules hide mail' {
        BeforeAll {
            Mock Get-AcceptedDomain { @([PSCustomObject]@{ DomainName = 'contoso.com' }) }
            Mock Get-EXOMailbox { @(New-TestMailbox -Upn 'victim@contoso.com') }
            Mock Get-InboxRule {
                @(
                    New-TestRule -Name 'Clean' -DeleteMessage $true -SubjectContainsWords 'Invoice', 'payment overdue'
                    New-TestRule -Name '..' -MoveToFolder 'Archive'
                    New-TestRule -Name 'Feeds' -MoveToFolder 'RSS Subscriptions'
                    New-TestRule -Name 'Newsletters' -DeleteMessage $true -SubjectContainsWords 'unsubscribe'
                    New-TestRule -Name 'Projects' -MoveToFolder 'Project Alpha' -SubjectContainsWords 'invoice'
                    New-TestRule -Name 'Quiet' -SoftDeleteMessage $true -SubjectContainsWords 'invoice'
                )
            }
            $script:results = @(& $script:collectorPath -Scope Mailbox)
            $script:finding = Get-Finding -Results $script:results -Setting 'Inbox rules that hide mail'
            $script:evidence = "$($script:finding.Evidence)" | ConvertFrom-Json
        }

        It 'should warn' {
            $script:finding.Status | Should -Be 'Warning'
        }

        It 'should flag keyword deletes, punctuation names and RSS moves only' {
            $script:evidence.total | Should -Be 4
            $script:evidence.events.Target | Should -Be @('Clean', '..', 'Feeds', 'Quiet')
        }

        It 'should not flag ordinary clean-up or filing rules' {
            $script:evidence.events.Target | Should -Not -Contain 'Newsletters'
            $script:evidence.events.Target | Should -Not -Contain 'Projects'
        }
    }

    Context 'when mailboxes forward at mailbox level' {
        BeforeAll {
            Mock Get-AcceptedDomain { @([PSCustomObject]@{ DomainName = 'contoso.com' }) }
            Mock Get-EXOMailbox {
                @(
                    New-TestMailbox -Upn 'ext@contoso.com' -ForwardingSmtpAddress 'smtp:me@gmail.example'
                    New-TestMailbox -Upn 'int@contoso.com' -ForwardingSmtpAddress 'smtp:boss@contoso.com'
                    New-TestMailbox -Upn 'contact@contoso.com' -ForwardingAddress 'External Contact'
                )
            }
            Mock Get-Recipient { [PSCustomObject]@{ ExternalEmailAddress = 'SMTP:partner@fabrikam.example'; PrimarySmtpAddress = '' } }
            Mock Get-InboxRule { @() }
            $script:results = @(& $script:collectorPath -Scope Mailbox)
            $script:finding = Get-Finding -Results $script:results -Setting 'Mailbox forwarding to external addresses'
            $script:evidence = "$($script:finding.Evidence)" | ConvertFrom-Json
        }

        It 'should warn about external forwards only' {
            $script:finding.Status | Should -Be 'Warning'
            $script:evidence.total | Should -Be 2
            $script:evidence.events.Actor | Should -Be @('ext@contoso.com', 'contact@contoso.com')
        }

        It 'should resolve a directory recipient to its external address' {
            $script:evidence.events[1].Target | Should -Be 'partner@fabrikam.example'
        }
    }

    Context 'when the message trace shows what reached a forward' {
        BeforeAll {
            Mock Get-AcceptedDomain { @([PSCustomObject]@{ DomainName = 'contoso.com' }) }
            Mock Get-EXOMailbox {
                @(
                    New-TestMailbox -Upn 'sent@contoso.com' -ForwardingSmtpAddress 'smtp:me@gmail.example'
                    New-TestMailbox -Upn 'blocked@contoso.com' -ForwardingSmtpAddress 'smtp:stopped@gmail.example'
                    New-TestMailbox -Upn 'idle@contoso.com' -ForwardingSmtpAddress 'smtp:idle@gmail.example'
                )
            }
            Mock Get-InboxRule { @() }
            $tracePage = @{ Read = 0 }
            Mock Get-MessageTraceV2 {
                if ($tracePage.Read++) { return }
                foreach ($id in 1, 2) { [PSCustomObject]@{ MessageTraceId = $id; RecipientAddress = 'me@gmail.example'; SenderAddress = 'a@contoso.com'; Status = 'Delivered'; Received = [datetime]"2026-11-0$($id)T08:00:00" } }
                [PSCustomObject]@{ MessageTraceId = 3; RecipientAddress = 'stopped@gmail.example'; SenderAddress = 'a@contoso.com'; Status = 'Failed'; Received = [datetime]'2026-11-01T08:00:00' }
            }
            $script:finding = Get-Finding -Results @(& $script:collectorPath -Scope Mailbox) -Setting 'Mailbox forwarding to external addresses'
            $script:evidence = "$($script:finding.Evidence)" | ConvertFrom-Json
        }

        It 'should say how much was delivered, blocked or never sent' {
            $script:evidence.events[0].Detail | Should -Match 'delivered 2 message\(s\) there in the last 90 days, the latest on 2026-11-02$'
            $script:evidence.events[1].Detail | Should -Match 'could not deliver all 1 message\(s\)'
            $script:evidence.events[2].Detail | Should -Match 'No message was sent there'
            $script:evidence.events[0].Deliveries | Should -HaveCount 1
            $script:evidence.events[0].Deliveries[0].Delivered | Should -Be 2
            $script:evidence.events[0].Deliveries[0].State | Should -Be 'Recorded'
            "$($script:evidence.events[0].Deliveries[0].LastSeen)" | Should -Match '2026'
            $script:evidence.events[1].Deliveries[0].NotDelivered | Should -Be 1
            $script:finding.Limitations | Should -Match 'by hand'
        }

        It 'should make no claim about delivery when the trace is refused' {
            Mock Get-MessageTraceV2 { throw 'Access denied.' }
            $finding = Get-Finding -Results @(& $script:collectorPath -Scope Mailbox) -Setting 'Mailbox forwarding to external addresses'
            $finding.Status | Should -Be 'Warning'
            "$($finding.Evidence)" | Should -Not -Match 'last 90 days'
            $finding.Limitations | Should -Match 'message trace was not read in full'
        }
    }

    Context 'when transport rules send mail outside the organisation' {
        BeforeAll {
            Mock Get-AcceptedDomain { @([PSCustomObject]@{ DomainName = 'contoso.com' }) }
            Mock Get-EXOMailbox { @() }
            Mock Get-InboxRule { @() }
            Mock Get-Recipient { [PSCustomObject]@{ ExternalEmailAddress = 'SMTP:drop@evil.example'; PrimarySmtpAddress = '' } } -ParameterFilter { $Identity -eq 'Archive Contact' }
            Mock Get-Recipient { throw 'not found' } -ParameterFilter { $Identity -eq 'Ghost' }
            Mock Get-TransportRule {
                @(
                    [PSCustomObject]@{ Name = 'Copy finance'; State = 'Disabled'; WhenChanged = [datetime]'2026-11-01T08:00:00Z'; BlindCopyTo = @('collector@evil.example'); RedirectMessageTo = @(); AddToRecipients = @(); CopyTo = @(); ModerateMessageByUser = @() }
                    [PSCustomObject]@{ Name = 'Contact redirect'; State = 'Enabled'; RedirectMessageTo = @('Archive Contact'); BlindCopyTo = @(); AddToRecipients = @(); CopyTo = @(); ModerateMessageByUser = @() }
                    [PSCustomObject]@{ Name = 'Unknown target'; State = 'Enabled'; AddToRecipients = @('Ghost'); RedirectMessageTo = @(); BlindCopyTo = @(); CopyTo = @(); ModerateMessageByUser = @() }
                    [PSCustomObject]@{ Name = 'Internal approval'; State = 'Enabled'; ModerateMessageByUser = @('manager@contoso.com'); RedirectMessageTo = @(); BlindCopyTo = @(); AddToRecipients = @(); CopyTo = @() }
                    [PSCustomObject]@{ Name = 'Disclaimer'; State = 'Enabled'; RedirectMessageTo = @(); BlindCopyTo = @(); AddToRecipients = @(); CopyTo = @(); ModerateMessageByUser = @() }
                )
            }
            $script:finding = Get-Finding -Results @(& $script:collectorPath -Scope Mailbox) -Setting 'Transport rules sending mail to external addresses'
            $script:evidence = "$($script:finding.Evidence)" | ConvertFrom-Json
        }

        It 'should warn and examine every rule' {
            $script:finding.Status | Should -Be 'Warning'
            $script:finding.CurrentValue | Should -Match 'examined 5 of 5 transport rules'
        }

        It 'should flag external, resolved-external and unresolvable targets only' {
            $script:evidence.events.Target | Should -Be @('Copy finance', 'Contact redirect', 'Unknown target')
        }

        It 'should describe the action, the target and the rule state' {
            $script:evidence.events[0].Detail | Should -Be 'Transport rule (disabled) blind-copies to collector@evil.example. Domain not seen among guests or connectors. No message was sent there in the last 90 days'
            $script:evidence.events[1].Detail | Should -Match 'redirects to drop@evil.example'
            $script:evidence.events[2].Detail | Should -Match 'could not be resolved'
            "$($script:finding.Evidence)" | Should -Match '"Time":"2026-11-01T08:00:00Z"'
        }
    }

    Context 'when transport rules cannot be read' {
        BeforeAll {
            Mock Get-AcceptedDomain { @([PSCustomObject]@{ DomainName = 'contoso.com' }) }
            Mock Get-EXOMailbox { @() }
            Mock Get-InboxRule { @() }
            Mock Get-TransportRule { throw 'Access denied' }
            $script:finding = Get-Finding -Results @(& $script:collectorPath -Scope Mailbox) -Setting 'Transport rules sending mail to external addresses'
        }

        It 'should report Unknown with the reason' {
            $script:finding.Status | Should -Be 'Unknown'
            $script:finding.Limitations | Should -Match 'Could not list transport rules: Access denied'
        }
    }

    Context 'when the mailbox list cannot be read' {
        BeforeAll {
            Mock Get-AcceptedDomain { @([PSCustomObject]@{ DomainName = 'contoso.com' }) }
            Mock Get-EXOMailbox { throw 'Access denied' }
            Mock Get-InboxRule { @() }
            $script:results = @(& $script:collectorPath -Scope Mailbox)
        }

        It 'should report Unknown for the three per-mailbox checks and never Pass' {
            $mailboxChecks = @($script:results | Where-Object { $_.CheckId -notlike 'IOC-TRANSPORT-*' })
            $mailboxChecks.Count | Should -Be 3
            @($mailboxChecks | Where-Object Status -eq 'Unknown').Count | Should -Be 3
        }

        It 'should still evaluate transport rules, which do not need the mailbox list' {
            (Get-Finding -Results $script:results -Setting 'Transport rules sending mail to external addresses').Status | Should -Be 'Pass'
        }

        It 'should explain why in Limitations' {
            $script:results[0].Limitations | Should -Match 'Could not list mailboxes: Access denied'
        }
    }

    Context 'when accepted domains cannot be read' {
        BeforeAll {
            Mock Get-AcceptedDomain { throw 'Connection closed' }
            Mock Get-EXOMailbox { @(New-TestMailbox -Upn 'a@contoso.com') }
            Mock Get-InboxRule { @() }
            $script:results = @(& $script:collectorPath -Scope Mailbox)
        }

        It 'should report Unknown because external targets cannot be identified' {
            $script:results.Status | Should -Not -Contain 'Pass'
            $script:results[0].Limitations | Should -Match 'accepted domains'
        }

        It 'should not read mailboxes it cannot evaluate' {
            Should -Invoke Get-EXOMailbox -Times 0 -Exactly -Scope Context
        }
    }

    Context 'when rules cannot be read for one mailbox' {
        BeforeAll {
            Mock Get-AcceptedDomain { @([PSCustomObject]@{ DomainName = 'contoso.com' }) }
            Mock Get-EXOMailbox { @((New-TestMailbox -Upn 'ok@contoso.com'), (New-TestMailbox -Upn 'broken@contoso.com')) }
            Mock Get-InboxRule { @() } -ParameterFilter { $Mailbox -eq 'ok@contoso.com' }
            Mock Get-InboxRule { throw 'The operation could not be performed' } -ParameterFilter { $Mailbox -eq 'broken@contoso.com' }
            $script:results = @(& $script:collectorPath -Scope Mailbox)
        }

        It 'should report Unknown for both rule checks with the coverage gap stated' {
            $finding = Get-Finding -Results $script:results -Setting 'Inbox rules forwarding to external domains'
            $finding.Status | Should -Be 'Unknown'
            $finding.CurrentValue | Should -Match 'examined 1 of 2 mailboxes'
            $finding.Limitations | Should -Match 'broken@contoso\.com'
            (Get-Finding -Results $script:results -Setting 'Inbox rules that hide mail').Status | Should -Be 'Unknown'
        }

        It 'should still pass the forwarding check, which read every mailbox' {
            (Get-Finding -Results $script:results -Setting 'Mailbox forwarding to external addresses').Status | Should -Be 'Pass'
        }
    }

    Context 'when one mailbox fails but another has a malicious rule' {
        BeforeAll {
            Mock Get-AcceptedDomain { @([PSCustomObject]@{ DomainName = 'contoso.com' }) }
            Mock Get-EXOMailbox { @((New-TestMailbox -Upn 'hit@contoso.com'), (New-TestMailbox -Upn 'broken@contoso.com')) }
            Mock Get-InboxRule { @(New-TestRule -Name 'fwd' -ForwardTo '"x" [SMTP:drop@evil.example]') } -ParameterFilter { $Mailbox -eq 'hit@contoso.com' }
            Mock Get-InboxRule { throw 'failed' } -ParameterFilter { $Mailbox -eq 'broken@contoso.com' }
            $script:results = @(& $script:collectorPath -Scope Mailbox)
        }

        It 'should report the hit and say coverage was incomplete' {
            $finding = Get-Finding -Results $script:results -Setting 'Inbox rules forwarding to external domains'
            $finding.Status | Should -Be 'Fail'
            $finding.CurrentValue | Should -Match 'more may exist'
        }
    }

    Context 'when Exchange Online throttles a call' {
        BeforeAll {
            Mock Get-AcceptedDomain { @([PSCustomObject]@{ DomainName = 'contoso.com' }) }
            Mock Get-EXOMailbox { @(New-TestMailbox -Upn 'a@contoso.com') }
            $global:IocTestRuleCalls = 0
            Mock Get-InboxRule {
                $global:IocTestRuleCalls++
                if ($global:IocTestRuleCalls -eq 1) { throw 'Too many requests. Server busy.' }
                @()
            }
            $script:results = @(& $script:collectorPath -Scope Mailbox)
        }

        It 'should retry and then pass' {
            $global:IocTestRuleCalls | Should -Be 2
            (Get-Finding -Results $script:results -Setting 'Inbox rules forwarding to external domains').Status | Should -Be 'Pass'
            Should -Invoke Start-Sleep -Times 1 -Exactly -Scope Context
        }
    }
}

Describe 'Get-CompromiseIndicators directory scope' {
    BeforeAll {
        function New-SkuResponse {
            param([string[]]$Plans)
            @{ value = @(@{ capabilityStatus = 'Enabled'; servicePlans = @($Plans | ForEach-Object { @{ servicePlanName = $_ } }) }) }
        }
    }

    Context 'when the audit log has no matching events and every query succeeds' {
        BeforeAll {
            Mock Invoke-MgGraphRequest { New-SkuResponse -Plans 'AAD_PREMIUM' } -ParameterFilter { $Uri -match 'subscribedSkus' }
            Mock Invoke-MgGraphRequest { @{ value = @() } } -ParameterFilter { $Uri -match 'directoryAudits' }
            $script:results = @(& $script:collectorPath -Scope Directory -LookbackDays 30)
        }

        It 'should emit the eight directory checks as Pass' {
            $script:results.CheckId | Should -Be @(
                'IOC-CONSENT-001.1', 'IOC-SPCRED-001.1', 'IOC-ROLEADD-001.1', 'IOC-APPOWNER-001.1',
                'IOC-FEDERATION-001.1', 'IOC-CATAMPER-001.1', 'IOC-MFAMETHOD-001.1', 'IOC-PARTNER-001.1'
            )
            @($script:results | Where-Object Status -eq 'Pass').Count | Should -Be 8
        }

        It 'should state the window that was examined' {
            $script:results[0].CurrentValue | Should -Match 'the last 30 days'
        }

        It 'should query each activity name or category separately with a date filter' {
            Should -Invoke Invoke-MgGraphRequest -Times 28 -Exactly -Scope Context -ParameterFilter { $Uri -match 'directoryAudits' -and $Uri -match 'activityDateTime' }
        }
    }

    Context 'when the tenant has no premium licence and 30 days were requested' {
        BeforeAll {
            Mock Invoke-MgGraphRequest { New-SkuResponse -Plans 'EXCHANGE_S_STANDARD' } -ParameterFilter { $Uri -match 'subscribedSkus' }
            Mock Invoke-MgGraphRequest { @{ value = @() } } -ParameterFilter { $Uri -match 'directoryAudits' }
            $script:results = @(& $script:collectorPath -Scope Directory -LookbackDays 30)
        }

        It 'should report the 7 day window that was really visible' {
            $script:results[0].CurrentValue | Should -Match 'the last 7 days'
            $script:results[0].Limitations | Should -Match 'Requested 30 days.*only the last 7 days were visible'
        }
    }

    Context 'when retention cannot be determined' {
        BeforeAll {
            Mock Invoke-MgGraphRequest { throw 'Forbidden' } -ParameterFilter { $Uri -match 'subscribedSkus' }
            Mock Invoke-MgGraphRequest { @{ value = @() } } -ParameterFilter { $Uri -match 'directoryAudits' }
            $script:results = @(& $script:collectorPath -Scope Directory -LookbackDays 14 3>$null)
        }

        It 'should say so in Limitations' {
            $script:results[0].Limitations | Should -Match 'retention could not be determined'
        }
    }

    Context 'when the audit log contains indicator events' {
        BeforeAll {
            Mock Invoke-MgGraphRequest { New-SkuResponse -Plans 'AAD_PREMIUM_P2' } -ParameterFilter { $Uri -match 'subscribedSkus' }
            Mock Invoke-MgGraphRequest { @{ value = @() } } -ParameterFilter { $Uri -match 'directoryAudits' }
            Mock Invoke-MgGraphRequest {
                @{ value = @(
                        (New-TestAuditEvent -Activity 'Consent to application' -Actor 'user@contoso.com' -Target 'Mail Helper' -Modified @(
                            @{ displayName = 'ConsentAction.Permissions'; newValue = '"[] => [[Scope: Mail.ReadWrite offline_access User.Read]]"' }
                        )),
                        (New-TestAuditEvent -Activity 'Consent to application' -Target 'Calendar Viewer' -Modified @(
                            @{ displayName = 'ConsentAction.Permissions'; newValue = '"[] => [[Scope: Calendars.Read User.Read]]"' }
                        ))
                    )
                }
            } -ParameterFilter { $Uri -match [regex]::Escape([uri]::EscapeDataString("activityDisplayName eq 'Consent to application'")) }
            Mock Invoke-MgGraphRequest {
                @{ value = @(New-TestAuditEvent -Activity 'Add service principal credentials' -Target 'Legacy Sync App') }
            } -ParameterFilter { $Uri -match [regex]::Escape([uri]::EscapeDataString("activityDisplayName eq 'Add service principal credentials'")) }
            Mock Invoke-MgGraphRequest {
                @{ value = @(
                        (New-TestAuditEvent -Activity 'Add member to role' -Target 'new.admin@contoso.com' -Modified @(
                            @{ displayName = 'Role.DisplayName'; newValue = '"Global Administrator"' }
                        )),
                        (New-TestAuditEvent -Activity 'Add member to role' -Target 'reader@contoso.com' -Modified @(
                            @{ displayName = 'Role.DisplayName'; newValue = '"Message Center Reader"' }
                        )),
                        (New-TestAuditEvent -Activity 'Add member to role' -Target 'mystery@contoso.com')
                    )
                }
            } -ParameterFilter { $Uri -match [regex]::Escape([uri]::EscapeDataString("activityDisplayName eq 'Add member to role'")) }
            $script:results = @(& $script:collectorPath -Scope Directory)
        }

        It 'should warn on a high-impact consent and ignore a low-impact one' {
            $finding = Get-Finding -Results $script:results -Setting 'Consent grants for high-impact permissions'
            $evidence = "$($finding.Evidence)" | ConvertFrom-Json
            $finding.Status | Should -Be 'Warning'
            $evidence.total | Should -Be 1
            $evidence.events[0].Target | Should -Be 'Mail Helper'
            $evidence.events[0].Actor | Should -Be 'user@contoso.com'
            $evidence.events[0].Detail | Should -Match 'Mail\.ReadWrite'
            $evidence.events[0].IpAddress | Should -Be '203.0.113.7'
            # Compare the raw JSON: ConvertFrom-Json would turn the timestamp into a DateTime.
            "$($finding.Evidence)" | Should -Match '"Time":"2026-11-10T09:15:00Z"'
        }

        It 'should know the names that SharePoint uses itself, and not take Mail.ReadBasic for Mail.Read (#1497)' {
            Mock Invoke-MgGraphRequest {
                @{ value = @(
                        (New-TestAuditEvent -Activity 'Consent to application' -Target 'Site Copier' -Modified @(
                            @{ displayName = 'ConsentAction.Permissions'; newValue = '"[] => [[Scope: AllSites.FullControl User.Read]]"' }
                        )),
                        (New-TestAuditEvent -Activity 'Consent to application' -Target 'Header Reader' -Modified @(
                            @{ displayName = 'ConsentAction.Permissions'; newValue = '"[] => [[Scope: Mail.ReadBasic User.Read]]"' }
                        ))
                    )
                }
            } -ParameterFilter { $Uri -match [regex]::Escape([uri]::EscapeDataString("activityDisplayName eq 'Consent to application'")) }
            $found = Get-Finding -Results @(& $script:collectorPath -Scope Directory) -Setting 'Consent grants for high-impact permissions'
            $rows = @(("$($found.Evidence)" | ConvertFrom-Json).events)
            @($rows.Target) | Should -Be @('Site Copier')
            $rows[0].Detail | Should -Match 'AllSites\.FullControl'
        }

        It 'should warn on a credential addition' {
            $finding = Get-Finding -Results $script:results -Setting 'Credentials added to applications and service principals'
            $finding.Status | Should -Be 'Warning'
            ("$($finding.Evidence)" | ConvertFrom-Json).events[0].Target | Should -Be 'Legacy Sync App'
        }

        It 'should flag privileged and unidentified role additions but not low-privilege ones' {
            $finding = Get-Finding -Results $script:results -Setting 'Members added to privileged roles'
            $evidence = "$($finding.Evidence)" | ConvertFrom-Json
            $finding.Status | Should -Be 'Warning'
            $evidence.total | Should -Be 2
            $evidence.events.Target | Should -Be @('new.admin@contoso.com', 'mystery@contoso.com')
            $evidence.events[0].Detail | Should -Match 'Global Administrator'
            $evidence.events[1].Detail | Should -Match 'could not be identified'
        }
    }

    Context 'when roles are given through PIM (#1487)' {
        BeforeAll {
            # Shapes and timing as Entra ID wrote them in December 2026.
            function New-RoleEvent {
                param([string]$Activity, [string]$Time, [string]$By = 'boss@contoso.com', [string]$Member = 'new.admin', [string]$Role = 'Global Administrator', [string]$Category = 'RoleManagement', [string]$Result = 'success', [string]$Until)
                $template = "id-$Role"
                $user = @{ id = "$Member-id"; type = 'User'; displayName = $Member; userPrincipalName = "$Member@contoso.com"; modifiedProperties = @() }
                $targets = if ($Activity -match 'PIM') {
                    @{ id = 'r1'; type = 'Role'; displayName = $Role; modifiedProperties = @(@{ displayName = 'TemplateId'; newValue = "`"$template`"" }) }
                    @{ id = 'd1'; type = 'Directory'; displayName = 'Contoso' }
                    $user
                    @{ id = 'q1'; type = 'Request' }
                    @{ id = 'o1'; type = 'Other' }
                }
                else {
                    $user.modifiedProperties = @(
                        @{ displayName = 'Role.DisplayName'; newValue = "`"$($Role -replace '^Global', 'Company')`"" }
                        @{ displayName = 'Role.TemplateId'; newValue = "`"$template`"" }
                    )
                    $user
                    @{ id = 'r1'; type = 'Role' }
                }
                @{
                    activityDateTime = "2026-11-10T$Time`Z"; activityDisplayName = $Activity; category = $Category; result = $Result
                    initiatedBy = if ($By -eq 'MS-PIM') { @{ app = @{ displayName = 'MS-PIM' } } } else { @{ user = @{ userPrincipalName = $By } } }
                    targetResources = @($targets)
                    additionalDetails = @(if ($Until) { @{ key = 'ExpirationTime'; value = $Until } })
                }
            }
            function Get-RoleRow {
                param([hashtable[]]$LogEvent)
                # Global: a mock called from the collector has the collector's script scope.
                $global:IocTestRoleLog = $LogEvent
                $rows = @(& $script:collectorPath -Scope Directory 3>$null)
                $finding = Get-Finding -Results $rows -Setting 'Members added to privileged roles'
                @(("$($finding.Evidence)" | ConvertFrom-Json).events | Where-Object { $_ })
            }
            Mock Invoke-MgGraphRequest { New-SkuResponse -Plans 'AAD_PREMIUM' } -ParameterFilter { $Uri -match 'subscribedSkus' }
            Mock Invoke-MgGraphRequest {
                $asked = [uri]::UnescapeDataString($Uri)
                @{ value = @($global:IocTestRoleLog | Where-Object { $asked.Contains("activityDisplayName eq '$($_.activityDisplayName)'") }) }
            } -ParameterFilter { $Uri -match 'directoryAudits' }
        }

        It 'shows one row for an assignment through PIM, with the person who asked for it: <Text>' -ForEach @(
            @{ Pim = 'Add member to role in PIM completed (permanent)'; Plain = 'Add member to role'; Text = 'Added to privileged role: Global Administrator, permanently, through PIM' }
            @{ Pim = 'Add member to role in PIM completed (timebound)'; Plain = 'Add member to role'; Text = 'Added to privileged role: Global Administrator, until 2027-01-05, through PIM'; Until = '2027-01-05T08:00:00Z' }
            @{ Pim = 'Add eligible member to role in PIM completed (permanent)'; Plain = 'Add eligible member to role'; Text = 'Made eligible for privileged role: Global Administrator, permanently, through PIM' }
            @{ Pim = 'Add eligible member to role in PIM completed (timebound)'; Plain = 'Add eligible member to role'; Text = 'Made eligible for privileged role: Global Administrator, for a limited time, through PIM' }
        ) {
            $rows = Get-RoleRow (New-RoleEvent $Plain '09:15:01' -By 'MS-PIM'), (New-RoleEvent $Pim '09:15:03' -Until $Until)
            $rows.Count | Should -Be 1
            $rows[0].Actor | Should -Be 'boss@contoso.com'
            $rows[0].Target | Should -Be 'new.admin@contoso.com'
            $rows[0].Detail | Should -Be $Text
        }

        It 'shows an assignment outside PIM once' {
            $plain = New-RoleEvent 'Add member to role' '09:15:00'
            $outside = New-RoleEvent 'Add member to role outside of PIM (permanent)' '09:16:15'
            $rows = Get-RoleRow $plain, $outside
            $rows.Count | Should -Be 1
            $rows[0].Activity | Should -Be 'Add member to role'
            (Get-RoleRow $outside).Detail | Should -Be 'Added to privileged role: Global Administrator, permanently and outside PIM'
        }

        It 'leaves out activations, and keeps a PIM event that nothing explains' {
            $plain = New-RoleEvent 'Add member to role' '09:15:01' -By 'MS-PIM'
            Get-RoleRow $plain, (New-RoleEvent 'Add member to role completed (PIM activation)' '09:15:03' -By 'new.admin@contoso.com') | Should -BeNullOrEmpty
            (Get-RoleRow $plain).Detail | Should -BeLike '*PIM wrote this, and the log does not show who asked for it'
        }

        It 'does not pair events of another <_>' -ForEach 'role', 'member', 'hour' {
            $plain = New-RoleEvent 'Add member to role' '09:15:01' -By 'MS-PIM'
            $other = switch ($_) {
                'role' { New-RoleEvent 'Add member to role in PIM completed (permanent)' '09:15:03' -Role 'User Administrator' }
                'member' { New-RoleEvent 'Add member to role in PIM completed (permanent)' '09:15:03' -Member 'someone' }
                'hour' { New-RoleEvent 'Add member to role in PIM completed (permanent)' '10:15:03' }
            }
            (Get-RoleRow $plain, $other).Count | Should -Be 2
        }

        It 'leaves out PIM for groups, failed requests and roles with little access' {
            $name = 'Add member to role in PIM completed (permanent)'
            Get-RoleRow (New-RoleEvent $name '09:15:03' -Category 'GroupManagement'), (New-RoleEvent $name '09:15:03' -Result 'failure'),
                (New-RoleEvent $name '09:15:03' -Role 'Message Center Reader') | Should -BeNullOrEmpty
        }
    }

    Context 'when audit queries are refused' {
        BeforeAll {
            Mock Invoke-MgGraphRequest { New-SkuResponse -Plans 'AAD_PREMIUM' } -ParameterFilter { $Uri -match 'subscribedSkus' }
            Mock Invoke-MgGraphRequest { throw 'Response status code does not indicate success: 403 (Forbidden).' } -ParameterFilter { $Uri -match 'directoryAudits' }
            $script:results = @(& $script:collectorPath -Scope Directory 3>$null)
        }

        It 'should report Unknown for every directory check and never Pass' {
            $script:results.Count | Should -Be 8
            @($script:results | Where-Object Status -eq 'Unknown').Count | Should -Be 8
        }

        It 'should name the failed query in Limitations' {
            $script:results[0].Limitations | Should -Match "Audit query for 'Consent to application' failed"
        }

        It 'should carry no confidence when nothing could be examined' {
            @($script:results | Where-Object { $null -ne $_.Confidence }).Count | Should -Be 0
        }
    }

    Context 'when only one of several audit queries fails' {
        BeforeAll {
            Mock Invoke-MgGraphRequest { New-SkuResponse -Plans 'AAD_PREMIUM' } -ParameterFilter { $Uri -match 'subscribedSkus' }
            Mock Invoke-MgGraphRequest { @{ value = @() } } -ParameterFilter { $Uri -match 'directoryAudits' }
            Mock Invoke-MgGraphRequest { throw '403 (Forbidden)' } -ParameterFilter { $Uri -match [regex]::Escape([uri]::EscapeDataString("activityDisplayName eq 'Add eligible member to role'")) }
            $script:results = @(& $script:collectorPath -Scope Directory 3>$null)
        }

        It 'should report Unknown for the affected check only' {
            (Get-Finding -Results $script:results -Setting 'Members added to privileged roles').Status | Should -Be 'Unknown'
            (Get-Finding -Results $script:results -Setting 'Consent grants for high-impact permissions').Status | Should -Be 'Pass'
        }
    }
}

Describe 'Get-CompromiseIndicators tampering indicators' {
    BeforeAll {
        function New-SkuResponse {
            @{ value = @(@{ capabilityStatus = 'Enabled'; servicePlans = @(@{ servicePlanName = 'AAD_PREMIUM' }) }) }
        }

        function New-FilterPattern {
            param([string]$Filter)
            [regex]::Escape([uri]::EscapeDataString($Filter))
        }

        function New-AuditRecord {
            param(
                [string]$Activity, [string]$Category = 'DirectoryManagement', [string]$Time = '2026-11-10T09:15:00Z',
                [string]$ActorUpn = 'admin@contoso.com', [string]$ActorId = 'actor-id',
                [string]$TargetUpn = '', [string]$TargetId = 'target-id', [string]$TargetName = 'Target',
                [hashtable[]]$Modified = @(), [string]$Result = 'success', [string]$ResultReason = ''
            )
            @{
                activityDateTime    = $Time
                activityDisplayName = $Activity
                category            = $Category
                result              = $Result
                resultReason        = $ResultReason
                initiatedBy         = @{ user = @{ userPrincipalName = $ActorUpn; id = $ActorId; ipAddress = '203.0.113.7' } }
                targetResources     = @(@{ displayName = $TargetName; userPrincipalName = $TargetUpn; id = $TargetId; modifiedProperties = $Modified })
            }
        }

        function New-CaPolicyJson {
            param([string]$State = 'enabled', [string[]]$ExcludeUsers = @(), [string[]]$ExcludeGroups = @())
            @{
                id = 'policy-1'; displayName = 'Require MFA'; state = $State
                conditions = @{
                    users        = @{ includeUsers = @('All'); excludeUsers = $ExcludeUsers; excludeGroups = $ExcludeGroups }
                    applications = @{ includeApplications = @('All'); excludeApplications = @() }
                }
            } | ConvertTo-Json -Depth 8 -Compress
        }

        function Get-Evidence {
            param([object]$Finding)
            "$($Finding.Evidence)" | ConvertFrom-Json
        }

        Mock Invoke-MgGraphRequest { New-SkuResponse } -ParameterFilter { $Uri -match 'subscribedSkus' }
    }

    Context 'federation changes' {
        BeforeAll {
            Mock Invoke-MgGraphRequest { @{ value = @() } } -ParameterFilter { $Uri -match 'directoryAudits' }
            Mock Invoke-MgGraphRequest {
                @{ value = @(New-AuditRecord -Activity 'Set domain authentication' -TargetName 'contoso.com' -Modified @(
                            @{ displayName = 'LiveType'; oldValue = '"Managed"'; newValue = '"Federated"' }
                        )) }
            } -ParameterFilter { $Uri -match (New-FilterPattern "activityDisplayName eq 'Set domain authentication'") }
            Mock Invoke-MgGraphRequest {
                @{ value = @(New-AuditRecord -Activity 'Set federation settings on domain' -TargetName 'contoso.com' -Result 'failure') }
            } -ParameterFilter { $Uri -match (New-FilterPattern "activityDisplayName eq 'Set federation settings on domain'") }
            $script:finding = Get-Finding -Results @(& $script:collectorPath -Scope Directory) -Setting 'Domain federation or authentication changes'
        }

        It 'should warn on a successful domain authentication change and ignore a failed attempt' {
            $evidence = Get-Evidence -Finding $script:finding
            $script:finding.Status | Should -Be 'Warning'
            $evidence.total | Should -Be 1
            $evidence.events[0].Target | Should -Be 'contoso.com'
            $evidence.events[0].Detail | Should -Match 'Domain authentication changed \(LiveType\)'
        }
    }

    Context 'Conditional Access changes' {
        BeforeAll {
            Mock Invoke-MgGraphRequest { @{ value = @() } } -ParameterFilter { $Uri -match 'directoryAudits' }
            Mock Invoke-MgGraphRequest {
                @{ value = @(
                        # Disabled: flagged.
                        (New-AuditRecord -Activity 'Update conditional access policy' -Category 'Policy' -TargetName 'Require MFA' -Modified @(
                            @{ displayName = 'ConditionalAccessPolicy'; oldValue = (New-CaPolicyJson); newValue = (New-CaPolicyJson -State 'disabled') }
                        )),
                        # Exclusion added, activity in a different letter case: flagged.
                        (New-AuditRecord -Activity 'Update Conditional Access policy' -Category 'Policy' -TargetName 'Block legacy auth' -Modified @(
                            @{ displayName = 'ConditionalAccessPolicy'; oldValue = (New-CaPolicyJson -ExcludeUsers @('breakglass-id')); newValue = (New-CaPolicyJson -ExcludeUsers @('breakglass-id', 'attacker-id')) }
                        )),
                        # Value wrapped in a JSON string, exclusion removed: not flagged.
                        (New-AuditRecord -Activity 'Update conditional access policy' -Category 'Policy' -TargetName 'Tightened' -Modified @(
                            @{ displayName = 'ConditionalAccessPolicy'; oldValue = ((New-CaPolicyJson -ExcludeGroups @('g1')) | ConvertTo-Json); newValue = ((New-CaPolicyJson) | ConvertTo-Json) }
                        )),
                        # Unreadable change: surfaced.
                        (New-AuditRecord -Activity 'Update conditional access policy' -Category 'Policy' -TargetName 'Opaque' -Modified @(
                            @{ displayName = 'Something'; oldValue = '"a"'; newValue = '"b"' }
                        )),
                        (New-AuditRecord -Activity 'Delete conditional access policy' -Category 'Policy' -TargetName 'Require compliant device'),
                        # Unrelated policy activity: ignored.
                        (New-AuditRecord -Activity 'Update named location' -Category 'Policy' -TargetName 'Office')
                    ) }
            } -ParameterFilter { $Uri -match (New-FilterPattern "category eq 'Policy'") }
            $script:finding = Get-Finding -Results @(& $script:collectorPath -Scope Directory) -Setting 'Conditional Access policies weakened'
            $script:evidence = Get-Evidence -Finding $script:finding
        }

        It 'should warn' {
            $script:finding.Status | Should -Be 'Warning'
        }

        It 'should flag disabled, newly excluded, unreadable and deleted policies only' {
            $script:evidence.total | Should -Be 4
            $script:evidence.events.Target | Should -Be @('Require MFA', 'Block legacy auth', 'Opaque', 'Require compliant device')
        }

        It 'should describe what changed' {
            $script:evidence.events[0].Detail | Should -Match 'policy turned off'
            $script:evidence.events[1].Detail | Should -Match 'excludeUsers: attacker-id'
            $script:evidence.events[1].Detail | Should -Not -Match 'breakglass-id'
            $script:evidence.events[2].Detail | Should -Match 'could not be read'
            $script:evidence.events[3].Detail | Should -Match 'deleted'
        }
    }

    Context 'authentication method changes' {
        BeforeAll {
            Mock Invoke-MgGraphRequest { @{ value = @() } } -ParameterFilter { $Uri -match 'directoryAudits' }
            Mock Invoke-MgGraphRequest {
                @{ value = @(
                        (New-AuditRecord -Activity 'Admin registered security info' -Category 'UserManagement' -TargetUpn 'cfo@contoso.com' -TargetName 'CFO' -ResultReason 'Admin registered phone method for user'),
                        # Takes access away (#1448): not flagged.
                        (New-AuditRecord -Activity 'Admin registered security info' -Category 'UserManagement' -TargetUpn 'leaver@contoso.com' -TargetName 'Leaver' -ResultReason 'Admin cleared all app passwords for user')
                    ) }
            } -ParameterFilter { $Uri -match (New-FilterPattern "activityDisplayName eq 'Admin registered security info'") }
            Mock Invoke-MgGraphRequest {
                @{ value = @(
                        (New-AuditRecord -Activity 'Reset user password' -Category 'UserManagement' -Time '2026-11-10T08:00:00Z' -ActorUpn 'helpdesk@contoso.com' -ActorId 'hd-id' -TargetUpn 'ap.clerk@contoso.com' -TargetId 'ap-id'),
                        # Self-service reset: not an admin reset.
                        (New-AuditRecord -Activity 'Reset user password' -Category 'UserManagement' -Time '2026-11-10T08:00:00Z' -ActorUpn 'self@contoso.com' -ActorId 'self-id' -TargetUpn 'self@contoso.com' -TargetId 'self-id')
                    ) }
            } -ParameterFilter { $Uri -match (New-FilterPattern "activityDisplayName eq 'Reset user password'") }
            Mock Invoke-MgGraphRequest {
                @{ value = @(
                        # Two hours after a help-desk reset: flagged.
                        (New-AuditRecord -Activity 'User registered security info' -Category 'UserManagement' -Time '2026-11-10T10:00:00Z' -ActorUpn 'ap.clerk@contoso.com' -ActorId 'ap-id' -TargetUpn 'ap.clerk@contoso.com' -TargetId 'ap-id' -ResultReason 'User registered Authenticator App with Notification and Code'),
                        # After a self-service reset: not flagged.
                        (New-AuditRecord -Activity 'User registered security info' -Category 'UserManagement' -Time '2026-11-10T09:00:00Z' -ActorUpn 'self@contoso.com' -ActorId 'self-id' -TargetUpn 'self@contoso.com' -TargetId 'self-id'),
                        # Registered by a different account: flagged.
                        (New-AuditRecord -Activity 'User registered security info' -Category 'UserManagement' -ActorUpn 'intruder@contoso.com' -ActorId 'x-id' -TargetUpn 'ceo@contoso.com' -TargetId 'ceo-id'),
                        # Ordinary self registration: not flagged.
                        (New-AuditRecord -Activity 'User registered security info' -Category 'UserManagement' -ActorUpn 'new.hire@contoso.com' -ActorId 'nh-id' -TargetUpn 'new.hire@contoso.com' -TargetId 'nh-id'),
                        # Failed registration: not flagged.
                        (New-AuditRecord -Activity 'User registered security info' -Category 'UserManagement' -ActorUpn 'mallory@contoso.com' -ActorId 'm-id' -TargetUpn 'bob@contoso.com' -TargetId 'b-id' -Result 'failure')
                    ) }
            } -ParameterFilter { $Uri -match (New-FilterPattern "activityDisplayName eq 'User registered security info'") }
            $script:finding = Get-Finding -Results @(& $script:collectorPath -Scope Directory) -Setting 'Authentication methods registered by another account or after an admin reset'
            $script:evidence = Get-Evidence -Finding $script:finding
        }

        It 'should warn on admin registration, registration by another account and registration after an admin reset' {
            $script:finding.Status | Should -Be 'Warning'
            $script:evidence.total | Should -Be 3
            $script:evidence.events.Target | Should -Be @('cfo@contoso.com', 'ap.clerk@contoso.com', 'ceo@contoso.com')
        }

        It 'should explain each hit' {
            $script:evidence.events[0].Detail | Should -Match 'by an administrator \(Admin registered phone method for user\)'
            $script:evidence.events[1].Detail | Should -Match '2 hour\(s\) after helpdesk@contoso.com reset the password'
            $script:evidence.events[2].Detail | Should -Match 'by another account'
        }
    }

    Context 'partner and cross-tenant changes' {
        BeforeAll {
            Mock Invoke-MgGraphRequest { @{ value = @() } } -ParameterFilter { $Uri -match 'directoryAudits' }
            Mock Invoke-MgGraphRequest {
                @{ value = @(New-AuditRecord -Activity 'Add partner to company' -TargetName 'Fabrikam Services') }
            } -ParameterFilter { $Uri -match (New-FilterPattern "activityDisplayName eq 'Add partner to company'") }
            Mock Invoke-MgGraphRequest {
                @{ value = @(
                        (New-AuditRecord -Activity 'Add a partner to cross-tenant access setting' -Category 'CrossTenantAccessSettings' -TargetName 'tenant-a'),
                        (New-AuditRecord -Activity 'Delete partner specific cross-tenant access setting' -Category 'CrossTenantAccessSettings' -TargetName 'tenant-b')
                    ) }
            } -ParameterFilter { $Uri -match (New-FilterPattern "category eq 'CrossTenantAccessSettings'") }
            Mock Invoke-MgGraphRequest {
                @{ value = @(New-AuditRecord -Activity 'Create a partner cross-tenant identity sync setting' -Category 'CrossTenantIdentitySyncSettings' -TargetName 'tenant-c') }
            } -ParameterFilter { $Uri -match (New-FilterPattern "category eq 'CrossTenantIdentitySyncSettings'") }
            $script:finding = Get-Finding -Results @(& $script:collectorPath -Scope Directory) -Setting 'Partner and cross-tenant access changes'
            $script:evidence = Get-Evidence -Finding $script:finding
        }

        It 'should flag partner additions and new or changed cross-tenant settings but not deletions' {
            $script:finding.Status | Should -Be 'Warning'
            $script:evidence.events.Target | Should -Be @('Fabrikam Services', 'tenant-a', 'tenant-c')
            $script:evidence.events[2].Detail | Should -Match 'provision users'
        }
    }

    Context 'when a category query fails' {
        BeforeAll {
            Mock Invoke-MgGraphRequest { @{ value = @() } } -ParameterFilter { $Uri -match 'directoryAudits' }
            Mock Invoke-MgGraphRequest { throw '403 (Forbidden)' } -ParameterFilter { $Uri -match (New-FilterPattern "category eq 'Policy'") }
            $script:results = @(& $script:collectorPath -Scope Directory 3>$null)
        }

        It 'should report Unknown for Conditional Access and name the query' {
            $finding = Get-Finding -Results $script:results -Setting 'Conditional Access policies weakened'
            $finding.Status | Should -Be 'Unknown'
            $finding.Limitations | Should -Match "Audit query for 'category Policy' failed"
        }

        It 'should leave the other tampering checks unaffected' {
            (Get-Finding -Results $script:results -Setting 'Partner and cross-tenant access changes').Status | Should -Be 'Pass'
        }
    }
}

Describe 'Get-CompromiseIndicators application owner indicator' {
    BeforeAll {
        function New-OwnerRecord {
            param([string]$Activity, [string]$Time, [string]$ActorUpn, [string]$ActorId, [hashtable[]]$Targets, [string]$Result = 'success')
            @{
                activityDateTime    = $Time
                activityDisplayName = $Activity
                result              = $Result
                initiatedBy         = @{ user = @{ userPrincipalName = $ActorUpn; id = $ActorId; ipAddress = '203.0.113.7' } }
                targetResources     = $Targets
            }
        }

        Mock Invoke-MgGraphRequest { @{ value = @(@{ capabilityStatus = 'Enabled'; servicePlans = @(@{ servicePlanName = 'AAD_PREMIUM' }) }) } } -ParameterFilter { $Uri -match 'subscribedSkus' }
        Mock Invoke-MgGraphRequest { @{ value = @() } } -ParameterFilter { $Uri -match 'directoryAudits' }
        Mock Invoke-MgGraphRequest {
            @{ value = @(
                    # Creator entry written when dev registers MyApp: expected, not listed.
                    (New-OwnerRecord -Activity 'Add owner to application' -Time '2026-11-10T10:01:00Z' -ActorUpn 'dev@contoso.com' -ActorId 'dev-id' -Targets @(
                        @{ type = 'User'; userPrincipalName = 'dev@contoso.com'; id = 'dev-id' }, @{ type = 'Application'; displayName = 'MyApp'; id = 'app-1' })),
                    # Another account added as owner of an existing app: listed.
                    (New-OwnerRecord -Activity 'Add owner to application' -Time '2026-11-11T10:00:00Z' -ActorUpn 'admin@contoso.com' -ActorId 'admin-id' -Targets @(
                        @{ type = 'User'; userPrincipalName = 'intruder@contoso.com'; id = 'intruder-id' }, @{ type = 'Application'; displayName = 'Payroll Sync'; id = 'app-2' })),
                    # Failed attempt: ignored.
                    (New-OwnerRecord -Activity 'Add owner to application' -Time '2026-11-12T10:00:00Z' -ActorUpn 'admin@contoso.com' -ActorId 'admin-id' -Result 'failure' -Targets @(
                        @{ type = 'User'; userPrincipalName = 'x@contoso.com'; id = 'x-id' }, @{ type = 'Application'; displayName = 'Other'; id = 'app-3' }))
                )
            }
        } -ParameterFilter { $Uri -match [regex]::Escape([uri]::EscapeDataString("activityDisplayName eq 'Add owner to application'")) }
        Mock Invoke-MgGraphRequest {
            @{ value = @(New-OwnerRecord -Activity 'Add owner to service principal' -Time '2026-11-13T10:00:00Z' -ActorUpn 'admin@contoso.com' -ActorId 'admin-id' -Targets @(
                        @{ type = 'User'; userPrincipalName = 'helper@contoso.com'; id = 'helper-id' }, @{ type = 'ServicePrincipal'; displayName = 'Graph Mailer'; id = 'sp-1' })) }
        } -ParameterFilter { $Uri -match [regex]::Escape([uri]::EscapeDataString("activityDisplayName eq 'Add owner to service principal'")) }
        Mock Invoke-MgGraphRequest {
            @{ value = @(New-OwnerRecord -Activity 'Add application' -Time '2026-11-10T10:00:30Z' -ActorUpn 'dev@contoso.com' -ActorId 'dev-id' -Targets @(
                        @{ type = 'Application'; displayName = 'MyApp'; id = 'app-1' })) }
        } -ParameterFilter { $Uri -match [regex]::Escape([uri]::EscapeDataString("activityDisplayName eq 'Add application'")) }

        $script:finding = Get-Finding -Results @(& $script:collectorPath -Scope Directory) -Setting 'Owners added to applications and service principals'
        $script:evidence = "$($script:finding.Evidence)" | ConvertFrom-Json
    }

    It 'should warn on owners added by another account' {
        $script:finding.Status | Should -Be 'Warning'
        $script:evidence.total | Should -Be 2
    }

    It 'should leave out the creator entry and failed attempts' {
        $script:evidence.events.Detail | Should -Be @(
            "Added intruder@contoso.com as owner of application 'Payroll Sync'"
            "Added helper@contoso.com as owner of service principal 'Graph Mailer'"
        )
    }

    It 'should report the actor' {
        $script:evidence.events[0].Actor | Should -Be 'admin@contoso.com'
    }
}

Describe 'Get-CompromiseIndicators application owner wording' {
    BeforeAll {
        function New-Modified {
            param([string]$Name, [string]$Value)
            @{ displayName = $Name; oldValue = $null; newValue = '"' + $Value + '"' }
        }

        Mock Invoke-MgGraphRequest { @{ value = @(@{ capabilityStatus = 'Enabled'; servicePlans = @(@{ servicePlanName = 'AAD_PREMIUM' }) }) } } -ParameterFilter { $Uri -match 'subscribedSkus' }
        Mock Invoke-MgGraphRequest { @{ value = @() } } -ParameterFilter { $Uri -match 'directoryAudits' }
        Mock Invoke-MgGraphRequest {
            @{ value = @(
                    # The application target carries only its id; the name is in modifiedProperties.
                    @{
                        activityDateTime    = [datetime]::new(2026, 11, 11, 10, 0, 0, [System.DateTimeKind]::Utc)
                        activityDisplayName = 'Add owner to application'
                        result              = 'success'
                        initiatedBy         = @{ user = @{ userPrincipalName = 'admin@contoso.com'; id = 'admin-id'; ipAddress = '203.0.113.7' } }
                        targetResources     = @(
                            @{ type = 'User'; userPrincipalName = 'intruder@contoso.com'; id = 'intruder-id'; modifiedProperties = @(
                                    (New-Modified -Name 'Application.ObjectID' -Value 'app-2'),
                                    (New-Modified -Name 'Application.DisplayName' -Value 'Payroll Sync')) },
                            @{ type = 'Application'; id = 'app-2' })
                    },
                    # A user who adds themselves.
                    @{
                        activityDateTime    = '2026-11-12T10:00:00Z'
                        activityDisplayName = 'Add owner to application'
                        result              = 'success'
                        initiatedBy         = @{ user = @{ userPrincipalName = 'dev@contoso.com'; id = 'dev-id'; ipAddress = '203.0.113.8' } }
                        targetResources     = @(
                            @{ type = 'User'; userPrincipalName = 'dev@contoso.com'; id = 'dev-id' },
                            @{ type = 'Application'; displayName = 'Expense Bot'; id = 'app-9' })
                    }
                ) }
        } -ParameterFilter { $Uri -match [regex]::Escape([uri]::EscapeDataString("activityDisplayName eq 'Add owner to application'")) }
        Mock Invoke-MgGraphRequest {
            @{ value = @(
                    # An app makes its own service principal an owner; the owner name is its SPN list.
                    @{
                        activityDateTime    = '2026-11-13T10:00:00Z'
                        activityDisplayName = 'Add owner to service principal'
                        result              = 'success'
                        initiatedBy         = @{ app = @{ displayName = 'Provisioning Sync'; servicePrincipalId = 'sp-owner' } }
                        targetResources     = @(
                            @{ type = 'ServicePrincipal'; displayName = '11111111-2222-3333-4444-555555555555,api://contoso/sync'; id = 'sp-owner' },
                            @{ type = 'ServicePrincipal'; displayName = 'Provisioning Sync'; id = 'sp-target'; modifiedProperties = @(
                                    (New-Modified -Name 'ServicePrincipal.ObjectID' -Value 'sp-target'),
                                    (New-Modified -Name 'ServicePrincipal.DisplayName' -Value 'Provisioning Sync')) })
                    }
                ) }
        } -ParameterFilter { $Uri -match [regex]::Escape([uri]::EscapeDataString("activityDisplayName eq 'Add owner to service principal'")) }

        $script:finding = Get-Finding -Results @(& $script:collectorPath -Scope Directory) -Setting 'Owners added to applications and service principals'
        $script:raw = "$($script:finding.Evidence)"
        $script:evidence = $script:raw | ConvertFrom-Json -DateKind String
    }

    It 'should name the application from the modified properties' {
        $script:evidence.events[0].Detail | Should -Be "Added intruder@contoso.com as owner of application 'Payroll Sync'"
        $script:evidence.events[0].Target | Should -Be "application 'Payroll Sync'"
    }

    It 'should say when an account added itself' {
        $script:evidence.events[1].Detail | Should -Be "Added themselves as owner of application 'Expense Bot'"
    }

    It 'should name a service principal owner instead of calling it unidentified' {
        $script:evidence.events[2].Detail | Should -Be "Added themselves as owner of service principal 'Provisioning Sync'"
        $script:raw | Should -Not -Match 'could not be identified'
    }

    It 'should write times as ISO 8601 UTC' {
        $script:raw | Should -Match '"Time":"2026-11-11T10:00:00Z"'
    }
}

Describe 'Get-CompromiseIndicators Identity Protection indicators' {
    BeforeAll {
        function New-P2SkuResponse {
            param([bool]$P2)
            $plan = if ($P2) { 'AAD_PREMIUM_P2' } else { 'AAD_PREMIUM' }
            @{ value = @(@{ capabilityStatus = 'Enabled'; servicePlans = @(@{ servicePlanName = $plan }) }) }
        }
    }

    Context 'when risky users, service principals and detections are present' {
        BeforeAll {
            Mock Invoke-MgGraphRequest { New-P2SkuResponse -P2 $true } -ParameterFilter { $Uri -match 'subscribedSkus' }
            Mock Invoke-MgGraphRequest {
                @{ value = @(
                        @{ userPrincipalName = 'ceo@contoso.com'; riskState = 'confirmedCompromised'; riskLevel = 'high'; riskDetail = 'adminConfirmedUserCompromised'; riskLastUpdatedDateTime = '2026-11-20T08:00:00Z' }
                        @{ userPrincipalName = 'mid@contoso.com'; riskState = 'atRisk'; riskLevel = 'medium'; riskDetail = 'none' }
                        @{ userPrincipalName = 'low@contoso.com'; riskState = 'atRisk'; riskLevel = 'low' }
                    )
                }
            } -ParameterFilter { $Uri -match 'riskyUsers' }
            Mock Invoke-MgGraphRequest {
                @{ value = @(
                        @{ displayName = 'Legacy Sync'; appId = 'app-id-1'; riskState = 'atRisk'; riskLevel = 'medium' }
                        @{ displayName = 'Quiet Dev App'; appId = 'app-id-2'; riskState = 'atRisk'; riskLevel = 'low' }
                    )
                }
            } -ParameterFilter { $Uri -match 'riskyServicePrincipals' }
            Mock Invoke-MgGraphRequest {
                @{ value = @(
                        @{ riskEventType = 'anomalousToken'; riskLevel = 'medium'; riskState = 'atRisk'; userPrincipalName = 'cfo@contoso.com'; ipAddress = '198.51.100.4'; location = @{ city = 'Lagos'; countryOrRegion = 'NG' }; detectedDateTime = '2026-11-21T08:00:00Z' }
                        @{ riskEventType = 'unfamiliarFeatures'; riskLevel = 'low'; riskState = 'atRisk'; userPrincipalName = 'a@contoso.com' }
                        @{ riskEventType = 'impossibleTravel'; riskLevel = 'high'; riskState = 'dismissed'; userPrincipalName = 'b@contoso.com' }
                        @{ riskEventType = 'maliciousIPAddress'; riskLevel = 'high'; riskState = 'atRisk'; userPrincipalName = 'c@contoso.com' }
                    )
                }
            } -ParameterFilter { $Uri -match 'riskDetections' }
            $script:results = @(& $script:collectorPath -Scope IdentityRisk -LookbackDays 30)
        }

        It 'should emit the three Identity Protection checks' {
            $script:results.CheckId | Should -Be @('IOC-RISKYUSER-001.1', 'IOC-RISKYSP-001.1', 'IOC-RISKEVENT-001.1')
        }

        It 'should fail when a user is confirmed compromised and skip low-risk users' {
            $finding = Get-Finding -Results $script:results -Setting 'Users at risk or confirmed compromised'
            $finding.Status | Should -Be 'Fail'
            ("$($finding.Evidence)" | ConvertFrom-Json).events.Target | Should -Be @('ceo@contoso.com', 'mid@contoso.com')
        }

        It 'should warn on a service principal at risk' {
            $finding = Get-Finding -Results $script:results -Setting 'Service principals at risk or confirmed compromised'
            $finding.Status | Should -Be 'Warning'
            $evidence = "$($finding.Evidence)" | ConvertFrom-Json
            $evidence.events[0].Detail | Should -Match 'app ID app-id-1'
        }

        It 'should leave out low-risk service principals, as for users' {
            $finding = Get-Finding -Results $script:results -Setting 'Service principals at risk or confirmed compromised'
            ("$($finding.Evidence)" | ConvertFrom-Json).events.Target | Should -Be @('Legacy Sync')
        }

        It 'should report full confidence when every query succeeded' {
            @($script:results | ForEach-Object { $_.Confidence }) | Should -Be @(1.0, 1.0, 1.0)
        }

        It 'should list token theft at any level and high risk, but not dismissed or low detections' {
            $finding = Get-Finding -Results $script:results -Setting 'High-risk and token-theft risk detections'
            $evidence = "$($finding.Evidence)" | ConvertFrom-Json
            $finding.Status | Should -Be 'Warning'
            $evidence.events.Target | Should -Be @('cfo@contoso.com', 'c@contoso.com')
            $evidence.events[0].Detail | Should -Match 'anomalousToken.*Lagos, NG'
            $evidence.events[0].IpAddress | Should -Be '198.51.100.4'
        }

        It 'should filter detections by date and risky users by state on the server' {
            Should -Invoke Invoke-MgGraphRequest -Times 1 -Exactly -Scope Context -ParameterFilter { $Uri -match 'riskDetections' -and $Uri -match 'detectedDateTime' }
            Should -Invoke Invoke-MgGraphRequest -Times 1 -Exactly -Scope Context -ParameterFilter { $Uri -match 'riskyUsers' -and $Uri -match 'confirmedCompromised' }
        }
    }

    Context 'when the tenant has no Entra ID P2 licence' {
        BeforeAll {
            Mock Invoke-MgGraphRequest { New-P2SkuResponse -P2 $false } -ParameterFilter { $Uri -match 'subscribedSkus' }
            Mock Invoke-MgGraphRequest { @{ value = @() } } -ParameterFilter { $Uri -match 'identityProtection' }
            $script:results = @(& $script:collectorPath -Scope IdentityRisk)
        }

        It 'should report risky users and detections as NotLicensed without querying them' {
            (Get-Finding -Results $script:results -Setting 'Users at risk or confirmed compromised').Status | Should -Be 'NotLicensed'
            (Get-Finding -Results $script:results -Setting 'High-risk and token-theft risk detections').Status | Should -Be 'NotLicensed'
            Should -Invoke Invoke-MgGraphRequest -Times 0 -Exactly -Scope Context -ParameterFilter { $Uri -match 'riskyUsers|riskDetections' }
        }

        It 'should still check service principals, which do not need P2' {
            (Get-Finding -Results $script:results -Setting 'Service principals at risk or confirmed compromised').Status | Should -Be 'Pass'
        }
    }

    Context 'when the Identity Protection scopes were not granted' {
        BeforeAll {
            Mock Invoke-MgGraphRequest { New-P2SkuResponse -P2 $true } -ParameterFilter { $Uri -match 'subscribedSkus' }
            Mock Invoke-MgGraphRequest { throw 'Response status code does not indicate success: 403 (Forbidden).' } -ParameterFilter { $Uri -match 'identityProtection' }
            $script:results = @(& $script:collectorPath -Scope IdentityRisk 3>$null)
        }

        It 'should report Unknown for every check, never Pass, and name the permission' {
            $script:results.Count | Should -Be 3
            @($script:results | Where-Object Status -eq 'Unknown').Count | Should -Be 3
            (Get-Finding -Results $script:results -Setting 'Users at risk or confirmed compromised').PermissionRequired | Should -Be 'IdentityRiskyUser.Read.All'
            (Get-Finding -Results $script:results -Setting 'Users at risk or confirmed compromised').Limitations | Should -Match 'Query for risky users failed'
        }
    }
}

Describe 'Get-CompromiseIndicators audit logging indicator' {
    BeforeAll {
        function New-UalRecord {
            param([string]$Operation, [hashtable[]]$Parameters, [int]$ResultCount, [string]$ResultStatus = 'True')
            [PSCustomObject]@{
                ResultCount = $ResultCount
                AuditData   = (@{
                        Operation    = $Operation
                        UserId       = 'admin@contoso.com'
                        ClientIP     = '203.0.113.9'
                        CreationTime = '2026-11-15T02:00:00'
                        ResultStatus = $ResultStatus
                        ObjectId     = 'object'
                        Parameters   = $Parameters
                    } | ConvertTo-Json -Depth 5 -Compress)
            }
        }
    }

    Context 'when audit logging was switched off in the window' {
        BeforeAll {
            $script:auditPages = 0
            Mock Search-UnifiedAuditLog {
                # The service returns records until a page comes back empty.
                if ($script:auditPages++ -gt 0) { return }
                @(
                    (New-UalRecord -ResultCount 6 -Operation 'Set-AdminAuditLogConfig' -Parameters @(@{ Name = 'UnifiedAuditLogIngestionEnabled'; Value = 'False' }))
                    (New-UalRecord -ResultCount 6 -Operation 'Set-OrganizationConfig' -Parameters @(@{ Name = 'AuditDisabled'; Value = 'True' }))
                    (New-UalRecord -ResultCount 6 -Operation 'Set-Mailbox' -Parameters @(@{ Name = 'Identity'; Value = 'cfo' }, @{ Name = 'AuditEnabled'; Value = 'False' }))
                    (New-UalRecord -ResultCount 6 -Operation 'Set-Mailbox' -Parameters @(@{ Name = 'Identity'; Value = 'clerk' }, @{ Name = 'AuditEnabled'; Value = 'True' }))
                    (New-UalRecord -ResultCount 6 -Operation 'Set-MailboxAuditBypassAssociation' -Parameters @(@{ Name = 'Identity'; Value = 'svc-backup' }, @{ Name = 'AuditBypassEnabled'; Value = 'True' }))
                    (New-UalRecord -ResultCount 6 -ResultStatus 'False' -Operation 'Set-Mailbox' -Parameters @(@{ Name = 'Identity'; Value = 'ceo' }, @{ Name = 'AuditEnabled'; Value = 'False' }))
                )
            }
            $script:finding = Get-Finding -Results @(& $script:collectorPath -Scope AuditLog) -Setting 'Audit logging switched off or bypassed'
            $script:evidence = "$($script:finding.Evidence)" | ConvertFrom-Json
        }

        It 'should fail and examine every record' {
            $script:finding.Status | Should -Be 'Fail'
            $script:finding.CurrentValue | Should -Match 'examined 6 of 6 audit records'
        }

        It 'should list each switch-off, and not audit being turned on or failed attempts' {
            $script:evidence.events.Target | Should -Be @('organisation', 'organisation', 'cfo', 'svc-backup')
            $script:evidence.events[0].Detail | Should -Be 'Unified audit log ingestion switched off'
            $script:evidence.events[3].Detail | Should -Match 'bypass'
            $script:evidence.events[0].Actor | Should -Be 'admin@contoso.com'
        }

        It 'should search Exchange admin records for the audit cmdlets only' {
            Should -Invoke Search-UnifiedAuditLog -Times 2 -Exactly -Scope Context -ParameterFilter {
                $RecordType -eq 'ExchangeAdmin' -and $SessionCommand -eq 'ReturnLargeSet' -and ($Operations -contains 'Set-AdminAuditLogConfig')
            }
        }
    }

    Context 'when nothing matches' {
        BeforeAll {
            Mock Search-UnifiedAuditLog { @() }
            $script:finding = Get-Finding -Results @(& $script:collectorPath -Scope AuditLog) -Setting 'Audit logging switched off or bypassed'
        }

        It 'should pass and state that later events may be missing' {
            $script:finding.Status | Should -Be 'Pass'
            $script:finding.Limitations | Should -Match 'later events are not recorded'
        }
    }

    Context 'when the search fails' {
        BeforeAll {
            Mock Search-UnifiedAuditLog { throw 'The term is not recognised' }
            $script:finding = Get-Finding -Results @(& $script:collectorPath -Scope AuditLog) -Setting 'Audit logging switched off or bypassed'
        }

        It 'should report Unknown with the reason' {
            $script:finding.Status | Should -Be 'Unknown'
            $script:finding.Limitations | Should -Match 'Unified audit log search failed'
        }
    }

    Context 'when the search matches more records than one search can return' {
        BeforeAll {
            Mock Search-UnifiedAuditLog { @(New-UalRecord -ResultCount 60000 -Operation 'Set-Mailbox' -Parameters @(@{ Name = 'AuditEnabled'; Value = 'True' })) }
            $script:finding = Get-Finding -Results @(& $script:collectorPath -Scope AuditLog) -Setting 'Audit logging switched off or bypassed'
        }

        It 'should report Unknown rather than Pass' {
            $script:finding.Status | Should -Be 'Unknown'
            $script:finding.Limitations | Should -Match 'shorter -CompromiseLookbackDays'
        }
    }
}

Describe 'Get-CompromiseIndicators directory event accuracy' {
    BeforeAll {
        Mock Invoke-MgGraphRequest { @{ value = @(@{ capabilityStatus = 'Enabled'; servicePlans = @(@{ servicePlanName = 'AAD_PREMIUM' }) }) } } -ParameterFilter { $Uri -match 'subscribedSkus' }
        Mock Invoke-MgGraphRequest { @{ value = @() } } -ParameterFilter { $Uri -match 'directoryAudits' }

        function New-UserEvent {
            param([string]$Activity, [object]$Time, [string]$ActorUpn, [string]$ActorId, [string]$TargetName = 'Target', [string]$TargetUpn = '', [string]$TargetId = 'target-id',
                [hashtable[]]$Modified = @(), [string]$ResultReason = '', [string]$IpAddress = '203.0.113.7')
            @{
                activityDateTime    = $Time
                activityDisplayName = $Activity
                result              = 'success'
                resultReason        = $ResultReason
                initiatedBy         = @{ user = @{ userPrincipalName = $ActorUpn; id = $ActorId; ipAddress = $IpAddress } }
                targetResources     = @(@{ displayName = $TargetName; userPrincipalName = $TargetUpn; id = $TargetId; modifiedProperties = $Modified })
            }
        }
        function New-AppEvent {
            param([string]$Activity, [object]$Time, [string]$AppName, [string]$AppId, [hashtable[]]$Targets)
            @{
                activityDateTime    = $Time
                activityDisplayName = $Activity
                result              = 'success'
                initiatedBy         = @{ app = @{ displayName = $AppName; servicePrincipalId = $AppId } }
                targetResources     = $Targets
            }
        }
        function New-FilterMatch { param([string]$Filter) [regex]::Escape([uri]::EscapeDataString($Filter)) }

        # Consent: a re-consent that adds one scope, the grant it writes a
        # minute later, a separate grant by another account, a re-consent
        # that adds nothing high-impact, and a tool that adds one grant daily (#1448).
        Mock Invoke-MgGraphRequest { @{ displayName = 'Partner Backup' } } -ParameterFilter { $Uri -match "servicePrincipals/33333333-" }
        Mock Invoke-MgGraphRequest {
            @{ value = @(
                    (New-UserEvent -Activity 'Consent to application' -Time '2026-11-10T09:00:00Z' -ActorUpn 'admin@contoso.com' -ActorId 'admin-id' -TargetName 'Report Tool' -Modified @(
                        @{ displayName = 'ConsentAction.Permissions'; newValue = '"[[Scope: Mail.Read User.Read]] => [[Scope: Mail.Read User.Read Files.Read.All]]"' })),
                    (New-UserEvent -Activity 'Consent to application' -Time '2026-11-11T09:00:00Z' -ActorUpn 'admin@contoso.com' -ActorId 'admin-id' -TargetName 'Report Tool' -Modified @(
                        @{ displayName = 'ConsentAction.Permissions'; newValue = '"[[Scope: Mail.Read Files.Read.All]] => [[Scope: Mail.Read Files.Read.All User.Read]]"' }))
                ) }
        } -ParameterFilter { $Uri -match (New-FilterMatch "activityDisplayName eq 'Consent to application'") }
        Mock Invoke-MgGraphRequest {
            @{ value = @(
                    (New-UserEvent -Activity 'Add delegated permission grant' -Time '2026-11-10T09:00:40Z' -ActorUpn 'admin@contoso.com' -ActorId 'admin-id' -TargetName 'Microsoft Graph' -Modified @(
                        @{ displayName = 'DelegatedPermissionGrant.Scope'; oldValue = '"Mail.Read User.Read"'; newValue = '"Mail.Read User.Read Files.Read.All"' })),
                    (New-UserEvent -Activity 'Add delegated permission grant' -Time '2026-11-12T09:00:00Z' -ActorUpn 'other@contoso.com' -ActorId 'other-id' -TargetName 'Microsoft Graph' -Modified @(
                        @{ displayName = 'DelegatedPermissionGrant.Scope'; oldValue = ''; newValue = '"Sites.Read.All"' }))
                ) + @(foreach ($day in 1..30) {
                        New-AppEvent -Activity 'Add delegated permission grant' -Time ('2026-11-{0:00}T04:00:00Z' -f $day) -AppName 'Partner Portal' -AppId 'portal-sp' -Targets @(
                            @{ type = 'ServicePrincipal'; displayName = 'Microsoft Graph'; id = 'graph-sp'; modifiedProperties = @(@{ displayName = 'DelegatedPermissionGrant.Scope'; oldValue = ''; newValue = '"Files.Read.All Contacts.Read"' }) }
                            @{ type = 'ServicePrincipal'; displayName = $null; id = '33333333-3333-3333-3333-333333333333' })
                    }) }
        } -ParameterFilter { $Uri -match (New-FilterMatch "activityDisplayName eq 'Add delegated permission grant'") }

        # Authentication methods: an application resets a password, then the
        # user signs up with several events. The registration time arrives as
        # a DateTime with no kind, as ConvertFrom-Json returns it.
        Mock Invoke-MgGraphRequest {
            @{ value = @(
                    (New-AppEvent -Activity 'Reset user password' -Time '2026-11-10T08:00:00Z' -AppName 'Onboarding Tool' -AppId 'tool-sp' -Targets @(
                        @{ type = 'User'; userPrincipalName = 'new.hire@contoso.com'; id = 'nh-id' })),
                    # The user's own self-service reset (#1230): not an admin reset.
                    (New-AppEvent -Activity 'Reset user password' -Time '2026-11-11T08:00:00Z' -AppName 'Microsoft password reset service' -AppId 'sspr-sp' -Targets @(
                        @{ type = 'User'; userPrincipalName = 'sspr.user@contoso.com'; id = 'sspr-id' }))
                ) }
        } -ParameterFilter { $Uri -match (New-FilterMatch "activityDisplayName eq 'Reset user password'") }
        Mock Invoke-MgGraphRequest {
            @{ value = @(
                    (New-UserEvent -Activity 'User registered security info' -Time ([datetime]::new(2026, 11, 10, 8, 30, 0)) -ActorUpn 'new.hire@contoso.com' -ActorId 'nh-id' -TargetUpn 'new.hire@contoso.com' -TargetId 'nh-id' -ResultReason 'User registered security info' -IpAddress '198.51.100.1'),
                    (New-UserEvent -Activity 'User registered security info' -Time '2026-11-10T08:30:05Z' -ActorUpn 'new.hire@contoso.com' -ActorId 'nh-id' -TargetUpn 'new.hire@contoso.com' -TargetId 'nh-id' -ResultReason 'User registered Fido2 Authentication Method' -IpAddress '198.51.100.2'),
                    (New-UserEvent -Activity 'User registered security info' -Time '2026-11-10T08:30:05Z' -ActorUpn 'new.hire@contoso.com' -ActorId 'nh-id' -TargetUpn 'new.hire@contoso.com' -TargetId 'nh-id' -ResultReason 'User registered Passkey' -IpAddress '198.51.100.1'),
                    (New-UserEvent -Activity 'User registered security info' -Time '2026-11-11T08:10:00Z' -ActorUpn 'sspr.user@contoso.com' -ActorId 'sspr-id' -TargetUpn 'sspr.user@contoso.com' -TargetId 'sspr-id' -ResultReason 'User registered Fido2 Authentication Method' -IpAddress '198.51.100.3')
                ) }
        } -ParameterFilter { $Uri -match (New-FilterMatch "activityDisplayName eq 'User registered security info'") }

        # Owners: an application creates a service principal and makes itself
        # its owner (expected), and later adds itself to one it did not create.
        Mock Invoke-MgGraphRequest {
            @{ value = @(New-AppEvent -Activity 'Add service principal' -Time '2026-11-10T10:00:00Z' -AppName 'Provisioning Sync' -AppId 'sync-sp' -Targets @(
                        @{ type = 'ServicePrincipal'; displayName = 'Tenant Widget'; id = 'sp-new' })) }
        } -ParameterFilter { $Uri -match (New-FilterMatch "activityDisplayName eq 'Add service principal'") }
        Mock Invoke-MgGraphRequest {
            @{ value = @(
                    (New-AppEvent -Activity 'Add owner to service principal' -Time '2026-11-10T10:00:20Z' -AppName 'Provisioning Sync' -AppId 'sync-sp' -Targets @(
                        @{ type = 'ServicePrincipal'; displayName = 'Provisioning Sync'; id = 'sync-sp' }, @{ type = 'ServicePrincipal'; displayName = 'Tenant Widget'; id = 'sp-new' })),
                    (New-AppEvent -Activity 'Add owner to service principal' -Time '2026-11-14T10:00:00Z' -AppName 'Provisioning Sync' -AppId 'sync-sp' -Targets @(
                        @{ type = 'ServicePrincipal'; displayName = 'Provisioning Sync'; id = 'sync-sp' }, @{ type = 'ServicePrincipal'; displayName = 'Billing Connector'; id = 'sp-old' }))
                ) }
        } -ParameterFilter { $Uri -match (New-FilterMatch "activityDisplayName eq 'Add owner to service principal'") }

        $script:results = @(& $script:collectorPath -Scope Directory)
        $script:readEvidence = { param($Setting) "$((Get-Finding -Results $script:results -Setting $Setting).Evidence)" }
    }

    It 'should list only the high-impact scopes each consent added, once per consent' {
        $evidence = (& $script:readEvidence 'Consent grants for high-impact permissions') | ConvertFrom-Json -DateKind String
        $evidence.total | Should -Be 3
        $evidence.events[0].Detail | Should -Be 'High-impact permission(s) granted: Files.Read.All'
        $evidence.events[0].Activity | Should -Be 'Consent to application'
        $evidence.events[1].Actor | Should -Be 'other@contoso.com'
        $evidence.events[1].Detail | Should -Be 'High-impact permission(s) granted: Sites.Read.All'
    }

    It 'should show the same grant made every day as one row that names the application (#1448)' {
        $evidence = (& $script:readEvidence 'Consent grants for high-impact permissions') | ConvertFrom-Json -DateKind String
        $daily = $evidence.events[2]
        $daily.Target | Should -Be 'Partner Backup'
        $daily.Detail | Should -Be 'High-impact permission(s) granted: Files.Read.All, Contacts.Read. Granted 30 times, first on 2026-11-01 and last on 2026-11-30'
        $daily.Time | Should -Be '2026-11-30T04:00:00Z'
        Should -Invoke Invoke-MgGraphRequest -Times 1 -Exactly -Scope Describe -ParameterFilter { $Uri -match "servicePrincipals/33333333-" }
    }

    It 'should show one row per sign-up after a reset and name the application that reset it' {
        $evidence = (& $script:readEvidence 'Authentication methods registered by another account or after an admin reset') | ConvertFrom-Json -DateKind String
        $evidence.total | Should -Be 1
        $evidence.events[0].Detail | Should -Be "3 security info events 0.5 hour(s) after the application 'Onboarding Tool' reset the password (User registered Fido2 Authentication Method; User registered Passkey)"
        $evidence.events[0].IpAddress | Should -Be '198.51.100.1, 198.51.100.2'
    }

    It 'should not count a self-service password reset as an admin reset (#1230)' {
        $evidence = (& $script:readEvidence 'Authentication methods registered by another account or after an admin reset') | ConvertFrom-Json -DateKind String
        @($evidence.events | Where-Object { $_.Detail -match 'Microsoft password reset service' }).Count | Should -Be 0
        @($evidence.events | Where-Object { "$($_.IpAddress)" -match '198\.51\.100\.3' }).Count | Should -Be 0
    }

    It 'should treat a DateTime without a kind as UTC and write ISO 8601 UTC' {
        $evidence = (& $script:readEvidence 'Authentication methods registered by another account or after an admin reset') | ConvertFrom-Json -DateKind String
        $evidence.events[0].Time | Should -Be '2026-11-10T08:30:00Z'
    }

    It 'should leave out a service principal owner set by the application that created it' {
        $evidence = (& $script:readEvidence 'Owners added to applications and service principals') | ConvertFrom-Json -DateKind String
        $evidence.total | Should -Be 1
        $evidence.events[0].Detail | Should -Be "Added themselves as owner of service principal 'Billing Connector'"
        $evidence.events[0].Actor | Should -Be 'Provisioning Sync'
    }
}
