# -------------------------------------------------------------------
# Entra ID -- Microsoft 365 Copilot licence inventory (#1139)
# Runs in shared scope: $settings, $checkIdCounter, Add-Setting
#
#   COPILOT-LICENSE-001    Copilot seats purchased and assigned (Info)
#   COPILOT-WEBSEARCH-001  Web search (web grounding) off (#1141)
#   COPILOT-OPENFILES-001  Copilot access to open files blocked (#1141)
#   COPILOT-HARMFUL-001    Harmful content protections on (#1141)
#   COPILOT-AGENTS-001     Agent inventory by publisher type (#1142)
#   COPILOT-AGENTGOV-001   Agent sharing and publisher controls (#1143)
#
# Detects Copilot by service plan, not SKU GUID (#881): Microsoft sells
# Copilot under several SKUs (enterprise, business, education, add-ons) and
# they all carry the same Copilot service plans. The other Copilot checks are
# gated on these plans through controls/licensing-overlay.json.
# -------------------------------------------------------------------

$copilotServicePlanIds = @(
    'a62f8878-de10-42f3-b68f-6149a25ceb97'  # M365_COPILOT_APPS
    '3f30311c-6b1e-48a4-ab79-725b469da960'  # M365_COPILOT_BUSINESS_CHAT
)

$copilotSkuList = $null
try {
    Write-Verbose 'Checking Microsoft 365 Copilot licences...'
    $copilotSkuResp = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/subscribedSkus' -ErrorAction Stop
    $copilotSkuList = @(if ($copilotSkuResp -and $copilotSkuResp['value']) { @($copilotSkuResp['value']) })
}
catch {
    Write-Warning "Could not read subscribed SKUs for Copilot: $($_.Exception.Message)"
    $gapParams = @{
        Source             = 'Subscribed licence SKUs'
        Reason             = "$_"
        CheckId            = @('COPILOT-LICENSE-001')
        Category           = 'Copilot'
        SettingName        = @{ 'COPILOT-LICENSE-001' = 'Microsoft 365 Copilot Licences' }
        EvidenceSource     = '/v1.0/subscribedSkus'
        PermissionRequired = 'Organization.Read.All'
    }
    Register-EvidenceGap @gapParams
}

if ($null -ne $copilotSkuList) {
    $copilotSkus = @($copilotSkuList | Where-Object {
        $_ -and $_['capabilityStatus'] -ne 'Deleted' -and
        @(@($_['servicePlans']) | Where-Object { $_ -and [string]$_['servicePlanId'] -in $copilotServicePlanIds }).Count -gt 0
    })

    if ($copilotSkus.Count -eq 0) {
        $currentValue = 'No Microsoft 365 Copilot licences'
    }
    else {
        $purchased = 0
        $assigned = 0
        $skuNames = foreach ($sku in $copilotSkus) {
            $enabledUnits = if ($sku['prepaidUnits']) { [int]$sku['prepaidUnits']['enabled'] } else { 0 }
            $purchased += $enabledUnits
            $assigned += [int]$sku['consumedUnits']
            "$($sku['skuPartNumber']) ($($sku['capabilityStatus']))"
        }
        $currentValue = "$assigned of $purchased Copilot seats assigned: $(@($skuNames) -join ', ')"
    }

    $settingParams = @{
        Category         = 'Copilot'
        Setting          = 'Microsoft 365 Copilot Licences'
        CurrentValue     = $currentValue
        RecommendedValue = 'Inventory: Copilot governance checks apply when seats are assigned'
        Status           = 'Info'
        CheckId          = 'COPILOT-LICENSE-001'
        Remediation      = 'No action needed. Before assigning Copilot seats, review SharePoint oversharing (Anyone links, default link type, site access), sensitivity labels and DLP for the Copilot location.'
    }
    Add-Setting @settingParams
}

# -------------------------------------------------------------------
# Copilot governance settings (#1141, #1142, #1143)
# Gated on the Copilot service plans found above: no seats means NotLicensed.
# When the licence read failed ($null), the checks still run.
# -------------------------------------------------------------------

$copilotLicensed = $null
if ($null -ne $copilotSkuList) { $copilotLicensed = ($copilotSkus.Count -gt 0) }

function Get-CopilotGraphErrorStatus {
    # HTTP status of a failed Graph call, from the SDK exception or its message.
    param([Parameter(Mandatory)][System.Management.Automation.ErrorRecord]$ErrorRecord)
    $code = 0
    try { $code = [int]$ErrorRecord.Exception.Response.StatusCode } catch { Write-Debug 'No response status property.' }
    if (-not $code) {
        try { $code = [int]$ErrorRecord.Exception.ResponseStatusCode } catch { Write-Debug 'No SDK status property.' }
    }
    if (-not $code) {
        $text = "$($ErrorRecord.Exception.Message) $($ErrorRecord.ErrorDetails.Message)"
        if ($text -match 'Unprocessable|groupScopedSettingNotSupported|\b422\b') { $code = 422 }
        elseif ($text -match 'Forbidden|\b403\b') { $code = 403 }
        elseif ($text -match 'NotFound|unsupportedSetting|\b404\b') { $code = 404 }
        elseif ($text -match 'Unauthorized|\b401\b') { $code = 401 }
    }
    return $code
}

$copilotAuthType = ''
try {
    $copilotMgContext = Get-MgContext -ErrorAction Stop
    if ($copilotMgContext) { $copilotAuthType = [string]$copilotMgContext.AuthType }
}
catch {
    Write-Verbose "Could not read the Graph context: $($_.Exception.Message)"
}

# --- #1141: Copilot tenant policy settings (delegated-only beta API) -----------
$copilotPolicyChecks = @(
    @{
        CheckId     = 'COPILOT-WEBSEARCH-001'
        SettingId   = 'microsoft.copilot.allowwebsearch'
        Setting     = 'Copilot Web Search (Web Grounding)'
        Recommended = 'Off (0), or limited to selected groups by a group-scoped policy'
        Remediation = 'Microsoft 365 Apps admin center > Customization > Policy Management: set "Allow web search in Copilot" to Disabled for the tenant, or scope it to the groups that need web grounding.'
    }
    @{
        CheckId     = 'COPILOT-OPENFILES-001'
        SettingId   = 'microsoft.copilot.blockaccesstoopenfiles'
        Setting     = 'Copilot Access to Open Files'
        Recommended = 'Blocked (1) where labelled content must not be summarised from open documents'
        Remediation = 'Microsoft 365 Apps admin center > Customization > Policy Management: review the policy that blocks Copilot access to open files against your sensitivity label policy.'
    }
    @{
        CheckId     = 'COPILOT-HARMFUL-001'
        SettingId   = 'microsoft.copilot.harmfulcontentprotections'
        Setting     = 'Copilot Harmful Content Protections'
        Recommended = 'On (1)'
        Remediation = 'Microsoft 365 Apps admin center > Customization > Policy Management: turn on harmful content protections for Copilot for the whole tenant.'
    }
)

if ($copilotLicensed -eq $false) {
    foreach ($check in $copilotPolicyChecks) {
        $settingParams = @{
            Category         = 'Copilot'
            Setting          = $check.Setting
            CurrentValue     = 'No Microsoft 365 Copilot licences'
            RecommendedValue = $check.Recommended
            Status           = 'NotLicensed'
            CheckId          = $check.CheckId
            Remediation      = "Applies once Microsoft 365 Copilot seats are assigned. $($check.Remediation)"
        }
        Add-Setting @settingParams
    }
}
elseif ($copilotAuthType -eq 'AppOnly') {
    # Application permission is rejected with 403 on this API: never Pass.
    $gapParams = @{
        Source             = 'Copilot policy settings (delegated sign-in only)'
        Reason             = 'The Copilot policy settings API accepts only delegated sign-in; this run used an app-only (certificate or secret) connection.'
        CheckId            = @($copilotPolicyChecks | ForEach-Object { $_.CheckId })
        Category           = 'Copilot'
        SettingName        = @{}
        EvidenceSource     = '/beta/copilot/admin/policySettings/{id}'
        PermissionRequired = 'CopilotPolicySettings.Read (delegated)'
    }
    foreach ($check in $copilotPolicyChecks) { $gapParams.SettingName[$check.CheckId] = $check.Setting }
    Register-EvidenceGap @gapParams
}
else {
    foreach ($check in $copilotPolicyChecks) {
        $policyValue = $null
        $groupScoped = $false
        $readOk = $true
        try {
            # Single object whose 'value' property is a string or null, so not
            # Invoke-SafeGraphRequest: it would read 'value' as a collection page.
            $policyResp = Invoke-MgGraphRequest -Method GET -Uri "/beta/copilot/admin/policySettings/$($check.SettingId)" -ErrorAction Stop
            if ($policyResp -and $null -ne $policyResp['value']) { $policyValue = [string]$policyResp['value'] }
        }
        catch {
            $httpStatus = Get-CopilotGraphErrorStatus -ErrorRecord $_
            if ($httpStatus -eq 422) {
                $groupScoped = $true
            }
            else {
                $readOk = $false
                # 404 unsupportedSetting: Microsoft's API does not expose this ID (yet).
                $gapReason = if ($httpStatus -eq 404) { "The Copilot policy settings API does not support $($check.SettingId) yet (404 unsupportedSetting). Confirm the setting in the Microsoft 365 Apps admin center." } else { "$_" }
                $gapParams = @{
                    Source             = "Copilot policy setting $($check.SettingId)"
                    Reason             = $gapReason
                    CheckId            = @($check.CheckId)
                    Category           = 'Copilot'
                    SettingName        = @{ $check.CheckId = $check.Setting }
                    EvidenceSource     = "/beta/copilot/admin/policySettings/$($check.SettingId)"
                    PermissionRequired = 'CopilotPolicySettings.Read (delegated)'
                }
                Register-EvidenceGap @gapParams
            }
        }
        if (-not $readOk) { continue }

        # Default: Review. Only a tenant-level value we can read decides Pass/Warning/Fail.
        $status = 'Review'
        if ($groupScoped) {
            $currentValue = 'Configured in a group-scoped policy (not readable through Graph)'
        }
        elseif ($null -eq $policyValue) {
            $currentValue = 'Not configured at tenant level (Microsoft default applies)'
        }
        else {
            $currentValue = "Tenant policy value: $policyValue"
        }

        if (-not $groupScoped) {
            switch ($check.CheckId) {
                'COPILOT-WEBSEARCH-001' {
                    # Unset means web search is on.
                    $status = if ($policyValue -eq '0') { 'Pass' } else { 'Warning' }
                }
                'COPILOT-OPENFILES-001' {
                    if ($policyValue -eq '1') { $status = 'Pass' }
                }
                'COPILOT-HARMFUL-001' {
                    if ($policyValue -eq '1') { $status = 'Pass' }
                    elseif ($policyValue -eq '0') { $status = 'Fail' }
                }
            }
        }

        $settingParams = @{
            Category         = 'Copilot'
            Setting          = $check.Setting
            CurrentValue     = $currentValue
            RecommendedValue = $check.Recommended
            Status           = $status
            CheckId          = $check.CheckId
            Remediation      = $check.Remediation
            EvidenceSource   = "/beta/copilot/admin/policySettings/$($check.SettingId)"
        }
        Add-Setting @settingParams
    }
}

# --- #1142: agent inventory from the Copilot package catalog (app-only works) ---
$agentPackages = $null
try {
    Write-Verbose 'Reading the Copilot agent catalog...'
    # Hold the helper's collection warning until we know the 403 is not the licence gate,
    # which is an expected NotLicensed answer rather than a collection problem.
    $agentWarnings = $null
    $agentResp = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/copilot/admin/catalog/packages' -ErrorAction Stop -WarningAction SilentlyContinue -WarningVariable agentWarnings
    $agentPackages = @(if ($agentResp -and $agentResp['value']) { @($agentResp['value']) })
}
catch {
    $agentError = "$($_.Exception.Message) $($_.ErrorDetails.Message)"
    $agentCloud = $null
    try { $agentCloud = [string](Get-MgContext -ErrorAction Stop).Environment } catch { Write-Verbose "Could not read the Graph environment: $($_.Exception.Message)" }
    if ($agentCloud -in @('USGov', 'USGovDoD', 'China') -and $agentError -match '\b400\b|BadRequest') {
        # #1244: GCC High / DoD answer 400 for the catalog; the API is not served there.
        $settingParams = @{
            Category         = 'Copilot'
            Setting          = 'Copilot Agent Inventory'
            CurrentValue     = "The Copilot agent catalog API is not available in the $agentCloud cloud"
            RecommendedValue = 'Every custom, shared and third-party agent is known, owned and approved; unapproved agents are blocked'
            Status           = 'NotApplicable'
            CheckId          = 'COPILOT-AGENTS-001'
            Remediation      = 'Review agents in the Microsoft 365 admin center > Agents, where available in this cloud.'
            EvidenceSource   = '/v1.0/copilot/admin/catalog/packages'
        }
        Add-Setting @settingParams
    }
    elseif ($agentError -match 'licensed for Agent 365|Agent 365 Graph APIs') {
        # 403 licence gate: the catalog API needs an Agent 365 licence.
        $settingParams = @{
            Category         = 'Copilot'
            Setting          = 'Copilot Agent Inventory'
            CurrentValue     = 'The agent catalog API requires an Agent 365 licence'
            RecommendedValue = 'Every custom, shared and third-party agent is known, owned and approved; unapproved agents are blocked'
            Status           = 'NotLicensed'
            CheckId          = 'COPILOT-AGENTS-001'
            Remediation      = 'Without Agent 365 the catalog cannot be read through Graph. Review agents in Microsoft 365 admin center > Agents > All agents.'
            EvidenceSource   = '/v1.0/copilot/admin/catalog/packages'
        }
        Add-Setting @settingParams
    }
    else {
        foreach ($warning in @($agentWarnings)) { Write-Warning "$warning" }
        Write-Warning "Could not read the Copilot agent catalog: $($_.Exception.Message)"
        $gapParams = @{
            Source             = 'Copilot agent catalog'
            Reason             = "$_"
            CheckId            = @('COPILOT-AGENTS-001')
            Category           = 'Copilot'
            SettingName        = @{ 'COPILOT-AGENTS-001' = 'Copilot Agent Inventory' }
            EvidenceSource     = '/v1.0/copilot/admin/catalog/packages'
            PermissionRequired = 'CopilotPackages.Read.All'
        }
        Register-EvidenceGap @gapParams
    }
}

if ($null -ne $agentPackages) {
    $agentCounts = [ordered]@{ microsoft = 0; custom = 0; shared = 0; external = 0; other = 0 }
    $reviewAgents = [System.Collections.Generic.List[string]]::new()
    foreach ($pkg in $agentPackages) {
        if (-not $pkg) { continue }
        $pkgType = ([string]$pkg['type']).ToLowerInvariant()
        if (-not $agentCounts.Contains($pkgType)) { $pkgType = 'other' }
        $agentCounts[$pkgType]++
        if ($pkgType -ne 'microsoft' -and -not [bool]$pkg['isBlocked']) {
            $publisher = if ($pkg['publisher']) { " ($($pkg['publisher']))" } else { '' }
            $reviewAgents.Add("$($pkg['displayName'])$publisher [$pkgType, $($pkg['availableTo'])]")
        }
    }
    $countText = ($agentCounts.Keys | Where-Object { $agentCounts[$_] -gt 0 } | ForEach-Object { "$($agentCounts[$_]) $_" }) -join ', '
    if (-not $countText) { $countText = 'no agents' }

    if ($reviewAgents.Count -eq 0) {
        $agentStatus = 'Pass'
        $currentValue = "Catalog: $countText. No unblocked custom, shared or third-party agents."
    }
    else {
        $agentStatus = 'Review'
        $listed = @($reviewAgents | Sort-Object | Select-Object -First 25) -join '; '
        $more = if ($reviewAgents.Count -gt 25) { "; and $($reviewAgents.Count - 25) more" } else { '' }
        $currentValue = "Catalog: $countText. $($reviewAgents.Count) unblocked non-Microsoft agent(s) to review: $listed$more"
    }

    $settingParams = @{
        Category         = 'Copilot'
        Setting          = 'Copilot Agent Inventory'
        CurrentValue     = $currentValue
        RecommendedValue = 'Every custom, shared and third-party agent is known, owned and approved; unapproved agents are blocked'
        Status           = $agentStatus
        CheckId          = 'COPILOT-AGENTS-001'
        Remediation      = 'Microsoft 365 admin center > Agents > All agents: confirm each custom, shared and third-party agent has an owner and a business need, and block the rest.'
        EvidenceSource   = '/v1.0/copilot/admin/catalog/packages'
    }
    Add-Setting @settingParams
}

# --- #1143: agent governance controls readable only through TCM snapshots -------
# Reading them needs a TCM snapshot job (a POST that creates an object in the
# tenant), which breaks the collector read-only contract. Until a direct read API
# exists this is a manual check with admin-center guidance (hasAutomatedCheck: false).
$settingParams = @{
    Category         = 'Copilot'
    Setting          = 'Copilot Agent Publishing and Sharing Controls'
    CurrentValue     = 'Not readable without a Tenant Configuration Management snapshot (write operation); verify in the admin center'
    RecommendedValue = 'Allowed agent types limited to Microsoft and approved publishers; org-wide agent sharing and agent use limited to approved groups'
    Status           = 'Review'
    CheckId          = 'COPILOT-AGENTGOV-001'
    Remediation      = 'Microsoft 365 admin center > Agents > Settings: review "Allowed agent types", "Sharing" and "User access", and restrict them to approved publishers and groups.'
}
Add-Setting @settingParams
