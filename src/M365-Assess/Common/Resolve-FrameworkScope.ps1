function Test-OtherFrameworkOnly {
    <#
    .SYNOPSIS
        Says whether a check belongs only to frameworks that the assessor did not choose.
    .DESCRIPTION
        With -ApplicableFramework, such a check leaves the Briefing and the roadmap and
        goes to a list of its own (#1468). The pass rates still count it.

        Three kinds of checks always stay: critical ones, open Defender alerts, and
        checks that map to no framework at all.

        The report and the workbook both use this function, so they agree.
    .PARAMETER CheckId
        The check, with or without its sub-number.
    .PARAMETER Severity
        The severity the report shows for the check.
    .PARAMETER Framework
        The ids of the frameworks that the check maps to.
    .PARAMETER Applicable
        The ids that the assessor chose. Without any, no check is left out.
    .EXAMPLE
        PS> Test-OtherFrameworkOnly -CheckId 'INTUNE-FIPS-001.1' -Severity 'high' -Framework 'cmmc' -Applicable 'cis-m365-v7'

        Returns True.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$CheckId,
        [AllowEmptyString()][string]$Severity,
        [AllowEmptyCollection()][string[]]$Framework = @(),
        [AllowEmptyCollection()][string[]]$Applicable = @()
    )
    $Framework = @($Framework | Where-Object { $_ })
    if (-not $Applicable -or -not $Framework) { return $false }
    if ($Severity -eq 'critical' -or $CheckId -like 'DEFENDER-ALERTS-*') { return $false }
    return -not @($Framework | Where-Object { $_ -in $Applicable })
}
