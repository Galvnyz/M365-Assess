<#
.SYNOPSIS
    Retrieves the latest Microsoft Secure Score and per-control breakdown.
.DESCRIPTION
    Queries Microsoft Graph for the most recent Secure Score snapshot and reports
    the overall score summary (current, max, percentage) along with the average
    comparative score. Optionally exports a detailed improvement actions breakdown
    to a separate CSV file for remediation planning and client reporting.

    Requires Microsoft.Graph.Security module and SecurityEvents.Read.All permission.
.PARAMETER OutputPath
    Optional path to export the score summary as CSV. If not specified, results are
    returned to the pipeline.
.PARAMETER ImprovementActionsPath
    Optional path to export the per-control improvement actions breakdown as CSV.
    If not specified, improvement actions are not exported separately.
.EXAMPLE
    PS> . .\Common\Connect-Service.ps1
    PS> Connect-Service -Service Graph -Scopes 'SecurityEvents.Read.All'
    PS> .\Security\Get-SecureScoreReport.ps1

    Displays the latest Secure Score summary to the console.
.EXAMPLE
    PS> .\Security\Get-SecureScoreReport.ps1 -OutputPath '.\secure-score.csv' -ImprovementActionsPath '.\improvement-actions.csv'

    Exports the score summary and improvement actions to separate CSV files.
.EXAMPLE
    PS> .\Security\Get-SecureScoreReport.ps1 -Verbose

    Displays the latest Secure Score with verbose processing details.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [string]$OutputPath,

    [Parameter()]
    [string]$ImprovementActionsPath
)
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')


$ErrorActionPreference = 'Stop'

# Verify Graph connection
if (-not (Assert-GraphConnection)) { return }

# Ensure required Graph submodule is loaded (PS 7.x does not auto-import)
Import-Module -Name Microsoft.Graph.Security -ErrorAction Stop

# Retrieve the most recent Secure Score
Write-Verbose "Retrieving Secure Score history (up to 180 days)..."
try {
    $secureScores = Get-MgSecuritySecureScore -Top 180 -Sort 'createdDateTime desc'
}
catch {
    # Secure Score is offered in GCC High and DoD as well as commercial
    # (https://learn.microsoft.com/graph/api/security-list-securescores), so a
    # 403 there ("Microsoft/SecureScore/403/0") is an access gap, not a missing
    # endpoint. Delegated runs also need a Secure Score reader role (#1247).
    $scoreError = "$_"
    if ($scoreError -match '403|Forbidden') {
        Write-Error "Secure Score access was denied (HTTP 403). Grant SecurityEvents.Read.All, and for a delegated sign-in use an account with a role that can read Secure Score (Security Reader, Global Reader or Security Administrator): $scoreError"
    }
    else {
        Write-Error "Failed to retrieve Secure Score. Ensure SecurityEvents.Read.All permission is granted: $scoreError"
    }
    return
}

if (-not $secureScores -or @($secureScores).Count -eq 0) {
    Write-Warning "No Secure Score data found for this tenant."
    return
}

$latestScore = @($secureScores)[0]

# Calculate the percentage
$currentScore = $latestScore.CurrentScore
$maxScore = $latestScore.MaxScore
$percentage = if ($maxScore -gt 0) {
    [math]::Round(($currentScore / $maxScore) * 100, 2)
}
else {
    0
}

# Extract the average comparative score from the AverageComparativeScores collection
# Graph SDK may not deserialize nested types — check AdditionalProperties fallback
$averageComparative = 0
if ($latestScore.AverageComparativeScores) {
    $averageEntry = $latestScore.AverageComparativeScores |
        Where-Object {
            ($_.Basis -eq 'AllTenants') -or
            ($_.AdditionalProperties -and $_.AdditionalProperties['basis'] -eq 'AllTenants')
        } |
        Select-Object -First 1
    if ($averageEntry) {
        $averageComparative = if ($null -ne $averageEntry.AverageScore -and $averageEntry.AverageScore -gt 0) {
            $averageEntry.AverageScore
        } elseif ($averageEntry.AdditionalProperties -and $averageEntry.AdditionalProperties.ContainsKey('averageScore')) {
            $averageEntry.AdditionalProperties['averageScore']
        } else {
            0
        }
    }
}

Write-Verbose "Secure Score: $currentScore / $maxScore ($percentage%) as of $($latestScore.CreatedDateTime)"

# Compute Microsoft-managed vs customer-earned score split via control profiles.
# Microsoft-managed controls have actionType = 'ProviderGenerated'. Page through
# all results — 290+ controls exceed the Graph default 100-item page limit.
$microsoftScore = 0.0
$customerScore  = 0.0
$profileMap     = @{}
try {
    $profilesUri = '/v1.0/security/secureScoreControlProfiles?$top=250'
    do {
        $profilesResp = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri $profilesUri -ErrorAction Stop
        foreach ($prof in $profilesResp.value) { if ($prof.id) { $profileMap[[string]$prof.id] = $prof } }
        $profilesUri = $profilesResp.'@odata.nextLink'
    } while ($profilesUri)

    foreach ($ctrl in $latestScore.ControlScores) {
        $earned = if ($null -ne $ctrl.Score) { [double]$ctrl.Score } else { 0.0 }
        if ($profileMap[[string]$ctrl.ControlName].actionType -eq 'ProviderGenerated') {
            $microsoftScore += $earned
        } else {
            $customerScore += $earned
        }
    }
    $microsoftScore = [math]::Round($microsoftScore, 2)
    $customerScore  = [math]::Round($customerScore, 2)
}
catch {
    Write-Warning "Could not compute score split from control profiles: $_"
}

# Build one row per historical snapshot (newest-first from Graph).
# AverageComparativeScore is only populated for the latest entry — the API returns
# it only on the most recent snapshot and it would be stale/wrong for older dates.
$allScoreRows = [System.Collections.Generic.List[PSCustomObject]]::new()
$isLatest = $true
foreach ($snapshot in $secureScores) {
    $snapshotMax = if ($snapshot.MaxScore -gt 0) { $snapshot.MaxScore } else { 1 }
    $snapshotPct = [math]::Round(($snapshot.CurrentScore / $snapshotMax) * 100, 2)
    $allScoreRows.Add([PSCustomObject]@{
        CurrentScore            = $snapshot.CurrentScore
        MaxScore                = $snapshot.MaxScore
        Percentage              = $snapshotPct
        CreatedDateTime         = $snapshot.CreatedDateTime
        AverageComparativeScore = if ($isLatest) { $averageComparative } else { 0 }
        MicrosoftScore          = if ($isLatest) { $microsoftScore } else { $null }
        CustomerScore           = if ($isLatest) { $customerScore } else { $null }
    })
    $isLatest = $false
}
$scoreSummary = $allScoreRows[0]

# Process improvement actions from ControlScores
$improvementActions = [System.Collections.Generic.List[PSCustomObject]]::new()

if ($latestScore.ControlScores -and $latestScore.ControlScores.Count -gt 0) {
    Write-Verbose "Processing $($latestScore.ControlScores.Count) control scores..."

    # The score holds only the points and a status. The title, category, maximum
    # points, impact, threats and link are on the control profile (#1456).
    # https://learn.microsoft.com/graph/api/resources/securescorecontrolprofile
    $plain = {
        param($Value)
        $text = [System.Net.WebUtility]::HtmlDecode(("$Value" -replace '<[^>]+>', ' '))
        ($text -replace '\s+', ' ').Trim()
    }
    foreach ($control in $latestScore.ControlScores) {
        $extra = $control.AdditionalProperties
        $detail = $profileMap[[string]$control.ControlName]
        $fromProfile = { param($Name) if ($detail -and "$($detail.$Name)") { & $plain (@($detail.$Name) -join '; ') } else { 'N/A' } }

        $improvementActions.Add([PSCustomObject]@{
            # The ID. Value Opportunity and the Secure Score page match on it.
            ActionName           = $control.ControlName
            Title                = if ($detail) { & $plain $detail.title } else { '' }
            Category             = & $fromProfile 'controlCategory'
            ScoreImpact          = if ($control.ScoreInPercentage) { $control.ScoreInPercentage }
                                   elseif ($extra -and $extra.ContainsKey('scoreInPercentage')) { $extra['scoreInPercentage'] }
                                   else { 0 }
            CurrentScore         = if ($null -ne $control.Score) { $control.Score } else { 0 }
            MaxScore             = if ($detail -and $null -ne $detail.maxScore) { $detail.maxScore } else { '' }
            ImplementationStatus = if ($extra -and $extra.ContainsKey('implementationStatus')) { & $plain $extra['implementationStatus'] } else { 'N/A' }
            UserImpact           = & $fromProfile 'userImpact'
            ImplementationCost   = & $fromProfile 'implementationCost'
            Threats              = & $fromProfile 'threats'
            Remediation          = & $fromProfile 'remediation'
            ActionUrl            = if ($detail) { [string]$detail.actionUrl } else { '' }
        })
    }
}
else {
    Write-Verbose "No control score data found in the latest Secure Score."
}

# Export improvement actions if path is specified
if ($ImprovementActionsPath -and $improvementActions.Count -gt 0) {
    $improvementActions | Export-Csv -Path $ImprovementActionsPath -Encoding UTF8
    Write-Verbose "Exported $($improvementActions.Count) improvement actions to $ImprovementActionsPath"
}

# Output the score summary
if ($OutputPath) {
    $allScoreRows | Export-Csv -Path $OutputPath -Encoding UTF8
    Write-Output "Exported Secure Score summary to $OutputPath"
    if ($ImprovementActionsPath -and $improvementActions.Count -gt 0) {
        Write-Output "Exported $($improvementActions.Count) improvement actions to $ImprovementActionsPath"
    }
}
else {
    Write-Output $scoreSummary
    if ($improvementActions.Count -gt 0 -and -not $ImprovementActionsPath) {
        Write-Verbose "Use -ImprovementActionsPath to export the $($improvementActions.Count) improvement actions to CSV."
    }
}
