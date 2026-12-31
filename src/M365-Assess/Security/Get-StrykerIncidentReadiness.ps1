<#
.SYNOPSIS
    Collects Stryker Incident Readiness checks for the M365 Security Assessment.
.DESCRIPTION
    Evaluates 9 security controls inspired by the Stryker Corporation cyberattack
    (March 2026). These checks cover attack vectors not assessed by other M365 Assess
    collectors: stale admin detection, on-prem synced admins, CA policy exclusion
    analysis, privileged group assignments, overprivileged apps, multi-admin approval,
    RBAC scope tags, break-glass account detection, and device wipe audit.

    Requires: Directory.Read.All, AuditLog.Read.All, Policy.Read.All,
    DeviceManagementConfiguration.Read.All, DeviceManagementRBAC.Read.All,
    RoleManagement.Read.Directory
.PARAMETER OutputPath
    Path to export the CSV results file.
.NOTES
    Author:  Daren9m
    Ported from: StrykerScan (https://github.com/Galvnyz/StrykerScan)
#>

[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath
)

# Continue on errors: individual checks query different Graph endpoints and some
# may fail due to missing licenses or permissions without invalidating the rest.
$ErrorActionPreference = 'Continue'

# ── Verify Graph connection ──────────────────────────────────────────
if (-not (Assert-GraphConnection)) { return }

Import-Module -Name Microsoft.Graph.Identity.DirectoryManagement -ErrorAction SilentlyContinue
Import-Module -Name Microsoft.Graph.Identity.SignIns -ErrorAction SilentlyContinue

# Pagination/retry wrapper (#952) — dot-sourced so standalone and test-harness
# runs resolve it without the module loader.
. (Join-Path -Path $PSScriptRoot -ChildPath '..\Common\Invoke-SafeGraphRequest.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath '..\Common\SecurityConfigHelper.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath '..\Common\EmergencyAccess.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath '..\Common\PartnerAccess.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath '..\Entra\EntraHelpers.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath '..\Common\CaPolicyOverlap.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath '..\Common\CaPolicyAudience.ps1')

# ── Output collection ────────────────────────────────────────────────
$ctx = Initialize-SecurityConfig
$settings = $ctx.Settings

# ── Shared: privileged role template IDs ─────────────────────────────
$coreRoleTemplateIds = @(
    '62e90394-69f5-4237-9190-012177145e10'  # Global Administrator
    '3a2c62db-5318-420d-8d74-23affee5d9d5'  # Intune Administrator
    '194ae4cb-b126-40b2-bd5b-6091b380977d'  # Security Administrator
)
$extendedRoleTemplateIds = $coreRoleTemplateIds + @(
    'f2ef992c-3afb-46b9-b7cf-a126ee74c451'  # Global Reader
)
$groupCheckRoleTemplateIds = $extendedRoleTemplateIds + @(
    '29232cdf-9323-42fd-ade2-1d097af3e4de'  # Exchange Administrator
    'fe930be7-5e62-47db-91af-98c3a49a38b1'  # User Administrator
)

# ── Helper: get unique admin map for a set of role template IDs ──────
# Covers people who hold the role directly or through a role-assignable group,
# as ENTRA-CLOUDADMIN-001 does (#1311). A role that is not activated returns
# nothing and is genuinely empty. A role or member lookup that fails is
# different: the admin set is incomplete, so a clean result built on it cannot
# be a Pass (#1048). Failures are recorded in $script:AdminMapErrors, reset on
# every call. $script:AdminRoles records which of the roles each person holds.
$script:AdminMapErrors = [System.Collections.Generic.List[string]]::new()
$script:RoleMembers = @{}
$script:AdminRoles = @{}
# Partner groups that hold one of the roles. Their members are in another tenant, so
# no check here can read them. Reset on every call, like the errors (#1405).
$script:AdminPartnerGroups = [System.Collections.Generic.HashSet[string]]::new()
$script:PartnerRoleGroups = @{}
try { $script:PartnerRoleGroups = Get-PartnerRoleGroup }
catch { Write-Verbose "Could not read partner groups from the role assignments: $_" }
function Get-RoleMemberUser {
    param([string]$RoleTemplateId)
    if ($script:RoleMembers.ContainsKey($RoleTemplateId)) { return $script:RoleMembers[$RoleTemplateId] }
    $result = [PSCustomObject]@{ Users = @(); Errors = @(); PartnerGroups = [System.Collections.Generic.List[string]]::new() }
    foreach ($group in @($script:PartnerRoleGroups[$RoleTemplateId])) { if ($group) { $result.PartnerGroups.Add([string]$group['id']) } }
    $people = [System.Collections.Generic.List[object]]::new()
    try {
        $role = Get-MgDirectoryRole -Filter "roleTemplateId eq '$RoleTemplateId'" -ErrorAction Stop
        if ($role) {
            foreach ($member in @(Get-MgDirectoryRoleMemberAsUser -DirectoryRoleId $role.Id -All -ErrorAction Stop)) {
                if ($member) { $people.Add($member) }
            }
            $groups = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri "/v1.0/directoryRoles/$($role.Id)/members/microsoft.graph.group?`$select=id" -ErrorAction Stop
            foreach ($group in @($groups.value)) {
                if (-not $group -or -not $group.id -or $group.id -in $result.PartnerGroups) { continue }
                try {
                    $groupUsers = Invoke-SafeGraphRequest -ExpectCollection -NotFoundOk -Method GET -Uri "/v1.0/groups/$($group.id)/transitiveMembers/microsoft.graph.user?`$select=id,displayName,userPrincipalName" -ErrorAction Stop
                }
                catch {
                    # A partner's group lives in the partner's tenant and returns
                    # 404 here. ENTRA-GDAP-001 reports partner access.
                    if ("$_" -match '\b404\b|ResourceNotFound|\bNot ?Found\b') { $result.PartnerGroups.Add([string]$group.id); continue }
                    throw
                }
                foreach ($user in @($groupUsers.value)) {
                    if ($user) { $people.Add([PSCustomObject]@{ Id = $user.id; DisplayName = $user.displayName; UserPrincipalName = $user.userPrincipalName }) }
                }
            }
        }
    }
    catch {
        $result.Errors = @("role $RoleTemplateId`: $((("$_" -split "`r?`n")[0]).Trim())")
    }
    $result.Users = $people.ToArray()
    $script:RoleMembers[$RoleTemplateId] = $result
    return $result
}
function Get-AdminMap {
    param([string[]]$RoleTemplateIds)
    $script:AdminMapErrors = [System.Collections.Generic.List[string]]::new()
    $script:AdminPartnerGroups.Clear()
    $map = @{}
    foreach ($roleTemplateId in $RoleTemplateIds) {
        $result = Get-RoleMemberUser -RoleTemplateId $roleTemplateId
        foreach ($problem in $result.Errors) { $script:AdminMapErrors.Add($problem) }
        foreach ($groupId in $result.PartnerGroups) { [void]$script:AdminPartnerGroups.Add($groupId) }
        foreach ($member in $result.Users) {
            if (-not $member.Id) { continue }
            if (-not $map.ContainsKey($member.Id)) { $map[$member.Id] = $member }
            if (-not $script:AdminRoles.ContainsKey($member.Id)) { $script:AdminRoles[$member.Id] = @() }
            if ($roleTemplateId -notin $script:AdminRoles[$member.Id]) { $script:AdminRoles[$member.Id] += $roleTemplateId }
        }
    }
    return $map
}

# ── Helper: account properties the role member list leaves out ───────
$script:AccountDetail = @{}
function Get-AccountDetail {
    param([string[]]$UserId)
    $missing = @($UserId | Where-Object { $_ -and -not $script:AccountDetail.ContainsKey($_) })
    if ($missing.Count -gt 0) {
        $read = Get-DirectoryUserDetail -UserId $missing
        foreach ($id in $read.Keys) { $script:AccountDetail[$id] = $read[$id] }
    }
    return $script:AccountDetail
}

# ── Helper: Conditional Access policies, read once ───────────────────
# Read as raw Graph JSON: older SDK versions drop conditions they do not know
# (authentication flows), which would make a narrow policy look tenant-wide.
$script:CaPolicies = $null
function Get-CaPolicyList {
    if ($null -eq $script:CaPolicies) {
        $response = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/identity/conditionalAccess/policies' -ErrorAction Stop
        $script:CaPolicies = @($response.value | Where-Object { $_ })
    }
    return $script:CaPolicies
}

# Text for a result that could not be verified because some data was unreadable.
function Get-UnverifiedValue {
    param([string]$What, [string[]]$Errors)
    $first = @($Errors)[0]
    "Not evaluated: could not read $What ($(@($Errors).Count) error(s); first: $first)"
}

# =====================================================================
# CHECK 1: ENTRA-STALEADMIN-001 — Stale Admin Accounts (>90 days)
# =====================================================================
try {
    $staleThresholdDays = 90
    $cutoffDate = (Get-Date).AddDays(-$staleThresholdDays)
    $adminMap = Get-AdminMap -RoleTemplateIds $extendedRoleTemplateIds
    $roleErrors = @($script:AdminMapErrors)
    $adminsChecked = $adminMap.Count

    if ($adminsChecked -eq 0 -and $roleErrors.Count -gt 0) {
        Add-Setting -Category 'Stale Admin Detection' -Setting 'Admin accounts inactive >90 days' `
            -CurrentValue (Get-UnverifiedValue -What 'admin role members' -Errors $roleErrors) `
            -RecommendedValue 'All admins active within 90 days' `
            -Status 'Unknown' -CheckId 'ENTRA-STALEADMIN-001' `
            -Remediation 'Ensure Directory.Read.All permission is granted, then run the check again.'
    }
    elseif ($adminsChecked -eq 0) {
        Add-Setting -Category 'Stale Admin Detection' -Setting 'Admin accounts inactive >90 days' `
            -CurrentValue 'Unable to enumerate admin accounts' `
            -RecommendedValue 'All admins active within 90 days' `
            -Status 'Unknown' -CheckId 'ENTRA-STALEADMIN-001' `
            -Remediation 'Ensure Directory.Read.All permission is granted.'
    }
    else {
        # Batch-fetch sign-in activity
        $adminIds = @($adminMap.Keys)
        $chunkSize = 15
        $signInData = @{}
        $signInFailed = @{}
        $signInErrors = [System.Collections.Generic.List[string]]::new()

        for ($i = 0; $i -lt $adminIds.Count; $i += $chunkSize) {
            $chunk = $adminIds[$i..[math]::Min($i + $chunkSize - 1, $adminIds.Count - 1)]
            $idFilter = ($chunk | ForEach-Object { "'$_'" }) -join ','
            try {
                $uri = "/v1.0/users?`$filter=id in ($idFilter)&`$select=id,displayName,userPrincipalName,signInActivity"
                $response = Invoke-SafeGraphRequest -ExpectCollection -Uri $uri -Method GET -ErrorAction Stop
                foreach ($user in $response.value) {
                    $signInData[$user.id] = $user.signInActivity
                }
            }
            catch {
                # Unread is not "never signed in": keep these admins out of the
                # stale list and out of any Pass (#1048).
                foreach ($uid in $chunk) { $signInData[$uid] = $null; $signInFailed[$uid] = $true }
                $signInErrors.Add(((("$_" -split "`r?`n")[0]).Trim()))
            }
        }

        $allNull = @($signInData.Values | Where-Object { $null -ne $_ }).Count -eq 0
        if ($allNull -and $signInErrors.Count -gt 0) {
            Add-Setting -Category 'Stale Admin Detection' -Setting 'Admin accounts inactive >90 days' `
                -CurrentValue (Get-UnverifiedValue -What "sign-in activity for $adminsChecked admin(s)" -Errors $signInErrors) `
                -RecommendedValue 'All admins active within 90 days' `
                -Status 'Unknown' -CheckId 'ENTRA-STALEADMIN-001' `
                -Remediation 'Grant AuditLog.Read.All permission and reconnect to Microsoft Graph, then run the check again.'
        }
        elseif ($allNull -and $adminsChecked -gt 0) {
            Add-Setting -Category 'Stale Admin Detection' -Setting 'Admin accounts inactive >90 days' `
                -CurrentValue 'Sign-in activity data unavailable (AuditLog.Read.All may not be consented)' `
                -RecommendedValue 'All admins active within 90 days' `
                -Status 'Unknown' -CheckId 'ENTRA-STALEADMIN-001' `
                -Remediation 'Grant AuditLog.Read.All permission and reconnect to Microsoft Graph.'
        }
        else {
            $staleAdmins = @()
            foreach ($adminId in $adminIds) {
                if ($signInFailed.ContainsKey($adminId)) { continue }
                $admin = $adminMap[$adminId]
                $activity = $signInData[$adminId]
                $use = Get-AccountUse -SignInActivity $activity
                $attempts = if ($use.FailedUntil) { ", attempts without success until $($use.FailedUntil.ToString('yyyy-MM-dd'))" } else { '' }

                if (-not $use.LastUse) {
                    if (-not (Test-EmergencyAccessName -Name @([string]$admin.DisplayName))) {
                        $what = if ($use.AttemptsOnly) { 'No successful sign-in since December 2023' } else { 'Never signed in' }
                        $staleAdmins += "$($admin.DisplayName) ($($admin.UserPrincipalName)) - $what$attempts"
                    }
                }
                elseif ($use.LastUse -lt $cutoffDate.ToUniversalTime()) {
                    $daysSince = [math]::Round(([datetime]::UtcNow - $use.LastUse).TotalDays)
                    $staleAdmins += "$($admin.DisplayName) ($($admin.UserPrincipalName)) - Last sign-in: $($use.LastUse.ToString('yyyy-MM-dd')) ($daysSince days ago)$attempts"
                }
            }

            # In a fixed order, so the same accounts give the same value in the next run (#1406).
            $staleAdmins = @($staleAdmins | Sort-Object)
            $unverified = @($roleErrors) + @($signInErrors)
            if ($staleAdmins.Count -eq 0 -and $unverified.Count -gt 0) {
                $what = if ($signInErrors.Count -gt 0) { "sign-in activity for $($signInFailed.Count) of $adminsChecked admin(s)" } else { "members of $($roleErrors.Count) admin role(s)" }
                Add-Setting -Category 'Stale Admin Detection' -Setting 'Admin accounts inactive >90 days' `
                    -CurrentValue (Get-UnverifiedValue -What $what -Errors $unverified) `
                    -RecommendedValue 'All admins active within 90 days' `
                    -Status 'Unknown' -CheckId 'ENTRA-STALEADMIN-001' `
                    -Remediation 'Ensure Directory.Read.All and AuditLog.Read.All permissions are granted, then run the check again.'
            }
            elseif ($staleAdmins.Count -eq 0) {
                Add-Setting -Category 'Stale Admin Detection' -Setting 'Admin accounts inactive >90 days' `
                    -CurrentValue "All $adminsChecked admin(s) active within $staleThresholdDays days$(Get-ExternalRoleGroupNote -Count $script:AdminPartnerGroups.Count -Role 'an admin role')" `
                    -RecommendedValue 'All admins active within 90 days' `
                    -Status 'Pass' -CheckId 'ENTRA-STALEADMIN-001' `
                    -Remediation 'No action needed.'
            }
            else {
                Add-Setting -Category 'Stale Admin Detection' -Setting 'Admin accounts inactive >90 days' `
                    -CurrentValue "$($staleAdmins.Count) stale admin(s): $($staleAdmins -join '; ')" `
                    -RecommendedValue 'All admins active within 90 days' `
                    -Status 'Fail' -CheckId 'ENTRA-STALEADMIN-001' `
                    -Evidence ([PSCustomObject]@{ StaleAdmins = @($staleAdmins); AdminsChecked = $adminsChecked }) `
                    -EvidenceSource '/v1.0/directoryRoles, /v1.0/users (signInActivity)' `
                    -Remediation 'Review each stale account. Remove admin role if no longer needed, or require password reset and MFA re-registration. Enable PIM to auto-expire admin assignments.'
            }
        }
    }
}
catch {
    Add-Setting -Category 'Stale Admin Detection' -Setting 'Admin accounts inactive >90 days' `
        -CurrentValue "Error: $($_.Exception.Message)" `
        -RecommendedValue 'All admins active within 90 days' `
        -Status 'Unknown' -CheckId 'ENTRA-STALEADMIN-001' `
        -Remediation 'Ensure Directory.Read.All and AuditLog.Read.All permissions are granted.'
}

# =====================================================================
# CHECK 2: ENTRA-SYNCADMIN-001 — On-Prem Synced Admin Accounts
# =====================================================================
try {
    $adminMap = Get-AdminMap -RoleTemplateIds $coreRoleTemplateIds
    $roleErrors = @($script:AdminMapErrors)
    $adminsChecked = $adminMap.Count

    if ($adminsChecked -eq 0 -and $roleErrors.Count -gt 0) {
        Add-Setting -Category 'Cloud Admin Isolation' -Setting 'On-prem synced admin accounts' `
            -CurrentValue (Get-UnverifiedValue -What 'admin role members' -Errors $roleErrors) `
            -RecommendedValue 'All admin accounts cloud-only' `
            -Status 'Unknown' -CheckId 'ENTRA-SYNCADMIN-001' `
            -Remediation 'Ensure Directory.Read.All permission is granted, then run the check again.'
    }
    elseif ($adminsChecked -eq 0) {
        Add-Setting -Category 'Cloud Admin Isolation' -Setting 'On-prem synced admin accounts' `
            -CurrentValue 'Unable to enumerate admin accounts' `
            -RecommendedValue 'All admin accounts cloud-only' `
            -Status 'Unknown' -CheckId 'ENTRA-SYNCADMIN-001' `
            -Remediation 'Ensure Directory.Read.All permission is granted.'
    }
    else {
        # The role member list never returns onPremisesSyncEnabled, so an absent
        # value there says nothing. Read it from /users, as ENTRA-CLOUDADMIN-001
        # does (#1311). An account that could not be read blocks a Pass.
        $detail = Get-AccountDetail -UserId @($adminMap.Keys)
        $syncedAdmins = @()
        $unreadAdmins = @()
        foreach ($admin in $adminMap.Values) {
            if (-not $detail.ContainsKey($admin.Id)) { $unreadAdmins += "$($admin.DisplayName) ($($admin.UserPrincipalName))" }
            elseif ($detail[$admin.Id].OnPremisesSyncEnabled) { $syncedAdmins += "$($admin.DisplayName) ($($admin.UserPrincipalName))" }
        }
        $syncedAdmins = @($syncedAdmins | Sort-Object)
        $unreadAdmins = @($unreadAdmins | Sort-Object)
        if ($unreadAdmins.Count -gt 0) {
            $roleErrors += "sync state not readable for $($unreadAdmins.Count) admin(s): $($unreadAdmins -join '; ')"
        }

        if ($syncedAdmins.Count -eq 0 -and $roleErrors.Count -gt 0) {
            Add-Setting -Category 'Cloud Admin Isolation' -Setting 'On-prem synced admin accounts' `
                -CurrentValue (Get-UnverifiedValue -What "admin role members or their sync state" -Errors $roleErrors) `
                -RecommendedValue 'All admin accounts cloud-only' `
                -Status 'Unknown' -CheckId 'ENTRA-SYNCADMIN-001' `
                -Remediation 'Ensure Directory.Read.All permission is granted, then run the check again.'
        }
        elseif ($syncedAdmins.Count -eq 0) {
            Add-Setting -Category 'Cloud Admin Isolation' -Setting 'On-prem synced admin accounts' `
                -CurrentValue "All $adminsChecked admin(s) are cloud-only$(Get-ExternalRoleGroupNote -Count $script:AdminPartnerGroups.Count -Role 'an admin role')" `
                -RecommendedValue 'All admin accounts cloud-only' `
                -Status 'Pass' -CheckId 'ENTRA-SYNCADMIN-001' `
                -EvidenceSource '/v1.0/directoryRoles, /v1.0/users (onPremisesSyncEnabled)' `
                -Remediation 'No action needed.'
        }
        else {
            Add-Setting -Category 'Cloud Admin Isolation' -Setting 'On-prem synced admin accounts' `
                -CurrentValue "$($syncedAdmins.Count) synced admin(s): $($syncedAdmins -join '; ')" `
                -RecommendedValue 'All admin accounts cloud-only' `
                -Status 'Fail' -CheckId 'ENTRA-SYNCADMIN-001' `
                -Evidence ([PSCustomObject]@{ SyncedAdmins = @($syncedAdmins); AdminsChecked = $adminsChecked }) `
                -EvidenceSource '/v1.0/directoryRoles, /v1.0/users (onPremisesSyncEnabled)' `
                -Remediation 'Create dedicated cloud-only admin accounts on the .onmicrosoft.com domain. Remove admin roles from on-prem synced accounts. On-prem compromise leads to cloud admin compromise.'
        }
    }
}
catch {
    Add-Setting -Category 'Cloud Admin Isolation' -Setting 'On-prem synced admin accounts' `
        -CurrentValue "Error: $($_.Exception.Message)" `
        -RecommendedValue 'All admin accounts cloud-only' `
        -Status 'Unknown' -CheckId 'ENTRA-SYNCADMIN-001' `
        -Remediation 'Ensure Directory.Read.All permission is granted.'
}

# =====================================================================
# CHECK 3: CA-EXCLUSION-001 — Privileged Admins Excluded from CA
# =====================================================================
try {
    $enabledPolicies = @(Get-CaPolicyList | Where-Object { $_.state -eq 'enabled' })

    if ($enabledPolicies.Count -eq 0) {
        Add-Setting -Category 'CA Policy Exclusions' -Setting 'Admins excluded from CA policies' `
            -CurrentValue 'No enabled Conditional Access policies found' `
            -RecommendedValue 'No privileged admins excluded from CA policies' `
            -Status 'Warning' -CheckId 'CA-EXCLUSION-001' `
            -Remediation 'Create Conditional Access policies to protect admin access.'
    }
    else {
        $adminMap = Get-AdminMap -RoleTemplateIds $coreRoleTemplateIds
        $roleErrors = @($script:AdminMapErrors)
        if ($adminMap.Count -eq 0 -and $roleErrors.Count -gt 0) {
            Add-Setting -Category 'CA Policy Exclusions' -Setting 'Admins excluded from CA policies' `
                -CurrentValue (Get-UnverifiedValue -What 'admin role members' -Errors $roleErrors) `
                -RecommendedValue 'No privileged admins excluded from CA policies' `
                -Status 'Unknown' -CheckId 'CA-EXCLUSION-001' `
                -Remediation 'Ensure Directory.Read.All permission is granted, then run the check again.'
        }
        elseif ($adminMap.Count -eq 0) {
            Add-Setting -Category 'CA Policy Exclusions' -Setting 'Admins excluded from CA policies' `
                -CurrentValue 'Unable to enumerate admin accounts' `
                -RecommendedValue 'No privileged admins excluded from CA policies' `
                -Status 'Unknown' -CheckId 'CA-EXCLUSION-001' `
                -Remediation 'Ensure Directory.Read.All permission is granted.'
        }
        else {
            # Admins left out of each policy by name, through a group (nested
            # members included) or through a role they hold (#1438).
            $excludedBy = @{}
            $audience = [PSCustomObject]@{ Groups = @{} }
            foreach ($policy in $enabledPolicies) {
                $policyExclusions = @{}
                foreach ($id in @($policy.conditions.users.excludeUsers | Where-Object { $_ })) {
                    if ($adminMap.ContainsKey([string]$id)) { $policyExclusions[[string]$id] = '' }
                }
                foreach ($groupId in @($policy.conditions.users.excludeGroups | Where-Object { $_ })) {
                    try { $groupMembers = @(Get-CaGroupMemberId -GroupId ([string]$groupId) -Directory $audience) }
                    catch {
                        Register-EvidenceGap -Source "members of an excluded group in '$($policy.displayName)'" -Reason "$_" -CheckId 'CA-EXCLUSION-001' -Status 'Pass' -EvidenceSource '/v1.0/groups/{id}/transitiveMembers' -PermissionRequired 'Directory.Read.All'
                        continue
                    }
                    foreach ($id in $groupMembers) {
                        if ($adminMap.ContainsKey($id) -and -not $policyExclusions.ContainsKey($id)) { $policyExclusions[$id] = ' through a group' }
                    }
                }
                foreach ($roleTemplateId in @($policy.conditions.users.excludeRoles | Where-Object { $_ })) {
                    $holders = Get-RoleMemberUser -RoleTemplateId ([string]$roleTemplateId)
                    if ($holders.Errors) {
                        Register-EvidenceGap -Source "holders of an excluded role in '$($policy.displayName)'" -Reason "$(@($holders.Errors)[0])" -CheckId 'CA-EXCLUSION-001' -Status 'Pass' -EvidenceSource '/v1.0/directoryRoles/{id}/members' -PermissionRequired 'Directory.Read.All'
                    }
                    foreach ($holder in $holders.Users) {
                        $id = [string]$holder.Id
                        if ($id -and $adminMap.ContainsKey($id) -and -not $policyExclusions.ContainsKey($id)) { $policyExclusions[$id] = ' through a role' }
                    }
                }
                $excludedBy[[string]$policy.id] = $policyExclusions
            }
            $excludedAdminIds = @($excludedBy.Values | ForEach-Object { $_.Keys } | Sort-Object -Unique)
            $excludedAdmins = @($excludedAdminIds | ForEach-Object { $adminMap[$_] } | Sort-Object -Property UserPrincipalName)
            $emergencyIds = @()
            if ($excludedAdmins.Count -gt 0) {
                $detail = Get-AccountDetail -UserId $excludedAdminIds
                $emergencyIds = @(Get-EmergencyAccessAccount -Account $excludedAdmins -Policy $enabledPolicies -Detail $detail -ExcludedFrom $excludedBy | ForEach-Object { $_.Id })
            }

            # An exclusion is a gap only when no other enabled policy applies the
            # same or a stricter control to that admin (#1315).
            $uniqueExclusions = @()
            $coveredExclusions = @()
            foreach ($admin in $excludedAdmins) {
                if ($admin.Id -in $emergencyIds) { continue }
                $adminName = "$($admin.DisplayName) ($($admin.UserPrincipalName))"
                $adminGroups = $null
                try {
                    $groupResponse = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri "/v1.0/users/$($admin.Id)/transitiveMemberOf/microsoft.graph.group?`$select=id&`$top=999" -ErrorAction Stop -WarningAction SilentlyContinue
                    $adminGroups = @($groupResponse.value | ForEach-Object { [string]$_.id } | Where-Object { $_ })
                }
                catch { Write-Verbose "Could not read group membership of $adminName`: $_" }
                foreach ($policy in $enabledPolicies) {
                    $how = $excludedBy[[string]$policy.id][[string]$admin.Id]
                    if ($null -eq $how) { continue }
                    $coverParams = @{
                        Policy         = $policy
                        AllPolicies    = @($enabledPolicies | Where-Object { -not $excludedBy[[string]$_.id].ContainsKey([string]$admin.Id) })
                        UserId         = $admin.Id
                        RoleTemplateId = @($script:AdminRoles[$admin.Id])
                        GroupId        = $adminGroups
                    }
                    $cover = Find-CaCoveringPolicy @coverParams
                    if ($cover) { $coveredExclusions += "$adminName excluded from '$($policy.displayName)'$how, covered by '$($cover.displayName)'" }
                    else { $uniqueExclusions += "$adminName excluded from '$($policy.displayName)'$how" }
                }
            }
            $uniqueExclusions = @($uniqueExclusions | Select-Object -Unique)
            $coveredExclusions = @($coveredExclusions | Select-Object -Unique)
            $coveredNote = if ($coveredExclusions.Count -gt 0) { "$($coveredExclusions.Count) exclusion(s) leave no gap: $($coveredExclusions -join '; ')" } else { '' }
            $exclusionEvidence = [PSCustomObject]@{ Gaps = $uniqueExclusions; Covered = $coveredExclusions }

            if ($uniqueExclusions.Count -eq 0 -and $roleErrors.Count -gt 0) {
                Add-Setting -Category 'CA Policy Exclusions' -Setting 'Admins excluded from CA policies' `
                    -CurrentValue (Get-UnverifiedValue -What "members of $($roleErrors.Count) admin role(s)" -Errors $roleErrors) `
                    -RecommendedValue 'No privileged admins excluded from CA policies' `
                    -Status 'Unknown' -CheckId 'CA-EXCLUSION-001' `
                    -Remediation 'Ensure Directory.Read.All permission is granted, then run the check again.'
            }
            elseif ($uniqueExclusions.Count -eq 0) {
                Add-Setting -Category 'CA Policy Exclusions' -Setting 'Admins excluded from CA policies' `
                    -CurrentValue $(if ($coveredNote) { "No gap from excluded admins. $coveredNote" } else { 'No privileged admins excluded (break-glass accounts filtered)' }) `
                    -RecommendedValue 'No privileged admins excluded from CA policies' `
                    -Status 'Pass' -CheckId 'CA-EXCLUSION-001' -Evidence $exclusionEvidence `
                    -Remediation 'No action needed. Continue to review CA exclusions periodically.'
            }
            else {
                Add-Setting -Category 'CA Policy Exclusions' -Setting 'Admins excluded from CA policies' `
                    -CurrentValue "$($uniqueExclusions.Count) exclusion(s): $($uniqueExclusions -join '; ')$(if ($coveredNote) { ". $coveredNote" })" `
                    -RecommendedValue 'No privileged admins excluded from CA policies' `
                    -Status 'Fail' -CheckId 'CA-EXCLUSION-001' -Evidence $exclusionEvidence `
                    -Remediation 'Remove admin accounts from CA policy exclusion lists. Only break-glass emergency access accounts should be excluded. Use Entra ID Access Reviews to audit CA exclusions regularly.'
            }
        }
    }
}
catch {
    Add-Setting -Category 'CA Policy Exclusions' -Setting 'Admins excluded from CA policies' `
        -CurrentValue "Error: $($_.Exception.Message)" `
        -RecommendedValue 'No privileged admins excluded from CA policies' `
        -Status 'Unknown' -CheckId 'CA-EXCLUSION-001' `
        -Remediation 'Ensure Policy.Read.All and Directory.Read.All permissions are granted.'
}

# =====================================================================
# CHECK 4: ENTRA-ROLEGROUP-001 — Unprotected Privileged Group Assignments
# =====================================================================
try {
    $unprotectedGroups = @()
    $groupsChecked = 0
    # A partner's group is managed in the partner's tenant, so its protection can't be read here (#1405).
    $partnerGroupIds = @($groupCheckRoleTemplateIds | ForEach-Object { $script:PartnerRoleGroups[$_] } | Where-Object { $_ } | ForEach-Object { [string]$_['id'] } | Sort-Object -Unique)
    $partnerGroupNote = Get-ExternalRoleGroupNote -Count $partnerGroupIds.Count -Role 'a privileged role'
    $roleGroupErrors = [System.Collections.Generic.List[string]]::new()

    foreach ($roleTemplateId in $groupCheckRoleTemplateIds) {
        # A failed lookup is not "no groups": record it so the clean result
        # below cannot be a Pass (#1048).
        try {
            $role = Get-MgDirectoryRole -Filter "roleTemplateId eq '$roleTemplateId'" -ErrorAction Stop
            if (-not $role) { continue }
            $members = Invoke-SafeGraphRequest -ExpectCollection -Uri "/v1.0/directoryRoles/$($role.Id)/members" -Method GET -ErrorAction Stop
        }
        catch {
            $roleGroupErrors.Add("role $roleTemplateId`: $((("$_" -split "`r?`n")[0]).Trim())")
            continue
        }
        if (-not $members -or -not $members.value) { continue }

        foreach ($member in $members.value) {
            if ($member.'@odata.type' -ne '#microsoft.graph.group' -or $member.id -in $partnerGroupIds) { continue }
            $groupsChecked++

            if ($member.isAssignableToRole -ne $true) {
                $memberCount = 'unknown'
                try {
                    $countUri = "/v1.0/groups/$($member.id)/members/`$count"
                    $countResponse = Invoke-SafeGraphRequest -Uri $countUri -Method GET -Headers @{ 'ConsistencyLevel' = 'eventual' } -ErrorAction Stop
                    $memberCount = $countResponse
                }
                catch { Write-Verbose "Could not get member count for group $($member.displayName)" }
                $unprotectedGroups += "$($member.displayName) — Role: $($role.DisplayName), Members: $memberCount"
            }
        }
    }

    if ($unprotectedGroups.Count -eq 0 -and $roleGroupErrors.Count -gt 0) {
        Add-Setting -Category 'Privileged Group Protection' -Setting 'Groups in privileged role assignments' `
            -CurrentValue (Get-UnverifiedValue -What "members of $($roleGroupErrors.Count) privileged role(s)" -Errors $roleGroupErrors) `
            -RecommendedValue 'All role-assigned groups have isAssignableToRole enabled' `
            -Status 'Unknown' -CheckId 'ENTRA-ROLEGROUP-001' `
            -Remediation 'Ensure Directory.Read.All permission is granted, then run the check again.'
    }
    elseif ($groupsChecked -eq 0) {
        Add-Setting -Category 'Privileged Group Protection' -Setting 'Groups in privileged role assignments' `
            -CurrentValue "No groups of this tenant are assigned to privileged roles$partnerGroupNote" `
            -RecommendedValue 'All role-assigned groups have isAssignableToRole enabled' `
            -Status 'Pass' -CheckId 'ENTRA-ROLEGROUP-001' `
            -Remediation 'No action needed.'
    }
    elseif ($unprotectedGroups.Count -eq 0) {
        Add-Setting -Category 'Privileged Group Protection' -Setting 'Groups in privileged role assignments' `
            -CurrentValue "All $groupsChecked group(s) have isAssignableToRole enabled$partnerGroupNote" `
            -RecommendedValue 'All role-assigned groups have isAssignableToRole enabled' `
            -Status 'Pass' -CheckId 'ENTRA-ROLEGROUP-001' `
            -Remediation 'No action needed.'
    }
    else {
        Add-Setting -Category 'Privileged Group Protection' -Setting 'Groups in privileged role assignments' `
            -CurrentValue "$($unprotectedGroups.Count) unprotected group(s): $($unprotectedGroups -join '; ')" `
            -RecommendedValue 'All role-assigned groups have isAssignableToRole enabled' `
            -Status 'Fail' -CheckId 'ENTRA-ROLEGROUP-001' `
            -Remediation 'Recreate each group with isAssignableToRole = true (cannot be changed post-creation). Copy membership, reassign the role, then delete the old group. Role-assignable groups restrict membership management to Global Admins and Privileged Role Admins.'
    }
}
catch {
    Add-Setting -Category 'Privileged Group Protection' -Setting 'Groups in privileged role assignments' `
        -CurrentValue "Error: $($_.Exception.Message)" `
        -RecommendedValue 'All role-assigned groups have isAssignableToRole enabled' `
        -Status 'Unknown' -CheckId 'ENTRA-ROLEGROUP-001' `
        -Remediation 'Ensure Directory.Read.All permission is granted.'
}

# =====================================================================
# CHECK 5: ENTRA-APPS-002 — Overprivileged App Registrations
# =====================================================================
try {
    $dangerousPermissions = @{
        'DeviceManagementConfiguration.ReadWrite.All'              = 'Modify Intune device config'
        'DeviceManagementManagedDevices.ReadWrite.All'             = 'Wipe/retire/manage all devices'
        'DeviceManagementManagedDevices.PrivilegedOperations.All'  = 'Privileged device operations'
        'DeviceManagementRBAC.ReadWrite.All'                       = 'Modify Intune RBAC roles'
        'DeviceManagementApps.ReadWrite.All'                       = 'Deploy/modify apps on devices'
        'DeviceManagementServiceConfig.ReadWrite.All'              = 'Modify Intune service config'
        'RoleManagement.ReadWrite.Directory'                       = 'Modify Entra ID role assignments'
        'AppRoleAssignment.ReadWrite.All'                          = 'Grant itself additional permissions'
        'Directory.ReadWrite.All'                                  = 'Modify all directory objects'
    }
    $graphAppId = '00000003-0000-0000-c000-000000000000'

    $uri = "/v1.0/applications?`$select=id,appId,displayName,requiredResourceAccess&`$top=999"
    $response = Invoke-SafeGraphRequest -ExpectCollection -Uri $uri
    $apps = $response.value

    $graphSp = Get-MgServicePrincipal -Filter "appId eq '$graphAppId'" -ErrorAction Stop
    $graphAppRoles = @{}
    foreach ($role in $graphSp.AppRoles) {
        $graphAppRoles[$role.Id] = $role.Value
    }

    $riskyApps = @()
    foreach ($app in $apps) {
        $graphAccess = $app.requiredResourceAccess | Where-Object { $_.resourceAppId -eq $graphAppId }
        if (-not $graphAccess) { continue }

        $dangerousFound = @()
        foreach ($access in $graphAccess.resourceAccess) {
            if ($access.type -ne 'Role') { continue }
            $permName = $graphAppRoles[$access.id]
            if ($permName -and $dangerousPermissions.ContainsKey($permName)) {
                $dangerousFound += $permName
            }
        }

        if ($dangerousFound.Count -gt 0) {
            $riskyApps += "$($app.displayName) (AppId: $($app.appId)) — $($dangerousFound -join ', ')"
        }
    }

    if ($riskyApps.Count -eq 0) {
        Add-Setting -Category 'Application Permissions' -Setting 'Apps with dangerous Intune write permissions' `
            -CurrentValue "No risky apps found ($(@($apps).Count) evaluated)" `
            -RecommendedValue 'No apps with dangerous device management write permissions' `
            -Status 'Pass' -CheckId 'ENTRA-APPS-002' `
            -Remediation 'No action needed. Continue to review app permissions during app registration reviews.'
    }
    else {
        Add-Setting -Category 'Application Permissions' -Setting 'Apps with dangerous Intune write permissions' `
            -CurrentValue "$($riskyApps.Count) risky app(s): $($riskyApps -join '; ')" `
            -RecommendedValue 'No apps with dangerous device management write permissions' `
            -Status 'Fail' -CheckId 'ENTRA-APPS-002' `
            -Remediation 'Review each app in Entra admin center > Entra ID > App registrations > select the app > API permissions. Remove unnecessary write permissions and replace with read-only equivalents. Use Managed Identities where possible.'
    }
}
catch {
    Add-Setting -Category 'Application Permissions' -Setting 'Apps with dangerous Intune write permissions' `
        -CurrentValue "Error: $($_.Exception.Message)" `
        -RecommendedValue 'No apps with dangerous device management write permissions' `
        -Status 'Unknown' -CheckId 'ENTRA-APPS-002' `
        -Remediation 'Ensure Directory.Read.All permission is granted.'
}

# =====================================================================
# CHECK 6: INTUNE-MAA-001 — Multi-Admin Approval
# =====================================================================
try {
    $uri = "/beta/deviceManagement/operationApprovalPolicies"
    $response = Invoke-SafeGraphRequest -ExpectCollection -Uri $uri -Method GET -ErrorAction Stop
    $policies = $response.value

    if ($policies -and $policies.Count -gt 0) {
        $policyDescriptions = @($policies | ForEach-Object {
            $type = if ($_.policyType) { $_.policyType } else { 'Custom' }
            "$type ($($_.approverGroupIds.Count) approver group(s))"
        })
        Add-Setting -Category 'Multi-Admin Approval' -Setting 'Intune Multi-Admin Approval enabled' `
            -CurrentValue "$($policies.Count) policy(ies) configured: $($policyDescriptions -join '; ')" `
            -RecommendedValue 'Multi-Admin Approval enabled for destructive operations' `
            -Status 'Pass' -CheckId 'INTUNE-MAA-001' `
            -Remediation 'No action needed. Review policies periodically to ensure coverage of critical operations.'
    }
    else {
        Add-Setting -Category 'Multi-Admin Approval' -Setting 'Intune Multi-Admin Approval enabled' `
            -CurrentValue 'No Multi-Admin Approval policies configured' `
            -RecommendedValue 'Multi-Admin Approval enabled for destructive operations' `
            -Status 'Fail' -CheckId 'INTUNE-MAA-001' `
            -Remediation 'Enable Multi-Admin Approval in Intune admin center > Tenant administration > Multi Admin Approval. Create policies for device wipe/retire, script deployment, app deployment, and role assignment changes.'
    }
}
catch {
    $errorMessage = $_.Exception.Message
    if ($errorMessage -match '404|NotFound') {
        Add-Setting -Category 'Multi-Admin Approval' -Setting 'Intune Multi-Admin Approval enabled' `
            -CurrentValue 'Feature not available (requires Intune Plan 2 or Intune Suite)' `
            -RecommendedValue 'Multi-Admin Approval enabled for destructive operations' `
            -Status 'NotLicensed' -CheckId 'INTUNE-MAA-001' `
            -Remediation 'Verify your Intune license includes Multi-Admin Approval (Intune Plan 2 or Intune Suite).'
    }
    else {
        Add-Setting -Category 'Multi-Admin Approval' -Setting 'Intune Multi-Admin Approval enabled' `
            -CurrentValue "Error (Beta API): $errorMessage" `
            -RecommendedValue 'Multi-Admin Approval enabled for destructive operations' `
            -Status 'Unknown' -CheckId 'INTUNE-MAA-001' `
            -Remediation 'Ensure DeviceManagementConfiguration.Read.All permission is granted. This check uses the Microsoft Graph Beta API.'
    }
}

# =====================================================================
# CHECK 7: INTUNE-RBAC-001 — RBAC Role Assignments Without Scope Tags
# =====================================================================
try {
    $defsUri = "/v1.0/deviceManagement/roleDefinitions"
    $defsResponse = Invoke-SafeGraphRequest -ExpectCollection -Uri $defsUri -Method GET -ErrorAction Stop

    $assignments = @()
    foreach ($roleDef in $defsResponse.value) {
        if ($roleDef.isBuiltIn -eq $true -and $roleDef.displayName -eq 'Intune Role Administrator') { continue }
        $assignUri = "/v1.0/deviceManagement/roleDefinitions/$($roleDef.id)/roleAssignments"
        try {
            $assignResponse = Invoke-SafeGraphRequest -ExpectCollection -Uri $assignUri -Method GET -ErrorAction Stop
            foreach ($a in $assignResponse.value) {
                $a['_roleName'] = $roleDef.displayName
                $assignments += $a
            }
        }
        catch {
            Register-EvidenceGap -Source "assignments of the Intune role '$($roleDef.displayName)'" -Reason "$_" -CheckId 'INTUNE-RBAC-001' -Status 'Pass' -EvidenceSource $assignUri -PermissionRequired 'DeviceManagementRBAC.Read.All'
        }
    }

    if (-not $assignments -or $assignments.Count -eq 0) {
        Add-Setting -Category 'RBAC Scope Tags' -Setting 'RBAC role assignments without scope tags' `
            -CurrentValue 'No custom RBAC role assignments found' `
            -RecommendedValue 'All role assignments use scope tags' `
            -Status 'Pass' -CheckId 'INTUNE-RBAC-001' `
            -Remediation 'No action needed.'
    }
    else {
        $broadAssignments = @()
        foreach ($assignment in $assignments) {
            $scopeMembers = $assignment.resourceScopes
            $isBroad = (-not $scopeMembers) -or ($scopeMembers.Count -eq 0) -or ($scopeMembers.Count -eq 1 -and $scopeMembers[0] -eq '0')
            if ($isBroad) {
                $roleName = if ($assignment['_roleName']) { $assignment['_roleName'] } else { 'Unknown' }
                $broadAssignments += "$($assignment.displayName) [Role: $roleName]"
            }
        }

        if ($broadAssignments.Count -eq 0) {
            Add-Setting -Category 'RBAC Scope Tags' -Setting 'RBAC role assignments without scope tags' `
                -CurrentValue "All $($assignments.Count) assignment(s) use scope tags" `
                -RecommendedValue 'All role assignments use scope tags' `
                -Status 'Pass' -CheckId 'INTUNE-RBAC-001' `
                -Remediation 'No action needed.'
        }
        else {
            Add-Setting -Category 'RBAC Scope Tags' -Setting 'RBAC role assignments without scope tags' `
                -CurrentValue "$($broadAssignments.Count) of $($assignments.Count) assignment(s) have full tenant scope: $($broadAssignments -join '; ')" `
                -RecommendedValue 'All role assignments use scope tags' `
                -Status 'Fail' -CheckId 'INTUNE-RBAC-001' `
                -Remediation 'Create scope tags in Intune admin center > Tenant administration > Roles > Scope (Tags). Assign scope tags to device groups, then edit role assignments to restrict to specific tags instead of Default (full tenant).'
        }
    }
}
catch {
    Add-Setting -Category 'RBAC Scope Tags' -Setting 'RBAC role assignments without scope tags' `
        -CurrentValue "Error: $($_.Exception.Message)" `
        -RecommendedValue 'All role assignments use scope tags' `
        -Status 'Unknown' -CheckId 'INTUNE-RBAC-001' `
        -Remediation 'Ensure DeviceManagementRBAC.Read.All permission is granted.'
}

# =====================================================================
# CHECK 8: ENTRA-BREAKGLASS-001 — Break-Glass Emergency Access Account
# =====================================================================
try {
    $globalAdminRoleId = '62e90394-69f5-4237-9190-012177145e10'
    $role = Get-MgDirectoryRole -Filter "roleTemplateId eq '$globalAdminRoleId'" -ErrorAction Stop

    if (-not $role) {
        Add-Setting -Category 'Emergency Access' -Setting 'Break-glass emergency access account' `
            -CurrentValue 'Global Administrator role not activated' `
            -RecommendedValue 'At least 1 break-glass account with Global Admin role' `
            -Status 'Fail' -CheckId 'ENTRA-BREAKGLASS-001' `
            -Remediation 'Create break-glass emergency access accounts with the Global Administrator role.'
    }
    else {
        # Direct holders and members of role-assignable groups, plus everyone who
        # is only eligible for the role (#1243).
        $holders = Get-RoleMemberUser -RoleTemplateId $globalAdminRoleId
        $candidates = [System.Collections.Generic.List[object]]::new()
        foreach ($m in $holders.Users) { $candidates.Add($m) }
        try {
            $eligible = Invoke-MgGraphRequest -Method GET -Uri "/v1.0/roleManagement/directory/roleEligibilitySchedules?`$filter=roleDefinitionId eq '$globalAdminRoleId'&`$expand=principal" -ErrorAction Stop
            foreach ($e in @($eligible['value'])) {
                $principal = $e['principal']
                if ($principal -and "$($principal['@odata.type'])" -eq '#microsoft.graph.user') {
                    $candidates.Add([PSCustomObject]@{ Id = $principal['id']; DisplayName = $principal['displayName']; UserPrincipalName = $principal['userPrincipalName'] })
                }
            }
        }
        catch { Write-Verbose "Could not read Global Administrator eligibilities: $_" }
        $seenCandidateIds = [System.Collections.Generic.HashSet[string]]::new()
        $candidates = @($candidates | Where-Object { $_ -and $seenCandidateIds.Add("$($_.Id)") })

        # A name is enough. Without one, several other signals must agree (#1315):
        # a single Conditional Access exclusion also fits a daily-use or vendor
        # admin, and a wrong guess hides that no emergency account exists.
        $detected = @(Get-EmergencyAccessAccount -Account $candidates)
        if ($detected.Count -eq 0 -and $candidates.Count -gt 0) {
            $emergencyPolicies = @()
            try { $emergencyPolicies = @(Get-CaPolicyList) }
            catch { Write-Verbose "Could not read Conditional Access policies: $_" }
            if ($emergencyPolicies.Count -gt 0) {
                $detail = Get-AccountDetail -UserId @($candidates | ForEach-Object { $_.Id })
                $detected = @(Get-EmergencyAccessAccount -Account $candidates -Policy $emergencyPolicies -Detail $detail)
            }
        }
        # "None detected" is only true when every holder could be read.
        if ($detected.Count -eq 0 -and $holders.Errors.Count -gt 0) { throw $holders.Errors[0] }
        $confidenceLevel = if ($detected.Count -eq 0) { 'None' } else { $detected[0].Confidence }
        $emergencyEvidence = [PSCustomObject]@{ Accounts = $detected; Confidence = $confidenceLevel }
        $detectedAccounts = @($detected | ForEach-Object { "$($_.DisplayName) ($($_.UserPrincipalName)) [$($_.Signals -join ', ')]" })

        # #888: threshold is 2 per Microsoft + CIS, not 1. Single-account state
        # is partial-compliance (Warning), not Pass. Microsoft's reasoning is
        # single-point-of-failure on the credential — if the one break-glass is
        # lost / compromised / its owner leaves, the tenant has no recovery
        # path. Industry baseline is 2 with separate storage + ownership.
        if ($detectedAccounts.Count -ge 2) {
            $status = if ($confidenceLevel -eq 'High') { 'Pass' } else { 'Warning' }
            $remediation = if ($status -eq 'Pass') {
                'No action needed. Ensure break-glass accounts are excluded from all CA policies, monitored for sign-in activity, and tested quarterly.'
            } else {
                'Verify detected accounts are intentional break-glass accounts. Confidence is medium because detection relied on Conditional Access exclusions, licence, mailbox and sign-in activity rather than the name — consider renaming to include "BreakGlass" or "EmergencyAccess" for higher-confidence detection.'
            }
            Add-Setting -Category 'Emergency Access' -Setting 'Break-glass emergency access account' `
                -CurrentValue "$($detectedAccounts.Count) account(s) detected (confidence: $confidenceLevel): $($detectedAccounts -join '; ')" `
                -RecommendedValue 'At least 2 enabled break-glass accounts with Global Admin role' `
                -Status $status -CheckId 'ENTRA-BREAKGLASS-001' -Evidence $emergencyEvidence `
                -Remediation $remediation
        }
        elseif ($detectedAccounts.Count -eq 1) {
            Add-Setting -Category 'Emergency Access' -Setting 'Break-glass emergency access account' `
                -CurrentValue "1 account detected (confidence: $confidenceLevel): $($detectedAccounts -join '; '). Single break-glass account is a single point of failure." `
                -RecommendedValue 'At least 2 enabled break-glass accounts with Global Admin role' `
                -Status 'Warning' -CheckId 'ENTRA-BREAKGLASS-001' -Evidence $emergencyEvidence `
                -Remediation 'Create a second cloud-only break-glass account (e.g., BreakGlass-Admin-02@<tenant>.onmicrosoft.com) with Global Admin role, FIDO2 security key, excluded from all CA policies. Store credentials in a separate location from the first (different physical safe / password vault) so a single incident cannot lose both.'
        }
        else {
            Add-Setting -Category 'Emergency Access' -Setting 'Break-glass emergency access account' `
                -CurrentValue 'No break-glass account detected among Global Admins' `
                -RecommendedValue 'At least 2 enabled break-glass accounts with Global Admin role' `
                -Status 'Fail' -CheckId 'ENTRA-BREAKGLASS-001' `
                -Remediation 'Create 2 cloud-only break-glass accounts (e.g., BreakGlass-Admin-01@<tenant>.onmicrosoft.com and BreakGlass-Admin-02@<tenant>.onmicrosoft.com) with Global Admin role, FIDO2 security keys, excluded from all CA policies, monitored for sign-in activity, tested quarterly.'
        }
    }
}
catch {
    Add-Setting -Category 'Emergency Access' -Setting 'Break-glass emergency access account' `
        -CurrentValue "Error: $($_.Exception.Message)" `
        -RecommendedValue 'At least 1 break-glass account with Global Admin role' `
        -Status 'Unknown' -CheckId 'ENTRA-BREAKGLASS-001' `
        -Remediation 'Ensure Directory.Read.All and Policy.Read.All permissions are granted.'
}

# =====================================================================
# CHECK 9: INTUNE-WIPEAUDIT-001 — Mass Device Wipe Activity
# =====================================================================
try {
    $failThreshold = 10
    $warnThreshold = 5
    $lookbackDays = 30
    $startDate = (Get-Date).ToUniversalTime().AddDays(-$lookbackDays).ToString('yyyy-MM-ddTHH:mm:ssZ')

    $uri = "/v1.0/deviceManagement/auditEvents?`$filter=activityDateTime ge $startDate and (activityType eq 'Wipe' or activityType eq 'Retire' or activityType eq 'Delete')&`$orderby=activityDateTime desc&`$top=500"
    $response = Invoke-SafeGraphRequest -ExpectCollection -Uri $uri -Method GET -ErrorAction Stop
    $wipeEvents = $response.value

    if (-not $wipeEvents -or $wipeEvents.Count -eq 0) {
        Add-Setting -Category 'Device Wipe Audit' -Setting 'Mass device wipe activity (30 days)' `
            -CurrentValue "No wipe/retire/delete actions in last $lookbackDays days" `
            -RecommendedValue 'No suspicious burst wipe patterns' `
            -Status 'Pass' -CheckId 'INTUNE-WIPEAUDIT-001' `
            -Remediation 'No action needed.'
    }
    else {
        # Analyze for burst patterns (sliding 24-hour window)
        $sortedEvents = @($wipeEvents | Sort-Object { $_.activityDateTime })
        $maxBurstCount = 0
        $burstWindow = $null

        for ($i = 0; $i -lt $sortedEvents.Count; $i++) {
            $windowStart = [datetime]$sortedEvents[$i].activityDateTime
            $windowEnd = $windowStart.AddHours(24)
            $windowCount = ($sortedEvents | Where-Object {
                [datetime]$_.activityDateTime -ge $windowStart -and [datetime]$_.activityDateTime -le $windowEnd
            } | Measure-Object).Count
            if ($windowCount -gt $maxBurstCount) {
                $maxBurstCount = $windowCount
                $burstWindow = $windowStart.ToString('yyyy-MM-dd')
            }
        }

        $summary = "Total: $($wipeEvents.Count) events, Peak 24h burst: $maxBurstCount"
        if ($burstWindow) { $summary += " (on $burstWindow)" }

        if ($maxBurstCount -ge $failThreshold) {
            Add-Setting -Category 'Device Wipe Audit' -Setting 'Mass device wipe activity (30 days)' `
                -CurrentValue "ALERT: $maxBurstCount wipe/retire/delete actions in 24h window on $burstWindow. $summary" `
                -RecommendedValue 'No suspicious burst wipe patterns' `
                -Status 'Fail' -CheckId 'INTUNE-WIPEAUDIT-001' `
                -Remediation 'IMMEDIATE: Identify the actor in Intune admin center > Tenant administration > Audit logs. Disable the account and revoke sessions in Entra. Assess scope of affected devices. Check for persistence (scripts, config changes). Contact Microsoft Support (Severity A).'
        }
        elseif ($maxBurstCount -ge $warnThreshold) {
            Add-Setting -Category 'Device Wipe Audit' -Setting 'Mass device wipe activity (30 days)' `
                -CurrentValue "$maxBurstCount wipe/retire/delete actions in 24h window on $burstWindow (elevated but may be legitimate). $summary" `
                -RecommendedValue 'No suspicious burst wipe patterns' `
                -Status 'Warning' -CheckId 'INTUNE-WIPEAUDIT-001' `
                -Remediation 'Review audit logs to confirm wipes were part of documented processes (device refresh, offboarding). If unexplained, investigate as potential compromise.'
        }
        else {
            Add-Setting -Category 'Device Wipe Audit' -Setting 'Mass device wipe activity (30 days)' `
                -CurrentValue "$($wipeEvents.Count) action(s) found, no suspicious burst patterns (peak: $maxBurstCount in 24h). $summary" `
                -RecommendedValue 'No suspicious burst wipe patterns' `
                -Status 'Pass' -CheckId 'INTUNE-WIPEAUDIT-001' `
                -Remediation 'No action needed. Continue monitoring audit logs.'
        }
    }
}
catch {
    Add-Setting -Category 'Device Wipe Audit' -Setting 'Mass device wipe activity (30 days)' `
        -CurrentValue "Error: $($_.Exception.Message)" `
        -RecommendedValue 'No suspicious burst wipe patterns' `
        -Status 'Unknown' -CheckId 'INTUNE-WIPEAUDIT-001' `
        -Remediation 'Ensure DeviceManagementApps.Read.All permission is granted for the Intune audit events endpoint.'
}

# ── Export results ───────────────────────────────────────────────────
Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'Stryker Incident Readiness'
