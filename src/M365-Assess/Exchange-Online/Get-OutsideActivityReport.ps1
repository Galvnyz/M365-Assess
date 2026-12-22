<#
.SYNOPSIS
    Reports mail and files that reached people outside the organisation.
.DESCRIPTION
    Settings show how data could leave a tenant. This report lists what the
    Exchange message trace and the unified audit log recorded as leaving, and
    when a way out was opened:

      Forward        Messages Exchange delivered to, or blocked for, each outside
                     address that a mailbox forward or rule sends to (90 days).
      FileAccess     Files that guests and anonymous link users opened or
                     downloaded (30 days).
      Sharing        Files and sites shared with guests or with anyone (30 days).
      Export         eDiscovery exports that were started (180 days).
      ForwardChange  Forwarding to an outside address that was set, when, and by
                     which account (180 days).

    Every run also writes one Coverage row per activity. It says how much of the
    period was read, so that no activity is never confused with activity that
    could not be read.

    The report does not judge whether the activity was expected. It cannot see
    files copied after a normal download or how much data an app read.

    Requires an active Exchange Online connection with View-Only Organization
    Management, and View-Only Audit Logs (in the Compliance Management role
    group) for everything except Forward.
.PARAMETER AccessDays
    How far back to read file access and sharing.
.PARAMETER HistoryDays
    How far back to read exports and forwarding changes. Microsoft 365 keeps
    audit records for 180 days, or a year with E5.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned
    to the pipeline.
.EXAMPLE
    PS> . .\Common\Connect-Service.ps1
    PS> Connect-Service -Service ExchangeOnline
    PS> .\Exchange-Online\Get-OutsideActivityReport.ps1

    Lists outside activity for the default periods.
.EXAMPLE
    PS> .\Exchange-Online\Get-OutsideActivityReport.ps1 -AccessDays 7 -OutputPath '.\outside-activity.csv'

    Reads one week of file access and sharing and writes the report to CSV.
.NOTES
    Author:  Daren9m
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateRange(1, 180)]
    [int]$AccessDays = 30,

    [Parameter()]
    [ValidateRange(1, 365)]
    [int]$HistoryDays = 180,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath
)

# Each source records its own coverage, so one failure must not stop the rest.
$ErrorActionPreference = 'Continue'

. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/ExchangeActivity.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Get-ExoAuditConfig.ps1')

try {
    $null = Get-OrganizationConfig -ErrorAction Stop
}
catch {
    Write-Error 'Not connected to Exchange Online. Run Connect-Service -Service ExchangeOnline first.'
    return
}

$results = [System.Collections.Generic.List[PSCustomObject]]::new()
$anyone = 'Anyone with the link'
$traceDays = 90
$maxRowsPerActivity = 1000
$activityLabels = @{
    Forward       = 'Mail sent to a forwarding address'
    FileAccess    = 'Files opened or downloaded by outsiders'
    Sharing       = 'Files and sites shared outside'
    Export        = 'eDiscovery export started'
    ForwardChange = 'Outside forwarding set'
}

# ------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------
function ConvertTo-ActivityRow {
    <#
    .SYNOPSIS
        Builds one report row, with every column present and times in ISO 8601 UTC.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [string]$RecordType,

        [Parameter(Mandatory)]
        [string]$Activity,

        [Parameter()]
        [hashtable]$Value = @{}
    )

    $row = [ordered]@{ RecordType = $RecordType; Activity = $Activity }
    # Only the personal mail services are named. Whether a domain is a known partner is for the reader to judge.
    if ("$($Value.OutsideParty)" -match '@') { $Value.PartyType = if ((Get-MailDestinationType -Address $Value.OutsideParty) -eq 'Personal mail') { 'Personal mail' } else { 'Other organization' } }
    foreach ($name in 'OutsideParty', 'PartyType', 'Account', 'Item', 'Events', 'Delivered', 'NotDelivered', 'Opened', 'Downloaded', 'Files', 'FirstSeen', 'LastSeen', 'State', 'Days', 'Detail') {
        $cell = $Value[$name]
        $row[$name] = if ($cell -is [datetime]) { $cell.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture) } else { $cell }
    }
    return [PSCustomObject]$row
}

function Write-ActivityCoverage {
    <#
    .SYNOPSIS
        Records how completely one activity was read.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Activity,

        [Parameter(Mandatory)]
        [int]$Days,

        [Parameter()]
        [int]$Events,

        [Parameter()]
        [AllowEmptyCollection()]
        [string[]]$Problem = @(),

        [Parameter()]
        [switch]$NotCollected,

        [Parameter()]
        [string]$Note = ''
    )

    $state = if ($NotCollected) { 'Not collected' } elseif ($Problem.Count) { 'Partial' } else { 'Complete' }
    $detail = @(@($Problem | Select-Object -Unique) + $Note | Where-Object { $_ }) -join ' '
    $value = @{ Events = $(if ($NotCollected) { '' } else { $Events }); State = $state; Days = $Days; Detail = $detail }
    $results.Add((ConvertTo-ActivityRow -RecordType 'Coverage' -Activity $activityLabels[$Activity] -Value $value))
    if ($Problem.Count) { Write-Warning "$($activityLabels[$Activity]): $($Problem[0])" }
}

function Get-OutsideParty {
    <#
    .SYNOPSIS
        Names the outsider behind an audit account, or returns '' for anyone else.
    .DESCRIPTION
        Guests appear as user_domain.com#ext#@tenant, people who used a link
        without a guest account as urn:spo:guest#address, and anonymous link
        users as anonymous or urn:spo:anon#id.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter()]
        [AllowNull()]
        [AllowEmptyString()]
        [string]$UserId
    )

    if ($UserId -match '^(anonymous$|urn:spo:anon)') { return $anyone }
    if ($UserId -match '^urn:spo:guest#(.+)$') { return $Matches[1].ToLowerInvariant() }
    if ($UserId -match '^(.+)#ext#') {
        $name = $Matches[1]
        $at = $name.LastIndexOf('_')
        if ($at -gt 0) { $name = "$($name.Substring(0, $at))@$($name.Substring($at + 1))" }
        return $name.ToLowerInvariant()
    }
    return ''
}

function Get-AuditEvent {
    <#
    .SYNOPSIS
        Reads audit records and returns their parsed detail with a UTC time.
    .DESCRIPTION
        Once the log refuses one search, the others would fail the same way, so
        they are not tried.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [string[]]$Operations,

        [Parameter(Mandatory)]
        [int]$Days,

        [Parameter()]
        [int]$MaxSeconds = 180,

        [Parameter()]
        [scriptblock]$Where
    )

    $problems = [System.Collections.Generic.List[string]]::new()
    if ($script:auditBlocked) {
        return [PSCustomObject]@{ NotCollected = $true; Problems = @($script:auditBlocked); Events = @() }
    }
    $search = @{ StartDate = $now.AddDays(-$Days); EndDate = $now; Operations = $Operations; MaxSeconds = $MaxSeconds }
    if ($Where) { $search['Where'] = $Where }
    $read = Get-AuditLogRecord @search
    foreach ($problem in $read.Errors) { $problems.Add($problem) }
    if (-not $read.Complete -and $read.Examined -eq 0) {
        $script:auditBlocked = $problems[0]
        return [PSCustomObject]@{ NotCollected = $true; Problems = $problems.ToArray(); Events = @() }
    }
    if (-not $read.Complete -and $read.CoveredFrom) { $problems.Add("Read in full from $($read.CoveredFrom.ToString('yyyy-MM-dd')).") }
    if ($script:auditDoubt) { $problems.Add($script:auditDoubt) }

    $unreadable = 0
    $events = foreach ($record in $read.Records) {
        try { $data = "$($record.AuditData)" | ConvertFrom-Json -ErrorAction Stop }
        catch { $unreadable++; continue }
        $time = [datetime]::MinValue
        $styles = [System.Globalization.DateTimeStyles]'AdjustToUniversal, AssumeUniversal'
        $created = if ($data.CreationTime -is [datetime]) { $data.CreationTime.ToString('s') } else { "$($data.CreationTime)" }
        $known = [datetime]::TryParse($created, [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$time)
        [PSCustomObject]@{ Data = $data; Time = $(if ($known) { $time }); Operation = "$($data.Operation)"; User = "$($data.UserId)" }
    }
    if ($unreadable) { $problems.Add("$unreadable audit record(s) could not be read.") }
    return [PSCustomObject]@{ NotCollected = $false; Problems = $problems.ToArray(); Events = @($events) }
}

function Get-EventProperty {
    <#
    .SYNOPSIS
        Reads a named value from an audit record's parameter lists.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [object]$Data,

        [Parameter(Mandatory)]
        [string]$Name
    )

    foreach ($property in @($Data.Parameters) + @($Data.OperationProperties)) {
        if ($null -ne $property -and "$($property.Name)" -eq $Name) { return "$($property.Value)" }
    }
    return ''
}

function Get-OutsideTarget {
    <#
    .SYNOPSIS
        Returns the outside addresses in the text of a forwarding setting.
    .DESCRIPTION
        A setting can name a directory recipient instead of an address. It is
        looked up, because a mail contact can point outside. A name that no
        longer resolves is returned as it is, so it is not lost.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter()]
        [AllowEmptyString()]
        [string]$Text
    )

    if ([string]::IsNullOrWhiteSpace($Text)) { return @() }
    $addresses = @(Get-SmtpAddressFromRecipient -Recipient $Text)
    if ($addresses.Count -eq 0) {
        if (-not $recipientCache.ContainsKey($Text)) {
            try {
                $recipient = Invoke-ExoWithRetry -ScriptBlock { Get-Recipient -Identity $Text -ErrorAction Stop }
                $resolved = if ($recipient.ExternalEmailAddress) { "$($recipient.ExternalEmailAddress)" } else { "$($recipient.PrimarySmtpAddress)" }
                $recipientCache[$Text] = $resolved -replace '^smtp:', ''
            }
            catch { $recipientCache[$Text] = $Text }
        }
        $addresses = @($recipientCache[$Text])
    }
    return @($addresses | Where-Object { $_ -and (Test-ExternalAddress -Address $_ -AcceptedDomains $acceptedDomains) } |
            ForEach-Object { $_.ToLowerInvariant() } | Select-Object -Unique)
}

function Get-LargestRow {
    <#
    .SYNOPSIS
        Keeps the rows with the most events, so one busy link cannot fill the report.
    #>
    [CmdletBinding()]
    param(
        [Parameter()]
        [AllowEmptyCollection()]
        [object[]]$Row = @()
    )

    return @($Row | Sort-Object -Property @{ Expression = 'Events'; Descending = $true }, OutsideParty, Item | Select-Object -First $maxRowsPerActivity)
}

$now = (Get-Date).ToUniversalTime()
$recipientCache = @{}

# An empty audit log means nothing when recording is off.
$script:auditBlocked = ''
$script:auditDoubt = ''
try {
    if (-not (Get-ExoAuditConfig).Enabled) { $script:auditBlocked = 'Audit recording is turned off in this tenant.' }
}
catch {
    Write-Verbose "Audit recording could not be verified: $($_.Exception.Message)"
    $script:auditDoubt = 'Whether audit recording is on could not be verified.'
}

# Outside addresses are recognised by the tenant's own mail domains.
$acceptedDomains = @()
$domainProblem = ''
try {
    $acceptedDomains = @(Invoke-ExoWithRetry -ScriptBlock { Get-AcceptedDomain -ErrorAction Stop } |
            ForEach-Object { "$($_.DomainName)".ToLowerInvariant() } | Where-Object { $_ })
    if ($acceptedDomains.Count -eq 0) { throw 'No accepted domains were returned.' }
}
catch { $domainProblem = "Outside addresses cannot be told apart, because the tenant's mail domains could not be read: $($_.Exception.Message)" }

# ------------------------------------------------------------------
# Forwarding that was set: when, and by which account
# ------------------------------------------------------------------
$forwards = [ordered]@{}
$noteForward = {
    param([string]$Address, [string]$Account, [string]$How)
    if (-not $forwards.Contains($Address)) {
        $forwards[$Address] = @{ Accounts = [System.Collections.Generic.List[string]]::new(); How = [System.Collections.Generic.List[string]]::new() }
    }
    if ($Account -and -not $forwards[$Address].Accounts.Contains($Account)) { $forwards[$Address].Accounts.Add($Account) }
    if (-not $forwards[$Address].How.Contains($How)) { $forwards[$Address].How.Add($How) }
}

$changes = [System.Collections.Generic.List[object]]::new()
if ($domainProblem) {
    Write-ActivityCoverage -Activity ForwardChange -Days $HistoryDays -NotCollected -Problem $domainProblem
}
else {
    $read = Get-AuditEvent -Operations 'New-InboxRule', 'Set-InboxRule', 'UpdateInboxRules', 'Set-Mailbox', 'New-TransportRule', 'Set-TransportRule' -Days $HistoryDays
    foreach ($entry in $read.Events) {
        $data = $entry.Data
        if ("$($data.ResultStatus)" -in 'False', 'Failed') { continue }
        $texts = @()
        $item = ''
        $account = ''
        switch ($entry.Operation) {
            { $_ -in 'New-InboxRule', 'Set-InboxRule' } {
                $texts = foreach ($name in 'ForwardTo', 'ForwardAsAttachmentTo', 'RedirectTo') { Get-EventProperty -Data $data -Name $name }
                $account = Get-EventProperty -Data $data -Name 'Mailbox'
                if (-not $account) { $account = if ($data.MailboxOwnerUPN) { "$($data.MailboxOwnerUPN)" } else { $entry.User } }
                $rule = Get-EventProperty -Data $data -Name 'Name'
                if (-not $rule) { $rule = "$($data.ObjectId)" }
                $item = "Inbox rule '$rule'"
                break
            }
            'UpdateInboxRules' {
                # Outlook writes the whole rule as JSON.
                if ((Get-EventProperty -Data $data -Name 'RuleOperation') -match 'Remove|Delete') { break }
                $actions = Get-EventProperty -Data $data -Name 'RuleActions'
                $parsed = try { $actions | ConvertFrom-Json -ErrorAction Stop } catch { $null }
                $texts = if ($parsed) {
                    foreach ($action in @($parsed | Where-Object { "$($_.ActionType)" -match 'Forward|Redirect' })) { @($action.Recipients) | ForEach-Object { "$_" } }
                }
                elseif ($actions -match 'Forward|Redirect') { $actions }
                $account = if ($data.MailboxOwnerUPN) { "$($data.MailboxOwnerUPN)" } else { $entry.User }
                $item = "Inbox rule '$(Get-EventProperty -Data $data -Name 'RuleName')'"
                break
            }
            'Set-Mailbox' {
                $texts = foreach ($name in 'ForwardingSmtpAddress', 'ForwardingAddress') { Get-EventProperty -Data $data -Name $name }
                $account = Get-EventProperty -Data $data -Name 'Identity'
                if (-not $account) { $account = "$($data.ObjectId)" }
                $item = 'Mailbox forwarding'
                break
            }
            default {
                $texts = foreach ($name in 'RedirectMessageTo', 'BlindCopyTo', 'AddToRecipients', 'CopyTo', 'ModerateMessageByUser') { Get-EventProperty -Data $data -Name $name }
                $rule = Get-EventProperty -Data $data -Name 'Name'
                if (-not $rule) { $rule = Get-EventProperty -Data $data -Name 'Identity' }
                if (-not $rule) { $rule = "$($data.ObjectId)" }
                $item = "Mail flow rule '$rule'"
            }
        }
        foreach ($address in @($texts | ForEach-Object { Get-OutsideTarget -Text $_ } | Select-Object -Unique)) {
            $setBy = if ($account -and $account -ne $entry.User) { "$item for $account" } else { $item }
            $changes.Add((ConvertTo-ActivityRow -RecordType 'ForwardChange' -Activity $activityLabels.ForwardChange -Value @{
                        OutsideParty = $address; Account = $entry.User; Item = $setBy; Events = 1; FirstSeen = $entry.Time; LastSeen = $entry.Time; Days = $HistoryDays
                        State = 'Recorded'; Detail = $entry.Operation
                    }))
            $on = if ($entry.Time) { " set on $($entry.Time.ToString('yyyy-MM-dd'))" } else { '' }
            & $noteForward $address $account "$item$on"
        }
    }
    $note = 'Microsoft 365 keeps these records for 180 days, or a year with E5.'
    Write-ActivityCoverage -Activity ForwardChange -Days $HistoryDays -Events $changes.Count -Problem $read.Problems -NotCollected:$read.NotCollected -Note $note
}

# ------------------------------------------------------------------
# Mail sent to outside forwards: did Exchange deliver it?
# ------------------------------------------------------------------
if ($domainProblem) {
    Write-ActivityCoverage -Activity Forward -Days $traceDays -NotCollected -Problem $domainProblem
}
else {
    $problems = [System.Collections.Generic.List[string]]::new()
    try {
        $mailboxes = @(Invoke-ExoWithRetry -ScriptBlock {
                Get-EXOMailbox -ResultSize Unlimited -Properties ForwardingSmtpAddress, ForwardingAddress -ErrorAction Stop
            } | Where-Object { $_.ForwardingSmtpAddress -or $_.ForwardingAddress })
        $unresolved = 0
        foreach ($mailbox in $mailboxes) {
            $owner = if ($mailbox.UserPrincipalName) { "$($mailbox.UserPrincipalName)" } else { "$($mailbox.PrimarySmtpAddress)" }
            try {
                foreach ($target in (Get-MailboxForwardTarget -Mailbox $mailbox)) {
                    if (Test-ExternalAddress -Address $target -AcceptedDomains $acceptedDomains) { & $noteForward $target.ToLowerInvariant() $owner 'Mailbox forwarding, on now' }
                }
            }
            catch { $unresolved++ }
        }
        if ($unresolved) { $problems.Add("The forwarding address of $unresolved mailbox(es) could not be looked up.") }
    }
    catch { $problems.Add("Mailboxes could not be listed: $($_.Exception.Message)") }

    try {
        $transportRules = @(Invoke-ExoWithRetry -ScriptBlock { Get-TransportRule -ResultSize Unlimited -ErrorAction Stop } | Where-Object { $null -ne $_ -and "$($_.State)" -ne 'Disabled' })
        foreach ($rule in $transportRules) {
            foreach ($recipient in (Get-TransportRuleRecipient -Rule $rule)) {
                if (-not $recipient.Resolved) { $problems.Add("A recipient of the mail flow rule '$($rule.Name)' could not be looked up.") }
                elseif (Test-ExternalAddress -Address $recipient.Address -AcceptedDomains $acceptedDomains) {
                    & $noteForward $recipient.Address.ToLowerInvariant() '' "Mail flow rule '$($rule.Name)', on now"
                }
            }
        }
    }
    catch { $problems.Add("Mail flow rules could not be read: $($_.Exception.Message)") }

    $trace = Get-RecipientTraceSummary -RecipientAddress @($forwards.Keys) -Days $traceDays
    foreach ($problem in $trace.Errors) { $problems.Add($problem) }
    $traced = @{}
    foreach ($row in $trace.Rows) { $traced[$row.Address] = $row }
    $rows = foreach ($address in $forwards.Keys) {
        $row = $traced[$address]
        $known = $row -and ($row.Complete -or $row.Messages -gt 0)
        $accounts = $forwards[$address].Accounts
        $value = @{
            OutsideParty = $address
            Account      = "$(@($accounts | Select-Object -First 20) -join '; ')$(if ($accounts.Count -gt 20) { "; and $($accounts.Count - 20) more" })"
            Item         = @($forwards[$address].How | Select-Object -First 5) -join '; '
            State        = if (-not $known) { 'Not collected' } elseif ($row.Complete) { 'Recorded' } else { 'Partial' }
            Days         = $traceDays
            Detail       = if ($known) { "Every message to this address counts, including mail sent there by hand. Senders: $($row.Senders)." }
            elseif ($address -notmatch '@') { 'This recipient no longer exists, so its mail could not be traced.' }
            else { 'The message trace could not be read for this address.' }
        }
        if ($known) {
            $value.Events = $row.Messages
            $value.Delivered = $row.Delivered
            $value.NotDelivered = $row.NotDelivered
            $value.FirstSeen = $row.FirstSeen
            $value.LastSeen = if ($row.LastDelivered) { $row.LastDelivered } else { $row.LastSeen }
        }
        ConvertTo-ActivityRow -RecordType 'Forward' -Activity $activityLabels.Forward -Value $value
    }
    $rows = @($rows)
    $note = "Inbox rules count only when the audit log shows them being set in the last $HistoryDays days. The Compromise section reads every current inbox rule."
    Write-ActivityCoverage -Activity Forward -Days $traceDays -Events ($rows | Measure-Object -Property Events -Sum).Sum -Problem $problems.ToArray() -Note $note
    foreach ($row in ($rows | Sort-Object -Property @{ Expression = { [int]$_.Delivered }; Descending = $true }, OutsideParty)) { $results.Add($row) }
}
foreach ($row in ($changes | Sort-Object -Property FirstSeen -Descending)) { $results.Add($row) }

# ------------------------------------------------------------------
# Files and sites shared outside
# ------------------------------------------------------------------
$sharingSearch = @{
    Operations = 'AnonymousLinkCreated', 'SharingInvitationCreated', 'AddedToSecureLink', 'SharingSet'
    Days       = $AccessDays
    # Most sharing records are about people inside. Only these name an outsider.
    Where      = { param($record) "$($record.Operations)" -in 'AnonymousLinkCreated', 'SharingInvitationCreated' -or "$($record.AuditData)" -match '"TargetUserOrGroupType"\s*:\s*"Guest"' }
}
$read = Get-AuditEvent @sharingSearch
$linkMakers = @{}
$groups = @{}
foreach ($entry in $read.Events) {
    $object = "$($entry.Data.ObjectId)"
    if ($entry.Operation -eq 'AnonymousLinkCreated') {
        $party = $anyone
        if ($object) { $linkMakers[$object] = $entry.User }
    }
    else {
        $target = "$($entry.Data.TargetUserOrGroupName)"
        $party = Get-OutsideParty -UserId $target
        if (-not $party) { $party = if ($target) { $target.ToLowerInvariant() } else { 'A guest the record does not name' } }
    }
    $key = "$party|$($entry.User)"
    if (-not $groups.ContainsKey($key)) {
        $groups[$key] = @{ Party = $party; Account = $entry.User; Events = 0; Times = [System.Collections.Generic.List[datetime]]::new()
            Files = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            Sites = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        }
    }
    $group = $groups[$key]
    $group.Events++
    if ($entry.Time) { $group.Times.Add($entry.Time) }
    if ($object) { $null = $group.Files.Add($object) }
    if ($entry.Data.SiteUrl) { $null = $group.Sites.Add("$($entry.Data.SiteUrl)") }
}
$rows = @(foreach ($group in $groups.Values) {
        $span = $group.Times | Measure-Object -Minimum -Maximum
        $item = if ($group.Files.Count -eq 1) { @($group.Files)[0] } elseif ($group.Sites.Count -eq 1) { @($group.Sites)[0] } else { "$($group.Sites.Count) sites" }
        ConvertTo-ActivityRow -RecordType 'Sharing' -Activity $activityLabels.Sharing -Value @{
            OutsideParty = $group.Party; Account = $group.Account; Item = $item; Events = $group.Events; Files = $group.Files.Count
            FirstSeen = $span.Minimum; LastSeen = $span.Maximum; Days = $AccessDays; State = 'Recorded'
        }
    })
$note = if ($rows.Count -gt $maxRowsPerActivity) { "The $maxRowsPerActivity busiest of $($rows.Count) rows are listed." } else { '' }
Write-ActivityCoverage -Activity Sharing -Days $AccessDays -Events $read.Events.Count -Problem $read.Problems -NotCollected:$read.NotCollected -Note $note
foreach ($row in (Get-LargestRow -Row $rows)) { $results.Add($row) }

# ------------------------------------------------------------------
# Files opened or downloaded by outsiders
# ------------------------------------------------------------------
# The log has no reliable filter for outsiders, so downloads by everyone are
# read and only the outsiders' records are kept. That can take a while in a
# busy tenant, which is why this search has a time limit.
$outsiderOnly = { param($record) "$($record.UserIds)" -match '^(anonymous$|urn:spo:(anon|guest))|#ext#' }
$links = Get-AuditEvent -Operations 'AnonymousLinkUsed', 'SecureLinkUsed' -Days $AccessDays -Where $outsiderOnly
$downloads = Get-AuditEvent -Operations 'FileDownloaded', 'FileSyncDownloadedFull', 'FileSyncDownloadedPartial' -Days $AccessDays -MaxSeconds 300 -Where $outsiderOnly
$groups = @{}
foreach ($entry in @($links.Events) + @($downloads.Events)) {
    $party = Get-OutsideParty -UserId $entry.User
    if (-not $party) { continue }
    $object = "$($entry.Data.ObjectId)"
    # An anonymous link names no person, so the file is the useful detail.
    $place = if ($party -eq $anyone -or -not $entry.Data.SiteUrl) { $object } else { "$($entry.Data.SiteUrl)" }
    $key = "$party|$place"
    if (-not $groups.ContainsKey($key)) {
        $groups[$key] = @{ Party = $party; Place = $place; Opened = 0; Downloaded = 0; Times = [System.Collections.Generic.List[datetime]]::new()
            Files = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        }
    }
    $group = $groups[$key]
    if ($entry.Operation -like '*LinkUsed') { $group.Opened++ } else { $group.Downloaded++ }
    if ($entry.Time) { $group.Times.Add($entry.Time) }
    if ($object) { $null = $group.Files.Add($object) }
}
$rows = @(foreach ($group in $groups.Values) {
        $span = $group.Times | Measure-Object -Minimum -Maximum
        ConvertTo-ActivityRow -RecordType 'FileAccess' -Activity $activityLabels.FileAccess -Value @{
            OutsideParty = $group.Party; Account = $(if ($group.Party -eq $anyone) { $linkMakers[$group.Place] }); Item = $group.Place
            Events = $group.Opened + $group.Downloaded; Opened = $group.Opened; Downloaded = $group.Downloaded; Files = $group.Files.Count
            FirstSeen = $span.Minimum; LastSeen = $span.Maximum; Days = $AccessDays; State = 'Recorded'
            Detail = $(if ($group.Party -eq $anyone -and $linkMakers[$group.Place]) { 'The account made the link in this period.' })
        }
    })
$note = 'Guests who only viewed a file in the browser through their own access are not counted.'
if ($rows.Count -gt $maxRowsPerActivity) { $note = "The $maxRowsPerActivity busiest of $($rows.Count) rows are listed. $note" }
$coverage = @{
    Events       = ($rows | Measure-Object -Property Events -Sum).Sum
    Problem      = @($links.Problems) + @($downloads.Problems)
    NotCollected = $links.NotCollected -and $downloads.NotCollected
    Note         = $note
}
Write-ActivityCoverage -Activity FileAccess -Days $AccessDays @coverage
foreach ($row in (Get-LargestRow -Row $rows)) { $results.Add($row) }

# ------------------------------------------------------------------
# eDiscovery exports
# ------------------------------------------------------------------
$read = Get-AuditEvent -Operations 'PurviewSearchExportJobSubmitted', 'ReviewSetExportJobSubmitted', 'SearchExported', 'SearchExportDownloaded' -Days $HistoryDays
$rows = @(foreach ($entry in ($read.Events | Sort-Object -Property Time -Descending)) {
        $data = $entry.Data
        $names = @(@($data.CaseName, $data.Case, $data.ExportName, $data.SearchName, $data.ObjectId) | Where-Object { $_ } | ForEach-Object { "$_" } | Select-Object -Unique -First 3)
        ConvertTo-ActivityRow -RecordType 'Export' -Activity $activityLabels.Export -Value @{
            Account = $entry.User; Item = $names -join ' / '; Events = 1; FirstSeen = $entry.Time; LastSeen = $entry.Time; Days = $HistoryDays
            State = 'Recorded'; Detail = $entry.Operation
        }
    })
Write-ActivityCoverage -Activity Export -Days $HistoryDays -Events $rows.Count -Problem $read.Problems -NotCollected:$read.NotCollected -Note 'A record shows that an export was started, not where the files went.'
foreach ($row in $rows) { $results.Add($row) }

Write-Verbose "Outside activity rows: $($results.Count)"

if ($OutputPath) {
    $results | Export-Csv -Path $OutputPath -Encoding UTF8
    Write-Output "Exported $($results.Count) outside activity rows to $OutputPath"
}
else {
    Write-Output $results
}
