BeforeAll {
    . "$PSScriptRoot/../../src/M365-Assess/Common/Resolve-FrameworkScope.ps1"
    . "$PSScriptRoot/../../src/M365-Assess/Common/Build-ReportData.ps1"
}

Describe 'Test-OtherFrameworkOnly' {
    It '<Name>' -ForEach @(
        @{ Name = 'keeps every check without a choice'; Framework = @('cmmc'); Applicable = @(); Expected = $false }
        @{ Name = 'leaves out a check that maps only to other frameworks'; Framework = @('cmmc', 'nist-800-171'); Applicable = @('cis-m365-v7'); Expected = $true }
        @{ Name = 'keeps a check that maps to one chosen framework'; Framework = @('cmmc', 'cis-m365-v7'); Applicable = @('cis-m365-v7', 'soc2'); Expected = $false }
        @{ Name = 'keeps a check that maps to nothing'; Framework = @(); Applicable = @('cis-m365-v7'); Expected = $false }
        @{ Name = 'keeps a critical check'; Severity = 'critical'; Framework = @('cmmc'); Applicable = @('cis-m365-v7'); Expected = $false }
        @{ Name = 'keeps an open Defender alert'; CheckId = 'DEFENDER-ALERTS-001.1'; Framework = @('soc2'); Applicable = @('cis-m365-v7'); Expected = $false }
    ) {
        $check = @{
            CheckId = if ($CheckId) { $CheckId } else { 'INTUNE-FIPS-001.1' }
            Severity = if ($Severity) { $Severity } else { 'high' }
        }
        Test-OtherFrameworkOnly @check -Framework $Framework -Applicable $Applicable | Should -Be $Expected
    }
}

Describe 'Build-ReportDataJson -ApplicableFrameworks' {
    BeforeAll {
        $script:findings = @(
            [PSCustomObject]@{ CheckId = 'INTUNE-FIPS-001.1'; Setting = 'FIPS mode'; Status = 'Fail'; Section = 'Intune'; Category = 'Encryption'; CurrentValue = 'Off'; RecommendedValue = 'On'; Remediation = 'Turn it on'; RiskSeverity = 'High'; Frameworks = @{ cmmc = @{ controlId = 'SC.L2-3.13.11' } } }
            [PSCustomObject]@{ CheckId = 'CA-DEVICE-001.1'; Setting = 'Device policy'; Status = 'Fail'; Section = 'Identity'; Category = 'Access'; CurrentValue = 'None'; RecommendedValue = 'One'; Remediation = 'Add one'; RiskSeverity = 'High'; Frameworks = @{ 'cis-m365-v7' = @{ controlId = '5.1' } } }
        )
        $script:build = { param($Options) ((Build-ReportDataJson -AllFindings $script:findings @Options) -replace '^window\.REPORT_DATA\s*=\s*' -replace ';\s*$') | ConvertFrom-Json }
    }

    It 'marks the check that maps only to other frameworks' {
        $data = & $script:build @{ ApplicableFrameworks = @('cis-m365-v7') }
        $data.applicableFrameworks | Should -Be 'cis-m365-v7'
        $data.findings.Where{ $_.checkId -like 'INTUNE-*' }.otherFrameworksOnly | Should -BeTrue
        $data.findings.Where{ $_.checkId -like 'CA-*' }[0].PSObject.Properties.Name | Should -Not -Contain 'otherFrameworksOnly'
    }

    It 'changes nothing in the data without a choice' {
        $data = & $script:build @{}
        $data.PSObject.Properties.Name | Should -Not -Contain 'applicableFrameworks'
        $data.findings | ForEach-Object { $_.PSObject.Properties.Name | Should -Not -Contain 'otherFrameworksOnly' }
    }
}
