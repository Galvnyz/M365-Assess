# Issue #1053: Get-CaCoverageEvidence decides whether CA policies prove all-user
# MFA and legacy-auth blocking; only unconditional, all-user, all-app policies count.

BeforeAll {
    . "$PSScriptRoot/../../src/M365-Assess/Common/Get-CaCoverageEvidence.ps1"

    function New-CoveragePolicy {
        param(
            [string]$State = 'enabled',
            [string[]]$Controls = @('mfa'),
            [string]$Operator = 'OR',
            [string[]]$ClientApps = @('all'),
            [hashtable]$UserExtra = @{},
            [hashtable]$ConditionExtra = @{},
            [hashtable]$Strength = $null
        )
        $users = @{ includeUsers = @('All') } + $UserExtra
        $conditions = @{
            users          = $users
            applications   = @{ includeApplications = @('All') }
            clientAppTypes = $ClientApps
        } + $ConditionExtra
        $grant = @{ builtInControls = $Controls; operator = $Operator }
        if ($Strength) { $grant['authenticationStrength'] = $Strength }
        @{ state = $State; conditions = $conditions; grantControls = $grant }
    }
}

Describe 'Get-CaCoverageEvidence' {
    It 'reports nothing covered for no policies' {
        $result = Get-CaCoverageEvidence -Policies @()
        @($result.Values | Where-Object { $_ }).Count | Should -Be 0
    }

    It 'counts an all-user, all-app policy that requires only MFA' {
        $result = Get-CaCoverageEvidence -Policies @(New-CoveragePolicy)
        $result['MFA for all users'] | Should -BeTrue
        $result['Admin MFA'] | Should -BeTrue
        $result['Azure Management MFA'] | Should -BeTrue
    }

    It 'does not count MFA offered as one of several choices' {
        $result = Get-CaCoverageEvidence -Policies @(New-CoveragePolicy -Controls @('mfa', 'compliantDevice'))
        $result['MFA for all users'] | Should -BeFalse
    }

    It 'counts MFA combined with another control under AND' {
        $result = Get-CaCoverageEvidence -Policies @(New-CoveragePolicy -Controls @('mfa', 'compliantDevice') -Operator 'AND')
        $result['MFA for all users'] | Should -BeTrue
    }

    It 'counts a built-in MFA authentication strength' {
        $policy = New-CoveragePolicy -Controls @() -Strength @{ id = '00000000-0000-0000-0000-000000000002' }
        (Get-CaCoverageEvidence -Policies @($policy))['MFA for all users'] | Should -BeTrue
    }

    It 'ignores a report-only policy' {
        $policy = New-CoveragePolicy -State 'enabledForReportingButNotEnforced'
        (Get-CaCoverageEvidence -Policies @($policy))['MFA for all users'] | Should -BeFalse
    }

    It 'ignores a policy with excluded users' {
        $policy = New-CoveragePolicy -UserExtra @{ excludeUsers = @('u1') }
        (Get-CaCoverageEvidence -Policies @($policy))['MFA for all users'] | Should -BeFalse
    }

    It 'ignores a policy limited by a location condition' {
        $policy = New-CoveragePolicy -ConditionExtra @{ locations = @{ includeLocations = @('All'); excludeLocations = @('AllTrusted') } }
        (Get-CaCoverageEvidence -Policies @($policy))['MFA for all users'] | Should -BeFalse
    }

    It 'ignores an MFA policy that covers only some client apps' {
        $policy = New-CoveragePolicy -ClientApps @('browser')
        (Get-CaCoverageEvidence -Policies @($policy))['MFA for all users'] | Should -BeFalse
    }

    It 'counts a legacy-auth block covering both legacy client types' {
        $policy = New-CoveragePolicy -Controls @('block') -ClientApps @('exchangeActiveSync', 'other')
        $result = Get-CaCoverageEvidence -Policies @($policy)
        $result['Legacy auth blocked'] | Should -BeTrue
        $result['MFA for all users'] | Should -BeFalse
    }

    It 'does not count a block that covers only Exchange ActiveSync' {
        $policy = New-CoveragePolicy -Controls @('block') -ClientApps @('exchangeActiveSync')
        (Get-CaCoverageEvidence -Policies @($policy))['Legacy auth blocked'] | Should -BeFalse
    }
}
