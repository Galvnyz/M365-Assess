<#
.SYNOPSIS
    Decides when an account was last used, from the signInActivity that Graph returns.
.DESCRIPTION
    Dot-sourced by every collector that reads signInActivity (#1486). Microsoft documents
    lastSignInDateTime and lastNonInteractiveSignInDateTime as the last ATTEMPT, successful
    or not, so an unused account that someone tries to break into looks active. Only
    lastSuccessfulSignInDateTime is use. It has data from 1 December 2023 on, and Microsoft
    did not fill in anything older.
.NOTES
    Author: Daren9m
    https://learn.microsoft.com/graph/api/resources/signinactivity
#>

function Get-AccountUse {
    <#
    .SYNOPSIS
        Returns the last successful sign-in and what is known about later attempts.
    .PARAMETER SignInActivity
        The signInActivity of one user, as Graph or the Graph module returns it.
    .OUTPUTS
        Object with:
          LastUse       UTC time of the last successful sign-in, or $null. An attempt from
                        before December 2023 counts, because its result is not known.
          LastAttempt   UTC time of the last attempt of any kind, or $null.
          AttemptsOnly  True when there are attempts, and none succeeded since 1 December
                        2023. This is not "never signed in": older use is not recorded.
          FailedUntil   Time of the last attempt when it came more than a day after the
                        last use, or $null.
          Text          One phrase for a result, such as "last sign-in 2026-05-01".
    .EXAMPLE
        $use = Get-AccountUse -SignInActivity $user.signInActivity
        if (-not $use.LastUse -or $use.LastUse -lt $cutoff) { 'not in use' }
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter()]
        [AllowNull()]
        [object]$SignInActivity
    )

    $toUtc = {
        param($Value)
        if (-not $Value) { return $null }
        try { ([datetimeoffset]$Value).UtcDateTime } catch { $null }
    }
    $recordedSince = [datetime]::new(2023, 12, 1, 0, 0, 0, [System.DateTimeKind]::Utc)
    $lastUse = $null
    $lastAttempt = $null
    if ($null -ne $SignInActivity) {
        $lastUse = & $toUtc $SignInActivity.lastSuccessfulSignInDateTime
        $lastAttempt = @((& $toUtc $SignInActivity.lastSignInDateTime), (& $toUtc $SignInActivity.lastNonInteractiveSignInDateTime), $lastUse |
            Where-Object { $_ } | Sort-Object -Descending) | Select-Object -First 1
        # A cloud or module version that does not return the property says nothing about success.
        $returned = if ($SignInActivity -is [System.Collections.IDictionary]) { @($SignInActivity.Keys) -contains 'lastSuccessfulSignInDateTime' }
                    else { $null -ne $SignInActivity.PSObject.Properties['lastSuccessfulSignInDateTime'] }
        if (-not $lastUse -and $lastAttempt -and (-not $returned -or $lastAttempt -lt $recordedSince)) { $lastUse = $lastAttempt }
    }
    # Both dates come from one record that Microsoft updates within a day.
    $failedUntil = if ($lastAttempt -and (-not $lastUse -or $lastAttempt -gt $lastUse.AddDays(1))) { $lastAttempt } else { $null }
    $attempts = if ($failedUntil) { ", attempts without success until $($failedUntil.ToString('yyyy-MM-dd'))" } else { '' }
    [PSCustomObject]@{
        LastUse      = $lastUse
        LastAttempt  = $lastAttempt
        AttemptsOnly = $null -ne $lastAttempt -and $null -eq $lastUse
        FailedUntil  = $failedUntil
        Text         = $(if ($lastUse) { "last sign-in $($lastUse.ToString('yyyy-MM-dd'))$attempts" }
            elseif ($lastAttempt) { "no successful sign-in since December 2023$attempts" }
            else { 'no sign-in recorded' })
    }
}
