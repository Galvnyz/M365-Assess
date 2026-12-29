Describe 'Intune checks without a policy look at the enrolled devices (#1469)' {
    BeforeDiscovery {
        $windowsChecks = @(
            @{ Collector = 'Get-IntuneAppControlConfig'; Id = 'INTUNE-APPCONTROL-001' }
            @{ Collector = 'Get-IntuneFipsConfig'; Id = 'INTUNE-FIPS-001' }
            @{ Collector = 'Get-IntunePortStorageConfig'; Id = 'INTUNE-PORTSTORAGE-001' }
            @{ Collector = 'Get-IntuneRemovableMediaConfig'; Id = 'INTUNE-REMOVABLEMEDIA-001' }
            @{ Collector = 'Get-IntuneAlwaysOnVpnConfig'; Id = 'INTUNE-REMOTEVPN-001' }
            @{ Collector = 'Get-IntuneVpnSplitTunnelConfig'; Id = 'INTUNE-VPNCONFIG-001' }
            @{ Collector = 'Get-IntuneWifiEapConfig'; Id = 'INTUNE-WIFI-001' }
            @{ Collector = 'Get-IntuneSecurityConfig'; Id = 'INTUNE-ENCRYPTION-001' }
            @{ Collector = 'Get-IntuneSecurityConfig'; Id = 'INTUNE-UPDATE-001' }
            @{ Collector = 'Get-IntuneSecurityConfig'; Id = 'INTUNE-MOBILECODE-001' }
        )
    }

    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -notmatch 'managedDeviceOverview') { return @{ value = @() } }
            if ($script:devices -is [string]) { throw $script:devices }
            @{ enrolledDeviceCount = 9; deviceOperatingSystemSummary = $script:devices }
        }
        # Runs a collector without any policy, for the given devices (or the error of that read).
        function Get-MissingPolicyRow {
            param([string]$Collector, [string]$CheckId, $Devices)
            $script:devices = $Devices
            . "$PSScriptRoot/../../src/M365-Assess/Intune/$Collector.ps1" 3> $null | Out-Null
            @($settings | Where-Object { $_.CheckId -like "$CheckId*" })
        }
    }

    It '<Id> fails while Windows devices are enrolled' -ForEach $windowsChecks {
        $row = Get-MissingPolicyRow -Collector $Collector -CheckId $Id -Devices @{ windowsCount = 4; iosCount = 0 }
        $row.Status | Should -Be 'Fail'
        $row.CurrentValue | Should -Not -Match 'not checked'
    }

    It '<Id> does not apply when only phones are enrolled' -ForEach $windowsChecks {
        $row = Get-MissingPolicyRow -Collector $Collector -CheckId $Id -Devices @{ windowsCount = 0; iosCount = 5 }
        $row.Status | Should -Be 'NotApplicable'
        $row.CurrentValue | Should -Be 'No Windows devices are enrolled in Intune'
        $row.Evidence.EnrolledDevices.iOS | Should -Be 5
    }

    Context 'INTUNE-MOBILEENCRYPT-001' {
        It 'does not apply to phones when only Windows devices are enrolled' {
            $rows = Get-MissingPolicyRow -Collector 'Get-IntuneMobileEncryptConfig' -CheckId 'INTUNE-MOBILEENCRYPT-001' -Devices @{ windowsCount = 40; iosCount = 0; androidCount = 0; unknownCount = 0 }
            $rows.Count | Should -Be 2
            $rows.Status | Should -Be @('NotApplicable', 'NotApplicable')
        }

        It 'fails for the platform that has a device' {
            $rows = Get-MissingPolicyRow -Collector 'Get-IntuneMobileEncryptConfig' -CheckId 'INTUNE-MOBILEENCRYPT-001' -Devices @{ windowsCount = 40; iosCount = 1; androidCount = 0 }
            ($rows | Where-Object Setting -Match 'iOS').Status | Should -Be 'Fail'
            ($rows | Where-Object Setting -Match 'Android').Status | Should -Be 'NotApplicable'
        }

        It 'counts every kind of Android management' {
            $rows = Get-MissingPolicyRow -Collector 'Get-IntuneMobileEncryptConfig' -CheckId 'INTUNE-MOBILEENCRYPT-001' -Devices @{ windowsCount = 1; androidCount = 0; androidWorkProfileCount = 2 }
            ($rows | Where-Object Setting -Match 'Android').Status | Should -Be 'Fail'
        }

        It 'keeps the Fail and says so when <Name>' -ForEach @(
            @{ Name = 'the devices cannot be read'; Devices = '403 (Forbidden)' }
            @{ Name = 'Graph returns no counts'; Devices = $null }
        ) {
            $rows = Get-MissingPolicyRow -Collector 'Get-IntuneMobileEncryptConfig' -CheckId 'INTUNE-MOBILEENCRYPT-001' -Devices $Devices
            $rows.Status | Should -Be @('Fail', 'Fail')
            $rows[0].CurrentValue | Should -Be 'No iOS compliance policy found (not checked: whether iOS devices are enrolled)'
        }

        It 'keeps the Fail when a device has no known platform' {
            $rows = Get-MissingPolicyRow -Collector 'Get-IntuneMobileEncryptConfig' -CheckId 'INTUNE-MOBILEENCRYPT-001' -Devices @{ windowsCount = 40; unknownCount = 1 }
            $rows.Status | Should -Be @('Fail', 'Fail')
        }
    }

    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
}
