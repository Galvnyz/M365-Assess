Describe 'Purview policy enforcement across collectors' {
    BeforeAll {
        $base = "$PSScriptRoot/../../src/M365-Assess"
        . "$base/Common/PurviewPolicy.ps1"
        . "$base/Orchestrator/AssessmentHelpers.ps1"
        function Update-CheckProgress {}
        function Invoke-MgGraphRequest { @{ value = @() } }
        function Get-SPOTenant { throw 'Offline' }
        function Get-LabelPolicy { $fixture.Labels }
        function Get-ProtectionAlert { $fixture.Alerts }
        function Get-SupervisoryReviewPolicyV2 {}
        function Get-AutoSensitivityLabelPolicy { $fixture.Auto }
        function Get-DlpCompliancePolicy {
            param([switch]$DistributionDetail)
            $fixture.DlpDetail = $DistributionDetail.IsPresent
            if ($fixture.Denied) { throw 'Access denied' }
            $fixture.Dlp
        }
        function Get-RetentionCompliancePolicy {
            param([switch]$DistributionDetail)
            $fixture.RetentionDetail = $DistributionDetail.IsPresent
            if ($fixture.Denied) { throw 'Access denied' }
            $fixture.Retention
        }
        function Get-PolicyChecks {
            $rows = & "$base/Security/Get-ComplianceSecurityConfig.ps1" -AuditConfigEvidence @{ Error = 'Offline' } -WarningAction SilentlyContinue
            $checks = @{}
            foreach ($row in $rows) { $checks[$row.CheckId.Split('.')[0]] = $row }
            $checks
        }
        function Get-SocPolicyChecks {
            $rows = & "$base/SOC2/Get-SOC2ConfidentialityControls.ps1" -WarningAction SilentlyContinue
            $checks = @{}
            foreach ($row in $rows) { $checks[$row.ControlId] = $row.Status }
            $checks
        }
    }
    BeforeEach {
        $fixture = @{ Dlp = @(); Retention = @(); Labels = @(); Auto = @(); Alerts = @() }
    }

    It 'keeps enabled <Mode> policies out of every enforcement and coverage pass' -ForEach @(
        @{ Mode = 'TestWithNotifications' }
        @{ Mode = 'TestWithoutNotifications' }
    ) {
        $fixture.Dlp = @([pscustomobject]@{
            Enabled = $true; Mode = $Mode; Workload = 'Exchange,SharePoint,Teams'
            TeamsLocation = 'All'; ExchangeLocation = 'All'; OneDriveLocation = 'All'
        })
        $fixture.Auto = $fixture.Dlp
        $checks = Get-PolicyChecks
        $fixture.DlpDetail | Should -BeTrue
        foreach ($id in 'COMPLIANCE-DLP-001','COMPLIANCE-DLP-002','COMPLIANCE-DLP-003','COMPLIANCE-LABELS-002') {
            $checks[$id].Status | Should -Be 'Fail'
        }
        $checks['COMPLIANCE-DLP-001'].CurrentValue | Should -Match '0 of 1 enforcing, 1 in simulation'
        (Get-SocPolicyChecks)['C-03'] | Should -Be 'Fail'
    }

    It 'rejects the generic workload list even when the policy enforces' {
        $fixture.Dlp = @(@{ Enabled = $true; Mode = 'Enable'; Workload = 'Exchange,SharePoint,Teams'
            TeamsLocation = @(); ExchangeLocation = 'None'; SharePointLocation = @(''); OneDriveLocation = $null })
        $checks = Get-PolicyChecks
        $checks['COMPLIANCE-DLP-001'].Status | Should -Be 'Pass'
        $checks['COMPLIANCE-DLP-002'].Status | Should -Be 'Fail'
        $checks['COMPLIANCE-DLP-003'].Status | Should -Be 'Fail'
    }

    It 'credits only the locations belonging to enforcing policies' {
        $fixture.Dlp = @(
            @{ Enabled = 'True'; Mode = 'Enable'; ExchangeLocation = 'All'; TeamsLocation = @(); SharePointLocation = @(); OneDriveLocation = @() }
            @{ Enabled = $true; Mode = 'TestWithoutNotifications'; TeamsLocation = 'All'; OneDriveLocation = 'All' }
            @{ Enabled = 'False'; Mode = 'Enable'; TeamsLocation = 'All'; SharePointLocation = 'All' }
        )
        $checks = Get-PolicyChecks
        $checks['COMPLIANCE-DLP-001'].Status | Should -Be 'Pass'
        $checks['COMPLIANCE-DLP-002'].Status | Should -Be 'Fail'
        $checks['COMPLIANCE-DLP-003'].Status | Should -Be 'Warning'
        $fixture.Dlp += @{ Mode = 'Enable'; OneDriveLocation = 'All'; TeamsLocation = 'All' }
        $checks = Get-PolicyChecks
        $checks['COMPLIANCE-DLP-002'].Status | Should -Be 'Pass'
        $checks['COMPLIANCE-DLP-003'].Status | Should -Be 'Pass'
    }

    It 'does not invent locations when scope was not returned' {
        $fixture.Dlp = @(@{ Enabled = $true; Mode = 'Enable'; Workload = 'Exchange,SharePoint,Teams' })
        $checks = Get-PolicyChecks
        $checks['COMPLIANCE-DLP-001'].Status | Should -Be 'Pass'
        $checks['COMPLIANCE-DLP-002'].Status | Should -Be 'Unknown'
        $checks['COMPLIANCE-DLP-003'].Status | Should -Be 'Unknown'
    }

    It 'distinguishes missing evidence from a confirmed empty list' {
        $fixture.Denied = $true
        $checks = Get-PolicyChecks
        $checks['COMPLIANCE-DLP-001'].Status | Should -Be 'Unknown'
        $checks['COMPLIANCE-DLP-003'].Status | Should -Be 'Unknown'
        $rows = @(& "$base/Purview/Get-PurviewRetentionConfig.ps1" -WarningAction SilentlyContinue)
        $rows.Count | Should -Be 5
        @($rows | Where-Object Status -ne 'Unknown').Count | Should -Be 0
        $fixture.Denied = $false
        (Get-PolicyChecks)['COMPLIANCE-DLP-001'].Status | Should -Be 'Fail'
    }

    It 'does not treat a disabled or pending deletion policy as enforcing' {
        $fixture.Dlp = @(@{ Enabled = $false; Mode = 'Enable' }, @{ Enabled = $true; Mode = 'PendingDeletion' })
        (Get-PolicyChecks)['COMPLIANCE-DLP-001'].Status | Should -Be 'Fail'
        (Get-SocPolicyChecks)['C-03'] | Should -Be 'Fail'
    }

    It 'does not count missing retention state or unrecognized modes as protection' {
        $fixture.Retention = @(@{ Mode = 'Enforce' }, @{ Enabled = $true; Mode = 'Unexpected' })
        $rows = @(& "$base/Purview/Get-PurviewRetentionConfig.ps1")
        $rows.Count | Should -Be 5
        @($rows | Where-Object Status -ne 'Unknown').Count | Should -Be 0
        (Get-SocPolicyChecks)['C-06'] | Should -Be 'Review'
    }

    It 'uses Unknown or SOC 2 Review when the operating mode is missing' {
        $fixture.Dlp = $fixture.Retention = $fixture.Auto = @(@{ Enabled = $true })
        $checks = Get-PolicyChecks
        $checks['COMPLIANCE-DLP-001'].Status | Should -Be 'Unknown'
        $checks['COMPLIANCE-LABELS-002'].Status | Should -Be 'Unknown'
        $soc = Get-SocPolicyChecks
        $soc['C-03'] | Should -Be 'Review'
        $soc['C-06'] | Should -Be 'Review'
    }

    It 'requires published labels and explicit alert state' {
        $fixture.Labels = @(@{ Disabled = $true; Labels = @('Private') }, @{ Labels = @() })
        $fixture.Alerts = @(@{ Name = 'State missing' })
        $checks = Get-PolicyChecks
        $checks['COMPLIANCE-ALERTPOLICY-001'].Status | Should -Be 'Unknown'
        $checks['COMPLIANCE-LABELS-001'].Status | Should -Be 'Fail'
        (Get-SocPolicyChecks)['C-04'] | Should -Be 'Fail'
    }

    It 'requires an enabled retention policy in Enforce mode for SOC 2 and workload coverage' {
        $fixture.Retention = @(
            @{ Enabled = $true; Mode = 'AuditAndNotify'; ExchangeLocation = 'All' }
            @{ Enabled = $false; Mode = 'Enforce'; TeamsChatLocation = 'All' }
            @{ Enabled = $true; Mode = 'Enforce'; IsSimulation = $true; SharePointLocation = 'All' }
        )
        $rows = @(& "$base/Purview/Get-PurviewRetentionConfig.ps1")
        $fixture.RetentionDetail | Should -BeTrue
        $rows.Status | Should -Be @('Fail','Fail','Fail','Fail','Warning')
        (Get-SocPolicyChecks)['C-06'] | Should -Be 'Fail'
        $fixture.Retention += @{ Enabled = $true; Mode = 'Enforce'; Workload = 'Exchange,SharePoint,Teams'
            ExchangeLocation = @(); SharePointLocation = @(); OneDriveLocation = @(); TeamsChatLocation = 'All' }
        $rows = @(& "$base/Purview/Get-PurviewRetentionConfig.ps1")
        $rows.Status | Should -Be @('Pass','Fail','Pass','Fail','Warning')
        (Get-SocPolicyChecks)['C-06'] | Should -Be 'Pass'
    }
}

Describe 'Get-PurviewCommandGap (#1291)' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Common/PurviewPolicy.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        $script:query = @{ Command = 'Get-RetentionCompliancePolicy'; Role = 'View-Only Retention Management' }
        function Get-ConnectionInformation { }
    }

    It 'asks for a role, not a connection, when Purview is connected without the command' {
        Mock Get-ConnectionInformation { [PSCustomObject]@{ State = 'Connected'; IsEopSession = $true } }
        $gap = Get-PurviewCommandGap @query
        $gap.Reason | Should -Match 'Purview is connected, but the signed-in identity has no role'
        $gap.Remediation | Should -Match 'Global Reader.*View-Only Retention Management'
        $gap.Remediation | Should -Not -Match 'Connect-Service'
        Get-RecommendedAction -ErrorMessage $gap.Reason | Should -Match 'Check Purview roles'
    }

    It 'asks for a connection when <Case>' -ForEach @(
        @{ Case = 'no session is open'; Session = @() }
        @{ Case = 'only Exchange Online is connected'; Session = @([PSCustomObject]@{ State = 'Connected'; IsEopSession = $false }) }
        @{ Case = 'the Purview session is broken'; Session = @([PSCustomObject]@{ State = 'Broken'; IsEopSession = $true }) }
    ) {
        $script:session = $Session
        Mock Get-ConnectionInformation { $script:session }
        $gap = Get-PurviewCommandGap @query
        $gap.Reason | Should -Match '^Not connected'
        $gap.Remediation | Should -Match 'Connect-Service -Service Purview'
        Get-RecommendedAction -ErrorMessage $gap.Reason | Should -Match 'Connect to the required service'
    }

    It 'asks for a connection when the Exchange module is not loaded' {
        Mock Get-ConnectionInformation { throw 'not recognized' }
        (Get-PurviewCommandGap @query).Reason | Should -Match '^Not connected'
    }

    It 'reports the error when the command exists but failed' {
        function Get-RetentionCompliancePolicy { }
        $gap = Get-PurviewCommandGap @query -ErrorMessage 'Server side error'
        $gap.Reason | Should -Be 'Get-RetentionCompliancePolicy failed: Server side error'
        $gap.Remediation | Should -Not -Match 'Connect|role'
    }
}
