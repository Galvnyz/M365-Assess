BeforeAll {
    $common = "$PSScriptRoot/../../src/M365-Assess/Common"
    . "$common/AssessmentDecisions.ps1"
    . "$common/Get-CaCoverageEvidence.ps1"
    . "$common/Get-ExoAuditConfig.ps1"
    . "$common/Build-ReportData.ps1"
    . "$common/Export-AssessmentBridgeJson.ps1"
    function Get-ConnectionInformation { }
    function New-DecisionDocument {
        [PSCustomObject]@{schemaVersion='1.0';tenantId='11111111-1111-1111-1111-111111111111';decisions=@(
            [PSCustomObject]@{checkId='CA-TEST-001';setting='Protection';type='AcceptedRisk';justification='Approved migration';approvedBy='Assessor';approvedAt='2026-01-01T00:00:00Z';expiresAt='2099-01-01T00:00:00Z';evidence='Change reference';observedValue='False'}
        )}
    }
    function New-Observation {
        [PSCustomObject]@{CheckId='CA-TEST-001.1';Setting='Protection';Status='Fail';CurrentValue='False';Section='Entra';RiskSeverity='high';Frameworks=@{'cis-m365-v6'=@{controlId='1.1';profiles=@('E3')}}}
    }
}
Describe 'Assessor decisions preserve observations' {
    BeforeEach { $finding = New-Observation; $document = New-DecisionDocument }
    It 'excludes active accepted risk from actionable work without altering a failure' {
        Add-AssessmentDecisions -Findings @($finding) -Document $document
        $finding.Status | Should -Be 'Fail'
        $finding.CurrentValue | Should -Be 'False'
        $finding.Actionable | Should -BeFalse
        $finding.Decision.state | Should -Be 'Active'
    }
    It 'restores expired decisions to actionable work' {
        $document.decisions[0].expiresAt = '2026-02-01T00:00:00Z'
        Add-AssessmentDecisions -Findings @($finding) -Document $document
        $finding.Actionable | Should -BeTrue
        $finding.Decision.state | Should -Be 'Expired'
    }
    It 'does not reuse a waiver when the observed value changes' {
        $finding.CurrentValue = 'New failure'
        Add-AssessmentDecisions -Findings @($finding) -Document $document
        $finding.Decision.state | Should -Be 'EvidenceChanged'
        $finding.Actionable | Should -BeTrue
    }
    It 'never applies manual attestations to automated pass or fail observations' -ForEach @('Fail','Pass','Unknown') {
        $finding.Status = $_
        $document.decisions[0].type = 'ManualAttestation'
        Add-AssessmentDecisions -Findings @($finding) -Document $document
        $finding.Decision.state | Should -Be 'Ineligible'
        $finding.Status | Should -Be $_
    }
    It 'retains manual Review observations alongside active attestations' {
        $finding.Status = 'Review'; $document.decisions[0].type = 'ManualAttestation'
        Add-AssessmentDecisions -Findings @($finding) -Document $document
        $finding.Status | Should -Be 'Review'
        $finding.Decision.state | Should -Be 'Active'
    }
    It 'rejects ambiguous finding scope even if sub-numbers change' {
        $other = New-Observation; $other.CheckId='CA-TEST-001.2'
        Add-AssessmentDecisions -Findings @($finding,$other) -Document $document
        $finding.Decision.state | Should -Be 'Ambiguous'
    }
    It 'validates tenant identity and rejects duplicate scopes' {
        $path = Join-Path $TestDrive 'decisions.json'
        $document | ConvertTo-Json -Depth 8 | Set-Content $path
        (Import-AssessmentDecisions -Path $path -TenantId $document.tenantId).decisions.Count | Should -Be 1
        { Import-AssessmentDecisions -Path $path -TenantId 'different' } | Should -Throw '*tenantId*'
        $document.decisions = @($document.decisions[0],$document.decisions[0])
        $document | ConvertTo-Json -Depth 8 | Set-Content $path
        { Import-AssessmentDecisions -Path $path -TenantId $document.tenantId } | Should -Throw '*Duplicate*'
    }
    It 'reports a missing decisions file by path' {
        { Import-AssessmentDecisions -Path (Join-Path $TestDrive 'missing.json') -SkipTenantCheck } | Should -Throw '*not found*'
    }
    It 'checks only the shape when asked to skip the tenant check' {
        $path = Join-Path $TestDrive 'shape.json'
        $document | ConvertTo-Json -Depth 8 | Set-Content $path
        (Import-AssessmentDecisions -Path $path -SkipTenantCheck).decisions.Count | Should -Be 1
        { Import-AssessmentDecisions -Path $path -TenantId '' } | Should -Throw '*not collected*'
    }
}
Describe 'Accepting a risk by result (#1104)' {
    BeforeEach {
        $finding = New-Observation
        $document = New-DecisionDocument
        $document.decisions[0].expiresAt = '2026-12-31T00:00:00Z'
        $document.decisions[0] | Add-Member -NotePropertyMembers @{ match = 'SameResult'; observedStatus = 'Fail' }
        $asOf = [datetimeoffset]'2026-06-01T00:00:00Z'
        $path = Join-Path $TestDrive 'by-result.json'
    }
    It 'stays active while the value changes and the status is <Status>' -ForEach @(@{ Status = 'Fail' }, @{ Status = 'Warning' }) {
        $finding.Status = $Status; $finding.CurrentValue = '9 of 12 domains'
        Add-AssessmentDecisions -Findings @($finding) -Document $document -AsOf $asOf
        $finding.Decision.state | Should -Be 'Active'
        $finding.Actionable | Should -BeFalse
        $finding.Status | Should -Be $Status
    }
    It 'returns when a Warning becomes a Fail' {
        $document.decisions[0].observedStatus = 'Warning'
        Add-AssessmentDecisions -Findings @($finding) -Document $document -AsOf $asOf
        $finding.Decision.state | Should -Be 'EvidenceChanged'
        $finding.Actionable | Should -BeTrue
    }
    It 'does not cover a check that could not be read' {
        $finding.Status = 'Unknown'
        Add-AssessmentDecisions -Findings @($finding) -Document $document -AsOf $asOf
        $finding.Decision.state | Should -Be 'EvidenceChanged'
    }
    It 'loads a valid file and rejects one that runs longer than 12 months' {
        $document.schemaVersion = '1.1'
        $document | ConvertTo-Json -Depth 8 | Set-Content $path
        (Import-AssessmentDecisions -Path $path -SkipTenantCheck).decisions[0].match | Should -Be 'SameResult'
        $document.decisions[0].expiresAt = '2027-02-01T00:00:00Z'
        $document | ConvertTo-Json -Depth 8 | Set-Content $path
        { Import-AssessmentDecisions -Path $path -SkipTenantCheck } | Should -Throw '*12 months*'
    }
    It 'rejects a file without the accepted status, and an attestation by result' {
        $document.schemaVersion = '1.1'
        $document.decisions[0].PSObject.Properties.Remove('observedStatus')
        $document | ConvertTo-Json -Depth 8 | Set-Content $path
        { Import-AssessmentDecisions -Path $path -SkipTenantCheck } | Should -Throw
        $document.decisions[0] | Add-Member -NotePropertyName observedStatus -NotePropertyValue 'Fail'
        $document.decisions[0].type = 'ManualAttestation'
        $document | ConvertTo-Json -Depth 8 | Set-Content $path
        { Import-AssessmentDecisions -Path $path -SkipTenantCheck } | Should -Throw
    }
    It 'reads a version 1.0 file as exact matching' {
        New-DecisionDocument | ConvertTo-Json -Depth 8 | Set-Content $path
        $read = Import-AssessmentDecisions -Path $path -SkipTenantCheck
        $read.schemaVersion | Should -Be '1.1'
        $read.decisions[0].match | Should -Be 'ExactValue'
        $read | ConvertTo-Json -Depth 8 | Set-Content $path
        (Import-AssessmentDecisions -Path $path -SkipTenantCheck).decisions[0].observedValue | Should -Be 'False'
    }
}
Describe 'Decisions follow renamed checks and settings (#1104)' {
    BeforeAll {
        $renames = @(
            @{ from = @{ checkId = 'CA-TEST-001'; setting = 'Protection' }; to = @{ checkId = 'CA-TEST-001'; setting = 'Sign-in protection' } }
            @{ from = @{ checkId = 'CA-TEST-001'; setting = 'Sign-in protection' }; to = @{ checkId = 'CA-TEST-009'; setting = 'Sign-in protection' } }
            @{ from = @{ checkId = 'CA-TEST-002'; setting = 'Policy (*)' }; to = @{ checkId = 'CA-TEST-002'; setting = 'Anti-spam policy (*)' } }
        ) | ForEach-Object { [PSCustomObject]@{ from = [PSCustomObject]$_.from; to = [PSCustomObject]$_.to } }
    }
    It 'follows a chain of renames and stays active' {
        $document = New-DecisionDocument
        Update-DecisionDocument -Document $document -Renames $renames
        $finding = New-Observation; $finding.CheckId = 'CA-TEST-009.1'; $finding.Setting = 'Sign-in protection'
        Add-AssessmentDecisions -Findings @($finding) -Document $document
        $finding.Decision.state | Should -Be 'Active'
    }
    It 'carries over text filled in at run time' {
        (Resolve-DecisionScope -CheckId 'CA-TEST-002' -Setting 'Policy (Strict (EU))' -Renames $renames).Setting | Should -BeExactly 'Anti-spam policy (Strict (EU))'
    }
    It 'leaves other names, and names that differ in case, alone' {
        (Resolve-DecisionScope -CheckId 'CA-TEST-003' -Setting 'Protection' -Renames $renames).Setting | Should -BeExactly 'Protection'
        (Resolve-DecisionScope -CheckId 'CA-TEST-001' -Setting 'protection' -Renames $renames).Setting | Should -BeExactly 'protection'
    }
    It 'keeps a decision already made under the new name' {
        $document = New-DecisionDocument
        $current = (New-DecisionDocument).decisions[0]
        $current.checkId = 'CA-TEST-009'; $current.setting = 'Sign-in protection'; $current.evidence = 'Newer'
        $document.decisions = @($document.decisions[0], $current)
        Update-DecisionDocument -Document $document -Renames $renames
        $document.decisions[0].setting | Should -Be 'Protection'
        $document.decisions[1].evidence | Should -Be 'Newer'
    }
    It 'applies the shipped renames when a file is loaded' {
        $document = New-DecisionDocument
        $document.decisions[0].type = 'ManualAttestation'
        $document.decisions[0].checkId = 'ENTRA-SSPR-001'
        $document.decisions[0].setting = "Ensure 'Self service password reset enabled' is set to 'All'"
        $path = Join-Path $TestDrive 'renamed.json'
        $document | ConvertTo-Json -Depth 8 | Set-Content $path
        (Import-AssessmentDecisions -Path $path -SkipTenantCheck).decisions[0].checkId | Should -Be 'ENTRA-SSPR-003'
    }
}
Describe 'Decisions that expire (#1105)' {
    BeforeEach {
        $finding = New-Observation
        $document = New-DecisionDocument
        $now = [datetimeoffset]'2026-06-01T00:00:00Z'
        function Get-Warned {
            param([int]$Days = 30)
            Add-AssessmentDecisions -Findings @($finding) -Document $document -AsOf $now
            Get-DecisionExpiryWarning -Findings @($finding) -WarningDays $Days -AsOf $now
        }
    }
    It 'warns 10 days ahead, with the check and the date but not the setting name' {
        $document.decisions[0].expiresAt = '2026-06-11T00:00:00Z'
        $text = Get-Warned
        $text | Should -Match '^1 assessor decision expires within 30 days: CA-TEST-001 \(2026-06-11\)\.'
        $text | Should -Not -Match 'Protection'
        $finding.Actionable | Should -BeFalse
    }
    It 'follows the chosen period, and 0 turns it off' {
        $document.decisions[0].expiresAt = '2026-07-11T00:00:00Z'
        Get-Warned | Should -BeNullOrEmpty
        Get-Warned -Days 60 | Should -Match 'within 60 days'
        $document.decisions[0].expiresAt = '2026-06-02T00:00:00Z'
        Get-Warned -Days 0 | Should -BeNullOrEmpty
    }
    It 'says when an expired decision has reopened its finding' {
        $document.decisions[0].expiresAt = '2026-05-01T00:00:00Z'
        Get-Warned | Should -Match '^1 assessor decision has expired and its finding is open again: CA-TEST-001 \(2026-05-01\)'
    }
    It 'stays quiet when the check passes now' -ForEach @('2026-05-01T00:00:00Z', '2026-06-11T00:00:00Z') {
        $finding.Status = 'Pass'
        $document.decisions[0].expiresAt = $_
        Get-Warned | Should -BeNullOrEmpty
    }
    It 'names the five that expire first and counts the rest' {
        $rows = foreach ($i in 7..1) {
            [PSCustomObject]@{ Actionable = $false; Decision = [PSCustomObject]@{ state = 'Active'; checkId = "CA-TEST-00$i"; expiresAt = "2026-06-0${i}T12:00:00Z" } }
        }
        $text = Get-DecisionExpiryWarning -Findings $rows -AsOf $now
        $text | Should -Match '^7 assessor decisions expire .*: CA-TEST-001 .*CA-TEST-005 \(2026-06-05\) and 2 more\.'
    }
}

Describe 'Assessor decisions loaded from an assessment folder' {
    BeforeEach {
        $folder = Join-Path $TestDrive ([guid]::NewGuid())
        $null = New-Item -ItemType Directory -Path $folder
        $document = New-DecisionDocument
        $sidecar = Join-Path $folder '_Assessment-Decisions.json'
        $explicit = Join-Path $TestDrive 'explicit.json'
        $document | ConvertTo-Json -Depth 8 | Set-Content $explicit
    }
    It 'returns nothing when the folder has no decisions' {
        Import-AssessmentFolderDecisions -AssessmentFolder $folder | Should -BeNullOrEmpty
    }
    It 'uses the saved sidecar when the Tenant section did not run' {
        Copy-Item $explicit $sidecar
        (Import-AssessmentFolderDecisions -AssessmentFolder $folder).decisions.Count | Should -Be 1
    }
    It 'still checks an explicit file against the collected tenant' {
        { Import-AssessmentFolderDecisions -AssessmentFolder $folder -Path $explicit } | Should -Throw '*not collected*'
        [PSCustomObject]@{ TenantId = '22222222-2222-2222-2222-222222222222' } | Export-Csv (Join-Path $folder '01-Tenant-Info.csv')
        { Import-AssessmentFolderDecisions -AssessmentFolder $folder -Path $explicit } | Should -Throw '*tenantId*'
        [PSCustomObject]@{ TenantId = $document.tenantId } | Export-Csv (Join-Path $folder '01-Tenant-Info.csv')
        (Import-AssessmentFolderDecisions -AssessmentFolder $folder -Path $explicit).decisions.Count | Should -Be 1
    }
    It 'checks the saved sidecar against tenant info when it exists' {
        Copy-Item $explicit $sidecar
        [PSCustomObject]@{ TenantId = '22222222-2222-2222-2222-222222222222' } | Export-Csv (Join-Path $folder '01-Tenant-Info.csv')
        { Import-AssessmentFolderDecisions -AssessmentFolder $folder } | Should -Throw '*tenantId*'
    }
}
Describe 'Evidence output contracts' {
    It 'validates zero, one and multiple findings without JSON replacement hacks' -ForEach @(0,1,2) {
        $rows = @(for ($n=0; $n -lt $_; $n++) { New-Observation })
        $assignment = Build-ReportDataJson -AllFindings $rows
        $json = $assignment.Substring('window.REPORT_DATA = '.Length).TrimEnd(';')
        Test-Json -Json $json -SchemaFile "$common/../schemas/report-data.schema.json" | Should -BeTrue
        $path = Join-Path $TestDrive "bridge-$_.json"
        $null = Export-AssessmentBridgeJson -AllFindings $rows -TenantId 'fixture' -OutputPath $path
        Test-Json -Json (Get-Content $path -Raw) -SchemaFile "$common/../schemas/assessment-bridge.schema.json" | Should -BeTrue
    }
    It 'safely escapes mixed-case script markup and preserves the original value after parsing' {
        $finding=New-Observation; $finding.CurrentValue='</ScRiPt><script>alert(1)</script>'
        $assignment=Build-ReportDataJson -AllFindings @($finding)
        $assignment | Should -Not -Match '(?i)</script'
        $json=$assignment.Substring('window.REPORT_DATA = '.Length).TrimEnd(';') | ConvertFrom-Json
        $json.findings[0].current | Should -BeExactly $finding.CurrentValue
    }
    It 'redacts decision and structured evidence with sensitive observations' {
        $finding=New-Observation; Add-AssessmentDecisions -Findings @($finding) -Document (New-DecisionDocument)
        $path=Join-Path $TestDrive 'redacted.json'
        $null=Export-AssessmentBridgeJson -AllFindings @($finding) -TenantId 'fixture' -OutputPath $path -SensitiveCheckIds @('CA-*')
        $data=Get-Content $path -Raw | ConvertFrom-Json
        $data.findings[0].currentValue | Should -Be '[REDACTED]'
        $data.findings[0].decision | Should -BeNullOrEmpty
        $data.findings[0].evidence | Should -BeNullOrEmpty
    }
    It 'marks complete collectors with query warnings incomplete' {
        $summary=@([PSCustomObject]@{Collector='Fixture';Status='Complete';Items=1;Error='GraphCollectionIncomplete'})
        (Get-AssessmentCollectionState -Summary $summary -Findings @()).state | Should -Be 'Incomplete'
    }
    It 'keeps a run Complete when checks are only not licensed (#1231)' {
        $summary=@([PSCustomObject]@{Collector='Fixture';Status='Complete';Items=2;Error=''})
        $findings=@([PSCustomObject]@{Status='NotLicensed'},[PSCustomObject]@{Status='Pass'})
        $state=Get-AssessmentCollectionState -Summary $summary -Findings $findings
        $state.state | Should -Be 'Complete'
        $state.unavailableFindings | Should -Be 1
        (Get-AssessmentCollectionState -Summary $summary -Findings @([PSCustomObject]@{Status='Unknown'})).state | Should -Be 'Incomplete'
    }
}
Describe 'Conservative Conditional Access evidence' {
    BeforeEach {
        $policy=@{state='enabled';conditions=@{users=@{includeUsers=@('All')};applications=@{includeApplications=@('All')};clientAppTypes=@('all')};grantControls=@{operator='OR';builtInControls=@('mfa')}}
    }
    It 'recognizes a mandatory MFA grant scoped to all users and applications' {
        (Get-CaCoverageEvidence -Policies @($policy))['MFA for all users'] | Should -BeTrue
    }
    It 'does not mistake compliant-device OR MFA for mandatory MFA' {
        $policy.grantControls.builtInControls=@('mfa','compliantDevice')
        (Get-CaCoverageEvidence -Policies @($policy))['MFA for all users'] | Should -BeFalse
    }
    It 'requires review of exclusions and conditional targeting' {
        $policy.conditions.users.excludeUsers=@('emergency-user')
        (Get-CaCoverageEvidence -Policies @($policy))['MFA for all users'] | Should -BeFalse
    }
    It 'does not count report-only policies' {
        $policy.state='enabledForReportingButNotEnforced'
        (Get-CaCoverageEvidence -Policies @($policy))['MFA for all users'] | Should -BeFalse
    }
}
Describe 'Authoritative Exchange audit source' {
    It 'rejects evidence from a different tenant' {
        Mock Get-ConnectionInformation { [PSCustomObject]@{State='Connected';IsEopSession=$false;ModuleName='ExchangeFixture';TenantID='other-tenant'} }
        { Get-ExoAuditConfig -ExpectedTenantId 'expected-tenant' } | Should -Throw '*assessment tenant*'
    }
    It 'rejects Purview-only sessions even when a command exists' {
        Mock Get-ConnectionInformation { [PSCustomObject]@{State='Connected';IsEopSession=$true;ModuleName='Purview'} }
        { Get-ExoAuditConfig } | Should -Throw '*Exchange Online connection*'
    }
    It 'reads the command from the identified Exchange module' -ForEach @($true,$false) {
        $script:auditValue=$_
        Mock Get-ConnectionInformation { [PSCustomObject]@{State='Connected';IsEopSession=$false;ModuleName='ExchangeFixture';ModulePrefix='Exo';ConnectionUri='https://outlook.office365.com'} }
        Mock Get-Command { { param($ErrorAction) [PSCustomObject]@{UnifiedAuditLogIngestionEnabled=$script:auditValue} } } -ParameterFilter { $Name -eq 'Get-ExoAdminAuditLogConfig' -and $Module -eq 'ExchangeFixture' }
        (Get-ExoAuditConfig).Enabled | Should -Be $_
        Should -Invoke Get-Command -Times 1 -Exactly -ParameterFilter { $Module -eq 'ExchangeFixture' }
    }
}
