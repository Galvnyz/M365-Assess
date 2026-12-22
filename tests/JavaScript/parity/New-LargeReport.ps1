# Build the report of a large synthetic tenant with the production report exporter.
# Every check a collector can emit appears, the ones that report per policy five times,
# and each open finding lists 100 accounts. The Lightweight report leaves out source
# rows, which grow with the tenant by design, so its size shows what the report adds.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$OutputDirectory)

$ErrorActionPreference = 'Stop'
$root = Join-Path $PSScriptRoot '../../..'
$folder = (New-Item -ItemType Directory -Path $OutputDirectory).FullName
$tenantId = '11111111-1111-1111-1111-111111111111'
$settings = (Get-Content -LiteralPath (Join-Path $root 'tests/Fixtures/emitted-settings.json') -Raw | ConvertFrom-Json -AsHashtable).settings
$statuses = 'Pass', 'Fail', 'Warning', 'Pass', 'Review', 'Pass'
$accounts = (1..100 | ForEach-Object { "synthetic.account$_@example.test" }) -join ', '
$evidence = ConvertTo-Json -Compress -Depth 4 @{ observations = @(1..10 | ForEach-Object { @{ id = [guid]::Empty; name = "Synthetic object $_"; enabled = $true } }) }

$rows = foreach ($checkId in ($settings.Keys | Sort-Object)) {
    $number = 0
    foreach ($setting in $settings[$checkId]) {
        $copies = if ($setting.Contains('*')) { 5 } else { 1 }
        foreach ($copy in 1..$copies) {
            $number++
            $status = $statuses[($checkId.Length + $number) % $statuses.Count]
            $open = $status -in 'Fail', 'Warning', 'Review'
            [PSCustomObject]@{
                Category = 'Synthetic'; Setting = $setting.Replace('*', "Policy $copy"); CheckId = "$checkId.$number"; Status = $status
                CurrentValue = if ($open) { "100 accounts: $accounts" } else { 'Enabled' }
                RecommendedValue = 'Enabled for every account'
                Remediation = 'Open the admin center, review the accounts listed here and change the setting for each one. ' * 3
                Evidence = if ($open) { $evidence } else { '' }
                ObservedValue = ''; ExpectedValue = ''; EvidenceSource = 'Synthetic'; CollectionMethod = 'Direct'
                EvidenceTimestamp = '2026-01-15T12:00:00Z'; PermissionRequired = 'Policy.Read.All'; Confidence = '1'; Limitations = ''
            }
        }
    }
}
$sources = [ordered]@{
    '01-Tenant-Info.csv' = @([PSCustomObject]@{ OrgDisplayName = 'Example tenant'; TenantId = $tenantId; DefaultDomain = 'example.test' })
    '07b-Entra-Security-Config.csv' = @($rows)
}
$sources.GetEnumerator() | ForEach-Object {
    $_.Value | Export-Csv -LiteralPath (Join-Path $folder $_.Key) -NoTypeInformation -Encoding utf8
    [PSCustomObject]@{ Section = 'Identity'; Collector = $_.Key; FileName = $_.Key; Status = 'Complete'; Items = $_.Value.Count; Error = '' }
} | Export-Csv -LiteralPath (Join-Path $folder '_Assessment-Summary.csv') -NoTypeInformation
$null = & (Join-Path $root 'src/M365-Assess/Common/Export-AssessmentReport.ps1') -AssessmentFolder $folder -TenantId $tenantId `
    -ReportMode Lightweight -OutputPath (Join-Path $folder 'large.html') 3>$null
