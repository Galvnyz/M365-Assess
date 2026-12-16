# -------------------------------------------------------------------
# Entra ID -- Microsoft 365 Copilot licence inventory (#1139)
# Runs in shared scope: $settings, $checkIdCounter, Add-Setting
#
#   COPILOT-LICENSE-001  Copilot seats purchased and assigned (Info)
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
