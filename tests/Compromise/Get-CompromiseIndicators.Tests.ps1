BeforeAll {
    $script:collectorPath = Join-Path $PSScriptRoot '../../src/M365-Assess/Compromise/Get-CompromiseIndicators.ps1'

    function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }

    # Stubs so Pester can mock Exchange Online and Graph without the modules.
    function Get-AcceptedDomain { param($ErrorAction) }
    function Get-EXOMailbox { param($ResultSize, $Properties, $ErrorAction) }
    function Get-InboxRule { param($Mailbox, [switch]$IncludeHidden, $ErrorAction) }
    function Get-Recipient { param($Identity, $ErrorAction) }
    function Get-TransportRule { param($ResultSize, $ErrorAction) }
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
            [string[]]$ForwardAsAttachmentTo = @(), [bool]$DeleteMessage = $false, [string]$MoveToFolder = '',
            [string[]]$SubjectContainsWords = @()
        )
        [PSCustomObject]@{
            Name = $Name; Enabled = $Enabled; ForwardTo = $ForwardTo; RedirectTo = $RedirectTo
            ForwardAsAttachmentTo = $ForwardAsAttachmentTo; DeleteMessage = $DeleteMessage; MoveToFolder = $MoveToFolder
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
    Remove-Variable -Name IocTestRuleCalls -Scope Global -ErrorAction SilentlyContinue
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
            $script:evidence.total | Should -Be 3
            $script:evidence.events.Target | Should -Be @('Clean', '..', 'Feeds')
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
            $script:evidence.events[0].Detail | Should -Be 'Transport rule (disabled) blind-copies to collector@evil.example'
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

        It 'should emit the seven directory checks as Pass' {
            $script:results.CheckId | Should -Be @(
                'IOC-CONSENT-001.1', 'IOC-SPCRED-001.1', 'IOC-ROLEADD-001.1',
                'IOC-FEDERATION-001.1', 'IOC-CATAMPER-001.1', 'IOC-MFAMETHOD-001.1', 'IOC-PARTNER-001.1'
            )
            @($script:results | Where-Object Status -eq 'Pass').Count | Should -Be 7
        }

        It 'should state the window that was examined' {
            $script:results[0].CurrentValue | Should -Match 'the last 30 days'
        }

        It 'should query each activity name or category separately with a date filter' {
            Should -Invoke Invoke-MgGraphRequest -Times 18 -Exactly -Scope Context -ParameterFilter { $Uri -match 'directoryAudits' -and $Uri -match 'activityDateTime' }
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

    Context 'when audit queries are refused' {
        BeforeAll {
            Mock Invoke-MgGraphRequest { New-SkuResponse -Plans 'AAD_PREMIUM' } -ParameterFilter { $Uri -match 'subscribedSkus' }
            Mock Invoke-MgGraphRequest { throw 'Response status code does not indicate success: 403 (Forbidden).' } -ParameterFilter { $Uri -match 'directoryAudits' }
            $script:results = @(& $script:collectorPath -Scope Directory 3>$null)
        }

        It 'should report Unknown for every directory check and never Pass' {
            $script:results.Count | Should -Be 7
            @($script:results | Where-Object Status -eq 'Unknown').Count | Should -Be 7
        }

        It 'should name the failed query in Limitations' {
            $script:results[0].Limitations | Should -Match "Audit query for 'Consent to application' failed"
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
                @{ value = @(New-AuditRecord -Activity 'Admin registered security info' -Category 'UserManagement' -TargetUpn 'cfo@contoso.com' -TargetName 'CFO' -ResultReason 'Admin registered phone method for user') }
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
