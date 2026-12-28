function Get-RemediationOrder {
    <#
    .SYNOPSIS
        Says which fixes have to wait for another fix in this run (#1467).
    .DESCRIPTION
        Reads the pairs in controls/remediation-order.json. A pair applies when the
        first check gave a result in this run and that result does not settle it:
        anything but Pass, Info or NotApplicable. An accepted risk changes nothing,
        because the setting is still missing.

        The report, the workbook and the remediation export all use this helper, so
        they show the same warning and the same order.
    .PARAMETER Row
        Every result of the run, with CheckId, Setting and Status.
    .PARAMETER Path
        The data file. Defaults to controls/remediation-order.json.
    .OUTPUTS
        Hashtable: base CheckId of the second fix -> CheckId, Setting and Reason of
        the fix that comes first.
    .EXAMPLE
        $order = Get-RemediationOrder -Row $findings
        $order['ENTRA-PERUSER-001'].CheckId   # CA-MFA-ALL-001, or nothing
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [AllowNull()]
        [object[]]$Row,

        [string]$Path = (Join-Path -Path $PSScriptRoot -ChildPath '../controls/remediation-order.json')
    )

    $order = @{}
    try { $pairs = @((Get-Content -LiteralPath $Path -Raw -ErrorAction Stop | ConvertFrom-Json).pairs) }
    catch {
        Write-Warning "The order of fixes could not be read, so the report does not say which fix comes first: $_"
        return $order
    }
    foreach ($pair in $pairs) {
        $results = @($Row | Where-Object { $_ -and ("$($_.CheckId)" -replace '\.\d+$', '') -eq $pair.first })
        if ($results.Count -eq 0 -or @($results | Where-Object { $_.Status -in 'Pass', 'Info', 'NotApplicable' }).Count) { continue }
        $order[$pair.second] = [PSCustomObject]@{
            CheckId = $pair.first
            Setting = [string]$results[0].Setting
            Reason  = [string]$pair.reason
        }
    }
    return $order
}

function Add-RemediationOrderNote {
    <#
    .SYNOPSIS
        Opens the text of a fix with the fix that has to come first.
    .EXAMPLE
        Add-RemediationOrderNote -Remediation $row.Remediation -First $order['ENTRA-PERUSER-001']
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()]
        [AllowNull()]
        [string]$Remediation,

        [AllowNull()]
        [object]$First
    )

    if (-not $First) { return $Remediation }
    return "Do this second. First fix $($First.CheckId) ($($First.Setting)). $($First.Reason) Then: $Remediation"
}

function Get-OrderedLane {
    <#
    .SYNOPSIS
        Keeps a fix out of an earlier lane than the fix it waits for.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()]
        [string]$Lane,

        [AllowEmptyString()]
        [string]$FirstLane
    )

    $rank = @{ now = 0; soon = 1; later = 2 }
    if ($Lane -and $FirstLane -and $rank[$FirstLane] -gt $rank[$Lane]) { return $FirstLane }
    return $Lane
}
