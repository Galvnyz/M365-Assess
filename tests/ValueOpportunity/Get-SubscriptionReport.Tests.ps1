Describe 'Get-SubscriptionReport (#1397)' {
    BeforeAll {
        $script:moduleRoot = "$PSScriptRoot/../../src/M365-Assess"
        $script:collector = "$moduleRoot/ValueOpportunity/Get-SubscriptionReport.ps1"
        $global:subscriptionMock = @{}
        function global:Assert-GraphConnection { $true }
        function global:Invoke-MgGraphRequest {
            [CmdletBinding()] param($Method, $Uri)
            if ($Uri -ne '/v1.0/directory/subscriptions') { throw "Unexpected address $Uri" }
            if ($global:subscriptionMock.Error) { throw $global:subscriptionMock.Error }
            @{ value = @($global:subscriptionMock.Rows) }
        }
        [PSCustomObject]@{ SkuPartNumber = 'SPE_E5'; License = 'Current name of E5' } | Export-Csv "$TestDrive/08-License-Summary.csv"
    }
    AfterAll {
        Remove-Item function:global:Assert-GraphConnection, function:global:Invoke-MgGraphRequest -ErrorAction SilentlyContinue
        Remove-Variable -Name subscriptionMock -Scope Global -ErrorAction SilentlyContinue
    }

    It 'lists every subscription with its own date and saves no owner or subscription ID' {
        $global:subscriptionMock = @{ Rows = @(
                @{ id = 'secret-1'; commerceSubscriptionId = 'secret-2'; ownerId = 'secret-3'; skuPartNumber = 'SPE_E5'; status = 'Enabled'; isTrial = $false; totalLicenses = 25; createdDateTime = [datetime]'2025-06-01'; nextLifecycleDateTime = '2027-06-01T00:00:00Z' }
                @{ skuPartNumber = 'SPE_E5'; status = 'Enabled'; isTrial = $true; totalLicenses = 5; createdDateTime = '2026-12-01T00:00:00Z'; nextLifecycleDateTime = '2027-01-01T00:00:00Z' }
                @{ skuPartNumber = 'EMS'; status = 'Suspended'; isTrial = $false; totalLicenses = 5; createdDateTime = $null; nextLifecycleDateTime = $null }
                @{ skuPartNumber = 'EMS'; status = 'Deleted'; isTrial = $false; totalLicenses = 5 }
            ) }
        $rows = @(& $collector -ProjectRoot $moduleRoot -AssessmentFolder $TestDrive)
        $rows.License | Should -Be 'Current name of E5', 'Current name of E5', 'Enterprise Mobility + Security E3'
        $rows.NextDate | Should -Be '2027-01-01', '2027-06-01', ''
        $rows.IsTrial | Should -Be $true, $false, $false
        $rows[1].CreatedDate | Should -Be '2025-06-01'
        ($rows | ConvertTo-Json) | Should -Not -Match 'secret'
    }

    It 'warns when the read fails, so the section shows a collection gap' {
        $global:subscriptionMock = @{ Error = 'Forbidden (403)' }
        $output = @(& $collector -ProjectRoot $moduleRoot -AssessmentFolder $TestDrive 3>&1)
        @($output | Where-Object { $_ -isnot [System.Management.Automation.WarningRecord] }).Count | Should -Be 0
        "$($output[-1])" | Should -Match 'Could not read the subscriptions.*Organization\.Read\.All'
    }
}
