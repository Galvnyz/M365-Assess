<#
.SYNOPSIS
    Lists the accounts that signed in with only a password to send mail through SMTP.
.DESCRIPTION
    EXO-SMTPAUTH-001 shows which mailboxes may use SMTP AUTH. This report shows who did:
    it reads the successful sign-ins of the last 30 days with the client app
    "Authenticated SMTP" from the Entra sign-in log (#1482). Microsoft starts to refuse
    this sign-in, so these are the accounts whose devices and apps will stop sending.

    An app that uses OAuth has another client app in the log, so it is not listed.
    Failed sign-ins are left out, because most of them are password guessing.

    The first row (RowType Coverage) says how much of the log was read. Without it a
    report could take an unread log for "nobody". One device can sign in thousands of
    times, so the number of pages is limited, newest sign-ins first. DataStatus is:

      Read          The whole period was read.
      Incomplete    The limit was reached. Accounts can be missing.
      Not licensed  The sign-in log needs Microsoft Entra ID P1.
      Not read      Graph refused the request or failed. Reason says why.

    Requires AuditLog.Read.All (already in the Identity scope) and Microsoft Entra ID P1.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned
    to the pipeline.
.PARAMETER WindowDays
    How many days back to read. Entra keeps sign-ins for 30 days.
.PARAMETER MaxPages
    How many pages of up to 1,000 sign-ins to read at most.
.EXAMPLE
    PS> .\Entra\Get-SmtpSignInReport.ps1 -OutputPath '.\smtp-sign-ins.csv'

    Exports one row per account that used Authenticated SMTP.
.NOTES
    Author:  Daren9m
    https://learn.microsoft.com/graph/api/signin-list?view=graph-rest-beta
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath,

    [Parameter()]
    [ValidateRange(1, 30)]
    [int]$WindowDays = 30,

    [Parameter()]
    [ValidateRange(1, 100)]
    [int]$MaxPages = 10
)

$ErrorActionPreference = 'Stop'

if (-not (Assert-GraphConnection)) { return }
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')

function Get-SmtpSignInRow {
    param([string]$RowType, [hashtable]$Value = @{})
    [PSCustomObject]@{
        RowType           = $RowType
        UserPrincipalName = [string]$Value.UserPrincipalName
        DisplayName       = [string]$Value.DisplayName
        SignIns           = $Value.SignIns
        LastSignIn        = [string]$Value.LastSignIn
        IPAddresses       = [string]$Value.IPAddresses
        PeriodDays        = $WindowDays
        DataStatus        = [string]$Value.DataStatus
        Reason            = [string]$Value.Reason
    }
}

$since = [datetime]::UtcNow.AddDays(-$WindowDays).ToString('yyyy-MM-ddTHH:mm:ssZ')
# Without the event types Graph returns only the interactive half of the log.
$filter = "createdDateTime ge $since and clientAppUsed eq 'Authenticated SMTP' and status/errorCode eq 0 and " +
    "(signInEventTypes/any(t: t eq 'interactiveUser') or signInEventTypes/any(t: t eq 'nonInteractiveUser'))"
$accounts = @{}
$status = 'Read'
$reason = ''
$total = 0
$uri = "/beta/auditLogs/signIns?`$filter=$filter&`$top=1000"
$origin = $null
try {
    for ($page = 1; $uri; $page++) {
        if ($page -gt $MaxPages) {
            $status = 'Incomplete'
            $reason = "Stopped after $total sign-ins"
            break
        }
        $response = Invoke-SafeGraphRequest -Uri $uri -ExpectCollection -FirstPageOnly -IncludeNextLink -WarningAction SilentlyContinue -ErrorAction Stop
        foreach ($signIn in @($response['value'] | Where-Object { $_ })) {
            $total++
            $upn = [string]$signIn['userPrincipalName']
            $key = if ($signIn['userId']) { [string]$signIn['userId'] } else { $upn }
            $at = try { ([datetimeoffset]$signIn['createdDateTime']).UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ssZ') } catch { '' }
            if (-not $accounts.ContainsKey($key)) {
                $accounts[$key] = @{ UserPrincipalName = $upn; DisplayName = $signIn['userDisplayName']; SignIns = 0; LastSignIn = ''; Addresses = [System.Collections.Generic.List[string]]::new() }
            }
            $entry = $accounts[$key]
            $entry.SignIns++
            if ($at -gt $entry.LastSignIn) { $entry.LastSignIn = $at }
            # The address is what leads to the printer or server that sends the mail.
            $address = [string]$signIn['ipAddress']
            if ($address -and $address -notin $entry.Addresses) { $entry.Addresses.Add($address) }
        }
        $next = [string]$response['@odata.nextLink']
        if ($next) {
            $nextHost = ([uri]$next).Host
            if ($origin -and $nextHost -ne $origin -or ([uri]$next).Scheme -ne 'https') { throw 'Graph returned a next page on another address.' }
            $origin = $nextHost
        }
        $uri = $next
    }
}
catch {
    $message = "$($_.Exception.Message) $($_.ErrorDetails.Message)"
    if ($message -match 'premium license|RequestFromNonPremiumTenant|RequestFromUnsupportedUserRole.*premium') {
        $status = 'Not licensed'
        $reason = 'The sign-in log needs Microsoft Entra ID P1'
    }
    else {
        $status = if ($total) { 'Incomplete' } else { 'Not read' }
        $code = Get-GraphErrorStatus -ErrorRecord $_
        $reason = if ($code -in 401, 403) { "Access denied ($code). The sign-in log needs AuditLog.Read.All" } else { (($_.Exception.Message -split "`r?`n")[0]).Trim() }
        Write-Warning "Could not read who signs in to SMTP with a password: $reason"
    }
}

$results = @(
    Get-SmtpSignInRow -RowType 'Coverage' -Value @{ SignIns = $total; DataStatus = $status; Reason = $reason }
    foreach ($entry in @($accounts.Values | Sort-Object -Property @{ Expression = { $_.SignIns }; Descending = $true }, { $_.UserPrincipalName })) {
        $entry.IPAddresses = @($entry.Addresses | Select-Object -First 5) -join '; '
        Get-SmtpSignInRow -RowType 'Account' -Value $entry
    }
)
Write-Verbose "SMTP sign-ins: $($accounts.Count) accounts, $status"

if ($OutputPath) {
    $results | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8
    Write-Output "Exported SMTP sign-ins ($($accounts.Count) accounts) to $OutputPath"
}
else {
    Write-Output $results
}
