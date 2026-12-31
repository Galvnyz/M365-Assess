# Emergency access (break-glass) account detection, shared by the checks that
# need to know which accounts are meant to stay outside normal controls (#1315):
# ENTRA-BREAKGLASS-001/002, ENTRA-STALEADMIN-001, ENTRA-ADMIN-001 and
# CA-EXCLUSION-001.

function Test-EmergencyAccessName {
    <#
    .SYNOPSIS
        Tells whether an account is named as an emergency access account.
    .PARAMETER Name
        Display name, user principal name or both. Any match counts.
    .EXAMPLE
        Test-EmergencyAccessName -Name 'Break Glass 01', 'bg01@contoso.com'
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][AllowNull()][AllowEmptyString()][AllowEmptyCollection()][string[]]$Name)
    [bool](@($Name) -match 'break.?glass|emergency.?access|emer.?admin|bg.?admin')
}

. (Join-Path -Path $PSScriptRoot -ChildPath 'AccountUse.ps1')

function Get-DirectoryUserDetail {
    <#
    .SYNOPSIS
        Reads the account properties that role member lists do not return.
    .DESCRIPTION
        directoryRoles/{id}/members returns a default property set, so
        onPremisesSyncEnabled, assignedLicenses and signInActivity are missing
        there and look like "not synced", "no licence" and "never signed in".
        This reads them from /users, 15 accounts at a time.

        signInActivity needs AuditLog.Read.All and Entra ID P1. When it is
        refused the other properties are read without it and SignInRead is false.
    .PARAMETER UserId
        Object IDs to read.
    .OUTPUTS
        Hashtable keyed by object ID. An account that could not be read is
        absent, so callers can tell "unknown" from "no".
    .EXAMPLE
        $details = Get-DirectoryUserDetail -UserId $adminIds
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)][AllowEmptyCollection()][string[]]$UserId)

    $details = @{}
    $select = 'id,displayName,userPrincipalName,accountEnabled,onPremisesSyncEnabled,assignedLicenses,mail'
    $ids = @($UserId | Where-Object { $_ } | Select-Object -Unique)
    for ($i = 0; $i -lt $ids.Count; $i += 15) {
        $chunk = @($ids[$i..[math]::Min($i + 14, $ids.Count - 1)])
        $filter = "id in ($(($chunk | ForEach-Object { "'$_'" }) -join ','))"
        $response = $null
        $signInRead = $true
        try {
            $response = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri "/v1.0/users?`$filter=$filter&`$select=$select,signInActivity" -ErrorAction Stop -WarningAction SilentlyContinue
        }
        catch {
            Write-Verbose "Sign-in activity not readable, reading accounts without it: $_"
            $signInRead = $false
            try {
                $response = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri "/v1.0/users?`$filter=$filter&`$select=$select" -ErrorAction Stop
            }
            catch { Write-Verbose "Could not read account details: $_" }
        }
        foreach ($user in @($response.value)) {
            if (-not $user -or -not $user.id) { continue }
            $use = Get-AccountUse -SignInActivity $user.signInActivity
            $details[[string]$user.id] = [PSCustomObject]@{
                Id                    = [string]$user.id
                DisplayName           = [string]$user.displayName
                UserPrincipalName     = [string]$user.userPrincipalName
                AccountEnabled        = $user.accountEnabled
                OnPremisesSyncEnabled = $user.onPremisesSyncEnabled -eq $true
                LicenseCount          = @($user.assignedLicenses | Where-Object { $_ }).Count
                HasMail               = -not [string]::IsNullOrWhiteSpace($user.mail)
                SignInRead            = $signInRead
                LastSignIn            = $use.LastUse
                AttemptsOnly          = $use.AttemptsOnly
            }
        }
    }
    return $details
}

function Get-EmergencyAccessAccount {
    <#
    .SYNOPSIS
        Picks the emergency access accounts out of a list of administrators.
    .DESCRIPTION
        High confidence: the account is named as one (break glass, emergency
        access).

        Medium confidence: the account is excluded from at least half of the
        enabled Conditional Access policies that would otherwise apply to it,
        and at least two of these are known to be true: it has no licence, it has
        no mail address, it has not signed in for 90 days.

        One Conditional Access exclusion alone proves nothing: a daily-use or
        vendor account is often excluded from a single policy. Properties that
        could not be read never count as a signal.
    .PARAMETER Account
        Administrators to look at: Id, DisplayName and UserPrincipalName.
    .PARAMETER Policy
        Conditional Access policies as Graph returns them.
    .PARAMETER Detail
        Result of Get-DirectoryUserDetail. Without it only names are used.
    .PARAMETER ExcludedFrom
        Accounts each policy leaves out through a user, group or role exclusion:
        policy ID to a hashtable keyed by account ID. Without it only accounts
        excluded by name count.
    .OUTPUTS
        Objects with Id, DisplayName, UserPrincipalName, Confidence and Signals.
    .EXAMPLE
        Get-EmergencyAccessAccount -Account $admins -Policy $policies -Detail $details
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Account,
        [Parameter()][AllowEmptyCollection()][object[]]$Policy = @(),
        [Parameter()][hashtable]$Detail = @{},
        [Parameter()][hashtable]$ExcludedFrom = @{}
    )

    $rareSignInDays = 90
    $broad = @($Policy | Where-Object {
        $_ -and $_.state -eq 'enabled' -and $_.conditions -and $_.conditions.users -and
        (@($_.conditions.users.includeUsers) -contains 'All' -or @($_.conditions.users.includeRoles | Where-Object { $_ }).Count -gt 0)
    })

    foreach ($candidate in $Account) {
        if (-not $candidate) { continue }
        $signals = [System.Collections.Generic.List[string]]::new()
        $confidence = ''
        if (Test-EmergencyAccessName -Name @([string]$candidate.DisplayName, [string]$candidate.UserPrincipalName)) {
            $signals.Add('name match')
            $confidence = 'High'
        }
        else {
            $excluded = @($broad | Where-Object {
                @($_.conditions.users.excludeUsers) -contains [string]$candidate.Id -or
                ($_.id -and $ExcludedFrom[[string]$_.id] -and $ExcludedFrom[[string]$_.id].ContainsKey([string]$candidate.Id))
            })
            if ($excluded.Count -eq 0 -or ($excluded.Count * 2) -lt $broad.Count) { continue }
            $detailRow = $Detail[[string]$candidate.Id]
            if (-not $detailRow) { continue }
            if ($detailRow.LicenseCount -eq 0) { $signals.Add('no licence') }
            if (-not $detailRow.HasMail) { $signals.Add('no mailbox') }
            if ($detailRow.SignInRead) {
                if ($detailRow.AttemptsOnly) { $signals.Add('no successful sign-in since December 2023') }
                elseif (-not $detailRow.LastSignIn) { $signals.Add('no sign-in recorded') }
                elseif ([datetime]$detailRow.LastSignIn -lt (Get-Date).AddDays(-$rareSignInDays)) { $signals.Add("no sign-in for $rareSignInDays days") }
            }
            if ($signals.Count -lt 2) { continue }
            $signals.Insert(0, "excluded from $($excluded.Count) of $($broad.Count) Conditional Access policies")
            $confidence = 'Medium'
        }
        [PSCustomObject]@{
            Id                = [string]$candidate.Id
            DisplayName       = [string]$candidate.DisplayName
            UserPrincipalName = [string]$candidate.UserPrincipalName
            Confidence        = $confidence
            Signals           = $signals.ToArray()
        }
    }
}
