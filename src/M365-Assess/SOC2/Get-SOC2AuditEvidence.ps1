<#
.SYNOPSIS
    Collects SOC 2 audit evidence from Microsoft 365 activity logs.
.DESCRIPTION
    Queries Microsoft Graph audit logs and sign-in logs to collect evidence that
    demonstrates active monitoring and incident response for SOC 2 compliance.
    Covers both Security and Confidentiality trust principles.

    Evidence includes failed sign-in attempts, risky sign-in detections, alert
    response activity, privileged role changes, sharing events, and DLP policy
    matches over the last 30 days.

    All operations are strictly read-only (Graph GET requests only).

    DISCLAIMER: This tool assists with SOC 2 readiness assessment. It does not
    constitute a SOC 2 audit or certification.

    Requires Microsoft Graph connection with: AuditLog.Read.All,
    SecurityEvents.Read.All, IdentityRiskEvent.Read.All
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned
    to the pipeline.
.PARAMETER EvidenceWindowDays
    Number of days to look back for evidence. Defaults to 30.
.EXAMPLE
    PS> . .\Common\Connect-Service.ps1
    PS> Connect-Service -Service Graph -Scopes 'AuditLog.Read.All','SecurityEvents.Read.All'
    PS> .\SOC2\Get-SOC2AuditEvidence.ps1

    Displays SOC 2 audit evidence summary.
.EXAMPLE
    PS> .\SOC2\Get-SOC2AuditEvidence.ps1 -OutputPath '.\soc2-evidence.csv' -EvidenceWindowDays 60

    Exports 60-day evidence window to CSV.
.NOTES
    Author:  Daren9m
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath,

    [Parameter()]
    [ValidateRange(1, 365)]
    [int]$EvidenceWindowDays = 30
)
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/ExchangeActivity.ps1')


$ErrorActionPreference = 'Stop'

# Verify Graph connection
if (-not (Assert-GraphConnection)) { return }

$results = [System.Collections.Generic.List[PSCustomObject]]::new()
$startDate = (Get-Date).AddDays(-$EvidenceWindowDays).ToString('yyyy-MM-ddTHH:mm:ssZ')

# Note: Graph evidence queries use $top=100 as a representative sample. For high-volume
# tenants this may not capture all events. EventCount then says "100 or more".
# The sharing and DLP counts (E-05, E-07) read the audit log in full.
# For full-population evidence, export via Microsoft Purview Audit (Premium) or
# the continuous monitoring automation described in the Daily Monitoring Strategy.

# Helper to add evidence summary
function Add-EvidenceSummary {
    param(
        [string]$TrustPrinciple,
        [string]$TSCReference,
        [string]$EvidenceId,
        [string]$EvidenceType,
        [int]$EventCount,
        [string]$TimeWindow,
        [string]$Summary,
        [string]$Status,
        [string]$SampleEvents = '',
        # Only the first page was read, so the count is a minimum and not a total (#1462).
        [switch]$Capped
    )
    $results.Add([PSCustomObject]@{
        TrustPrinciple = $TrustPrinciple
        TSCReference   = $TSCReference
        EvidenceId     = $EvidenceId
        EvidenceType   = $EvidenceType
        EventCount     = if ($Capped) { "$EventCount or more" } else { $EventCount }
        TimeWindow     = $TimeWindow
        Summary        = $Summary
        Status         = $Status
        SampleEvents   = $SampleEvents
    })
}

# Counts audit log events. The Exchange session is optional: without one, or
# when the search fails before it returns anything, the evidence is Review.
function Get-AuditEventEvidence {
    param(
        [string[]]$Operations,
        [string]$Noun
    )
    $window = @{ StartDate = (Get-Date).AddDays(-$EvidenceWindowDays); EndDate = (Get-Date) }
    $read = Get-AuditLogRecord @window -Operations $Operations -MaxSeconds 600
    $count = $read.Records.Count
    $problem = $read.Errors -join ' | '
    $summary = if (-not $read.Available) { 'Unable to query (requires EXO connection for Unified Audit Log)' }
    elseif ($read.Complete) { if ($count) { "$count $Noun detected" } else { "No $Noun in the evidence window" } }
    elseif ($count) { "At least $count $Noun detected. The audit log was not read in full: $problem" }
    else { "Unable to query the audit log: $problem" }
    $status = if ($read.Complete) { 'Collected' } else { 'Review' }
    return @{ Events = $count; Status = $status; Summary = $summary }
}

$timeWindowLabel = "Last $EvidenceWindowDays days (since $($startDate.Substring(0,10)))"

# ------------------------------------------------------------------
# E-01: Failed Sign-in Attempts (CC7.2 — Security)
# ------------------------------------------------------------------
try {
    Write-Verbose "E-01: Querying failed sign-in events..."
    # A busy sign-in log can hold each try for 5 minutes, so retry it only once.
    $failedSignIns = Invoke-SafeGraphRequest -MaxRetries 1 -FirstPageOnly -ExpectCollection -Method GET `
        -Uri "/v1.0/auditLogs/signIns?`$filter=createdDateTime ge $startDate and status/errorCode ne 0&`$top=100&`$orderby=createdDateTime desc" `
        -ErrorAction Stop
    $events = @(if ($failedSignIns -and $failedSignIns['value']) { @($failedSignIns['value']) } else { @() })
    $sampleCapped = $events.Count -ge 100

    $summary = if ($events.Count -eq 0) {
        'No failed sign-in attempts detected'
    } else {
        $topUsers = @($events | Group-Object -Property { $_['userPrincipalName'] } | Sort-Object -Property Count -Descending | Select-Object -First 3)
        $topUserSummary = ($topUsers | ForEach-Object { "$($_.Name): $($_.Count)" }) -join '; '
        $capNote = if ($sampleCapped) { ' (sample capped at 100; actual count may be higher)' } else { '' }
        "Top users with failures: $topUserSummary$capNote"
    }

    $sampleData = ($events | Select-Object -First 3 | ForEach-Object {
        "$($_['createdDateTime']): $($_['userPrincipalName']) - $($_['status']['failureReason'])"
    }) -join ' | '

    Add-EvidenceSummary -TrustPrinciple 'Security' -TSCReference 'CC7.2' -EvidenceId 'E-01' `
        -EvidenceType 'Failed Sign-in Attempts' -EventCount $events.Count `
        -TimeWindow $timeWindowLabel -Summary $summary -Status 'Collected' `
        -SampleEvents $sampleData -Capped:$sampleCapped
}
catch {
    Write-Warning "E-01: Failed to query sign-in logs: $_"
    Add-EvidenceSummary -TrustPrinciple 'Security' -TSCReference 'CC7.2' -EvidenceId 'E-01' `
        -EvidenceType 'Failed Sign-in Attempts' -EventCount 0 `
        -TimeWindow $timeWindowLabel -Summary "Error: $_" -Status 'Error'
}

# ------------------------------------------------------------------
# E-02: Risky Sign-in Detections (CC7.2 — Security)
# ------------------------------------------------------------------
try {
    Write-Verbose "E-02: Querying risky sign-in detections..."
    $riskDetections = Invoke-SafeGraphRequest -FirstPageOnly -ExpectCollection -Method GET `
        -Uri "/v1.0/identityProtection/riskDetections?`$filter=activityDateTime ge $startDate&`$top=100&`$orderby=activityDateTime desc" `
        -ErrorAction Stop
    $events = @(if ($riskDetections -and $riskDetections['value']) { @($riskDetections['value']) } else { @() })
    $sampleCapped = $events.Count -ge 100

    $summary = if ($events.Count -eq 0) {
        'No risky sign-in detections in the evidence window'
    } else {
        $riskTypes = @($events | Group-Object -Property { $_['riskEventType'] } | Sort-Object -Property Count -Descending | Select-Object -First 3)
        $riskSummary = ($riskTypes | ForEach-Object { "$($_.Name): $($_.Count)" }) -join '; '
        $capNote = if ($sampleCapped) { ' (sample capped at 100)' } else { '' }
        "Risk types detected: $riskSummary$capNote"
    }

    $sampleData = ($events | Select-Object -First 3 | ForEach-Object {
        "$($_['activityDateTime']): $($_['userPrincipalName']) - $($_['riskEventType']) ($($_['riskLevel']))"
    }) -join ' | '

    Add-EvidenceSummary -TrustPrinciple 'Security' -TSCReference 'CC7.2' -EvidenceId 'E-02' `
        -EvidenceType 'Risky Sign-in Detections' -EventCount $events.Count `
        -TimeWindow $timeWindowLabel -Summary $summary -Status 'Collected' `
        -SampleEvents $sampleData -Capped:$sampleCapped
}
catch {
    Write-Warning "E-02: Failed to query risk detections (may require P2 license): $_"
    $status = if ("$_" -match 'Forbidden|403|license') { 'NotLicensed' } else { 'Error' }
    Add-EvidenceSummary -TrustPrinciple 'Security' -TSCReference 'CC7.2' -EvidenceId 'E-02' `
        -EvidenceType 'Risky Sign-in Detections' -EventCount 0 `
        -TimeWindow $timeWindowLabel -Summary "Unavailable: $_ (Requires Entra ID P2 license)" -Status $status
}

# ------------------------------------------------------------------
# E-04: Alert Response Activity (CC7.3 — Security)
# ------------------------------------------------------------------
try {
    Write-Verbose "E-04: Querying security alert activity..."
    $alerts = Invoke-SafeGraphRequest -FirstPageOnly -ExpectCollection -Method GET `
        -Uri "/v1.0/security/alerts_v2?`$top=100&`$orderby=createdDateTime desc" `
        -ErrorAction Stop
    $events = @(if ($alerts -and $alerts['value']) { @($alerts['value']) } else { @() })
    $sampleCapped = $events.Count -ge 100

    $newAlerts = @($events | Where-Object { $_['status'] -eq 'new' })
    $resolvedAlerts = @($events | Where-Object { $_['status'] -eq 'resolved' })
    $inProgressAlerts = @($events | Where-Object { $_['status'] -eq 'inProgress' })

    $capNote = if ($sampleCapped) { ' (from the newest 100)' } else { '' }
    $summary = if ($events.Count -eq 0) {
        'No security alerts generated (clean environment or no Defender configured)'
    } else {
        "Total: $($events.Count)$(if ($sampleCapped) { ' or more' }); New: $($newAlerts.Count); In Progress: $($inProgressAlerts.Count); Resolved: $($resolvedAlerts.Count)$capNote"
    }

    $sampleData = ($events | Select-Object -First 3 | ForEach-Object {
        "$($_['createdDateTime']): $($_['title']) [$($_['status'])]"
    }) -join ' | '

    Add-EvidenceSummary -TrustPrinciple 'Security' -TSCReference 'CC7.3' -EvidenceId 'E-04' `
        -EvidenceType 'Alert Response Activity' -EventCount $events.Count `
        -TimeWindow $timeWindowLabel -Summary $summary -Status 'Collected' `
        -SampleEvents $sampleData -Capped:$sampleCapped
}
catch {
    Write-Warning "E-04: Failed to query security alerts: $_"
    Add-EvidenceSummary -TrustPrinciple 'Security' -TSCReference 'CC7.3' -EvidenceId 'E-04' `
        -EvidenceType 'Alert Response Activity' -EventCount 0 `
        -TimeWindow $timeWindowLabel -Summary "Error: $_" -Status 'Error'
}

# ------------------------------------------------------------------
# E-08: Privileged Role Changes (CC6.3 — Security)
# ------------------------------------------------------------------
try {
    Write-Verbose "E-08: Querying privileged role change events..."
    $roleAudits = Invoke-SafeGraphRequest -FirstPageOnly -ExpectCollection -Method GET `
        -Uri "/v1.0/auditLogs/directoryAudits?`$filter=activityDateTime ge $startDate and category eq 'RoleManagement'&`$top=100&`$orderby=activityDateTime desc" `
        -ErrorAction Stop
    $events = @(if ($roleAudits -and $roleAudits['value']) { @($roleAudits['value']) } else { @() })
    $sampleCapped = $events.Count -ge 100

    $summary = if ($events.Count -eq 0) {
        'No privileged role changes in the evidence window'
    } else {
        $activities = @($events | Group-Object -Property { $_['activityDisplayName'] } | Sort-Object -Property Count -Descending | Select-Object -First 3)
        $actSummary = ($activities | ForEach-Object { "$($_.Name): $($_.Count)" }) -join '; '
        $capNote = if ($sampleCapped) { ' (sample capped at 100)' } else { '' }
        "Role management activities: $actSummary$capNote"
    }

    $sampleData = ($events | Select-Object -First 3 | ForEach-Object {
        $actor = if ($_['initiatedBy']['user']) { $_['initiatedBy']['user']['userPrincipalName'] } else { 'System' }
        "$($_['activityDateTime']): $($_['activityDisplayName']) by $actor"
    }) -join ' | '

    Add-EvidenceSummary -TrustPrinciple 'Security' -TSCReference 'CC6.3' -EvidenceId 'E-08' `
        -EvidenceType 'Privileged Role Changes' -EventCount $events.Count `
        -TimeWindow $timeWindowLabel -Summary $summary -Status 'Collected' `
        -SampleEvents $sampleData -Capped:$sampleCapped
}
catch {
    Write-Warning "E-08: Failed to query role change audits: $_"
    Add-EvidenceSummary -TrustPrinciple 'Security' -TSCReference 'CC6.3' -EvidenceId 'E-08' `
        -EvidenceType 'Privileged Role Changes' -EventCount 0 `
        -TimeWindow $timeWindowLabel -Summary "Error: $_" -Status 'Error'
}

# ------------------------------------------------------------------
# E-05: Sharing Events Detected (C1.1 — Confidentiality)
# ------------------------------------------------------------------
try {
    Write-Verbose "E-05: Querying SharePoint sharing events via Unified Audit Log..."
    $sharing = Get-AuditEventEvidence -Operations 'SharingSet', 'SharingInvitationCreated' -Noun 'sharing events'

    Add-EvidenceSummary -TrustPrinciple 'Confidentiality' -TSCReference 'C1.1' -EvidenceId 'E-05' `
        -EvidenceType 'Sharing Events Detected' -EventCount $sharing.Events `
        -TimeWindow $timeWindowLabel -Summary $sharing.Summary -Status $sharing.Status
}
catch {
    Write-Warning "E-05: Failed to query sharing events: $_"
    Add-EvidenceSummary -TrustPrinciple 'Confidentiality' -TSCReference 'C1.1' -EvidenceId 'E-05' `
        -EvidenceType 'Sharing Events Detected' -EventCount 0 `
        -TimeWindow $timeWindowLabel -Summary "Error: $_" -Status 'Error'
}

# ------------------------------------------------------------------
# E-07: DLP Policy Matches (C1.2 — Confidentiality)
# ------------------------------------------------------------------
try {
    Write-Verbose "E-07: Querying DLP policy match events via Unified Audit Log..."
    $dlp = Get-AuditEventEvidence -Operations 'DlpRuleMatch' -Noun 'DLP policy matches'

    Add-EvidenceSummary -TrustPrinciple 'Confidentiality' -TSCReference 'C1.2' -EvidenceId 'E-07' `
        -EvidenceType 'DLP Policy Matches' -EventCount $dlp.Events `
        -TimeWindow $timeWindowLabel -Summary $dlp.Summary -Status $dlp.Status
}
catch {
    Write-Warning "E-07: Failed to query DLP events: $_"
    Add-EvidenceSummary -TrustPrinciple 'Confidentiality' -TSCReference 'C1.2' -EvidenceId 'E-07' `
        -EvidenceType 'DLP Policy Matches' -EventCount 0 `
        -TimeWindow $timeWindowLabel -Summary "Error: $_" -Status 'Error'
}

# ------------------------------------------------------------------
# Output results
# ------------------------------------------------------------------
if ($results.Count -eq 0) {
    Write-Warning "No SOC 2 audit evidence was collected."
    return
}

Write-Verbose "SOC 2 evidence items collected: $($results.Count)"

if ($OutputPath) {
    $results | Export-Csv -Path $OutputPath -Encoding UTF8
    Write-Output "Exported $($results.Count) SOC 2 evidence items to $OutputPath"
}
else {
    Write-Output $results
}
