Describe 'Get-ComplianceSettingReport' {
    BeforeAll {
        $collector = "$PSScriptRoot/../../src/M365-Assess/Intune/Get-ComplianceSettingReport.ps1"
        function global:Assert-GraphConnection { $true }
        function global:Invoke-SafeGraphRequest { param($Uri, [switch]$ExpectCollection) }
        $summary = {
            param($Setting, $Failing, $Platform = 'windows10AndLater', $Name = '')
            @{ setting = $Setting; settingName = $Name; platformType = $Platform; nonCompliantDeviceCount = $Failing
                compliantDeviceCount = 4; remediatedDeviceCount = 1; unknownDeviceCount = 2; notApplicableDeviceCount = 0
                errorDeviceCount = 3; conflictDeviceCount = 0 }
        }
    }

    AfterAll {
        Remove-Item Function:\Assert-GraphConnection, Function:\Invoke-SafeGraphRequest -ErrorAction SilentlyContinue
    }

    It 'Lists the settings that most devices fail first, under names people know' {
        Mock Invoke-SafeGraphRequest {
            @{ value = @(
                    (& $summary 'Windows10CompliancePolicy.PasswordRequired' 2)
                    (& $summary 'DefaultDeviceCompliancePolicy.RequireRemainContact' 40 'all')
                    (& $summary 'Windows10CompliancePolicy.BitLockerEnabled' 7)
                    (& $summary 'macOSCompliancePolicy.SomeNEWSetting' 1 'macOS')
                    (& $summary 'x.y' 0 'iOS' 'Name from Intune')) }
        }
        $rows = @(& $collector)
        $rows.Setting | Should -Be 'Is active', 'BitLocker', 'Password required', 'Some NEW setting', 'Name from Intune'
        $rows.Platform | Should -Be 'All platforms', 'Windows', 'Windows', 'macOS', 'iOS'
        $rows[0].NotCompliant | Should -Be 40
        $rows[0].Compliant | Should -Be 5
        $rows[0].Error | Should -Be 3
        $rows[0].SettingId | Should -Be 'DefaultDeviceCompliancePolicy.RequireRemainContact'
        Should -Invoke Invoke-SafeGraphRequest -Times 1 -Exactly -ParameterFilter { $Uri -like '*/deviceCompliancePolicySettingStateSummaries' }
    }

    It 'Returns nothing when Intune has no compliance settings' {
        Mock Invoke-SafeGraphRequest { @{ value = @() } }
        @(& $collector) | Should -BeNullOrEmpty
    }

    It 'Says so when the settings cannot be read' {
        Mock Invoke-SafeGraphRequest { throw 'Forbidden' }
        $rows = @(& $collector -WarningVariable warned -WarningAction SilentlyContinue)
        $rows | Should -BeNullOrEmpty
        "$warned" | Should -Match 'Could not retrieve Intune compliance settings'
    }

    It 'Writes the list to a file' {
        Mock Invoke-SafeGraphRequest { @{ value = @((& $summary 'Windows10CompliancePolicy.SecureBootEnabled' 3)) } }
        $path = Join-Path $TestDrive 'settings.csv'
        & $collector -OutputPath $path | Should -Match 'Exported 1 compliance settings'
        (Import-Csv $path).Setting | Should -Be 'Secure Boot'
    }
}
