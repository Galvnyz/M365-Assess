<#
.SYNOPSIS
    Counts the users who were active in each service and in Microsoft 365 Copilot.
.DESCRIPTION
    Reads two Microsoft usage summaries (#1398). Both return counts without names, so
    the setting that hides names in usage reports does not matter.

    A product can be assigned to everyone and used by few. This is what shows it.
    Without a Copilot license there are no Copilot rows.

    UserCount is Microsoft's own number: active plus inactive users of a service, or the
    users who have Copilot. It can differ from the number of licenses in the tenant.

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

    Lists the users and the active users per service.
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
    param([string]$Area, [string]$Service, $Users, $Active, [int]$PeriodDays, [string]$RefreshDate, [string]$DataStatus = 'Read')
    [PSCustomObject]@{
        Area          = $Area
        Service       = $Service
        UserCount     = $Users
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

$results = [System.Collections.Generic.List[object]]::new()

function Import-UsageReport {
    # Both reports are files with one row for the whole tenant.
    param([Parameter(Mandatory)][string]$Uri, [Parameter(Mandatory)][string]$Column)
    $tempFile = [System.IO.Path]::GetTempFileName()
    try {
        Invoke-SafeGraphRequest -Uri $Uri -OutputFilePath $tempFile -Verbose:$false
        $report = @(Import-Csv -LiteralPath $tempFile)
        if ($report.Count -and $report[0].PSObject.Properties.Name -notcontains $Column) { throw 'The report has other columns than expected.' }
        $report | Select-Object -First 1
    }
    finally {
        Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue
    }
}

function Write-UsageWarning {
    # Only a refused read is solved with a permission or a role.
    param([Parameter(Mandatory)][string]$Message, [Parameter(Mandatory)][System.Management.Automation.ErrorRecord]$ErrorRecord)
    $refused = (Get-GraphErrorStatus -ErrorRecord $ErrorRecord) -in 401, 403 -or $ErrorRecord.Exception.Message -match 'Forbidden|Unauthorized'
    $fix = if ($refused) { ' To fix: grant Reports.Read.All, and a role such as Reports Reader to a signed-in account, then run the assessment again.' }
    Write-Warning "$Message$fix $($ErrorRecord.Exception.Message)"
}

# ------------------------------------------------------------------
# Active users per service. The report has one row for the whole tenant.
# ------------------------------------------------------------------
try {
    $report = Import-UsageReport -Uri "/v1.0/reports/getOffice365ServicesUserCounts(period='D30')" -Column 'Exchange Active'
    if ($report) {
        foreach ($service in @(@('All services', 'Office 365'), @('Exchange', 'Exchange'), @('Teams', 'Teams'), @('SharePoint', 'SharePoint'), @('OneDrive', 'OneDrive'))) {
            $active = $report."$($service[1]) Active"
            $inactive = $report."$($service[1]) Inactive"
            if ("$active" -notmatch '^\d+$' -or "$inactive" -notmatch '^\d+$') { continue }
            $results.Add((ConvertTo-UsageRow -Area 'Microsoft 365' -Service $service[0] -Users ([int]$active + [int]$inactive) -Active ([int]$active) -PeriodDays 30 -RefreshDate $report.'Report Refresh Date'))
        }
    }
}
catch {
    Write-UsageWarning -Message 'Could not read how many users are active in each service.' -ErrorRecord $_
}

# ------------------------------------------------------------------
# Microsoft 365 Copilot, overall and per app. The v1.0 address refuses the JSON format
# that its documentation shows (HTTP 400 "JSON format is not supported"), so this reads the file.
# ------------------------------------------------------------------
$licenses = Resolve-TenantLicenses
$hasCopilot = @('M365_COPILOT_APPS', 'M365_COPILOT_BUSINESS_CHAT' | Where-Object { $licenses.ActiveServicePlans.Contains($_) }).Count -gt 0
if ($hasCopilot) {
    try {
        $report = Import-UsageReport -Uri "/v1.0/copilot/reports/getMicrosoft365CopilotUserCountSummary(period='D28')" -Column 'Any App Enabled Users'
        foreach ($app in @(@('Any app', 'Any App'), @('Copilot Chat', 'Copilot Chat'), @('Teams', 'Microsoft Teams'), @('Outlook', 'Outlook'), @('Word', 'Word'), @('Excel', 'Excel'), @('PowerPoint', 'PowerPoint'), @('OneNote', 'OneNote'), @('Loop', 'Loop'))) {
            if (-not $report) { break }
            $enabled = $report."$($app[1]) Enabled Users"
            $active = $report."$($app[1]) Active Users"
            if ("$enabled" -notmatch '^\d+$' -or "$active" -notmatch '^\d+$') { continue }
            $results.Add((ConvertTo-UsageRow -Area 'Microsoft 365 Copilot' -Service $app[0] -Users ([int]$enabled) -Active ([int]$active) -PeriodDays 28 -RefreshDate $report.'Report Refresh Date'))
        }
    }
    catch {
        Write-UsageWarning -Message 'Could not read how many users are active in Microsoft 365 Copilot.' -ErrorRecord $_
    }
}

Write-Verbose "Service usage: $($results.Count) rows"
Write-Output $results.ToArray()
