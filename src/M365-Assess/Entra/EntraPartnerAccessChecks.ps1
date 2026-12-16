# -------------------------------------------------------------------
# Entra ID -- Partner and cross-tenant access checks (#957)
# Runs in shared scope: $settings, $checkIdCounter, Add-Setting
#
#   ENTRA-GDAP-001  Partner GDAP relationships do not grant Tier-0 roles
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
# GDAP relationships (DelegatedAdminRelationship.Read.All)
# ------------------------------------------------------------------
$gdapRelationships = $null
try {
    Write-Verbose 'Checking partner GDAP relationships...'
    $gdapResp = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/tenantRelationships/delegatedAdminRelationships' -ErrorAction Stop
    $gdapRelationships = @(if ($gdapResp -and $gdapResp['value']) { @($gdapResp['value']) })
}
catch {
    Write-Warning "Could not read partner GDAP relationships: $($_.Exception.Message)"
    $gapParams = @{
        Source             = 'Partner GDAP relationships'
        Reason             = "$_"
        CheckId            = @('ENTRA-GDAP-001', 'ENTRA-GDAP-002')
        Category           = 'Partner Access'
        SettingName        = @{ 'ENTRA-GDAP-001' = 'Partner Access Excludes Tier-0 Roles'; 'ENTRA-GDAP-002' = 'Partner Access Does Not Auto-Extend' }
        EvidenceSource     = '/v1.0/tenantRelationships/delegatedAdminRelationships'
        PermissionRequired = 'DelegatedAdminRelationship.Read.All'
    }
    Register-EvidenceGap @gapParams
}

if ($null -ne $gdapRelationships) {
    # Relationships a partner can still use: active, or approved and waiting to start
    $liveRelationships = @($gdapRelationships | Where-Object { $_ -and $_['status'] -in @('active', 'activating', 'approved', 'approvalPending') })
    $describeRelationship = {
        param($relationship)
        $partnerName = if ($relationship['displayName']) { $relationship['displayName'] } else { $relationship['id'] }
        "$partnerName ($($relationship['status']))"
    }

    # ENTRA-GDAP-001
    $tier0Grants = foreach ($relationship in $liveRelationships) {
        $roles = @(if ($relationship['accessDetails']) { @($relationship['accessDetails']['unifiedRoles']) })
        $held = @($roles | Where-Object { $_ -and $partnerTier0Roles.ContainsKey([string]$_['roleDefinitionId']) } |
            ForEach-Object { $partnerTier0Roles[[string]$_['roleDefinitionId']] } | Select-Object -Unique)
        if ($held.Count -gt 0) { "$(& $describeRelationship -relationship $relationship): $($held -join ', ')" }
    }
    $tier0Grants = @($tier0Grants)
    $settingParams = @{
        Category         = 'Partner Access'
        Setting          = 'Partner Access Excludes Tier-0 Roles'
        CurrentValue     = if ($liveRelationships.Count -eq 0) { 'No active partner GDAP relationships' }
                           elseif ($tier0Grants.Count -gt 0) { "$($tier0Grants.Count) of $($liveRelationships.Count) relationship(s) grant Tier-0 roles: $($tier0Grants -join '; ')" }
                           else { "None of $($liveRelationships.Count) active relationship(s) grant Tier-0 roles" }
        RecommendedValue = 'No partner relationship grants Global, Privileged Role or Privileged Authentication Administrator'
        Status           = if ($tier0Grants.Count -gt 0) { 'Fail' } else { 'Pass' }
        CheckId          = 'ENTRA-GDAP-001'
        Remediation      = 'Ask the partner to replace the relationship with one that holds only the least-privileged roles the service needs (for example Helpdesk or Service Support Administrator), then end the old one. Microsoft 365 admin center > Settings > Partner relationships > select partner > Admin roles. Partners can request Tier-0 access as a separate, short-lived relationship when a task needs it.'
    }
    Add-Setting @settingParams

    # ENTRA-GDAP-002
    $autoExtending = @($liveRelationships | Where-Object { $_['autoExtendDuration'] -and $_['autoExtendDuration'] -ne 'PT0S' } |
        ForEach-Object { "$(& $describeRelationship -relationship $_), extends by $($_['autoExtendDuration'])" })
    $settingParams = @{
        Category         = 'Partner Access'
        Setting          = 'Partner Access Does Not Auto-Extend'
        CurrentValue     = if ($liveRelationships.Count -eq 0) { 'No active partner GDAP relationships' }
                           elseif ($autoExtending.Count -gt 0) { "$($autoExtending.Count) of $($liveRelationships.Count) relationship(s) auto-extend: $($autoExtending -join '; ')" }
                           else { "All $($liveRelationships.Count) active relationship(s) end on their set date" }
        RecommendedValue = 'Partner relationships end on a fixed date and are renewed deliberately'
        Status           = if ($autoExtending.Count -gt 0) { 'Warning' } else { 'Pass' }
        CheckId          = 'ENTRA-GDAP-002'
        Remediation      = 'Review each partner relationship before it renews. Ask the partner to turn off auto-extend, or end relationships you no longer use: Microsoft 365 admin center > Settings > Partner relationships > select partner > Remove roles.'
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
    $trustingPartners = foreach ($partner in $xtapPartners) {
        if (-not $partner) { continue }
        $grants = [System.Collections.Generic.List[string]]::new()
        foreach ($claim in @(& $describeInboundTrust -trust $partner['inboundTrust'])) { $grants.Add("trusts $claim") }
        $consent = $partner['automaticUserConsentSettings']
        if ($consent -and $consent['inboundAllowed'] -eq $true) { $grants.Add('auto-redeems inbound invitations') }
        if ($consent -and $consent['outboundAllowed'] -eq $true) { $grants.Add('auto-redeems outbound invitations') }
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
