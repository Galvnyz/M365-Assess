<#
.SYNOPSIS
    Groups the checks that could not be read by the setup step they wait on (#1465).
.DESCRIPTION
    When a service refuses the assessment, every check that depends on it becomes
    Unknown, each with the reason in its own row. The steps in
    controls/setup-steps.json put those checks back together: one step, the command
    that does it and the role that can run it.

    The report and the summary at the end of a run both use this file, so they name
    the same steps. It adds a group to a result and never changes the status.

      Get-SetupStep           The steps, in the order they are tried.
      Resolve-SetupStep       The step that one result waits on, or nothing.
      Get-WaitingCheckGroup   The steps of a finished run with their number of checks.
#>

function Get-SetupStep {
    <#
    .SYNOPSIS
        Reads the setup steps, most specific first.
    .EXAMPLE
        Get-SetupStep | Select-Object id, title
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param([string]$Path = (Join-Path -Path $PSScriptRoot -ChildPath '../controls/setup-steps.json'))
    try { @((Get-Content -LiteralPath $Path -Raw -ErrorAction Stop | ConvertFrom-Json).steps) }
    catch { Write-Warning "The setup steps could not be read, so checks are not grouped by the step they wait on: $_" }
}

function Resolve-SetupStep {
    <#
    .SYNOPSIS
        Finds the step that an Unknown result waits on.
    .DESCRIPTION
        Reads the recorded reason: Limitations, and the current value for rows that
        carry the reason there. Returns nothing for any other status and for a reason
        that no step explains.
    .EXAMPLE
        Resolve-SetupStep -Row $result -Step (Get-SetupStep)
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][PSCustomObject]$Row,
        [Parameter(Mandatory)][AllowEmptyCollection()][AllowNull()][object[]]$Step
    )
    if ($Row.PSObject.Properties['Status'].Value -ne 'Unknown') { return }
    $reason = @(foreach ($field in 'Limitations', 'CurrentValue') {
        if ($Row.PSObject.Properties[$field]) { $Row.$field }
    }) -join ' '
    foreach ($item in $Step) {
        if (-not $item) { continue }
        if ($item.checkId -and "$($Row.CheckId)" -notmatch $item.checkId) { continue }
        if ($reason -notmatch $item.match) { continue }
        if ($item.exclude -and $reason -match $item.exclude) { continue }
        return $item
    }
}

function Get-WaitingCheckGroup {
    <#
    .SYNOPSIS
        Counts the checks of a finished run per setup step, largest group first.
    .DESCRIPTION
        Reads the collectors' result files. Compromise indicators are left out,
        because the report keeps them apart from the checks.
    .EXAMPLE
        Get-WaitingCheckGroup -AssessmentFolder $folder
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$AssessmentFolder)
    $steps = @(Get-SetupStep)
    $counts = @{}
    foreach ($file in Get-ChildItem -LiteralPath $AssessmentFolder -Filter '*.csv' -File) {
        if ($file.Name -notmatch '^\d') { continue }
        $header = Get-Content -LiteralPath $file.FullName -TotalCount 1
        if ($header -notmatch '\bCheckId\b' -or $header -notmatch '\bStatus\b') { continue }
        foreach ($row in Import-Csv -LiteralPath $file.FullName) {
            if (-not $row.CheckId -or $row.CheckId -like 'IOC-*') { continue }
            $step = Resolve-SetupStep -Row $row -Step $steps
            if ($step) { $counts[$step.id] = 1 + $counts[$step.id] }
        }
    }
    $steps | Where-Object { $counts[$_.id] } | ForEach-Object {
        [PSCustomObject]@{ Id = $_.id; Checks = $counts[$_.id]; Title = $_.title; Command = $_.command; Role = $_.role }
    } | Sort-Object -Property @{ Expression = 'Checks'; Descending = $true }, Title
}
