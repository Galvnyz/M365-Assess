BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Get-ComplianceSecurityConfig' {
    BeforeAll {
        # Stub the progress function so Add-Setting's guard passes
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        # Stub the three optional cmdlets so Get-Command finds them
        function Get-AdminAuditLogConfig {
            return @{ UnifiedAuditLogIngestionEnabled = $true }
        }

        function Get-DlpCompliancePolicy {
            return @(
                @{ Name = 'PII Protection'; Enabled = $true; Mode = 'Enable'; TeamsLocation = @('All') }
                @{ Name = 'Financial Data'; Enabled = $true; Mode = 'Enable'; ExchangeLocation = @('All'); SharePointLocation = @('All') }
                @{ Name = 'Disabled Policy'; Enabled = $false; TeamsLocation = $null; Workload = $null }
            )
        }

        function Get-LabelPolicy {
            return @(
                @{ Name = 'Default Label Policy'; Labels = @('Confidential', 'Public') }
            )
        }

        function Get-ProtectionAlert {
            return @(
                @{ Name = 'Activity from infrequent country'; Disabled = $false; NotifyUser = @('TenantAdmins', 'soc@fabrikam.com') }
                @{ Name = 'Mass file deletion';               Disabled = $false }
                @{ Name = 'Disabled Alert';                   Disabled = $true; NotifyUser = @('old@fabrikam.com') }
            )
        }

        function Get-AutoSensitivityLabelPolicy {
            return @(
                @{ Name = 'Auto-label PII'; Enabled = $true; Mode = 'Enable' }
            )
        }

        function Get-SupervisoryReviewPolicyV2 {
            return @(
                @{ Name = 'Comm Compliance Policy'; Enabled = $true }
            )
        }

        # Run the collector by dot-sourcing it
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Security/Get-ComplianceSecurityConfig.ps1"
    }

    It 'Returns a non-empty settings list' {
        $settings.Count | Should -BeGreaterThan 0
    }

    It 'uses captured Exchange evidence after the session is disconnected' -ForEach @(
        @{ Enabled = $true; Expected = 'Pass' }, @{ Enabled = $false; Expected = 'Fail' }
    ) {
        $evidence = [PSCustomObject]@{Enabled=$Enabled;Source='Exchange Online / Get-AdminAuditLogConfig';CollectedAt='2026-01-01T00:00:00Z'}
        $rows = & "$PSScriptRoot/../../src/M365-Assess/Security/Get-ComplianceSecurityConfig.ps1" -AuditConfigEvidence $evidence
        ($rows | Where-Object Setting -EQ 'Unified Audit Log (UAL) Ingestion').Status | Should -Be $Expected
    }

    It 'keeps failed evidence unknown instead of querying Purview for a false value' {
        $rows = & "$PSScriptRoot/../../src/M365-Assess/Security/Get-ComplianceSecurityConfig.ps1" -AuditConfigEvidence ([PSCustomObject]@{Error='Capture failed'}) -WarningAction SilentlyContinue
        ($rows | Where-Object Setting -EQ 'Unified Audit Log (UAL) Ingestion').Status | Should -Be 'Unknown'
    }

    It 'All settings have required properties' {
        foreach ($s in $settings) {
            $s.PSObject.Properties.Name | Should -Contain 'Category'
            $s.PSObject.Properties.Name | Should -Contain 'Setting'
            $s.PSObject.Properties.Name | Should -Contain 'Status'
            $s.PSObject.Properties.Name | Should -Contain 'CurrentValue'
            $s.PSObject.Properties.Name | Should -Contain 'RecommendedValue'
            $s.PSObject.Properties.Name | Should -Contain 'CheckId'
        }
    }

    It 'All Status values are valid' {
        $validStatuses = @('Pass', 'Fail', 'Warning', 'Review', 'Info', 'Unknown')
        foreach ($s in $settings) {
            $s.Status | Should -BeIn $validStatuses `
                -Because "Setting '$($s.Setting)' has status '$($s.Status)'"
        }
    }

    It 'All non-empty CheckIds follow naming convention' {
        $withCheckId = $settings | Where-Object { $_.CheckId -and $_.CheckId.Trim() -ne '' }
        $withCheckId.Count | Should -BeGreaterThan 0
        foreach ($s in $withCheckId) {
            $s.CheckId | Should -Match '^[A-Z]+(-[A-Z0-9]+)+-\d{3}(\.\d+)?$' `
                -Because "CheckId '$($s.CheckId)' should follow convention"
        }
    }

    It 'All CheckIds use the COMPLIANCE- prefix (or COPILOT-DLP for the Copilot location)' {
        $withCheckId = $settings | Where-Object { $_.CheckId -and $_.CheckId.Trim() -ne '' }
        foreach ($s in $withCheckId) {
            $s.CheckId | Should -Match '^(COMPLIANCE-|COPILOT-DLP-)' `
                -Because "CheckId '$($s.CheckId)' should use COMPLIANCE- prefix"
        }
    }

    It 'Unified Audit Log is unknown without identifiable Exchange connection' {
        $auditCheck = $settings | Where-Object {
            $_.CheckId -like 'COMPLIANCE-AUDIT-001*' -and $_.Setting -eq 'Unified Audit Log (UAL) Ingestion'
        }
        $auditCheck | Should -Not -BeNullOrEmpty
        $auditCheck.Status | Should -Be 'Unknown'
    }

    It 'DLP Policies check passes with enabled policies' {
        $dlpCheck = $settings | Where-Object {
            $_.CheckId -like 'COMPLIANCE-DLP-001*' -and $_.Setting -eq 'DLP Policies'
        }
        $dlpCheck | Should -Not -BeNullOrEmpty
        $dlpCheck.Status | Should -Be 'Pass'
    }

    It 'DLP Covers Teams check passes when at least one policy includes Teams' {
        $dlpTeams = $settings | Where-Object {
            $_.CheckId -like 'COMPLIANCE-DLP-002*' -and $_.Setting -eq 'DLP Covers Teams'
        }
        $dlpTeams | Should -Not -BeNullOrEmpty
        $dlpTeams.Status | Should -Be 'Pass'
    }

    It 'Sensitivity Label Policies check passes with published policies' {
        $labelCheck = $settings | Where-Object {
            $_.CheckId -like 'COMPLIANCE-LABELS-001*' -and $_.Setting -eq 'Sensitivity Label Policies'
        }
        $labelCheck | Should -Not -BeNullOrEmpty
        $labelCheck.Status | Should -Be 'Pass'
    }

    It 'DLP Workload Coverage check passes when Exchange and SharePoint are covered' {
        $dlpCoverage = $settings | Where-Object { $_.CheckId -like 'COMPLIANCE-DLP-003*' }
        $dlpCoverage | Should -Not -BeNullOrEmpty
        $dlpCoverage.Status | Should -Be 'Pass'
    }

    It 'Alert Policies check passes when enabled policies exist' {
        $alertCheck = $settings | Where-Object { $_.CheckId -like 'COMPLIANCE-ALERTPOLICY-001*' }
        $alertCheck | Should -Not -BeNullOrEmpty
        $alertCheck.Status | Should -Be 'Pass'
    }

    It 'names the addresses that enabled alert policies notify (#1321)' {
        $recipients = @(($settings | Where-Object { $_.CheckId -like 'COMPLIANCE-ALERTPOLICY-001*' }).Evidence.Recipients)
        $recipients.Count | Should -Be 1
        $recipients[0].Policy | Should -Be 'Activity from infrequent country'
        $recipients[0].Address | Should -Be 'soc@fabrikam.com'
    }

    It 'Auto-Labeling check passes when enabled policies exist' {
        $autoLabel = $settings | Where-Object { $_.CheckId -like 'COMPLIANCE-LABELS-002*' }
        $autoLabel | Should -Not -BeNullOrEmpty
        $autoLabel.Status | Should -Be 'Pass'
    }

    It 'Communication Compliance check passes when enabled policies exist' {
        $comms = $settings | Where-Object { $_.CheckId -like 'COMPLIANCE-COMMS-001*' }
        $comms | Should -Not -BeNullOrEmpty
        $comms.Status | Should -Be 'Pass'
    }

    It 'Produces settings across multiple categories' {
        $categories = $settings | Select-Object -ExpandProperty Category -Unique
        $categories.Count | Should -BeGreaterOrEqual 4
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-ComplianceSecurityConfig - Cmdlets Not Available' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        # Do NOT define Get-AdminAuditLogConfig, Get-DlpCompliancePolicy, Get-LabelPolicy
        # so Get-Command returns $null for each, triggering the 'Review' paths

        # Run the collector by dot-sourcing it
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Security/Get-ComplianceSecurityConfig.ps1"
    }

    It 'Returns settings even when cmdlets are unavailable' {
        $settings.Count | Should -BeGreaterThan 0
    }

    It 'Unavailable cmdlets never produce conclusions' {
        foreach ($s in $settings) {
            $s.Status | Should -BeIn @('Review','Unknown') `
                -Because "Setting '$($s.Setting)' should be Review when cmdlet is not available"
        }
    }

    It 'asks for a role instead of a connection when Purview is connected (#1291)' {
        function Get-ConnectionInformation { [PSCustomObject]@{ State = 'Connected'; IsEopSession = $true } }
        $rows = @(& "$PSScriptRoot/../../src/M365-Assess/Security/Get-ComplianceSecurityConfig.ps1" -AuditConfigEvidence @{ Error = 'Offline' } 3>$null)
        foreach ($id in 'COMPLIANCE-DLP-001', 'COMPLIANCE-LABELS-001', 'COMPLIANCE-LABELS-002', 'COMPLIANCE-ALERTPOLICY-001') {
            $row = $rows | Where-Object CheckId -Like "$id.*"
            $row.Status | Should -Be 'Unknown'
            $row.Limitations | Should -Match 'Purview is connected'
            $row.Remediation | Should -Match 'Global Reader'
            $row.Remediation | Should -Not -Match 'Connect to Security'
        }
    }

    It 'names the Communication Compliance role group when the cmdlet is not exposed' {
        $comms = @($settings | Where-Object { $_.Setting -eq 'Communication Compliance Policies' })
        $comms.Count | Should -Be 1
        $comms[0].Status | Should -Be 'Unknown'
        $comms[0].Limitations | Should -Match 'Communication Compliance'
        $comms[0].Limitations | Should -Match 'role group'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-ComplianceSecurityConfig - Copilot DLP (#1140)' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        $script:copilotLoc = '[{"Workload":"Applications","Location":"470f2276-e011-4e9d-a6ec-20768be3a4b0","Inclusions":[{"Type":"Tenant","Identity":"All"}]}]'
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        $script:collector = "$PSScriptRoot/../../src/M365-Assess/Security/Get-ComplianceSecurityConfig.ps1"

        # Stubs are closures defined inside this helper, so the collector run
        # from here sees them and the fixture data they captured.
        function Get-CopilotDlpRow {
            param([bool]$Licensed = $true, [object[]]$Policies = @(), [hashtable]$Rules = @{})
            $plan = if ($Licensed) { 'a62f8878-de10-42f3-b68f-6149a25ceb97' } else { '57ff2da0-773e-42df-b2af-ffb7a2317929' }
            $null = Set-Item -Path Function:\Get-AdminAuditLogConfig -Value { return @{ UnifiedAuditLogIngestionEnabled = $true } }
            $null = Set-Item -Path Function:\Get-DlpCompliancePolicy -Value { return $Policies }.GetNewClosure()
            $null = Set-Item -Path Function:\Get-DlpComplianceRule -Value {
                param([string]$Policy)
                if ($Rules[$Policy] -eq 'throw') { throw 'Access denied' }
                return $Rules[$Policy]
            }.GetNewClosure()
            $null = Set-Item -Path Function:\Invoke-MgGraphRequest -Value {
                param($Method, $Uri, $ErrorAction)
                return @{ value = @(@{ capabilityStatus = 'Enabled'; servicePlans = @(@{ servicePlanId = $plan }) }) }
            }.GetNewClosure()
            $rows = & $script:collector -WarningAction SilentlyContinue
            return ($rows | Where-Object { $_.CheckId -like 'COPILOT-DLP-001*' })
        }
    }

    It 'passes with an enforced Copilot policy whose rule blocks content processing' {
        $policies = @([PSCustomObject]@{ Name = 'Copilot Block'; Enabled = $true; Mode = 'Enable'; Locations = $script:copilotLoc; EnforcementPlanes = @('CopilotExperiences') })
        $rules = @{ 'Copilot Block' = @([PSCustomObject]@{ Name = 'r1'; Disabled = $false; RestrictAccess = @(@{ setting = 'ExcludeContentProcessing'; value = 'Block' }) }) }
        (Get-CopilotDlpRow -Policies $policies -Rules $rules).Status | Should -Be 'Pass'
    }

    It 'warns when the only Copilot policy runs in simulation' {
        $policies = @([PSCustomObject]@{ Name = 'Default Copilot'; Enabled = $true; Mode = 'TestWithNotifications'; Locations = $script:copilotLoc; EnforcementPlanes = @() })
        $rules = @{ 'Default Copilot' = @([PSCustomObject]@{ Name = 'r1'; Disabled = $false; RestrictAccess = @(@{ setting = 'ExcludeContentProcessing'; value = 'Block' }) }) }
        $row = Get-CopilotDlpRow -Policies $policies -Rules $rules
        $row.Status | Should -Be 'Warning'
        $row.CurrentValue | Should -Match 'TestWithNotifications'
    }

    It 'warns when an enforced Copilot policy has no blocking rule' {
        $policies = @([PSCustomObject]@{ Name = 'Audit only'; Enabled = $true; Mode = 'Enable'; Locations = '[]'; EnforcementPlanes = @('CopilotExperiences') })
        $rules = @{ 'Audit only' = @([PSCustomObject]@{ Name = 'r1'; Disabled = $false; BlockAccess = $false; RestrictAccess = @() }) }
        (Get-CopilotDlpRow -Policies $policies -Rules $rules).Status | Should -Be 'Warning'
    }

    It 'does not pass disabled blocking rules or unverified Copilot policy modes' {
        $policy = @{ Name = 'Copilot'; Enabled = $true; Mode = 'Enable'; Locations = $script:copilotLoc }
        $rules = @{ Copilot = @(@{ Disabled = $true; BlockAccess = $true }, @{ Disabled = $false; RestrictAccess = @('DoNotBlock') }) }
        (Get-CopilotDlpRow -Policies @($policy) -Rules $rules).Status | Should -Be 'Warning'
        $policy.Mode = $null
        (Get-CopilotDlpRow -Policies @($policy) -Rules $rules).Status | Should -Be 'Unknown'
    }

    It 'fails when no DLP policy targets the Copilot location' {
        $policies = @([PSCustomObject]@{ Name = 'Exchange PII'; Enabled = $true; Mode = 'Enable'; Locations = '[]'; EnforcementPlanes = @(); Workload = 'Exchange' })
        (Get-CopilotDlpRow -Policies $policies).Status | Should -Be 'Fail'
    }

    It 'reports NotLicensed without Copilot seats' {
        (Get-CopilotDlpRow -Licensed $false).Status | Should -Be 'NotLicensed'
    }

    It 'reports Unknown when the Copilot policy rules cannot be read' {
        $policies = @([PSCustomObject]@{ Name = 'Copilot Block'; Enabled = $true; Mode = 'Enable'; Locations = $script:copilotLoc; EnforcementPlanes = @('CopilotExperiences') })
        (Get-CopilotDlpRow -Policies $policies -Rules @{ 'Copilot Block' = 'throw' }).Status | Should -Be 'Unknown'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-ComplianceSecurityConfig - the same setting names in every case (#1475)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        $collector = "$PSScriptRoot/../../src/M365-Assess/Security/Get-ComplianceSecurityConfig.ps1"
        $commands = 'Get-DlpCompliancePolicy', 'Get-LabelPolicy', 'Get-ProtectionAlert', 'Get-AutoSensitivityLabelPolicy', 'Get-SupervisoryReviewPolicyV2'
        # Setting name per check, with the commands working, failing or missing.
        function Get-SettingName {
            param([ValidateSet('Working', 'Failing', 'Missing')][string]$Case)
            foreach ($command in $commands) {
                if ($Case -eq 'Missing') { Remove-Item -Path "Function:\$command" -ErrorAction SilentlyContinue; continue }
                $body = if ($Case -eq 'Failing') { { throw 'Access denied' } } else { { } }
                Set-Item -Path "Function:\global:$command" -Value $body
            }
            $names = @{}
            foreach ($row in @(& $collector -AuditConfigEvidence @{ Error = 'Offline' } 3> $null)) { $names[($row.CheckId -split '\.')[0]] = $row.Setting }
            $names
        }
        $script:working = Get-SettingName -Case Working
        $script:failing = Get-SettingName -Case Failing
        $script:missing = Get-SettingName -Case Missing
    }

    It 'names <_> the same when it is collected, fails or is missing' -ForEach @(
        'COMPLIANCE-AUDIT-001', 'COMPLIANCE-DLP-001', 'COMPLIANCE-DLP-002', 'COMPLIANCE-DLP-003', 'COPILOT-DLP-001'
        'COMPLIANCE-LABELS-001', 'COMPLIANCE-LABELS-002', 'COMPLIANCE-ALERTPOLICY-001', 'COMPLIANCE-COMMS-001'
    ) {
        $script:working[$_] | Should -Not -BeNullOrEmpty
        $script:failing[$_] | Should -BeExactly $script:working[$_]
        $script:missing[$_] | Should -BeExactly $script:working[$_]
    }

    It 'has every check of the fallback list in the test above' {
        $text = Get-Content -LiteralPath $collector -Raw
        $fallback = [regex]::Match($text, '(?s)\$expectedChecks = \[ordered\]@\{(.+?)\n\}').Groups[1].Value
        $ids = [regex]::Matches($fallback, "'([A-Z]+-[A-Z]+-\d{3})' = '([^']+)'")
        $ids.Count | Should -Be 9
        foreach ($entry in $ids) { $entry.Groups[2].Value | Should -BeExactly $script:working[$entry.Groups[1].Value] }
    }

    AfterAll {
        foreach ($name in @($commands) + 'Update-CheckProgress') { Remove-Item -Path "Function:\$name" -ErrorAction SilentlyContinue }
    }
}
