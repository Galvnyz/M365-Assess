<#
.SYNOPSIS
    Lists the commercial subscriptions of the tenant with their renewal or end date.
.DESCRIPTION
    Reads the subscriptions behind the licenses (#1397). A product can have several,
    each with its own date, so there is one row per subscription. A trial is marked.

    Graph gives the date on which a subscription moves to its next state unless it is
    renewed. It does not say whether the subscription renews by itself.

    The IDs of the owner and of the subscription are not saved.

    Requires Organization.Read.All, which the section already uses for the licenses.
.PARAMETER ProjectRoot
    Path to the module root (contains assets/).
.PARAMETER AssessmentFolder
    Path to the assessment output folder. Its license report has the product names.
.EXAMPLE
    PS> .\ValueOpportunity\Get-SubscriptionReport.ps1 -ProjectRoot . -AssessmentFolder $folder

    Lists the subscriptions, the one with the next date first.
.NOTES
    M365 Assess - Value Opportunity
#>
[CmdletBinding()]
param(
    [Parameter()]
    [string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot),

    [Parameter()]
    [string]$AssessmentFolder
)

$ErrorActionPreference = 'Stop'

if (-not (Assert-GraphConnection)) { return }

. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Resolve-ProductName.ps1')

function ConvertTo-SubscriptionDate {
    param($Value)
    if (-not $Value) { return '' }
    try { return ([datetimeoffset]$Value).UtcDateTime.ToString('yyyy-MM-dd') }
    catch { return '' }
}

try {
    $subscriptions = @((Invoke-SafeGraphRequest -Uri '/v1.0/directory/subscriptions' -ExpectCollection)['value'])
}
catch {
    Write-Warning ('Could not read the subscriptions, so renewal dates are not shown. ' +
        "To fix: grant Organization.Read.All, then run the assessment again. $($_.Exception.Message)")
    return
}

$names = Get-ProductNameMap -ProjectRoot $ProjectRoot -AssessmentFolder $AssessmentFolder -SkuPartNumber @($subscriptions | ForEach-Object { [string]$_['skuPartNumber'] })
$results = foreach ($subscription in $subscriptions) {
    # A deleted subscription is history: it has no seats and no next date.
    if (-not $subscription -or $subscription['status'] -eq 'Deleted') { continue }
    $sku = [string]$subscription['skuPartNumber']
    [PSCustomObject]@{
        License       = if ($names[$sku]) { $names[$sku] } else { $sku }
        SkuPartNumber = $sku
        Status        = [string]$subscription['status']
        IsTrial       = $subscription['isTrial'] -eq $true
        Seats         = [int]$subscription['totalLicenses']
        CreatedDate   = ConvertTo-SubscriptionDate -Value $subscription['createdDateTime']
        NextDate      = ConvertTo-SubscriptionDate -Value $subscription['nextLifecycleDateTime']
    }
}

# A subscription without a date goes last
$results = @($results | Sort-Object -Property @{ Expression = { if ($_.NextDate) { $_.NextDate } else { '9999' } } }, License)
Write-Verbose "Subscriptions: $($results.Count)"
Write-Output $results
