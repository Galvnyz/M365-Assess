BeforeAll {
    $script:src = "$PSScriptRoot/../../src/M365-Assess"
    . "$src/Orchestrator/AssessmentHelpers.ps1"
    function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
    function Get-Ago { param([double]$Days) [datetime]::UtcNow.AddDays(-$Days).ToString('o') }
    function Invoke-Collector {
        # Runs the collector against alerts by severity and returns its two rows by check ID.
        param([hashtable[]]$High = @(), [hashtable[]]$Medium = @(), [string]$Failure)
        # The collector has its own script scope, so the mock shares one table instead of script variables.
        $script:uris = [System.Collections.Generic.List[string]]::new()
        $fake = @{ High = $High; Medium = $Medium; Failure = $Failure; Uris = $script:uris }
        Mock Invoke-MgGraphRequest {
            $fake.Uris.Add($Uri)
            if ($fake.Failure) { throw $fake.Failure }
            @{ value = @(if ($Uri -match "severity eq 'high'") { $fake.High } else { $fake.Medium }) }
        }
        $rows = & "$src/Security/Get-DefenderAlertConfig.ps1" 3>$null
        @{ High = $rows | Where-Object CheckId -Like 'DEFENDER-ALERTS-001*'; Medium = $rows | Where-Object CheckId -Like 'DEFENDER-ALERTS-002*' }
    }
    $script:dcsync = @{
        id = 'a1'; title = 'Suspected DCSync attack'; status = 'new'; severity = 'high'; serviceSource = 'microsoftDefenderForIdentity'
        createdDateTime = (Get-Ago 6.5); alertWebUrl = 'https://security.microsoft.com/alerts/a1'
        evidence = @(
            @{ '@odata.type' = '#microsoft.graph.security.userEvidence'; userAccount = @{ userPrincipalName = 'ada@example.test'; accountName = 'ada'; domainName = 'EX' } }
            @{ '@odata.type' = '#microsoft.graph.security.userEvidence'; userAccount = @{ userPrincipalName = $null; accountName = 'svc'; domainName = 'EX' } }
            @{ '@odata.type' = '#microsoft.graph.security.deviceEvidence'; deviceDnsName = 'dc01.example.test' })
    }
}

Describe 'Get-DefenderAlertConfig (#1462)' {
    It 'fails for a new alert of high severity and names title, status, age, account and device' {
        $result = Invoke-Collector -High $dcsync
        $result.High.Status | Should -Be 'Fail'
        $result.High.CurrentValue | Should -Be "1 open, 1 not picked up: 'Suspected DCSync attack' (new, created 6 days ago, ada@example.test and 1 more, dc01.example.test)"
        $evidence = $result.High.Evidence | ConvertFrom-Json
        $evidence.Open | Should -Be 1
        $evidence.Alerts[0].Accounts | Should -Be @('ada@example.test', 'EX\svc')
        $evidence.Alerts[0].Devices | Should -Be 'dc01.example.test'
        $result.Medium.Status | Should -Be 'Pass'
    }

    It 'warns when somebody works on every high alert, and for an open medium alert' {
        $busy = $dcsync.Clone(); $busy.status = 'inProgress'
        $medium = @{ id = 'b1'; title = 'Unusual sign-in'; status = 'new'; createdDateTime = (Get-Ago 0.1); evidence = @() }
        $result = Invoke-Collector -High $busy -Medium $medium
        $result.High.Status | Should -Be 'Warning'
        $result.High.CurrentValue | Should -Match '^1 open, 0 not picked up'
        $result.Medium.Status | Should -Be 'Warning'
        $result.Medium.CurrentValue | Should -Match "'Unusual sign-in' \(new, created today\)"
    }

    It 'passes only when the alerts were read and none is open' {
        $done = $dcsync.Clone(); $done.status = 'resolved'
        $result = Invoke-Collector -High $done
        $result.High.Status | Should -Be 'Pass'
        $result.High.CurrentValue | Should -Be 'None open. 1 from the last 90 days, all resolved'
        $result.Medium.CurrentValue | Should -Be 'None in the last 90 days'
        $result.Medium.Limitations | Should -Match 'does not prove that nothing happened'
    }

    It 'is Unknown and never Pass without the permission' {
        $result = Invoke-Collector -Failure 'Response status code does not indicate success: Forbidden (Forbidden).'
        $result.High.Status | Should -Be 'Unknown'
        $result.Medium.Status | Should -Be 'Unknown'
        $result.High.PermissionRequired | Should -Match 'SecurityAlert\.Read\.All'
        $result.High.Setting | Should -Be 'Open Defender Alerts of High Severity'
    }

    It 'asks for a fixed number of days and one severity at a time' {
        $null = Invoke-Collector
        $uris.Count | Should -Be 2
        foreach ($uri in $uris) { $uri | Should -Match 'createdDateTime ge \d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ and severity eq' }
    }

    It 'lists the newest five and counts the rest, in a stable order' {
        $many = 1..8 | ForEach-Object { @{ id = "c$_"; title = "Alert $_"; status = 'new'; createdDateTime = (Get-Ago $_); evidence = @() } }
        $result = Invoke-Collector -High $many
        $result.High.CurrentValue | Should -Match "^8 open, 8 not picked up: 'Alert 1' .*'Alert 5' .*; and 3 more$"
        (Invoke-Collector -High @($many | Sort-Object { $_.title } -Descending)).High.CurrentValue | Should -Be $result.High.CurrentValue
    }

    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
}
