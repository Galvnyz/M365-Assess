# ENTRA-ADMIN-002: the user-settings toggle is usually unreadable through Graph,
# so the check also reads Conditional Access for a block on Microsoft Admin Portals.
Describe 'EntraAdminRoleChecks - Entra admin center restriction' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function global:Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        Mock Import-Module { }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraHelpers.ps1"

        function New-PortalPolicy {
            param([string]$State = 'enabled', [string[]]$Apps = @('MicrosoftAdminPortals'),
                  [string[]]$Grant = @('block'), [string[]]$ExcludeRoles = @('62e90394-69f5-4237-9190-012177145e10'))
            @{
                displayName   = 'Block admin portals for non-admins'
                state         = $State
                conditions    = @{
                    applications = @{ includeApplications = $Apps }
                    users        = @{ includeUsers = @('All'); excludeRoles = $ExcludeRoles }
                }
                grantControls = @{ builtInControls = $Grant }
            }
        }

        function Invoke-AdminCenterCheck {
            param($AuthPolicy, [object[]]$Policies)
            $script:caPolicyFixture = $Policies
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri, $Headers, $ErrorAction)
                if ($Uri -like '*conditionalAccess/policies*') { return @{ value = @($script:caPolicyFixture) } }
                return @{ value = @() }
            }
            $ctx = Initialize-SecurityConfig
            $script:settings = $ctx.Settings
            $checkIdCounter = $ctx.CheckIdCounter
            function Add-Setting {
                param([string]$Category, [string]$Setting, [string]$CurrentValue,
                      [string]$RecommendedValue, [string]$Status,
                      [string]$CheckId = '', [string]$Remediation = '')
                Add-SecuritySetting -Settings $script:settings -CheckIdCounter $checkIdCounter `
                    -Category $Category -Setting $Setting -CurrentValue $CurrentValue `
                    -RecommendedValue $RecommendedValue -Status $Status `
                    -CheckId $CheckId -Remediation $Remediation
            }
            $authPolicy = $AuthPolicy
            . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraAdminRoleChecks.ps1" 3>$null
            $script:settings | Where-Object { $_.Setting -eq 'Entra Admin Center Restricted' }
        }
    }

    It 'passes when an enabled policy blocks Microsoft Admin Portals for non-admins' {
        $check = Invoke-AdminCenterCheck -AuthPolicy @{} -Policies @(New-PortalPolicy)
        $check.Status | Should -Be 'Pass'
        $check.CurrentValue | Should -Match 'Block admin portals'
    }

    It 'fails when no policy blocks the admin portals and the toggle is unreadable' {
        $check = Invoke-AdminCenterCheck -AuthPolicy @{} -Policies @()
        $check.Status | Should -Be 'Fail'
    }

    It 'fails when the block policy is report-only' {
        $check = Invoke-AdminCenterCheck -AuthPolicy @{} -Policies @(New-PortalPolicy -State 'enabledForReportingButNotEnforced')
        $check.Status | Should -Be 'Fail'
        $check.CurrentValue | Should -Match 'report-only'
    }

    It 'fails when the policy excludes no admin roles' {
        $check = Invoke-AdminCenterCheck -AuthPolicy @{} -Policies @(New-PortalPolicy -ExcludeRoles @())
        $check.Status | Should -Be 'Fail'
    }

    It 'fails when the policy requires MFA instead of blocking' {
        $check = Invoke-AdminCenterCheck -AuthPolicy @{} -Policies @(New-PortalPolicy -Grant @('mfa'))
        $check.Status | Should -Be 'Fail'
    }

    It 'still passes on the readable toggle alone' {
        $check = Invoke-AdminCenterCheck -AuthPolicy @{ restrictNonAdminUsers = $true } -Policies @()
        $check.Status | Should -Be 'Pass'
    }
}
