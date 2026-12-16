# Issue #1053: Get-ExoAuditConfig must fail closed unless exactly one identified
# Exchange Online session returns a boolean audit-ingestion value.

BeforeAll {
    function global:Get-ConnectionInformation { }
    . "$PSScriptRoot/../../src/M365-Assess/Common/Get-ExoAuditConfig.ps1"

    function New-ExoConnection {
        param([string]$TenantId = '11111111-1111-1111-1111-111111111111', [string]$Prefix = '', [bool]$Eop = $false, [string]$State = 'Connected')
        [PSCustomObject]@{
            State = $State; IsEopSession = $Eop; TenantID = $TenantId; ModulePrefix = $Prefix
            ModuleName = '/tmp/tmpEXO_abc123/tmpEXO_abc123.psm1'; ConnectionUri = 'https://outlook.office365.com'
        }
    }
}

Describe 'Get-ExoAuditConfig' {
    BeforeEach {
        $script:auditValue = $true
        Mock Get-Command {
            param($Name, $Module)
            $script:requestedCommand = $Name
            $script:requestedModule = $Module
            , { [PSCustomObject]@{ UnifiedAuditLogIngestionEnabled = $script:auditValue } }
        }
    }

    It 'returns the audit setting from the one Exchange Online session' {
        Mock Get-ConnectionInformation { @(New-ExoConnection) }
        $result = Get-ExoAuditConfig
        $result.Enabled | Should -BeTrue
        $result.TenantId | Should -Be '11111111-1111-1111-1111-111111111111'
        $script:requestedCommand | Should -Be 'Get-AdminAuditLogConfig'
        $script:requestedModule | Should -Be 'tmpEXO_abc123'
    }

    It 'uses the session prefix in the command name' {
        Mock Get-ConnectionInformation { @(New-ExoConnection -Prefix 'EXO') }
        $result = Get-ExoAuditConfig
        $script:requestedCommand | Should -Be 'Get-EXOAdminAuditLogConfig'
        $result.Source | Should -Match 'Get-EXOAdminAuditLogConfig'
    }

    It 'reports a disabled setting as false, not as an error' {
        Mock Get-ConnectionInformation { @(New-ExoConnection) }
        $script:auditValue = $false
        (Get-ExoAuditConfig).Enabled | Should -BeFalse
    }

    It 'refuses when no session is connected' {
        Mock Get-ConnectionInformation { @() }
        { Get-ExoAuditConfig } | Should -Throw -ExpectedMessage '*Exactly one*'
    }

    It 'refuses when two sessions are connected' {
        Mock Get-ConnectionInformation { @((New-ExoConnection), (New-ExoConnection -Prefix 'X')) }
        { Get-ExoAuditConfig } | Should -Throw -ExpectedMessage '*Exactly one*'
    }

    It 'does not use a Purview (EOP) session' {
        Mock Get-ConnectionInformation { @(New-ExoConnection -Eop $true) }
        { Get-ExoAuditConfig } | Should -Throw -ExpectedMessage '*Exactly one*'
    }

    It 'refuses a session for another tenant' {
        Mock Get-ConnectionInformation { @(New-ExoConnection) }
        { Get-ExoAuditConfig -ExpectedTenantId '22222222-2222-2222-2222-222222222222' } | Should -Throw -ExpectedMessage '*does not match*'
    }

    It 'refuses a missing audit value instead of reading it as off' {
        Mock Get-ConnectionInformation { @(New-ExoConnection) }
        $script:auditValue = $null
        { Get-ExoAuditConfig } | Should -Throw -ExpectedMessage '*no authoritative boolean*'
    }

    AfterAll {
        Remove-Item Function:\Get-ConnectionInformation -ErrorAction SilentlyContinue
    }
}
