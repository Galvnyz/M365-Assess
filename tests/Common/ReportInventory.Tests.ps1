BeforeAll {
    . "$PSScriptRoot/../../src/M365-Assess/Common/Build-ReportData.ps1"
}

Describe 'Assessment inventory' {
    It 'S02 preserves security defaults and separate registration populations without raw identities' {
        $sample = @{
            tenant = @([pscustomobject]@{ SecurityDefaultsEnabled = $false })
            users = @([pscustomobject]@{ SignedIn = 0; CloudOnly = 2 })
            mfa = @(
                [pscustomobject]@{ IsMfaRegistered = $true; IsSsprRegistered = 'False'; UserPrincipalName = 'private@example.test' }
                [pscustomobject]@{ IsMfaRegistered = 'False'; IsSsprRegistered = 'Unknown' }
                [pscustomobject]@{ IsMfaRegistered = $null; IsSsprRegistered = $false }
            )
        }
        $candidate = Build-ReportDataJson -SectionData $sample -IncludeReportExtras
        $candidate | Should -Not -Match 'private@example.test'
        $data = $candidate.Substring('window.REPORT_DATA = '.Length).TrimEnd(';') | ConvertFrom-Json
        $inventory = $data.reportExtras.inventory
        $inventory.securityDefaultsEnabled | Should -BeFalse
        $inventory.users.SignedIn | Should -Be 0
        $inventory.users.CloudOnly | Should -Be 2
        $inventory.registration.IsMfaRegistered.yes | Should -Be 1
        $inventory.registration.IsMfaRegistered.known | Should -Be 2
        $inventory.registration.IsMfaRegistered.unknown | Should -Be 1
        $inventory.registration.IsSsprRegistered.yes | Should -Be 0
        $inventory.registration.IsSsprRegistered.known | Should -Be 2
        $inventory.registration.PSObject.Properties.Name | Should -Not -Contain 'IsMfaCapable'
        Build-ReportDataJson -SectionData $sample | Should -Not -Match 'reportExtras|private@example.test'
    }

    It 'S02 rates registration over accounts that can do MFA only' {
        $sample = @{
            mfa = @(
                [pscustomobject]@{ IsMfaRegistered = 'True'; MfaScope = 'Included' }
                [pscustomobject]@{ IsMfaRegistered = 'False'; MfaScope = 'Included' }
                [pscustomobject]@{ IsMfaRegistered = 'False'; MfaScope = 'Excluded'; MfaScopeReason = 'Disabled account' }
            )
        }
        $data = (Build-ReportDataJson -SectionData $sample -IncludeReportExtras).Substring('window.REPORT_DATA = '.Length).TrimEnd(';') | ConvertFrom-Json
        $data.reportExtras.inventory.registration.IsMfaRegistered.yes | Should -Be 1
        $data.reportExtras.inventory.registration.IsMfaRegistered.known | Should -Be 2
        $data.reportExtras.inventory.registration.IsMfaRegistered.unknown | Should -Be 0
    }

    It 'D04 emits no registration or directory claims for an empty collection' {
        Build-ReportDataJson -IncludeReportExtras | Should -Not -Match '"inventory"'
    }
}