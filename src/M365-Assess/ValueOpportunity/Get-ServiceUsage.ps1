<#
.SYNOPSIS
    Counts the licensed users who were active in each service and in Microsoft 365 Copilot.
.DESCRIPTION
    Reads two Microsoft usage summaries (#1398). Both return counts without names, so
    the setting that hides names in usage reports does not matter.

    A product can be assigned to everyone and used by few. This is what shows it.
    Without a Copilot license there are no Copilot rows.

    Microsoft offers both reports in the global cloud only. In the other clouds one row
    says so, because a count of zero would be wrong.

    Requires Reports.Read.All. A signed-in user also needs a role that can read usage
    reports, such as Reports Reader.
.PARAMETER ProjectRoot
    Path to the module root.
.PARAMETER AssessmentFolder
    Path to the assessment output folder. Not used: the orchestrator passes it to every
    collector of the section.
.EXAMPLE
    PS> .\ValueOpportunity\Get-ServiceUsage.ps1

    Lists licensed and active users per service.
.NOTES
    M365 Assess - Value Opportunity
#>
[CmdletBinding()]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'AssessmentFolder')]
param(
    [Parameter()]
    [string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot),

    [Parameter()]
    [string]$AssessmentFolder
)

$ErrorActionPreference = 'Stop'

if (-not (Assert-GraphConnection)) { return }

. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')
. (Join-Path -Path $ProjectRoot -ChildPath 'Common/Resolve-TenantLicenses.ps1')

function ConvertTo-UsageRow {
    param([string]$Area, [string]$Service, $Licensed, $Active, [int]$PeriodDays, [string]$RefreshDate, [string]$DataStatus = 'Read')
    [PSCustomObject]@{
        Area          = $Area
        Service       = $Service
        LicensedUsers = $Licensed
        ActiveUsers   = $Active
        PeriodDays    = $PeriodDays
        RefreshDate   = $RefreshDate
        DataStatus    = $DataStatus
    }
}

$cloud = [string](Get-MgContext).Environment
if ($cloud -in 'USGov', 'USGovDoD', 'China') {
    Write-Output (ConvertTo-UsageRow -Area 'Microsoft 365' -Service 'All services' -DataStatus 'Not available in this cloud')
    return
}

$howToFix = 'To fix: grant Reports.Read.All, and a role such as Reports Reader to a signed-in account, then run the assessment again.'
$results = [System.Collections.Generic.List[object]]::new()

# ------------------------------------------------------------------
# Active users per service. The report has one row for the whole tenant.
# ------------------------------------------------------------------
$tempFile = [System.IO.Path]::GetTempFileName()
try {
    Invoke-SafeGraphRequest -Uri "/v1.0/reports/getOffice365ServicesUserCounts(period='D30')" -OutputFilePath $tempFile -Verbose:$false
    $report = @(Import-Csv -LiteralPath $tempFile)
    if ($report.Count -and $report[0].PSObject.Properties.Name -notcontains 'Exchange Active') { throw 'The report has other columns than expected.' }
    if ($report.Count) {
        foreach ($service in @(@('All services', 'Office 365'), @('Exchange', 'Exchange'), @('Teams', 'Teams'), @('SharePoint', 'SharePoint'), @('OneDrive', 'OneDrive'))) {
            $active = $report[0]."$($service[1]) Active"
            $inactive = $report[0]."$($service[1]) Inactive"
            if ("$active" -notmatch '^\d+$' -or "$inactive" -notmatch '^\d+$') { continue }
            $results.Add((ConvertTo-UsageRow -Area 'Microsoft 365' -Service $service[0] -Licensed ([int]$active + [int]$inactive) -Active ([int]$active) -PeriodDays 30 -RefreshDate $report[0].'Report Refresh Date'))
        }
    }
}
catch {
    Write-Warning "Could not read how many users are active in each service. $howToFix $($_.Exception.Message)"
}
finally {
    Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue
}

# ------------------------------------------------------------------
# Microsoft 365 Copilot, overall and per app
# ------------------------------------------------------------------
$licenses = Resolve-TenantLicenses
$hasCopilot = @('M365_COPILOT_APPS', 'M365_COPILOT_BUSINESS_CHAT' | Where-Object { $licenses.ActiveServicePlans.Contains($_) }).Count -gt 0
if ($hasCopilot) {
    try {
        $answer = Invoke-SafeGraphRequest -Uri "/v1.0/copilot/reports/getMicrosoft365CopilotUserCountSummary(period='D28')?`$format=application/json" -ExpectCollection
        $summary = @($answer['value'])[0]
        $counts = if ($summary) { @($summary['adoptionByProduct'])[0] }
        foreach ($app in @(@('Any app', 'anyApp'), @('Copilot Chat', 'copilotChat'), @('Teams', 'microsoftTeams'), @('Outlook', 'outlook'), @('Word', 'word'), @('Excel', 'excel'), @('PowerPoint', 'powerPoint'), @('OneNote', 'oneNote'), @('Loop', 'loop'))) {
            if (-not $counts) { break }
            $enabled = $counts["$($app[1])EnabledUsers"]
            $active = $counts["$($app[1])ActiveUsers"]
            if ($null -eq $enabled -or $null -eq $active) { continue }
            $results.Add((ConvertTo-UsageRow -Area 'Microsoft 365 Copilot' -Service $app[0] -Licensed ([int]$enabled) -Active ([int]$active) -PeriodDays 28 -RefreshDate $summary['reportRefreshDate']))
        }
    }
    catch {
        Write-Warning "Could not read how many users are active in Microsoft 365 Copilot. $howToFix $($_.Exception.Message)"
    }
}

Write-Verbose "Service usage: $($results.Count) rows"
Write-Output $results.ToArray()
