function Resolve-TenantLicenses {
    <#
    .SYNOPSIS
        Resolves the active service plans for the connected tenant.
    .DESCRIPTION
        Queries Get-MgSubscribedSku and extracts unique ServicePlanName values
        where ProvisioningStatus is 'Success'. Only subscriptions that are enabled or
        in their grace period ('Warning') count: users lose access to the others.
        Returns a hashtable with a HashSet for O(1) lookup, used by
        Initialize-CheckProgress to gate checks by license. PlanSkus maps each plan
        to the products (SkuPartNumber) that supply it. Resolved is $false when the
        read failed, so an empty list is not mistaken for a tenant without licenses.
    .EXAMPLE
        $licenses = Resolve-TenantLicenses
        $licenses.ActiveServicePlans.Contains('AAD_PREMIUM_P2')
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param()

    $activePlans = [System.Collections.Generic.HashSet[string]]::new(
        [System.StringComparer]::OrdinalIgnoreCase
    )
    $skuPartNumbers = [System.Collections.Generic.HashSet[string]]::new(
        [System.StringComparer]::OrdinalIgnoreCase
    )

    $planSkus = @{}
    $resolved = $false

    try {
        Write-Verbose "Resolving tenant license service plans..."
        $skus = Get-MgSubscribedSku -All -ErrorAction Stop

        foreach ($sku in $skus) {
            if ($sku.CapabilityStatus -and $sku.CapabilityStatus -notin 'Enabled', 'Warning') {
                Write-Verbose "Skipped $($sku.SkuPartNumber): the subscription is $($sku.CapabilityStatus)."
                continue
            }
            $null = $skuPartNumbers.Add($sku.SkuPartNumber)

            foreach ($plan in $sku.ServicePlans) {
                if ($plan.ProvisioningStatus -eq 'Success') {
                    $null = $activePlans.Add($plan.ServicePlanName)
                    $planSkus[$plan.ServicePlanName] = @($planSkus[$plan.ServicePlanName]) + $sku.SkuPartNumber | Where-Object { $_ } | Select-Object -Unique
                }
            }
        }

        $resolved = $true
        Write-Verbose "Resolved $($activePlans.Count) active service plans from $($skus.Count) SKUs."
    }
    catch {
        Write-Warning "Could not resolve tenant licenses: $_. License-aware gating disabled."
    }

    return @{
        ActiveServicePlans = $activePlans
        SkuPartNumbers     = $skuPartNumbers
        PlanSkus           = $planSkus
        Resolved           = $resolved
    }
}
