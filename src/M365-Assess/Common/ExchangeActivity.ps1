<#
.SYNOPSIS
    Reads activity records through an Exchange Online session.
.DESCRIPTION
    Two sources can show that data left a tenant: the unified audit log and the
    message trace. Both return partial answers without an error when they are
    read carelessly, so every collector reads them through these helpers.

      Get-AuditLogRecord         Every matching audit record, once.
      Get-RecipientTraceSummary  Messages sent to given addresses.
      Invoke-ExoWithRetry        Retries a call that the service throttled.
      Get-SmtpAddressFromRecipient, Resolve-RuleRecipient, Test-ExternalAddress,
      Get-MailboxForwardTarget, Get-TransportRuleRecipient
                                 Who a forward or rule sends mail to.
      Get-MailDestinationType, Get-KnownOutsideDomain
                                 What kind of place that is.
      Get-AllowedSenderGroup     What each entry of a spam allow list lets in.

    Both readers say whether the answer is complete. A caller must not report
    zero, or a pass, from an incomplete answer.

    Search-UnifiedAuditLog retires on 15 October 2027. Its Graph replacement
    (#1168) belongs inside Get-AuditLogRecord, so callers do not change.
#>

function Test-TransientExchangeError {
    <#
    .SYNOPSIS
        Tells a throttled or timed out call from one that will never work.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Message
    )

    return $Message -match 'throttl|too many|429|server busy|temporarily|timed out|timeout|try again later' -or (Test-MessageTraceLimit -Message $Message)
}

function Test-MessageTraceLimit {
    <#
    .SYNOPSIS
        Recognises the message trace limit of 100 calls in 5 minutes.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Message
    )

    return $Message -match 'surpassed the permitted limit'
}

function Invoke-ExoWithRetry {
    <#
    .SYNOPSIS
        Runs an Exchange Online call, retrying when the service throttles.
    .PARAMETER ScriptBlock
        The call to run.
    .PARAMETER MaxRetries
        How many times to try again.
    .EXAMPLE
        Invoke-ExoWithRetry -ScriptBlock { Get-AcceptedDomain -ErrorAction Stop }
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [scriptblock]$ScriptBlock,

        [Parameter()]
        [ValidateRange(0, 6)]
        [int]$MaxRetries = 3
    )

    $attempt = 0
    while ($true) {
        try {
            return (& $ScriptBlock)
        }
        catch {
            $message = "$($_.Exception.Message)"
            if (-not (Test-TransientExchangeError -Message $message) -or $attempt -ge $MaxRetries) { throw }
            $attempt++
            # Three waits outlast the 5 minutes that the message trace limit covers.
            $wait = if (Test-MessageTraceLimit -Message $message) { 100 } else { [math]::Min(60, [math]::Pow(2, $attempt)) }
            Start-Sleep -Seconds $wait
        }
    }
}

function Get-AuditLogRecord {
    <#
    .SYNOPSIS
        Reads every matching unified audit log record, once.
    .DESCRIPTION
        A single search returns at most 50,000 rows and repeats some of them, its
        reported total is often wrong, and a timeout inside the service looks like
        a short answer. This reader pages until the service returns nothing, drops
        repeats by record identity, splits the period in two when a search nears
        the row limit, and starts a search again when it timed out.

        The newest part of the period is read first. If the read has to stop
        early, CoveredFrom is the start of the part that was read in full.
    .PARAMETER StartDate
        Start of the period.
    .PARAMETER EndDate
        End of the period.
    .PARAMETER Operations
        Audit operations to return.
    .PARAMETER RecordType
        Audit record type to return.
    .PARAMETER UserIds
        Accounts to return records for.
    .PARAMETER Where
        Keeps a record when this returns true. It runs on each record as it is
        read, so a busy log does not have to fit in memory.
    .PARAMETER MaxSeconds
        Stop reading after this long and report the answer as incomplete.
        0 means no limit.
    .OUTPUTS
        PSCustomObject with Available, Complete, Records, Examined, CoveredFrom,
        Searches and Errors.
    .EXAMPLE
        Get-AuditLogRecord -StartDate (Get-Date).AddDays(-30) -EndDate (Get-Date) -Operations 'AnonymousLinkUsed'
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [datetime]$StartDate,

        [Parameter(Mandatory)]
        [datetime]$EndDate,

        [Parameter()]
        [string[]]$Operations,

        [Parameter()]
        [string]$RecordType,

        [Parameter()]
        [string[]]$UserIds,

        [Parameter()]
        [scriptblock]$Where,

        [Parameter()]
        [ValidateRange(0, 86400)]
        [int]$MaxSeconds = 0
    )

    # The service stops at 50,000 rows without saying so. Splitting a little
    # earlier leaves no doubt whether the end of a search was reached.
    $splitAt = 45000
    $minimumWindow = [timespan]::FromHours(1)
    $maxAttempts = 3

    $records = [System.Collections.Generic.List[object]]::new()
    $errors = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    # The log keeps UTC, and a date without a time zone means UTC to the service.
    $toUtc = { param($value) if ($value.Kind -eq [System.DateTimeKind]::Unspecified) { [datetime]::SpecifyKind($value, [System.DateTimeKind]::Utc) } else { $value.ToUniversalTime() } }
    $from = & $toUtc $StartDate
    $until = & $toUtc $EndDate
    $result = [PSCustomObject]@{
        Available   = $true
        Complete    = $false
        Records     = $records
        Examined    = 0
        CoveredFrom = $null
        Searches    = 0
        Errors      = $errors
    }

    try { $null = Get-Command -Name Search-UnifiedAuditLog -ErrorAction Stop }
    catch {
        $result.Available = $false
        $errors.Add('The audit log cannot be searched in this session. It needs Exchange Online and the View-Only Audit Logs role.')
        return $result
    }

    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    $isLate = { $MaxSeconds -gt 0 -and $timer.Elapsed.TotalSeconds -ge $MaxSeconds }
    $lateText = "Stopped after $MaxSeconds seconds, before the whole period was read."
    $pending = [System.Collections.Generic.Stack[object]]::new()
    $pending.Push(@{ From = $from; Until = $until; Attempt = 1 })

    while ($pending.Count -gt 0) {
        if (& $isLate) { $errors.Add($lateText); break }
        $window = $pending.Pop()
        $search = @{
            StartDate      = $window.From
            EndDate        = $window.Until
            ResultSize     = 5000
            SessionId      = [guid]::NewGuid().ToString()
            SessionCommand = 'ReturnLargeSet'
            ErrorAction    = 'Stop'
        }
        if ($Operations) { $search['Operations'] = $Operations }
        if ($RecordType) { $search['RecordType'] = $RecordType }
        if ($UserIds) { $search['UserIds'] = $UserIds }

        $result.Searches++
        $rows = 0
        $outcome = 'Read'
        try {
            while ($true) {
                $page = @(Search-UnifiedAuditLog @search | Where-Object { $null -ne $_ })
                if ($page.Count -eq 0) { break }
                # Documented signal for a timeout inside the service.
                if ("$($page[0].ResultIndex)" -eq '-1') { throw 'The audit log search timed out inside the service.' }

                $firstPage = $rows -eq 0
                $rows += $page.Count
                foreach ($record in $page) {
                    $identity = "$($record.Identity)"
                    if ($identity -and -not $seen.Add($identity)) { continue }
                    $result.Examined++
                    if ($Where -and -not (& $Where $record)) { continue }
                    $records.Add($record)
                }

                # A reported total is only a hint: a large one saves reading a
                # search that has to be split anyway, a small one proves nothing.
                $reported = $page[0].ResultCount -as [long]
                if ($rows -ge $splitAt -or ($firstPage -and $reported -ge $splitAt)) { $outcome = 'Full'; break }
                if (& $isLate) { $outcome = 'Late'; break }
            }
        }
        catch {
            $message = "$($_.Exception.Message)"
            if ((Test-TransientExchangeError -Message $message) -and $window.Attempt -lt $maxAttempts) {
                # A failed page can be lost for good, so the search starts over.
                Start-Sleep -Seconds ([math]::Pow(2, $window.Attempt))
                $window.Attempt++
                $pending.Push($window)
                continue
            }
            $errors.Add("Unified audit log search failed: $message")
            break
        }

        if ($outcome -eq 'Late') { $errors.Add($lateText); break }
        if ($outcome -eq 'Full') {
            $half = [timespan]::FromTicks([math]::Floor(($window.Until - $window.From).Ticks / 2))
            if ($half -lt $minimumWindow) {
                $errors.Add('One search returns at most 50,000 records, and this log holds more than that for a period of about an hour.')
                break
            }
            $middle = $window.From + $half
            $pending.Push(@{ From = $window.From; Until = $middle; Attempt = 1 })
            $pending.Push(@{ From = $middle; Until = $window.Until; Attempt = 1 })
            continue
        }
        $result.CoveredFrom = $window.From
    }

    $result.Complete = $errors.Count -eq 0
    return $result
}

function Get-RecipientTraceSummary {
    <#
    .SYNOPSIS
        Counts the messages Exchange handled for given recipients.
    .DESCRIPTION
        Asks the message trace only about the given addresses, 10 days at a time,
        which is the most one call covers. The count includes every message to an
        address: mail that a rule forwarded and mail that a person sent there.
    .PARAMETER RecipientAddress
        Addresses to look up.
    .PARAMETER Days
        How far back to look. Exchange keeps 90 days.
    .PARAMETER PageSize
        Rows per call, up to 5,000.
    .PARAMETER MaxCalls
        Stop after this many calls. The tenant accepts 100 in 5 minutes.
    .OUTPUTS
        PSCustomObject with Complete, Errors, Calls and Rows. Each row has Address,
        Messages, Delivered, NotDelivered, Senders, FirstSeen, LastSeen,
        LastDelivered and Complete.
    .EXAMPLE
        Get-RecipientTraceSummary -RecipientAddress 'someone@example.com'
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$RecipientAddress,

        [Parameter()]
        [ValidateRange(1, 90)]
        [int]$Days = 90,

        [Parameter()]
        [ValidateRange(1, 5000)]
        [int]$PageSize = 5000,

        [Parameter()]
        [ValidateRange(1, 100)]
        [int]$MaxCalls = 80
    )

    $errors = [System.Collections.Generic.List[string]]::new()
    $tally = [ordered]@{}
    foreach ($address in $RecipientAddress) {
        $key = "$address".Trim().ToLowerInvariant()
        if ($key -notmatch '^[^@\s]+@[^@\s]+$' -or $tally.Contains($key)) { continue }
        $tally[$key] = [PSCustomObject]@{
            Address = $key; Messages = 0; Delivered = 0; NotDelivered = 0
            Senders = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            FirstSeen = $null; LastSeen = $null; LastDelivered = $null; Complete = $false
        }
    }
    $result = [PSCustomObject]@{ Complete = $false; Errors = $errors; Calls = 0; Rows = @() }
    if ($tally.Count -eq 0) { $result.Complete = $true; return $result }

    try { $null = Get-Command -Name Get-MessageTraceV2 -ErrorAction Stop }
    catch {
        $errors.Add('The message trace cannot be read in this session. It needs Exchange Online and the View-Only Recipients role.')
        return $result
    }

    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    # The service ignores fractions of a second, so every time sent to it is whole.
    $now = (Get-Date).ToUniversalTime()
    $end = $now.AddTicks(-($now.Ticks % [timespan]::TicksPerSecond))
    # A start exactly 90 days back is already too old when the call arrives.
    $oldest = $end.AddDays(-$Days).AddMinutes(10)
    $batches = [System.Collections.Generic.Queue[object]]::new()
    $all = @($tally.Keys)
    for ($i = 0; $i -lt $all.Count; $i += 50) { $batches.Enqueue(@($all[$i..([math]::Min($i + 49, $all.Count - 1))])) }

    while ($batches.Count -gt 0) {
        $batch = @($batches.Dequeue())
        $windowEnd = $end
        $batchRead = $true
        try {
            $windowStart = $end
            while ($windowStart -gt $oldest) {
                $windowStart = $windowEnd.AddDays(-10)
                if ($windowStart -lt $oldest) { $windowStart = $oldest }
                $trace = @{ RecipientAddress = $batch; StartDate = $windowStart; EndDate = $windowEnd; ResultSize = $PageSize; ErrorAction = 'Stop'; WarningAction = 'SilentlyContinue' }
                do {
                    if ($result.Calls -ge $MaxCalls) { throw "Stopped after $MaxCalls message trace calls to stay under the tenant's limit." }
                    $result.Calls++
                    $page = @(Invoke-ExoWithRetry -ScriptBlock { Get-MessageTraceV2 @trace } | Where-Object { $null -ne $_ })
                    $added = 0
                    foreach ($row in $page) {
                        $key = "$($row.RecipientAddress)".ToLowerInvariant()
                        if (-not $tally.Contains($key) -or -not $seen.Add("$($row.MessageTraceId)|$key")) { continue }
                        $added++
                        $entry = $tally[$key]
                        $entry.Messages++
                        if ($row.SenderAddress) { $null = $entry.Senders.Add("$($row.SenderAddress)") }
                        $received = [datetime]::SpecifyKind([datetime]$row.Received, [System.DateTimeKind]::Utc)
                        if ("$($row.Status)" -eq 'Delivered') {
                            $entry.Delivered++
                            if ($null -eq $entry.LastDelivered -or $received -gt $entry.LastDelivered) { $entry.LastDelivered = $received }
                        }
                        elseif ("$($row.Status)" -in 'Failed', 'Quarantined', 'FilteredAsSpam') { $entry.NotDelivered++ }
                        if ($null -eq $entry.FirstSeen -or $received -lt $entry.FirstSeen) { $entry.FirstSeen = $received }
                        if ($null -eq $entry.LastSeen -or $received -gt $entry.LastSeen) { $entry.LastSeen = $received }
                    }
                    $more = $page.Count -ge $PageSize
                    if ($more) {
                        # There are no pages, so the next call ends where this one stopped. It
                        # reads that last second again, because other messages can share it.
                        # Repeated rows are dropped above.
                        if ($added -eq 0) { throw 'The message trace returned the same rows again, so it could not be read to the end.' }
                        $last = [datetime]::SpecifyKind([datetime]$page[-1].Received, [System.DateTimeKind]::Utc)
                        $trace['EndDate'] = $last.AddTicks(-($last.Ticks % [timespan]::TicksPerSecond)).AddSeconds(1)
                    }
                } while ($more)
                # One second of overlap, so no message falls between two windows.
                $windowEnd = $windowStart.AddSeconds(1)
            }
        }
        catch {
            $batchRead = $false
            $message = "$($_.Exception.Message)"
            # More calls cannot help once a limit is reached.
            $stopped = $result.Calls -ge $MaxCalls -or (Test-MessageTraceLimit -Message $message)
            if (-not $stopped -and $batch.Count -gt 1) {
                # One address the service refuses must not hide the others.
                $middle = [math]::Floor($batch.Count / 2)
                $batches.Enqueue(@($batch[0..($middle - 1)]))
                $batches.Enqueue(@($batch[$middle..($batch.Count - 1)]))
                continue
            }
            if (-not $errors.Contains($message)) { $errors.Add($message) }
            if ($stopped) { break }
        }
        if ($batchRead) { foreach ($key in $batch) { $tally[$key].Complete = $true } }
    }

    foreach ($entry in $tally.Values) { $entry.Senders = $entry.Senders.Count }
    $result.Rows = @($tally.Values)
    $result.Complete = $errors.Count -eq 0
    return $result
}

function Get-SmtpAddressFromRecipient {
    <#
    .SYNOPSIS
        Extracts SMTP addresses from an inbox-rule recipient string.
    .DESCRIPTION
        Rule recipients look like '"Name" [SMTP:user@example.com]' for SMTP
        targets and '"Name" [EX:/o=...]' for directory recipients. A directory
        recipient gives no address here: Resolve-RuleRecipient looks it up.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter()]
        [AllowNull()]
        [AllowEmptyString()]
        [string]$Recipient
    )

    if ([string]::IsNullOrWhiteSpace($Recipient)) { return @() }
    $bracketed = [regex]::Matches($Recipient, '\[SMTP:([^\]]+)\]', 'IgnoreCase')
    if ($bracketed.Count -gt 0) {
        return @($bracketed | ForEach-Object { $_.Groups[1].Value.Trim() })
    }
    if ($Recipient -match '\[EX:') { return @() }
    $bare = [regex]::Matches($Recipient, '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}')
    return @($bare | ForEach-Object { $_.Value })
}

function Resolve-RuleRecipient {
    <#
    .SYNOPSIS
        Returns the address behind an inbox-rule recipient, looking up directory entries.
    .DESCRIPTION
        A mail contact is listed as a directory entry ('"Name" [EX:/o=...]') and
        can have an outside address, so the entry alone does not say where the
        mail goes (#1441). An entry that Exchange does not have is returned with
        Resolved set to $false. Any other lookup error is thrown.
    .PARAMETER Recipient
        One recipient string from Get-InboxRule.
    .PARAMETER Cache
        Hashtable that keeps the entries already looked up, because many rules
        send to the same colleague.
    .OUTPUTS
        One object per address with Name, Address and Resolved.
    .EXAMPLE
        Resolve-RuleRecipient -Recipient '"Desk" [EX:/o=ExchangeLabs/cn=desk]' -Cache $cache
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter()]
        [AllowNull()]
        [AllowEmptyString()]
        [string]$Recipient,

        [Parameter(Mandatory)]
        [hashtable]$Cache
    )

    foreach ($address in (Get-SmtpAddressFromRecipient -Recipient $Recipient)) {
        [PSCustomObject]@{ Name = $address; Address = $address; Resolved = $true }
    }
    if ($Recipient -notmatch '\[EX:([^\]]+)\]') { return }
    $entry = $Matches[1].Trim()
    $name = if ($Recipient -match '^\s*"([^"]+)"') { $Matches[1] } else { ($entry -split '/cn=')[-1] }
    if (-not $Cache.ContainsKey($entry)) {
        $found = $null
        try { $found = Invoke-ExoWithRetry -ScriptBlock { Get-Recipient -Identity $entry -ErrorAction Stop } | Select-Object -First 1 }
        catch {
            if ("$($_.Exception.Message) $($_.FullyQualifiedErrorId)" -notmatch "couldn't be found|could not be found|ObjectNotFound") { throw }
        }
        $address = if ($found.ExternalEmailAddress) { "$($found.ExternalEmailAddress)" } elseif ($found) { "$($found.PrimarySmtpAddress)" } else { '' }
        $Cache[$entry] = $address -replace '^smtp:', ''
    }
    [PSCustomObject]@{ Name = $name; Address = $Cache[$entry]; Resolved = [bool]$Cache[$entry] }
}

function Test-ExternalAddress {
    <#
    .SYNOPSIS
        Returns $true when an address is outside the tenant's accepted domains.
    .DESCRIPTION
        An address that cannot be parsed is treated as external, so an odd
        target is surfaced for review instead of being silently trusted.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Address,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$AcceptedDomains
    )

    $clean = ($Address -replace '^smtp:', '').Trim()
    $at = $clean.LastIndexOf('@')
    if ($at -lt 1 -or $at -eq $clean.Length - 1) { return $true }
    $domain = $clean.Substring($at + 1).ToLowerInvariant()
    return ($AcceptedDomains -notcontains $domain)
}

function Get-MailboxForwardTarget {
    <#
    .SYNOPSIS
        Returns the addresses a mailbox forwards all of its mail to.
    .DESCRIPTION
        ForwardingAddress names a directory recipient, which can be a mail
        contact with an outside address, so it is looked up.
    .PARAMETER Mailbox
        A mailbox with ForwardingSmtpAddress and ForwardingAddress.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [object]$Mailbox
    )

    $targets = [System.Collections.Generic.List[string]]::new()
    if ($Mailbox.ForwardingSmtpAddress) { $targets.Add(("$($Mailbox.ForwardingSmtpAddress)" -replace '^smtp:', '')) }
    if ($Mailbox.ForwardingAddress) {
        $forwardingIdentity = "$($Mailbox.ForwardingAddress)"
        $recipient = Invoke-ExoWithRetry -ScriptBlock { Get-Recipient -Identity $forwardingIdentity -ErrorAction Stop }
        $resolved = if ($recipient.ExternalEmailAddress) { "$($recipient.ExternalEmailAddress)" } else { "$($recipient.PrimarySmtpAddress)" }
        $targets.Add(($resolved -replace '^smtp:', ''))
    }
    return $targets.ToArray()
}

function Get-TransportRuleRecipient {
    <#
    .SYNOPSIS
        Returns who a mail flow rule sends a message, or a copy of it, to.
    .PARAMETER Rule
        A rule from Get-TransportRule.
    .OUTPUTS
        One object per recipient with Verb, Recipient, Address and Resolved.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [object]$Rule
    )

    # Actions that deliver a copy, or the message itself, to another recipient.
    $actions = [ordered]@{
        RedirectMessageTo     = 'redirects to'
        BlindCopyTo           = 'blind-copies to'
        AddToRecipients       = 'adds recipient'
        CopyTo                = 'copies to'
        ModerateMessageByUser = 'sends for approval to'
    }
    foreach ($action in $actions.Keys) {
        foreach ($value in @($Rule.$action)) {
            $text = "$value".Trim()
            if (-not $text) { continue }
            $address = $text -replace '^smtp:', ''
            $resolved = $true
            if ($address -notmatch '@') {
                # A name or alias: resolve it, because a mail contact can
                # point outside the organisation.
                try {
                    $recipient = Invoke-ExoWithRetry -ScriptBlock { Get-Recipient -Identity $text -ErrorAction Stop }
                    $address = if ($recipient.ExternalEmailAddress) { "$($recipient.ExternalEmailAddress)" } else { "$($recipient.PrimarySmtpAddress)" }
                    $address = $address -replace '^smtp:', ''
                }
                catch { $resolved = $false }
            }
            [PSCustomObject]@{ Verb = $actions[$action]; Recipient = $text; Address = $address; Resolved = $resolved }
        }
    }
}

function Get-MailDestinationType {
    <#
    .SYNOPSIS
        Says what kind of place an outside mail address is.
    .DESCRIPTION
        'Personal mail'  The domain belongs to a consumer mail service.
        'Known domain'   The domain also appears among the tenant's guests or
                         connectors, or belongs to a partner that administers
                         the tenant.
        'Other'          Neither. A lookup that failed gives the same answer, so
                         callers must not call this domain unknown on its own.
    .PARAMETER Address
        The outside address.
    .PARAMETER KnownDomain
        Domains from Get-KnownOutsideDomain.
    .EXAMPLE
        Get-MailDestinationType -Address 'someone@gmail.com'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Address,

        [Parameter()]
        [AllowNull()]
        [hashtable]$KnownDomain
    )

    if (-not $script:personalMail) {
        $path = Join-Path -Path (Split-Path -Parent $PSScriptRoot) -ChildPath 'controls/consumer-mail-domains.json'
        $list = Get-Content -Raw -Path $path -ErrorAction Stop | ConvertFrom-Json
        $script:personalMail = @{
            Domains = [System.Collections.Generic.HashSet[string]]::new([string[]]$list.domains, [System.StringComparer]::OrdinalIgnoreCase)
            Family  = "^($(@($list.families) -join '|'))\.[a-z]{2,3}(\.[a-z]{2})?$"
        }
    }
    $domain = ("$Address" -split '@')[-1].Trim().TrimEnd('>', ']', '.').ToLowerInvariant()
    if ($script:personalMail.Domains.Contains($domain) -or $domain -match $script:personalMail.Family) { return 'Personal mail' }
    if ($KnownDomain -and $KnownDomain.ContainsKey($domain)) { return 'Known domain' }
    return 'Other'
}

function Get-AllowedSenderGroup {
    <#
    .SYNOPSIS
        Sorts the allowed sender domains of a spam policy by what they let in (#1454).
    .DESCRIPTION
        OwnDomains   The tenant's own domains and their subdomains. Mail that pretends to
                     come from the tenant skips the spam filter.
        FreeMail     Consumer mail services, where anyone can get an address.
        Wildcards    Patterns, which let in more than one domain.
        IpAddresses  Never match a sender domain, so they have no effect in this list.
        Other        Everything else.
    .PARAMETER Domain
        The allowed sender domains.
    .PARAMETER OwnDomain
        The tenant's accepted domains.
    .EXAMPLE
        Get-AllowedSenderGroup -Domain 'contoso.com', 'gmail.com' -OwnDomain 'contoso.com'
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$Domain,

        [Parameter()]
        [AllowEmptyCollection()]
        [string[]]$OwnDomain = @()
    )

    $groups = [ordered]@{}
    foreach ($name in 'OwnDomains', 'FreeMail', 'Wildcards', 'IpAddresses', 'Other') { $groups[$name] = [System.Collections.Generic.List[string]]::new() }
    foreach ($entry in ($Domain | Where-Object { $_ } | Sort-Object -Unique)) {
        $bare = $entry.Trim().TrimStart('@', '*', '.').TrimEnd('.').ToLowerInvariant()
        $address = $null
        $group = if ($OwnDomain | Where-Object { $_ -and ($bare -eq $_ -or $bare.EndsWith(".$_", [StringComparison]::OrdinalIgnoreCase)) }) { 'OwnDomains' }
            elseif ([System.Net.IPAddress]::TryParse(($entry -split '/')[0].Trim(), [ref]$address)) { 'IpAddresses' }
            elseif ((Get-MailDestinationType -Address $bare) -eq 'Personal mail') { 'FreeMail' }
            elseif ($entry.Contains('*')) { 'Wildcards' }
            else { 'Other' }
        $groups[$group].Add($entry)
    }
    $result = [ordered]@{}
    foreach ($name in $groups.Keys) { $result[$name] = $groups[$name].ToArray() }
    [PSCustomObject]$result
}

function Get-KnownOutsideDomain {
    <#
    .SYNOPSIS
        Lists outside mail domains that the tenant already works with.
    .DESCRIPTION
        Reads the domains of guests, of mail connectors and of the partners that
        administer the tenant. A forward to one of these is more likely to be a
        vendor or partner. It is not proof that the forward is allowed. Mail
        contacts are left out, because a forward can create its own contact.
    .OUTPUTS
        PSCustomObject with Domains (domain to where it was seen), Partners
        (domain to the kind of relationship, or $null when not read) and Errors.
    .EXAMPLE
        (Get-KnownOutsideDomain).Domains.Keys
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param()

    $domains = @{}
    $errors = [System.Collections.Generic.List[string]]::new()
    $sources = [ordered]@{
        'guests'     = {
            Get-Recipient -RecipientTypeDetails GuestMailUser -ResultSize Unlimited -ErrorAction Stop -WarningAction SilentlyContinue |
                ForEach-Object { ("$($_.ExternalEmailAddress)" -split '@')[-1] }
        }
        'connectors' = {
            # A connector domain can carry a type and cost, as in smtp:*.example.com;1.
            @(Get-OutboundConnector -ErrorAction Stop | ForEach-Object { $_.RecipientDomains }) + @(Get-InboundConnector -ErrorAction Stop | ForEach-Object { $_.SenderDomains }) |
                ForEach-Object { "$_" -replace '^smtp:', '' -replace ';\d+$', '' -replace '^\*\.', '' }
        }
    }
    foreach ($source in $sources.Keys) {
        try {
            foreach ($value in @(Invoke-ExoWithRetry -ScriptBlock $sources[$source])) {
                $domain = "$value".Trim().ToLowerInvariant()
                if ($domain -notmatch '^[a-z0-9-]+(\.[a-z0-9-]+)+$') { continue }
                if (-not $domains.ContainsKey($domain)) { $domains[$domain] = $source }
                elseif ($domains[$domain] -ne $source) { $domains[$domain] = 'guests and connectors' }
            }
        }
        catch { $errors.Add("The domains of $source could not be read: $($_.Exception.Message)") }
    }
    # Partners come from Graph, which can be missing in an Exchange-only session.
    $partners = $null
    try {
        $partners = Get-PartnerMailDomain
        foreach ($domain in $partners.Keys) { if (-not $domains.ContainsKey($domain)) { $domains[$domain] = 'partners' } }
    }
    catch { Write-Verbose "Partner domains could not be read: $($_.Exception.Message)" }
    return [PSCustomObject]@{ Domains = $domains; Partners = $partners; Errors = $errors.ToArray() }
}
