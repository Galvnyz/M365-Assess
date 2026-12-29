Describe 'Get-ServiceUsage (#1398)' {
    BeforeAll {
        $script:moduleRoot = "$PSScriptRoot/../../src/M365-Assess"
        $script:collector = "$moduleRoot/ValueOpportunity/Get-ServiceUsage.ps1"
        $global:usageMock = @{}
        function global:Assert-GraphConnection { $true }
        function global:Get-MgContext { [PSCustomObject]@{ Environment = $global:usageMock.Cloud } }
        function global:Get-MgSubscribedSku {
            [CmdletBinding()] param([switch]$All)
            [PSCustomObject]@{ SkuPartNumber = 'ANY'; CapabilityStatus = 'Enabled'; ServicePlans = @([PSCustomObject]@{ ServicePlanName = $global:usageMock.Plan; ProvisioningStatus = 'Success' }) }
        }
        function global:Invoke-MgGraphRequest {
            [CmdletBinding()] param($Method, $Uri, $OutputFilePath)
            $global:usageMock.Calls += @($Uri)
            if ($Uri -match 'getOffice365ServicesUserCounts') {
                if ($global:usageMock.ServiceError) { throw $global:usageMock.ServiceError }
                Set-Content -LiteralPath $OutputFilePath -Value $global:usageMock.Csv
                return
            }
            if ($global:usageMock.CopilotError) { throw $global:usageMock.CopilotError }
            @{ value = @(@{ reportRefreshDate = '2026-12-20'; adoptionByProduct = @(@{ reportPeriod = 28; anyAppEnabledUsers = 40; anyAppActiveUsers = 10; microsoftTeamsEnabledUsers = 40; microsoftTeamsActiveUsers = 0 }) }) }
        }
        $script:csv = @(
            'Report Refresh Date,Exchange Active,Exchange Inactive,OneDrive Active,OneDrive Inactive,SharePoint Active,SharePoint Inactive,Skype For Business Active,Skype For Business Inactive,Yammer Active,Yammer Inactive,Teams Active,Teams Inactive,Office 365 Active,Office 365 Inactive,Report Period'
            '2026-12-21,90,10,20,80,30,70,0,100,0,100,50,50,95,5,30'
        ) -join "`n"
    }
    BeforeEach { $global:usageMock = @{ Cloud = 'Global'; Plan = 'M365_COPILOT_APPS'; Csv = $script:csv; Calls = @() } }
    AfterAll {
        Remove-Item function:global:Assert-GraphConnection, function:global:Get-MgContext, function:global:Get-MgSubscribedSku, function:global:Invoke-MgGraphRequest -ErrorAction SilentlyContinue
        Remove-Variable -Name usageMock -Scope Global -ErrorAction SilentlyContinue
    }

    It 'gives licensed and active users per service and per Copilot app' {
        $rows = @(& $collector -ProjectRoot $moduleRoot)
        @($rows | Where-Object Area -EQ 'Microsoft 365' | ForEach-Object { "$($_.Service) $($_.ActiveUsers)/$($_.LicensedUsers)" }) |
            Should -Be 'All services 95/100', 'Exchange 90/100', 'Teams 50/100', 'SharePoint 30/100', 'OneDrive 20/100'
        @($rows | Where-Object Area -EQ 'Microsoft 365 Copilot' | ForEach-Object { "$($_.Service) $($_.ActiveUsers)/$($_.LicensedUsers)" }) | Should -Be 'Any app 10/40', 'Teams 0/40'
        $rows[0].PeriodDays, $rows[0].RefreshDate | Should -Be 30, '2026-12-21'
        $rows[-1].PeriodDays, $rows[-1].RefreshDate | Should -Be 28, '2026-12-20'
    }

    It 'does not ask about Copilot without a license for it' {
        $global:usageMock.Plan = 'EXCHANGE_S_ENTERPRISE'
        $rows = @(& $collector -ProjectRoot $moduleRoot)
        $rows.Area | Sort-Object -Unique | Should -Be 'Microsoft 365'
        $global:usageMock.Calls.Count | Should -Be 1
    }

    It 'says that the counts are not available in <Cloud>, and not zero' -ForEach @{ Cloud = 'USGov' }, @{ Cloud = 'USGovDoD' }, @{ Cloud = 'China' } {
        $global:usageMock.Cloud = $Cloud
        $rows = @(& $collector -ProjectRoot $moduleRoot)
        $rows.Count | Should -Be 1
        $rows[0].DataStatus | Should -Be 'Not available in this cloud'
        $rows[0].ActiveUsers | Should -BeNullOrEmpty
        $global:usageMock.Calls.Count | Should -Be 0
    }

    It 'names the permission and the role when a read is refused, and keeps the other one' {
        $global:usageMock.ServiceError = 'Forbidden (403)'
        $output = @(& $collector -ProjectRoot $moduleRoot 3>&1)
        $warnings = @($output | Where-Object { $_ -is [System.Management.Automation.WarningRecord] } | ForEach-Object { "$_" })
        $warnings[-1] | Should -Match 'active in each service.*Reports\.Read\.All.*Reports Reader'
        @($output | Where-Object { $_.PSObject.Properties['Area'] }).Area | Sort-Object -Unique | Should -Be 'Microsoft 365 Copilot'
    }
}
