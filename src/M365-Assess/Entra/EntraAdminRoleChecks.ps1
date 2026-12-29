# -------------------------------------------------------------------
# Entra ID -- Admin Accounts & PIM Checks
# Extracted from Get-EntraSecurityConfig.ps1 (#256)
# Runs in shared scope: $settings, $checkIdCounter, Add-Setting,
#   $context, $authPolicy, Get-BreakGlassAccounts
# -------------------------------------------------------------------
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '')]
param()
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/PartnerAccess.ps1')

$gaRoleTemplateId = '62e90394-69f5-4237-9190-012177145e10'

# ------------------------------------------------------------------
# Partner groups that hold directory roles (#1405). The member lists below can leave
# them out, so each check adds them. Without this list a partner group could go
# unnoticed, and the checks that would pass say so.
# ------------------------------------------------------------------
$partnerRoleGroups = @{}
try { $partnerRoleGroups = Get-PartnerRoleGroup }
catch {
    $gapParams = @{
        Source             = 'Partner groups that hold directory roles'
        Reason             = "$_"
        CheckId            = @('ENTRA-ADMIN-001', 'ENTRA-ADMIN-004', 'ENTRA-PIM-001')
        Status             = 'Pass'
        EvidenceSource     = '/beta/roleManagement/directory/roleAssignments'
        PermissionRequired = 'RoleManagement.Read.Directory'
    }
    Register-EvidenceGap @gapParams
}


# ------------------------------------------------------------------
# 2. Global Admin Count (should be 2-4, excluding break-glass)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking global admin count..."
    $graphParams = @{
        Method      = 'GET'
        Uri         = "/v1.0/directoryRoles?`$filter=displayName eq 'Global Administrator'"
        ErrorAction = 'Stop'
    }
    $globalAdminRole = Invoke-SafeGraphRequest -ExpectCollection @graphParams
    if (-not $globalAdminRole['value'] -or $globalAdminRole['value'].Count -eq 0) {
        $settingParams = @{
            Category         = 'Admin Accounts'
            Setting          = 'Global Administrator Count'
            CurrentValue     = 'Role not activated'
            RecommendedValue = '2-4'
            Status           = 'Warning'
            CheckId          = 'ENTRA-ADMIN-001'
            Remediation      = 'The Global Administrator directory role is not activated in this tenant. Activate the role by assigning at least one user, then re-run the assessment.'
        }
        Add-Setting @settingParams
    }
    else {
        $roleId = $globalAdminRole['value'][0]['id']

        $graphParams = @{
            Method      = 'GET'
            Uri         = "/v1.0/directoryRoles/$roleId/members"
            ErrorAction = 'Stop'
        }
        $members = Invoke-SafeGraphRequest -ExpectCollection @graphParams
        $roleMembers = @(if ($members -and $members['value']) { @($members['value']) } else { @() })
        $roleMembers = @(Join-PartnerRoleGroup -Member $roleMembers -PartnerGroup $partnerRoleGroups[$gaRoleTemplateId])
        $roleGroups = @($roleMembers | Where-Object { $_['@odata.type'] -eq '#microsoft.graph.group' })
        # Count the people who hold the role, including members of role-assignable groups (#1073)
        $externalGroups = [System.Collections.Generic.List[object]]::new()
        $allAdmins = @(Expand-RoleMemberUsers -Members $roleMembers -ExternalGroup $externalGroups)

        # Exclude break-glass accounts from the operational admin count
        $breakGlassAdmins = @(Get-BreakGlassAccounts -Users $allAdmins)
        $operationalAdmins = @($allAdmins | Where-Object { $_ -notin $breakGlassAdmins })
        $gaCount = $operationalAdmins.Count
        $bgExcluded = $breakGlassAdmins.Count

        # A partner group adds an unknown number of admins, so 2-4 can't be confirmed (#1290).
        $gaStatus = if ($gaCount -ge 2 -and $gaCount -le 4) { if ($externalGroups.Count -gt 0) { 'Review' } else { 'Pass' } }
        elseif ($gaCount -lt 2) { 'Fail' }
        else { 'Warning' }

        $countDetail = if ($bgExcluded -gt 0) { "$gaCount (excluding $bgExcluded break-glass)" } else { "$gaCount" }
        $countDetail += Get-ExternalRoleGroupNote -Count $externalGroups.Count

        $settingParams = @{
            Category         = 'Admin Accounts'
            Setting          = 'Global Administrator Count'
            CurrentValue     = $countDetail
            RecommendedValue = '2-4'
            Status           = $gaStatus
            CheckId          = 'ENTRA-ADMIN-001'
            Remediation      = 'Run: Get-MgDirectoryRole -Filter "displayName eq ''Global Administrator''" | Get-MgDirectoryRoleMember. Maintain 2-4 global admins using dedicated accounts (break-glass accounts are excluded from this count).'
            Evidence         = [PSCustomObject]@{
                OperationalAdmins = @($operationalAdmins | ForEach-Object { [PSCustomObject]@{ DisplayName = $_['displayName']; UserPrincipalName = $_['userPrincipalName']; Type = $_['@odata.type'] } })
                BreakGlassCount   = $bgExcluded
                TotalCount        = $allAdmins.Count
                RoleGroups        = @($roleGroups | ForEach-Object { $_['displayName'] })
                PartnerGroups     = @($externalGroups | ForEach-Object { $_['displayName'] })
            }
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check global admin count: $_"
}

# ------------------------------------------------------------------
# 22. Privileged Identity Management (CIS 5.3.x) -- requires Entra ID P2
# ------------------------------------------------------------------
$pimAvailable = $true
$pimRoleAssignments = $null
$script:pimMessage = $null

# Check if tenant has P2/E5 capability for PIM
$hasPimLicense = $false
# True once the licence read answered, so a missing P2 plan is a fact
# (NotLicensed) rather than an unread source.
$pimLicenseKnown = $false
try {
    $skus = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/subscribedSkus' -ErrorAction Stop
    $pimLicenseKnown = $true
    $skuList = @(if ($skus -and $skus['value']) { @($skus['value']) } else { @() })
    # Detect by service plan, not SKU GUID (#881). Microsoft adds new SKU
    # bundles constantly (developer packs, education, government, partner-
    # resold, regional variants); they all resolve to the same service plans.
    # AAD_PREMIUM_P2 = eec0eb4f-6444-4f95-aba0-50c24d67f998 is the atomic
    # feature unit that grants PIM access — checking SKU GUIDs misses every
    # E5 variant outside the mainline commercial bundle. Same pattern used in
    # Get-TeamsSecurityConfig.ps1 for Teams licensing detection.
    $aadP2ServicePlanId = 'eec0eb4f-6444-4f95-aba0-50c24d67f998'
    foreach ($sku in $skuList) {
        if ($sku['capabilityStatus'] -ne 'Enabled') { continue }
        $servicePlans = @(if ($sku['servicePlans']) { @($sku['servicePlans']) } else { @() })
        foreach ($sp in $servicePlans) {
            if ($sp['servicePlanId'] -eq $aadP2ServicePlanId -and $sp['provisioningStatus'] -eq 'Success') {
                $hasPimLicense = $true
                break
            }
        }
        if ($hasPimLicense) { break }
    }
}
catch {
    Write-Verbose "Could not check SKU licenses: $_"
}

# Skip PIM API query entirely when no P2 license -- empty results from PIM APIs
# on unlicensed tenants would be falsely interpreted as "no permanent assignments"
if (-not $hasPimLicense) {
    $pimAvailable = $false
    $script:pimMessage = 'PIM not licensed (Entra ID P2 required) -- cannot verify role assignment permanence'
}
else {
    try {
        Write-Verbose "Checking PIM role assignments..."
        $graphParams = @{
            Method      = 'GET'
            Uri         = '/beta/roleManagement/directory/roleAssignmentScheduleInstances'
            ErrorAction = 'Stop'
        }
        $pimRoleAssignments = Invoke-SafeGraphRequest @graphParams
    }
    catch {
        if ($_.Exception.Message -match '403|Forbidden|Authorization|license') {
            $pimAvailable = $false
            $script:pimMessage = 'PIM is available but not configured in this tenant'
        }
        else {
            Write-Warning "Could not check PIM role assignments: $_"
            $pimAvailable = $false
            $script:pimMessage = "Could not check PIM: $($_.Exception.Message)"
        }
    }
}

# CIS 5.3.1 -- PIM manages privileged roles (no permanent GA assignments).
# #886: previous logic queried only /beta/roleManagement/directory/roleAssignment
# ScheduleInstances which exposes ONLY PIM-managed assignments. Tenants with
# direct (non-PIM) Global Admin assignments showed empty results and were
# falsely Pass'd. The fix: enumerate directoryRoles members (all GAs, direct
# OR PIM-elevated) and subtract those whose access is JIT-eligible-only via
# PIM. Anything left = permanent / standing access.
$gaMembers = @()
$gaQueryFailed = $false
try {
    $gaRoleResp = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri "/v1.0/directoryRoles(roleTemplateId='$gaRoleTemplateId')/members" -ErrorAction Stop
    $gaMembers = @(if ($gaRoleResp -and $gaRoleResp['value']) { @($gaRoleResp['value']) } else { @() })
    # A partner group has standing access for as long as it holds the role (#1405).
    $gaMembers = @(Join-PartnerRoleGroup -Member $gaMembers -PartnerGroup $partnerRoleGroups[$gaRoleTemplateId])
}
catch {
    Write-Warning "Could not query Global Admin role members: $($_.Exception.Message)"
    $gaQueryFailed = $true
}

$eligiblePrincipalIds = @()
if ($hasPimLicense -and -not $gaQueryFailed) {
    # PIM-eligible-only assignments don't equal permanent. Subtract these from
    # the GA members to find direct/standing assignments. PIM-active-with-end-
    # date assignments DO appear in directoryRoles members during their active
    # window, but their principal is also in eligibility schedule — so they're
    # correctly classified as eligible (not permanent).
    try {
        $eligibleResp = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri "/beta/roleManagement/directory/roleEligibilityScheduleInstances?`$filter=roleDefinitionId eq '$gaRoleTemplateId'" -ErrorAction Stop
        if ($eligibleResp -and $eligibleResp['value']) {
            $eligiblePrincipalIds = @($eligibleResp['value'] | ForEach-Object { $_['principalId'] })
        }
    }
    catch {
        Write-Warning "Could not query PIM eligibility schedule for GA role: $($_.Exception.Message)"
    }
}

if ($gaQueryFailed) {
    $settingParams = @{
        Category         = 'Privileged Identity Management'
        Setting          = 'PIM Manages Privileged Roles'
        CurrentValue     = 'Could not enumerate Global Admin members'
        RecommendedValue = 'No permanent Global Admin assignments'
        Status           = 'Unknown'
        CheckId          = 'ENTRA-PIM-001'
        Remediation      = 'Verify RoleManagement.Read.Directory consent. Then re-run the assessment.'
    }
    Add-Setting @settingParams
}
else {
    # An account can hold a permanent and an eligible assignment at the same time (#1437).
    # 'Assigned' is standing access; 'Activated' is an eligible role that is in use now.
    $standingPrincipalIds = @(
        $(if ($pimAvailable -and $pimRoleAssignments) { $pimRoleAssignments['value'] }) | Where-Object {
            $_ -and $_['roleDefinitionId'] -eq $gaRoleTemplateId -and $_['assignmentType'] -eq 'Assigned' -and
            -not $_['endDateTime'] -and $_['directoryScopeId'] -in $null, '', '/'
        } | ForEach-Object { $_['principalId'] }
    )
    $permanentGAs = @($gaMembers | Where-Object { $_['id'] -notin $eligiblePrincipalIds -or $_['id'] -in $standingPrincipalIds })
    $permanentCount = $permanentGAs.Count

    $detail = if ($permanentCount -eq 0) {
        if ($hasPimLicense) { 'No permanent GA assignments (all GAs are PIM-eligible)' }
        else                { 'No Global Administrator members detected' }
    }
    else {
        $upns = ($permanentGAs | ForEach-Object {
            if ($_['userPrincipalName']) { $_['userPrincipalName'] }
            elseif ($_['displayName'])    { $_['displayName'] }
            else                          { $_['id'] }
        } | Sort-Object | Select-Object -First 5) -join ', '
        $more = if ($permanentCount -gt 5) { " (+$($permanentCount - 5) more)" } else { '' }
        if ($hasPimLicense) {
            "$permanentCount permanent GA assignment(s): $upns$more"
        } else {
            "$permanentCount Global Admin(s) — PIM not licensed so all are permanent: $upns$more"
        }
    }

    $settingParams = @{
        Category         = 'Privileged Identity Management'
        Setting          = 'PIM Manages Privileged Roles'
        CurrentValue     = $detail
        RecommendedValue = 'No permanent Global Admin assignments (all GAs PIM-eligible only)'
        Status           = $(if ($permanentCount -eq 0) { 'Pass' } else { 'Fail' })
        CheckId          = 'ENTRA-PIM-001'
        Evidence         = [PSCustomObject]@{
            PermanentGlobalAdmins = @($permanentGAs | ForEach-Object {
                [PSCustomObject]@{ Id = $_['id']; DisplayName = $_['displayName']; UserPrincipalName = $_['userPrincipalName']; Type = "$($_['@odata.type'])" -replace '^#microsoft\.graph\.' }
            })
        }
        EvidenceSource   = '/v1.0/directoryRoles, /beta/roleManagement/directory/roleEligibilityScheduleInstances, /beta/roleManagement/directory/roleAssignmentScheduleInstances'
        Remediation      = 'Entra admin center > ID Governance > Privileged Identity Management > Microsoft Entra roles > Global Administrator > Remove permanent active assignments. Use eligible assignments with time-bound activation. Requires Entra ID P2 (included in M365 E5).'
    }
    Add-Setting @settingParams
}

# CIS 5.3.2/5.3.3 -- Access reviews for guests and privileged roles
$accessReviews = $null
if ($pimAvailable) {
    try {
        Write-Verbose "Checking access reviews..."
        $graphParams = @{
            Method      = 'GET'
            Uri         = '/beta/identityGovernance/accessReviews/definitions?$top=100'
            ErrorAction = 'Stop'
        }
        $accessReviews = Invoke-SafeGraphRequest @graphParams
    }
    catch {
        if ($_.Exception.Message -match '403|Forbidden|Authorization|license') {
            $pimAvailable = $false
        }
        else {
            Write-Warning "Could not check access reviews: $_"
        }
    }
}

# A successful read with no definitions means no reviews exist (Fail), not a missing row.
if ($accessReviews -is [System.Collections.IDictionary] -and $null -ne $accessReviews['value']) {
    $allReviews = @($accessReviews['value'])

    # CIS 5.3.2 -- Guest access reviews
    $guestReviews = @($allReviews | Where-Object {
        $_['scope'] -and ($_['scope']['query'] -match 'guest' -or $_['scope']['@odata.type'] -match 'guest')
    })
    $settingParams = @{
        Category         = 'Privileged Identity Management'
        Setting          = 'Access Reviews for Guest Users'
        CurrentValue     = $(if ($guestReviews.Count -gt 0) { "$($guestReviews.Count) guest access review(s) configured" } else { 'No guest access reviews found' })
        RecommendedValue = 'At least 1 access review for guests'
        Status           = $(if ($guestReviews.Count -gt 0) { 'Pass' } else { 'Fail' })
        CheckId          = 'ENTRA-PIM-002'
        Remediation      = 'Entra admin center > ID Governance > Access reviews > New access review > Review type: Guest users only. Schedule recurring reviews.'
    }
    Add-Setting @settingParams

    # CIS 5.3.3 -- Privileged role access reviews
    $roleReviews = @($allReviews | Where-Object {
        $_['scope'] -and ($_['scope']['query'] -match 'roleManagement|directoryRole')
    })
    $settingParams = @{
        Category         = 'Privileged Identity Management'
        Setting          = 'Access Reviews for Privileged Roles'
        CurrentValue     = $(if ($roleReviews.Count -gt 0) { "$($roleReviews.Count) privileged role review(s) configured" } else { 'No privileged role access reviews found' })
        RecommendedValue = 'At least 1 access review for admin roles'
        Status           = $(if ($roleReviews.Count -gt 0) { 'Pass' } else { 'Fail' })
        CheckId          = 'ENTRA-PIM-003'
        Remediation      = 'Entra admin center > ID Governance > Privileged Identity Management > Microsoft Entra roles > Access reviews > New. Select the privileged roles to review.'
    }
    Add-Setting @settingParams
}
elseif (-not $pimAvailable) {
    $reviewChecks = @(
        @{ CheckId = 'ENTRA-PIM-002'; Setting = 'Access Reviews for Guest Users'; Recommended = 'At least 1 access review for guests' }
        @{ CheckId = 'ENTRA-PIM-003'; Setting = 'Access Reviews for Privileged Roles'; Recommended = 'At least 1 access review for admin roles' }
    )
    if ($pimLicenseKnown -and -not $hasPimLicense) {
        foreach ($reviewCheck in $reviewChecks) {
            $settingParams = @{
                Category         = 'Privileged Identity Management'
                Setting          = $reviewCheck.Setting
                CurrentValue     = $script:pimMessage
                RecommendedValue = $reviewCheck.Recommended
                Status           = 'NotLicensed'
                CheckId          = $reviewCheck.CheckId
                Remediation      = 'This check requires Entra ID P2 (included in M365 E5). Entra admin center > ID Governance > Access reviews.'
            }
            Add-Setting @settingParams
        }
    }
    else {
        $gapParams = @{
            Source             = 'Privileged Identity Management'
            Reason             = "$($script:pimMessage)"
            CheckId            = @($reviewChecks | ForEach-Object { $_.CheckId })
            Category           = 'Privileged Identity Management'
            SettingName        = @{ 'ENTRA-PIM-002' = 'Access Reviews for Guest Users'; 'ENTRA-PIM-003' = 'Access Reviews for Privileged Roles' }
            PermissionRequired = 'AccessReview.Read.All'
        }
        Register-EvidenceGap @gapParams
    }
}

# CIS 5.3.4/5.3.5 -- GA/PRA activation approval. Per Microsoft Graph docs the
# roleManagementPolicyAssignments endpoint REQUIRES a $filter on scopeId+scopeType
# +roleDefinitionId and is GA in v1.0 including GCC High / DoD. The previous call
# (/beta/policies/roleManagementPolicies?$expand=rules) omitted the mandatory
# $filter -- commercial tolerated it but sovereign clouds returned 400, and the
# returned policies are named after the scopeType ("DirectoryRole"), never the
# role, so the old displayName match never resolved a role either (#978).
$pimApprovalRoles = @(
    @{ CheckId = 'ENTRA-PIM-004'; Setting = 'GA Activation Requires Approval'
       RoleId = '62e90394-69f5-4237-9190-012177145e10'; RoleName = 'Global Administrator' }
    @{ CheckId = 'ENTRA-PIM-005'; Setting = 'PRA Activation Requires Approval'
       RoleId = 'e8611ab8-c189-46e8-94e1-60213ab1f814'; RoleName = 'Privileged Role Administrator' }
)

if ($pimAvailable) {
    foreach ($role in $pimApprovalRoles) {
        $approvalRequired = $null   # null = could not determine -> Review
        try {
            Write-Verbose "Checking PIM activation policy for $($role.RoleName)..."
            $filter = "scopeId eq '/' and scopeType eq 'DirectoryRole' and roleDefinitionId eq '$($role.RoleId)'"
            $uri = "/v1.0/policies/roleManagementPolicyAssignments?`$filter=$filter&`$expand=policy(`$expand=rules)"
            $assignmentsResp = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri $uri -ErrorAction Stop
            $assignment = if ($assignmentsResp -and $assignmentsResp['value']) { @($assignmentsResp['value'])[0] } else { $null }
            $rules = if ($assignment -and $assignment['policy'] -and $assignment['policy']['rules']) {
                @($assignment['policy']['rules'])
            } else { @() }
            $approvalRule = $rules | Where-Object { $_['@odata.type'] -match 'ApprovalRule' } | Select-Object -First 1
            if ($approvalRule -and $approvalRule['setting']) {
                $approvalRequired = [bool]$approvalRule['setting']['isApprovalRequired']
            }
            elseif ($assignment) {
                # Policy resolved but carries no approval rule -> approval not required
                $approvalRequired = $false
            }
        }
        catch {
            Write-Warning "Could not check PIM activation policy for $($role.RoleName): $_"
            $approvalRequired = $null
        }

        if ($null -eq $approvalRequired) {
            $gapParams = @{
                Source             = 'PIM activation policy'
                Reason             = 'the role management policy could not be read'
                CheckId            = $role.CheckId
                Category           = 'Privileged Identity Management'
                SettingName        = @{ $role.CheckId = $role.Setting }
                PermissionRequired = 'RoleManagementPolicy.Read.Directory'
            }
            Register-EvidenceGap @gapParams
        }
        else {
            $settingParams = @{
                Category         = 'Privileged Identity Management'
                Setting          = $role.Setting
                CurrentValue     = $(if ($approvalRequired) { 'Yes' } else { 'No' })
                RecommendedValue = 'Yes'
                Status           = $(if ($approvalRequired) { 'Pass' } else { 'Fail' })
                CheckId          = $role.CheckId
                Remediation      = "Entra admin center > ID Governance > Privileged Identity Management > Microsoft Entra roles > Settings > $($role.RoleName) > Require approval to activate > Yes."
            }
            Add-Setting @settingParams
        }
    }
}
elseif (-not $pimAvailable) {
    foreach ($role in $pimApprovalRoles) {
        if ($pimLicenseKnown -and -not $hasPimLicense) {
            $settingParams = @{
                Category         = 'Privileged Identity Management'
                Setting          = $role.Setting
                CurrentValue     = $script:pimMessage
                RecommendedValue = 'Yes'
                Status           = 'NotLicensed'
                CheckId          = $role.CheckId
                Remediation      = 'This check requires Entra ID P2 (included in M365 E5). Entra admin center > ID Governance > Privileged Identity Management > Microsoft Entra roles > Settings.'
            }
            Add-Setting @settingParams
        }
        else {
            $gapParams = @{
                Source             = 'Privileged Identity Management'
                Reason             = "$($script:pimMessage)"
                CheckId            = $role.CheckId
                Category           = 'Privileged Identity Management'
                SettingName        = @{ $role.CheckId = $role.Setting }
                PermissionRequired = 'RoleManagementPolicy.Read.Directory'
            }
            Register-EvidenceGap @gapParams
        }
    }
}

# ------------------------------------------------------------------
# 22b. Tier-0 PIM activation settings (ENTRA-PIM-006..010, #1120)
#      Tier 0 = controls/role-tiers.json tier "0", minus Directory
#      Synchronization Accounts (a service role PIM does not manage).
#      One roleManagementPolicyAssignments read per role, same endpoint
#      and filter as the approval checks above (#978).
# ------------------------------------------------------------------
$tier0PimRoles = [ordered]@{
    '62e90394-69f5-4237-9190-012177145e10' = 'Global Administrator'
    'e8611ab8-c189-46e8-94e1-60213ab1f814' = 'Privileged Role Administrator'
    '7be44c8a-adaf-4e2a-84d6-ab2649e08a13' = 'Privileged Authentication Administrator'
}
$tier0Checks = @(
    @{ CheckId = 'ENTRA-PIM-006'; Setting = 'Tier-0 Activation Duration'; Recommended = 'Maximum activation duration of 4 hours or less'
       Remediation = 'Entra admin center > ID Governance > Privileged Identity Management > Microsoft Entra roles > Settings > (role) > Edit > Activation > Activation maximum duration: 4 hours or less.' }
    @{ CheckId = 'ENTRA-PIM-007'; Setting = 'Tier-0 Activation Requires Justification'; Recommended = 'Justification required on activation'
       Remediation = "Entra admin center > ID Governance > Privileged Identity Management > Microsoft Entra roles > Settings > (role) > Edit > Activation > Require justification on activation." }
    @{ CheckId = 'ENTRA-PIM-008'; Setting = 'Tier-0 Activation Requires MFA'; Recommended = 'Azure MFA or a Conditional Access authentication context required on activation'
       Remediation = 'Entra admin center > ID Governance > Privileged Identity Management > Microsoft Entra roles > Settings > (role) > Edit > Activation > On activation, require: Azure MFA (or a Conditional Access authentication context that enforces phishing-resistant MFA).' }
    @{ CheckId = 'ENTRA-PIM-009'; Setting = 'Tier-0 Eligible Assignments Expire'; Recommended = 'Permanent eligible assignments not allowed'
       Remediation = 'Entra admin center > ID Governance > Privileged Identity Management > Microsoft Entra roles > Settings > (role) > Edit > Assignment > clear Allow permanent eligible assignment and set an expiry (for example 12 months), then renew assignments through access reviews.' }
    @{ CheckId = 'ENTRA-PIM-010'; Setting = 'Tier-0 Activation Notifies Admins'; Recommended = 'Activation alert sent to default recipients or named admins'
       Remediation = 'Entra admin center > ID Governance > Privileged Identity Management > Microsoft Entra roles > Settings > (role) > Edit > Notification > Send notifications when eligible members activate this role > Role activation alert: keep default recipients on, or add the security team as additional recipients.' }
)

if ($pimAvailable) {
    # Per-role verdicts: $true = meets, $false = does not, $null = unreadable
    $tier0Results = @{}
    foreach ($check in $tier0Checks) { $tier0Results[$check.CheckId] = [ordered]@{} }

    foreach ($roleId in $tier0PimRoles.Keys) {
        $roleName = $tier0PimRoles[$roleId]
        $rules = $null
        try {
            $filter = "scopeId eq '/' and scopeType eq 'DirectoryRole' and roleDefinitionId eq '$roleId'"
            $uri = "/v1.0/policies/roleManagementPolicyAssignments?`$filter=$filter&`$expand=policy(`$expand=rules)"
            $assignmentsResp = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri $uri -ErrorAction Stop
            $assignment = if ($assignmentsResp -and $assignmentsResp['value']) { @($assignmentsResp['value'])[0] } else { $null }
            if ($assignment -and $assignment['policy'] -and $assignment['policy']['rules']) {
                $rules = @($assignment['policy']['rules'])
            }
        }
        catch {
            Write-Warning "Could not read PIM policy for $($roleName): $_"
        }

        if (-not $rules) {
            foreach ($check in $tier0Checks) { $tier0Results[$check.CheckId][$roleName] = @{ Ok = $null; Detail = 'policy not readable' } }
            continue
        }
        $ruleById = @{}
        foreach ($rule in $rules) { if ($rule['id']) { $ruleById[$rule['id']] = $rule } }

        # ENTRA-PIM-006: activation maximum duration
        $activationExpiry = $ruleById['Expiration_EndUser_Assignment']
        $maxDuration = if ($activationExpiry) { $activationExpiry['maximumDuration'] } else { $null }
        if ($maxDuration) {
            try {
                $span = [System.Xml.XmlConvert]::ToTimeSpan($maxDuration)
                $tier0Results['ENTRA-PIM-006'][$roleName] = @{ Ok = ($span.TotalHours -le 4); Detail = "$($span.TotalHours)h" }
            }
            catch {
                $tier0Results['ENTRA-PIM-006'][$roleName] = @{ Ok = $null; Detail = "unparsed duration $maxDuration" }
            }
        }
        else {
            $tier0Results['ENTRA-PIM-006'][$roleName] = @{ Ok = $null; Detail = 'no activation expiry rule' }
        }

        # ENTRA-PIM-007 / -008: activation requirements
        $enablement = $ruleById['Enablement_EndUser_Assignment']
        $enabledRules = @(if ($enablement -and $enablement['enabledRules']) { @($enablement['enabledRules']) } else { @() })
        $authContext = $ruleById['AuthenticationContext_EndUser_Assignment']
        $authContextOn = [bool]($authContext -and $authContext['isEnabled'] -eq $true -and $authContext['claimValue'])
        if ($enablement) {
            $tier0Results['ENTRA-PIM-007'][$roleName] = @{ Ok = ($enabledRules -contains 'Justification'); Detail = $(if ($enabledRules -contains 'Justification') { 'required' } else { 'not required' }) }
            $mfaOk = ($enabledRules -contains 'MultiFactorAuthentication') -or $authContextOn
            $mfaDetail = if ($enabledRules -contains 'MultiFactorAuthentication') { 'Azure MFA' } elseif ($authContextOn) { "authentication context $($authContext['claimValue'])" } else { 'none' }
            $tier0Results['ENTRA-PIM-008'][$roleName] = @{ Ok = $mfaOk; Detail = $mfaDetail }
        }
        else {
            $tier0Results['ENTRA-PIM-007'][$roleName] = @{ Ok = $null; Detail = 'no enablement rule' }
            $tier0Results['ENTRA-PIM-008'][$roleName] = @{ Ok = $null; Detail = 'no enablement rule' }
        }

        # ENTRA-PIM-009: eligible assignments must expire
        $eligibilityExpiry = $ruleById['Expiration_Admin_Eligibility']
        if ($eligibilityExpiry -and $null -ne $eligibilityExpiry['isExpirationRequired']) {
            $expires = [bool]$eligibilityExpiry['isExpirationRequired']
            $tier0Results['ENTRA-PIM-009'][$roleName] = @{ Ok = $expires; Detail = $(if ($expires) { "expire after $($eligibilityExpiry['maximumDuration'])" } else { 'permanent allowed' }) }
        }
        else {
            $tier0Results['ENTRA-PIM-009'][$roleName] = @{ Ok = $null; Detail = 'no eligibility expiry rule' }
        }

        # ENTRA-PIM-010: admins alerted when someone activates the role
        $activationAlert = $ruleById['Notification_Admin_EndUser_Assignment']
        if ($activationAlert) {
            $extraRecipients = @($activationAlert['notificationRecipients'] | Where-Object { $_ })
            $alertOn = ($activationAlert['isDefaultRecipientsEnabled'] -eq $true) -or ($extraRecipients.Count -gt 0)
            $tier0Results['ENTRA-PIM-010'][$roleName] = @{ Ok = $alertOn; Detail = $(if ($alertOn) { 'alert on' } else { 'no recipients' }) }
        }
        else {
            $tier0Results['ENTRA-PIM-010'][$roleName] = @{ Ok = $null; Detail = 'no activation alert rule' }
        }
    }

    foreach ($check in $tier0Checks) {
        $perRole = $tier0Results[$check.CheckId]
        $failing = @($perRole.Keys | Where-Object { $perRole[$_].Ok -eq $false })
        $unknown = @($perRole.Keys | Where-Object { $null -eq $perRole[$_].Ok })
        $status = if ($failing.Count -gt 0) { 'Fail' } elseif ($unknown.Count -gt 0) { 'Review' } else { 'Pass' }
        $currentValue = ($perRole.Keys | ForEach-Object { "$($_): $($perRole[$_].Detail)" }) -join '; '
        $settingParams = @{
            Category         = 'Privileged Identity Management'
            Setting          = $check.Setting
            CurrentValue     = $currentValue
            RecommendedValue = $check.Recommended
            Status           = $status
            CheckId          = $check.CheckId
            Remediation      = $check.Remediation
        }
        Add-Setting @settingParams
    }
}
elseif (-not $hasPimLicense) {
    foreach ($check in $tier0Checks) {
        $settingParams = @{
            Category         = 'Privileged Identity Management'
            Setting          = $check.Setting
            CurrentValue     = $script:pimMessage
            RecommendedValue = $check.Recommended
            Status           = 'NotLicensed'
            CheckId          = $check.CheckId
            Remediation      = "This check requires Entra ID P2 (included in M365 E5). $($check.Remediation)"
        }
        Add-Setting @settingParams
    }
}
else {
    # Licensed, but the PIM read above failed: the export reports these as Unknown.
    $gapParams = @{
        Source             = 'PIM role assignments'
        Reason             = "$($script:pimMessage)"
        CheckId            = @($tier0Checks | ForEach-Object { $_.CheckId })
        Category           = 'Privileged Identity Management'
        SettingName        = @{}
        EvidenceSource     = '/beta/roleManagement/directory/roleAssignmentScheduleInstances'
        PermissionRequired = 'RoleManagement.Read.Directory'
    }
    foreach ($check in $tier0Checks) { $gapParams.SettingName[$check.CheckId] = $check.Setting }
    Register-EvidenceGap @gapParams
}

# ------------------------------------------------------------------
# 23. Cloud-Only Admin Accounts (CIS 1.1.1)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking Global Administrator accounts for cloud-only status..."
    $graphParams = @{
        Method      = 'GET'
        Uri         = "/v1.0/directoryRoles/roleTemplateId=$gaRoleTemplateId/members?`$select=id,displayName,userPrincipalName,onPremisesSyncEnabled"
        ErrorAction = 'Stop'
    }
    $gaMembers = Invoke-SafeGraphRequest -ExpectCollection @graphParams

    $gaList = @(if ($gaMembers -and $gaMembers['value']) { @($gaMembers['value']) } else { @() })
    $gaList = @(Join-PartnerRoleGroup -Member $gaList -PartnerGroup $partnerRoleGroups[$gaRoleTemplateId])
    $externalGroups = [System.Collections.Generic.List[object]]::new()
    $gaList = @(Expand-RoleMemberUsers -Members $gaList -Select 'id,displayName,userPrincipalName,onPremisesSyncEnabled' -ExternalGroup $externalGroups)
    $externalNote = Get-ExternalRoleGroupNote -Count $externalGroups.Count
    $syncedAdmins = @($gaList | Where-Object { $_['onPremisesSyncEnabled'] -eq $true })

    if ($syncedAdmins.Count -eq 0) {
        $settingParams = @{
            Category         = 'Admin Accounts'
            Setting          = 'Cloud-Only Global Admins'
            CurrentValue     = "All $($gaList.Count) GA accounts are cloud-only$externalNote"
            RecommendedValue = 'All admin accounts cloud-only'
            Status           = 'Pass'
            CheckId          = 'ENTRA-CLOUDADMIN-001'
            Remediation      = 'No action needed.'
        }
        Add-Setting @settingParams
    }
    else {
        $syncedNames = ($syncedAdmins | ForEach-Object { $_['displayName'] }) -join ', '
        $settingParams = @{
            Category         = 'Admin Accounts'
            Setting          = 'Cloud-Only Global Admins'
            CurrentValue     = "$($syncedAdmins.Count) synced: $syncedNames$externalNote"
            RecommendedValue = 'All admin accounts cloud-only'
            Status           = 'Fail'
            CheckId          = 'ENTRA-CLOUDADMIN-001'
            Evidence         = [PSCustomObject]@{ SyncedAdmins = @($syncedAdmins | ForEach-Object { [PSCustomObject]@{ Id = $_['id']; DisplayName = $_['displayName']; UserPrincipalName = $_['userPrincipalName'] } }) }
            EvidenceSource   = '/v1.0/directoryRoles/roleTemplateId={id}/members (onPremisesSyncEnabled)'
            Remediation      = 'Create cloud-only admin accounts instead of using on-premises synced accounts. Entra admin center > Entra ID > Users > New user > Create user (cloud identity).'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check cloud-only admin accounts: $_"
}

# ------------------------------------------------------------------
# 24. Admin License Footprint (CIS 1.1.4)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking admin account license assignments..."
    $graphParams = @{
        Method      = 'GET'
        Uri         = "/v1.0/directoryRoles/roleTemplateId=$gaRoleTemplateId/members?`$select=id,displayName,assignedLicenses"
        ErrorAction = 'Stop'
    }
    $gaUsersLicense = Invoke-SafeGraphRequest @graphParams

    # A license is "productivity" when it carries mailbox, SharePoint, Teams or
    # Office app plans (#1050). Reading service plans from the tenant's own SKU
    # catalogue covers Business, F-, A-, G- and regional SKUs, which a fixed list
    # of four commercial E3/E5 SKU ids missed.
    $productivityPlanPattern = '^(EXCHANGE_S_(STANDARD|ENTERPRISE|DESKLESS)|SHAREPOINT(STANDARD|ENTERPRISE|DESKLESS)|TEAMS1$|TEAMS_(GOV|AR_)|OFFICESUBSCRIPTION|MCOSTANDARD)'
    $skuProductivityPlans = @{}
    foreach ($sku in @($skuList)) {
        if (-not $sku) { continue }
        $skuProductivityPlans[[string]$sku['skuId']] = @(@($sku['servicePlans']) | Where-Object { $_ -and $_['servicePlanName'] -match $productivityPlanPattern } |
            ForEach-Object { [string]$_['servicePlanId'] })
    }

    $gaLicenseList = @(if ($gaUsersLicense -and $gaUsersLicense['value']) { @($gaUsersLicense['value']) } else { @() })
    $gaLicenseList = @(Join-PartnerRoleGroup -Member $gaLicenseList -PartnerGroup $partnerRoleGroups[$gaRoleTemplateId])
    $externalGroups = [System.Collections.Generic.List[object]]::new()
    $gaLicenseList = @(Expand-RoleMemberUsers -Members $gaLicenseList -Select 'id,displayName,assignedLicenses' -ExternalGroup $externalGroups)
    $externalNote = Get-ExternalRoleGroupNote -Count $externalGroups.Count
    $unresolvedSkus = [System.Collections.Generic.HashSet[string]]::new()
    $heavyLicensed = @($gaLicenseList | Where-Object {
        $isHeavy = $false
        foreach ($license in @($_['assignedLicenses'])) {
            if (-not $license) { continue }
            $skuId = [string]$license['skuId']
            if (-not $skuProductivityPlans.ContainsKey($skuId)) { [void]$unresolvedSkus.Add($skuId); continue }
            $disabled = @($license['disabledPlans'] | ForEach-Object { [string]$_ })
            if (@($skuProductivityPlans[$skuId] | Where-Object { $_ -notin $disabled }).Count -gt 0) { $isHeavy = $true }
        }
        $isHeavy
    })
    if ($unresolvedSkus.Count -gt 0) {
        # A license whose plans could not be read is unverified, not light.
        $gapParams = @{
            Source             = "service plans for $($unresolvedSkus.Count) license SKU(s) assigned to Global Administrators"
            Reason             = 'the SKU was not in the tenant subscribedSkus list'
            CheckId            = @('ENTRA-CLOUDADMIN-002')
            Status             = @('Pass')
            EvidenceSource     = '/v1.0/subscribedSkus'
            PermissionRequired = 'Organization.Read.All'
        }
        Register-EvidenceGap @gapParams
    }

    if ($heavyLicensed.Count -eq 0) {
        $settingParams = @{
            Category         = 'Admin Accounts'
            Setting          = 'Admin License Footprint'
            CurrentValue     = "No GA accounts have full productivity licenses$externalNote"
            RecommendedValue = 'Admins use minimal license (Entra P2 only)'
            Status           = 'Pass'
            CheckId          = 'ENTRA-CLOUDADMIN-002'
            Remediation      = 'No action needed.'
        }
        Add-Setting @settingParams
    }
    else {
        $names = ($heavyLicensed | ForEach-Object { $_['displayName'] } | Sort-Object) -join ', '
        $settingParams = @{
            Category         = 'Admin Accounts'
            Setting          = 'Admin License Footprint'
            CurrentValue     = "$($heavyLicensed.Count) GA with productivity license: $names$externalNote"
            RecommendedValue = 'Admins use minimal license (Entra P2 only)'
            Status           = 'Warning'
            CheckId          = 'ENTRA-CLOUDADMIN-002'
            Evidence         = [PSCustomObject]@{ LicensedAdmins = @($heavyLicensed | ForEach-Object { [PSCustomObject]@{ Id = $_['id']; DisplayName = $_['displayName'] } }) }
            EvidenceSource   = '/v1.0/directoryRoles/roleTemplateId={id}/members (assignedLicenses), /v1.0/subscribedSkus'
            Remediation      = 'Assign admin accounts minimal licenses (Entra ID P2). Do not assign E3/E5 productivity suites. Microsoft 365 admin center > Users > Active users > Licenses.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check admin license footprint: $_"
}

# ------------------------------------------------------------------
# 31. Entra Admin Center Access Restriction (CIS 5.1.2.4)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking Entra admin center access restriction..."
    # The user-settings toggle (restrictNonAdminUsers) only hides the portal UI and
    # is usually not returned by Graph. The enforceable control is a Conditional
    # Access policy that blocks the "Microsoft Admin Portals" app for everyone
    # except admin roles, so that policy is read too and counts as a Pass.
    $toggleValue = if ($authPolicy) { $authPolicy['restrictNonAdminUsers'] } else { $null }
    $portalPolicies = $null
    $portalCaError = $null
    try {
        $portalResp = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/identity/conditionalAccess/policies' -ErrorAction Stop
        $portalPolicies = @(if ($portalResp -and $portalResp['value']) { @($portalResp['value']) } else { @() })
    }
    catch {
        $portalCaError = $_.Exception.Message
    }

    $portalBlocks = @(foreach ($policy in @($portalPolicies)) {
        if (-not $policy) { continue }
        $cond = $policy['conditions']
        if (-not $cond -or -not $cond['applications'] -or -not $cond['users']) { continue }
        $apps = @($cond['applications']['includeApplications'])
        $grant = @(if ($policy['grantControls']) { $policy['grantControls']['builtInControls'] })
        $incUsers = @($cond['users']['includeUsers'])
        $excRoles = @($cond['users']['excludeRoles'] | Where-Object { $_ })
        if (($apps -contains 'MicrosoftAdminPortals') -and ($grant -contains 'block') -and
            ($incUsers -contains 'All') -and $excRoles.Count -gt 0) { $policy }
    })
    $enforced = @($portalBlocks | Where-Object { $_['state'] -eq 'enabled' })
    $reportOnly = @($portalBlocks | Where-Object { $_['state'] -eq 'enabledForReportingButNotEnforced' })

    if ($enforced.Count -gt 0 -or $toggleValue -eq $true) {
        $current = if ($enforced.Count -gt 0) {
            "Conditional Access blocks Microsoft Admin Portals for non-admins: $(@($enforced | ForEach-Object { $_['displayName'] }) -join ', ')"
        } else { 'Restrict access to Microsoft Entra admin center = Yes (UI only; no Conditional Access block)' }
        $status = 'Pass'
    }
    elseif ($null -ne $portalPolicies) {
        $current = if ($reportOnly.Count -gt 0) {
            "Admin portal block is report-only: $(@($reportOnly | ForEach-Object { $_['displayName'] }) -join ', ')"
        } else { 'No Conditional Access policy blocks Microsoft Admin Portals for non-admin users' }
        $status = 'Fail'
    }
    else { $status = $null }

    if ($status) {
        $settingParams = @{
            Category         = 'Access Control'
            Setting          = 'Entra Admin Center Restricted'
            CurrentValue     = $current
            RecommendedValue = 'Enabled Conditional Access policy: All users, excluding admin roles; app Microsoft Admin Portals; Block access'
            Status           = $status
            CheckId          = 'ENTRA-ADMIN-002'
            Remediation      = 'Entra admin center > Entra ID > Conditional Access > Policies > New policy: Users = All users, exclude directory roles that need admin access; Target resources = Microsoft Admin Portals; Grant = Block access; set to On. Also set Users > User settings > "Restrict access to Microsoft Entra admin center" to Yes.'
        }
        Add-Setting @settingParams
    }
    else {
        $gapParams = @{
            Source             = 'Authorization policy and Conditional Access policies'
            Reason             = "restrictNonAdminUsers was not returned and Conditional Access was not readable: $portalCaError"
            CheckId            = 'ENTRA-ADMIN-002'
            Category           = 'Access Control'
            SettingName        = @{ 'ENTRA-ADMIN-002' = 'Entra Admin Center Restricted' }
            EvidenceSource     = '/v1.0/policies/authorizationPolicy, /v1.0/identity/conditionalAccess/policies'
            PermissionRequired = 'Policy.Read.All'
        }
        Register-EvidenceGap @gapParams
    }
}
catch {
    Write-Warning "Could not check Entra admin center restriction: $_"
}

# ENTRA-ADMIN-003 (Emergency Access Accounts) removed in #888 — was a
# duplicate of ENTRA-BREAKGLASS-001 (Get-StrykerIncidentReadiness.ps1)
# with weaker detection (broader user-base search produced false positives;
# 003 reported "3 detected" on a tenant where only 1 user actually matched
# the heuristic). Single source of truth is now ENTRA-BREAKGLASS-001 with
# the canonical Microsoft + CIS threshold of 2 enabled break-glass accounts.

# ------------------------------------------------------------------
# 33. Admin MFA Method Strength (phishing-resistant required)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking admin MFA method strength..."
    $graphParams = @{
        Method      = 'GET'
        Uri         = "/v1.0/directoryRoles/roleTemplateId=$gaRoleTemplateId/members?`$select=id,displayName,userPrincipalName,accountEnabled"
        ErrorAction = 'Stop'
    }
    $adminMembers = Invoke-SafeGraphRequest -ExpectCollection @graphParams
    $adminList = @(if ($adminMembers -and $adminMembers['value']) { @($adminMembers['value']) } else { @() })
    $adminList = @(Join-PartnerRoleGroup -Member $adminList -PartnerGroup $partnerRoleGroups[$gaRoleTemplateId])
    # Evaluate the people who hold the role: expand role-assignable groups and leave
    # out service principals, which cannot register MFA (#1073).
    $externalGroups = [System.Collections.Generic.List[object]]::new()
    $adminList = @(Expand-RoleMemberUsers -Members $adminList -Select 'id,displayName,userPrincipalName,accountEnabled' -ExternalGroup $externalGroups |
        Where-Object { $_['@odata.type'] -ne '#microsoft.graph.servicePrincipal' })
    # Disabled admins cannot sign in, so they are out of MFA scope. Only an explicit
    # false counts; a missing value keeps the admin in scope.
    $disabledAdmins = @($adminList | Where-Object { $_['accountEnabled'] -eq $false })
    $adminList = @($adminList | Where-Object { $_['accountEnabled'] -ne $false })
    $disabledNote = if ($disabledAdmins.Count -gt 0) { "; $($disabledAdmins.Count) disabled admin(s) not evaluated" } else { '' }
    $disabledNote += Get-ExternalRoleGroupNote -Count $externalGroups.Count

    if ($adminList.Count -gt 0) {
        # Look up each admin rather than reading the whole registration report, which
        # pages past the request cap on large tenants (#1073, #1074).
        $adminMfa = [System.Collections.Generic.List[object]]::new()
        $notInReport = [System.Collections.Generic.List[object]]::new()
        foreach ($admin in $adminList) {
            # The report rejects $filter=id eq '...' with HTTP 400, so read the record by
            # id in the path. A 404 means the admin has no record; any other error stops
            # the check as before, with its collection warning kept.
            $lookupWarnings = $null
            $record = $null
            try {
                $graphParams = @{
                    Method          = 'GET'
                    Uri             = "/beta/reports/authenticationMethods/userRegistrationDetails/$($admin['id'])"
                    ErrorAction     = 'Stop'
                    WarningAction   = 'SilentlyContinue'
                    WarningVariable = 'lookupWarnings'
                }
                $record = Invoke-SafeGraphRequest @graphParams
            }
            catch {
                if (-not (Test-GraphNotFoundError -ErrorRecord $_)) {
                    foreach ($warning in @($lookupWarnings)) { Write-Warning "$warning" }
                    throw
                }
            }
            if ($record -and $record['id']) { $adminMfa.Add($record) } else { $notInReport.Add($admin) }
        }

        $phishingResistantMethods = @(
            'fido2'
            'fido2SecurityKey'
            'windowsHelloForBusiness'
            'x509CertificateMultiFactor'
            'passKeyDeviceBound'
            'passKeyDeviceBoundAuthenticator'
            'passKeyDeviceBoundWindowsHello'
        )

        $adminsWithoutPhishRes = @($adminMfa | Where-Object {
            $methods = @($_['methodsRegistered'])
            -not ($methods | Where-Object { $_ -in $phishingResistantMethods })
        })
        # An admin has MFA only when Entra reports them MFA capable: a strong method
        # registered AND allowed by the authentication methods policy. A registered
        # method the policy blocks cannot be used to sign in. Records without the flag
        # fall back to isMfaRegistered.
        $adminsNoMfa = @($adminMfa | Where-Object {
            if ($null -ne $_['isMfaCapable']) { -not $_['isMfaCapable'] } else { -not $_['isMfaRegistered'] }
        })

        # A Pass needs every admin to have been evaluated (#1073).
        $missingNames = ($notInReport | ForEach-Object { if ($_['displayName']) { $_['displayName'] } else { $_['userPrincipalName'] } }) -join ', '
        $adminMfaEvidence = [PSCustomObject]@{
            Admins      = @($adminMfa | ForEach-Object { [PSCustomObject]@{ Id = $_['id']; UserPrincipalName = $_['userPrincipalName']; MfaCapable = $_['isMfaCapable']; Methods = @($_['methodsRegistered'] | Where-Object { $_ }) } })
            NotInReport = @($notInReport | ForEach-Object { [PSCustomObject]@{ Id = $_['id']; UserPrincipalName = $_['userPrincipalName'] } })
        }
        $adminMfaSource = '/v1.0/directoryRoles, /beta/reports/authenticationMethods/userRegistrationDetails'
        $coverageNote = if ($notInReport.Count -gt 0) { "; $($notInReport.Count) admin(s) not in the MFA registration report: $missingNames" } else { '' }

        if ($adminsNoMfa.Count -gt 0) {
            $names = ($adminsNoMfa | ForEach-Object { $_['userDisplayName'] }) -join ', '
            $settingParams = @{
                Category         = 'Admin Accounts'
                Setting          = 'Admin MFA Method Strength'
                CurrentValue     = "$($adminsNoMfa.Count) admin(s) without MFA: $names$coverageNote$disabledNote"
                RecommendedValue = 'All admins use phishing-resistant MFA'
                Status           = 'Fail'
                CheckId          = 'ENTRA-ADMIN-004'
                Evidence         = $adminMfaEvidence
                EvidenceSource   = $adminMfaSource
                Remediation      = 'Enroll all Global Administrators in phishing-resistant MFA (FIDO2, Windows Hello for Business, or certificate-based). Entra admin center > Entra ID > Authentication methods > Policies.'
            }
            Add-Setting @settingParams
        }
        elseif ($adminsWithoutPhishRes.Count -gt 0) {
            $names = ($adminsWithoutPhishRes | ForEach-Object { $_['userDisplayName'] }) -join ', '
            $settingParams = @{
                Category         = 'Admin Accounts'
                Setting          = 'Admin MFA Method Strength'
                CurrentValue     = "$($adminsWithoutPhishRes.Count) admin(s) without phishing-resistant MFA: $names$coverageNote$disabledNote"
                RecommendedValue = 'All admins use phishing-resistant MFA'
                Status           = 'Warning'
                CheckId          = 'ENTRA-ADMIN-004'
                Evidence         = $adminMfaEvidence
                EvidenceSource   = $adminMfaSource
                Remediation      = 'Upgrade admin MFA to phishing-resistant methods (FIDO2, Windows Hello for Business, or certificate-based). Standard MFA (push/TOTP) is vulnerable to adversary-in-the-middle attacks. Entra admin center > Entra ID > Authentication methods > Policies.'
            }
            Add-Setting @settingParams
        }
        elseif ($notInReport.Count -gt 0 -or $externalGroups.Count -gt 0) {
            $reviewValue = if ($notInReport.Count -gt 0) { "$($adminMfa.Count) of $($adminList.Count) admin(s) evaluated; $($notInReport.Count) not in the MFA registration report: $missingNames" }
                           else { "All $($adminMfa.Count) admin(s) in this tenant have phishing-resistant MFA" }
            $reviewSteps = @(
                if ($notInReport.Count -gt 0) { 'Check the listed Global Administrators in Entra admin center > Entra ID > Authentication methods > User registration details, and confirm each uses phishing-resistant MFA (FIDO2, Windows Hello for Business, or certificate-based).' }
                if ($externalGroups.Count -gt 0) { 'Ask the partner whose group holds Global Administrator to confirm that its members use phishing-resistant MFA.' }
            )
            $settingParams = @{
                Category         = 'Admin Accounts'
                Setting          = 'Admin MFA Method Strength'
                CurrentValue     = "$reviewValue$disabledNote"
                RecommendedValue = 'All admins use phishing-resistant MFA'
                Status           = 'Review'
                CheckId          = 'ENTRA-ADMIN-004'
                Evidence         = $adminMfaEvidence
                EvidenceSource   = $adminMfaSource
                Remediation      = $reviewSteps -join ' '
            }
            Add-Setting @settingParams
        }
        else {
            $settingParams = @{
                Category         = 'Admin Accounts'
                Setting          = 'Admin MFA Method Strength'
                CurrentValue     = "All $($adminMfa.Count) admin(s) have phishing-resistant MFA$disabledNote"
                RecommendedValue = 'All admins use phishing-resistant MFA'
                Status           = 'Pass'
                CheckId          = 'ENTRA-ADMIN-004'
                Evidence         = $adminMfaEvidence
                EvidenceSource   = $adminMfaSource
                Remediation      = 'No action needed.'
            }
            Add-Setting @settingParams
        }
    }
    else {
        # Every tenant has a Global Administrator, so an empty list means the
        # role could not be read, not that no admin lacks MFA (#1048).
        $gapParams = @{
            Source             = 'Global Administrator role members'
            Reason             = if ($disabledAdmins.Count -gt 0) { 'the role holds only disabled accounts' } elseif ($externalGroups.Count -gt 0) { 'only groups from another tenant hold the role' } else { 'the role returned no members' }
            CheckId            = @('ENTRA-ADMIN-004')
            Category           = 'Admin Accounts'
            SettingName        = @{ 'ENTRA-ADMIN-004' = 'Admin MFA Method Strength' }
            EvidenceSource     = "/v1.0/directoryRoles/roleTemplateId=$gaRoleTemplateId/members"
            PermissionRequired = 'RoleManagement.Read.Directory'
        }
        Register-EvidenceGap @gapParams
    }
}
catch {
    Write-Warning "Could not check admin MFA method strength: $_"
    # Without a row the check would vanish from the report and the score (#1049).
    $gapParams = @{
        Source             = 'Global Administrator MFA registration'
        Reason             = "$_"
        CheckId            = @('ENTRA-ADMIN-004')
        Category           = 'Admin Accounts'
        SettingName        = @{ 'ENTRA-ADMIN-004' = 'Admin MFA Method Strength' }
        EvidenceSource     = '/beta/reports/authenticationMethods/userRegistrationDetails'
        PermissionRequired = 'AuditLog.Read.All'
    }
    Register-EvidenceGap @gapParams
}

# ------------------------------------------------------------------
# 34. Privileged groups, hybrid admins and emergency access monitoring
#     (ENTRA-GROUP-004/005, ENTRA-HYBRID-002, ENTRA-BREAKGLASS-002, #1123)
#     Privileged contexts are Tier-0/1 directory roles (controls/role-tiers.json,
#     active members plus PIM-eligible principals) and Conditional Access
#     policies that are not turned off.
# ------------------------------------------------------------------
$privTierRoles = [ordered]@{}
try {
    $roleTiersPath = Join-Path -Path $PSScriptRoot -ChildPath '../controls/role-tiers.json'
    $roleTiers = Get-Content -Path $roleTiersPath -Raw -ErrorAction Stop | ConvertFrom-Json
    foreach ($tierName in @('0', '1')) {
        foreach ($roleProp in $roleTiers.tiers.$tierName.roles.PSObject.Properties) { $privTierRoles[$roleProp.Name] = $roleProp.Value }
    }
}
catch {
    Write-Warning "Could not load role tiers: $_"
}

# Profile attributes that User or Groups administrators, or an HR sync, can
# change; a dynamic rule on them lets a lower-tier identity move people
# in or out of a privileged group.
$editableRuleAttribute = '(?i)user\.(department|jobTitle|companyName|officeLocation|physicalDeliveryOfficeName|city|state|country|streetAddress|postalCode|usageLocation|displayName|givenName|surname|mobile|telephoneNumber|facsimileTelephoneNumber|employeeType|employeeOrgData|mail|mailNickname|otherMails|proxyAddresses|preferredLanguage|extensionAttribute\d+|extension_\w+)\b'

# --- Tier-0/1 role holders -------------------------------------------------
$privRoleUsers = @{}           # user id -> @{ User; Roles }
$privRoleGroupIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$privPartnerGroups = [System.Collections.Generic.List[object]]::new()
$privUnreadable = [System.Collections.Generic.List[object]]::new()
$privRoleError = $null
$userSelect = 'id,displayName,userPrincipalName,onPremisesSyncEnabled'
$addPrivUser = {
    param($user, [string]$roleName)
    $userId = [string]$user['id']
    if (-not $userId) { return }
    if (-not $privRoleUsers.ContainsKey($userId)) { $privRoleUsers[$userId] = @{ User = $user; Roles = [System.Collections.Generic.List[string]]::new() } }
    if (-not $privRoleUsers[$userId].Roles.Contains($roleName)) { $privRoleUsers[$userId].Roles.Add($roleName) }
}
try {
    foreach ($roleId in $privTierRoles.Keys) {
        $roleName = $privTierRoles[$roleId]
        $members = @()
        try {
            $resp = Invoke-SafeGraphRequest -ExpectCollection -NotFoundOk -Method GET -Uri "/v1.0/directoryRoles/roleTemplateId=$roleId/members?`$select=$userSelect" -ErrorAction Stop
            $members = @(if ($resp -and $resp['value']) { @($resp['value']) } else { @() })
        }
        catch {
            # A role nobody has been given is not activated and returns 404.
            if (-not (Test-GraphNotFoundError -ErrorRecord $_)) { throw }
        }
        $members = @(Join-PartnerRoleGroup -Member $members -PartnerGroup $partnerRoleGroups[[string]$roleId])
        foreach ($member in $members) {
            if ($member['@odata.type'] -eq '#microsoft.graph.group') { [void]$privRoleGroupIds.Add([string]$member['id']) }
        }
        foreach ($user in @(Expand-RoleMemberUsers -Members $members -Select $userSelect -ExternalGroup $privPartnerGroups)) {
            if ($user['@odata.type'] -and $user['@odata.type'] -ne '#microsoft.graph.user') { continue }
            & $addPrivUser -user $user -roleName $roleName
        }
    }

    if ($hasPimLicense) {
        $eligible = @()
        try {
            $resp = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/roleManagement/directory/roleEligibilitySchedules' -ErrorAction Stop
            $eligible = @(if ($resp -and $resp['value']) { @($resp['value']) } else { @() })
        }
        catch {
            Write-Warning "Could not read PIM eligibility for Tier-0/1 roles: $($_.Exception.Message)"
        }
        foreach ($schedule in $eligible) {
            $roleName = $privTierRoles[[string]$schedule['roleDefinitionId']]
            $principalId = [string]$schedule['principalId']
            if (-not $roleName -or -not $principalId) { continue }
            if ($privRoleUsers.ContainsKey($principalId)) { & $addPrivUser -user $privRoleUsers[$principalId].User -roleName $roleName; continue }
            if ($privRoleGroupIds.Contains($principalId)) { continue }
            $principal = $null
            try {
                $principal = Invoke-SafeGraphRequest -NotFoundOk -Method GET -Uri "/v1.0/users/$principalId`?`$select=$userSelect" -ErrorAction Stop
            }
            catch {
                if (-not (Test-GraphNotFoundError -ErrorRecord $_)) { throw }
            }
            if ($principal -and $principal['id']) {
                & $addPrivUser -user $principal -roleName $roleName
            }
            else {
                # Not a user: an eligible role-assignable group. A service principal or a
                # partner's group returns 404 and is not in scope for any of these checks.
                $groupMember = @{ id = $principalId; '@odata.type' = '#microsoft.graph.group' }
                $groupUsers = @(Expand-RoleMemberUsers -Members @($groupMember) -Select $userSelect -ExternalGroup $privUnreadable)
                [void]$privRoleGroupIds.Add($principalId)
                foreach ($user in $groupUsers) { & $addPrivUser -user $user -roleName $roleName }
            }
        }
    }
}
catch {
    $privRoleError = $_.Exception.Message
    Write-Warning "Could not enumerate Tier-0/1 role holders: $privRoleError"
}
# The group checks below cover groups in this tenant only.
foreach ($group in @($privPartnerGroups) + @($privUnreadable)) { [void]$privRoleGroupIds.Remove([string]$group['id']) }
$privPartnerNote = Get-ExternalRoleGroupNote -Count @($privPartnerGroups | ForEach-Object { [string]$_['id'] } | Select-Object -Unique).Count -Role 'a Tier-0/1 role'

# --- Conditional Access group references ----------------------------------
$caGroupIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$caExcludedGroupIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$caExcludedUserIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$caEnabledPolicies = [System.Collections.Generic.List[object]]::new()
$caError = $null
try {
    $caResp = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/identity/conditionalAccess/policies' -ErrorAction Stop
    foreach ($policy in @(if ($caResp -and $caResp['value']) { @($caResp['value']) } else { @() })) {
        if ($policy['state'] -eq 'disabled') { continue }
        $users = if ($policy['conditions']) { $policy['conditions']['users'] } else { $null }
        if (-not $users) { continue }
        foreach ($id in @($users['includeGroups'])) { if ($id) { [void]$caGroupIds.Add([string]$id) } }
        foreach ($id in @($users['excludeGroups'])) { if ($id) { [void]$caGroupIds.Add([string]$id); [void]$caExcludedGroupIds.Add([string]$id) } }
        if ($policy['state'] -eq 'enabled') {
            $caEnabledPolicies.Add($policy)
            foreach ($id in @($users['excludeUsers'])) { if ($id) { [void]$caExcludedUserIds.Add([string]$id) } }
        }
    }
}
catch {
    $caError = $_.Exception.Message
    Write-Warning "Could not read Conditional Access policies for privileged group checks: $caError"
}

# --- Group details ---------------------------------------------------------
$privGroups = @{}
$groupReadError = $null
foreach ($groupId in @(@($privRoleGroupIds) + @($caGroupIds) | Select-Object -Unique)) {
    try {
        $group = Invoke-SafeGraphRequest -NotFoundOk -Method GET -Uri "/v1.0/groups/$groupId`?`$select=id,displayName,groupTypes,membershipRule,isAssignableToRole" -ErrorAction Stop
        if ($group -and $group['id']) { $privGroups[[string]$groupId] = $group }
    }
    catch {
        if (-not (Test-GraphNotFoundError -ErrorRecord $_)) { $groupReadError = $_.Exception.Message }
    }
}
$groupScopeNote = "$($privGroups.Count) group(s) checked ($($privRoleGroupIds.Count) holding Tier-0/1 roles, $($caGroupIds.Count) in Conditional Access)"
$groupGap = @(
    if ($privRoleError) { "role holders not readable: $privRoleError" }
    if ($caError) { "Conditional Access not readable: $caError" }
    if ($groupReadError) { "group details not readable: $groupReadError" }
)
if ($groupGap.Count -gt 0) {
    # A group found failing is still a finding; a Pass becomes Unknown (#1048).
    $gapParams = @{
        Source             = 'Privileged role holders, Conditional Access policies or groups'
        Reason             = $groupGap -join '; '
        CheckId            = @('ENTRA-GROUP-004', 'ENTRA-GROUP-005')
        Status             = @('Pass')
        Category           = 'Privileged Groups'
        EvidenceSource     = '/v1.0/directoryRoles, /v1.0/identity/conditionalAccess/policies, /v1.0/groups'
        PermissionRequired = 'RoleManagement.Read.Directory, Policy.Read.All, Group.Read.All'
    }
    Register-EvidenceGap @gapParams
}

# ENTRA-GROUP-004 -- dynamic privileged groups driven by editable attributes
$dynamicRisk = @($privGroups.Values | Where-Object {
    @($_['groupTypes']) -contains 'DynamicMembership' -and [string]$_['membershipRule'] -match $editableRuleAttribute
} | Sort-Object { $_['displayName'] })
$g4Status = if ($dynamicRisk.Count -gt 0) { 'Fail' } else { 'Pass' }
$g4Value = if ($dynamicRisk.Count -gt 0) {
    "$($dynamicRisk.Count) dynamic group(s) use editable attributes: " + (($dynamicRisk | ForEach-Object {
        $attrs = @([regex]::Matches([string]$_['membershipRule'], $editableRuleAttribute) | ForEach-Object { $_.Value } | Select-Object -Unique) -join ', '
        "$($_['displayName']) ($attrs)"
    }) -join '; ')
}
else { "None of $groupScopeNote" }
if ($groupGap.Count -gt 0) { $g4Value += " [$($groupGap -join '; ')]" }
$settingParams = @{
    Category         = 'Privileged Groups'
    Setting          = 'Dynamic Privileged Groups Use Editable Attributes'
    CurrentValue     = $g4Value
    RecommendedValue = 'No dynamic group in a privileged role or Conditional Access policy uses an editable profile attribute'
    Status           = $g4Status
    CheckId          = 'ENTRA-GROUP-004'
    Remediation      = 'Convert the group to assigned membership, or rewrite its rule on attributes only Tier-0 admins or your HR source can set. Entra admin center > Entra ID > Groups > select group > Dynamic membership rules.'
}
Add-Setting @settingParams

# ENTRA-GROUP-005 -- sensitive groups without role-assignable protection
$sensitiveIds = @(@($privRoleGroupIds) + @($caExcludedGroupIds) | Select-Object -Unique)
$unprotected = @($sensitiveIds | Where-Object { $privGroups.ContainsKey([string]$_) -and $privGroups[[string]$_]['isAssignableToRole'] -ne $true } |
    ForEach-Object { $privGroups[[string]$_] } | Sort-Object { $_['displayName'] })
$g5Status = if ($unprotected.Count -gt 0) { 'Fail' } else { 'Pass' }
$g5Value = if ($unprotected.Count -gt 0) {
    "$($unprotected.Count) of $($sensitiveIds.Count) sensitive group(s) not role-assignable: " + (($unprotected | ForEach-Object { $_['displayName'] }) -join ', ')
}
elseif ($sensitiveIds.Count -eq 0) { 'No groups hold Tier-0/1 roles or are excluded from Conditional Access' }
else { "All $($sensitiveIds.Count) sensitive group(s) are role-assignable" }
if ($groupGap.Count -gt 0) { $g5Value += " [$($groupGap -join '; ')]" }
$settingParams = @{
    Category         = 'Privileged Groups'
    Setting          = 'Sensitive Groups Are Role-Assignable'
    CurrentValue     = $g5Value
    RecommendedValue = 'Groups excluded from Conditional Access or holding Tier-0/1 roles are role-assignable'
    Status           = $g5Status
    CheckId          = 'ENTRA-GROUP-005'
    Remediation      = 'Role-assignable groups can only be managed by Privileged Role Administrators, so Groups and User administrators cannot add themselves to a Conditional Access exclusion. The flag is set at creation: create a new group with "Microsoft Entra roles can be assigned to the group" on, move the members, and update the policies that reference the old group.'
}
Add-Setting @settingParams

# ENTRA-HYBRID-002 -- synced accounts holding Tier-0/1 roles. If some roles could
# not be read, a synced holder already found still fails; a Pass becomes Unknown.
if ($privRoleError) {
    $gapParams = @{
        Source             = 'Tier-0/1 role holders'
        Reason             = $privRoleError
        CheckId            = @('ENTRA-HYBRID-002')
        Status             = @('Pass')
        Category           = 'Admin Accounts'
        SettingName        = @{ 'ENTRA-HYBRID-002' = 'Synced Accounts in Tier-0/1 Roles' }
        EvidenceSource     = '/v1.0/directoryRoles/roleTemplateId={id}/members'
        PermissionRequired = 'RoleManagement.Read.Directory'
    }
    Register-EvidenceGap @gapParams
}
# The account that runs directory sync holds only this role. It is not an administrator, and
# taking the role away stops the sync, so it gets its own result below (#1446).
$syncRoleName = 'Directory Synchronization Accounts'
$syncServiceAccounts = @($privRoleUsers.Values | Where-Object { $_.Roles.Count -eq 1 -and $_.Roles[0] -eq $syncRoleName } | Sort-Object { [string]$_.User['userPrincipalName'] })
$privAdmins = @($privRoleUsers.Values | Where-Object { $_.Roles.Count -ne 1 -or $_.Roles[0] -ne $syncRoleName })
$syncedPriv = @($privAdmins | Where-Object { $_.User['onPremisesSyncEnabled'] -eq $true } | Sort-Object { $_.User['displayName'] })
$settingParams = @{
    Category         = 'Admin Accounts'
    Setting          = 'Synced Accounts in Tier-0/1 Roles'
    CurrentValue     = if ($syncedPriv.Count -gt 0) {
        "$($syncedPriv.Count) synced: " + (($syncedPriv | ForEach-Object { "$($_.User['displayName']) ($($_.Roles -join ', '))" }) -join '; ')
    } else { "All $($privAdmins.Count) Tier-0/1 role holder(s) are cloud-only$privPartnerNote" }
    RecommendedValue = 'No on-premises synced account holds a Tier-0 or Tier-1 role'
    Status           = if ($syncedPriv.Count -gt 0) { 'Fail' } else { 'Pass' }
    CheckId          = 'ENTRA-HYBRID-002'
    Evidence         = [PSCustomObject]@{ SyncedAdmins = @($syncedPriv | ForEach-Object { [PSCustomObject]@{ Id = $_.User['id']; DisplayName = $_.User['displayName']; UserPrincipalName = $_.User['userPrincipalName']; Roles = $_.Roles.ToArray() } }) }
    EvidenceSource   = '/v1.0/directoryRoles/roleTemplateId={id}/members (onPremisesSyncEnabled)'
    Remediation      = if ($syncedPriv.Count -gt 0) {
        'Give each admin a cloud-only account for the role and remove the role from the synced account, so a compromise of Active Directory cannot reach Entra privilege. Entra admin center > Entra ID > Roles & admins.'
    } else { 'No action needed.' }
}
Add-Setting @settingParams

# Newer versions of Entra Connect sign in with an app registration, which leaves the old
# sync account behind: enabled, with a password that never changes, and unused (#1446).
if ($syncServiceAccounts.Count) {
    $syncUnusedDays = 30
    $syncRows = @(foreach ($account in $syncServiceAccounts) {
        $detail = $null
        try {
            $graphParams = @{
                Method        = 'GET'
                Uri           = "/v1.0/users/$($account.User['id'])?`$select=id,accountEnabled,signInActivity"
                ErrorAction   = 'Stop'
                WarningAction = 'SilentlyContinue'
            }
            $detail = Invoke-SafeGraphRequest @graphParams
        }
        catch { Write-Verbose "Could not read the sign-in activity of a directory sync account: $_" }
        $activity = if ($detail) { $detail['signInActivity'] }
        $lastUse = @($activity.lastSignInDateTime, $activity.lastNonInteractiveSignInDateTime | Where-Object { $_ } |
            ForEach-Object { ([datetime]$_).ToUniversalTime() } | Sort-Object -Descending) | Select-Object -First 1
        $state = if (-not $detail -or ($detail['accountEnabled'] -ne $false -and -not $lastUse)) { 'NotRead' }
                 elseif ($detail['accountEnabled'] -eq $false) { 'Disabled' }
                 elseif ($lastUse -lt [datetime]::UtcNow.AddDays(-$syncUnusedDays)) { 'Unused' }
                 else { 'InUse' }
        $stateText = switch ($state) {
            'NotRead'  { 'last sign-in not available' }
            'Disabled' { 'disabled' }
            'Unused'   { "enabled, last sign-in $($lastUse.ToString('yyyy-MM-dd'))" }
            default    { 'in use' }
        }
        [PSCustomObject]@{ Id = [string]$account.User['id']; UserPrincipalName = [string]$account.User['userPrincipalName']; State = $state; LastSignIn = if ($lastUse) { $lastUse.ToString('yyyy-MM-dd') } else { '' }; Text = $stateText }
    })
    $settingParams = @{
        Category           = 'Admin Accounts'
        Setting            = 'Directory Sync Accounts No Longer Used'
        CurrentValue       = @($syncRows | ForEach-Object { "$($_.UserPrincipalName) ($($_.Text))" }) -join '; '
        RecommendedValue   = 'Every enabled directory sync account is in use'
        Status             = if ($syncRows.State -contains 'Unused') { 'Warning' } elseif ($syncRows.State -contains 'NotRead') { 'Unknown' } else { 'Pass' }
        CheckId            = 'ENTRA-HYBRID-002'
        Evidence           = [PSCustomObject]@{ SyncAccounts = @($syncRows | Select-Object -Property Id, UserPrincipalName, State, LastSignIn) }
        EvidenceSource     = '/v1.0/users/{id} (accountEnabled, signInActivity)'
        PermissionRequired = 'AuditLog.Read.All'
        Remediation        = if ($syncRows.State -contains 'Unused') {
            'Look up in Entra Connect which account or app registration the sync signs in with. Block sign-in for an account it no longer uses, confirm that the next syncs succeed, then delete the account. Do not remove the account that runs the sync.'
        } else { 'No action needed.' }
    }
    Add-Setting @settingParams
}

# ENTRA-BREAKGLASS-002 -- emergency access sign-in monitoring. Sentinel and Azure
# Monitor alert rules are not visible to Graph, so this is always Review; it names
# the accounts and their last sign-in so the reviewer knows what to look for.
$gaHolders = @($privRoleUsers.Values | Where-Object { $_.Roles -contains 'Global Administrator' } | ForEach-Object { $_.User } | Sort-Object { [string]$_['userPrincipalName'] })
$breakGlass = @(Get-BreakGlassAccounts -Users $gaHolders)
if ($breakGlass.Count -eq 0 -and $caExcludedUserIds.Count -gt 0) {
    # Same rule as ENTRA-BREAKGLASS-001: one exclusion is not enough (#1315)
    $bgCandidates = @($gaHolders | Where-Object { $caExcludedUserIds.Contains([string]$_['id']) } |
        ForEach-Object { [PSCustomObject]@{ Id = $_['id']; DisplayName = $_['displayName']; UserPrincipalName = $_['userPrincipalName'] } })
    if ($bgCandidates.Count -gt 0) {
        $bgDetail = Get-DirectoryUserDetail -UserId @($bgCandidates | ForEach-Object { [string]$_.Id })
        $bgIds = @(Get-EmergencyAccessAccount -Account $bgCandidates -Policy $caEnabledPolicies -Detail $bgDetail | ForEach-Object { $_.Id })
        $breakGlass = @($gaHolders | Where-Object { [string]$_['id'] -in $bgIds })
    }
}
if ($breakGlass.Count -eq 0) {
    $bgValue = if ($privRoleError) { "Error: $privRoleError" } else { 'No emergency access account identified among Global Administrators' }
}
else {
    $bgDetails = foreach ($account in $breakGlass) {
        $lastSignIn = 'last sign-in unknown'
        try {
            # Best-effort detail for a row that is always Review: a failed or empty
            # read leaves 'last sign-in unknown' and must not mark the whole Entra
            # collector incomplete. On the lab tenant this read returned no body on
            # every run, which logged 'GraphCollectionIncomplete: null response.'
            $graphParams = @{
                Method        = 'GET'
                Uri           = "/v1.0/users/$($account['id'])?`$select=id,signInActivity"
                ErrorAction   = 'Stop'
                WarningAction = 'SilentlyContinue'
            }
            $activity = Invoke-SafeGraphRequest @graphParams
            $signIn = if ($activity) { $activity['signInActivity'] } else { $null }
            $last = if ($signIn) { $signIn['lastSignInDateTime'] } else { $null }
            $lastSignIn = if ($last) { 'last sign-in ' + ([datetime]$last).ToUniversalTime().ToString('yyyy-MM-dd') } elseif ($signIn) { 'no sign-in recorded' } else { $lastSignIn }
        }
        catch {
            Write-Verbose "Could not read sign-in activity for $($account['displayName']): $_"
        }
        "$($account['displayName']) ($lastSignIn)"
    }
    $bgValue = "$($breakGlass.Count) emergency access account(s): $($bgDetails -join '; '). Alert rules are not readable through Graph."
}
$settingParams = @{
    Category         = 'Emergency Access'
    Setting          = 'Emergency Access Sign-In Monitoring'
    CurrentValue     = $bgValue
    RecommendedValue = 'An alert fires on every sign-in by each emergency access account'
    Status           = 'Review'
    CheckId          = 'ENTRA-BREAKGLASS-002'
    Remediation      = 'Send Entra sign-in logs to a Log Analytics workspace (Entra admin center > Entra ID > Monitoring & health > Diagnostic settings) and create a Microsoft Sentinel or Azure Monitor alert, or a Defender XDR custom detection, for any sign-in by the emergency access accounts. Confirm a recent test sign-in raised the alert.'
}
Add-Setting @settingParams
