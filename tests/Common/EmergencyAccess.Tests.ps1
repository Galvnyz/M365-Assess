# Issue #1315: a wrong guess hides that no emergency access account exists.
BeforeAll {
    . "$PSScriptRoot/../../src/M365-Assess/Common/EmergencyAccess.ps1"
    . "$PSScriptRoot/../../src/M365-Assess/Common/Invoke-SafeGraphRequest.ps1"

    function Get-TestDetail {
        param([int]$Licences = 0, [bool]$HasMail = $false, $LastSignIn = $null, [bool]$SignInRead = $true)
        @{ 'a1' = [PSCustomObject]@{ Id = 'a1'; LicenseCount = $Licences; HasMail = $HasMail; LastSignIn = $LastSignIn; SignInRead = $SignInRead } }
    }
    function Get-TestPolicyList {
        param([int]$Total, [int]$Excluded)
        1..$Total | ForEach-Object {
            @{ id = "p$_"; state = 'enabled'; conditions = @{ users = @{ includeUsers = @('All'); excludeUsers = @(if ($_ -le $Excluded) { 'a1' }) } } }
        }
    }
    $script:admin = [PSCustomObject]@{ Id = 'a1'; DisplayName = 'Alex Admin'; UserPrincipalName = 'alex@contoso.com' }
}

Describe 'Get-EmergencyAccessAccount' {
    It 'accepts a name match without other signals' {
        $account = [PSCustomObject]@{ Id = 'a1'; DisplayName = 'Emergency Access 1'; UserPrincipalName = 'ea1@contoso.com' }
        $result = @(Get-EmergencyAccessAccount -Account $account)
        $result.Count | Should -Be 1
        $result[0].Confidence | Should -Be 'High'
    }

    It 'accepts an unused, unlicensed account excluded from most policies' {
        $result = @(Get-EmergencyAccessAccount -Account $script:admin -Policy (Get-TestPolicyList -Total 4 -Excluded 3) -Detail (Get-TestDetail))
        $result[0].Confidence | Should -Be 'Medium'
        $result[0].Signals[0] | Should -Be 'excluded from 3 of 4 Conditional Access policies'
    }

    It 'rejects <Name>' -ForEach @(
        @{ Name = 'an account excluded from one of many policies'; Total = 4; Excluded = 1; Detail = @{} }
        @{ Name = 'a daily-use account excluded from every policy'; Total = 2; Excluded = 2; Detail = @{ Licences = 1; HasMail = $true; LastSignIn = (Get-Date).AddDays(-1) } }
        @{ Name = 'an account with only one more signal'; Total = 2; Excluded = 2; Detail = @{ Licences = 1; HasMail = $true } }
        @{ Name = 'an account whose sign-ins could not be read and has a mailbox'; Total = 2; Excluded = 2; Detail = @{ HasMail = $true; SignInRead = $false } }
    ) {
        $testDetail = Get-TestDetail @Detail
        @(Get-EmergencyAccessAccount -Account $script:admin -Policy (Get-TestPolicyList -Total $Total -Excluded $Excluded) -Detail $testDetail).Count | Should -Be 0
    }

    It 'rejects an account whose details could not be read' {
        @(Get-EmergencyAccessAccount -Account $script:admin -Policy (Get-TestPolicyList -Total 2 -Excluded 2)).Count | Should -Be 0
    }
}

Describe 'Get-DirectoryUserDetail' {
    BeforeAll { function Invoke-MgGraphRequest { param($Method, $Uri, $Body, $Headers) } }

    It 'reads the other properties when sign-in activity is refused' {
        Mock Invoke-MgGraphRequest {
            if ($Uri -like '*signInActivity*') { throw 'Forbidden' }
            @{ value = @(@{ id = 'a1'; displayName = 'Alex'; onPremisesSyncEnabled = $true; assignedLicenses = @(@{ skuId = 's' }); mail = 'alex@contoso.com' }) }
        }
        $detail = (Get-DirectoryUserDetail -UserId 'a1')['a1']
        $detail.OnPremisesSyncEnabled | Should -BeTrue
        $detail.LicenseCount | Should -Be 1
        $detail.SignInRead | Should -BeFalse
    }

    It 'leaves out accounts it could not read' {
        Mock Invoke-MgGraphRequest { throw 'Forbidden' }
        (Get-DirectoryUserDetail -UserId 'a1' -WarningAction SilentlyContinue).Count | Should -Be 0
    }

    It 'asks for at most 15 accounts at a time' {
        Mock Invoke-MgGraphRequest { @{ value = @() } }
        $null = Get-DirectoryUserDetail -UserId (1..31 | ForEach-Object { "u$_" })
        Should -Invoke Invoke-MgGraphRequest -Times 3 -Exactly
    }
}
