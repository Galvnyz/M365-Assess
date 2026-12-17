#Requires -Version 7.0
<#
.SYNOPSIS
    CI gate evaluation for Invoke-M365Assessment -FailOn (#954).
.DESCRIPTION
    Turns a finished assessment into a pass/fail verdict with a documented exit
    code, so a pipeline can fail on unwaived findings or on regressions.

    Exit-code contract (also in docs/user/CICD.md):
      0  Gate passed
      1  Run failure: the assessment threw, stopped early, produced no bridge
         JSON, or a collector failed (the gate cannot vouch for checks it did
         not collect)
      2  Unwaived Fail/Warning findings at or above the -FailOn severity
      3  Regressions against the previous baseline (-FailOn Regression)

    When several conditions hold, the lowest-numbered gate failure above 1 wins
    (2 before 3), and an incomplete collection only reports 1 when no finding
    or regression already failed the gate. Every condition is listed in
    _Gate-Result.json either way.

    Waivers: a finding whose assessor decision is Active (accepted risk,
    attestation) is not actionable and never blocks. Regressions on such a
    finding are listed as waived and do not block either.
#>

$script:GateSeverityRank = @{ critical = 4; high = 3; medium = 2; low = 1; info = 0 }
$script:GateExitCodes = [ordered]@{
    Pass                  = 0
    RunFailure            = 1
    FindingsOverThreshold = 2
    Regression            = 3
}

function Get-AssessmentGateThreshold {
    <#
    .SYNOPSIS
        Returns the lowest severity rank named in -FailOn, or $null when
        -FailOn names no severity (Regression only).
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$FailOn
    )
    $ranks = @($FailOn | Where-Object { $_ -ne 'Regression' } |
        ForEach-Object { $script:GateSeverityRank[$_.ToLowerInvariant()] } |
        Where-Object { $null -ne $_ })
    if ($ranks.Count -eq 0) { return $null }
    return ($ranks | Measure-Object -Minimum).Minimum
}

function Get-AssessmentGateResult {
    <#
    .SYNOPSIS
        Evaluates the -FailOn gate for a finished assessment folder.
    .PARAMETER AssessmentFolder
        The run's output folder. The gate reads the bridge JSON
        (_Assessment*.json) written by Export-AssessmentReport.
    .PARAMETER FailOn
        One or more of Critical, High, Medium, Low, Regression. A severity means
        "this severity or worse"; Regression fails on drift Regressed rows.
    .PARAMETER DriftReport
        Rows from Compare-AssessmentBaseline for this run.
    .PARAMETER DriftEvaluated
        $true when a previous baseline was found and compared. A first run with
        no previous baseline passes the Regression gate and says so.
    .PARAMETER SummaryResults
        Collector summary rows (Section, Collector, Status, Error).
    .PARAMETER RunError
        Set when the run stopped early or threw; the gate then reports exit 1.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter()]
        [string]$AssessmentFolder,

        [Parameter(Mandatory)]
        [string[]]$FailOn,

        [Parameter()]
        [object[]]$DriftReport = @(),

        [Parameter()]
        [bool]$DriftEvaluated = $false,

        [Parameter()]
        [string]$BaselineLabel = '',

        [Parameter()]
        [object[]]$SummaryResults = @(),

        [Parameter()]
        [string]$RunError = ''
    )

    $threshold = Get-AssessmentGateThreshold -FailOn $FailOn
    $thresholdName = if ($null -ne $threshold) {
        ($script:GateSeverityRank.GetEnumerator() | Where-Object { $_.Value -eq $threshold } | Select-Object -First 1).Key
    } else { $null }
    $checkRegression = $FailOn -contains 'Regression'
    $notes = [System.Collections.Generic.List[string]]::new()

    $result = [ordered]@{
        schemaVersion        = '1.0'
        evaluatedAtUtc       = [datetime]::UtcNow.ToString('o')
        failOn               = @($FailOn)
        severityThreshold    = $thresholdName
        outcome              = 'Pass'
        exitCode             = 0
        bridgeJson           = $null
        counts               = [ordered]@{ blocking = 0; waived = 0; regressed = 0; regressedWaived = 0; failedCollectors = 0 }
        blockingFindings     = @()
        regressions          = @()
        failedCollectors     = @()
        baseline             = [ordered]@{ evaluated = $DriftEvaluated; label = $BaselineLabel }
        notes                = $notes
    }

    if ($RunError) {
        $result.outcome = 'RunFailure'
        $result.exitCode = $script:GateExitCodes.RunFailure
        $notes.Add("Run did not complete: $RunError")
        return [pscustomobject]$result
    }

    $bridge = $null
    if ($AssessmentFolder -and (Test-Path -Path $AssessmentFolder)) {
        $bridgeFile = Get-ChildItem -Path $AssessmentFolder -Filter '_Assessment*.json' -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^_Assessment(_.*)?\.json$' } |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($bridgeFile) {
            try {
                $bridge = Get-Content -Path $bridgeFile.FullName -Raw | ConvertFrom-Json -Depth 30
                $result.bridgeJson = $bridgeFile.Name
            }
            catch { $notes.Add("Bridge JSON could not be read: $($_.Exception.Message)") }
        }
    }
    if (-not $bridge) {
        $result.outcome = 'RunFailure'
        $result.exitCode = $script:GateExitCodes.RunFailure
        $notes.Add('No bridge JSON was produced, so findings could not be evaluated. Check the assessment log for a report generation failure.')
        return [pscustomobject]$result
    }

    $findings = @($bridge.findings)
    $actionableById = @{}
    foreach ($f in $findings) { $actionableById[[string]$f.checkId] = [bool]$f.actionable }

    # -- Severity gate -----------------------------------------------------
    if ($null -ne $threshold) {
        $blocking = [System.Collections.Generic.List[object]]::new()
        $waived = 0
        foreach ($f in $findings) {
            if ($f.status -notin @('Fail', 'Warning')) { continue }
            $sev = if ($f.severity) { ([string]$f.severity).ToLowerInvariant() } else { 'medium' }
            $rank = $script:GateSeverityRank[$sev]
            if ($null -eq $rank -or $rank -lt $threshold) { continue }
            if (-not [bool]$f.actionable) { $waived++; continue }
            $blocking.Add([pscustomobject][ordered]@{
                checkId  = [string]$f.checkId
                severity = $sev
                status   = [string]$f.status
            })
        }
        $result.blockingFindings = @($blocking | Sort-Object @{ Expression = { $script:GateSeverityRank[$_.severity] }; Descending = $true }, checkId)
        $result.counts.blocking = $blocking.Count
        $result.counts.waived = $waived
    }

    # -- Regression gate ---------------------------------------------------
    if ($checkRegression) {
        if (-not $DriftEvaluated) {
            $notes.Add('No previous baseline was found, so regressions were not evaluated. This run is saved as the baseline for the next one.')
        }
        $regressed = [System.Collections.Generic.List[object]]::new()
        $regressedWaived = 0
        foreach ($d in @($DriftReport | Where-Object { $_.ChangeType -eq 'Regressed' })) {
            $id = [string]$d.CheckId
            if ($actionableById.ContainsKey($id) -and -not $actionableById[$id]) { $regressedWaived++; continue }
            $regressed.Add([pscustomobject][ordered]@{
                checkId        = $id
                setting        = [string]$d.Setting
                section        = [string]$d.Section
                previousStatus = [string]$d.PreviousStatus
                currentStatus  = [string]$d.CurrentStatus
            })
        }
        $result.regressions = @($regressed)
        $result.counts.regressed = $regressed.Count
        $result.counts.regressedWaived = $regressedWaived
    }

    # A collector that failed, or was skipped with an error (service not
    # connected, token expired, 403), leaves checks unevaluated. Partial
    # collectors still produced rows; their gaps surface as Unknown findings.
    $failed = @($SummaryResults | Where-Object { $_.Status -eq 'Failed' -or ($_.Status -eq 'Skipped' -and $_.Error) } | ForEach-Object {
        [pscustomobject][ordered]@{ section = [string]$_.Section; collector = [string]$_.Collector; error = [string]$_.Error }
    })
    $result.failedCollectors = $failed
    $result.counts.failedCollectors = $failed.Count

    if ($result.counts.blocking -gt 0) {
        $result.outcome = 'FindingsOverThreshold'
        $result.exitCode = $script:GateExitCodes.FindingsOverThreshold
    }
    elseif ($result.counts.regressed -gt 0) {
        $result.outcome = 'Regression'
        $result.exitCode = $script:GateExitCodes.Regression
    }
    elseif ($failed.Count -gt 0) {
        $result.outcome = 'RunFailure'
        $result.exitCode = $script:GateExitCodes.RunFailure
        $notes.Add("$($failed.Count) collector(s) failed or were skipped with an error, so the gate cannot vouch for their checks.")
    }

    return [pscustomobject]$result
}

function Write-AssessmentGateResult {
    <#
    .SYNOPSIS
        Writes _Gate-Result.json to the assessment folder and prints the verdict.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$GateResult,

        [Parameter()]
        [string]$AssessmentFolder
    )

    if ($AssessmentFolder -and (Test-Path -Path $AssessmentFolder)) {
        $path = Join-Path -Path $AssessmentFolder -ChildPath '_Gate-Result.json'
        $GateResult | ConvertTo-Json -Depth 10 | Set-Content -Path $path -Encoding UTF8
    }

    $color = if ($GateResult.exitCode -eq 0) { 'Green' } else { 'Red' }
    $c = $GateResult.counts
    Write-Host ''
    Write-Host "  Gate (-FailOn $($GateResult.failOn -join ',')): $($GateResult.outcome), exit code $($GateResult.exitCode)" -ForegroundColor $color
    if ($null -ne $GateResult.severityThreshold) {
        Write-Host "    $($c.blocking) unwaived finding(s) at $($GateResult.severityThreshold) or worse; $($c.waived) waived by assessor decisions" -ForegroundColor Gray
    }
    if ($GateResult.failOn -contains 'Regression') {
        Write-Host "    $($c.regressed) regression(s) vs baseline; $($c.regressedWaived) waived" -ForegroundColor Gray
    }
    if ($c.failedCollectors -gt 0) {
        Write-Host "    $($c.failedCollectors) collector(s) failed" -ForegroundColor Gray
    }
    foreach ($n in @($GateResult.notes)) { Write-Host "    $n" -ForegroundColor Gray }
}
