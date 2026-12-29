BeforeAll {
    $script:moduleRoot = "$PSScriptRoot/../../src/M365-Assess"
    . "$moduleRoot/ValueOpportunity/Measure-LicenseSeat.ps1"
    $script:rule = Get-Content "$moduleRoot/controls/license-seats.json" -Raw | ConvertFrom-Json
    $script:list = Import-Csv "$moduleRoot/assets/sku-friendly-names.csv"
    $script:asOf = [datetime]'2026-12-01'

    function Get-SkuRow { param($Sku, $Name, $Total, $Assigned, $Warning = 0, $Suspended = 0) [PSCustomObject]@{ License = $Name; SkuPartNumber = $Sku; Total = $Total; Assigned = $Assigned; Suspended = $Suspended; Warning = $Warning } }
    function Get-Account {
        param($Licenses, $Last = '2026-11-20T00:00:00Z', $Enabled = 'True', $Created = '2024-01-01T00:00:00Z', $SignIn = 'Available')
        [PSCustomObject]@{ Licenses = $Licenses; AccountEnabled = $Enabled; LastActivityDateTime = $Last; CreatedDateTime = $Created; SignInDataStatus = $SignIn }
    }
    function Get-Seat {
        param([object[]]$License, [object[]]$User, [object[]]$Subscription)
        Measure-LicenseSeat -License $License -User $User -Subscription $Subscription -ProductRow $script:list -Rule $script:rule -AsOf $script:asOf
    }
    $script:e5 = Get-SkuRow 'SPE_E5' 'Microsoft 365 E5' 10 7
    $script:e3 = Get-SkuRow 'SPE_E3' 'Microsoft 365 E3' 5 5
}

Describe 'Measure-LicenseSeat (#1396)' {
    It 'counts the seats that are not assigned, and names the free products it leaves out' {
        $seats = Get-Seat -License $e5, (Get-SkuRow 'FLOW_FREE' 'Microsoft Power Automate Free' 10000 12), (Get-SkuRow 'POWER_BI_STANDARD' 'Microsoft Fabric (Free)' 1000000 3),
            (Get-SkuRow 'SOMETHING_NEW' 'New self-service product' 50000 0), (Get-SkuRow 'CDS_FILE_CAPACITY' 'Common Data Service for Apps File Capacity' 5 0)
        $seats.products.name | Should -Be 'Microsoft 365 E5'
        $seats.products[0].unassigned | Should -Be 3
        $seats.leftOut | Should -Be 'Common Data Service for Apps File Capacity', 'Microsoft Fabric (Free)', 'Microsoft Power Automate Free', 'New self-service product'
        $seats.accountsRead | Should -BeFalse
    }

    It 'counts seats in the grace period and never goes below zero' {
        $seats = Get-Seat -License (Get-SkuRow 'SPE_E5' 'Microsoft 365 E5' 0 4 6), (Get-SkuRow 'SPE_E3' 'Microsoft 365 E3' 5 8), (Get-SkuRow 'EMS' 'EMS E3' 0 0)
        $seats.products.name | Should -Be 'Microsoft 365 E5', 'Microsoft 365 E3'
        $seats.products.unassigned | Should -Be 2, 0
    }

    It 'names a product that people have and that is suspended' {
        $seats = Get-Seat -License $e5, (Get-SkuRow 'SPE_E3' 'Microsoft 365 E3' 0 49 -Suspended 50), (Get-SkuRow 'EMS' 'EMS E3' 0 0 -Suspended 5)
        $seats.products.name | Should -Be 'Microsoft 365 E5'
        $seats.suspended | Should -Be 'Microsoft 365 E3'
    }

    It 'points to disabled and inactive accounts by their position in the inventory' {
        $seats = Get-Seat -License $e5 -User @(
            Get-Account ''
            Get-Account 'SPE_E5'
            Get-Account 'SPE_E5' -Enabled 'False' -Last '2025-01-01T00:00:00Z'
            Get-Account 'FLOW_FREE; SPE_E5' -Last '2026-08-01T00:00:00Z'
            Get-Account 'SPE_E5' -Last ''
            Get-Account 'SPE_E5' -Last '' -Created '2026-11-25T00:00:00Z'
            Get-Account 'FLOW_FREE' -Last '2020-01-01T00:00:00Z'
        )
        $seats.products[0].disabled | Should -Be 3
        $seats.products[0].inactive | Should -Be 4, 5 -Because 'a new account that did not sign in yet is not idle, and a disabled one is counted once'
        $seats.accountsRead, $seats.signInRead | Should -Be $true, $true
    }

    It 'says that inactivity was not checked when the sign-in dates are missing' {
        $seats = Get-Seat -License $e5 -User (Get-Account 'SPE_E5' -Last '' -SignIn 'Unavailable'), (Get-Account 'SPE_E5' -Enabled 'False' -Last '' -SignIn 'Unavailable')
        $seats.signInRead | Should -BeFalse
        $seats.products[0].inactive.Count | Should -Be 0
        $seats.products[0].disabled | Should -Be 2
    }

    It 'finds accounts with a product that another one includes' {
        $seats = Get-Seat -License $e5, $e3, (Get-SkuRow 'EMS' 'EMS E3' 5 2), (Get-SkuRow 'VISIOCLIENT' 'Visio Plan 2' 5 2) -User @(
            Get-Account 'SPE_E3; SPE_E5'
            Get-Account 'EMS; SPE_E3; SPE_E5'
            Get-Account 'SPE_E5; VISIOCLIENT'
            Get-Account 'EMS; SPE_E3'
        )
        $byName = @{}; foreach ($product in $seats.products) { $byName[$product.name] = $product }
        $byName['Microsoft 365 E3'].included.by | Should -Be 'Microsoft 365 E5'
        $byName['Microsoft 365 E3'].included.accounts | Should -Be 1, 2
        @($byName['EMS E3'].included | ForEach-Object { "$($_.by): $($_.accounts)" }) | Should -Be 'Microsoft 365 E5: 2', 'Microsoft 365 E3: 4'
        $byName['Visio Plan 2'].included.Count | Should -Be 0
        $byName['Microsoft 365 E5'].included.Count | Should -Be 0
    }

    It 'reads an account whose license is listed by its ID' {
        $id = @($list | Where-Object String_Id -EQ 'SPE_E5')[0].GUID
        (Get-Seat -License $e5 -User (Get-Account $id -Enabled 'False')).products[0].disabled | Should -Be 1
    }

    It 'leaves out a product that is only a trial, and seats of a trial next to a paid subscription' {
        $trial = [PSCustomObject]@{ SkuPartNumber = 'SPE_E5'; Status = 'Enabled'; IsTrial = 'True'; Seats = 25 }
        $paid = [PSCustomObject]@{ SkuPartNumber = 'SPE_E5'; Status = 'Enabled'; IsTrial = 'False'; Seats = 2 }
        (Get-Seat -License $e5 -Subscription $trial).leftOut | Should -Be 'Microsoft 365 E5'
        (Get-Seat -License (Get-SkuRow 'SPE_E5' 'Microsoft 365 E5' 27 3) -Subscription $trial, $paid).products[0].unassigned | Should -Be 2
    }
}

Describe 'Test-ProductIncluded' {
    BeforeAll { $script:plans = Get-ProductPlan -ProductRow $list -Sku @($list.String_Id | ForEach-Object { $_.Trim() } | Sort-Object -Unique) -Rule $rule }

    It '<Product> is included in <By>' -ForEach @(
        @{ Product = 'ENTERPRISEPACK'; By = 'SPE_E3' }, @{ Product = 'SPE_E3'; By = 'SPE_E5' }, @{ Product = 'EMSPREMIUM'; By = 'SPE_E5' }
        @{ Product = 'AAD_PREMIUM'; By = 'SPB' }, @{ Product = 'EXCHANGESTANDARD'; By = 'SPE_E3' }, @{ Product = 'POWER_BI_PRO'; By = 'SPE_E5' }
        @{ Product = 'IDENTITY_THREAT_PROTECTION'; By = 'SPE_E5' }, @{ Product = 'O365_BUSINESS_PREMIUM'; By = 'SPB' }, @{ Product = 'SPE_F1'; By = 'SPE_E3' }
        @{ Product = 'WIN_DEF_ATP'; By = 'IDENTITY_THREAT_PROTECTION' }
    ) { Test-ProductIncluded -Plan $plans -Product $Product -By $By | Should -BeTrue }

    It '<Product> is not included in <By>' -ForEach @(
        @{ Product = 'SPE_E5'; By = 'SPE_E3' }, @{ Product = 'SPE_E3'; By = 'SPB' }, @{ Product = 'EMSPREMIUM'; By = 'SPE_E3' }
        @{ Product = 'POWER_BI_PRO'; By = 'SPE_E3' }, @{ Product = 'Microsoft_365_Copilot'; By = 'SPE_E5' }, @{ Product = 'VISIOCLIENT'; By = 'SPE_E5' }
        @{ Product = 'PROJECTPROFESSIONAL'; By = 'SPE_E5' }, @{ Product = 'MCOMEETADV'; By = 'SPE_E3' }, @{ Product = 'SPE_E5'; By = 'SPE_E5' }
        @{ Product = 'NOT_IN_THE_LIST'; By = 'SPE_E5' }
    ) { Test-ProductIncluded -Plan $plans -Product $Product -By $By | Should -BeFalse }
}

Describe 'controls/license-seats.json' {
    It 'names only service plans that Microsoft lists' {
        $known = @($list.Service_Plan_Name | ForEach-Object { ($_ -replace '\s+', ' ').Trim() })
        @(@($rule.ignoredPlans.plans) + @($rule.tiers.plans | ForEach-Object { $_ }) | Where-Object { $_ -notin $known }) | Should -BeNullOrEmpty
    }

    It 'does not call a paid product free' {
        foreach ($sku in 'SPE_E3', 'SPE_E5', 'SPB', 'ENTERPRISEPACK', 'POWER_BI_PRO', 'Microsoft_365_Copilot', 'FLOW_PER_USER', 'EXCHANGEARCHIVE_ADDON', 'CPC_LVL_1') {
            $name = @($list | Where-Object { $_.String_Id.Trim() -eq $sku })[0].Product_Display_Name
            Test-UnpricedProduct -Sku $sku -Name $name -Rule $rule | Should -BeFalse -Because $sku
        }
    }
}

Describe 'Measure-SubscriptionDate (#1397)' {
    It 'keeps each subscription of a product and counts the days from the run' {
        $rows = @(
            [PSCustomObject]@{ License = 'Microsoft 365 E5'; SkuPartNumber = 'SPE_E5'; Status = 'Enabled'; IsTrial = 'False'; Seats = '25'; NextDate = '2026-12-31' }
            [PSCustomObject]@{ License = 'Microsoft 365 E5'; SkuPartNumber = 'SPE_E5'; Status = 'Warning'; IsTrial = 'True'; Seats = '10'; NextDate = '2026-11-30' }
            [PSCustomObject]@{ License = 'Microsoft 365 E3'; SkuPartNumber = 'SPE_E3'; Status = 'Enabled'; IsTrial = 'False'; Seats = '5'; NextDate = '' }
            [PSCustomObject]@{ License = 'New self-service product'; SkuPartNumber = 'SOMETHING_NEW'; Status = 'Enabled'; IsTrial = 'False'; Seats = '10000'; NextDate = '' }
            [PSCustomObject]@{ License = 'Microsoft Power Automate Free'; SkuPartNumber = 'FLOW_FREE'; Status = 'Enabled'; IsTrial = 'False'; Seats = '10000'; NextDate = '2027-01-01' }
        )
        $dates = @(Measure-SubscriptionDate -Subscription $rows -Rule $rule -AsOf ([datetime]'2026-12-01 15:00'))
        $dates.name | Should -Be 'Microsoft 365 E5', 'Microsoft 365 E5', 'Microsoft 365 E3'
        $dates.days | Should -Be 30, -1, $null
        $dates.trial | Should -Be $false, $true, $false
    }
}
