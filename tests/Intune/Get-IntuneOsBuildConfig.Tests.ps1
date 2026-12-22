Describe 'Get-IntuneOsBuildConfig' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Invoke-MgGraphRequest { }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        $script:collector = "$PSScriptRoot/../../src/M365-Assess/Intune/Get-IntuneOsBuildConfig.ps1"

        function Get-FakeDevice {
            param([string]$Version, [string]$Sku = 'Enterprise', [string]$Os = 'Windows', [string]$Synced = '2026-12-20T08:00:00Z')
            @{ id = [guid]::NewGuid().ToString(); deviceName = "PC-$Version"; operatingSystem = $Os; osVersion = $Version; skuFamily = $Sku; userPrincipalName = 'user@contoso.com'; lastSyncDateTime = $Synced }
        }
        function Get-BuildCheck {
            param([object[]]$Inventory = @(), [string]$Today = '2026-12-22', [string]$Deny = '^$')
            $script:inventory = $Inventory
            $script:denied = $Deny
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -match $script:denied) { throw 'Service unavailable' }
                return @{ value = @($script:inventory | ForEach-Object {
                    $item = $_.Clone()
                    if ($Uri -notmatch 'skuFamily') { $item.Remove('skuFamily') }
                    $item
                }) }
            }
            @(. $script:collector -AsOf ([datetime]$Today) 3> $null)[0]
        }
    }

    It 'fails when a device is past the date for its edition, and says how many still sync' {
        $check = Get-BuildCheck -Inventory (Get-FakeDevice '10.0.22631.4317'), (Get-FakeDevice '10.0.22621.1' -Synced '2026-03-01T00:00:00Z'), (Get-FakeDevice '10.0.26200.100')
        $check.Status | Should -Be 'Fail'
        $check.CurrentValue | Should -Match '^2 of 3 Windows device\(s\) run a release that no longer gets security updates'
        $check.CurrentValue | Should -Match '1 on Windows 11 23H2'
        $check.CurrentValue | Should -Match '1 of them synced in the last 30 days'
    }

    It 'uses the edition: 24H2 has ended for Pro and not for Enterprise' {
        (Get-BuildCheck -Inventory (Get-FakeDevice '10.0.26100.1' -Sku 'Pro')).Status | Should -Be 'Fail'
        (Get-BuildCheck -Inventory (Get-FakeDevice '10.0.26100.1' -Sku 'Enterprise')).Status | Should -Be 'Pass'
    }

    It 'keeps LTSC devices in support until their own date' {
        (Get-BuildCheck -Inventory (Get-FakeDevice '10.0.17763.1' -Sku 'EnterpriseS')).Status | Should -Be 'Pass'
        (Get-BuildCheck -Inventory (Get-FakeDevice '10.0.17763.1' -Sku 'Enterprise')).Status | Should -Be 'Fail'
        (Get-BuildCheck -Inventory (Get-FakeDevice '10.0.14393.1' -Sku 'EnterpriseS')).Status | Should -Be 'Fail'
    }

    It 'warns about a release that ends within 90 days' {
        $check = Get-BuildCheck -Inventory (Get-FakeDevice '10.0.26100.1') -Today '2027-08-01'
        $check.Status | Should -Be 'Warning'
        $check.CurrentValue | Should -Match '1 reach the end within 90 days'
    }

    It 'counts the last day of servicing as supported' {
        (Get-BuildCheck -Inventory (Get-FakeDevice '10.0.22631.1') -Today '2026-11-10').Status | Should -Be 'Warning'
        (Get-BuildCheck -Inventory (Get-FakeDevice '10.0.22631.1') -Today '2026-11-11').Status | Should -Be 'Fail'
    }

    It 'treats a Windows 10 build that is not in the table as ended' {
        $check = Get-BuildCheck -Inventory (Get-FakeDevice '10.0.18363.1')
        $check.Status | Should -Be 'Fail'
        $check.Limitations | Should -Match 'Extended Security Updates'
    }

    It 'does not guess about builds newer than the table' {
        $check = Get-BuildCheck -Inventory (Get-FakeDevice '10.0.29500.1')
        $check.Status | Should -Be 'Warning'
        $check.CurrentValue | Should -Match '1 could not be matched to a release'
    }

    It 'ignores other operating systems' {
        $check = Get-BuildCheck -Inventory (Get-FakeDevice '17.1' -Os 'iOS')
        $check.Status | Should -Be 'NotApplicable'
    }

    Context 'when only v1.0 is readable, so the edition is missing' {
        It 'fails only when every edition has ended' {
            (Get-BuildCheck -Inventory (Get-FakeDevice '10.0.22621.1') -Deny '/beta/').Status | Should -Be 'Fail'
        }

        It 'warns when only some editions have ended' {
            $check = Get-BuildCheck -Inventory (Get-FakeDevice '10.0.26100.1' -Sku 'Pro') -Deny '/beta/'
            $check.Status | Should -Be 'Warning'
            $check.CurrentValue | Should -Match 'their edition was not reported: 1 on Windows 11 24H2'
        }
    }

    It 'reports Unknown when the devices cannot be read' {
        (Get-BuildCheck -Deny 'managedDevices').Status | Should -Be 'Unknown'
    }

    It 'says when the table itself is old' {
        (Get-BuildCheck -Inventory (Get-FakeDevice '10.0.26300.1') -Today '2028-02-01').Limitations | Should -Match 'over a year old'
    }

    It 'has a valid table: unique builds, and Enterprise never ends before Pro' {
        $table = Get-Content -Raw "$PSScriptRoot/../../src/M365-Assess/controls/windows-servicing.json" | ConvertFrom-Json
        @($table.releases.build | Select-Object -Unique).Count | Should -Be $table.releases.Count
        foreach ($release in $table.releases) { [datetime]$release.enterprise | Should -BeGreaterOrEqual ([datetime]$release.homePro) }
    }

    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
}
