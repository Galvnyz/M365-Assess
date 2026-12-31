<#
.SYNOPSIS
    Evaluates Conditional Access policies against CIS Microsoft 365 Foundations Benchmark requirements.
.DESCRIPTION
    Fetches all Conditional Access policies via Microsoft Graph and evaluates them
    against CIS 5.2.2.x requirements. Each check filters enabled policies for specific
    condition and grant/session control combinations.

    Requires an active Microsoft Graph connection with Policy.Read.All permission.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned to the pipeline.
.EXAMPLE
    PS> . .\Common\Connect-Service.ps1
    PS> Connect-Service -Service Graph
    PS> .\Entra\Get-CASecurityConfig.ps1

    Displays CA policy evaluation results.
.EXAMPLE
    PS> .\Entra\Get-CASecurityConfig.ps1 -OutputPath '.\ca-security-config.csv'

    Exports the CA evaluation to CSV.
.NOTES
    Author:  Daren9m
    Settings checked are aligned with CIS Microsoft 365 Foundations Benchmark v6.0.1 recommendations.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath
)
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')


# Stop on errors: API failures should halt this collector rather than produce partial results.
$ErrorActionPreference = 'Stop'

# Load shared security-config helpers
$_scriptDir = if ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path } else { $PSScriptRoot }
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\SecurityConfigHelper.ps1')
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\EmergencyAccess.ps1')
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\CaPolicyAudience.ps1')

$ctx = Initialize-SecurityConfig
$settings = $ctx.Settings


# ------------------------------------------------------------------
# Check Security Defaults status
# ------------------------------------------------------------------
$securityDefaultsEnabled = $false
try {
    Write-Verbose "Checking Security Defaults status..."
    $sdPolicy = Invoke-SafeGraphRequest -Method GET -Uri '/v1.0/policies/identitySecurityDefaultsEnforcementPolicy' -ErrorAction Stop
    $securityDefaultsEnabled = $sdPolicy['isEnabled'] -eq $true
    if ($securityDefaultsEnabled) {
        Write-Verbose "Security Defaults is enabled -- CA checks covered by SD will be marked Info."
    }
}
catch {
    # Without this lookup a "no matching policy" Fail cannot be told apart from
    # "covered by Security Defaults" (Info), so those Fails become Unknown (#1048).
    Write-Warning "Could not check Security Defaults status: $_"
    $gapParams = @{
        Source             = 'Security Defaults status'
        Reason             = "$_"
        CheckId            = @('CA-MFA-ADMIN-001', 'CA-MFA-ALL-001', 'CA-LEGACYAUTH-001', 'CA-SIGNINRISK-002')
        Status             = @('Fail')
        EvidenceSource     = '/v1.0/policies/identitySecurityDefaultsEnforcementPolicy'
        PermissionRequired = 'Policy.Read.All'
    }
    Register-EvidenceGap @gapParams
}

# ------------------------------------------------------------------
# Fetch Conditional Access policies
# ------------------------------------------------------------------
try {
    Write-Verbose "Fetching Conditional Access policies..."
    $graphParams = @{
        Method      = 'GET'
        Uri         = '/v1.0/identity/conditionalAccess/policies'
        ErrorAction = 'Stop'
    }
    $caPolicies = Invoke-SafeGraphRequest -ExpectCollection @graphParams
    $allPolicies = @(if ($caPolicies -and $caPolicies['value']) { @($caPolicies['value']) } else { @() })
    $enabledPolicies = @($allPolicies | Where-Object { $_['state'] -eq 'enabled' })
}
catch {
    Write-Warning "Could not retrieve CA policies: $_"
    # The empty lists below only keep the check blocks from throwing. They are
    # not tenant data: every policy-based check is registered as an evidence gap
    # so the shared Add-Setting reports Unknown instead of a verdict (#1048).
    $allPolicies = @()
    $enabledPolicies = @()
    $gapParams = @{
        Source             = 'Conditional Access policies'
        Reason             = "$_"
        CheckId            = @(
            'CA-MFA-ADMIN-001', 'CA-MFA-ALL-001', 'CA-LEGACYAUTH-001', 'CA-SIGNIN-FREQ-001',
            'CA-PHISHRES-001', 'CA-USERRISK-001', 'CA-SIGNINRISK-001', 'CA-SIGNINRISK-002',
            'CA-DEVICE-001', 'CA-DEVICE-002', 'CA-INTUNE-001', 'CA-DEVICECODE-001',
            'CA-REPORTONLY-001', 'CA-SESSION-001', 'CA-RISKPOLICY-001', 'CA-ROLECOVERAGE-001',
            'CA-FALLBACK-001', 'CA-NAMEDLOC-002', 'CA-STALEREF-001',
            'CA-SIGNIN-FREQ-002', 'CA-GEOBLOCK-001', 'CA-AUTHTRANSFER-001', 'CA-LOCKOUT-001',
            'CA-INSIDERRISK-001'
        )
        Category           = 'Conditional Access'
        SettingName        = @{
            'CA-ROLECOVERAGE-001' = 'Tier-0 Role Coverage in CA Policies'
            'CA-NAMEDLOC-002'     = 'Stale Named Location References in CA Policies'
            'CA-SIGNIN-FREQ-002'  = 'Sign-in Frequency for All Users'
            'CA-GEOBLOCK-001'     = 'Geographic Access Restriction Policy'
            'CA-AUTHTRANSFER-001' = 'Authentication Transfer Blocked'
            'CA-LOCKOUT-001'      = 'Administrator Lockout Risk in Block Policies'
            'CA-INSIDERRISK-001'  = 'Insider Risk Blocked'
        }
        EvidenceSource     = '/v1.0/identity/conditionalAccess/policies'
        PermissionRequired = 'Policy.Read.All'
    }
    Register-EvidenceGap @gapParams
}

# Well-known admin role template IDs used by CIS checks
$adminRoleIds = @(
    '62e90394-69f5-4237-9190-012177145e10'  # Global Administrator
    'e8611ab8-c189-46e8-94e1-60213ab1f814'  # Privileged Role Administrator
    'fe930be7-5e62-47db-91af-98c3a49a38b1'  # User Administrator
    'f28a1f50-f6e7-4571-818b-6a12f2af6b6c'  # SharePoint Administrator
    '29232cdf-9323-42fd-ade2-1d097af3e4de'  # Exchange Administrator
    'b1be1c3e-b65d-4f19-8427-f6fa0d97feb9'  # Conditional Access Administrator
    '194ae4cb-b126-40b2-bd5b-6091b380977d'  # Security Administrator
    '729827e3-9c14-49f7-bb1b-9608f156bbb8'  # Helpdesk Administrator
    '966707d0-3269-4727-9be2-8c3a10f19b9d'  # Password Administrator
    'fdd7a751-b60b-444a-984c-02652fe8fa1c'  # Groups Administrator
    '11648597-926c-4cf3-9c36-bcebb0ba8dcc'  # Power Platform Administrator
    '3a2c62db-5318-420d-8d74-23affee5d9d5'  # Intune Administrator
    '158c047a-c907-4556-b7ef-446551a6b5f7'  # Cloud Application Administrator
    '9b895d92-2cd3-44c7-9d02-a6ac2d5ea5c3'  # Application Administrator
    '7be44c8a-adaf-4e2a-84d6-ab2649e08a13'  # Privileged Authentication Administrator
    'c4e39bd9-1100-46d3-8c65-fb160da0071f'  # Authentication Administrator
    'b0f54661-2d74-4c50-afa3-1ec803f12efe'  # Billing Administrator
    '44367163-eba1-44c3-98af-f5787879f96a'  # Dynamics 365 Administrator
    '69091246-20e8-4a56-aa4d-066075b2a7a8'  # Teams Administrator
    'a9ea8996-122f-4c74-9520-8edcd192826c'  # Fabric Administrator
)

# Roles that CIS 6.0.1 names for the administrator policies (5.2.2.1, 5.2.2.4, 5.2.2.5).
# Those checks pass only when every one of them is covered (#1424).
$cisAdminRoles = [ordered]@{
    '62e90394-69f5-4237-9190-012177145e10' = 'Global Administrator'
    '9b895d92-2cd3-44c7-9d02-a6ac2d5ea5c3' = 'Application Administrator'
    'c4e39bd9-1100-46d3-8c65-fb160da0071f' = 'Authentication Administrator'
    'b0f54661-2d74-4c50-afa3-1ec803f12efe' = 'Billing Administrator'
    '158c047a-c907-4556-b7ef-446551a6b5f7' = 'Cloud Application Administrator'
    'b1be1c3e-b65d-4f19-8427-f6fa0d97feb9' = 'Conditional Access Administrator'
    '29232cdf-9323-42fd-ade2-1d097af3e4de' = 'Exchange Administrator'
    'f2ef992c-3afb-46b9-b7cf-a126ee74c451' = 'Global Reader'
    '729827e3-9c14-49f7-bb1b-9608f156bbb8' = 'Helpdesk Administrator'
    '966707d0-3269-4727-9be2-8c3a10f19b9d' = 'Password Administrator'
    '7be44c8a-adaf-4e2a-84d6-ab2649e08a13' = 'Privileged Authentication Administrator'
    'e8611ab8-c189-46e8-94e1-60213ab1f814' = 'Privileged Role Administrator'
    '194ae4cb-b126-40b2-bd5b-6091b380977d' = 'Security Administrator'
    'f28a1f50-f6e7-4571-818b-6a12f2af6b6c' = 'SharePoint Administrator'
    'fe930be7-5e62-47db-91af-98c3a49a38b1' = 'User Administrator'
}

# Helper: check if a policy targets admin roles
function Test-TargetAdminRole {
    param([hashtable]$Policy)
    $includeRoles = $Policy.conditions.users.includeRoles
    if (-not $includeRoles) { return $false }
    foreach ($role in $includeRoles) {
        if ($role -in $adminRoleIds -or $cisAdminRoles.Contains($role)) { return $true }
    }
    return $false
}

# Helper: does the policy apply when an administrator opens an app? A policy that covers
# only a user action, such as registering security information, has no included apps.
function Test-CaAppliesToAdminSignIn {
    param([hashtable]$Policy)
    $apps = $Policy['conditions']['applications']
    $included = @(if ($apps) { $apps['includeApplications'] | Where-Object { $_ -and $_ -ne 'None' } })
    $included.Count -gt 0 -and ((Test-TargetAdminRole -Policy $Policy) -or (Test-TargetAllUser -Policy $Policy))
}

# Helper: check if a policy targets all users
function Test-TargetAllUser {
    param([hashtable]$Policy)
    $includeUsers = $Policy.conditions.users.includeUsers
    return ($includeUsers -and ($includeUsers -contains 'All'))
}

# Helper: can a sign-in satisfy the policy only with one of these controls? With the
# operator OR each selected control is enough on its own, so any control outside the list
# makes the listed ones optional ("mfa OR compliantDevice" does not require MFA).
function Test-CaRequiresControl {
    param([hashtable]$Policy, [string[]]$Control)
    $grantControls = $Policy['grantControls']
    if (-not $grantControls) { return $false }
    $selected = @(
        $grantControls['builtInControls'] | Where-Object { $_ }
        if ($null -ne $grantControls['authenticationStrength']) { 'authenticationStrength' }
        if (@($grantControls['termsOfUse'] | Where-Object { $_ }).Count) { 'termsOfUse' }
        if (@($grantControls['customAuthenticationFactors'] | Where-Object { $_ }).Count) { 'customAuthenticationFactors' }
    )
    $listed = @($selected | Where-Object { $_ -in $Control })
    return $listed.Count -gt 0 -and ($grantControls['operator'] -eq 'AND' -or $listed.Count -eq $selected.Count)
}

# An authentication strength is an MFA requirement too (#1050).
function Test-RequiresMfa {
    param([hashtable]$Policy)
    Test-CaRequiresControl -Policy $Policy -Control 'mfa', 'authenticationStrength'
}

# Graph returns transferMethods as one comma-separated string, for example
# 'deviceCodeFlow,authenticationTransfer' (#1425).
function Get-CaTransferMethod {
    param([hashtable]$Policy)
    @("$($Policy.conditions.authenticationFlows.transferMethods)" -split '[, ]+' | Where-Object { $_ -and $_ -ne 'none' })
}

# Keep explicit exceptions separate from other reasons for limited coverage.
# Match policies by ID. Display names need not be unique.
function Get-CaPolicyScope {
    param([hashtable]$Policy, [switch]$Admin, [switch]$Legacy, [switch]$SignInRisk, [switch]$UserAction, [string]$App)
    $gaps = [System.Collections.Generic.List[string]]::new()
    $conditions = $Policy['conditions']
    $users = $conditions.users
    $apps = $conditions.applications
    $exclusions = [ordered]@{}
    foreach ($kind in 'Users','Groups','Roles','Apps','Locations','Platforms') {
        $values = switch ($kind) {
            'Users'     { $users.excludeUsers | Where-Object { $_ -ne 'GuestsOrExternalUsers' } }
            'Apps'      { $apps.excludeApplications | Where-Object { -not $App -or $_ -eq $App } }
            'Locations' { $conditions.locations.excludeLocations }
            'Platforms' { $conditions.platforms.excludePlatforms }
            'Roles'     { $users.excludeRoles | Where-Object { $_ -and (-not $Admin -or $_ -in $adminRoleIds -or $cisAdminRoles.Contains($_)) } }
            default     { $users."exclude$kind" }
        }
        $ids = @($values | Where-Object { $_ })
        if ($ids.Count) { $exclusions[$kind] = $ids }
    }
    if ($users.excludeGuestsOrExternalUsers -or $users.excludeUsers -contains 'GuestsOrExternalUsers') {
        $exclusions.Guests = @($users.excludeGuestsOrExternalUsers.guestOrExternalUserTypes ?? 'Guests or external users')
    }
    if (-not $Admin -and $users.includeUsers -notcontains 'All') { $gaps.Add('targets selected users only') }
    # $App: the check is about this app, so a policy for it alone is wide enough.
    if (-not $UserAction -and $apps.includeApplications -notcontains 'All' -and (-not $App -or $apps.includeApplications -notcontains $App)) {
        $gaps.Add('targets selected apps only')
    }
    if ($Legacy -and $conditions.clientAppTypes -notcontains 'all') {
        foreach ($t in 'exchangeActiveSync', 'other') {
            if ($conditions.clientAppTypes -notcontains $t) { $gaps.Add("does not include $t clients") }
        }
    }
    elseif (-not $Legacy -and $conditions.clientAppTypes -and $conditions.clientAppTypes -notcontains 'all') {
        if ($conditions.clientAppTypes -notcontains 'browser') { $gaps.Add('does not include browsers') }
        if ($conditions.clientAppTypes -notcontains 'mobileAppsAndDesktopClients') { $gaps.Add('does not include mobile and desktop clients') }
    }
    if ($conditions.locations.includeLocations -and $conditions.locations.includeLocations -notcontains 'All') {
        $gaps.Add('targets selected locations only')
    }
    if ($conditions.platforms.includePlatforms -and $conditions.platforms.includePlatforms -notcontains 'all') {
        $gaps.Add('targets selected platforms only')
    }
    if ($apps.applicationFilter) { $gaps.Add('filters apps') }
    if ($conditions.devices.deviceFilter) { $gaps.Add('filters devices') }
    if ($conditions.userRiskLevels -or $conditions.insiderRiskLevels -or ($conditions.signInRiskLevels -and -not $SignInRisk)) { $gaps.Add('requires specific risk levels') }
    if ($conditions.authenticationFlows.transferMethods -and $conditions.authenticationFlows.transferMethods -ne 'none') {
        $gaps.Add('targets selected authentication flows')
    }
    [PSCustomObject]@{
        PolicyId = $Policy.id
        PolicyName = $Policy.displayName
        Exclusions = $exclusions
        OtherGaps = $gaps.ToArray()
        FullScope = -not ($exclusions.Count -or $gaps.Count)
    }
}

# "Policy name (why it does not cover every sign-in)"
function Get-CaScopeText {
    param([PSCustomObject]$Scope)
    $parts = @($Scope.OtherGaps)
    foreach ($kind in $Scope.Exclusions.Keys) {
        $count = $Scope.Exclusions[$kind].Count
        $label = $kind.ToLowerInvariant()
        if ($count -eq 1) { $label = $label.TrimEnd('s') }
        $parts += if ($kind -eq 'Guests') { 'excludes guests or external users' } else { "excludes $count $label" }
    }
    "$($Scope.PolicyName) ($($parts -join ', '))"
}

function Get-CaScopeReview {
    param([object[]]$Scopes, [PSCustomObject]$Evidence, [string]$ScopeGuidance, [string]$Audience)
    $hasExclusions = $false
    $hasGaps = $false
    $details = foreach ($scope in $Scopes) {
        if (@($scope.OtherGaps).Count) { $hasGaps = $true }
        if ($scope.Exclusions.Count) { $hasExclusions = $true }
        Get-CaScopeText -Scope $scope
    }
    $reason = if (-not $hasExclusions) { 'Scope' } elseif ($hasGaps) { 'ScopeAndExclusions' } else { 'Exclusions' }
    $headline = if ($reason -eq 'Exclusions') { 'Enabled with exclusions' } else { 'Enabled with limited scope' }
    $guidance = @(
        if ($hasGaps) { $ScopeGuidance }
        if ($hasExclusions) { 'Verify each exclusion and check for coverage by other enabled policies. Document intentional exceptions and review emergency access before changing scope.' }
    )
    $Evidence | Add-Member -NotePropertyName ReviewReason -NotePropertyValue $reason
    $Evidence | Add-Member -NotePropertyName PolicyScopes -NotePropertyValue $Scopes
    @{
        CurrentValue = "$headline$Audience · $($details -join ' | ')"
        Remediation = $guidance -join ' '
        Limitations = if ($hasExclusions) { 'Group membership, effective sign-in coverage and the purpose of each exclusion have not been verified.' } else { '' }
        # Both standalone and orchestrated CSV exports must retain nested IDs.
        Evidence = ($Evidence | ConvertTo-Json -Depth 6 -Compress)
    }
}

# Result for a check that needs every CIS administrator role covered (#1424). $Policy holds
# the policies that already have the right controls.
function Get-CaAdminRoleResult {
    param([hashtable[]]$Policy, [PSCustomObject]$Evidence, [string]$ScopeGuidance)
    if (-not $Evidence) { $Evidence = [PSCustomObject]@{ PolicyCount = $Policy.Count; PolicyNames = @($Policy | ForEach-Object { $_['displayName'] }) } }
    $covered = @()
    $reached = @()
    $full = @()
    $limited = @()
    foreach ($item in $Policy) {
        $scope = Get-CaPolicyScope -Policy $item -Admin
        $roles = @(if (Test-TargetAllUser -Policy $item) { $cisAdminRoles.Keys } else { $item.conditions.users.includeRoles })
        $reached += $roles
        if ($scope.FullScope) { $covered += $roles; $full += $scope } else { $limited += $scope }
    }
    if (-not @($cisAdminRoles.Keys | Where-Object { $_ -notin $covered }).Count) {
        return @{
            Status       = 'Pass'
            CurrentValue = "Yes ($($full.Count) policy: $($full.PolicyName -join '; '))"
            Remediation  = 'No action needed.'
            Evidence     = $Evidence
        }
    }
    $missing = @($cisAdminRoles.Keys | Where-Object { $_ -notin $reached })
    if (-not $missing.Count) {
        $audience = ''
        $advice = ''
        if ($covered.Count) {
            $partNames = @($cisAdminRoles.Keys | Where-Object { $_ -notin $covered } | ForEach-Object { $cisAdminRoles[$_] })
            $audience = " for $($partNames.Count) of $($cisAdminRoles.Count) administrator roles ($($partNames -join ', '))"
            $advice = ' Or add these roles to a policy that covers every sign-in.'
        }
        $review = Get-CaScopeReview -Scopes $limited -Evidence $Evidence -ScopeGuidance $ScopeGuidance -Audience $audience
        $review.Remediation += $advice
        return $review + @{ Status = 'Review' }
    }
    $missingNames = @($missing | ForEach-Object { $cisAdminRoles[$_] })
    $Evidence | Add-Member -NotePropertyName AdministratorRolesNotCovered -NotePropertyValue $missingNames
    @{
        Status       = if ($missingNames -contains 'Global Administrator') { 'Fail' } else { 'Warning' }
        CurrentValue = "$($missing.Count) of $($cisAdminRoles.Count) administrator roles not covered: $($missingNames -join ', '). Policies: $(@($full | ForEach-Object { $_.PolicyName }) + @($limited | ForEach-Object { Get-CaScopeText -Scope $_ }) -join '; ')"
        Remediation  = 'Add the missing roles to the policy (Users > Directory roles), or target All users. Entra admin center > Entra ID > Conditional Access > Policies.'
        Evidence     = $Evidence
    }
}

# Does the authentication strength allow only phishing-resistant methods? Returns $null
# when Graph did not list the methods of a custom strength.
function Test-CaResistantStrength {
    param($Strength)
    # Built-in strengths: 4 is phishing-resistant MFA, 2 is MFA and 3 is passwordless MFA
    if ($Strength['id'] -eq '00000000-0000-0000-0000-000000000004') { return $true }
    if ($Strength['id'] -in '00000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000003') { return $false }
    $methods = @($Strength['allowedCombinations'] | Where-Object { $_ })
    if (-not $methods.Count) { return $null }
    $weakMethods = @($methods | Where-Object { $_ -notin 'windowsHelloForBusiness', 'fido2', 'x509CertificateMultiFactor' })
    return $weakMethods.Count -eq 0
}

# Result for CA-DEVICE-001 and CA-DEVICE-002. CIS accepts a compliant or a hybrid joined
# device, for all users, with no other control as an alternative (#1424).
function Get-CaManagedDeviceResult {
    param([hashtable[]]$Policy, [switch]$UserAction, [string]$ScopeGuidance, [string]$Remediation)
    $scopes = @()
    $notCounted = @()
    $hasSelectedUsers = $false
    foreach ($item in $Policy) {
        if (-not (Test-CaRequiresControl -Policy $item -Control 'compliantDevice', 'domainJoinedDevice')) {
            $notCounted += "$($item['displayName']) (accepts other controls instead of a managed device)"
        }
        elseif (-not (Test-TargetAllUser -Policy $item)) {
            $hasSelectedUsers = $true
            $notCounted += "$($item['displayName']) (targets selected users only)"
        }
        else { $scopes += Get-CaPolicyScope -Policy $item -UserAction:$UserAction }
    }
    $evidence = [PSCustomObject]@{ PolicyCount = $scopes.Count; PolicyNames = @($scopes | ForEach-Object { $_.PolicyName }); NotCounted = $notCounted }
    $full = @($scopes | Where-Object { $_.FullScope })
    if ($full.Count) {
        return @{ Status = 'Pass'; CurrentValue = "Yes ($($full.Count) policy: $($full.PolicyName -join '; '))"; Remediation = 'No action needed.'; Evidence = $evidence }
    }
    if ($scopes.Count) {
        return (Get-CaScopeReview -Scopes $scopes -Evidence $evidence -ScopeGuidance $ScopeGuidance) + @{ Status = 'Review' }
    }
    # The report reads Fail as "no policy requires a managed device".
    @{
        Status       = if ($hasSelectedUsers) { 'Warning' } else { 'Fail' }
        CurrentValue = if ($notCounted.Count) { "No policy requires a managed device for all users. Not counted: $($notCounted -join '; ')" } else { 'No matching CA policy found' }
        Remediation  = $Remediation
        Evidence     = $evidence
    }
}

# Result for a check that needs a sign-in frequency on every sign-in. A policy that waits
# for a risk level or a sign-in flow leaves an ordinary sign-in alone, so it does not count.
function Get-CaFrequencyResult {
    param([hashtable[]]$Policy, [string]$App, [string]$ScopeGuidance, [string]$None, [string]$Remediation)
    $scopes = @()
    $notCounted = @()
    foreach ($item in $Policy) {
        $scope = Get-CaPolicyScope -Policy $item -App $App
        $special = @($scope.OtherGaps | Where-Object { $_ -in 'requires specific risk levels', 'targets selected authentication flows' })
        if ($special.Count) { $notCounted += "$($item['displayName']) ($($special -join ', '))" } else { $scopes += $scope }
    }
    $evidence = [PSCustomObject]@{ PolicyCount = $scopes.Count; PolicyNames = @($scopes | ForEach-Object { $_.PolicyName }); NotCounted = $notCounted }
    $full = @($scopes | Where-Object { $_.FullScope })
    if ($full.Count) {
        return @{ Status = 'Pass'; CurrentValue = "Yes ($($full.Count) policy: $($full.PolicyName -join '; '))"; Remediation = 'No action needed.'; Evidence = $evidence }
    }
    if ($scopes.Count) {
        return (Get-CaScopeReview -Scopes $scopes -Evidence $evidence -ScopeGuidance $ScopeGuidance) + @{ Status = 'Review' }
    }
    @{
        Status       = 'Fail'
        CurrentValue = if ($notCounted.Count) { "$None. Not counted: $($notCounted -join '; ')" } else { $None }
        Remediation  = $Remediation
        Evidence     = $evidence
    }
}

# Does a block policy have a scope wide enough to stop every sign-in after one mistake?
# Policies limited to legacy clients, an authentication flow, a risk level or named
# platforms leave administrators another way in.
function Test-CaBlocksEveryone {
    param([hashtable]$Policy)
    $conditions = $Policy['conditions']
    $clients = @($conditions['clientAppTypes'] | Where-Object { $_ })
    $platforms = @($conditions.platforms.includePlatforms | Where-Object { $_ })
    $transfer = [string]$conditions.authenticationFlows.transferMethods
    return ($Policy['grantControls'] -and $Policy['grantControls']['builtInControls'] -contains 'block') -and
        (Test-TargetAllUser -Policy $Policy) -and
        ($conditions.applications.includeApplications -contains 'All') -and
        ($clients.Count -eq 0 -or @($clients | Where-Object { $_ -in 'all', 'browser', 'mobileAppsAndDesktopClients' }).Count -gt 0) -and
        ($platforms.Count -eq 0 -or $platforms -contains 'all') -and
        ($transfer -in '', 'none') -and
        @($conditions['signInRiskLevels'] | Where-Object { $_ }).Count -eq 0 -and
        @($conditions['userRiskLevels'] | Where-Object { $_ }).Count -eq 0 -and
        -not $conditions['insiderRiskLevels']
}

function Get-CaExclusionCount {
    param([hashtable]$Policy)
    $users = $Policy['conditions']['users']
    @(@($users['excludeUsers']) + @($users['excludeGroups']) + @($users['excludeRoles']) | Where-Object { $_ }).Count
}

# A policy exists, but the accounts it reaches are not known.
function Register-CaAudienceGap {
    param([string]$Reason, [string[]]$CheckId, [string[]]$Status)
    $gapParams = @{
        Source             = 'Accounts, group members and role holders'
        Reason             = $Reason
        CheckId            = $CheckId
        Status             = $Status
        EvidenceSource     = '/v1.0/users; /v1.0/groups/{id}/transitiveMembers; /v1.0/roleManagement/directory/roleAssignments'
        PermissionRequired = 'User.Read.All; Group.Read.All; RoleManagement.Read.Directory'
    }
    Register-EvidenceGap @gapParams
}

# Names for a result line: the first few, then how many are left.
function Get-CaNameSummary {
    param([object[]]$Account, [int]$First = 5)
    $names = @($Account | ForEach-Object { if ($_.DisplayName) { $_.DisplayName } else { $_.UserPrincipalName } } | Sort-Object)
    $text = @($names | Select-Object -First $First) -join ', '
    if ($names.Count -gt $First) { $text += " and $($names.Count - $First) more" }
    $text
}

# ------------------------------------------------------------------
# Accounts behind the policies, for CA-USERRISK-001, CA-SIGNINRISK-001 and
# CA-LOCKOUT-001. Read only when one of their policies needs it.
# ------------------------------------------------------------------
$globalAdminRoleId = '62e90394-69f5-4237-9190-012177145e10'

# The risk levels a policy waits for. A list of all four levels, "none" included, is
# no condition at all: such a policy also acts on sign-ins without any risk.
function Get-CaRiskCondition {
    param([hashtable]$Policy, [ValidateSet('userRiskLevels', 'signInRiskLevels')][string]$Kind)
    $levels = @($Policy['conditions'][$Kind] | Where-Object { $_ })
    if (@('none', 'low', 'medium', 'high' | Where-Object { $_ -notin $levels }).Count -eq 0) { return }
    $levels
}
$userRiskPolicies = @($enabledPolicies | Where-Object { @(Get-CaRiskCondition -Policy $_ -Kind userRiskLevels | Where-Object { $_ -ne 'none' }).Count })
$signinRiskPolicies = @($enabledPolicies | Where-Object { @(Get-CaRiskCondition -Policy $_ -Kind signInRiskLevels | Where-Object { $_ -ne 'none' }).Count })
$lockoutPolicies = @($enabledPolicies | Where-Object { Test-CaBlocksEveryone -Policy $_ })
$caDirectory = $null
$caEmergencyIds = @()
if ($userRiskPolicies.Count -or $signinRiskPolicies.Count -or @($lockoutPolicies | Where-Object { Get-CaExclusionCount -Policy $_ }).Count) {
    try {
        Write-Verbose 'Reading enabled accounts and role holders for policy coverage...'
        $caDirectory = Get-CaAudienceDirectory
        $globalAdmins = @(if ($caDirectory.RoleUsers.ContainsKey($globalAdminRoleId)) {
            $caDirectory.RoleUsers[$globalAdminRoleId] | Where-Object { $caDirectory.Users.ContainsKey($_) } | ForEach-Object { $caDirectory.Users[$_] }
        })
        $named = @($caDirectory.Users.Values | Where-Object { Test-EmergencyAccessName -Name @($_.DisplayName, $_.UserPrincipalName) })
        $adminDetail = if ($globalAdmins.Count) { Get-DirectoryUserDetail -UserId @($globalAdmins.Id) } else { @{} }
        $caEmergencyIds = @(Get-EmergencyAccessAccount -Account @($named + $globalAdmins) -Policy $enabledPolicies -Detail $adminDetail | ForEach-Object { $_.Id } | Select-Object -Unique)
    }
    catch {
        $caDirectory = $null
        Write-Warning "Could not read the accounts that Conditional Access policies apply to: $_"
        Register-CaAudienceGap -Reason "$_" -CheckId 'CA-USERRISK-001', 'CA-SIGNINRISK-001' -Status 'Pass'
    }
}

# Result for a risk policy check that has at least one enabled policy (#1316).
# Microsoft-managed risk policies can target a group, so a policy that exists is
# no proof that it covers everyone. A policy that also waits for a location, an
# app or the other kind of risk protects its accounts only some of the time.
function Get-CaRiskCoverageResult {
    param([hashtable[]]$Policy, [string]$CheckId)
    $isUserRisk = $CheckId -eq 'CA-USERRISK-001'
    $ownRisk, $otherRisk = if ($isUserRisk) { 'userRiskLevels', 'signInRiskLevels' } else { 'signInRiskLevels', 'userRiskLevels' }
    # MFA answers a risky sign-in, but leaves the stolen password of a risky user in place.
    # Graph returns a control it has no name for as unknownFutureValue.
    $acting = if ($isUserRisk) { 'passwordChange', 'riskRemediation', 'block' } else { 'mfa', 'authenticationStrength', 'passwordChange', 'block' }
    $partly = if ($isUserRisk) { 'mfa', 'authenticationStrength', 'unknownFutureValue' } else { 'unknownFutureValue' }
    $full = @()
    $limited = @()
    $idle = @()
    $mediumOnly = @()
    $leftOut = @()
    foreach ($item in $Policy) {
        if (-not (Test-CaRequiresControl -Policy $item -Control ($acting + $partly))) {
            $idle += "$($item['displayName']) (no grant control that stops it)"
            continue
        }
        $scope = Get-CaPolicyScope -Policy $item
        $gaps = @($scope.OtherGaps | Where-Object { $_ -notin 'targets selected users only', 'requires specific risk levels' })
        if (@(Get-CaRiskCondition -Policy $item -Kind $otherRisk).Count) { $gaps += $(if ($otherRisk -eq 'userRiskLevels') { 'also requires user risk' } else { 'also requires sign-in risk' }) }
        if ($gaps.Count) { $limited += "$($item['displayName']) ($($gaps -join ', '))"; continue }
        $levels = @(Get-CaRiskCondition -Policy $item -Kind $ownRisk)
        if ($levels -notcontains 'high') {
            if ($levels -contains 'medium') { $mediumOnly += $item }
            else { $idle += "$($item['displayName']) (does not act on high risk)" }
            continue
        }
        $full += $item
    }
    # What still keeps the counted policies from a Pass
    $shortfall = @()
    if (-not $full.Count) { $idle += @($mediumOnly | ForEach-Object { "$($_['displayName']) (does not act on high risk)" }) }
    else {
        $strong = @($full | Where-Object { Test-CaRequiresControl -Policy $_ -Control $acting })
        if ($strong.Count) { $full = $strong }
        else {
            $shortfall += @($full | ForEach-Object {
                if ($_['grantControls']['builtInControls'] -contains 'unknownFutureValue') { "$($_['displayName']) uses a grant control that Graph did not name" }
                else { "$($_['displayName']) asks for MFA but not for a new password" }
            })
        }
        # High and medium sign-in risk can sit in separate policies. The accounts are counted
        # below for high risk, so medium gets its own count. Without the account list, the
        # evidence gap already turns a Pass into Unknown.
        if (-not $isUserRisk -and @($full | Where-Object { $_['conditions'][$ownRisk] -notcontains 'medium' }).Count) {
            $mediumOnly = @($mediumOnly | Where-Object { Test-CaRequiresControl -Policy $_ -Control $acting })
            $medium = @(@($full | Where-Object { $_['conditions'][$ownRisk] -contains 'medium' }) + $mediumOnly)
            if (-not $medium.Count) { $shortfall += 'No policy acts on medium sign-in risk' }
            elseif ($caDirectory) {
                try {
                    $mediumMissing = (Get-CaPolicyCoverage -Policy $medium -Directory $caDirectory -AdminRoleId $adminRoleIds -EmergencyAccountId $caEmergencyIds).Missing
                    if ($mediumMissing.Count) { $shortfall += "$($mediumMissing.Count) account(s) not covered for medium sign-in risk: $(Get-CaNameSummary -Account $mediumMissing)" }
                }
                catch { Register-CaAudienceGap -Reason "$_" -CheckId $CheckId -Status 'Pass' }
            }
        }
    }
    foreach ($item in @($full) + @($mediumOnly | Where-Object { $full.Count })) {
        $exclusions = (Get-CaPolicyScope -Policy $item).Exclusions
        $kinds = @('Apps', 'Locations', 'Platforms' | Where-Object { $exclusions[$_] } | ForEach-Object { "$($exclusions[$_].Count) $($_.ToLowerInvariant().TrimEnd('s'))(s)" })
        if ($kinds.Count) { $leftOut += "$($item['displayName']) excludes $($kinds -join ' and ')" }
    }
    $limitedText = if ($limited.Count) { ". Not counted, because they apply only in some cases: $($limited -join '; ')" } else { '' }
    if ($idle.Count) { $limitedText += ". Not counted, because they do not act on this risk: $($idle -join '; ')" }
    if ($leftOut.Count) { $limitedText = ". $($leftOut -join '; ')$limitedText" }
    if ($shortfall.Count) { $limitedText = ". $($shortfall -join '; ')$limitedText" }
    $evidence = [ordered]@{ Policies = @($full | ForEach-Object { $_['displayName'] }); LimitedPolicies = $limited; PoliciesWithoutEffect = $idle; PoliciesWithExclusions = $leftOut; Shortfall = $shortfall }
    if (-not $full.Count) {
        return @{
            Status       = if ($limited.Count) { 'Warning' } else { 'Fail' }
            CurrentValue = "No policy acts on this risk in every case$limitedText"
            Remediation  = 'Create a policy that targets All users and All resources with this risk as its only condition, and exclude only emergency access accounts. Entra admin center > Entra ID > Conditional Access > Policies.'
            Evidence     = $evidence
        }
    }
    $Policy = $full
    $names = ($Policy | ForEach-Object { $_['displayName'] }) -join '; '
    $current = "Yes ($($Policy.Count) policy: $names)"
    # A Pass turns into a Warning when the policies reach everyone but do too little.
    $good = if (-not $shortfall.Count) { @{ Status = 'Pass'; Remediation = 'No action needed.' } }
        elseif ($isUserRisk) { @{ Status = 'Warning'; Remediation = 'Require a password change together with MFA for high user risk, or block access. Entra admin center > Entra ID > Conditional Access > Policies.' } }
        else { @{ Status = 'Warning'; Remediation = 'Require MFA for both medium and high sign-in risk, for all users except emergency access accounts. Entra admin center > Entra ID > Conditional Access > Policies.' } }
    $coverage = $null
    if ($caDirectory) {
        try { $coverage = Get-CaPolicyCoverage -Policy $Policy -Directory $caDirectory -AdminRoleId $adminRoleIds -EmergencyAccountId $caEmergencyIds }
        catch { Register-CaAudienceGap -Reason "$_" -CheckId $CheckId -Status 'Pass' }
    }
    # Without the accounts this Pass is recorded as Unknown by the evidence gap.
    if (-not $coverage) {
        return $good + @{ CurrentValue = "$current$limitedText"; Evidence = $evidence }
    }
    $evidence.EnabledMembers = $coverage.Total
    $evidence.Covered = $coverage.Covered
    $evidence.AdministratorsNotCovered = @($coverage.MissingAdmins | ForEach-Object { $_.UserPrincipalName })
    $evidence.NotCovered = @($coverage.Missing | Select-Object -First 200 | ForEach-Object { $_.UserPrincipalName })
    $evidence.EmergencyAccessLeftOut = @($coverage.Emergency | ForEach-Object { $_.UserPrincipalName })
    $current += ". Covers $($coverage.Covered) of $($coverage.Total) enabled member accounts"
    if ($coverage.Missing.Count -eq 0) {
        $current += ', including every administrator'
        if ($coverage.Emergency.Count) { $current += "; $($coverage.Emergency.Count) emergency access account(s) left out" }
        return $good + @{ CurrentValue = "$current$limitedText"; Evidence = $evidence }
    }
    $current += if ($coverage.MissingAdmins.Count) { ". $($coverage.MissingAdmins.Count) administrator(s) not covered: $(Get-CaNameSummary -Account $coverage.MissingAdmins)" }
                else { ', including every administrator' }
    @{
        Status       = 'Warning'
        CurrentValue = "$current$limitedText"
        Remediation  = 'Target All users in the risk policy and exclude only emergency access accounts. A Microsoft-managed policy can target a group instead of all users: add the missing accounts, administrators first, or create your own policy. Every covered account needs a Microsoft Entra ID P2 license. Entra admin center > Entra ID > Conditional Access > Policies.'
        Evidence     = $evidence
    }
}

# ------------------------------------------------------------------
# 1. MFA Required for Admin Roles (CIS 5.2.2.1)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking CA: MFA for admin roles..."
    # Keep a matching policy with an excluded admin role visible for review.
    $mfaAdminPolicies = @($enabledPolicies | Where-Object { (Test-CaAppliesToAdminSignIn -Policy $_) -and (Test-RequiresMfa -Policy $_) })

    $adminScopes = @($mfaAdminPolicies | ForEach-Object {
        $scope = Get-CaPolicyScope -Policy $_ -Admin
        $scope | Add-Member -NotePropertyName TargetsAdminRole -NotePropertyValue (Test-TargetAdminRole -Policy $_) -PassThru
    })
    $allUserClean = @($adminScopes | Where-Object { $_.FullScope -and -not $_.TargetsAdminRole })
    $adminScoped = @($adminScopes | Where-Object { -not $_.FullScope })

    $mfaAdminEvidence = [PSCustomObject]@{
        PolicyCount            = $mfaAdminPolicies.Count
        PolicyNames            = @($mfaAdminPolicies | ForEach-Object { $_['displayName'] })
        AdminRoleTargetedCount = @($adminScopes | Where-Object { $_.TargetsAdminRole }).Count
        AllUsersCleanCount     = $allUserClean.Count
        AllUsersExcludedCount  = @($adminScoped | Where-Object { -not $_.TargetsAdminRole -and $_.Exclusions.Count }).Count
    }
    if ($mfaAdminPolicies.Count -gt 0) {
        $result = Get-CaAdminRoleResult -Policy $mfaAdminPolicies -Evidence $mfaAdminEvidence -ScopeGuidance 'Check which administrator sign-ins require MFA under these conditions.'
        $settingParams = $result + @{
            Category         = 'Conditional Access'
            Setting          = 'MFA Required for Admin Roles'
            RecommendedValue = 'Require MFA for all administrator roles'
            CheckId          = 'CA-MFA-ADMIN-001'
        }
        Add-Setting @settingParams
    }
    elseif ($securityDefaultsEnabled) {
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'MFA Required for Admin Roles'
            CurrentValue     = 'Covered by Security Defaults'
            RecommendedValue = 'At least 1 policy (or Security Defaults)'
            Status           = 'Info'
            CheckId          = 'CA-MFA-ADMIN-001'
            Remediation      = 'Security Defaults enforces MFA for all admin roles. For granular control, disable Security Defaults and create Conditional Access policies.'
            Evidence         = $mfaAdminEvidence
        }
        Add-Setting @settingParams
    }
    else {
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'MFA Required for Admin Roles'
            CurrentValue     = 'No matching CA policy found'
            RecommendedValue = 'At least 1 policy'
            Status           = 'Fail'
            CheckId          = 'CA-MFA-ADMIN-001'
            Remediation      = 'Create a CA policy: Target admin directory roles > Grant > Require multifactor authentication. Entra admin center > Entra ID > Conditional Access > Policies > New policy.'
            Evidence         = $mfaAdminEvidence
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check CA MFA for admins: $_"
}

# ------------------------------------------------------------------
# 2. MFA Required for All Users (CIS 5.2.2.2)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking CA: MFA for all users..."
    # A policy counts only when MFA is actually required (not "MFA OR compliant
    # device") and it reaches every user and every app; a policy with exclusions
    # or a narrower app scope is Review (#1050).
    $mfaAllPolicies = @($enabledPolicies | Where-Object {
        (Test-TargetAllUser -Policy $_) -and (Test-RequiresMfa -Policy $_)
    })
    $mfaScopes = @($mfaAllPolicies | ForEach-Object { Get-CaPolicyScope -Policy $_ })
    $mfaAllFull = @($mfaScopes | Where-Object { $_.FullScope })
    $mfaAllScoped = @($mfaScopes | Where-Object { -not $_.FullScope })

    $mfaAllEvidence = [PSCustomObject]@{
        PolicyCount       = $mfaAllPolicies.Count
        PolicyNames       = @($mfaAllPolicies | ForEach-Object { $_['displayName'] })
        FullScopeCount    = $mfaAllFull.Count
        ScopedPolicyCount = $mfaAllScoped.Count
    }

    if ($mfaAllFull.Count -gt 0) {
        $names = $mfaAllFull.PolicyName -join '; '
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'MFA Required for All Users'
            CurrentValue     = "Yes ($($mfaAllFull.Count) policy covering all users and all apps: $names)"
            RecommendedValue = 'At least 1 policy'
            Status           = 'Pass'
            CheckId          = 'CA-MFA-ALL-001'
            Remediation      = 'No action needed.'
            Evidence         = $mfaAllEvidence
        }
        Add-Setting @settingParams
    }
    elseif ($mfaAllScoped.Count -gt 0) {
        $review = Get-CaScopeReview -Scopes $mfaAllScoped -Evidence $mfaAllEvidence -ScopeGuidance 'Check which users, apps and sign-ins fall outside the MFA requirement.'
        $settingParams = $review + @{
            Category         = 'Conditional Access'
            Setting          = 'MFA Required for All Users'
            RecommendedValue = 'At least 1 policy covering all users and all cloud apps'
            Status           = 'Review'
            CheckId          = 'CA-MFA-ALL-001'
        }
        Add-Setting @settingParams
    }
    elseif ($securityDefaultsEnabled) {
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'MFA Required for All Users'
            CurrentValue     = 'Covered by Security Defaults'
            RecommendedValue = 'At least 1 policy (or Security Defaults)'
            Status           = 'Info'
            CheckId          = 'CA-MFA-ALL-001'
            Remediation      = 'Security Defaults enforces MFA for all users. For granular control, disable Security Defaults and create Conditional Access policies.'
            Evidence         = $mfaAllEvidence
        }
        Add-Setting @settingParams
    }
    else {
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'MFA Required for All Users'
            CurrentValue     = 'No matching CA policy found'
            RecommendedValue = 'At least 1 policy'
            Status           = 'Fail'
            CheckId          = 'CA-MFA-ALL-001'
            Remediation      = 'Create a CA policy: Target All users > All cloud apps > Grant > Require multifactor authentication. Entra admin center > Entra ID > Conditional Access > Policies > New policy.'
            Evidence         = $mfaAllEvidence
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check CA MFA for all users: $_"
}

# ------------------------------------------------------------------
# 3. Legacy Authentication Blocked (CIS 5.2.2.3)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking CA: Legacy auth blocked..."
    # Blocking legacy auth needs both legacy client types, all users and all apps;
    # a policy aimed at some users or one client type is Review, not Pass (#1050).
    $legacyBlockPolicies = @($enabledPolicies | Where-Object {
        $clientApps = $_['conditions']['clientAppTypes']
        ($clientApps -contains 'exchangeActiveSync' -or $clientApps -contains 'other' -or $clientApps -contains 'all') -and
        # A block on device code flow covers every client type, but legacy sign-in does not use that flow (#1450).
        -not (Get-CaTransferMethod -Policy $_) -and
        ($null -ne $_['grantControls'] -and $_['grantControls']['builtInControls'] -contains 'block')
    })
    $legacyScopes = @($legacyBlockPolicies | ForEach-Object { Get-CaPolicyScope -Policy $_ -Legacy })
    $legacyFull = @($legacyScopes | Where-Object { $_.FullScope })
    $legacyPartial = @($legacyScopes | Where-Object { -not $_.FullScope })

    $legacyAuthEvidence = [PSCustomObject]@{
        PolicyCount       = $legacyBlockPolicies.Count
        PolicyNames       = @($legacyBlockPolicies | ForEach-Object { $_['displayName'] })
        FullScopeCount    = $legacyFull.Count
        ScopedPolicyCount = $legacyPartial.Count
    }

    if ($legacyFull.Count -gt 0) {
        $names = $legacyFull.PolicyName -join '; '
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'Legacy Authentication Blocked'
            CurrentValue     = "Yes ($($legacyFull.Count) policy covering all users and all apps: $names)"
            RecommendedValue = 'At least 1 policy'
            Status           = 'Pass'
            CheckId          = 'CA-LEGACYAUTH-001'
            Remediation      = 'No action needed.'
            Evidence         = $legacyAuthEvidence
        }
        Add-Setting @settingParams
    }
    elseif ($legacyPartial.Count -gt 0) {
        $review = Get-CaScopeReview -Scopes $legacyPartial -Evidence $legacyAuthEvidence -ScopeGuidance 'Check coverage of all users, all cloud apps and both Exchange ActiveSync and Other clients.'
        $settingParams = $review + @{
            Category         = 'Conditional Access'
            Setting          = 'Legacy Authentication Blocked'
            RecommendedValue = 'At least 1 policy blocking Exchange ActiveSync and Other clients for all users and all apps'
            Status           = 'Review'
            CheckId          = 'CA-LEGACYAUTH-001'
        }
        Add-Setting @settingParams
    }
    elseif ($securityDefaultsEnabled) {
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'Legacy Authentication Blocked'
            CurrentValue     = 'Covered by Security Defaults'
            RecommendedValue = 'At least 1 policy (or Security Defaults)'
            Status           = 'Info'
            CheckId          = 'CA-LEGACYAUTH-001'
            Remediation      = 'Security Defaults blocks legacy authentication protocols. For granular control, disable Security Defaults and create Conditional Access policies.'
            Evidence         = $legacyAuthEvidence
        }
        Add-Setting @settingParams
    }
    else {
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'Legacy Authentication Blocked'
            CurrentValue     = 'No matching CA policy found'
            RecommendedValue = 'At least 1 policy'
            Status           = 'Fail'
            CheckId          = 'CA-LEGACYAUTH-001'
            Remediation      = 'Create a CA policy: Target All users > Conditions > Client apps > Exchange ActiveSync clients + Other clients > Grant > Block access. Entra admin center > Entra ID > Conditional Access > Policies.'
            Evidence         = $legacyAuthEvidence
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check CA legacy auth block: $_"
}

# ------------------------------------------------------------------
# 4. Sign-in Frequency for Admins (CIS 5.2.2.4)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking CA: Sign-in frequency for admins..."
    $adminSessionPolicies = @($enabledPolicies | Where-Object {
        (Test-CaAppliesToAdminSignIn -Policy $_) -and
        $null -ne $_['sessionControls'] -and
        $null -ne $_['sessionControls']['signInFrequency'] -and
        $_['sessionControls']['signInFrequency']['isEnabled'] -eq $true -and
        $null -ne $_['sessionControls']['persistentBrowser'] -and
        $_['sessionControls']['persistentBrowser']['mode'] -eq 'never'
    })
    # CIS allows 4 hours at most. A frequency in days is always longer (#1424).
    $signinFreqPolicies = @($adminSessionPolicies | Where-Object {
        $frequency = $_['sessionControls']['signInFrequency']
        $frequency['frequencyInterval'] -eq 'everyTime' -or
        ($frequency['type'] -eq 'hours' -and $null -ne $frequency['value'] -and [int]$frequency['value'] -le 4)
    })

    if ($signinFreqPolicies.Count -gt 0) {
        $result = Get-CaAdminRoleResult -Policy $signinFreqPolicies -ScopeGuidance 'Check which administrator sign-ins the policy leaves out.'
    }
    else {
        $tooLong = @($adminSessionPolicies | ForEach-Object {
            $frequency = $_['sessionControls']['signInFrequency']
            "$($_['displayName']) ($($frequency['value']) $($frequency['type']))"
        })
        $result = @{
            Status       = 'Fail'
            CurrentValue = if ($tooLong.Count) { "No policy asks administrators to sign in again within 4 hours. Longer: $($tooLong -join '; ')" } else { 'No matching CA policy found' }
            Remediation  = 'Create a CA policy: Target admin roles > Session > Sign-in frequency (4 hours or less) + Persistent browser session = Never. Entra admin center > Entra ID > Conditional Access > Policies.'
        }
    }
    $settingParams = $result + @{
        Category         = 'Conditional Access'
        Setting          = 'Sign-in Frequency for Admin Roles'
        RecommendedValue = 'Sign-in frequency of 4 hours or less and no persistent browser session for all administrator roles'
        CheckId          = 'CA-SIGNIN-FREQ-001'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check CA sign-in frequency for admins: $_"
}

# ------------------------------------------------------------------
# 5. Phishing-Resistant MFA for Admins (CIS 5.2.2.5)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking CA: Phishing-resistant MFA for admins..."
    $phishResPolicies = @()
    $unreadPolicies = @()
    $weakStrengths = @()
    foreach ($policy in $enabledPolicies) {
        if (-not (Test-CaAppliesToAdminSignIn -Policy $policy) -or -not (Test-CaRequiresControl -Policy $policy -Control 'authenticationStrength')) { continue }
        $strength = $policy['grantControls']['authenticationStrength']
        $isResistant = Test-CaResistantStrength -Strength $strength
        if ($isResistant) { $phishResPolicies += $policy }
        elseif ($null -eq $isResistant) { $unreadPolicies += $policy }
        else { $weakStrengths += "$($policy['displayName']) (strength: $($strength['displayName']))" }
    }

    $guidance = 'Check which administrator sign-ins the policy leaves out.'
    $result = if ($phishResPolicies.Count) { Get-CaAdminRoleResult -Policy $phishResPolicies -ScopeGuidance $guidance }
    if ($unreadPolicies.Count -and (-not $result -or $result.Status -ne 'Pass')) {
        # Even if every one of these strengths is phishing-resistant, roles that stay
        # uncovered are a finding. Only a Pass depends on what was not read.
        $gapParams = @{
            Source             = "the methods of $($unreadPolicies.Count) authentication strength(s)"
            Reason             = "Graph returned no allowed methods for: $(@($unreadPolicies | ForEach-Object { $_['grantControls']['authenticationStrength']['displayName'] }) -join ', ')"
            CheckId            = @('CA-PHISHRES-001')
            Status             = @('Pass')
            EvidenceSource     = '/v1.0/identity/conditionalAccess/policies'
            PermissionRequired = 'Policy.Read.All'
        }
        Register-EvidenceGap @gapParams
        $result = Get-CaAdminRoleResult -Policy ($phishResPolicies + $unreadPolicies) -ScopeGuidance $guidance
    }
    if (-not $result) {
        $result = @{
            Status       = 'Fail'
            CurrentValue = if ($weakStrengths.Count) { "No policy requires phishing-resistant MFA. These allow weaker methods: $($weakStrengths -join '; ')" } else { 'No matching CA policy found' }
            Remediation  = 'Create a CA policy: Target admin roles > Grant > Require authentication strength > Phishing-resistant MFA. Entra admin center > Entra ID > Conditional Access > Policies.'
        }
    }
    $settingParams = $result + @{
        Category         = 'Conditional Access'
        Setting          = 'Phishing-Resistant MFA for Admins'
        RecommendedValue = 'Phishing-resistant MFA strength for all administrator roles'
        CheckId          = 'CA-PHISHRES-001'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check CA phishing-resistant MFA: $_"
}

# ------------------------------------------------------------------
# 6. User Risk Policy (CIS 5.2.2.6)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking CA: User risk policy..."
    if ($userRiskPolicies.Count -gt 0) {
        $risk = Get-CaRiskCoverageResult -Policy $userRiskPolicies -CheckId 'CA-USERRISK-001'
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'User Risk Policy Configured'
            CurrentValue     = $risk.CurrentValue
            RecommendedValue = 'At least 1 policy that covers every enabled account'
            Status           = $risk.Status
            CheckId          = 'CA-USERRISK-001'
            Remediation      = $risk.Remediation
            Evidence         = $risk.Evidence
        }
        Add-Setting @settingParams
    }
    else {
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'User Risk Policy Configured'
            CurrentValue     = 'No matching CA policy found'
            RecommendedValue = 'At least 1 policy'
            Status           = 'Fail'
            CheckId          = 'CA-USERRISK-001'
            Remediation      = 'Create a CA policy: Target All users > Conditions > User risk > High > Grant > Require password change + MFA. Entra admin center > Entra ID > Conditional Access > Policies.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check CA user risk policy: $_"
}

# ------------------------------------------------------------------
# 7. Sign-in Risk Policy (CIS 5.2.2.7)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking CA: Sign-in risk policy..."
    if ($signinRiskPolicies.Count -gt 0) {
        $risk = Get-CaRiskCoverageResult -Policy $signinRiskPolicies -CheckId 'CA-SIGNINRISK-001'
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'Sign-in Risk Policy Configured'
            CurrentValue     = $risk.CurrentValue
            RecommendedValue = 'At least 1 policy that covers every enabled account'
            Status           = $risk.Status
            CheckId          = 'CA-SIGNINRISK-001'
            Remediation      = $risk.Remediation
            Evidence         = $risk.Evidence
        }
        Add-Setting @settingParams
    }
    else {
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'Sign-in Risk Policy Configured'
            CurrentValue     = 'No matching CA policy found'
            RecommendedValue = 'At least 1 policy'
            Status           = 'Fail'
            CheckId          = 'CA-SIGNINRISK-001'
            Remediation      = 'Create a CA policy: Target All users > Conditions > Sign-in risk > High, Medium > Grant > Require MFA. Entra admin center > Entra ID > Conditional Access > Policies.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check CA sign-in risk policy: $_"
}

# ------------------------------------------------------------------
# 8. Sign-in Risk Blocks Medium and High (CIS 5.2.2.8)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking CA: Sign-in risk blocks medium+high..."
    # The preceding check measures presence. This one measures actual blocks.
    # Separate policies can cover the two levels, but limited scopes cannot
    # establish a tenant-wide block, even when several scopes overlap.
    $covered = @()
    $limited = @()
    foreach ($policy in $enabledPolicies) {
        $levels = @($policy.conditions.signInRiskLevels | Where-Object { $_ -in 'medium', 'high' })
        if (-not $levels.Count -or $policy.grantControls.builtInControls -notcontains 'block') { continue }
        $scope = Get-CaPolicyScope -Policy $policy -SignInRisk
        if ($scope.FullScope) { $covered += $levels }
        else { $limited += $policy.displayName }
    }
    $missing = @('medium', 'high' | Where-Object { $_ -notin $covered })
    $status = if (-not $missing.Count) { 'Pass' }
        elseif ($covered.Count -or $limited.Count) { 'Warning' }
        elseif ($securityDefaultsEnabled) { 'Info' }
        else { 'Fail' }
    $description = if (-not $missing.Count) { 'Medium and high risk blocked for all users and applications' }
        elseif ($status -eq 'Info') { 'Security Defaults enabled. Full risk blocking was not verified.' }
        else { "No full-scope block for $($missing -join ' or ') risk" }
    if ($limited.Count) { $description += ". Limited policies: $($limited -join '; ')" }
    $settingParams = @{
        Category         = 'Conditional Access'
        Setting          = 'Sign-in Risk Blocks Medium+High'
        CurrentValue     = $description
        RecommendedValue = 'Block both medium- and high-risk sign-ins for all users and applications'
        Status           = $status
        CheckId          = 'CA-SIGNINRISK-002'
        Remediation      = if ($status -eq 'Pass') { 'No action needed.' } else {
            'Review the sign-in risk levels, grant controls and exclusions in Conditional Access. Requiring MFA still allows a successful sign-in. Validate any block policy and emergency access before enforcement.'
        }
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check CA sign-in risk block: $_"
}

# ------------------------------------------------------------------
# 9. Compliant/Domain-Joined Device Required (CIS 5.2.2.9)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking CA: Managed device required..."
    # A policy for a user action is judged by the next check, not by this one.
    $devicePolicies = @($enabledPolicies | Where-Object {
        $grantControls = $_['grantControls']
        $apps = if ($_['conditions']) { $_['conditions']['applications'] }
        $null -ne $grantControls -and
        ($grantControls['builtInControls'] -contains 'compliantDevice' -or $grantControls['builtInControls'] -contains 'domainJoinedDevice') -and
        -not ($apps -and @($apps['includeUserActions'] | Where-Object { $_ }).Count)
    })
    $deviceParams = @{
        Policy        = $devicePolicies
        ScopeGuidance = 'Check which users, apps and sign-ins can be reached from an unmanaged device.'
        Remediation   = 'Create a CA policy: Target All users > All cloud apps > Grant > Require device to be marked as compliant (or Microsoft Entra hybrid joined). Select no other control in the same policy. Entra admin center > Entra ID > Conditional Access > Policies.'
    }
    $settingParams = (Get-CaManagedDeviceResult @deviceParams) + @{
        Category         = 'Conditional Access'
        Setting          = 'Managed Device Required'
        RecommendedValue = 'At least 1 policy that requires a managed device for all users and all apps'
        CheckId          = 'CA-DEVICE-001'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check CA managed device requirement: $_"
}

# ------------------------------------------------------------------
# 10. Managed Device for Security Info Registration (CIS 5.2.2.10)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking CA: Managed device for security info registration..."
    $secInfoDevicePolicies = @($enabledPolicies | Where-Object {
        # Indexing a missing conditions block throws, which dropped the check (#1053).
        $conditions = $_['conditions']
        $userActions = if ($conditions -and $conditions['users']) { $conditions['users']['includeUserActions'] }
        if (-not $userActions -and $conditions -and $conditions['applications']) {
            $userActions = $conditions['applications']['includeUserActions']
        }
        ($userActions -contains 'urn:user:registersecurityinfo') -and
        ($null -ne $_['grantControls'] -and ($_['grantControls']['builtInControls'] -contains 'compliantDevice' -or
         $_['grantControls']['builtInControls'] -contains 'domainJoinedDevice'))
    })

    $deviceParams = @{
        Policy        = $secInfoDevicePolicies
        UserAction    = $true
        ScopeGuidance = 'Check who can register security information from an unmanaged device.'
        Remediation   = 'Create a CA policy: Target All users > User actions > Register security information > Grant > Require compliant device (or Microsoft Entra hybrid joined). Select no other control in the same policy. Entra admin center > Entra ID > Conditional Access > Policies.'
    }
    $settingParams = (Get-CaManagedDeviceResult @deviceParams) + @{
        Category         = 'Conditional Access'
        Setting          = 'Managed Device for Security Info Registration'
        RecommendedValue = 'At least 1 policy that requires a managed device for all users'
        CheckId          = 'CA-DEVICE-002'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check CA security info registration device requirement: $_"
}

# ------------------------------------------------------------------
# 11. Sign-in Frequency for Intune Enrollment (CIS 5.2.2.11)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking CA: Sign-in frequency for Intune enrollment..."
    $intuneAppId = 'd4ebce55-015a-49b5-a083-c84d1797ae8c'
    $intuneFreqPolicies = @($enabledPolicies | Where-Object {
        $includeApps = if ($_['conditions'] -and $_['conditions']['applications']) { $_['conditions']['applications']['includeApplications'] }
        ($includeApps -contains $intuneAppId -or $includeApps -contains 'All') -and
        $null -ne $_['sessionControls'] -and
        $null -ne $_['sessionControls']['signInFrequency'] -and
        $_['sessionControls']['signInFrequency']['isEnabled'] -eq $true -and
        $_['sessionControls']['signInFrequency']['frequencyInterval'] -eq 'everyTime'
    })

    $frequencyParams = @{
        Policy        = $intuneFreqPolicies
        App           = $intuneAppId
        ScopeGuidance = 'Check who can enroll a device without signing in again.'
        None          = 'No matching CA policy found'
        Remediation   = 'Create a CA policy: Target All users > Microsoft Intune Enrollment app > Session > Sign-in frequency = Every time. Entra admin center > Entra ID > Conditional Access > Policies.'
    }
    $settingParams = (Get-CaFrequencyResult @frequencyParams) + @{
        Category         = 'Conditional Access'
        Setting          = 'Sign-in Frequency for Intune Enrollment'
        RecommendedValue = 'At least 1 policy for all users'
        CheckId          = 'CA-INTUNE-001'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check CA Intune enrollment sign-in frequency: $_"
}

# ------------------------------------------------------------------
# 12. Device Code Flow Blocked (CIS 5.2.2.12)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking CA: Device code flow blocked..."
    $deviceCodePolicies = @($enabledPolicies | Where-Object {
        (Get-CaTransferMethod -Policy $_) -contains 'deviceCodeFlow' -and
        ($null -ne $_['grantControls'] -and $_['grantControls']['builtInControls'] -contains 'block')
    })

    if ($deviceCodePolicies.Count -gt 0) {
        $names = ($deviceCodePolicies | ForEach-Object { $_['displayName'] }) -join '; '
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'Device Code Flow Blocked'
            CurrentValue     = "Yes ($($deviceCodePolicies.Count) policy: $names)"
            RecommendedValue = 'At least 1 policy'
            Status           = 'Pass'
            CheckId          = 'CA-DEVICECODE-001'
            Remediation      = 'No action needed.'
        }
        Add-Setting @settingParams
    }
    else {
        # Device code flow blocking is a newer CA feature — emit Review if no policies exist
        # as the tenant may not have the feature or may handle it differently
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'Device Code Flow Blocked'
            CurrentValue     = 'No matching CA policy found'
            RecommendedValue = 'At least 1 policy'
            Status           = 'Fail'
            CheckId          = 'CA-DEVICECODE-001'
            Remediation      = 'Create a CA policy: Target All users > Conditions > Authentication flows > Device code flow > Grant > Block access. Entra admin center > Entra ID > Conditional Access > Policies.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check CA device code flow block: $_"
}

# ------------------------------------------------------------------
# 13. Report-Only Policies (stale auditing)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking CA: Report-only policies..."
    $reportOnlyPolicies = @($allPolicies | Where-Object { $_['state'] -eq 'enabledForReportingButNotEnforced' })

    if ($reportOnlyPolicies.Count -eq 0) {
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'Report-Only Policies'
            CurrentValue     = 'None'
            RecommendedValue = 'Review and promote or remove'
            Status           = 'Pass'
            CheckId          = 'CA-REPORTONLY-001'
            Remediation      = 'No action needed.'
        }
        Add-Setting @settingParams
    }
    else {
        $names = ($reportOnlyPolicies | ForEach-Object { $_['displayName'] }) -join '; '
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'Report-Only Policies'
            CurrentValue     = "$($reportOnlyPolicies.Count) policies in report-only: $names"
            RecommendedValue = 'Review and promote or remove'
            Status           = 'Warning'
            CheckId          = 'CA-REPORTONLY-001'
            Remediation      = 'Review report-only policies and either enable enforcement or remove if no longer needed. Entra admin center > Entra ID > Conditional Access > Policies.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check CA report-only policies: $_"
}

# ------------------------------------------------------------------
# 14. Named Locations Risk (IP-based trusted locations)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking CA: Named location risk..."
    $namedLocResponse = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/identity/conditionalAccess/namedLocations' -ErrorAction Stop
    $namedLocations = @(if ($namedLocResponse -and $namedLocResponse['value']) { @($namedLocResponse['value']) } else { @() })
    $ipLocations = @($namedLocations | Where-Object {
        $_['@odata.type'] -eq '#microsoft.graph.ipNamedLocation' -and $_['isTrusted'] -eq $true
    })

    if ($ipLocations.Count -eq 0) {
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'Trusted IP Named Locations'
            CurrentValue     = 'None configured'
            RecommendedValue = 'Use country-based or compliant network locations'
            Status           = 'Pass'
            CheckId          = 'CA-NAMEDLOC-001'
            Remediation      = 'No action needed.'
        }
        Add-Setting @settingParams
    }
    else {
        $names = ($ipLocations | ForEach-Object { $_['displayName'] }) -join '; '
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'Trusted IP Named Locations'
            CurrentValue     = "$($ipLocations.Count) trusted IP locations: $names"
            RecommendedValue = 'Prefer compliant network or country-based locations'
            Status           = 'Review'
            CheckId          = 'CA-NAMEDLOC-001'
            Remediation      = 'IP-based trusted locations can be spoofed via VPN or proxy. Consider Global Secure Access compliant network checks or country-based locations for stronger assurance. Entra admin center > Entra ID > Conditional Access > Named locations.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check CA named locations: $_"
    $gapParams = @{
        Source             = 'named locations'
        Reason             = "$_"
        CheckId            = @('CA-NAMEDLOC-001', 'CA-NAMEDLOC-002')
        Category           = 'Conditional Access'
        SettingName        = @{
            'CA-NAMEDLOC-001' = 'Trusted IP Named Locations'
            'CA-NAMEDLOC-002' = 'Stale Named Location References in CA Policies'
        }
        EvidenceSource     = '/v1.0/identity/conditionalAccess/namedLocations'
        PermissionRequired = 'Policy.Read.All'
    }
    Register-EvidenceGap @gapParams
}

# ------------------------------------------------------------------
# 14b. CIS v7 Conditional Access additions (5.2.2.13-5.2.2.17, #1149)
#
#   CA-SIGNIN-FREQ-002   periodic reauthentication for all users (5.2.2.13)
#   CA-NAMEDLOC-003      trusted named locations defined (5.2.2.14)
#   CA-GEOBLOCK-001      enabled policy blocks by country location (5.2.2.15)
#   CA-TOKENPROT-001     Token Protection enforced (5.2.2.16, beta read)
#   CA-AUTHTRANSFER-001  authentication transfer blocked (5.2.2.17)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking CA: Sign-in frequency for all users..."
    $allUserFreqPolicies = @($enabledPolicies | Where-Object {
        (Test-TargetAllUser -Policy $_) -and
        $null -ne $_['sessionControls'] -and
        $null -ne $_['sessionControls']['signInFrequency'] -and
        $_['sessionControls']['signInFrequency']['isEnabled'] -eq $true
    })
    $frequencyParams = @{
        Policy        = $allUserFreqPolicies
        ScopeGuidance = 'Check which users, apps and sign-ins fall outside the sign-in frequency.'
        None          = 'No enabled All-users policy sets a sign-in frequency'
        Remediation   = 'Create a CA policy: Target All users > All resources > Session > Sign-in frequency (periodic reauthentication). Entra admin center > Entra ID > Conditional Access > Policies.'
    }
    $settingParams = (Get-CaFrequencyResult @frequencyParams) + @{
        Category         = 'Conditional Access'
        Setting          = 'Sign-in Frequency for All Users'
        RecommendedValue = 'At least 1 enabled policy for All users with a sign-in frequency'
        CheckId          = 'CA-SIGNIN-FREQ-002'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check CA sign-in frequency for all users: $_"
}

if ($null -ne $namedLocations) {
    $trustedLocations = @($namedLocations | Where-Object { $_['isTrusted'] -eq $true })
    $trustedNames = ($trustedLocations | ForEach-Object { $_['displayName'] }) -join '; '
    $settingParams = @{
        Category         = 'Conditional Access'
        Setting          = 'Trusted Named Locations Defined'
        CurrentValue     = $(if ($trustedLocations.Count -gt 0) { "$($trustedLocations.Count) trusted location(s): $trustedNames" } else { 'No named location is marked as trusted' })
        RecommendedValue = 'At least 1 named location marked as trusted'
        Status           = $(if ($trustedLocations.Count -gt 0) { 'Pass' } else { 'Fail' })
        CheckId          = 'CA-NAMEDLOC-003'
        Remediation      = 'Define the networks the organisation signs in from as named locations and mark them as trusted. Entra admin center > Entra ID > Conditional Access > Named locations. Prefer compliant network or country locations over IP ranges (see CA-NAMEDLOC-001).'
    }
    Add-Setting @settingParams
}
else {
    $gapParams = @{
        Source             = 'named locations'
        Reason             = 'Named locations could not be read (see CA-NAMEDLOC-001)'
        CheckId            = @('CA-NAMEDLOC-003', 'CA-GEOBLOCK-001')
        Category           = 'Conditional Access'
        SettingName        = @{
            'CA-NAMEDLOC-003' = 'Trusted Named Locations Defined'
            'CA-GEOBLOCK-001' = 'Geographic Access Restriction Policy'
        }
        EvidenceSource     = '/v1.0/identity/conditionalAccess/namedLocations'
        PermissionRequired = 'Policy.Read.All'
    }
    Register-EvidenceGap @gapParams
}

if ($null -ne $namedLocations) {
    $countryLocationIds = @($namedLocations | Where-Object { $_['@odata.type'] -eq '#microsoft.graph.countryNamedLocation' } | ForEach-Object { [string]$_['id'] })
    $geoBlockPolicies = @($enabledPolicies | Where-Object {
        $locCondition = $_['conditions']['locations']
        $referenced = @(if ($locCondition) { @($locCondition['includeLocations']) + @($locCondition['excludeLocations']) })
        $null -ne $_['grantControls'] -and $_['grantControls']['builtInControls'] -contains 'block' -and
        @($referenced | Where-Object { [string]$_ -in $countryLocationIds }).Count -gt 0
    })
    $geoBlockNames = ($geoBlockPolicies | ForEach-Object { $_['displayName'] }) -join '; '
    $settingParams = @{
        Category         = 'Conditional Access'
        Setting          = 'Geographic Access Restriction Policy'
        CurrentValue     = $(if ($geoBlockPolicies.Count -gt 0) { "Yes ($($geoBlockPolicies.Count) policy: $geoBlockNames)" } else { 'No enabled block policy uses a country location' })
        RecommendedValue = 'At least 1 enabled policy that blocks sign-in by country location'
        Status           = $(if ($geoBlockPolicies.Count -gt 0) { 'Pass' } else { 'Fail' })
        CheckId          = 'CA-GEOBLOCK-001'
        Remediation      = 'Create a countries named location and a CA policy that blocks access from every location except the allowed countries (or from the listed countries). Entra admin center > Entra ID > Conditional Access > Policies.'
    }
    Add-Setting @settingParams
}

# ------------------------------------------------------------------
# 14c. Block policies that could lock out every administrator (#1326)
#
# A block policy for all users and all apps with nobody excluded turns one mistake,
# such as a wrong entry in the allowed countries, into a tenant nobody can enter.
# ------------------------------------------------------------------
if ($lockoutPolicies.Count -eq 0) {
    # An empty list after a failed policy read becomes Unknown through the evidence gap.
    $settingParams = @{
        Category         = 'Conditional Access'
        Setting          = 'Administrator Lockout Risk in Block Policies'
        CurrentValue     = 'No enabled policy blocks all users from all apps'
        RecommendedValue = 'Every block policy for all users and all apps excludes an emergency access account'
        Status           = 'Pass'
        CheckId          = 'CA-LOCKOUT-001'
        Remediation      = 'No action needed.'
    }
    Add-Setting @settingParams
}
else {
    $unread = 'exclusions could not be read'
    $lockoutRows = @(foreach ($policy in $lockoutPolicies) {
        $excludedAccounts = @()
        $emergencyAccounts = @()
        $risk = 'excludes no enabled account'
        if (Get-CaExclusionCount -Policy $policy) {
            $risk = $unread
            try {
                if ($caDirectory) {
                    $excludedAccounts = @(Get-CaPolicyAccountId -Policy $policy -Directory $caDirectory -Excluded | ForEach-Object { $caDirectory.Users[$_] })
                    $emergencyAccounts = @($excludedAccounts | Where-Object { $_.Id -in $caEmergencyIds })
                    $risk = if ($emergencyAccounts.Count) { '' }
                        elseif ($excludedAccounts.Count) { "excludes $($excludedAccounts.Count) account(s), none recognised as emergency access" }
                        else { 'excludes no enabled account' }
                }
            }
            catch { Write-Warning "Could not read the accounts excluded from a block policy: $_" }
        }
        [PSCustomObject]@{
            Policy            = [string]$policy['displayName']
            Risk              = $risk
            ExcludedAccounts  = $excludedAccounts.Count
            EmergencyAccounts = @($emergencyAccounts | ForEach-Object { $_.UserPrincipalName })
        }
    })
    if ($lockoutRows.Risk -contains $unread) {
        Register-CaAudienceGap -Reason 'accounts behind the exclusions could not be read' -CheckId 'CA-LOCKOUT-001' -Status 'Pass', 'Warning'
    }
    $lockoutOpen = @($lockoutRows | Where-Object { $_.Risk })
    $lockoutCertain = @($lockoutRows | Where-Object { $_.Risk -eq 'excludes no enabled account' })
    $settingParams = @{
        Category         = 'Conditional Access'
        Setting          = 'Administrator Lockout Risk in Block Policies'
        CurrentValue     = if ($lockoutOpen.Count) { "$($lockoutOpen.Count) of $($lockoutRows.Count) policies that block all users from all apps exclude no emergency access account: " + (($lockoutOpen | ForEach-Object { "$($_.Policy) ($($_.Risk))" }) -join '; ') }
                           else { "All $($lockoutRows.Count) policies that block all users from all apps exclude an emergency access account" }
        RecommendedValue = 'Every block policy for all users and all apps excludes an emergency access account'
        Status           = if ($lockoutCertain.Count) { 'Fail' } elseif ($lockoutOpen.Count) { 'Warning' } else { 'Pass' }
        CheckId          = 'CA-LOCKOUT-001'
        Remediation      = if ($lockoutOpen.Count) { 'Create two cloud-only emergency access accounts with a permanent Global Administrator role, then exclude them from each policy listed. Without them, one wrong location or condition can stop every administrator from signing in. Entra admin center > Entra ID > Conditional Access > Policies.' } else { 'No action needed.' }
        Evidence         = [PSCustomObject]@{ Policies = @($lockoutRows) }
    }
    Add-Setting @settingParams
}

try {
    Write-Verbose "Checking CA: Authentication transfer blocked..."
    $authTransferPolicies = @($enabledPolicies | Where-Object {
        $authFlows = $_['conditions']['authenticationFlows']
        $transferMethods = if ($authFlows) { [string]$authFlows['transferMethods'] } else { '' }
        $transferMethods -match 'authenticationTransfer' -and
        $null -ne $_['grantControls'] -and $_['grantControls']['builtInControls'] -contains 'block'
    })
    $authTransferNames = ($authTransferPolicies | ForEach-Object { $_['displayName'] }) -join '; '
    $settingParams = @{
        Category         = 'Conditional Access'
        Setting          = 'Authentication Transfer Blocked'
        CurrentValue     = $(if ($authTransferPolicies.Count -gt 0) { "Yes ($($authTransferPolicies.Count) policy: $authTransferNames)" } else { 'No matching CA policy found' })
        RecommendedValue = 'At least 1 enabled policy blocking authentication transfer'
        Status           = $(if ($authTransferPolicies.Count -gt 0) { 'Pass' } else { 'Fail' })
        CheckId          = 'CA-AUTHTRANSFER-001'
        Remediation      = 'Create a CA policy: Target All users > Conditions > Authentication flows > Authentication transfer > Grant > Block access. Entra admin center > Entra ID > Conditional Access > Policies.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check CA authentication transfer block: $_"
}

# Token Protection (secureSignInSession) and the agent conditions of CA-AGENTRISK-001 are
# only exposed on the beta CA endpoint.
$betaCaPolicies = $null
try {
    Write-Verbose "Checking CA: Token Protection..."
    $betaCaResponse = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/beta/identity/conditionalAccess/policies' -ErrorAction Stop
    $betaCaPolicies = @(if ($betaCaResponse -and $betaCaResponse['value']) { @($betaCaResponse['value']) } else { @() })
    $tokenProtPolicies = @($betaCaPolicies | Where-Object {
        $_['state'] -eq 'enabled' -and
        $null -ne $_['sessionControls'] -and
        $null -ne $_['sessionControls']['secureSignInSession'] -and
        $_['sessionControls']['secureSignInSession']['isEnabled'] -eq $true
    })
    $tokenProtNames = ($tokenProtPolicies | ForEach-Object { $_['displayName'] }) -join '; '
    $settingParams = @{
        Category         = 'Conditional Access'
        Setting          = 'Token Protection for Sign-in Sessions'
        CurrentValue     = $(if ($tokenProtPolicies.Count -gt 0) { "Yes ($($tokenProtPolicies.Count) policy: $tokenProtNames)" } else { 'No enabled policy requires token protection' })
        RecommendedValue = 'At least 1 enabled policy with Session > Require token protection for sign-in sessions'
        Status           = $(if ($tokenProtPolicies.Count -gt 0) { 'Pass' } else { 'Fail' })
        CheckId          = 'CA-TOKENPROT-001'
        Remediation      = 'Create a CA policy for supported Windows devices and apps: Session > Require token protection for sign-in sessions. Start in report-only mode. Entra admin center > Entra ID > Conditional Access > Policies.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check CA token protection: $_"
    $gapParams = @{
        Source             = 'Conditional Access policies (beta)'
        Reason             = "$_"
        CheckId            = @('CA-TOKENPROT-001', 'CA-AGENTRISK-001')
        Category           = 'Conditional Access'
        SettingName        = @{
            'CA-TOKENPROT-001' = 'Token Protection for Sign-in Sessions'
            'CA-AGENTRISK-001' = 'High-Risk AI Agents Blocked'
        }
        EvidenceSource     = '/beta/identity/conditionalAccess/policies'
        PermissionRequired = 'Policy.Read.All'
    }
    Register-EvidenceGap @gapParams
}

. (Join-Path -Path $_scriptDir -ChildPath 'CaRiskSignalChecks.ps1')

# ------------------------------------------------------------------
# 15. Persistent Browser Session Without Device Compliance
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking CA: Persistent browser sessions..."
    $persistentBrowserPolicies = @($enabledPolicies | Where-Object {
        $sessionControls = $_['sessionControls']
        $persistentBrowser = if ($sessionControls) { $sessionControls['persistentBrowser'] } else { $null }
        $persistentBrowser -and $persistentBrowser['mode'] -eq 'always' -and $persistentBrowser['isEnabled'] -eq $true
    })

    # Check if any of those also require device compliance
    $persistentWithoutDevice = @($persistentBrowserPolicies | Where-Object {
        $grantControls = @(if ($null -ne $_['grantControls']) { $_['grantControls']['builtInControls'] } else { @() })
        -not ($grantControls -contains 'compliantDevice' -or $grantControls -contains 'domainJoinedDevice')
    })

    if ($persistentWithoutDevice.Count -eq 0) {
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'Persistent Browser Without Device Compliance'
            CurrentValue     = 'None'
            RecommendedValue = 'No persistent sessions without device compliance'
            Status           = 'Pass'
            CheckId          = 'CA-SESSION-001'
            Remediation      = 'No action needed.'
        }
        Add-Setting @settingParams
    }
    else {
        $names = ($persistentWithoutDevice | ForEach-Object { $_['displayName'] }) -join '; '
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'Persistent Browser Without Device Compliance'
            CurrentValue     = "$($persistentWithoutDevice.Count) policies allow persistent sessions without device compliance: $names"
            RecommendedValue = 'No persistent sessions without device compliance'
            Status           = 'Warning'
            CheckId          = 'CA-SESSION-001'
            Remediation      = 'Persistent browser sessions on unmanaged devices increase the risk of session hijacking. Require device compliance or remove persistent browser grants. Entra admin center > Entra ID > Conditional Access > Policies.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check CA persistent browser sessions: $_"
}

# ------------------------------------------------------------------
# 16. Combined Sign-in Risk + User Risk Anti-Pattern
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking CA: Risk policy anti-pattern..."
    $combinedRiskPolicies = @($enabledPolicies | Where-Object {
        $conditions = $_['conditions']
        $signInRisk = $conditions['signInRiskLevels']
        $userRisk = $conditions['userRiskLevels']
        ($signInRisk -and $signInRisk.Count -gt 0) -and ($userRisk -and $userRisk.Count -gt 0)
    })

    if ($combinedRiskPolicies.Count -eq 0) {
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'Combined Risk Policy Anti-Pattern'
            CurrentValue     = 'None'
            RecommendedValue = 'Separate sign-in risk and user risk into distinct policies'
            Status           = 'Pass'
            CheckId          = 'CA-RISKPOLICY-001'
            Remediation      = 'No action needed.'
        }
        Add-Setting @settingParams
    }
    else {
        $names = ($combinedRiskPolicies | ForEach-Object { $_['displayName'] }) -join '; '
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'Combined Risk Policy Anti-Pattern'
            CurrentValue     = "$($combinedRiskPolicies.Count) policies combine both risk types: $names"
            RecommendedValue = 'Separate sign-in risk and user risk into distinct policies'
            Status           = 'Warning'
            CheckId          = 'CA-RISKPOLICY-001'
            Remediation      = 'Combining sign-in risk and user risk in one CA policy creates an AND condition -- both must be true to trigger. Microsoft recommends separate policies for each risk type. Entra admin center > Entra ID > Conditional Access > Policies.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check CA risk policy anti-pattern: $_"
}

# ------------------------------------------------------------------
# 17. Directory Role Coverage Gaps
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking CA: Role coverage gaps..."
    # Get active role assignments to find which Tier-0 roles are actually in use
    $roleAssignments = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/roleManagement/directory/roleAssignments?$top=999' -ErrorAction Stop
    $activeRoleIds = @($roleAssignments['value'] | ForEach-Object { $_['roleDefinitionId'] } | Sort-Object -Unique)

    # Find CA policies that target specific directory roles (not "All users")
    $roleTargetingPolicies = @($enabledPolicies | Where-Object {
        $includeRoles = $_.conditions.users.includeRoles
        $includeRoles -and $includeRoles.Count -gt 0
    })

    if ($roleTargetingPolicies.Count -eq 0) {
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'Tier-0 Role Coverage in CA Policies'
            CurrentValue     = 'No role-targeted CA policies found'
            RecommendedValue = 'Target active privileged roles'
            Status           = 'Review'
            CheckId          = 'CA-ROLECOVERAGE-001'
            Remediation      = 'Consider creating CA policies that specifically target privileged directory roles with stricter controls (phishing-resistant MFA, compliant devices).'
        }
        Add-Setting @settingParams
    }
    else {
        # Collect all roles covered by CA policies
        $coveredRoles = [System.Collections.Generic.HashSet[string]]::new()
        foreach ($p in $roleTargetingPolicies) {
            foreach ($r in $p.conditions.users.includeRoles) {
                [void]$coveredRoles.Add($r)
            }
        }
        # Find active Tier-0 roles not covered by any CA policy
        $tier0Roles = @($adminRoleIds | Where-Object { $_ -in $activeRoleIds })
        $uncoveredRoles = @($tier0Roles | Where-Object { -not $coveredRoles.Contains($_) })

        if ($uncoveredRoles.Count -eq 0) {
            $settingParams = @{
                Category         = 'Conditional Access'
                Setting          = 'Tier-0 Role Coverage in CA Policies'
                CurrentValue     = "All $($tier0Roles.Count) active Tier-0 roles covered"
                RecommendedValue = 'All active privileged roles covered'
                Status           = 'Pass'
                CheckId          = 'CA-ROLECOVERAGE-001'
                Remediation      = 'No action needed.'
            }
            Add-Setting @settingParams
        }
        else {
            $settingParams = @{
                Category         = 'Conditional Access'
                Setting          = 'Tier-0 Role Coverage in CA Policies'
                CurrentValue     = "$($uncoveredRoles.Count) of $($tier0Roles.Count) active Tier-0 roles not targeted by any CA policy"
                RecommendedValue = 'All active privileged roles covered'
                Status           = 'Warning'
                CheckId          = 'CA-ROLECOVERAGE-001'
                Remediation      = 'Add the uncovered role IDs to existing admin-targeted CA policies. Entra admin center > Entra ID > Conditional Access > Policies > select the policy > Users > Include roles.'
            }
            Add-Setting @settingParams
        }
    }
}
catch {
    Write-Warning "Could not check CA role coverage: $_"
    $gapParams = @{
        Source             = 'directory role assignments'
        Reason             = "$_"
        CheckId            = @('CA-ROLECOVERAGE-001')
        Category           = 'Conditional Access'
        SettingName        = @{ 'CA-ROLECOVERAGE-001' = 'Tier-0 Role Coverage in CA Policies' }
        EvidenceSource     = '/v1.0/roleManagement/directory/roleAssignments'
        PermissionRequired = 'RoleManagement.Read.Directory'
    }
    Register-EvidenceGap @gapParams
}

# ------------------------------------------------------------------
# 18. Empty-Target Policies (Fallback Catch-All)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking CA: Empty-target policies..."
    # A policy for guests, workload identities or AI agents has no users, groups or roles.
    # Graph names agents only in the beta policies.
    $otherTargetIds = @(@($enabledPolicies) + @($betaCaPolicies) | Where-Object {
        $clients = $_.conditions.clientApplications
        $agents = $_.conditions.agents
        # Graph returns these objects on every policy, mostly with empty lists.
        $_.conditions.users.includeGuestsOrExternalUsers -or $clients.servicePrincipalFilter -or $clients.agentIdServicePrincipalFilter -or $agents.agentFilter -or
            @(@($clients.includeServicePrincipals) + @($clients.includeAgentIdServicePrincipals) + @($agents.includeAgentUsers) | Where-Object { $_ }).Count
    } | ForEach-Object { $_['id'] })
    $emptyTargetPolicies = @($enabledPolicies | Where-Object {
        if ($_['id'] -in $otherTargetIds) { return $false }
        $users         = $_['conditions']['users']
        $includeUsers  = $users['includeUsers']
        $includeGroups = $users['includeGroups']
        $includeRoles  = $users['includeRoles']
        $noUsers  = (-not $includeUsers)  -or ($includeUsers.Count  -eq 0) -or ($includeUsers  -contains 'None')
        $noGroups = (-not $includeGroups) -or ($includeGroups.Count -eq 0)
        $noRoles  = (-not $includeRoles)  -or ($includeRoles.Count  -eq 0)
        $noUsers -and $noGroups -and $noRoles
    })

    if ($emptyTargetPolicies.Count -eq 0) {
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'CA Policies with Empty Include Targets'
            CurrentValue     = 'None'
            RecommendedValue = 'All enabled CA policies should target at least one user, group, or role'
            Status           = 'Pass'
            CheckId          = 'CA-FALLBACK-001'
            Remediation      = 'No action needed.'
        }
        Add-Setting @settingParams
    }
    else {
        $names = ($emptyTargetPolicies | ForEach-Object { $_['displayName'] }) -join '; '
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'CA Policies with Empty Include Targets'
            CurrentValue     = "$($emptyTargetPolicies.Count) enabled policies have no include targets: $names"
            RecommendedValue = 'All enabled CA policies should target at least one user, group, or role'
            Status           = 'Warning'
            CheckId          = 'CA-FALLBACK-001'
            Remediation      = 'Enabled CA policies with no include targets apply to no users and create operational noise. Configure meaningful include targets or disable the policy. Entra admin center > Entra ID > Conditional Access > Policies.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check CA empty-target policies: $_"
}

# ------------------------------------------------------------------
# 19. Stale Named Location References
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking CA: Stale named location references..."
    # System placeholder values are not real location IDs -- skip them
    $systemLocationIds = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]@('All', 'AllTrusted', 'MFA'),
        [System.StringComparer]::OrdinalIgnoreCase
    )
    # $namedLocations populated by check 14 (IP named locations); may be $null if that check threw
    $knownLocationIds = [System.Collections.Generic.HashSet[string]]::new()
    if ($namedLocations) {
        foreach ($loc in $namedLocations) {
            if ($loc['id']) { [void]$knownLocationIds.Add($loc['id']) }
        }
    }

    # Only evaluate when we have authoritative location data
    if ($knownLocationIds.Count -gt 0) {
        $staleLocPolicies = @($enabledPolicies | Where-Object {
            $locations = $_['conditions']['locations']
            if (-not $locations) { return $false }
            $allRefs = @()
            if ($locations['includeLocations']) { $allRefs += @($locations['includeLocations']) }
            if ($locations['excludeLocations']) { $allRefs += @($locations['excludeLocations']) }
            $staleRefs = @($allRefs | Where-Object { -not $systemLocationIds.Contains($_) -and -not $knownLocationIds.Contains($_) })
            $staleRefs.Count -gt 0
        })

        if ($staleLocPolicies.Count -eq 0) {
            $settingParams = @{
                Category         = 'Conditional Access'
                Setting          = 'Stale Named Location References in CA Policies'
                CurrentValue     = 'None'
                RecommendedValue = 'All referenced named locations should exist'
                Status           = 'Pass'
                CheckId          = 'CA-NAMEDLOC-002'
                Remediation      = 'No action needed.'
            }
            Add-Setting @settingParams
        }
        else {
            $names = ($staleLocPolicies | ForEach-Object { $_['displayName'] }) -join '; '
            $settingParams = @{
                Category         = 'Conditional Access'
                Setting          = 'Stale Named Location References in CA Policies'
                CurrentValue     = "$($staleLocPolicies.Count) policies reference deleted named locations: $names"
                RecommendedValue = 'All referenced named locations should exist'
                Status           = 'Fail'
                CheckId          = 'CA-NAMEDLOC-002'
                Remediation      = 'The referenced named locations have been deleted. These policies may not evaluate correctly, creating unpredictable enforcement. Update or remove the stale location references. Entra admin center > Entra ID > Conditional Access > Named locations.'
            }
            Add-Setting @settingParams
        }
    }
}
catch {
    Write-Warning "Could not check CA stale named location references: $_"
}

# ------------------------------------------------------------------
# 20. Stale Group References in CA Policies
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking CA: Stale group references..."
    # Collect all unique group IDs referenced across enabled policies
    $groupIdSet = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($policy in $enabledPolicies) {
        $users = $policy['conditions']['users']
        if ($users['includeGroups']) { foreach ($g in $users['includeGroups']) { [void]$groupIdSet.Add($g) } }
        if ($users['excludeGroups']) { foreach ($g in $users['excludeGroups']) { [void]$groupIdSet.Add($g) } }
    }

    if ($groupIdSet.Count -gt 0) {
        # Every referenced group is checked, 1000 ids per request (#1050). The
        # former per-group lookup stopped at 50 and still reported "None".
        $groupIdsToCheck = @($groupIdSet)
        $staleGroupIds = [System.Collections.Generic.HashSet[string]]::new()
        $groupLookupErrors = [System.Collections.Generic.List[string]]::new()
        for ($i = 0; $i -lt $groupIdsToCheck.Count; $i += 1000) {
            $chunk = @($groupIdsToCheck[$i..([Math]::Min($i + 999, $groupIdsToCheck.Count - 1))])
            try {
                $lookupParams = @{
                    Method      = 'POST'
                    Uri         = '/v1.0/directoryObjects/getByIds'
                    Body        = @{ ids = $chunk; types = @('group') }
                    ErrorAction = 'Stop'
                }
                $found = Invoke-SafeGraphRequest @lookupParams
                $foundIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                foreach ($obj in @($found['value'])) { if ($obj -and $obj['id']) { [void]$foundIds.Add([string]$obj['id']) } }
                foreach ($gid in $chunk) { if (-not $foundIds.Contains($gid)) { [void]$staleGroupIds.Add($gid) } }
            }
            catch {
                # The groups in this chunk were not verified, not found missing.
                $groupLookupErrors.Add("$_")
            }
        }
        if ($groupLookupErrors.Count -gt 0) {
            # A stale reference that was found is still a valid Fail; only a clean
            # result is unsupported when some groups could not be checked (#1048).
            $gapParams = @{
                Source             = "group lookups for $($groupIdsToCheck.Count) referenced group(s)"
                Reason             = $groupLookupErrors[0]
                CheckId            = @('CA-STALEREF-001')
                Status             = @('Pass')
                EvidenceSource     = '/v1.0/directoryObjects/getByIds'
                PermissionRequired = 'Group.Read.All'
            }
            Register-EvidenceGap @gapParams
        }

        # Map stale group IDs back to affected policy names
        $stalePolicies = @($enabledPolicies | Where-Object {
            $users = $_['conditions']['users']
            $allGroupRefs = @()
            if ($users['includeGroups']) { $allGroupRefs += @($users['includeGroups']) }
            if ($users['excludeGroups']) { $allGroupRefs += @($users['excludeGroups']) }
            (@($allGroupRefs | Where-Object { $staleGroupIds.Contains($_) })).Count -gt 0
        })

        if ($stalePolicies.Count -eq 0) {
            $settingParams = @{
                Category         = 'Conditional Access'
                Setting          = 'Stale Group References in CA Policies'
                CurrentValue     = "None ($($groupIdsToCheck.Count) referenced group(s) checked)"
                RecommendedValue = 'All referenced groups should exist'
                Status           = 'Pass'
                CheckId          = 'CA-STALEREF-001'
                Remediation      = 'No action needed.'
            }
            Add-Setting @settingParams
        }
        else {
            $names = ($stalePolicies | ForEach-Object { $_['displayName'] }) -join '; '
            $settingParams = @{
                Category         = 'Conditional Access'
                Setting          = 'Stale Group References in CA Policies'
                CurrentValue     = "$($stalePolicies.Count) policies reference deleted groups: $names"
                RecommendedValue = 'All referenced groups should exist'
                Status           = 'Fail'
                CheckId          = 'CA-STALEREF-001'
                Remediation      = 'CA policies with deleted group references may not enforce correctly, creating silent security gaps. Remove or replace the stale group references. Entra admin center > Entra ID > Conditional Access > Policies.'
            }
            Add-Setting @settingParams
        }
    }
    else {
        $settingParams = @{
            Category         = 'Conditional Access'
            Setting          = 'Stale Group References in CA Policies'
            CurrentValue     = 'No group-targeted policies'
            RecommendedValue = 'All referenced groups should exist'
            Status           = 'Pass'
            CheckId          = 'CA-STALEREF-001'
            Remediation      = 'No action needed.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check CA stale group references: $_"
}

# ------------------------------------------------------------------
# Output
# ------------------------------------------------------------------
Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'Conditional Access'
