#Requires -Version 7.0
<#
.SYNOPSIS
    Drift and gate alerts for Invoke-M365Assessment -AlertWebhook (#954 phase 3).
.DESCRIPTION
    Builds a short summary of a run ("3 regressed since last run", gate verdict,
    the regressed checks) and posts it to a Teams Workflows webhook, a Slack
    incoming webhook, or any JSON endpoint. Posting is best effort: a failed
    post is a warning and never changes the run's outcome or exit code.

    The webhook URL is a credential. It is never written to the log or console.
#>

function Get-AlertWebhookType {
    <#
    .SYNOPSIS
        Resolves -AlertWebhookType Auto from the webhook host name.
    .EXAMPLE
        Get-AlertWebhookType -Uri 'https://hooks.slack.com/services/x' -WebhookType Auto
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [uri]$Uri,

        [Parameter()]
        [ValidateSet('Auto', 'Teams', 'Slack', 'Generic')]
        [string]$WebhookType = 'Auto'
    )
    if ($WebhookType -ne 'Auto') { return $WebhookType }
    $hostName = $Uri.Host.ToLowerInvariant()
    if ($hostName -eq 'hooks.slack.com') { return 'Slack' }
    # Teams Workflows (Power Automate / Logic Apps) and legacy connector hosts.
    if ($hostName -match '(^|\.)(logic\.azure\.com|logic\.azure\.us|powerplatform\.com|powerautomate\.com|webhook\.office\.com|office\.com)$') { return 'Teams' }
    return 'Generic'
}

function Get-PipelineRunUrl {
    <#
    .SYNOPSIS
        Returns the current CI run URL (GitHub Actions or Azure DevOps), or ''.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()
    if ($env:GITHUB_SERVER_URL -and $env:GITHUB_REPOSITORY -and $env:GITHUB_RUN_ID) {
        return "$($env:GITHUB_SERVER_URL)/$($env:GITHUB_REPOSITORY)/actions/runs/$($env:GITHUB_RUN_ID)"
    }
    if ($env:SYSTEM_COLLECTIONURI -and $env:SYSTEM_TEAMPROJECT -and $env:BUILD_BUILDID) {
        $base = $env:SYSTEM_COLLECTIONURI.TrimEnd('/')
        return "$base/$([uri]::EscapeDataString($env:SYSTEM_TEAMPROJECT))/_build/results?buildId=$($env:BUILD_BUILDID)"
    }
    return ''
}

function Get-AssessmentAlertSummary {
    <#
    .SYNOPSIS
        Builds the format-neutral alert summary for a run.
    .EXAMPLE
        Get-AssessmentAlertSummary -TenantLabel 'Contoso' -DriftReport $drift -DriftEvaluated $true
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter()]
        [string]$TenantLabel = '',

        [Parameter()]
        [object[]]$DriftReport = @(),

        [Parameter()]
        [bool]$DriftEvaluated = $false,

        [Parameter()]
        [string]$BaselineLabel = '',

        [Parameter()]
        [object]$GateResult = $null,

        [Parameter()]
        [string]$AssessmentFolder = '',

        [Parameter()]
        [string]$AssessmentVersion = '',

        [Parameter()]
        [int]$MaxListed = 10
    )

    $counts = [ordered]@{}
    foreach ($type in @('Regressed', 'AssuranceLost', 'Improved', 'Modified', 'New', 'Removed', 'LeftWindow', 'CheckChanged')) {
        $counts[$type] = @($DriftReport | Where-Object { $_.ChangeType -eq $type }).Count
    }
    $regressed = @($DriftReport | Where-Object { $_.ChangeType -eq 'Regressed' })
    $listed = @($regressed | Select-Object -First $MaxListed | ForEach-Object {
        [pscustomobject]@{
            CheckId = [string]$_.CheckId
            Setting = [string]$_.Setting
            Change  = "$($_.PreviousStatus) -> $($_.CurrentStatus)"
        }
    })

    $gateFailed = $GateResult -and [int]$GateResult.exitCode -ne 0
    $title = if (-not $DriftEvaluated) {
        'M365 Assess: first monitored run (baseline saved)'
    }
    elseif ($counts.Regressed -gt 0) {
        "M365 Assess: $($counts.Regressed) regressed since last run"
    }
    else {
        'M365 Assess: no regressions since last run'
    }
    if ($gateFailed -and $counts.Regressed -eq 0) {
        $title = "M365 Assess: gate failed ($($GateResult.outcome))"
    }

    $facts = [ordered]@{}
    if ($TenantLabel) { $facts['Tenant'] = $TenantLabel }
    if ($DriftEvaluated) {
        $facts['Compared to'] = if ($BaselineLabel) { $BaselineLabel } else { 'previous run' }
        $names = @{ LeftWindow = 'no longer in the log window'; CheckChanged = 'checked differently since the baseline' }
        $facts['Changes'] = (@($counts.GetEnumerator() | Where-Object { $_.Value -gt 0 } | ForEach-Object { "$($_.Value) $(if ($names[$_.Key]) { $names[$_.Key] } else { $_.Key })" }) -join ', ')
        if (-not $facts['Changes']) { $facts['Changes'] = 'none' }
    }
    if ($GateResult) {
        $facts['Gate'] = "$($GateResult.outcome) (exit $($GateResult.exitCode), -FailOn $(@($GateResult.failOn) -join ','))"
        if ($null -ne $GateResult.severityThreshold) {
            $facts['Blocking findings'] = "$($GateResult.counts.blocking) at $($GateResult.severityThreshold) or worse ($($GateResult.counts.waived) waived)"
        }
        if ($GateResult.counts.notRead) {
            $facts['Checks not read'] = "$($GateResult.counts.notRead), of which $($GateResult.counts.assuranceLost) passed before"
        }
    }
    if ($AssessmentFolder) { $facts['Output folder'] = Split-Path -Path $AssessmentFolder -Leaf }
    if ($AssessmentVersion) { $facts['Version'] = "v$AssessmentVersion" }

    [pscustomobject]@{
        Title          = $title
        Facts          = $facts
        Regressed      = $listed
        MoreRegressed  = [math]::Max(0, $regressed.Count - $listed.Count)
        Counts         = $counts
        GateFailed     = [bool]$gateFailed
        RunUrl         = Get-PipelineRunUrl
    }
}

function ConvertTo-AlertPayload {
    <#
    .SYNOPSIS
        Renders an alert summary as a Teams Adaptive Card, Slack Block Kit, or
        generic JSON payload (returns a hashtable ready for ConvertTo-Json).
    .EXAMPLE
        ConvertTo-AlertPayload -Summary $summary -WebhookType Teams
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.IDictionary])]
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Summary,

        [Parameter(Mandatory)]
        [ValidateSet('Teams', 'Slack', 'Generic')]
        [string]$WebhookType
    )

    $regressedLines = @($Summary.Regressed | ForEach-Object { "$($_.CheckId) $($_.Setting) ($($_.Change))" })
    if ($Summary.MoreRegressed -gt 0) { $regressedLines += "and $($Summary.MoreRegressed) more" }

    switch ($WebhookType) {
        'Teams' {
            $body = [System.Collections.Generic.List[object]]::new()
            $body.Add([ordered]@{ type = 'TextBlock'; text = $Summary.Title; weight = 'Bolder'; size = 'Medium'; wrap = $true
                color = if ($Summary.Counts.Regressed -gt 0 -or $Summary.GateFailed) { 'Attention' } else { 'Good' } })
            $body.Add([ordered]@{ type = 'FactSet'; facts = @($Summary.Facts.GetEnumerator() | ForEach-Object { [ordered]@{ title = $_.Key; value = [string]$_.Value } }) })
            if ($regressedLines.Count -gt 0) {
                $body.Add([ordered]@{ type = 'TextBlock'; text = 'Regressed checks'; weight = 'Bolder'; wrap = $true; spacing = 'Medium' })
                $body.Add([ordered]@{ type = 'TextBlock'; text = (($regressedLines | ForEach-Object { "- $_" }) -join "`n"); wrap = $true })
            }
            $card = [ordered]@{
                '$schema' = 'http://adaptivecards.io/schemas/adaptive-card.json'
                type      = 'AdaptiveCard'
                version   = '1.4'
                body      = @($body)
            }
            if ($Summary.RunUrl) { $card['actions'] = @([ordered]@{ type = 'Action.OpenUrl'; title = 'Open pipeline run'; url = $Summary.RunUrl }) }
            return [ordered]@{
                type        = 'message'
                attachments = @([ordered]@{ contentType = 'application/vnd.microsoft.card.adaptive'; contentUrl = $null; content = $card })
            }
        }
        'Slack' {
            $factText = (@($Summary.Facts.GetEnumerator() | ForEach-Object { "*$($_.Key):* $($_.Value)" }) -join "`n")
            $blocks = [System.Collections.Generic.List[object]]::new()
            $blocks.Add([ordered]@{ type = 'header'; text = [ordered]@{ type = 'plain_text'; text = $Summary.Title } })
            $blocks.Add([ordered]@{ type = 'section'; text = [ordered]@{ type = 'mrkdwn'; text = $factText } })
            if ($regressedLines.Count -gt 0) {
                $blocks.Add([ordered]@{ type = 'section'; text = [ordered]@{ type = 'mrkdwn'; text = "*Regressed checks*`n" + (($regressedLines | ForEach-Object { "- $_" }) -join "`n") } })
            }
            if ($Summary.RunUrl) { $blocks.Add([ordered]@{ type = 'section'; text = [ordered]@{ type = 'mrkdwn'; text = "<$($Summary.RunUrl)|Open pipeline run>" } }) }
            return [ordered]@{ text = $Summary.Title; blocks = @($blocks) }
        }
        default {
            return [ordered]@{
                source    = 'M365-Assess'
                title     = $Summary.Title
                facts     = $Summary.Facts
                counts    = $Summary.Counts
                regressed = @($Summary.Regressed)
                runUrl    = $Summary.RunUrl
            }
        }
    }
}

function Send-AssessmentAlert {
    <#
    .SYNOPSIS
        Posts the drift/gate summary to -AlertWebhook. Returns a short status
        string for the log; never throws.
    .EXAMPLE
        Send-AssessmentAlert -Uri $url -DriftReport $drift -DriftEvaluated $true
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [uri]$Uri,

        [Parameter()]
        [ValidateSet('Auto', 'Teams', 'Slack', 'Generic')]
        [string]$WebhookType = 'Auto',

        [Parameter()]
        [ValidateSet('Change', 'Always')]
        [string]$AlertOn = 'Change',

        [Parameter()]
        [string]$TenantLabel = '',

        [Parameter()]
        [object[]]$DriftReport = @(),

        [Parameter()]
        [bool]$DriftEvaluated = $false,

        [Parameter()]
        [string]$BaselineLabel = '',

        [Parameter()]
        [object]$GateResult = $null,

        [Parameter()]
        [string]$AssessmentFolder = '',

        [Parameter()]
        [string]$AssessmentVersion = ''
    )

    $summaryParams = @{
        TenantLabel       = $TenantLabel
        DriftReport       = $DriftReport
        DriftEvaluated    = $DriftEvaluated
        BaselineLabel     = $BaselineLabel
        GateResult        = $GateResult
        AssessmentFolder  = $AssessmentFolder
        AssessmentVersion = $AssessmentVersion
    }
    $summary = Get-AssessmentAlertSummary @summaryParams

    if ($AlertOn -eq 'Change' -and $summary.Counts.Regressed -eq 0 -and -not $summary.GateFailed) {
        return 'not sent (no regressions and the gate did not fail; use -AlertOn Always to post every run)'
    }

    $type = Get-AlertWebhookType -Uri $Uri -WebhookType $WebhookType
    $payload = ConvertTo-AlertPayload -Summary $summary -WebhookType $type
    $json = ConvertTo-Json -InputObject $payload -Depth 20 -Compress
    try {
        $null = Invoke-RestMethod -Uri $Uri -Method Post -ContentType 'application/json; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes($json)) -TimeoutSec 30
        return "sent ($type): $($summary.Title)"
    }
    catch {
        # The exception text can echo the URL; report the status code only.
        $code = if ($_.Exception.Response) { [int]$_.Exception.Response.StatusCode } else { 'no response' }
        Write-Warning "Alert webhook post failed ($type, HTTP $code). The assessment result is unaffected."
        return "failed ($type, HTTP $code)"
    }
}
