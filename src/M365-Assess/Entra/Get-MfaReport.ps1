<#
.SYNOPSIS
    Reports MFA registration details for all users in Entra ID.
.DESCRIPTION
    Queries the Microsoft Graph authentication methods user registration details
    endpoint to produce a per-user MFA and SSPR registration report. Shows whether
    each user is MFA registered, MFA capable, passwordless capable, SSPR registered,
    SSPR capable, and which methods they have enrolled. Essential for security
    assessments and MFA/SSPR adoption tracking.

    Every record stays in the output, but accounts that cannot complete MFA are
    marked MfaScope = 'Excluded' with the reason in MfaScopeReason, so coverage
    figures count only accounts that can sign in interactively:
    - Disabled accounts (accountEnabled = false). Entra normally leaves these out
      of the registration report already; this is a guard in case it returns them.
    - Directory synchronization service accounts (members of the Directory
      Synchronization Accounts role, or the Entra Connect Sync_* naming), which
      authenticate non-interactively and cannot register MFA.
    - Exchange HealthMailbox and system mailbox accounts synced from on-premises
      Exchange, which no person signs in with (#1318). Bookings scheduling mailbox
      accounts look like any other account in Entra, so the report leaves them out
      when the mailbox inventory of the same run identifies them.
    Guests stay in scope: they can be required to complete MFA.

    Requires Microsoft.Graph.Reports module and the following permissions:
    AuditLog.Read.All, UserAuthenticationMethod.Read.All
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned
    to the pipeline.
.EXAMPLE
    PS> . .\Common\Connect-Service.ps1
    PS> Connect-Service -Service Graph -Scopes 'AuditLog.Read.All','UserAuthenticationMethod.Read.All'
    PS> .\Entra\Get-MfaReport.ps1

    Displays MFA registration status for all users.
.EXAMPLE
    PS> .\Entra\Get-MfaReport.ps1 -OutputPath '.\mfa-report.csv'

    Exports MFA registration details to CSV for review.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath
)

. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/CaPolicyAudience.ps1')

$ErrorActionPreference = 'Stop'

function Get-MfaMethodStrength {
    <#
    .SYNOPSIS
        Classifies the strongest MFA method from a list of registered methods.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter()]
        [string[]]$Methods
    )

    $phishingResistant = @(
        'fido2'
        'windowsHelloForBusiness'
        'x509CertificateMultiFactor'
        'passKeyDeviceBound'
        'passKeyDeviceBoundAuthenticator'
    )
    $standard = @(
        'microsoftAuthenticatorPush'
        'microsoftAuthenticatorPasswordless'
        'softwareOneTimePasscode'
    )
    $weak = @(
        'mobilePhone'
        'alternateMobilePhone'
        'voiceAlternateMobile'
        'email'
    )

    if (-not $Methods -or $Methods.Count -eq 0) { return 'None' }
    if ($Methods | Where-Object { $_ -in $phishingResistant }) { return 'Phishing-Resistant' }
    if ($Methods | Where-Object { $_ -in $standard }) { return 'Standard' }
    if ($Methods | Where-Object { $_ -in $weak }) { return 'Weak' }
    return 'Unknown'
}

function Get-MfaScopeExclusion {
    <#
    .SYNOPSIS
        Returns a map of user id to the reason an account cannot complete MFA.
    .DESCRIPTION
        A lookup that fails is warned about and skipped, so its accounts stay in
        scope. Coverage can only be overstated as a gap, never hidden.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param()

    $excluded = @{}

    try {
        $disabledParams = @{
            Method           = 'GET'
            Uri              = "/v1.0/users?`$filter=accountEnabled eq false&`$select=id&`$top=999"
            ExpectCollection = $true
            ErrorAction      = 'Stop'
        }
        $disabled = Invoke-SafeGraphRequest @disabledParams
        foreach ($user in @(if ($disabled -and $disabled['value']) { $disabled['value'] })) {
            if ($user['id']) { $excluded[[string]$user['id']] = 'Disabled account' }
        }
    }
    catch {
        Write-Warning "Could not read disabled accounts; they stay in the MFA scope: $($_.Exception.Message)"
    }

    # Directory Synchronization Accounts role. A 404 means the role was never
    # activated, so the tenant has no sync account.
    $syncRoleTemplateId = 'd29b2b05-8046-44ba-8758-1e26182fcf32'
    try {
        $syncParams = @{
            Method           = 'GET'
            Uri              = "/v1.0/directoryRoles(roleTemplateId='$syncRoleTemplateId')/members?`$select=id"
            ExpectCollection = $true
            NotFoundOk       = $true
            ErrorAction      = 'Stop'
        }
        $syncMembers = Invoke-SafeGraphRequest @syncParams
        foreach ($member in @(if ($syncMembers -and $syncMembers['value']) { $syncMembers['value'] })) {
            if ($member['id'] -and $member['@odata.type'] -ne '#microsoft.graph.servicePrincipal') {
                $excluded[[string]$member['id']] = 'Directory sync account'
            }
        }
    }
    catch {
        if ("$_" -notmatch '\b404\b|Request_ResourceNotFound|ResourceNotFound|NotFound') {
            Write-Warning "Could not read directory sync accounts: $($_.Exception.Message)"
        }
    }

    $excluded
}

# Verify Graph connection
if (-not (Assert-GraphConnection)) { return }

# Ensure required Graph submodule is loaded (PS 7.x does not auto-import)
Import-Module -Name Microsoft.Graph.Reports -ErrorAction Stop

# Retrieve MFA registration details
try {
    Write-Verbose "Retrieving authentication method registration details..."
    $registrationDetails = Get-MgReportAuthenticationMethodUserRegistrationDetail -All -ErrorAction Stop
}
catch {
    Write-Warning "Could not retrieve MFA registration details (requires Microsoft Entra ID P1/P2): $($_.Exception.Message)"
    return
}

$allDetails = @($registrationDetails)
Write-Verbose "Processing MFA details for $($allDetails.Count) users..."

if ($allDetails.Count -eq 0) {
    Write-Verbose "No MFA registration details found"
    return
}

$scopeExclusions = Get-MfaScopeExclusion

$report = foreach ($detail in $allDetails) {
    $methodsRegistered = if ($detail.MethodsRegistered) {
        ($detail.MethodsRegistered | Sort-Object) -join '; '
    }
    else {
        ''
    }

    $scopeReason = $scopeExclusions[[string]$detail.Id]
    if (-not $scopeReason) { $scopeReason = Get-NonPersonAccountReason -UserPrincipalName ([string]$detail.UserPrincipalName) }

    [PSCustomObject]@{
        UserPrincipalName     = $detail.UserPrincipalName
        UserDisplayName       = $detail.UserDisplayName
        IsMfaRegistered       = $detail.IsMfaRegistered
        IsMfaCapable          = $detail.IsMfaCapable
        IsPasswordlessCapable = $detail.IsPasswordlessCapable
        IsSsprRegistered      = $detail.IsSsprRegistered
        IsSsprCapable         = $detail.IsSsprCapable
        MethodsRegistered     = $methodsRegistered
        DefaultMfaMethod      = $detail.DefaultMfaMethod
        MfaStrength           = (Get-MfaMethodStrength -Methods @($detail.MethodsRegistered))
        IsAdmin               = $detail.IsAdmin
        MfaScope              = if ($scopeReason) { 'Excluded' } else { 'Included' }
        MfaScopeReason        = if ($scopeReason) { $scopeReason } else { '' }
    }
}

$report = @($report) | Sort-Object -Property UserPrincipalName

$excludedCount = @($report | Where-Object { $_.MfaScope -eq 'Excluded' }).Count
Write-Verbose "Found $($report.Count) user MFA registration records ($excludedCount excluded from MFA scope)"

if ($OutputPath) {
    $report | Export-Csv -Path $OutputPath -Encoding UTF8
    Write-Output "Exported MFA report ($($report.Count) users) to $OutputPath"
}
else {
    Write-Output $report
}
