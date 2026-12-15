BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Initialize-CheckProgress' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Common/Show-CheckProgress.ps1"
        Mock Write-Host { }
        Mock Write-Progress { }
    }

    Context 'when active sections have automated checks' {
        BeforeAll {
            $registry = @{
                'ENTRA-ADMIN-001' = @{ checkId = 'ENTRA-ADMIN-001'; hasAutomatedCheck = $true; collector = 'Entra' }
                'ENTRA-ADMIN-002' = @{ checkId = 'ENTRA-ADMIN-002'; hasAutomatedCheck = $true; collector = 'Entra' }
                'DNS-SPF-001'     = @{ checkId = 'DNS-SPF-001'; hasAutomatedCheck = $true; collector = 'DNS' }
                'MANUAL-001'      = @{ checkId = 'MANUAL-001'; hasAutomatedCheck = $false; collector = '' }
            }
            Initialize-CheckProgress -ControlRegistry $registry -ActiveSections @('Identity', 'Email')
        }

        It 'should set up global state' {
            $global:CheckProgressState | Should -Not -BeNullOrEmpty
        }

        It 'should count only automated checks in active sections' {
            $global:CheckProgressState.Total | Should -Be 3
        }

        It 'should start with zero completed' {
            $global:CheckProgressState.Completed | Should -Be 0
        }

        It 'should track collector counts' {
            $global:CheckProgressState.CollectorCounts['Entra'] | Should -Be 2
            $global:CheckProgressState.CollectorCounts['DNS'] | Should -Be 1
        }
    }

    Context 'when no sections match any checks' {
        BeforeAll {
            $registry = @{
                'ENTRA-ADMIN-001' = @{ checkId = 'ENTRA-ADMIN-001'; hasAutomatedCheck = $true; collector = 'Entra' }
            }
            Initialize-CheckProgress -ControlRegistry $registry -ActiveSections @('PowerBI')
        }

        It 'should set total to 0' {
            $global:CheckProgressState.Total | Should -Be 0
        }
    }
}

Describe 'Update-CheckProgress' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Common/Show-CheckProgress.ps1"
        Mock Write-Host { }
        Mock Write-Progress { }

        $registry = @{
            'ENTRA-ADMIN-001' = @{ checkId = 'ENTRA-ADMIN-001'; hasAutomatedCheck = $true; collector = 'Entra' }
            'ENTRA-ADMIN-002' = @{ checkId = 'ENTRA-ADMIN-002'; hasAutomatedCheck = $true; collector = 'Entra' }
        }
        Initialize-CheckProgress -ControlRegistry $registry -ActiveSections @('Identity')
    }

    It 'should increment completed count' {
        Update-CheckProgress -CheckId 'ENTRA-ADMIN-001' -Setting 'Global Admin Count' -Status 'Pass'
        $global:CheckProgressState.Completed | Should -Be 1
    }

    It 'should not double-count the same check' {
        Update-CheckProgress -CheckId 'ENTRA-ADMIN-001' -Setting 'Global Admin Count' -Status 'Pass'
        $global:CheckProgressState.Completed | Should -Be 1
    }

    It 'should handle sub-numbered checks by base CheckId' {
        # ENTRA-ADMIN-002.1 shares the same base as ENTRA-ADMIN-002
        Update-CheckProgress -CheckId 'ENTRA-ADMIN-002.1' -Setting 'Sub check' -Status 'Fail'
        $global:CheckProgressState.Completed | Should -Be 2
        # Second sub-number shouldn't increment
        Update-CheckProgress -CheckId 'ENTRA-ADMIN-002.2' -Setting 'Sub check 2' -Status 'Pass'
        $global:CheckProgressState.Completed | Should -Be 2
    }

    It 'should ignore unknown check IDs' {
        $before = $global:CheckProgressState.Completed
        Update-CheckProgress -CheckId 'UNKNOWN-001' -Setting 'Unknown' -Status 'Pass'
        $global:CheckProgressState.Completed | Should -Be $before
    }
}

Describe 'Complete-CheckProgress' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Common/Show-CheckProgress.ps1"
        Mock Write-Host { }
        Mock Write-Progress { }

        $registry = @{
            'ENTRA-ADMIN-001' = @{ checkId = 'ENTRA-ADMIN-001'; hasAutomatedCheck = $true; collector = 'Entra' }
        }
        Initialize-CheckProgress -ControlRegistry $registry -ActiveSections @('Identity')
    }

    It 'should clean up global state' {
        Complete-CheckProgress
        $global:CheckProgressState | Should -BeNullOrEmpty
    }
}

Describe 'Critical-exposure collector transition (#968)' {
    # The collector maps accept both the legacy (StrykerReadiness) and renamed
    # (CriticalExposure) ids so a registry sync flips cleanly with no flag-day.
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Common/Show-CheckProgress.ps1"
        Mock Write-Host { }
        Mock Write-Progress { }
    }

    It 'should track the legacy StrykerReadiness collector under the Security section' {
        $registry = @{
            'ENTRA-BREAKGLASS-001' = @{ checkId = 'ENTRA-BREAKGLASS-001'; hasAutomatedCheck = $true; collector = 'StrykerReadiness' }
        }
        Initialize-CheckProgress -ControlRegistry $registry -ActiveSections @('Security')
        $global:CheckProgressState.CollectorCounts['StrykerReadiness'] | Should -Be 1
    }

    It 'should track the renamed CriticalExposure collector under the Security section' {
        $registry = @{
            'ENTRA-BREAKGLASS-001' = @{ checkId = 'ENTRA-BREAKGLASS-001'; hasAutomatedCheck = $true; collector = 'CriticalExposure' }
        }
        Initialize-CheckProgress -ControlRegistry $registry -ActiveSections @('Security')
        $global:CheckProgressState.CollectorCounts['CriticalExposure'] | Should -Be 1
    }
}

Describe 'Completion messages describe returned results without claiming collection success' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Common/Show-CheckProgress.ps1"
        Mock Write-Host { }
        Mock Write-Progress { }
    }
    BeforeEach {
        . "$PSScriptRoot/../../src/M365-Assess/Common/Show-CheckProgress.ps1"
        $registry = @{
            'ENTRA-ADMIN-001' = @{ checkId='ENTRA-ADMIN-001'; hasAutomatedCheck=$true; collector='Entra' }
            'ENTRA-ADMIN-002' = @{ checkId='ENTRA-ADMIN-002'; hasAutomatedCheck=$true; collector='Entra' }
        }
        Initialize-CheckProgress -ControlRegistry $registry -ActiveSections @('Identity') -Silent
    }
    It 'reports <Reported> of 2 queued checks accurately' -ForEach @(@{Reported=0}, @{Reported=1}, @{Reported=2}) {
        for ($index = 1; $index -le $Reported; $index++) {
            Update-CheckProgress -CheckId "ENTRA-ADMIN-00$index" -Setting 'Fixture' -Status 'Review'
        }
        Complete-CheckProgress
        Should -Invoke Write-Host -Times 1 -ParameterFilter { [string]$Object -like "*Results reported for $Reported of 2 queued security checks*" }
        Should -Invoke Write-Host -Times 0 -ParameterFilter { [string]$Object -match 'All.*security checks complete' }
        $global:CheckProgressState | Should -BeNullOrEmpty
    }
}

Describe 'Update-CheckProgress status symbols (#1075)' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Common/Show-CheckProgress.ps1"
        Mock Write-Progress { }
        $passMark = [string][char]0x2713
    }

    BeforeEach {
        Mock Write-Host { }
        $registry = @{
            'ENTRA-STATUS-001' = @{ checkId = 'ENTRA-STATUS-001'; hasAutomatedCheck = $true; collector = 'Entra' }
        }
        Initialize-CheckProgress -ControlRegistry $registry -ActiveSections @('Identity')
    }

    It 'does not print the Pass mark for <Status>' -ForEach @(
        @{ Status = 'Unknown';       Symbol = '~' }
        @{ Status = 'Skipped';       Symbol = '-' }
        @{ Status = 'NotApplicable'; Symbol = '/' }
        @{ Status = 'NotLicensed';   Symbol = '$' }
        @{ Status = 'SomethingNew';  Symbol = '*' }
    ) {
        Update-CheckProgress -CheckId 'ENTRA-STATUS-001' -Setting 'Status symbol' -Status $Status
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq "$Symbol " } -Times 1 -Exactly
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq "$passMark " } -Times 0 -Exactly
    }

    It 'still prints the Pass mark for Pass' {
        Update-CheckProgress -CheckId 'ENTRA-STATUS-001' -Setting 'Status symbol' -Status 'Pass'
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq "$passMark " } -Times 1 -Exactly
    }

    It 'lists every status in the legend' {
        # The legend is printed by Initialize-CheckProgress in BeforeEach
        foreach ($label in 'Pass', 'Fail', 'Warning', 'Review', 'Info', 'Unknown', 'Skipped', 'Not applicable', 'Not licensed') {
            Should -Invoke Write-Host -ParameterFilter { "$Object" -match [regex]::Escape($label) } -Scope It -Times 1
        }
    }
}
