# ------------------------------------------------------------------
# Helper: Assert-GraphConnection — verify Graph SDK is connected
# Returns $true if connected, $false (with Write-Error) if not.
# Used by collectors to fail fast with a consistent message.
# ------------------------------------------------------------------
function Assert-GraphConnection {
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    try {
        $context = Get-MgContext
        if (-not $context) {
            Write-Error "Not connected to Microsoft Graph. Run Connect-Service -Service Graph first."
            return $false
        }
    }
    catch {
        Write-Error "Not connected to Microsoft Graph. Run Connect-Service -Service Graph first."
        return $false
    }
    return $true
}

function Test-GraphTokenValid {
    [CmdletBinding()]
    [OutputType([bool])]
    param()
    try {
        $ctx = Get-MgContext
        return ($null -ne $ctx -and $null -ne $ctx.TenantId)
    }
    catch {
        return $false
    }
}

function Export-AssessmentCsv {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Data,

        [Parameter(Mandatory)]
        [string]$Label
    )

    if ($Data.Count -eq 0) {
        return 0
    }

    $Data | Export-Csv -Path $Path -Encoding UTF8
    Write-Verbose "$Label`: Exported $($Data.Count) items to $Path"
    return $Data.Count
}

# ------------------------------------------------------------------
# Helper: Write-AssessmentLog — timestamped log file entries
# ------------------------------------------------------------------
function Write-AssessmentLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('INFO', 'WARN', 'ERROR')]
        [string]$Level,

        [Parameter(Mandatory)]
        [string]$Message,

        [Parameter()]
        [string]$Detail,

        [Parameter()]
        [string]$Section,

        [Parameter()]
        [string]$Collector
    )

    if (-not $script:logFilePath) { return }

    $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'
    $prefix = "[$ts] [$Level]"
    if ($Section) { $prefix += " [$Section]" }
    if ($Collector) { $prefix += " [$Collector]" }

    $logLine = "$prefix $Message"
    Add-Content -Path $script:logFilePath -Value $logLine -Encoding UTF8

    if ($Detail) {
        $detailLines = $Detail -split "`n" | ForEach-Object { "    $_" }
        foreach ($line in $detailLines) {
            Add-Content -Path $script:logFilePath -Value $line -Encoding UTF8
        }
    }
}

# ------------------------------------------------------------------
# Helper: Get-RecommendedAction — match error to guidance
# ------------------------------------------------------------------
function Get-RecommendedAction {
    [CmdletBinding()]
    param([string]$ErrorMessage)

    # A collector that knows the cause ends its warning with the fix (#1300).
    if ($ErrorMessage -match '(?s)^GraphCollectionIncomplete: .*\bTo fix: (?<fix>\S.*)$') {
        $fix = $Matches.fix.Trim()
        return $fix.Substring(0, 1).ToUpperInvariant() + $fix.Substring(1)
    }

    $actionPatterns = @(
        @{ Pattern = 'role assigned to application .*?(?:isn.t|is not) supported'; Action = 'Check the enterprise application in this tenant for Global Reader and Security Reader or equivalent workload access. Verify Exchange.ManageAsApp on the correct resource. Reconnect after changes propagate.' }
        @{ Pattern = 'Get-(?:DlpCompliancePolicy|DlpComplianceRule|Label(?:Policy)?|RetentionCompliancePolicy)\b.*(?:not recognized|not available|not found)'; Action = 'Verify that the Purview session exposes this command. Check Purview roles, licensing and, for app-only access, Exchange.ManageAsApp on Office 365 Exchange Online (in GCC High and DoD, on Microsoft Exchange Online Protection).' }
        # More specific than the generic WAM pattern below — the GCC High Power BI
        # failure carries both "WAM Error" and the redirect-uri text, so this must
        # be matched first to point the user at the sovereign portal (#943).
        @{ Pattern = 'Invalid redirect uri|IncorrectConfiguration'; Action = 'Power BI app-registration redirect URI mismatch (common in GCC High). In https://portal.azure.us > App registrations > your app > Authentication, add the WAM broker redirect URI shown in the error (ms-appx-web://microsoft.aad.brokerplugin/<client-id>). Or skip the WAM broker entirely with certificate auth (-ClientId/-CertificateThumbprint).' }
        @{ Pattern = 'WAM|broker|RuntimeBroker|Object reference not set to an instance'; Action = 'WAM broker issue. For Exchange/Purview try -DisableWAM; for Graph try -UseDeviceCode or a supported terminal. Alternatively use certificate auth (-ClientId/-CertificateThumbprint), or -SkipConnection with a pre-existing session.' }
        # Before the generic 'not found' pattern: a missing Graph object is not a missing module (#1290).
        @{ Pattern = 'HTTP[= ]404|Request_ResourceNotFound|NotFound \(Not Found\)'; Action = 'Microsoft Graph did not find this item in the tenant. It may have been deleted, belong to another tenant (for example a partner group) or not be offered here. Running again will not change that.' }
        @{ Pattern = '401|Unauthorized'; Action = 'Re-authenticate or ensure admin consent has been granted for the required scopes.' }
        @{ Pattern = '403|Forbidden|Insufficient privileges'; Action = 'Grant the required Graph/API permissions to the app registration or user account.' }
        @{ Pattern = 'not recognized|not found|not installed'; Action = 'Ensure the required PowerShell module is installed and the service is connected.' }
        @{ Pattern = 'not connected'; Action = 'Connect to the required service before running this section. Check connection errors above.' }
        @{ Pattern = 'timeout|timed out'; Action = 'Network timeout. Check connectivity and retry.' }
    )

    foreach ($entry in $actionPatterns) {
        if ($ErrorMessage -match $entry.Pattern) {
            return $entry.Action
        }
    }
    return 'Review the error details in _Assessment-Log.txt and retry.'
}

# ------------------------------------------------------------------
# Helper: Export-IssueReport — write _Assessment-Issues.log
# ------------------------------------------------------------------
function Export-IssueReport {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Issues,

        [Parameter()]
        [string]$TenantName,

        [Parameter()]
        [string]$OutputPath,

        [Parameter()]
        [string]$Version
    )

    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('=' * 80)
    $lines.Add('  M365 Assessment Issue Report')
    if ($Version) { $lines.Add("  Version:   v$Version") }
    $lines.Add("  Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
    if ($TenantName) { $lines.Add("  Tenant:    $TenantName") }
    if ($OutputPath) { $lines.Add("  Output:    $OutputPath") }
    $lines.Add('=' * 80)
    $lines.Add('')

    $total = $Issues.Count
    $idx = 0
    foreach ($issue in $Issues) {
        $idx++
        $lines.Add("--- Issue $idx / $total " + ('-' * 50))
        $lines.Add("Severity:    $($issue.Severity)")
        $lines.Add("Section:     $($issue.Section)")
        $lines.Add("Collector:   $($issue.Collector)")
        $lines.Add("Description: $($issue.Description)")
        $lines.Add("Error:       $($issue.ErrorMessage)")
        $lines.Add("Action:      $($issue.Action)")
        $lines.Add('-' * 72)
        $lines.Add('')
    }

    $errorCount = ($Issues | Where-Object { $_.Severity -eq 'ERROR' }).Count
    $warnCount = ($Issues | Where-Object { $_.Severity -eq 'WARNING' }).Count
    $infoCount = ($Issues | Where-Object { $_.Severity -eq 'INFO' }).Count

    $lines.Add('=' * 80)
    $lines.Add("  Summary: $errorCount errors, $warnCount warnings, $infoCount info")
    $lines.Add('=' * 80)

    Set-Content -Path $Path -Value ($lines -join "`n") -Encoding UTF8
}

# ------------------------------------------------------------------
# Console display helpers (colorblind-friendly palette)
# ------------------------------------------------------------------
function Show-AssessmentHeader {
    [CmdletBinding()]
    param([string]$TenantName, [string]$OutputPath, [string]$LogPath, [string]$Version)

    # Use host colors so redirected output stays free of hard-coded escape sequences.
    Write-Host ''
    Write-Host '    ▄█▄    ▄█▄' -ForegroundColor Blue
    Write-Host '  ▄█████▄▄█████▄    ' -ForegroundColor Blue -NoNewline
    $title = if ($Version) { "M365 Assess  v$Version" } else { 'M365 Assess' }
    Write-Host $title -ForegroundColor White
    Write-Host '  ███▀██████▀ ' -ForegroundColor Blue -NoNewline
    Write-Host '▄█' -ForegroundColor Cyan
    Write-Host '  ██▀  ▀██▀ ' -ForegroundColor Blue -NoNewline
    Write-Host '▄███    ' -ForegroundColor Cyan -NoNewline
    Write-Host 'Read-only security checks for Microsoft 365'
    Write-Host '    ▄██▄  ▄████▀' -ForegroundColor Cyan
    Write-Host '      ▀██████▀      ' -ForegroundColor Cyan -NoNewline
    Write-Host 'by Galvnyz' -ForegroundColor DarkGray
    Write-Host '        ▀██▀' -ForegroundColor Cyan
    Write-Host ''
    if ($TenantName) {
        $tenantLine = $TenantName
        if ($tenantLine.Length -gt 52) { $tenantLine = $tenantLine.Substring(0, 49) + '...' }
        Write-Host "  Target   $tenantLine" -ForegroundColor White
    }
    if ($OutputPath) {
        Write-Host "  Output   $OutputPath" -ForegroundColor DarkGray
    }
    if ($LogPath) {
        Write-Host "  Log      $LogPath" -ForegroundColor DarkGray
    }
    if ($TenantName -or $OutputPath -or $LogPath) { Write-Host '' }
}

function Format-ElapsedTime {
    <#
    .SYNOPSIS
        Formats a duration as minutes and seconds, with hours when there are any.
    .DESCRIPTION
        The mm format specifier drops whole hours, so a run of 77 minutes read as
        17:49. Hours count past a day.
    .PARAMETER Duration
        Elapsed time to format.
    .EXAMPLE
        Format-ElapsedTime -Duration ([timespan]::FromSeconds(4669))
        Returns 01:17:49.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][timespan]$Duration)

    $minutes = '{0:d2}:{1:d2}' -f $Duration.Minutes, $Duration.Seconds
    $hours = [int][Math]::Floor($Duration.TotalHours)
    if ($hours) { return '{0:d2}:{1}' -f $hours, $minutes }
    $minutes
}

function Show-Milestone {
    <#
    .SYNOPSIS
        Prints one line with the time since collection started.
    .DESCRIPTION
        Parallel runs show milestones instead of a line per collector and check.
        $script:Milestones is set by the orchestrator for those runs only. The log
        keeps every collector.
    .EXAMPLE
        Show-Milestone -Text 'Building the report'
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Text)

    if (-not $script:Milestones) { return }
    $elapsed = (Get-Date) - $script:Milestones.Start
    Write-Host ('    {0,3}:{1:d2}  {2}' -f [int][Math]::Floor($elapsed.TotalMinutes), $elapsed.Seconds, $Text) -ForegroundColor Cyan
}

function Show-SectionHeader {
    [CmdletBinding()]
    param([string]$Name)

    if ($script:Milestones) {
        $script:Milestones.Position++
        Show-Milestone -Text "Section $($script:Milestones.Position) of $($script:Milestones.Total): $Name"
        return
    }

    $label = " $Name "
    $remaining = [Math]::Max(3, 56 - $label.Length - 3)
    $line = "───${label}" + ('─' * $remaining)
    Write-Host "  $line" -ForegroundColor Cyan
}

function Test-CollectionWarning {
    <#
    .SYNOPSIS
        True for a warning that means a collector could not read everything.
    .EXAMPLE
        Test-CollectionWarning -Message 'Could not read the site list'
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([AllowEmptyString()][string]$Message)
    return $Message -match 'GraphCollectionIncomplete|Could not|Failed to (?:retrieve|get) |Unable to|Cannot index|401|403|Forbidden|permission|consent' -and
        -not (Test-NotProvisionedMessage -Message $Message)
}

function Format-CollectionError {
    <#
    .SYNOPSIS
        Shortens an error to one line for the summary CSV and the issues log.
    .DESCRIPTION
        "$_" on a failed Graph request is the whole HTTP exchange: request line, status
        line, response headers and JSON body. This keeps what a reader needs (method,
        path, status, error code and message) and leaves out headers, query values and
        object IDs. Other messages only lose their line breaks. The assessment log
        still records the original text (#1290).
    .PARAMETER Message
        Error or warning text.
    .EXAMPLE
        Format-CollectionError -Message "Could not read groups: $_"
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowEmptyString()][AllowNull()][string]$Message)

    if (-not $Message) { return '' }
    $exchange = [regex]::Match($Message, '(?s)\b(?<method>GET|POST|PUT|PATCH|DELETE) https?://[^/\s]+(?<path>/[^\s?]*)\S*\s+HTTP/[\d.]+ (?<status>\d{3}[^\r\n]*)\r?\n(?<rest>.*)$')
    $text = $Message
    if ($exchange.Success) {
        $body = $exchange.Groups['rest'].Value
        $code = [regex]::Match($body, '(?s)"error"\s*:\s*\{.*?"code"\s*:\s*"(?<value>[^"]+)"').Groups['value'].Value
        $detail = [regex]::Match($body, '(?s)"error"\s*:\s*\{.*?"message"\s*:\s*"(?<value>(?:[^"\\]|\\.)*)"').Groups['value'].Value
        $path = $exchange.Groups['path'].Value -replace '[^/]*(@|%40)[^/]*', '{id}'
        $text = $Message.Substring(0, $exchange.Index) + "$($exchange.Groups['method'].Value) $path returned HTTP $($exchange.Groups['status'].Value.Trim())"
        if ($code) { $text += " ($code)" }
        if ($detail) { $text += ": $($detail -replace '\\[rn]', ' ' -replace '\\"', '"')" }
        $text = $text -replace '(?i)[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}', '{id}'
    }
    $text = ($text -replace '\s+', ' ').Trim()
    if ($text.Length -gt 500) { $text = $text.Substring(0, 500) + '...' }
    return $text
}

function New-CollectionIssue {
    <#
    .SYNOPSIS
        Creates an issue for a warning that leaves collector evidence incomplete.
    .EXAMPLE
        New-CollectionIssue -Message 'GraphCollectionIncomplete: HTTP=400' -Section Identity -Collector Example
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([string]$Message, [string]$Section, [string]$Collector)
    if ($Message -notmatch 'GraphCollectionIncomplete|Could not|Failed to (?:retrieve|get) |Unable to|Cannot index|401|403|Unauthorized|Forbidden|permission|consent|server side error|querying REST') { return }
    $Message = Format-CollectionError -Message $Message
    [PSCustomObject]@{
        Severity = 'WARNING'; Section = $Section; Collector = $Collector
        Description = $Message; ErrorMessage = $Message
        Action = Get-RecommendedAction -ErrorMessage $Message
    }
}

function Merge-CollectionIssue {
    <#
    .SYNOPSIS
        Folds a GraphCollectionIncomplete issue into the collector warning that follows it.
    .DESCRIPTION
        Invoke-SafeGraphRequest warns "GraphCollectionIncomplete: ..." and throws; the
        collector's catch block then writes its own warning for the same failure. Both
        became issues, so one failure was listed twice (#1239). This keeps the
        collector's wording as the description and the Graph detail in ErrorMessage.
    .EXAMPLE
        Merge-CollectionIssue -Issue $collectorIssues
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([AllowEmptyCollection()][object[]]$Issue)
    $list = @($Issue | Where-Object { $_ })
    for ($i = 0; $i -lt $list.Count; $i++) {
        $current = $list[$i]
        $next = if ($i + 1 -lt $list.Count) { $list[$i + 1] } else { $null }
        if ($next -and "$($current.Description)" -like 'GraphCollectionIncomplete*' -and "$($next.Description)" -notlike 'GraphCollectionIncomplete*') {
            [PSCustomObject]@{
                Severity = $next.Severity; Section = $next.Section; Collector = $next.Collector
                Description = $next.Description
                ErrorMessage = "$($next.ErrorMessage) ($($current.Description))"
                Action = $next.Action
            }
            $i++
            continue
        }
        $current
    }
}

function Get-UnevaluatedCheckId {
    <#
    .SYNOPSIS
        Lists the base CheckIds whose result is Unknown, for the log and the issues log.
    .EXAMPLE
        Get-UnevaluatedCheckId -Results $rows
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param([AllowEmptyCollection()][AllowNull()][object[]]$Results)
    @($Results | Where-Object { $_ -and $_.PSObject.Properties['Status'] -and $_.Status -eq 'Unknown' } |
        ForEach-Object { "$($_.CheckId)" -replace '\.\d+$', '' } | Where-Object { $_ } | Sort-Object -Unique)
}

function Get-PartialCollectorIssue {
    <#
    .SYNOPSIS
        Returns an issue for a Partial collector that has none, so every Partial is explained.
    .DESCRIPTION
        A collector is Partial when it wrote a collection warning or returned Unknown rows.
        Warnings that New-CollectionIssue does not recognise (for example "Power Platform
        checks need app-only auth") and child-process collectors left a Partial with no
        entry in the issues log (#1239). Message is the collector's first own warning;
        without one, the first Unknown row's Limitations note is used.
    .EXAMPLE
        Get-PartialCollectorIssue -Status Partial -Results $rows -Section PowerPlatform -Collector 'Power Platform Security Config'
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [string]$Status,
        [AllowEmptyCollection()][object[]]$Results,
        [string]$Message,
        [string]$Section,
        [string]$Collector,
        [switch]$HasIssue
    )
    if ($Status -ne 'Partial' -or $HasIssue) { return }
    $unknown = @($Results | Where-Object { $_ -and $_.PSObject.Properties['Status'] -and $_.Status -eq 'Unknown' })
    $ids = @(Get-UnevaluatedCheckId -Results $Results)
    $description = $Message
    if (-not $description) {
        $note = $unknown | Where-Object { $_.PSObject.Properties['Limitations'] -and $_.Limitations } | Select-Object -First 1
        $description = if ($note) { "$($note.Limitations)" } else { "$($unknown.Count) check(s) could not be evaluated" }
    }
    $description = Format-CollectionError -Message $description
    $detail = if ($ids.Count) { "Not evaluated: $($ids -join ', ')" } else { $description }
    [PSCustomObject]@{
        Severity = 'WARNING'; Section = $Section; Collector = $Collector
        Description = $description; ErrorMessage = $detail
        Action = Get-RecommendedAction -ErrorMessage $description
    }
}

function Show-CollectorResult {
    [CmdletBinding()]
    param(
        [string]$Label,
        [string]$Status,
        [int]$Items,
        [double]$DurationSeconds,
        [string]$ErrorMessage
    )

    if ($script:Milestones) { return }
    $symbol = switch ($Status) {
        'Complete' { [char]0x2713 }
        'Partial'  { [char]0x26A0 }
        'Skipped'  { [char]0x25CB }
        'Failed'   { [char]0x2717 }
        default    { '-' }
    }
    $color = switch ($Status) {
        'Complete' { 'Cyan' }
        'Partial'  { 'Yellow' }
        'Skipped'  { 'DarkGray' }
        'Failed'   { 'Magenta' }
        default    { 'White' }
    }

    $labelPadded = $Label.PadRight(26)
    $unit = if ($Items -eq 1) { 'item' } else { 'items' }

    $detail = switch ($Status) {
        'Complete' {
            $line = '{0,5} {1,-5}   {2,5:F1}s' -f $Items, $unit, $DurationSeconds
            # An unprovisioned workload completes with its checks NotLicensed (#1246)
            if ($ErrorMessage -like 'Not licensed*') { "$line (not licensed)" } else { $line }
        }
        'Partial' { '{0,5} {1,-5}   {2,5:F1}s (incomplete, see log)' -f $Items, $unit, $DurationSeconds }
        'Skipped' {
            if ($ErrorMessage) {
                $shortErr = if ($ErrorMessage.Length -gt 28) { $ErrorMessage.Substring(0, 25) + '...' } else { $ErrorMessage }
                "skipped $([char]0x2014) $shortErr"
            }
            else { 'skipped' }
        }
        'Failed' {
            if ($ErrorMessage) {
                $shortErr = if ($ErrorMessage.Length -gt 28) { $ErrorMessage.Substring(0, 25) + '...' } else { $ErrorMessage }
                "failed  $([char]0x2014) $shortErr"
            }
            else { 'failed' }
        }
        default { '' }
    }

    Write-Host "    $symbol $labelPadded $detail" -ForegroundColor $color
}

function Show-AssessmentSummary {
    [CmdletBinding()]
    param(
        [object[]]$SummaryResults,
        [object[]]$Issues,
        [TimeSpan]$Duration,
        [string]$AssessmentFolder,
        [int]$SectionCount,
        [string]$Version,
        # Collectors that completed with their checks NotLicensed (#1246)
        [string[]]$NotLicensed = @(),
        # Checks that wait on a setup step, from Get-WaitingCheckGroup (#1465)
        [object[]]$Waiting = @()
    )

    $completeCount = @($SummaryResults | Where-Object { $_.Status -eq 'Complete' -and -not $_.Error }).Count
    $partialCount = @($SummaryResults | Where-Object { $_.Status -eq 'Partial' -or ($_.Status -eq 'Complete' -and $_.Error) }).Count
    $skippedCount = @($SummaryResults | Where-Object { $_.Status -eq 'Skipped' }).Count
    $failedCount = @($SummaryResults | Where-Object { $_.Status -eq 'Failed' }).Count
    $totalCollectors = $SummaryResults.Count

    Write-Host ''
    $divider = '  ' + ('─' * 56)
    Write-Host $divider -ForegroundColor DarkCyan
    $completionLabel = if ($partialCount -gt 0 -or $failedCount -gt 0 -or $skippedCount -gt 0) { 'Assessment Finished (incomplete collection)' } else { 'Assessment Complete' }
    Write-Host "    $completionLabel  $([char]0x00B7)  $(Format-ElapsedTime -Duration $Duration) elapsed" -ForegroundColor Cyan
    Write-Host $divider -ForegroundColor DarkCyan
    Write-Host ''
    Write-Host "    Sections: $SectionCount    Collectors: $totalCollectors" -ForegroundColor White

    $statsLine = "    $([char]0x2713) Complete: $completeCount"
    if ($partialCount -gt 0) { $statsLine += "   $([char]0x26A0) Partial: $partialCount" }
    if ($skippedCount -gt 0) { $statsLine += "   $([char]0x25CB) Skipped: $skippedCount" }
    if ($failedCount -gt 0) { $statsLine += "   $([char]0x2717) Failed: $failedCount" }
    Write-Host $statsLine -ForegroundColor White
    $notLicensedNames = @($NotLicensed | Where-Object { $_ } | Sort-Object -Unique)
    if ($notLicensedNames.Count -gt 0) {
        Write-Host "    Not licensed ($($notLicensedNames.Count)): $($notLicensedNames -join ', ')" -ForegroundColor DarkGray
    }

    # Issues summary
    if ($Issues -and $Issues.Count -gt 0) {
        Write-Host ''
        $issueLabel = " Issues ($($Issues.Count)) "
        $issueRemaining = 56 - $issueLabel.Length - 3
        if ($issueRemaining -lt 3) { $issueRemaining = 3 }
        $issueLine = "---${issueLabel}" + ('-' * $issueRemaining)
        Write-Host "  $issueLine" -ForegroundColor Yellow

        foreach ($issue in $Issues) {
            $sym = if ($issue.Severity -eq 'ERROR') { [char]0x2717 } else { [char]0x26A0 }
            $clr = if ($issue.Severity -eq 'ERROR') { 'Magenta' } else { 'Yellow' }
            $desc = $issue.Description
            if ($desc.Length -gt 50) { $desc = $desc.Substring(0, 47) + '...' }
            $collectorDisplay = if ($issue.Collector -and $issue.Collector -ne '(connection)') {
                "$($issue.Collector) $([char]0x2014) "
            }
            elseif ($issue.Collector -eq '(connection)') {
                "$($issue.Section) $([char]0x2014) "
            }
            else { '' }
            Write-Host "    $sym ${collectorDisplay}${desc}" -ForegroundColor $clr
        }

        Write-Host ''
        $logName = if ($script:logFileName) { $script:logFileName } else { '_Assessment-Log.txt' }
        $issueName = if ($script:issueFileName) { $script:issueFileName } else { '_Assessment-Issues.log' }
        $logRelPath = if ($AssessmentFolder) { Join-Path $AssessmentFolder $logName } else { $logName }
        $issueRelPath = if ($AssessmentFolder) { Join-Path $AssessmentFolder $issueName } else { $issueName }
        Write-Host "    Full details: $logRelPath" -ForegroundColor DarkGray
        Write-Host "    Issue report: $issueRelPath" -ForegroundColor DarkGray
    }

    # One step can hold back many checks, so the steps are named here once.
    $steps = @($Waiting | Where-Object { $_ })
    if ($steps.Count) {
        $checks = [int]($steps | Measure-Object -Property Checks -Sum).Sum
        Write-Host ''
        Write-Host "    $(if ($checks -eq 1) { '1 check waits' } else { "$checks checks wait" }) on $(if ($steps.Count -eq 1) { 'one step' } else { "$($steps.Count) steps" }):" -ForegroundColor Yellow
        foreach ($step in $steps) {
            Write-Host "      $($step.Title) ($($step.Checks))" -ForegroundColor White
            Write-Host "        $($step.Command)" -ForegroundColor Gray
            Write-Host "        Who can do it: $($step.Role)" -ForegroundColor DarkGray
        }
    }

    # Report file references
    Write-Host ''
    $reportSuffix = if ($script:domainPrefix) { "_$($script:domainPrefix)" } else { '' }
    $reportName = "_Assessment-Report${reportSuffix}.html"
    $reportRelPath = if ($AssessmentFolder) { Join-Path $AssessmentFolder $reportName } else { $reportName }
    if (Test-Path -Path $reportRelPath -ErrorAction SilentlyContinue) {
        Write-Host "    HTML report: $reportRelPath" -ForegroundColor Cyan
    }

    if ($Version) {
        Write-Host "    M365 Assess  v$Version" -ForegroundColor DarkGray
    }
    Write-Host $divider -ForegroundColor DarkCyan
    Write-Host ''
}

# ------------------------------------------------------------------
# Helper: Get-RegistryVersion — read version from registry.json
# ------------------------------------------------------------------
function Get-RegistryVersion {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$ProjectRoot
    )

    $registryPath = Join-Path -Path $ProjectRoot -ChildPath 'controls/registry.json'
    if (-not (Test-Path -Path $registryPath)) { return '' }
    try {
        $reg = Get-Content -Path $registryPath -Raw -ErrorAction Stop | ConvertFrom-Json
        return [string]$(if ($reg.dataVersion) { $reg.dataVersion } else { $reg.schemaVersion })
    }
    catch { return '' }
}

# ------------------------------------------------------------------
# Helper: Get-ComprehensiveOption — settings that -Comprehensive turns on
# ------------------------------------------------------------------
function Get-ComprehensiveOption {
    <#
    .SYNOPSIS
        Works out which options a -Comprehensive run turns on.
    .DESCRIPTION
        Returns the settings to apply and the features left out with the reason.
        An option the caller supplied, including a switch set to $false, is never
        overridden, so a comprehensive run can be narrowed one option at a time.
    .PARAMETER BoundParameters
        The caller's $PSBoundParameters.
    .PARAMETER Section
        The sections the caller asked for. Ignored unless -Section was supplied.
    .PARAMETER ReportMode
        The resolved report mode. The Legacy renderer has no SharePoint review.
    .PARAMETER SitePolicyAvailable
        Whether a SharePoint Online Management Shell module is loaded for site settings.
    .PARAMETER ActiveDirectoryAvailable
        Whether the ActiveDirectory module is installed. Without it the section could only
        fail, so it is left out unless the caller asked for it.
    .EXAMPLE
        Get-ComprehensiveOption -BoundParameters $PSBoundParameters -Section $Section
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$BoundParameters,

        [string[]]$Section,

        [string]$ReportMode = 'Full',

        [switch]$SitePolicyAvailable,

        [switch]$ActiveDirectoryAvailable
    )

    # $PSBoundParameters is a generic dictionary without a public Contains method.
    $given = @{}
    foreach ($name in $BoundParameters.Keys) { $given[$name] = $BoundParameters[$name] }

    $wanted = [ordered]@{
        Section         = @(Resolve-AssessmentSection -Section 'All', 'Compromise')
        AutoBaseline    = $true
        IncludeTrend    = $true
        EvidencePackage = $true
        OscalFramework  = @('nist-800-53', 'fedramp', 'nist-800-171', 'cmmc')
    }
    $leftOut = [System.Collections.Generic.List[string]]::new()
    if (-not $given.Contains('Section') -and -not $ActiveDirectoryAvailable) {
        $wanted.Section = @($wanted.Section | Where-Object { $_ -ne 'ActiveDirectory' })
        $leftOut.Add('Active Directory section (needs the ActiveDirectory PowerShell module, part of RSAT)')
    }
    $sections = if ($given.Contains('Section')) { @(Resolve-AssessmentSection -Section $Section) } else { $wanted.Section }

    if ($ReportMode -eq 'Legacy') {
        $leftOut.Add('SharePoint review (needs the Full or Lightweight report)')
    }
    elseif ('Collaboration' -notin $sections -and 'Inventory' -notin $sections) {
        $leftOut.Add('SharePoint review (needs the Collaboration or Inventory section)')
    }
    elseif ($given.Contains('SharePointReview') -and -not $given['SharePointReview']) {
        $leftOut.Add('SharePoint review (turned off)')
    }
    else {
        $wanted.SharePointReview = $true
        $wanted.SharePointResolveAccess = $true
        # A site selection the caller made replaces the scan of every site.
        $selected = @('SharePointSelectSites', 'SharePointInspectSites', 'SharePointSiteUrl', 'SharePointSiteId' |
            Where-Object { $given[$_] }).Count -gt 0
        if (-not $selected) { $wanted.SharePointInspectAll = $true }
        $inspectAll = -not $given.Contains('SharePointInspectAll') -or $given['SharePointInspectAll']
        if ($selected -or $inspectAll) {
            $wanted.SharePointIncludeFiles = $true
            # The items it skips have the access of the folder or library above them.
            $wanted.SharePointSkipInherited = $true
            if ($SitePolicyAvailable) { $wanted.SharePointReadSitePolicy = $true }
            else { $leftOut.Add('SharePoint site settings (connect with Connect-SPOService first to add them)') }
        }
        else { $leftOut.Add('SharePoint permission checks (turned off)') }
    }

    $settings = [ordered]@{}
    foreach ($name in $wanted.Keys) {
        if (-not $given.Contains($name)) { $settings[$name] = $wanted[$name] }
    }
    return [PSCustomObject]@{ Settings = $settings; LeftOut = $leftOut.ToArray() }
}

# ------------------------------------------------------------------
# Helper: Get-QuickSharePointOption — the short SharePoint pass in -QuickScan
# ------------------------------------------------------------------
function Get-QuickSharePointOption {
    <#
    .SYNOPSIS
        Returns the settings for the short SharePoint permission pass in a quick scan.
    .DESCRIPTION
        Checks folder permissions on the 10 sites with the strongest sharing signals.
        One site per batch gives every site its own small budget, so one large site
        cannot use up the time meant for the others. Returns nothing when the caller
        set any SharePoint option, when no selected section can supply the inventory,
        in Legacy reports and in gated runs. The pass is not scored, so it cannot
        change a gate, but a missing permission would fail one.
    .PARAMETER BoundParameters
        The caller's $PSBoundParameters.
    .PARAMETER Section
        The sections that will run.
    .PARAMETER ReportMode
        The resolved report mode.
    .EXAMPLE
        Get-QuickSharePointOption -BoundParameters $PSBoundParameters -Section $Section
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$BoundParameters,

        [string[]]$Section,

        [string]$ReportMode = 'Full'
    )

    $settings = [ordered]@{}
    $names = @($BoundParameters.Keys)
    if ($ReportMode -eq 'Legacy' -or $names -contains 'FailOn' -or $names -like 'SharePoint*' -or
        ('Collaboration' -notin $Section -and 'Inventory' -notin $Section)) { return $settings }
    $settings.SharePointInspectSites = 10
    $settings.SharePointBatchSize = 1
    $settings.SharePointMaxItems = 100
    $settings.SharePointMaxRequests = 200
    $settings.SharePointMaxSeconds = 20
    return $settings
}

# ------------------------------------------------------------------
# Helper: Resolve-AssessmentSection — expand the 'All' shorthand
# ------------------------------------------------------------------
function Resolve-AssessmentSection {
    <#
    .SYNOPSIS
        Expands 'All' to every standard and opt-in section, keeping any other
        section named alongside it (such as Compromise, which 'All' never implies).
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [string[]]$Section
    )

    if ($Section -notcontains 'All') { return $Section }

    $expanded = [System.Collections.Generic.List[string]]::new()
    foreach ($name in @('Tenant','Identity','Licensing','Email','Intune','Security',
                        'Collaboration','PowerBI','PowerPlatform','Hybrid','Inventory',
                        'ActiveDirectory','SOC2','ValueOpportunity')) {
        $expanded.Add($name)
    }
    foreach ($name in $Section) {
        if ($name -ne 'All' -and $expanded -notcontains $name) { $expanded.Add($name) }
    }
    return $expanded.ToArray()
}


function Disconnect-AssessmentService {
    [CmdletBinding(SupportsShouldProcess)]
    param([string[]]$Services)

    if (-not $Services -or -not $PSCmdlet.ShouldProcess(($Services -join ', '), 'Disconnect assessment services')) { return }
    foreach ($svc in $Services) {
        try {
            switch ($svc) {
                'Graph' {
                    Disconnect-MgGraph -ErrorAction Stop | Out-Null
                    Write-AssessmentLog -Level INFO -Message "Disconnected from Microsoft Graph."
                }
                'ExchangeOnline' {
                    Disconnect-ExchangeOnline -Confirm:$false -ErrorAction Stop | Out-Null
                    Write-AssessmentLog -Level INFO -Message "Disconnected from Exchange Online."
                }
                'Purview' {
                    Disconnect-ExchangeOnline -Confirm:$false -ErrorAction Stop | Out-Null
                    Write-AssessmentLog -Level INFO -Message "Disconnected from Purview."
                }
                'Teams' {
                    Disconnect-MicrosoftTeams -Confirm:$false -ErrorAction Stop | Out-Null
                    Write-AssessmentLog -Level INFO -Message "Disconnected from Microsoft Teams."
                }
            }
        }
        catch {
            Write-AssessmentLog -Level WARN -Message "Failed to disconnect $svc`: $($_.Exception.Message)"
        }
    }
}

# ------------------------------------------------------------------
# Helper: Save-RunDecision — the assessor decisions this run applies
# ------------------------------------------------------------------
function Save-RunDecision {
    <#
    .SYNOPSIS
        Checks assessor decisions against the tenant and saves them with the run.
    .DESCRIPTION
        Uses the file the caller named. Without one, -UseSaved carries over the
        decisions saved with this tenant's newest baseline (#1105), so an approved
        risk does not reopen on every run, and says so on screen and in the log.
        A file that cannot be used must not cost the user the reports from a
        completed run, so it is skipped with a warning instead of stopping.
    .PARAMETER AssessmentFolder
        The folder of the current run. Receives _Assessment-Decisions.json.
    .PARAMETER OutputFolder
        The root output folder that holds Baselines.
    .PARAMETER Path
        The decisions file from -AssessmentDecisionsPath.
    .PARAMETER TenantIdentity
        The result of Resolve-TenantIdentity. Its GUID counts only when it came from
        Graph, because a GUID typed by the user proves nothing about the results.
    .PARAMETER UseSaved
        Look for saved decisions when no path is given.
    .EXAMPLE
        Save-RunDecision -AssessmentFolder $folder -OutputFolder $root -TenantIdentity $identity -UseSaved
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$AssessmentFolder,

        [Parameter(Mandatory)]
        [string]$OutputFolder,

        [string]$Path,

        [object]$TenantIdentity,

        [switch]$UseSaved
    )

    . (Join-Path -Path $PSScriptRoot -ChildPath '../Common/AssessmentDecisions.ps1')
    $tenant = Get-AssessmentDecisionTenant -AssessmentFolder $AssessmentFolder
    if (-not $tenant -and $TenantIdentity.Source -eq 'Graph') { $tenant = $TenantIdentity.Guid }
    $saved = $null
    if (-not $Path) {
        if (-not $UseSaved -or -not ($tenant -as [guid])) { return }
        $saved = Find-SavedDecision -OutputFolder $OutputFolder -TenantGuid $tenant
        if (-not $saved) { return }
        $Path = $saved.Path
    }
    try {
        $document = Import-AssessmentDecisions -Path $Path -TenantId $tenant
        ConvertTo-Json -InputObject $document -Depth 10 |
            Set-Content -LiteralPath (Join-Path -Path $AssessmentFolder -ChildPath '_Assessment-Decisions.json') -Encoding utf8
        if ($saved) {
            $message = "Assessor decisions carried over from baseline '$($saved.Label)' ($(@($document.decisions).Count) recorded). Use -AssessmentDecisionsPath for a newer file, or -SkipSavedDecisions to leave them out."
            Write-AssessmentLog -Level INFO -Message $message
            Write-Host "  $message" -ForegroundColor Cyan
        }
    }
    catch {
        $message = "Assessor decisions from '$Path' were not applied: $($_.Exception.Message) Reports are generated without them. After fixing the file, regenerate with Export-AssessmentReport.ps1 -AssessmentFolder <folder> -AssessmentDecisionsPath <file>."
        Write-AssessmentLog -Level WARN -Message $message
        Write-Warning $message
    }
}

function New-PowerBIChildLaunch {
    <#
    .SYNOPSIS
        Builds the script and environment for the Power BI child process.
    .DESCRIPTION
        The Power BI collector runs in its own pwsh process to avoid an MSAL
        assembly conflict. The script is written to a temp file, so it never
        contains a credential. A client secret is returned in Environment
        instead: pass that to Start-Process -Environment so only the child gets
        it. The child removes the variable before it signs in.

        Values in the script are single-quote escaped, so a quote in a path or
        name cannot break or change it.
    .PARAMETER ConnectServicePath
        Full path to Common/Connect-Service.ps1.
    .PARAMETER CollectorPath
        Full path to the Power BI collector.
    .PARAMETER OutputCsvPath
        CSV file the collector writes.
    .PARAMETER IsWindowsPlatform
        Whether this is Windows. Elsewhere browser sign-in hangs for Power BI, so
        device code is used unless a service principal is set.
    .PARAMETER TenantId
        Tenant ID or domain.
    .PARAMETER M365Environment
        Cloud environment.
    .PARAMETER ClientId
        App registration client ID.
    .PARAMETER CertificateThumbprint
        Certificate thumbprint. Takes precedence over a client secret.
    .PARAMETER ClientSecret
        Client secret. Never written to the script.
    .PARAMETER UseDeviceCode
        Use device code sign-in.
    .EXAMPLE
        $launch = New-PowerBIChildLaunch -ConnectServicePath $connect -CollectorPath $collector -OutputCsvPath $csv -IsWindowsPlatform $IsWindows -ClientId $id -ClientSecret $secret
        Set-Content -Path $file -Value $launch.ScriptText
        Start-Process -FilePath 'pwsh' -ArgumentList '-NoProfile', '-File', $file -Environment $launch.Environment
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][string]$ConnectServicePath,
        [Parameter(Mandatory)][string]$CollectorPath,
        [Parameter(Mandatory)][string]$OutputCsvPath,
        [Parameter(Mandatory)][bool]$IsWindowsPlatform,
        [string]$TenantId,
        [string]$M365Environment,
        [string]$ClientId,
        [string]$CertificateThumbprint,
        [SecureString]$ClientSecret,
        [switch]$UseDeviceCode
    )

    $quote = { param([string]$Value) "'" + [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($Value) + "'" }
    $secretVariable = 'M365ASSESS_PBI_CLIENT_SECRET'
    $environment = @{}

    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('$ErrorActionPreference = "Stop"')
    # Call Connect-Service.ps1 directly (do NOT dot-source -- it has a
    # Mandatory param block that would prompt for input).
    $lines.Add('$connectParams = @{ Service = ''PowerBI'' }')
    if ($TenantId) { $lines.Add("`$connectParams['TenantId'] = $(& $quote $TenantId)") }
    # Thread the cloud through to the child so Connect-Service can route
    # Power BI to the sovereign environment (gcchigh->USGovHigh, etc.).
    # Without this the child defaults to commercial and the WAM broker
    # uses the commercial redirect URI -> IncorrectConfiguration (#943).
    if ($M365Environment -and $M365Environment -ne 'commercial') {
        $lines.Add("`$connectParams['M365Environment'] = $(& $quote $M365Environment)")
    }

    $hasServicePrincipal = $ClientId -and ($CertificateThumbprint -or $ClientSecret)
    if ($hasServicePrincipal) { $lines.Add("`$connectParams['ClientId'] = $(& $quote $ClientId)") }
    if ($ClientId -and $CertificateThumbprint) {
        $lines.Add("`$connectParams['CertificateThumbprint'] = $(& $quote $CertificateThumbprint)")
    }
    elseif ($ClientId -and $ClientSecret) {
        $environment[$secretVariable] = [System.Net.NetworkCredential]::new('', $ClientSecret).Password
        # Not ConvertTo-SecureString: module logging records cmdlet arguments.
        $lines.Add("`$connectParams['ClientSecret'] = [System.Net.NetworkCredential]::new('', `$env:$secretVariable).SecurePassword")
        $lines.Add("`$env:$secretVariable = `$null")
    }

    # On macOS/Linux, interactive browser auth hangs silently for Power BI.
    # Force device code flow unless a service principal is configured.
    if ($UseDeviceCode -or (-not $IsWindowsPlatform -and -not $hasServicePrincipal)) {
        $lines.Add('$connectParams["UseDeviceCode"] = $true')
    }
    $lines.Add("try { & $(& $quote $ConnectServicePath) @connectParams } catch { Write-Error `$_; exit 1 }")
    $cloud = if ($M365Environment) { $M365Environment } else { 'commercial' }
    $lines.Add("& $(& $quote $CollectorPath) -OutputPath $(& $quote $OutputCsvPath) -M365Environment $(& $quote $cloud)")

    return @{ ScriptText = $lines -join "`n"; Environment = $environment }
}
