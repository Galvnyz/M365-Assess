<#
.SYNOPSIS
    Generates a per-account user inventory for directory browsing and account review.
.DESCRIPTION
    Enumerates every user object in Microsoft Entra ID via Microsoft Graph and
    records one row per account: type, enabled state, sync source, licences,
    creation date, sign-in dates, guest invitation state, department and job
    title. The report's Inventory view
    joins these rows with the MFA and admin role reports so a reviewer can find
    stale, unused, unlicensed or unexpected accounts.

    LastActivityDateTime is the last successful sign-in of any kind. The other
    sign-in dates count failed attempts too, because Graph does: LastSignInDateTime
    (interactive), LastNonInteractiveSignIn and LastAttemptDateTime (the latest).
    An empty LastActivityDateTime next to an attempt means that no sign-in
    succeeded since December 2023, when Microsoft began to record this.

    Sign-in activity requires AuditLog.Read.All and Microsoft Entra ID P1. When
    it is unavailable the collector retries without it and records
    SignInDataStatus = Unavailable, so "never signed in" is never inferred from
    missing data.

    Licence names come from subscribedSkus (Organization.Read.All). When that
    read fails, the SKU IDs are listed instead.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned
    to the pipeline.
.EXAMPLE
    PS> .\Inventory\Get-UserInventory.ps1 -OutputPath '.\user-inventory.csv'

    Exports one row per user account to CSV.
.NOTES
    M365 Assess - Inventory
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath
)
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/AccountUse.ps1')

$ErrorActionPreference = 'Stop'

if (-not (Assert-GraphConnection)) { return }

# ------------------------------------------------------------------
# Licence SKU names (best effort)
# ------------------------------------------------------------------
$skuNames = @{}
try {
    $skus = Invoke-SafeGraphRequest -Method GET -Uri '/v1.0/subscribedSkus?$select=skuId,skuPartNumber'
    foreach ($sku in @($skus.value)) {
        if ($sku.skuId) { $skuNames[[string]$sku.skuId] = [string]$sku.skuPartNumber }
    }
}
catch {
    Write-Verbose "Licence names unavailable; SKU IDs will be listed instead: $($_.Exception.Message)"
}

# ------------------------------------------------------------------
# Users (paginated). Retry without signInActivity when it is not licensed
# or not consented, matching Get-UserSummary.
# ------------------------------------------------------------------
$baseFields = 'id,displayName,userPrincipalName,userType,accountEnabled,assignedLicenses,onPremisesSyncEnabled,createdDateTime,externalUserState,department,jobTitle,lastPasswordChangeDateTime'
$selectFields = "$baseFields,signInActivity"
$uri = "/v1.0/users?`$select=$selectFields&`$top=999"
$signInAvailable = $true
$allUsers = [System.Collections.Generic.List[object]]::new()

do {
    try {
        $response = Invoke-SafeGraphRequest -Method GET -Uri $uri -Headers @{ 'ConsistencyLevel' = 'eventual' }
    }
    catch {
        if ($signInAvailable -and $_.ToString() -match 'signInActivity|AuditLog|Authorization_RequestDenied|Insufficient privileges|Neither combinator') {
            Write-Warning 'SignInActivity not available (requires AuditLog.Read.All + Microsoft Entra ID P1). Listing accounts without sign-in dates.'
            $signInAvailable = $false
            $uri = "/v1.0/users?`$select=$baseFields&`$top=999"
            $allUsers.Clear()
            continue
        }
        Write-Error "Failed to retrieve users from Microsoft Graph: $_"
        return
    }
    foreach ($user in @($response.value)) { $allUsers.Add($user) }
    $uri = $response.'@odata.nextLink'
} while ($uri)

Write-Verbose "Processing $($allUsers.Count) user accounts..."

function ConvertTo-InventoryDate {
    param($Value)
    if (-not $Value) { return '' }
    try { return ([datetimeoffset]$Value).UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ssZ') }
    catch { return [string]$Value }
}

$status = if ($signInAvailable) { 'Available' } else { 'Unavailable' }
$results = foreach ($user in $allUsers) {
    $licenses = @($user.assignedLicenses | Where-Object { $_.skuId } | ForEach-Object {
        $id = [string]$_.skuId
        if ($skuNames.ContainsKey($id)) { $skuNames[$id] } else { $id }
    } | Sort-Object)
    # The two dates that Graph keeps per kind of sign-in are attempts. Only a success is use (#1486).
    $use = Get-AccountUse -SignInActivity $(if ($signInAvailable) { $user.signInActivity })
    $interactive = if ($signInAvailable) { ConvertTo-InventoryDate -Value $user.signInActivity.lastSignInDateTime } else { '' }
    $nonInteractive = if ($signInAvailable) { ConvertTo-InventoryDate -Value $user.signInActivity.lastNonInteractiveSignInDateTime } else { '' }
    [PSCustomObject]@{
        DisplayName                = $user.displayName
        UserPrincipalName          = $user.userPrincipalName
        UserType                   = $user.userType
        AccountEnabled             = $user.accountEnabled
        Source                     = if ($user.onPremisesSyncEnabled -eq $true) { 'Synced' } else { 'Cloud' }
        CreatedDateTime            = ConvertTo-InventoryDate -Value $user.createdDateTime
        LastSignInDateTime         = $interactive
        LastNonInteractiveSignIn   = $nonInteractive
        LastActivityDateTime       = ConvertTo-InventoryDate -Value $use.LastUse
        LastAttemptDateTime        = ConvertTo-InventoryDate -Value $use.LastAttempt
        SignInDataStatus           = $status
        LicenseCount               = $licenses.Count
        Licenses                   = $licenses -join '; '
        ExternalUserState          = $user.externalUserState
        Department                 = $user.department
        JobTitle                   = $user.jobTitle
        LastPasswordChangeDateTime = ConvertTo-InventoryDate -Value $user.lastPasswordChangeDateTime
        ObjectId                   = $user.id
    }
}

$results = @($results) | Sort-Object -Property DisplayName

Write-Verbose "User inventory: $($results.Count) accounts, sign-in data $status"

if ($OutputPath) {
    $results | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8
    Write-Output "Exported user inventory ($($results.Count) accounts) to $OutputPath"
}
else {
    Write-Output $results
}
