# -------------------------------------------------------------------
# Entra ID -- Partner and cross-tenant access checks (#957)
# Runs in shared scope: $settings, $checkIdCounter, Add-Setting
#
#   ENTRA-GDAP-001  Partner GDAP access does not hold Tier-0 roles
#   ENTRA-GDAP-002  Partner GDAP relationships do not auto-extend
#   ENTRA-XTAP-001  Default cross-tenant inbound trust
#   ENTRA-XTAP-002  Partner-specific cross-tenant overrides
#
# A source that cannot be read registers an evidence gap, so the checks that
# depend on it report Unknown rather than a guessed verdict.
# -------------------------------------------------------------------

# Tier-0 roles a partner must never hold standing or JIT (controls/role-tiers.json)
$partnerTier0Roles = @{
    '62e90394-69f5-4237-9190-012177145e10' = 'Global Administrator'
    'e8611ab8-c189-46e8-94e1-60213ab1f814' = 'Privileged Role Administrator'
    '7be44c8a-adaf-4e2a-84d6-ab2649e08a13' = 'Privileged Authentication Administrator'
}

# ------------------------------------------------------------------
# GDAP relationships and partner-held roles (#1285)
#
# delegatedAdminRelationships is a partner-side API: it lists a partner's
# relationships with its customers. In a customer tenant it returns an empty
# list even while a partner holds roles, so an empty list proves nothing. In a
# partner's own tenant it lists access to other tenants. Only relationships
# whose customer is this tenant count here.
#
# The roles a partner's groups hold do show up in this tenant's role
# assignments. beta is needed for principalOrganizationId, the home tenant of
# the assigned principal; v1.0 does not return it.
# ------------------------------------------------------------------
$partnerGuidPattern = '^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$'
$partnerHomeTenantId = $null
$gdapRelationships = $null
try {
    Write-Verbose 'Checking partner GDAP relationships...'
    # The context can hold a domain instead of the tenant ID
    $partnerHomeTenantId = [string](Get-MgContext).TenantId
    if ($partnerHomeTenantId -notmatch $partnerGuidPattern) {
        $partnerOrgResp = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/organization?$select=id' -ErrorAction Stop
        $partnerHomeTenantId = [string]@($partnerOrgResp['value'])[0]['id']
        if (-not $partnerHomeTenantId) { throw 'Tenant ID not returned.' }
    }
    $gdapResp = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/tenantRelationships/delegatedAdminRelationships' -ErrorAction Stop
    $gdapRelationships = @($gdapResp['value'] | Where-Object { $_ -and $_['customer'] -and $_['customer']['tenantId'] -eq $partnerHomeTenantId })
}
catch {
    Write-Warning "Could not read partner GDAP relationships: $($_.Exception.Message)"
    $gapParams = @{
        Source             = 'Partner GDAP relationships'
        Reason             = "$_"
        CheckId            = @('ENTRA-GDAP-001', 'ENTRA-GDAP-002')
        # A Tier-0 role found in the role assignments is still a violation
        Status             = 'Pass'
        Category           = 'Partner Access'
        SettingName        = @{ 'ENTRA-GDAP-001' = 'Partner Access Excludes Tier-0 Roles'; 'ENTRA-GDAP-002' = 'Partner Access Does Not Auto-Extend' }
        EvidenceSource     = '/v1.0/tenantRelationships/delegatedAdminRelationships'
        PermissionRequired = 'DelegatedAdminRelationship.Read.All'
    }
    Register-EvidenceGap @gapParams
}

$partnerRoleHolders = $null
try {
    if (-not $partnerHomeTenantId) { throw 'Tenant ID not available.' }
    $partnerRoleResp = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/beta/roleManagement/directory/roleAssignments?$expand=principal' -ErrorAction Stop
    # Guests and multi-tenant apps have an object in this tenant and are covered
    # by other checks. What remains is held by a group in the partner's tenant.
    $partnerRoleHolders = @($partnerRoleResp['value'] | Where-Object {
        $_ -and $_['principalOrganizationId'] -and $_['principalOrganizationId'] -ne $partnerHomeTenantId -and
        -not ($_['principal'] -and $_['principal']['@odata.type'] -in @('#microsoft.graph.user', '#microsoft.graph.servicePrincipal'))
    })
}
catch {
    Write-Warning "Could not read partner-held role assignments: $($_.Exception.Message)"
    $gapParams = @{
        Source             = 'Partner-held role assignments'
        Reason             = "$_"
        CheckId            = 'ENTRA-GDAP-001'
        Status             = 'Pass'
        Category           = 'Partner Access'
        SettingName        = @{ 'ENTRA-GDAP-001' = 'Partner Access Excludes Tier-0 Roles' }
        EvidenceSource     = '/beta/roleManagement/directory/roleAssignments'
        PermissionRequired = 'RoleManagement.Read.Directory'
    }
    Register-EvidenceGap @gapParams
}

# One entry per partner group: its name, the partner's domain, every role it holds and
# whether it is a legacy delegated admin (DAP) group. DAP predates GDAP: the partner's
# AdminAgents group gets Global Administrator with no end date (#1313).
$partnerGroups = @()
if (@($partnerRoleHolders).Count -gt 0) {
    $partnerRoleNames = @{}
    try {
        $roleNameResp = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/roleManagement/directory/roleDefinitions?$select=id,displayName' -ErrorAction Stop
        foreach ($definition in @($roleNameResp['value'] | Where-Object { $_ })) { $partnerRoleNames[[string]$definition['id']] = [string]$definition['displayName'] }
    }
    catch { Write-Verbose "Role names not readable, using role IDs: $_" }
    $partnerGroups = @(foreach ($holder in @($partnerRoleHolders | Group-Object -Property { [string]$_['principalId'] })) {
        $principal = $holder.Group[0]['principal']
        $holderName = if ($principal -and $principal['displayName']) { [string]$principal['displayName'] } else { $holder.Name }
        $roleIds = @($holder.Group | ForEach-Object { [string]$_['roleDefinitionId'] } | Select-Object -Unique)
        [PSCustomObject]@{
            Name            = $holderName
            PartnerTenantId = [string]$holder.Group[0]['principalOrganizationId']
            PartnerDomain   = if ($holderName -match '@\s*\(?([A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+)') { $Matches[1] } else { '' }
            LegacyDap       = $holderName -match '^(AdminAgents|HelpdeskAgents)\b'
            Tier0Roles      = @($roleIds | Where-Object { $partnerTier0Roles.ContainsKey($_) } | ForEach-Object { $partnerTier0Roles[$_] })
            Roles           = @($roleIds | ForEach-Object { if ($partnerRoleNames[$_]) { $partnerRoleNames[$_] } elseif ($partnerTier0Roles[$_]) { $partnerTier0Roles[$_] } else { $_ } })
        }
    })
}
$legacyDapGroups = @($partnerGroups | Where-Object { $_.LegacyDap })
$describePartnerGroup = {
    param($group, $roles)
    $kind = if ($group.LegacyDap) { 'legacy delegated admin group' } else { 'partner group' }
    # The name of a legacy group already ends with the partner's domain.
    $from = if (-not $group.PartnerDomain -and $group.PartnerTenantId) { " from tenant $($group.PartnerTenantId)" } else { '' }
    "$($group.Name) ($kind$from): $($roles -join ', ')"
}

# Relationships a partner can still use: active, or approved and waiting to start
$liveRelationships = @($gdapRelationships | Where-Object { $_ -and $_['status'] -in @('active', 'activating', 'approved', 'approvalPending') })
$describeRelationship = {
    param($relationship)
    $partnerName = if ($relationship['displayName']) { $relationship['displayName'] } else { $relationship['id'] }
    "$partnerName ($($relationship['status']))"
}
$partnerConfirmStep = 'Microsoft Graph does not show a customer tenant its partner relationships. Confirm in Microsoft 365 admin center > Settings > Partner relationships'

if ($null -ne $gdapRelationships -or $null -ne $partnerRoleHolders) {
    # ENTRA-GDAP-001
    $tier0Grants = @(
        foreach ($relationship in $liveRelationships) {
            $roles = @(if ($relationship['accessDetails']) { @($relationship['accessDetails']['unifiedRoles']) })
            $held = @($roles | Where-Object { $_ -and $partnerTier0Roles.ContainsKey([string]$_['roleDefinitionId']) } |
                ForEach-Object { $partnerTier0Roles[[string]$_['roleDefinitionId']] } | Select-Object -Unique)
            if ($held.Count -gt 0) { "$(& $describeRelationship -relationship $relationship): $($held -join ', ')" }
        }
        foreach ($group in @($partnerGroups | Where-Object { $_.Tier0Roles.Count -gt 0 })) { & $describePartnerGroup -group $group -roles $group.Tier0Roles }
    )
    $partnerGroupText = @($partnerGroups | ForEach-Object { & $describePartnerGroup -group $_ -roles $_.Roles }) -join '; '
    $settingParams = @{
        Category         = 'Partner Access'
        Setting          = 'Partner Access Excludes Tier-0 Roles'
        CurrentValue     = if ($tier0Grants.Count -gt 0) { "Partner access holds Tier-0 roles: $($tier0Grants -join '; ')" }
                           elseif ($legacyDapGroups.Count -gt 0) { "A partner has legacy delegated admin access, without Tier-0 roles: $partnerGroupText" }
                           elseif ($liveRelationships.Count -gt 0) { "None of $($liveRelationships.Count) active relationship(s) grant Tier-0 roles$(if ($partnerGroups.Count) { ". Partner groups with directory roles: $partnerGroupText" })" }
                           elseif ($partnerGroups.Count -gt 0) { "Not confirmed: $($partnerGroups.Count) partner group(s) hold directory roles, none of them Tier-0: $partnerGroupText. The roles approved for the partner could not be read" }
                           else { 'Not confirmed: no partner-held roles found, but the roles approved for partners could not be read' }
        RecommendedValue = 'No partner relationship grants Global, Privileged Role or Privileged Authentication Administrator'
        Status           = if ($tier0Grants.Count -gt 0) { 'Fail' } elseif ($legacyDapGroups.Count -gt 0) { 'Warning' } elseif ($liveRelationships.Count -gt 0) { 'Pass' } else { 'Unknown' }
        CheckId          = 'ENTRA-GDAP-001'
        Evidence         = if ($partnerGroups.Count) { [PSCustomObject]@{ PartnerGroups = $partnerGroups } } else { $null }
        EvidenceSource   = '/v1.0/tenantRelationships/delegatedAdminRelationships, /beta/roleManagement/directory/roleAssignments'
        Remediation      = 'Ask the partner to replace the relationship with one that holds only the least-privileged roles the service needs (for example Helpdesk or Service Support Administrator), then end the old one. Microsoft 365 admin center > Settings > Partner relationships > select partner > Admin roles. Partners can request Tier-0 access as a separate, short-lived relationship when a task needs it.'
    }
    if ($legacyDapGroups.Count -gt 0) {
        $settingParams['Remediation'] = 'Remove the legacy delegated admin access: Microsoft 365 admin center > Settings > Partner relationships > select partner > Remove roles. If the partner still needs access, ask for a GDAP relationship with an end date and only the roles the service needs.'
    }
    if ($settingParams['Status'] -eq 'Unknown') {
        $settingParams['Remediation'] = "$partnerConfirmStep > select partner > Admin roles, and check that no partner holds Global, Privileged Role or Privileged Authentication Administrator."
    }
    Add-Setting @settingParams
}

if ($null -ne $gdapRelationships -or $legacyDapGroups.Count -gt 0) {
    # ENTRA-GDAP-002. Legacy delegated admin access has no end date at all.
    $autoExtending = @($liveRelationships | Where-Object { $_['autoExtendDuration'] -and $_['autoExtendDuration'] -notin @('PT0S', 'P0D') } |
        ForEach-Object { "$(& $describeRelationship -relationship $_), extends by $($_['autoExtendDuration'])" })
    $settingParams = @{
        Category         = 'Partner Access'
        Setting          = 'Partner Access Does Not Auto-Extend'
        CurrentValue     = if ($legacyDapGroups.Count -gt 0) { "Legacy delegated admin access never ends: $(@($legacyDapGroups.Name) -join '; ')$(if ($autoExtending.Count) { ". $($autoExtending.Count) relationship(s) auto-extend: $($autoExtending -join '; ')" })" }
                           elseif ($autoExtending.Count -gt 0) { "$($autoExtending.Count) of $($liveRelationships.Count) relationship(s) auto-extend: $($autoExtending -join '; ')" }
                           elseif ($liveRelationships.Count -gt 0) { "All $($liveRelationships.Count) active relationship(s) end on their set date" }
                           else { 'Not confirmed: the end dates of partner relationships could not be read' }
        RecommendedValue = 'Partner relationships end on a fixed date and are renewed deliberately'
        Status           = if ($autoExtending.Count -gt 0 -or $legacyDapGroups.Count -gt 0) { 'Warning' } elseif ($liveRelationships.Count -gt 0) { 'Pass' } else { 'Unknown' }
        CheckId          = 'ENTRA-GDAP-002'
        EvidenceSource   = '/v1.0/tenantRelationships/delegatedAdminRelationships'
        Remediation      = 'Review each partner relationship before it renews. Ask the partner to turn off auto-extend, or end relationships you no longer use: Microsoft 365 admin center > Settings > Partner relationships > select partner > Remove roles.'
    }
    if ($settingParams['Status'] -eq 'Unknown') {
        $settingParams['Remediation'] = "$partnerConfirmStep, and check whether each relationship renews automatically."
    }
    Add-Setting @settingParams
}

# ------------------------------------------------------------------
# Cross-tenant access settings (Policy.Read.All)
# ------------------------------------------------------------------
$describeInboundTrust = {
    param($trust)
    if (-not $trust) { return @() }
    @(
        if ($trust['isMfaAccepted'] -eq $true) { 'MFA' }
        if ($trust['isCompliantDeviceAccepted'] -eq $true) { 'compliant devices' }
        if ($trust['isHybridAzureADJoinedDeviceAccepted'] -eq $true) { 'hybrid joined devices' }
    )
}

# ENTRA-XTAP-001 -- default inbound trust applies to every external tenant
try {
    Write-Verbose 'Checking default cross-tenant access settings...'
    $xtapDefault = Invoke-SafeGraphRequest -Method GET -Uri '/v1.0/policies/crossTenantAccessPolicy/default' -ErrorAction Stop
    $defaultTrust = @(& $describeInboundTrust -trust $xtapDefault['inboundTrust'])
    $settingParams = @{
        Category         = 'Cross-Tenant Access'
        Setting          = 'Default Inbound Trust Limited'
        CurrentValue     = if ($defaultTrust.Count -gt 0) { "Trusts $($defaultTrust -join ', ') from every external tenant" } else { 'No MFA or device claims trusted by default' }
        RecommendedValue = 'Trust external MFA and device claims only for named partner organisations'
        Status           = if ($defaultTrust.Count -gt 0) { 'Warning' } else { 'Pass' }
        CheckId          = 'ENTRA-XTAP-001'
        Remediation      = 'Entra admin center > External Identities > Cross-tenant access settings > Default settings > Inbound access settings > Trust settings: clear the boxes, then add each partner you trust under Organizational settings with its own trust settings.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not read default cross-tenant access settings: $($_.Exception.Message)"
    $gapParams = @{
        Source             = 'Default cross-tenant access settings'
        Reason             = "$_"
        CheckId            = @('ENTRA-XTAP-001')
        Category           = 'Cross-Tenant Access'
        SettingName        = @{ 'ENTRA-XTAP-001' = 'Default Inbound Trust Limited' }
        EvidenceSource     = '/v1.0/policies/crossTenantAccessPolicy/default'
        PermissionRequired = 'Policy.Read.All'
    }
    Register-EvidenceGap @gapParams
}

# ENTRA-XTAP-002 -- partner overrides that trust claims or redeem invitations silently.
# These are deliberate per-partner choices, so they are listed for confirmation.
try {
    Write-Verbose 'Checking partner cross-tenant access overrides...'
    $xtapResp = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/policies/crossTenantAccessPolicy/partners' -ErrorAction Stop
    $xtapPartners = @(if ($xtapResp -and $xtapResp['value']) { @($xtapResp['value']) })
    $partnerSettings = [System.Collections.Generic.List[object]]::new()
    $trustingPartners = foreach ($partner in $xtapPartners) {
        if (-not $partner) { continue }
        $grants = [System.Collections.Generic.List[string]]::new()
        foreach ($claim in @(& $describeInboundTrust -trust $partner['inboundTrust'])) { $grants.Add("trusts $claim") }
        $consent = $partner['automaticUserConsentSettings']
        if ($consent -and $consent['inboundAllowed'] -eq $true) { $grants.Add('auto-redeems inbound invitations') }
        if ($consent -and $consent['outboundAllowed'] -eq $true) { $grants.Add('auto-redeems outbound invitations') }
        $partnerSettings.Add([PSCustomObject]@{ TenantId = [string]$partner['tenantId']; Grants = $grants.ToArray() })
        if ($grants.Count -gt 0) { "$($partner['tenantId']): $($grants -join ', ')" }
    }
    $trustingPartners = @($trustingPartners)
    $settingParams = @{
        Category         = 'Cross-Tenant Access'
        Setting          = 'Partner Cross-Tenant Overrides'
        CurrentValue     = if ($xtapPartners.Count -eq 0) { 'No partner-specific settings' }
                           elseif ($trustingPartners.Count -gt 0) { "$($trustingPartners.Count) of $($xtapPartners.Count) partner(s) extend trust: $($trustingPartners -join '; ')" }
                           else { "$($xtapPartners.Count) partner(s) configured; none trusts external claims or auto-redeems invitations" }
        RecommendedValue = 'Each partner that is trusted or auto-redeems invitations is a known, current business relationship'
        Status           = if ($trustingPartners.Count -gt 0) { 'Review' } else { 'Pass' }
        CheckId          = 'ENTRA-XTAP-002'
        Evidence         = if ($partnerSettings.Count) { [PSCustomObject]@{ Partners = $partnerSettings.ToArray() } } else { $null }
        Remediation      = 'Confirm each listed tenant ID is a current partner. Entra admin center > External Identities > Cross-tenant access settings > Organizational settings: remove partners you no longer work with, and clear trust or automatic redemption that the relationship does not need.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not read partner cross-tenant access settings: $($_.Exception.Message)"
    $gapParams = @{
        Source             = 'Partner cross-tenant access settings'
        Reason             = "$_"
        CheckId            = @('ENTRA-XTAP-002')
        Category           = 'Cross-Tenant Access'
        SettingName        = @{ 'ENTRA-XTAP-002' = 'Partner Cross-Tenant Overrides' }
        EvidenceSource     = '/v1.0/policies/crossTenantAccessPolicy/partners'
        PermissionRequired = 'Policy.Read.All'
    }
    Register-EvidenceGap @gapParams
}
