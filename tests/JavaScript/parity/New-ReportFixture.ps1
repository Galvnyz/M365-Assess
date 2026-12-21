# Build synthetic reports with the production PowerShell functions and vendored UI.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$OutputDirectory, [switch]$Candidate)

$ErrorActionPreference = 'Stop'
$common = Join-Path $PSScriptRoot '../../../src/M365-Assess/Common'
foreach ($file in 'Get-RemediationLane', 'Build-ReportData', 'Get-ReportTemplate', 'AssessmentDecisions', 'Export-AssessmentBridgeJson') {
    . (Join-Path $common "$file.ps1")
}
# Never regenerate the reviewed baseline as a side effect of running a test.
$folder = (New-Item -ItemType Directory -Path $OutputDirectory).FullName
$tenantId = '11111111-1111-1111-1111-111111111111'
$at = '2026-01-15T12:00:00Z'

function New-CheckRow {
    param([string]$Id, [string]$Setting, [string]$Status, [string]$Value)
    [pscustomobject][ordered]@{
        CheckId = $Id
        Setting = $Setting
        Status = $Status
        CurrentValue = $Value
        RecommendedValue = 'Enabled'
        Category = 'Access'
        Remediation = 'Verify the setting.'
        Section = if ($Id -like 'IOC-*') { 'Compromise' } else { 'Identity' }
        RiskSeverity = if ($Status -eq 'Fail') { 'critical' } else { 'medium' }
        Evidence = ''
        ObservedValue = ''
        ExpectedValue = ''
        EvidenceSource = ''
        CollectionMethod = ''
        EvidenceTimestamp = ''
        PermissionRequired = ''
        Confidence = ''
        Limitations = ''
    }
}

$shared = 'Policy.ReadWrite.ConditionalAccess', 'Policy.ReadWrite.AuthenticationMethod', 'Domain.ReadWrite.All', 'Application.ReadWrite.All'
$writerOnly = 'User.ReadWrite.All', 'Organization.ReadWrite.All', 'RoleManagement.ReadWrite.Directory', 'DeviceManagementConfiguration.ReadWrite.All'
$grants = @(
    foreach ($right in ($shared + $writerOnly)) { "Fixture writer: $right" }
    foreach ($right in $shared) { "Fixture helper: $right" }
)
# F1 arithmetic fixture plus two out-of-band hunt results.
$source = @(
    New-CheckRow 'ENTRA-ADMIN-004.1' 'Admin MFA Method Strength' 'Fail' '3 admin(s) without MFA: Account A, Account B, Account C'
    New-CheckRow 'ENTRA-ENTAPP-010.1' 'Internal app grants' 'Warning' "12 finding(s): $($grants -join '; ')"
    New-CheckRow 'CA-FIXTURE-001.1' 'Review access' 'Review' 'Needs verification'
    New-CheckRow 'CA-FIXTURE-002.1' 'Policy A' 'Pass' 'Enabled'
    New-CheckRow 'CA-FIXTURE-002.2' 'Policy B' 'Pass' 'Enabled'
    New-CheckRow 'EXO-FIXTURE-003.1' 'Inventory' 'Info' '0012'
    New-CheckRow 'EXO-FIXTURE-004.1' 'Skipped check' 'Skipped' ''
    New-CheckRow 'EXO-FIXTURE-005.1' 'Unavailable check' 'Unknown' 'Unavailable'
    New-CheckRow 'EXO-FIXTURE-006.1' 'Out of scope' 'NotApplicable' ''
    New-CheckRow 'EXO-FIXTURE-007.1' 'License needed' 'NotLicensed' ''
    New-CheckRow 'IOC-FIXTURE-001.1' 'Sampled activity' 'Fail' '2 events'
    New-CheckRow 'IOC-FIXTURE-002.1' 'Other activity' 'Pass' 'No events'
)
$source[0].RecommendedValue = 'Phishing-resistant MFA'
$source[1].RecommendedValue = 'Review each grant'
$source[2].ObservedValue = '0'
$source[2].ExpectedValue = '1'
$source[2].EvidenceSource = '/fixture/policies'
$source[2].CollectionMethod = 'Manual review'
$source[2].EvidenceTimestamp = $at
$source[2].PermissionRequired = 'Policy.Read.All'
$source[2].Confidence = '0'
$source[2].Limitations = "Sample only, `"quoted`"`nsecond line — café"
$source[2].Evidence = '{"observations":[{"enabled":false,"count":0,"note":"<example>"}]}'
$source[10].Evidence = '{"total":2,"events":[{"Actor":"sample@example.test","Detail":"Sample event"}]}'
$csv = Join-Path $folder 'checks.csv'
$source | Export-Csv -LiteralPath $csv -Encoding utf8
$checks = @(Import-Csv -LiteralPath $csv)
$mapping = [pscustomobject][ordered]@{
    'cis-m365-v6' = [pscustomobject]@{ controlId = '1.2.3'; profiles = @('E3', 'E5') }
    'nist-800-53' = [pscustomobject]@{ controlId = 'AC-2'; profiles = @('Moderate') }
}
$checks[0] | Add-Member -NotePropertyName Frameworks -NotePropertyValue $mapping
$registry = @{
    'ENTRA-ADMIN-004' = @{ effort = 'small'; collector = 'CriticalExposure'; frameworks = $mapping }
    'CA-FIXTURE-001' = @{
        effort = 'large'
        references = @([pscustomobject]@{ title = 'Fixture guidance'; url = 'https://example.test/policies' })
        impact = 'Limited assurance'
        rationale = 'Review the supporting record.'
    }
}
$summary = @(
    [pscustomobject]@{ Section = 'Identity'; Collector = 'Policy checks'; Status = 'Partial'; Items = 10; Error = 'One source unavailable' }
    [pscustomobject]@{ Section = 'Compromise'; Collector = 'Activity'; Status = 'Complete'; Items = 2; Error = '' }
)
$decisions = [ordered]@{
    schemaVersion = '1.0'
    tenantId = $tenantId
    decisions = @(
        foreach ($row in $checks[0, 2]) {
            [pscustomobject][ordered]@{
                checkId = $row.CheckId -replace '\.\d+$', ''
                setting = $row.Setting
                type = if ($row.Status -eq 'Review') { 'ManualAttestation' } else { 'AcceptedRisk' }
                observedValue = $row.CurrentValue
                justification = 'Fixture only'
                approvedBy = 'Reviewer'
                evidence = 'Ticket 42'
                approvedAt = '2026-01-01T00:00:00Z'
                expiresAt = '2099-01-01T00:00:00Z'
            }
        }
    )
}
$sections = @{
    tenant = @([pscustomobject]@{ TenantId = $tenantId; OrgDisplayName = 'Parity fixture'; DefaultDomain = 'example.test' })
    users = @([pscustomobject]@{ TotalUsers = 7; Licensed = 6; GuestUsers = 1 })
    mfa = @(
        foreach ($strength in 'None', 'None', 'None', 'Standard', 'Phishing-Resistant') {
            [pscustomobject]@{
                IsAdmin = 'True'
                MfaStrength = $strength
                IsMfaRegistered = $strength -ne 'None'
                IsMfaCapable = $strength -ne 'None'
                IsSsprRegistered = $true
                IsSsprCapable = $true
                IsPasswordlessCapable = $strength -eq 'Phishing-Resistant'
            }
        }
    )
    score = @([pscustomobject]@{ Percentage = '60'; CurrentScore = '6'; MaxScore = '10'; AverageComparativeScore = '45' })
    licenses = @([pscustomobject]@{ License = 'Fixture Plan'; Assigned = 6; Total = 8 })
    dns = @([pscustomobject]@{ Domain = 'example.test'; SPF = 'Pass'; DMARCPolicy = 'reject'; DKIM = 'Enabled' })
    ca = @([pscustomobject]@{ DisplayName = 'Policy A'; State = 'enabled' })
    'admin-roles' = @([pscustomobject]@{ RoleName = 'Global Administrator'; MemberDisplayName = 'Account A' })
    'mailbox-summary' = @([pscustomobject]@{ Metric = 'TotalMailboxes'; Count = 7 })
    mailflow = @([pscustomobject]@{ ItemType = 'TransportRule'; Status = 'Enabled' })
    'device-summary' = @([pscustomobject]@{ ComplianceState = 'compliant' })
    'trend-snapshots' = @(
        foreach ($day in '13', '14') {
            [pscustomobject]@{
                Label = "fixture-$day"; SavedAt = "2026-01-${day}T00:00:00Z"; Version = '1.0'
                Pass = 2; Warn = 1; Fail = 1; Review = 1; Info = 1; Skipped = 1; Total = 7
            }
        }
    )
}
$defs = @(
    @{ frameworkId = 'cis-m365-v6'; label = 'CIS fixture'; groupBy = 'section-prefix'; groups = @{ '1' = 'Identity' } }
    @{ frameworkId = 'nist-800-53'; label = 'NIST fixture'; groupBy = 'family-letter-prefix' }
)
$sharedParams = @{
    AllFindings = $checks
    RegistryData = $registry
    AssessedAt = $at
    Collection = Get-AssessmentCollectionState -Summary $summary -Findings $checks
}
function Write-FixtureReport {
    param([string]$Name, [hashtable]$Options)
    $assignment = Build-ReportDataJson @Options
    $template = if ($Candidate) { @{ Candidate = $true } } else { @{} }
    Get-ReportTemplate @template -ReportDataJson $assignment -ReportTitle 'Parity fixture' |
        Set-Content -LiteralPath (Join-Path $folder "$Name.html") -Encoding utf8
}
$displayParams = @{
    SectionData = $sections
    IncludeReportExtras = $Candidate
    FrameworkDefs = $defs
    PermissionDeficits = @{
        authMode = 'Delegated'
        missing = @('Policy.Read.All')
        sections = @{ Identity = @{ ok = $false; missing = @('Policy.Read.All') } }
    }
    XlsxFileName = 'fixture.xlsx'
    HeadlineFrameworks = @('cis-m365-v6')
}
Add-AssessmentDecisions -Findings $checks -Document $null -AsOf $at
# The keyboard and accessibility journey exercises a real two-snapshot Changes page.
Write-FixtureReport -Name 'unreviewed' -Options ($sharedParams + $displayParams + @{ IncludeTrend = $Candidate })
Add-AssessmentDecisions -Findings $checks -Document $decisions -AsOf $at
$sharedParams.AssessmentDecisions = $decisions
Write-FixtureReport -Name 'report' -Options ($sharedParams + $displayParams)
$null = Export-AssessmentBridgeJson @sharedParams -TenantId $tenantId -OutputPath (Join-Path $folder 'bridge.json')
Write-FixtureReport -Name 'empty' -Options @{ AllFindings = @(); AssessedAt = $at }
Write-FixtureReport -Name 'repeated' -Options @{
    AllFindings = @(
        New-CheckRow 'CA-SAME-001.1' 'Same policy' 'Pass' 'First'
        New-CheckRow 'CA-SAME-001.1' 'Same policy' 'Warning' 'Second'
    )
    SectionData = $sections
    IncludeTrend = $true
    AssessedAt = $at
}
