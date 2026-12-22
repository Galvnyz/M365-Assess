BeforeAll {
    # Stubs so Pester can mock cmdlets that exist only in a live session
    function Get-OrganizationConfig { param($ErrorAction) }
    function Get-ConnectionInformation { param($ErrorAction) }
    function Get-AcceptedDomain { param($ErrorAction) }
    function Get-EXOMailbox { param($ResultSize, $Properties, $ErrorAction) }
    function Get-TransportRule { param($ResultSize, $ErrorAction) }
    function Get-Recipient { param($Identity, $ErrorAction) }
    function Get-MessageTraceV2 { param($RecipientAddress, $StartDate, $EndDate, $ResultSize, $StartingRecipientAddress, $ErrorAction, $WarningAction) }
    function Search-UnifiedAuditLog { param($StartDate, $EndDate, $RecordType, $Operations, $UserIds, $ResultSize, $SessionId, $SessionCommand, $ErrorAction) }

    $script:scriptPath = "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-OutsideActivityReport.ps1"
    $script:guest = 'pat_partner.example#ext#@contoso.onmicrosoft.com'

    function New-AuditRow {
        param([string]$Operation, [string]$User = 'ana@contoso.com', [string]$Time = '2026-12-01T10:00:00', [hashtable]$Data = @{})
        $detail = @{ Operation = $Operation; UserId = $User; CreationTime = $Time } + $Data
        [PSCustomObject]@{ Identity = [guid]::NewGuid().ToString(); ResultIndex = 1; ResultCount = 1; UserIds = $User; Operations = $Operation; AuditData = ($detail | ConvertTo-Json -Depth 6 -Compress) }
    }
    # Serves the log once per search, filtered by operation like the service. The
    # collector has its own script scope, so state is shared through one object.
    $service = @{ Log = @(); Served = $null; Traced = 0 }
    function Get-LogPage {
        param([string[]]$Operations, [string]$SessionId)
        if (-not $service.Served.Add($SessionId)) { return }
        $service.Log | Where-Object { $_.Operations -in $Operations }
    }
    function Get-Row { param($Report, [string]$Type) @($Report | Where-Object { $_.RecordType -eq $Type }) }
    function Get-Coverage { param($Report, [string]$Match) $Report | Where-Object { $_.RecordType -eq 'Coverage' -and $_.Activity -match $Match } }
}

Describe 'Get-OutsideActivityReport' {
    BeforeEach {
        Mock Start-Sleep { }
        Mock Get-OrganizationConfig { [PSCustomObject]@{ Name = 'contoso' } }
        Mock Get-ConnectionInformation { throw 'no session' }
        Mock Get-AcceptedDomain { [PSCustomObject]@{ DomainName = 'contoso.com' } }
        Mock Get-EXOMailbox { }
        Mock Get-TransportRule { }
        Mock Get-MessageTraceV2 { }
        $service.Served = [System.Collections.Generic.HashSet[string]]::new()
        $service.Log = @()
        $service.Traced = 0
        Mock Search-UnifiedAuditLog { Get-LogPage -Operations $Operations -SessionId $SessionId }
    }

    Context 'when forwards send mail outside' {
        BeforeEach {
            Mock Get-EXOMailbox {
                [PSCustomObject]@{ UserPrincipalName = 'ana@contoso.com'; ForwardingSmtpAddress = 'smtp:Box@partner.example'; ForwardingAddress = '' }
                [PSCustomObject]@{ UserPrincipalName = 'ben@contoso.com'; ForwardingSmtpAddress = 'smtp:ana@contoso.com'; ForwardingAddress = '' }
            }
            Mock Get-TransportRule {
                [PSCustomObject]@{ Name = 'Archive'; State = 'Enabled'; BlindCopyTo = @('journal@archive.example') }
                [PSCustomObject]@{ Name = 'Old'; State = 'Disabled'; BlindCopyTo = @('old@archive.example') }
            }
            Mock Get-MessageTraceV2 {
                if ($service.Traced++) { return }
                foreach ($id in 1..3) { [PSCustomObject]@{ MessageTraceId = $id; RecipientAddress = 'box@partner.example'; SenderAddress = 'ana@contoso.com'; Status = 'Delivered'; Received = [datetime]'2026-12-02T09:00:00' } }
                [PSCustomObject]@{ MessageTraceId = 4; RecipientAddress = 'journal@archive.example'; SenderAddress = 'ana@contoso.com'; Status = 'Failed'; Received = [datetime]'2026-12-02T09:00:00' }
            }
            $service.Log = @(
                New-AuditRow -Operation 'Set-Mailbox' -User 'admin@contoso.com' -Data @{ ResultStatus = 'True'; Parameters = @(@{ Name = 'Identity'; Value = 'ana' }, @{ Name = 'ForwardingSmtpAddress'; Value = 'smtp:box@partner.example' }) }
                New-AuditRow -Operation 'Set-Mailbox' -Data @{ Parameters = @(@{ Name = 'Identity'; Value = 'ana' }, @{ Name = 'AuditEnabled'; Value = 'True' }) }
                New-AuditRow -Operation 'New-InboxRule' -User 'cy@contoso.com' -Data @{ Parameters = @(@{ Name = 'Name'; Value = '.' }, @{ Name = 'ForwardTo'; Value = 'drop@evil.example;ben@contoso.com' }) }
                New-AuditRow -Operation 'New-InboxRule' -Data @{ ResultStatus = 'False'; Parameters = @(@{ Name = 'ForwardTo'; Value = 'failed@evil.example' }) }
                New-AuditRow -Operation 'UpdateInboxRules' -User 'dee@contoso.com' -Data @{ OperationProperties = @(@{ Name = 'RuleOperation'; Value = 'AddMailboxRule' }, @{ Name = 'RuleName'; Value = 'Copy' }, @{ Name = 'RuleActions'; Value = '[{"ActionType":"Redirect","Recipients":["dee@home.example"]}]' }) }
                New-AuditRow -Operation 'UpdateInboxRules' -Data @{ OperationProperties = @(@{ Name = 'RuleOperation'; Value = 'RemoveMailboxRule' }, @{ Name = 'RuleActions'; Value = '[{"ActionType":"Forward","Recipients":["gone@home.example"]}]' }) }
            )
            $script:report = @(& $script:scriptPath -WarningAction SilentlyContinue)
        }

        It 'should list each outside address with what Exchange delivered' {
            $rows = Get-Row -Report $script:report -Type 'Forward'
            $rows.OutsideParty | Sort-Object | Should -Be @('box@partner.example', 'dee@home.example', 'drop@evil.example', 'journal@archive.example')
            $box = $rows | Where-Object OutsideParty -EQ 'box@partner.example'
            $box.Delivered | Should -Be 3
            $box.Account | Should -Match 'ana@contoso.com'
            $box.Item | Should -Match 'on now'
            $box.LastSeen | Should -Be '2026-12-02T09:00:00Z'
            $journal = $rows | Where-Object OutsideParty -EQ 'journal@archive.example'
            $journal.Delivered, $journal.NotDelivered | Should -Be @(0, 1)
        }

        It 'should list when forwarding was set and by which account' {
            $rows = Get-Row -Report $script:report -Type 'ForwardChange'
            $rows.Count | Should -Be 3
            ($rows | Where-Object OutsideParty -EQ 'box@partner.example').Account | Should -Be 'admin@contoso.com'
            ($rows | Where-Object OutsideParty -EQ 'box@partner.example').FirstSeen | Should -Be '2026-12-01T10:00:00Z'
            ($rows | Where-Object OutsideParty -EQ 'dee@home.example').Item | Should -Be "Inbox rule 'Copy'"
        }
    }

    Context 'when outsiders use files' {
        BeforeEach {
            $file = 'https://contoso.sharepoint.com/sites/a/plan.docx'
            $service.Log = @(
                New-AuditRow -Operation 'AnonymousLinkCreated' -Data @{ ObjectId = $file; SiteUrl = 'https://contoso.sharepoint.com/sites/a/' }
                New-AuditRow -Operation 'AnonymousLinkUsed' -User 'anonymous' -Data @{ ObjectId = $file }
                New-AuditRow -Operation 'AnonymousLinkUsed' -User 'ana@contoso.com' -Data @{ ObjectId = $file }
                New-AuditRow -Operation 'FileDownloaded' -User 'urn:spo:anon#abc' -Data @{ ObjectId = $file; SiteUrl = 'https://contoso.sharepoint.com/sites/a/' }
                New-AuditRow -Operation 'FileDownloaded' -User $script:guest -Data @{ ObjectId = 'f1'; SiteUrl = 'https://contoso.sharepoint.com/sites/b/' }
                New-AuditRow -Operation 'FileSyncDownloadedFull' -User $script:guest -Time '2026-12-05T10:00:00' -Data @{ ObjectId = 'f2'; SiteUrl = 'https://contoso.sharepoint.com/sites/b/' }
                New-AuditRow -Operation 'SecureLinkUsed' -User 'urn:spo:guest#Lee@other.example' -Data @{ ObjectId = 'f3'; SiteUrl = 'https://contoso.sharepoint.com/sites/b/' }
                New-AuditRow -Operation 'FileDownloaded' -User 'ana@contoso.com' -Data @{ ObjectId = 'f4' }
                New-AuditRow -Operation 'SharingSet' -Data @{ ObjectId = 'f1'; TargetUserOrGroupType = 'Guest'; TargetUserOrGroupName = $script:guest; SiteUrl = 'https://contoso.sharepoint.com/sites/b/' }
                New-AuditRow -Operation 'SharingSet' -Data @{ ObjectId = 'f1'; TargetUserOrGroupType = 'Member'; TargetUserOrGroupName = 'ben@contoso.com' }
            )
            $script:report = @(& $script:scriptPath -WarningAction SilentlyContinue)
        }

        It 'should list guests by site and anonymous use by file, without members' {
            $rows = Get-Row -Report $script:report -Type 'FileAccess'
            $rows.OutsideParty | Sort-Object | Should -Be @('Anyone with the link', 'lee@other.example', 'pat@partner.example')
            $guest = $rows | Where-Object OutsideParty -EQ 'pat@partner.example'
            $guest.Downloaded, $guest.Files, $guest.Opened | Should -Be @(2, 2, 0)
            $guest.FirstSeen, $guest.LastSeen | Should -Be @('2026-12-01T10:00:00Z', '2026-12-05T10:00:00Z')
            $anyone = $rows | Where-Object OutsideParty -EQ 'Anyone with the link'
            $anyone.Opened, $anyone.Downloaded | Should -Be @(1, 1)
            $anyone.Account | Should -Be 'ana@contoso.com'
        }

        It 'should list what was shared with guests and with anyone' {
            $rows = Get-Row -Report $script:report -Type 'Sharing'
            $rows.OutsideParty | Sort-Object | Should -Be @('Anyone with the link', 'pat@partner.example')
        }

        It 'should state that each activity was read in full, unless auditing could not be verified' {
            (Get-Coverage -Report $script:report -Match 'opened').Events | Should -Be 5
            (Get-Coverage -Report $script:report -Match 'opened').Detail | Should -Match 'could not be verified'
        }
    }

    Context 'when an eDiscovery export was started' {
        It 'should list who started it and the case' {
            $service.Log = @(New-AuditRow -Operation 'PurviewSearchExportJobSubmitted' -User 'admin@contoso.com' -Data @{ CaseName = 'Case 7'; ObjectId = 'Export 1' })
            $row = Get-Row -Report @(& $script:scriptPath -WarningAction SilentlyContinue) -Type 'Export'
            $row.Account, $row.Item | Should -Be @('admin@contoso.com', 'Case 7 / Export 1')
        }
    }

    Context 'when auditing is known to be on and nothing happened' {
        It 'should write five complete coverage rows and nothing else' {
            Mock Get-ConnectionInformation { [PSCustomObject]@{ State = 'Connected'; IsEopSession = $false; ModuleName = 'tmpEXO'; ModulePrefix = ''; TenantID = 't'; ConnectionUri = 'u' } }
            function Get-AdminAuditLogConfig { param($ErrorAction) [PSCustomObject]@{ UnifiedAuditLogIngestionEnabled = $true } }
            Mock Get-Command { Microsoft.PowerShell.Core\Get-Command -Name Get-AdminAuditLogConfig } -ParameterFilter { $Module -eq 'tmpEXO' }
            $report = @(& $script:scriptPath)
            $report.Count | Should -Be 5
            $report.State | Select-Object -Unique | Should -Be 'Complete'
            $report.Events | Select-Object -Unique | Should -Be 0
        }

        It 'should not read the log when recording is off' {
            Mock Get-ConnectionInformation { [PSCustomObject]@{ State = 'Connected'; IsEopSession = $false; ModuleName = 'tmpEXO'; ModulePrefix = ''; TenantID = 't'; ConnectionUri = 'u' } }
            function Get-AdminAuditLogConfig { param($ErrorAction) [PSCustomObject]@{ UnifiedAuditLogIngestionEnabled = $false } }
            Mock Get-Command { Microsoft.PowerShell.Core\Get-Command -Name Get-AdminAuditLogConfig } -ParameterFilter { $Module -eq 'tmpEXO' }
            $report = @(& $script:scriptPath -WarningAction SilentlyContinue)
            (Get-Coverage -Report $report -Match 'eDiscovery').State | Should -Be 'Not collected'
            (Get-Coverage -Report $report -Match 'eDiscovery').Detail | Should -Match 'turned off'
            (Get-Coverage -Report $report -Match 'forwarding address').State | Should -Be 'Complete'
            Should -Invoke Search-UnifiedAuditLog -Times 0 -Exactly
        }
    }

    Context 'when the audit log is refused' {
        It 'should say not collected, ask once, and still trace the forwards' {
            Mock Search-UnifiedAuditLog { throw 'Access denied.' }
            Mock Get-EXOMailbox { [PSCustomObject]@{ UserPrincipalName = 'ana@contoso.com'; ForwardingSmtpAddress = 'smtp:box@partner.example'; ForwardingAddress = '' } }
            $report = @(& $script:scriptPath -WarningAction SilentlyContinue)
            @($report | Where-Object { $_.RecordType -eq 'Coverage' -and $_.State -eq 'Not collected' }).Count | Should -Be 4
            (Get-Row -Report $report -Type 'Forward').Delivered | Should -Be 0
            Should -Invoke Search-UnifiedAuditLog -Times 1 -Exactly
        }
    }

    Context 'when the message trace fails' {
        It 'should not report zero messages' {
            Mock Get-MessageTraceV2 { throw 'Access denied.' }
            Mock Get-EXOMailbox { [PSCustomObject]@{ UserPrincipalName = 'ana@contoso.com'; ForwardingSmtpAddress = 'smtp:box@partner.example'; ForwardingAddress = '' } }
            $report = @(& $script:scriptPath -WarningAction SilentlyContinue)
            $row = Get-Row -Report $report -Type 'Forward'
            $row.State | Should -Be 'Not collected'
            $row.Delivered | Should -BeNullOrEmpty
            (Get-Coverage -Report $report -Match 'forwarding address').State | Should -Be 'Partial'
        }
    }

    Context 'when the mail domains cannot be read' {
        It 'should not guess which addresses are outside' {
            Mock Get-AcceptedDomain { throw 'Access denied.' }
            $report = @(& $script:scriptPath -WarningAction SilentlyContinue)
            (Get-Row -Report $report -Type 'Forward').Count | Should -Be 0
            (Get-Coverage -Report $report -Match 'forward').State | Should -Be @('Not collected', 'Not collected')
        }
    }
}
