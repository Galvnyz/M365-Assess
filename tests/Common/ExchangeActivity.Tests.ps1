BeforeAll {
    . "$PSScriptRoot/../../src/M365-Assess/Common/ExchangeActivity.ps1"

    # Stubs so Pester can mock cmdlets that exist only in a live session
    function Search-UnifiedAuditLog { param($StartDate, $EndDate, $RecordType, $Operations, $UserIds, $ResultSize, $SessionId, $SessionCommand, $ErrorAction) }
    function Get-MessageTraceV2 { param($RecipientAddress, $StartDate, $EndDate, $ResultSize, $StartingRecipientAddress, $ErrorAction, $WarningAction) }
    function Get-Recipient { param($Identity, $ErrorAction) }

    function New-AuditRow {
        param([string]$Identity, [int]$ResultCount = 1, [int]$ResultIndex = 1, [string]$UserIds = 'ana@contoso.com')
        [PSCustomObject]@{ Identity = $Identity; ResultCount = $ResultCount; ResultIndex = $ResultIndex; UserIds = $UserIds; AuditData = '{}' }
    }
    function New-TraceRow {
        param([string]$Id, [string]$To = 'out@partner.example', [string]$Status = 'Delivered', [datetime]$Received = [datetime]'2026-12-01T10:00:00', [string]$From = 'ana@contoso.com')
        [PSCustomObject]@{ MessageTraceId = $Id; RecipientAddress = $To; SenderAddress = $From; Status = $Status; Received = $Received }
    }
    $script:month = @{ StartDate = [datetime]'2026-11-01'; EndDate = [datetime]'2026-12-01'; Operations = 'FileDownloaded' }
}

Describe 'Get-AuditLogRecord' {
    BeforeEach {
        Mock Start-Sleep { }
        $script:call = 0
    }

    It 'should page until the service returns nothing, whatever total it reports' {
        Mock Search-UnifiedAuditLog {
            $script:call++
            if ($script:call -le 3) { New-AuditRow -Identity "id-$($script:call)" -ResultCount 1 }
        }
        $read = Get-AuditLogRecord @script:month
        $read.Complete | Should -BeTrue
        $read.Records.Count | Should -Be 3
        Should -Invoke Search-UnifiedAuditLog -Times 4 -Exactly -ParameterFilter { $ResultSize -eq 5000 -and $SessionCommand -eq 'ReturnLargeSet' }
    }

    It 'should count a repeated record once' {
        Mock Search-UnifiedAuditLog {
            $script:call++
            if ($script:call -le 2) { New-AuditRow -Identity 'same'; New-AuditRow -Identity "id-$($script:call)" }
        }
        (Get-AuditLogRecord @script:month).Records.Identity | Should -Be @('same', 'id-1', 'id-2')
    }

    It 'should split the period when a search nears the row limit, newest half first' {
        $script:windows = [System.Collections.Generic.List[object]]::new()
        Mock Search-UnifiedAuditLog {
            $script:windows.Add(@($StartDate, $EndDate))
            $whole = ($EndDate - $StartDate).TotalDays -gt 20
            if ($whole) { return New-AuditRow -Identity 'first' -ResultCount 50000 }
            $script:call++
            if ($script:call % 2) { New-AuditRow -Identity "id-$($script:call)" }
        }
        $read = Get-AuditLogRecord @script:month
        $read.Complete | Should -BeTrue
        $read.Searches | Should -Be 3
        $script:windows[1][0] | Should -Be ([datetime]'2026-11-16')
        $script:windows[1][1] | Should -Be ([datetime]'2026-12-01')
        $script:windows[3][0] | Should -Be ([datetime]'2026-11-01')
        $read.CoveredFrom | Should -Be ([datetime]'2026-11-01')
    }

    It 'should say so when even an hour holds too many records' {
        Mock Search-UnifiedAuditLog { New-AuditRow -Identity ([guid]::NewGuid()) -ResultCount 60000 }
        $read = Get-AuditLogRecord @script:month
        $read.Complete | Should -BeFalse
        $read.CoveredFrom | Should -BeNullOrEmpty
        $read.Errors | Should -Match '50,000'
        $read.Searches | Should -BeLessThan 15
    }

    It 'should start a search again when the service reports an internal timeout' {
        $script:sessions = [System.Collections.Generic.HashSet[string]]::new()
        Mock Search-UnifiedAuditLog {
            $null = $script:sessions.Add($SessionId)
            $script:call++
            if ($script:call -eq 1) { New-AuditRow -Identity 'x' -ResultIndex -1 -ResultCount 0 }
            elseif ($script:call -eq 2) { New-AuditRow -Identity 'id-1' }
        }
        $read = Get-AuditLogRecord @script:month
        $read.Complete | Should -BeTrue
        $read.Records.Count | Should -Be 1
        $script:sessions.Count | Should -Be 2
    }

    It 'should give up after three timeouts and never report a complete zero' {
        Mock Search-UnifiedAuditLog { throw 'The operation has timed out.' }
        $read = Get-AuditLogRecord @script:month
        $read.Complete | Should -BeFalse
        $read.Records.Count | Should -Be 0
        Should -Invoke Search-UnifiedAuditLog -Times 3 -Exactly
    }

    It 'should not retry a refused search' {
        Mock Search-UnifiedAuditLog { throw 'Access denied.' }
        $read = Get-AuditLogRecord @script:month
        $read.Errors | Should -Be 'Unified audit log search failed: Access denied.'
        Should -Invoke Search-UnifiedAuditLog -Times 1 -Exactly
    }

    It 'should keep only the records the filter accepts and count all of them as examined' {
        Mock Search-UnifiedAuditLog {
            $script:call++
            if ($script:call -eq 1) { New-AuditRow -Identity 'a'; New-AuditRow -Identity 'b' -UserIds 'guest#ext#@contoso.com' }
        }
        $read = Get-AuditLogRecord @script:month -Where { param($record) $record.UserIds -match '#ext#' }
        $read.Records.Identity | Should -Be 'b'
        $read.Examined | Should -Be 2
    }

    It 'should stop at the time limit and keep what it read' {
        Mock Search-UnifiedAuditLog { [System.Threading.Thread]::Sleep(600); New-AuditRow -Identity ([guid]::NewGuid()) }
        $read = Get-AuditLogRecord @script:month -MaxSeconds 1
        $read.Complete | Should -BeFalse
        $read.Records.Count | Should -BeGreaterThan 0
        $read.Errors | Should -Match 'Stopped after 1 seconds'
    }

    It 'should treat a date without a time zone as UTC' {
        Mock Search-UnifiedAuditLog { }
        $null = Get-AuditLogRecord @script:month
        Should -Invoke Search-UnifiedAuditLog -Times 1 -Exactly -ParameterFilter { $StartDate -eq [datetime]'2026-11-01' -and $StartDate.Kind -eq 'Utc' }
    }

    It 'should report the log as unavailable without an Exchange session' {
        Mock Get-Command { throw 'not found' } -ParameterFilter { $Name -eq 'Search-UnifiedAuditLog' }
        $read = Get-AuditLogRecord @script:month
        $read.Available | Should -BeFalse
        $read.Complete | Should -BeFalse
    }
}

Describe 'Get-RecipientTraceSummary' {
    BeforeEach {
        Mock Start-Sleep { }
        $script:call = 0
    }

    It 'should cover 90 days in nine calls and count by status' {
        Mock Get-MessageTraceV2 {
            $script:call++
            if ($script:call -eq 1) {
                New-TraceRow -Id 1 -Received '2026-12-03T08:00:00'
                New-TraceRow -Id 2 -Received '2026-12-01T08:00:00' -From 'ben@contoso.com'
                New-TraceRow -Id 3 -Status 'Failed' -Received '2026-12-05T08:00:00'
                New-TraceRow -Id 4 -Status 'Pending'
            }
        }
        $trace = Get-RecipientTraceSummary -RecipientAddress 'Out@Partner.example', 'out@partner.example', 'not an address'
        $trace.Complete | Should -BeTrue
        $trace.Calls | Should -Be 9
        $trace.Rows.Count | Should -Be 1
        $row = $trace.Rows[0]
        $row.Messages, $row.Delivered, $row.NotDelivered, $row.Senders | Should -Be @(4, 2, 1, 2)
        $row.LastDelivered | Should -Be ([datetime]'2026-12-03T08:00:00')
        $row.LastSeen | Should -Be ([datetime]'2026-12-05T08:00:00')
        Should -Invoke Get-MessageTraceV2 -Times 0 -Exactly -ParameterFilter { ($EndDate - $StartDate).TotalDays -gt 10 }
    }

    It 'should report zero messages only for an address it read in full' {
        Mock Get-MessageTraceV2 { }
        $row = (Get-RecipientTraceSummary -RecipientAddress 'out@partner.example').Rows[0]
        $row.Messages | Should -Be 0
        $row.Complete | Should -BeTrue
    }

    It 'should continue from the last row when a call is full' {
        Mock Get-MessageTraceV2 {
            $script:call++
            if ($script:call -eq 1) { New-TraceRow -Id 1 -Received '2026-12-03T08:00:00'; New-TraceRow -Id 2 -Received '2026-12-02T08:00:00' }
            elseif ($script:call -eq 2) { New-TraceRow -Id 2 -Received '2026-12-02T08:00:00'; New-TraceRow -Id 3 -Received '2026-12-01T08:00:00' }
        }
        $trace = Get-RecipientTraceSummary -RecipientAddress 'out@partner.example' -PageSize 2 -Days 10
        $trace.Complete | Should -BeTrue
        $trace.Rows[0].Messages | Should -Be 3
        Should -Invoke Get-MessageTraceV2 -Times 1 -Exactly -ParameterFilter { $StartingRecipientAddress -eq 'out@partner.example' -and $EndDate -eq [datetime]'2026-12-02T08:00:00' }
    }

    It 'should not loop when the service keeps returning the same rows' {
        Mock Get-MessageTraceV2 { New-TraceRow -Id 1 }
        $trace = Get-RecipientTraceSummary -RecipientAddress 'out@partner.example' -PageSize 1 -Days 10
        $trace.Complete | Should -BeFalse
        $trace.Rows[0].Complete | Should -BeFalse
        $trace.Calls | Should -Be 2
    }

    It 'should still read the other addresses when the service refuses one' {
        Mock Get-MessageTraceV2 {
            if ($RecipientAddress -contains 'bad@partner.example') { throw 'Invalid recipient.' }
            if ($script:call++ -eq 0) { New-TraceRow -Id 1 }
        }
        $trace = Get-RecipientTraceSummary -RecipientAddress 'bad@partner.example', 'out@partner.example' -Days 10
        $trace.Complete | Should -BeFalse
        ($trace.Rows | Where-Object Address -EQ 'out@partner.example').Complete | Should -BeTrue
        ($trace.Rows | Where-Object Address -EQ 'bad@partner.example').Complete | Should -BeFalse
    }

    It 'should stop at the call limit' {
        Mock Get-MessageTraceV2 { }
        $trace = Get-RecipientTraceSummary -RecipientAddress 'out@partner.example' -MaxCalls 3
        $trace.Calls | Should -Be 3
        $trace.Complete | Should -BeFalse
        $trace.Rows[0].Complete | Should -BeFalse
    }

    It 'should make no call without an address' {
        Mock Get-MessageTraceV2 { }
        (Get-RecipientTraceSummary -RecipientAddress @()).Complete | Should -BeTrue
        Should -Invoke Get-MessageTraceV2 -Times 0 -Exactly
    }
}

Describe 'Get-TransportRuleRecipient' {
    It 'should resolve a contact to its outside address and keep a name that no longer resolves' {
        Mock Get-Recipient { if ($Identity -eq 'Gone') { throw 'not found' }; [PSCustomObject]@{ ExternalEmailAddress = 'SMTP:desk@vendor.example' } }
        $rule = [PSCustomObject]@{ RedirectMessageTo = @('Vendor Desk'); BlindCopyTo = @('smtp:copy@partner.example', 'Gone') }
        $recipients = @(Get-TransportRuleRecipient -Rule $rule)
        $recipients | ForEach-Object { $_.Address } | Should -Be @('desk@vendor.example', 'copy@partner.example', 'Gone')
        $recipients.Resolved | Should -Be @($true, $true, $false)
    }
}
