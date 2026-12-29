function Get-ProductPlan {
    <#
    .SYNOPSIS
        Prepares the service plans of each product to compare products with each other.
    .DESCRIPTION
        Needs holds the plans that another product must offer to include this one. Offers
        holds what this product gives, with every lower tier of its plans.
    .PARAMETER ProductRow
        Rows of assets/sku-friendly-names.csv, one per product and service plan.
    .PARAMETER Sku
        The products to prepare. The list has hundreds, a tenant has a few.
    .PARAMETER Rule
        Parsed controls/license-seats.json.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$ProductRow,
        [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$Sku,
        [Parameter(Mandatory)]$Rule
    )

    # Microsoft's list has tabs and non-breaking spaces in some names. Government plans
    # have the name of the commercial plan with a suffix.
    $clean = { param($text) ("$text" -replace '\s+', ' ').Trim() -replace '_(GOV|GCC)$' }
    $wanted = [System.Collections.Generic.HashSet[string]]::new([string[]]$Sku, [StringComparer]::OrdinalIgnoreCase)
    $ignored = [System.Collections.Generic.HashSet[string]]::new([string[]]$Rule.ignoredPlans.plans, [StringComparer]::OrdinalIgnoreCase)
    $products = @{}
    foreach ($row in $ProductRow) {
        $name = ("$($row.String_Id)" -replace '\s+', ' ').Trim()
        if (-not $wanted.Contains($name)) { continue }
        if (-not $products.ContainsKey($name)) {
            $products[$name] = [PSCustomObject]@{
                Needs  = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                Offers = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            }
        }
        $plan = & $clean $row.Service_Plan_Name
        $null = $products[$name].Offers.Add($plan)
        if (-not $ignored.Contains($plan) -and -not $ignored.Contains([string]$row.Service_Plan_Name)) { $null = $products[$name].Needs.Add($plan) }
    }
    foreach ($product in $products.Values) {
        do {
            $before = $product.Offers.Count
            foreach ($tier in $Rule.tiers.plans) {
                $highest = -1
                for ($i = 0; $i -lt $tier.Count; $i++) { if ($product.Offers.Contains($tier[$i])) { $highest = $i } }
                for ($i = 0; $i -lt $highest; $i++) { $null = $product.Offers.Add($tier[$i]) }
            }
        } while ($product.Offers.Count -gt $before)
    }
    $products
}

function Test-ProductIncluded {
    <#
    .SYNOPSIS
        Says whether one product gives everything that another one gives.
    .DESCRIPTION
        Two products with the same plans are not reported: the plan list then says too
        little to tell which one can go. A product that the list doesn't know never matches.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([hashtable]$Plan, [string]$Product, [string]$By)
    $small = $Plan[$Product]
    $large = $Plan[$By]
    if (-not $small -or -not $large -or -not $small.Needs.Count) { return $false }
    $small.Needs.IsSubsetOf($large.Offers) -and -not ($large.Needs.Count -and $large.Needs.IsSubsetOf($small.Offers))
}

function Measure-LicenseSeat {
    <#
    .SYNOPSIS
        Counts the paid seats that are worth a review, per product (#1396).
    .DESCRIPTION
        Four reasons: the seat is not assigned, its account is disabled, its account did
        not sign in for 90 days, or another product of the same account includes everything
        in it. Each account is given by its position in the user inventory, so the report
        can open exactly those records instead of listing them again.

        Free, trial and self-service products are left out and named, and so are products
        that have only suspended seats. There are no prices: Graph does not have them.
    .PARAMETER License
        Rows of 08-License-Summary.csv.
    .PARAMETER User
        Rows of 27-User-Inventory.csv, in the order of the file. Empty when it was not collected.
    .PARAMETER Subscription
        Rows of 43-Subscriptions.csv. They tell which products are trials.
    .PARAMETER ProductRow
        Rows of assets/sku-friendly-names.csv.
    .PARAMETER Rule
        Parsed controls/license-seats.json.
    .PARAMETER AsOf
        When the data was collected. The 90 days count back from here.
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param(
        [Parameter(Mandatory)][AllowNull()][AllowEmptyCollection()][object[]]$License,
        [Parameter()][AllowNull()][AllowEmptyCollection()][object[]]$User,
        [Parameter()][AllowNull()][AllowEmptyCollection()][object[]]$Subscription,
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$ProductRow,
        [Parameter(Mandatory)]$Rule,
        [Parameter()][datetime]$AsOf = [datetime]::UtcNow
    )

    $toNumber = { param($value) $number = 0; if ([int]::TryParse("$value", [ref]$number)) { $number } else { 0 } }
    $current = @($Subscription | Where-Object { $_.SkuPartNumber -and $_.Status -in 'Enabled', 'Warning' })
    $products = [ordered]@{}
    $leftOut = [System.Collections.Generic.List[string]]::new()
    $suspended = [System.Collections.Generic.List[string]]::new()
    foreach ($row in @($License | Where-Object { $_.SkuPartNumber })) {
        $sku = [string]$row.SkuPartNumber
        # Seats in the grace period still work, so they count.
        $total = (& $toNumber $row.Total) + (& $toNumber $row.Warning)
        $assigned = & $toNumber $row.Assigned
        if ($total -le 0) {
            if ($assigned -and (& $toNumber $row.Suspended) -and -not (Test-UnpricedProduct -Sku $sku -Name $row.License -Rule $Rule)) { $suspended.Add([string]$row.License) }
            continue
        }
        $own = @($current | Where-Object SkuPartNumber -eq $sku)
        $paid = @($own | Where-Object { "$($_.IsTrial)" -ne 'True' })
        $isPool = $total -ge $Rule.leftOut.largePool.seats -and $assigned -le $total * $Rule.leftOut.largePool.assignedShare
        if ((Test-UnpricedProduct -Sku $sku -Name $row.License -Rule $Rule) -or $isPool -or ($own.Count -and -not $paid.Count)) {
            $leftOut.Add([string]$row.License)
            continue
        }
        $unassigned = [math]::Max(0, $total - $assigned)
        # Seats of a trial next to a paid subscription are not paid seats
        if ($paid.Count -lt $own.Count) {
            $paidSeats = ($paid | ForEach-Object { & $toNumber $_.Seats } | Measure-Object -Sum).Sum
            $unassigned = [math]::Min($unassigned, $paidSeats)
        }
        $products[$sku] = [ordered]@{
            sku = $sku; name = [string]$row.License; seats = $total; assigned = $assigned; unassigned = [int]$unassigned
            disabled = [System.Collections.Generic.List[int]]::new(); inactive = [System.Collections.Generic.List[int]]::new()
            included = [ordered]@{}
        }
    }

    $users = @($User | Where-Object { $_ })
    $signIn = @($users | Where-Object { $_.SignInDataStatus -eq 'Available' }).Count -gt 0
    $before = $AsOf.AddDays(-$Rule.inactiveDays)
    if ($users.Count) {
        $plans = Get-ProductPlan -ProductRow $ProductRow -Sku @($products.Keys) -Rule $Rule
        # The inventory lists the SKU ID when the product names could not be read.
        $skuById = @{}
        foreach ($row in $ProductRow) { if ($row.GUID) { $skuById["$($row.GUID)".Trim()] = "$($row.String_Id)".Trim() } }
        $toDate = {
            param($text)
            $date = [datetimeoffset]::MinValue
            if ("$text" -and [datetimeoffset]::TryParse("$text", [cultureinfo]::InvariantCulture, 'AssumeUniversal', [ref]$date)) { $date.UtcDateTime }
        }
        # Many accounts have the same set of products, and comparing them is the slow part.
        $sets = @{}
        for ($i = 0; $i -lt $users.Count; $i++) {
            $account = $users[$i]
            $text = [string]$account.Licenses
            if (-not $text) { continue }
            if (-not $sets.ContainsKey($text)) {
                $held = @($text -split ';' | ForEach-Object { $name = $_.Trim(); if ($skuById[$name]) { $skuById[$name] } else { $name } } |
                        Where-Object { $_ -and $products.Contains($_) } | Select-Object -Unique)
                $within = [ordered]@{}
                foreach ($sku in $held) {
                    $larger = @($held | Where-Object { $_ -ne $sku -and (Test-ProductIncluded -Plan $plans -Product $sku -By $_) })
                    if (-not $larger.Count) { continue }
                    # Name the product that itself is not included in another one
                    $top = @($larger | Where-Object { $candidate = $_; -not @($larger | Where-Object { $_ -ne $candidate -and (Test-ProductIncluded -Plan $plans -Product $candidate -By $_) }).Count })
                    $within[$sku] = @($top + $larger)[0]
                }
                $sets[$text] = [PSCustomObject]@{ Held = $held; Within = $within }
            }
            $set = $sets[$text]
            if (-not $set.Held.Count) { continue }
            $ordinal = $i + 1
            if ("$($account.AccountEnabled)" -eq 'False') {
                foreach ($sku in $set.Held) { $products[$sku].disabled.Add($ordinal) }
            }
            elseif ($signIn) {
                # An account that never signed in counts once it is as old as the limit.
                $last = & $toDate $account.LastActivityDateTime
                if (-not $last) { $last = & $toDate $account.CreatedDateTime }
                if ($last -and $last -lt $before) { foreach ($sku in $set.Held) { $products[$sku].inactive.Add($ordinal) } }
            }
            foreach ($sku in $set.Within.Keys) {
                $by = $set.Within[$sku]
                if (-not $products[$sku].included.Contains($by)) { $products[$sku].included[$by] = [System.Collections.Generic.List[int]]::new() }
                $products[$sku].included[$by].Add($ordinal)
            }
        }
    }

    [ordered]@{
        accountsRead = $users.Count -gt 0
        signInRead   = $signIn
        inactiveDays = [int]$Rule.inactiveDays
        learnUrl     = [string]$Rule.learnUrl
        products     = @(foreach ($product in $products.Values) {
                [ordered]@{
                    name       = $product.name
                    seats      = $product.seats
                    assigned   = $product.assigned
                    unassigned = $product.unassigned
                    disabled   = $product.disabled.ToArray()
                    inactive   = $product.inactive.ToArray()
                    included   = @(foreach ($by in $product.included.Keys) {
                            [ordered]@{ by = $products[$by].name; accounts = $product.included[$by].ToArray() }
                        })
                }
            })
        leftOut      = @($leftOut | Sort-Object -Unique)
        suspended    = @($suspended | Sort-Object -Unique)
    }
}

function Test-UnpricedProduct {
    <#
    .SYNOPSIS
        Says whether a product has no price per seat: free, trial, self-service or capacity.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([string]$Sku, [string]$Name, [Parameter(Mandatory)]$Rule)
    $list = $Rule.leftOut
    $Sku -in $list.products -or
    @($list.skuPatterns | Where-Object { $Sku -match $_ }).Count -gt 0 -or
    @($list.namePatterns | Where-Object { $Name -match $_ }).Count -gt 0
}

function Measure-SubscriptionDate {
    <#
    .SYNOPSIS
        Lists the subscriptions with the days until their next date (#1397).
    .DESCRIPTION
        Free and self-service products are left out: they renew by themselves and cost nothing.
    .PARAMETER Subscription
        Rows of 43-Subscriptions.csv.
    .PARAMETER Rule
        Parsed controls/license-seats.json.
    .PARAMETER AsOf
        When the data was collected.
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param(
        [Parameter(Mandatory)][AllowNull()][AllowEmptyCollection()][object[]]$Subscription,
        [Parameter(Mandatory)]$Rule,
        [Parameter()][datetime]$AsOf = [datetime]::UtcNow
    )
    foreach ($row in @($Subscription | Where-Object { $_.SkuPartNumber })) {
        if (Test-UnpricedProduct -Sku $row.SkuPartNumber -Name $row.License -Rule $Rule) { continue }
        $date = [datetime]::MinValue
        $hasDate = [datetime]::TryParseExact("$($row.NextDate)", 'yyyy-MM-dd', [cultureinfo]::InvariantCulture, 'None', [ref]$date)
        # A pool of 10,000 seats that never ends is a self-service product the list does not know yet
        if (-not $hasDate -and [int]$row.Seats -ge $Rule.leftOut.largePool.seats) { continue }
        [ordered]@{
            name   = [string]$row.License
            seats  = [int]$row.Seats
            status = [string]$row.Status
            trial  = "$($row.IsTrial)" -eq 'True'
            date   = if ($hasDate) { [string]$row.NextDate } else { '' }
            days   = if ($hasDate) { [int]($date - $AsOf.Date).TotalDays } else { $null }
        }
    }
}
