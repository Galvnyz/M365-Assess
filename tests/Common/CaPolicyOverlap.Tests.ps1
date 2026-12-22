# Issue #1315: an admin excluded from one policy is only exposed when no other
# enabled policy applies the same or a stricter control. A wrong "covered"
# hides a real gap, so most cases here must return nothing.
BeforeAll {
    . "$PSScriptRoot/../../src/M365-Assess/Common/CaPolicyOverlap.ps1"

    function Get-TestPolicy {
        param([string]$Id = 'p', [hashtable]$Users = @{}, [hashtable]$Conditions = @{}, [string[]]$Controls = @('mfa'), [string]$Operator = 'OR', [string]$State = 'enabled', $Strength, $Session)
        $userConditions = @{ includeUsers = @('All'); excludeUsers = @() }
        foreach ($key in $Users.Keys) { $userConditions[$key] = $Users[$key] }
        $all = @{ users = $userConditions; applications = @{ includeApplications = @('All') }; clientAppTypes = @('all') }
        foreach ($key in $Conditions.Keys) { $all[$key] = $Conditions[$key] }
        $grant = @{ operator = $Operator; builtInControls = $Controls }
        if ($Strength) { $grant.authenticationStrength = @{ id = $Strength } }
        @{ id = $Id; displayName = $Id; state = $State; conditions = $all; grantControls = $grant; sessionControls = $Session }
    }
    function Find-Cover {
        param($Policy, $Other, [string[]]$Roles = @(), $Groups = @())
        (Find-CaCoveringPolicy -Policy $Policy -AllPolicies @($Policy, $Other) -UserId 'admin' -RoleTemplateId $Roles -GroupId $Groups).id
    }
}

Describe 'Find-CaCoveringPolicy' {
    BeforeAll {
        $script:mfa = Get-TestPolicy -Id 'excluded' -Users @{ excludeUsers = @('admin') }
    }

    It 'accepts <Name>' -ForEach @(
        @{ Name = 'the same control for all users'; Other = @{} }
        @{ Name = 'a block in place of MFA'; Other = @{ Controls = @('block') } }
        @{ Name = 'a built-in authentication strength in place of MFA'; Other = @{ Controls = @(); Strength = '00000000-0000-0000-0000-000000000004' } }
        @{ Name = 'MFA together with another control'; Other = @{ Controls = @('mfa', 'compliantDevice'); Operator = 'AND' } }
        @{ Name = 'a policy for the role the admin holds'; Other = @{ Users = @{ includeUsers = @(); includeRoles = @('role-ga') } }; Roles = @('role-ga') }
        @{ Name = 'a policy for a group the admin is in'; Other = @{ Users = @{ includeUsers = @(); includeGroups = @('g1') } }; Groups = @('g1') }
    ) {
        $candidate = Get-TestPolicy -Id 'other' @Other
        Find-Cover -Policy $script:mfa -Other $candidate -Roles @($Roles | Where-Object { $_ }) -Groups @($Groups | Where-Object { $_ }) | Should -Be 'other'
    }

    It 'rejects <Name>' -ForEach @(
        @{ Name = 'a policy the admin is also excluded from'; Other = @{ Users = @{ excludeUsers = @('admin') } } }
        @{ Name = 'a report-only policy'; Other = @{ State = 'enabledForReportingButNotEnforced' } }
        @{ Name = 'MFA as one of two choices'; Other = @{ Controls = @('mfa', 'compliantDevice') } }
        @{ Name = 'a weaker control'; Other = @{ Controls = @('compliantDevice') } }
        @{ Name = 'a custom authentication strength'; Other = @{ Controls = @(); Strength = '11111111-1111-1111-1111-111111111111' } }
        @{ Name = 'a policy limited to one app'; Other = @{ Conditions = @{ applications = @{ includeApplications = @('app-1') } } } }
        @{ Name = 'a policy that leaves out an app'; Other = @{ Conditions = @{ applications = @{ includeApplications = @('All'); excludeApplications = @('app-1') } } } }
        @{ Name = 'a policy for risky sign-ins only'; Other = @{ Conditions = @{ signInRiskLevels = @('high') } } }
        @{ Name = 'a policy that skips trusted locations'; Other = @{ Conditions = @{ locations = @{ includeLocations = @('All'); excludeLocations = @('AllTrusted') } } } }
        @{ Name = 'a policy for one platform'; Other = @{ Conditions = @{ platforms = @{ includePlatforms = @('iOS') } } } }
        @{ Name = 'a policy with a device filter'; Other = @{ Conditions = @{ devices = @{ deviceFilter = @{ mode = 'include'; rule = 'device.x -eq "y"' } } } } }
        @{ Name = 'a policy for one authentication flow'; Other = @{ Conditions = @{ authenticationFlows = @{ transferMethods = 'deviceCodeFlow' } } } }
        @{ Name = 'a policy for browsers only'; Other = @{ Conditions = @{ clientAppTypes = @('browser') } } }
        @{ Name = 'a policy for a user action'; Other = @{ Conditions = @{ applications = @{ includeUserActions = @('urn:user:registersecurityinfo') } } } }
        @{ Name = 'a policy for a role the admin does not hold'; Other = @{ Users = @{ includeUsers = @(); includeRoles = @('role-other') } } }
        @{ Name = 'a policy that excludes a group the admin is in'; Other = @{ Users = @{ excludeGroups = @('g1') } }; Groups = @('g1') }
    ) {
        $candidate = Get-TestPolicy -Id 'other' @Other
        Find-Cover -Policy $script:mfa -Other $candidate -Groups @($Groups | Where-Object { $_ }) | Should -BeNullOrEmpty
    }

    It 'does not trust group exclusions when group membership is unknown' {
        $candidate = Get-TestPolicy -Id 'other' -Users @{ excludeGroups = @('g1') }
        Find-CaCoveringPolicy -Policy $script:mfa -AllPolicies @($candidate) -UserId 'admin' | Should -BeNullOrEmpty
    }

    It 'covers an authentication flow block only with the same flow' {
        $flow = { param($id, $methods, $excluded) Get-TestPolicy -Id $id -Controls @('block') -Users @{ excludeUsers = $excluded } -Conditions @{ authenticationFlows = @{ transferMethods = $methods } } }
        $policy = & $flow 'excluded' 'deviceCodeFlow' @('admin')
        Find-Cover -Policy $policy -Other (& $flow 'other' 'deviceCodeFlow,authenticationTransfer' @()) | Should -Be 'other'
        Find-Cover -Policy $policy -Other (& $flow 'other' 'authenticationTransfer' @()) | Should -BeNullOrEmpty
    }

    It 'needs the same session controls' {
        $frequency = @{ signInFrequency = @{ value = 4; type = 'hours'; isEnabled = $true } }
        $policy = Get-TestPolicy -Id 'excluded' -Users @{ excludeUsers = @('admin') } -Session $frequency
        Find-Cover -Policy $policy -Other (Get-TestPolicy -Id 'other') | Should -BeNullOrEmpty
        Find-Cover -Policy $policy -Other (Get-TestPolicy -Id 'other' -Session $frequency) | Should -Be 'other'
    }
}
