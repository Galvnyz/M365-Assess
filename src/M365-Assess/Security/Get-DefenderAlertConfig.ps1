<#
.SYNOPSIS
    Lists open Microsoft Defender alerts of high and medium severity.
.DESCRIPTION
    Reads the alerts of the last 90 days from Microsoft Graph and reports those that nobody
    has resolved, with title, status, age, account and device (#1462). An open alert of high
    severity is the most direct sign in the tenant that something needs a person today.

    High severity: Fail while an alert is new, Warning when every one is being worked on.
    Medium severity: Warning while any is open.

    Requires an active Microsoft Graph connection with SecurityAlert.Read.All permission.
    Without it both checks are Unknown, never Pass.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned
    to the pipeline.
.PARAMETER WindowDays
    How many days back to read. The default is 90.
.EXAMPLE
    PS> .\Security\Get-DefenderAlertConfig.ps1

    Lists open high and medium alerts of the last 90 days.
.EXAMPLE
    PS> .\Security\Get-DefenderAlertConfig.ps1 -OutputPath '.\defender-alerts.csv'

    Exports the results to CSV.
.NOTES
    M365 Assess - Security
    https://learn.microsoft.com/graph/api/security-list-alerts_v2
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath,

    [Parameter()]
    [ValidateRange(1, 180)]
    [int]$WindowDays = 90
)

$ErrorActionPreference = 'Stop'

. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/SecurityConfigHelper.ps1')

$ctx = Initialize-SecurityConfig
$settings = $ctx.Settings

function Get-AlertEntity {
    # The accounts and devices that an alert names, each once.
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter()][AllowNull()][AllowEmptyCollection()][object[]]$Evidence = @())

    $accounts = [System.Collections.Generic.List[string]]::new()
    $devices = [System.Collections.Generic.List[string]]::new()
    foreach ($item in $Evidence) {
        if (-not $item) { continue }
        $user = $item['userAccount']
        $account = if ($user -and $user['userPrincipalName']) { [string]$user['userPrincipalName'] }
            elseif ($user -and $user['accountName']) { @($user['domainName'], $user['accountName'] | Where-Object { $_ }) -join '\' }
            elseif ($item['primaryAddress']) { [string]$item['primaryAddress'] }
        if ($account -and $account -notin $accounts) { $accounts.Add($account) }
        $device = [string]$item['deviceDnsName']
        if ($device -and $device -notin $devices) { $devices.Add($device) }
    }
    return @{ Accounts = $accounts.ToArray(); Devices = $devices.ToArray() }
}

$severities = @(
    @{ Level = 'high'; CheckId = 'DEFENDER-ALERTS-001'; Setting = 'Open Defender Alerts of High Severity'; Recommended = 'No alert of high severity is waiting for someone' }
    @{ Level = 'medium'; CheckId = 'DEFENDER-ALERTS-002'; Setting = 'Open Defender Alerts of Medium Severity'; Recommended = 'No alert of medium severity is waiting for someone' }
)
$now = [datetime]::UtcNow
$since = $now.AddDays(-$WindowDays).ToString('yyyy-MM-ddTHH:mm:ssZ')

foreach ($severity in $severities) {
    try {
        Write-Verbose "Reading Defender alerts of $($severity.Level) severity since $since..."
        $uri = "/v1.0/security/alerts_v2?`$top=100&`$filter=createdDateTime ge $since and severity eq '$($severity.Level)'"
        $response = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri $uri -ErrorAction Stop
        $alerts = @($response['value'] | Where-Object { $_ })
        $open = @(
            foreach ($alert in $alerts) {
                if ($alert['status'] -eq 'resolved') { continue }
                $created = [datetime]::MinValue
                $style = [System.Globalization.DateTimeStyles]'AssumeUniversal, AdjustToUniversal'
                $known = if ($alert['createdDateTime'] -is [datetime]) { $created = $alert['createdDateTime'].ToUniversalTime(); $true }
                    else { [datetime]::TryParse([string]$alert['createdDateTime'], [cultureinfo]::InvariantCulture, $style, [ref]$created) }
                $entity = Get-AlertEntity -Evidence $alert['evidence']
                [PSCustomObject][ordered]@{
                    Title    = [string]$alert['title']
                    Status   = switch ($alert['status']) { 'new' { 'New' } 'inProgress' { 'In progress' } default { [string]$alert['status'] } }
                    Created  = if ($known) { $created.ToString('yyyy-MM-ddTHH:mm:ssZ') } else { '' }
                    Age      = if ($known) { [int][Math]::Max(0, [Math]::Floor(($now - $created).TotalDays)) } else { $null }
                    Accounts = $entity.Accounts
                    Devices  = $entity.Devices
                    Source   = [string]$alert['serviceSource']
                    Url      = [string]$alert['alertWebUrl']
                    Id       = [string]$alert['id']
                }
            }
        ) | Sort-Object -Property @{ Expression = 'Created'; Descending = $true }, Id
        $open = @($open)
        $waiting = @($open | Where-Object Status -NE 'In progress').Count

        $named = foreach ($alert in @($open | Select-Object -First 5)) {
            $facts = @($alert.Status.ToLowerInvariant()
                if ($null -ne $alert.Age) { if ($alert.Age) { "created $($alert.Age) day$(if ($alert.Age -ne 1) { 's' }) ago" } else { 'created today' } }
                foreach ($list in $alert.Accounts, $alert.Devices) { if (@($list).Count) { "$(@($list)[0])$(if (@($list).Count -gt 1) { " and $(@($list).Count - 1) more" })" } })
            "'$($alert.Title)' ($($facts -join ', '))"
        }
        $current = if ($open.Count) {
            "$($open.Count) open, $waiting not picked up: $(@($named) -join '; ')$(if ($open.Count -gt 5) { "; and $($open.Count - 5) more" })"
        }
        elseif ($alerts.Count) { "None open. $($alerts.Count) from the last $WindowDays days, all resolved" }
        else { "None in the last $WindowDays days" }

        $settingParams = @{
            Category         = 'Security Alerts'
            Setting          = $severity.Setting
            CurrentValue     = $current
            RecommendedValue = $severity.Recommended
            Status           = if (-not $open.Count) { 'Pass' } elseif ($severity.Level -eq 'high' -and $waiting) { 'Fail' } else { 'Warning' }
            CheckId          = $severity.CheckId
            Remediation      = 'Microsoft Defender portal > Incidents & alerts > Alerts: open each alert, find out what happened, and act on it. Set it to Resolved with a classification when it is done, also when it was a false alarm or a test.'
            EvidenceSource   = 'Graph /security/alerts_v2'
            Limitations      = "Covers alerts created in the last $WindowDays days. Only Microsoft security products that are licensed and set up raise alerts, so no alert does not prove that nothing happened."
        }
        # The full list, so that an assessor does not need the portal to see what is open.
        if ($open.Count) { $settingParams.Evidence = [PSCustomObject]@{ Open = $open.Count; Alerts = @($open | Select-Object -First 200) } }
        Add-Setting @settingParams
    }
    catch {
        Write-Warning "Could not read Defender alerts of $($severity.Level) severity: $($_.Exception.Message)"
        $gapParams = @{
            Source             = 'Defender alerts'
            Reason             = "$_"
            CheckId            = @($severity.CheckId)
            Category           = 'Security Alerts'
            SettingName        = @{ $severity.CheckId = $severity.Setting }
            EvidenceSource     = 'Graph /security/alerts_v2'
            PermissionRequired = 'SecurityAlert.Read.All'
        }
        Register-EvidenceGap @gapParams
    }
}

# ------------------------------------------------------------------
# Output results
# ------------------------------------------------------------------
Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'Defender Alerts'
