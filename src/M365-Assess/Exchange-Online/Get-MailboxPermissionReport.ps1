<#
.SYNOPSIS
    Audits mailbox permissions across Exchange Online.
.DESCRIPTION
    Retrieves Full Access, Send As, and Send on Behalf permissions for Exchange
    Online user, shared, room and equipment mailboxes. MailboxType tells them apart, because
    a shared mailbox is meant to be opened by others (#1488). Essential for security reviews, onboarding/offboarding audits,
    and compliance reporting. Excludes system accounts (NT AUTHORITY and well-known SIDs).
    A domain SID in the results is a deleted account whose access was never removed.
    Tenant-wide Send As collection uses one bulk EXO query. Mailboxes absent from
    that response, ambiguous matches, or a failed bulk query use individual reads.
    Full Access still requires an individual mailbox query.

    Requires ExchangeOnlineManagement module and an active EXO connection.
.PARAMETER Identity
    One or more mailbox identities (UPN or alias) to audit. If not specified,
    all user, shared, room and equipment mailboxes are audited.
.PARAMETER PermissionType
    Which permission types to include: FullAccess, SendAs, SendOnBehalf, or All.
    Defaults to All.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned
    to the pipeline.
.EXAMPLE
    PS> . .\Common\Connect-Service.ps1
    PS> Connect-Service -Service ExchangeOnline
    PS> .\Exchange-Online\Get-MailboxPermissionReport.ps1

    Audits all permission types on all mailboxes.
.EXAMPLE
    PS> .\Exchange-Online\Get-MailboxPermissionReport.ps1 -Identity 'jsmith@contoso.com' -PermissionType FullAccess

    Checks only Full Access permissions on a specific mailbox.
.EXAMPLE
    PS> .\Exchange-Online\Get-MailboxPermissionReport.ps1 -OutputPath '.\mailbox-permissions.csv'

    Exports a full mailbox permission audit to CSV.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [string[]]$Identity,

    [Parameter()]
    [ValidateSet('All', 'FullAccess', 'SendAs', 'SendOnBehalf')]
    [string]$PermissionType = 'All',

    [Parameter()]
    [string]$OutputPath
)

$ErrorActionPreference = 'Stop'

# Verify EXO connection
try {
    $null = Get-OrganizationConfig -ErrorAction Stop
}
catch {
    Write-Error "Not connected to Exchange Online. Run Connect-Service -Service ExchangeOnline first."
    return
}

# Get target mailboxes
if ($Identity) {
    $mailboxes = foreach ($id in $Identity) {
        try {
            Get-EXOMailbox -Identity $id -Properties DisplayName, PrimarySmtpAddress, GrantSendOnBehalfTo -ErrorAction Stop
        }
        catch {
            Write-Warning "Mailbox not found: $id"
        }
    }
}
else {
    Write-Verbose "Retrieving all mailboxes..."
    $mailboxes = Get-EXOMailbox -ResultSize Unlimited -RecipientTypeDetails UserMailbox, SharedMailbox, RoomMailbox, EquipmentMailbox -Properties DisplayName, PrimarySmtpAddress, GrantSendOnBehalfTo -ErrorAction Stop
}

$mailboxes = @($mailboxes)
Write-Verbose "Processing $($mailboxes.Count) mailboxes..."

$results = [System.Collections.Generic.List[PSCustomObject]]::new()
$counter = 0

# Well-known SIDs such as S-1-5-10 are built-in identities. A domain SID (S-1-5-21-...)
# in a direct grant is an account that was deleted while its access stayed, so it is kept.
$wellKnownSid = '^S-1-5-(?!21-)'

# Use the REST-backed standard cmdlet to preserve the existing Trustee values.
# Get-EXORecipientPermission can return different trustee identifiers.
# EXO supports tenant-wide RecipientPermission queries, but MailboxPermission
# still requires Identity. Index once to avoid scanning every row per mailbox.
# Keep system/self rows in the index: their presence proves that the mailbox was
# represented even when it has no reportable delegates. Missing coverage falls
# back to a targeted query rather than being treated as an empty permission set.
$sendAsByIdentity = $null
if (-not $Identity -and $mailboxes.Count -gt 1 -and $PermissionType -in 'All', 'SendAs') {
    try {
        $bulkPermissions = @(Get-RecipientPermission -ResultSize Unlimited -ErrorAction Stop)
        $sendAsByIdentity = @{}
        foreach ($permission in $bulkPermissions) {
            $key = [string]$permission.Identity
            if ([string]::IsNullOrWhiteSpace($key)) { throw 'Bulk Send As response contains an unidentified recipient.' }
            if (-not $sendAsByIdentity.ContainsKey($key)) {
                $sendAsByIdentity[$key] = [System.Collections.Generic.List[object]]::new()
            }
            $sendAsByIdentity[$key].Add($permission)
        }
    }
    catch {
        $sendAsByIdentity = $null
        Write-Warning "Bulk SendAs collection unavailable; using individual mailbox queries: $_"
    }
}

foreach ($mbx in $mailboxes) {
    $counter++
    Write-Verbose "[$counter/$($mailboxes.Count)] $($mbx.PrimarySmtpAddress)"

    # Full Access permissions
    if ($PermissionType -in 'All', 'FullAccess') {
        try {
            $fullAccessPerms = Get-MailboxPermission -Identity $mbx.PrimarySmtpAddress -ResultSize Unlimited -ErrorAction Stop |
                Where-Object {
                    $_.User -notlike 'NT AUTHORITY\*' -and
                    $_.User -notmatch $wellKnownSid -and
                    -not $_.Deny -and
                    $_.IsInherited -eq $false -and
                    $_.AccessRights -contains 'FullAccess'
                }

            foreach ($perm in $fullAccessPerms) {
                $results.Add([PSCustomObject]@{
                    Mailbox        = $mbx.DisplayName
                    MailboxAddress = $mbx.PrimarySmtpAddress
                    MailboxType    = $mbx.RecipientTypeDetails
                    PermissionType = 'FullAccess'
                    GrantedTo      = $perm.User
                    Inherited      = $perm.IsInherited
                })
            }
        }
        catch {
            Write-Warning "Failed to get FullAccess permissions for $($mbx.PrimarySmtpAddress): $_"
        }
    }

    # Send As permissions
    if ($PermissionType -in 'All', 'SendAs') {
        try {
            $matchingKeys = @()
            if ($null -ne $sendAsByIdentity) {
                # Use unique recipient identifiers, never display names or aliases.
                $matchingKeys = @(@($mbx.Identity, $mbx.ExternalDirectoryObjectId, $mbx.Guid,
                    $mbx.DistinguishedName, $mbx.PrimarySmtpAddress, $mbx.UserPrincipalName) |
                    ForEach-Object { [string]$_ } | Where-Object {
                        -not [string]::IsNullOrWhiteSpace($_) -and $sendAsByIdentity.ContainsKey($_)
                    } | Sort-Object -Unique)
            }
            $recipientPerms = if ($matchingKeys.Count -eq 1) {
                $sendAsByIdentity[$matchingKeys[0]]
            }
            else {
                Get-RecipientPermission -Identity $mbx.PrimarySmtpAddress -ResultSize Unlimited -ErrorAction Stop
            }
            $sendAsPerms = $recipientPerms |
                Where-Object {
                    $_.Trustee -notlike 'NT AUTHORITY\*' -and
                    $_.Trustee -notmatch $wellKnownSid -and
                    $_.IsInherited -ne $true
                }

            foreach ($perm in $sendAsPerms) {
                $results.Add([PSCustomObject]@{
                    Mailbox        = $mbx.DisplayName
                    MailboxAddress = $mbx.PrimarySmtpAddress
                    MailboxType    = $mbx.RecipientTypeDetails
                    PermissionType = 'SendAs'
                    GrantedTo      = $perm.Trustee
                    Inherited      = $false
                })
            }
        }
        catch {
            Write-Warning "Failed to get SendAs permissions for $($mbx.PrimarySmtpAddress): $_"
        }
    }

    # Send on Behalf permissions
    if ($PermissionType -in 'All', 'SendOnBehalf') {
        if ($mbx.GrantSendOnBehalfTo.Count -gt 0) {
            foreach ($delegate in $mbx.GrantSendOnBehalfTo) {
                $results.Add([PSCustomObject]@{
                    Mailbox        = $mbx.DisplayName
                    MailboxAddress = $mbx.PrimarySmtpAddress
                    MailboxType    = $mbx.RecipientTypeDetails
                    PermissionType = 'SendOnBehalf'
                    GrantedTo      = $delegate
                    Inherited      = $false
                })
            }
        }
    }
}

Write-Verbose "Found $($results.Count) permission entries across $($mailboxes.Count) mailboxes"

if ($OutputPath) {
    $results | Export-Csv -Path $OutputPath -Encoding UTF8
    Write-Output "Exported $($results.Count) permission entries to $OutputPath"
}
else {
    Write-Output $results
}
