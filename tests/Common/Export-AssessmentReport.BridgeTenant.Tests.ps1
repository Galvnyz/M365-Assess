Describe 'Bridge JSON on runs without the Tenant section (#1061)' {
    BeforeAll {
        $script:common = "$PSScriptRoot/../../src/M365-Assess/Common"
        $script:tenantGuid = '22222222-2222-2222-2222-222222222222'

        function New-CompromiseOnlyFolder {
            param([string]$Name, [switch]$WithConnectedLog)
            $folder = Join-Path $TestDrive $Name
            $null = New-Item -ItemType Directory -Path $folder
            @(
                [PSCustomObject]@{ Section = 'Compromise'; Collector = 'Compromise Indicators (Mailbox)'; FileName = '50-Compromise-Mailbox-Config.csv'; Status = 'Complete'; Items = 2; Error = '' }
            ) | Export-Csv "$folder/_Assessment-Summary.csv"
            @(
                [PSCustomObject]@{ CheckId = 'IOC-INBOXRULE-001.1'; Setting = 'Inbox rules forwarding to external domains'; Category = 'Mailbox Indicators'; Status = 'Fail'; CurrentValue = '1 indicator(s) found'; RecommendedValue = 'None'; Remediation = 'Investigate' }
                [PSCustomObject]@{ CheckId = 'IOC-FORWARD-001.1'; Setting = 'Mailbox forwarding to external addresses'; Category = 'Mailbox Indicators'; Status = 'Pass'; CurrentValue = 'No indicators found'; RecommendedValue = 'None'; Remediation = 'None' }
            ) | Export-Csv "$folder/50-Compromise-Mailbox-Config.csv"
            if ($WithConnectedLog) {
                @(
                    '  Version:    v2.15.0'
                    '  Started:    2026-12-16T10:00:00Z'
                    "[2026-12-16 10:00:05.000] [INFO] [Compromise] Connected tenant: Fixture (example.test) [ID: $script:tenantGuid]"
                ) | Set-Content "$folder/_Assessment-Log_fixture.txt"
            }
            return $folder
        }
    }

    It 'uses the TenantId parameter when the Tenant section did not run' {
        $folder = New-CompromiseOnlyFolder -Name 'param'
        $null = & "$script:common/Export-AssessmentReport.ps1" -AssessmentFolder $folder -TenantId $script:tenantGuid 3>$null
        $bridge = Get-Content "$folder/_Assessment.json" -Raw | ConvertFrom-Json
        $bridge.tenantId | Should -Be $script:tenantGuid
    }

    It 'opens in <Mode> mode with the <Theme> theme' -ForEach @(
        @{ Options = @{}; Theme = 'neon'; Mode = 'system' }
        @{ Options = @{ ReportTheme = 'Light' }; Theme = 'saas'; Mode = 'light' }
        @{ Options = @{ ReportMode = 'Legacy' }; Theme = 'neon'; Mode = 'dark' }
    ) {
        $folder = New-CompromiseOnlyFolder -Name "theme-$Mode"
        $null = & "$script:common/Export-AssessmentReport.ps1" -AssessmentFolder $folder -TenantId $script:tenantGuid @Options 3>$null
        $html = Get-Content (Get-ChildItem $folder -Filter '_Assessment-Report*.html').FullName -Raw
        $html | Should -Match "<html[^>]* data-theme=`"$Theme`" data-mode=`"$Mode`""
    }

    It 'writes the indicator findings to the bridge' {
        $folder = New-CompromiseOnlyFolder -Name 'findings'
        $null = & "$script:common/Export-AssessmentReport.ps1" -AssessmentFolder $folder -TenantId $script:tenantGuid 3>$null
        $bridge = Get-Content "$folder/_Assessment.json" -Raw | ConvertFrom-Json
        @($bridge.findings | Where-Object { $_.checkId -like 'IOC-*' }).Count | Should -Be 2
    }

    It 'falls back to the connected tenant ID recorded in the assessment log' {
        $folder = New-CompromiseOnlyFolder -Name 'log' -WithConnectedLog
        $null = & "$script:common/Export-AssessmentReport.ps1" -AssessmentFolder $folder 3>$null
        $bridge = Get-Content (Get-ChildItem $folder -Filter '_Assessment*.json' | Select-Object -First 1).FullName -Raw | ConvertFrom-Json
        $bridge.tenantId | Should -Be $script:tenantGuid
    }

    It 'still writes the bridge with a null tenant ID and warns when none is known' {
        $folder = New-CompromiseOnlyFolder -Name 'unknown'
        $warnings = @()
        $null = & "$script:common/Export-AssessmentReport.ps1" -AssessmentFolder $folder -WarningVariable warnings 3>$null
        Test-Path "$folder/_Assessment.json" | Should -BeTrue
        $bridge = Get-Content "$folder/_Assessment.json" -Raw | ConvertFrom-Json
        $bridge.tenantId | Should -BeNullOrEmpty
        ($warnings -join ' ') | Should -Match 'no tenant ID'
    }

    It 'keeps unlisted neighboring CSVs out of Full while preserving the historical Lightweight lookup' {
        $folder = New-CompromiseOnlyFolder -Name 'csv'
        [PSCustomObject]@{ TenantId = '33333333-3333-3333-3333-333333333333'; OrgDisplayName = 'Fixture'; DefaultDomain = 'example.test' } |
            Export-Csv "$folder/01-Tenant-Info.csv"
        $null = & "$script:common/Export-AssessmentReport.ps1" -AssessmentFolder $folder -TenantId $script:tenantGuid 3>$null
        $bridge = Get-Content "$folder/_Assessment.json" -Raw | ConvertFrom-Json
        $bridge.tenantId | Should -Be $script:tenantGuid
        Get-Content "$folder/_Assessment-Report.html" -Raw | Should -Not -Match '33333333-3333-3333-3333-333333333333'
        $null = & "$script:common/Export-AssessmentReport.ps1" -AssessmentFolder $folder -ReportMode Lightweight -TenantId $script:tenantGuid 3>$null
        $bridge = Get-Content "$folder/_Assessment.json" -Raw | ConvertFrom-Json
        $bridge.tenantId | Should -Be '33333333-3333-3333-3333-333333333333'
    }
}

Describe 'Decisions that expire soon (#1105)' {
    It 'warns while the report is generated and records the warning period' {
        $folder = Join-Path $TestDrive 'expiring'
        $tenant = '22222222-2222-2222-2222-222222222222'
        $null = New-Item -ItemType Directory -Path $folder
        [PSCustomObject]@{ Section = 'Identity'; Collector = 'Entra Security Config'; FileName = '07b-Entra-Security-Config.csv'; Status = 'Complete'; Items = 1; Error = '' } |
            Export-Csv "$folder/_Assessment-Summary.csv"
        [PSCustomObject]@{ CheckId = 'ENTRA-ADMIN-001.1'; Setting = 'Global administrators'; Category = 'Admin'; Status = 'Fail'; CurrentValue = '9'; RecommendedValue = '2 to 4'; Remediation = 'Reduce' } |
            Export-Csv "$folder/07b-Entra-Security-Config.csv"
        $now = [datetime]::UtcNow
        @{ schemaVersion = '1.1'; tenantId = $tenant; decisions = @(@{
            checkId = 'ENTRA-ADMIN-001'; setting = 'Global administrators'; type = 'AcceptedRisk'; match = 'ExactValue'; observedValue = '9'
            justification = 'Migration'; approvedBy = 'Assessor'; evidence = 'Ticket'
            approvedAt = $now.AddDays(-90).ToString('yyyy-MM-ddTHH:mm:ssZ'); expiresAt = $now.AddDays(10).ToString('yyyy-MM-ddTHH:mm:ssZ') }) } |
            ConvertTo-Json -Depth 5 | Set-Content "$folder/_Assessment-Decisions.json"
        $output = & "$PSScriptRoot/../../src/M365-Assess/Common/Export-AssessmentReport.ps1" -AssessmentFolder $folder -TenantId $tenant -DecisionWarningDays 14 3>&1
        @($output | Where-Object { $_ -is [System.Management.Automation.WarningRecord] -and
            $_.Message -match '1 assessor decision expires within 14 days: ENTRA-ADMIN-001' }).Count | Should -Be 1
        Get-Content "$folder/_Assessment-Report.html" -Raw | Should -Match '"decisionWarningDays":\s*14'
    }
}

Describe 'Orchestrator report warnings reach the assessment log (#1061)' {
    BeforeAll {
        $script:orchestrator = Get-Content "$PSScriptRoot/../../src/M365-Assess/Invoke-M365Assessment.ps1" -Raw
    }

    It 'merges the report warning stream into its output' {
        $script:orchestrator | Should -Match '\$reportOutput = & \$reportScriptPath @reportParams 3>&1'
    }

    It 'logs warning records at WARN level' {
        $script:orchestrator | Should -Match 'WarningRecord\]\)\s*\{\s*Write-AssessmentLog -Level WARN'
    }

    It 'passes the connected tenant ID to the report' {
        $script:orchestrator | Should -Match "reportParams\['TenantId'\]\s*=\s*`"\`$\(\`$script:resolvedTenantId\)`""
    }
}
