# -------------------------------------------------------------------
# Which accounts are left out of MFA coverage. Shared by the MFA report and ENTRA-MFA-001,
# so both count the same people (#1444).
# -------------------------------------------------------------------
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
