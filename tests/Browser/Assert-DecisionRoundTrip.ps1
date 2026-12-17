# A06. Browser-generated synthetic sidecar only. The real standalone exporter
# validates the tenant and evaluates both decision types in each companion.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$CaseDirectory)
$ErrorActionPreference = 'Stop'
$common = Join-Path $PSScriptRoot '../../src/M365-Assess/Common'
$sidecar = Join-Path $CaseDirectory '_Assessment-Decisions.json'
$tenant = '11111111-1111-1111-1111-111111111111'
$folder = (New-Item -ItemType Directory -Path (Join-Path $CaseDirectory 'regenerated')).FullName
[pscustomobject]@{TenantId=$tenant; OrgDisplayName='Parity fixture'; DefaultDomain='example.test'} |
    Export-Csv -LiteralPath (Join-Path $folder '01-Tenant-Info.csv')
$checks = @(Import-Csv -LiteralPath (Join-Path $CaseDirectory 'checks.csv') |
    Where-Object { $_.CheckId -in 'ENTRA-ADMIN-004.1','CA-FIXTURE-001.1' })
if ($checks.Count -ne 2) { throw 'Decision replay needs the original failure and manual review.' }
$checks | Export-Csv -LiteralPath (Join-Path $folder '07b-Entra-Security-Config.csv')
@(
    [pscustomobject]@{Section='Tenant'; Collector='Tenant'; FileName='01-Tenant-Info.csv'; Status='Complete'; Items=1}
    [pscustomobject]@{Section='Identity'; Collector='Controls'; FileName='07b-Entra-Security-Config.csv'; Status='Complete'; Items=2}
) | Export-Csv -LiteralPath (Join-Path $folder '_Assessment-Summary.csv')
$htmlPath = Join-Path $folder 'regenerated.html'
$null = & (Join-Path $common 'Export-AssessmentReport.ps1') -AssessmentFolder $folder -CandidateReport -OutputPath $htmlPath -AssessmentDecisionsPath $sidecar
$html = Get-Content -LiteralPath $htmlPath -Raw
$data = [regex]::Match($html,'(?s)<script>\s*window\.REPORT_DATA\s*=\s*(\{.*?\});\s*</script>').Groups[1].Value | ConvertFrom-Json
$bridge = Get-Content -LiteralPath (Join-Path $folder '_Assessment.json') -Raw | ConvertFrom-Json
$excel = Get-Module -ListAvailable ImportExcel
if ($excel) {
    $workbook = Join-Path $folder '_Compliance-Matrix_tenant.xlsx'
    $records = @(Import-Excel -Path $workbook -WorksheetName 'Assessor Decisions')
    if ($records.Count -ne 2) { throw 'Missing decision in workbook.' }
} else { Write-Warning 'A06 workbook comparison skipped because ImportExcel is unavailable.' }
foreach ($check in $checks) {
    $expected = if ($check.Status -eq 'Fail') { 'AcceptedRisk' } else { 'ManualAttestation' }
    foreach ($report in @($data,$bridge)) {
        $matched = @($report.findings | Where-Object { $_.checkId -ceq $check.CheckId })
        if ($matched.Count -ne 1 -or $matched[0].status -cne $check.Status -or $matched[0].actionable -ne $false -or
            $matched[0].decision.type -cne $expected -or $matched[0].decision.state -cne 'Active' -or
            $matched[0].decision.observedValue -cne $check.CurrentValue) {
            throw "A06 regenerated decision mismatch for $($check.CheckId)"
        }
    }
    if ($excel) {
        $record = @($records | Where-Object { $_.setting -ceq $check.Setting })
        if ($record.Count -ne 1 -or $record[0].type -cne $expected -or $record[0].EvaluationState -cne 'Active') {
            throw "A06 workbook decision mismatch for $($check.CheckId)"
        }
    }
}

# Keep the browser download intact for positive regeneration and both negative
# checks. Exercise exact matching against the same PowerShell evaluation code.
. (Join-Path $common 'AssessmentDecisions.ps1')
$document = Import-AssessmentDecisions -Path $sidecar -TenantId $tenant
$risk = $checks | Where-Object { $_.Status -eq 'Fail' }
$risk.CurrentValue += ' changed'
Add-AssessmentDecisions -Findings $checks -Document $document
if ($risk.Decision.state -ne 'EvidenceChanged' -or -not $risk.Actionable -or $risk.Status -ne 'Fail') {
    throw 'A06 stale risk acceptance still suppressed changed evidence.'
}
try {
    $null = Import-AssessmentDecisions -Path $sidecar -TenantId '22222222-2222-2222-2222-222222222222'
    throw 'A06 accepted an unrelated tenant.'
} catch {
    if ($_.Exception.Message -notmatch 'tenantId must match') { throw }
}
$duplicate = Get-Content -LiteralPath $sidecar -Raw | ConvertFrom-Json -DateKind String
$duplicate.decisions += $duplicate.decisions[0]
$duplicatePath = Join-Path $folder 'duplicate.json'
$duplicate | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $duplicatePath
try {
    $null = Import-AssessmentDecisions -Path $duplicatePath -TenantId $tenant
    throw 'A06 accepted a duplicate scope.'
} catch {
    if ($_.Exception.Message -notmatch 'Duplicate assessor decision scope') { throw }
}
