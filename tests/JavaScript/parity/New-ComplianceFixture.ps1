# F7. Exercise every installed definition through the production report builder.
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$module = Join-Path $PSScriptRoot '../../../src/M365-Assess'
. (Join-Path $module 'Common/Import-FrameworkDefinitions.ps1')
. (Join-Path $module 'Common/Import-CmmcHandoff.ps1')
. (Join-Path $module 'Common/Build-ReportData.ps1')
$defs = Import-FrameworkDefinitions -FrameworksPath (Join-Path $module 'controls/frameworks')
$defs += @{
    frameworkId = 'example'; label = 'Example standard'; description = 'Synthetic scope'
    homepageUrl = 'https://example.test/standard'; groupBy = 'section-prefix'; groups = @{'1' = 'Identity'}
}
$handoff = Import-CmmcHandoff -ControlsPath (Join-Path $module 'controls')

function New-MappedCheck {
    param([string]$Status, [hashtable]$Mappings)
    [pscustomobject]@{
        CheckId = 'CA-FIXTURE-001.1'
        Setting = 'Repeated setting'
        Category = 'Identity'
        Status = $Status
        Section = 'Entra'
        RiskSeverity = 'medium'
        CurrentValue = $Status
        RecommendedValue = 'Enabled'
        Remediation = 'Review the evidence.'
        Frameworks = $Mappings
    }
}
$primary = @{
    'cis-m365-v7' = @{ controlId = '5.1.1; 5.1.2, 6.2; 5.1.1'; profiles = @('E3-L1','E5-L1','E5-L2') }
    'cmmc' = @{ controlId = 'AC.L1-1; AC.L2-2'; profiles = @('L1','L2') }
    'nist-800-53' = @{ controlId = 'AU-1'; profiles = @('Low','Moderate') }
    'fedramp' = @{ controlId = 'AU-1'; profiles = @('Mod','High') }
    'stig' = @{ controlId = 'V-270233; V-270208; V-999999' }
    'mitre-attack' = @{ controlId = 'T1001.001; T1001.002; T1003' }
    'example' = @{ controlId = (1..55 | ForEach-Object { "$_.1" }) -join '; ' }
    'unlisted' = @{ controlId = 'X-1' }
}
foreach ($def in $defs) {
    $id = $def.frameworkId
    if (-not $primary.ContainsKey($id)) { $primary[$id] = @{ controlId = '1.1' } }
}
$checks = @(
    New-MappedCheck -Status Pass -Mappings $primary
    New-MappedCheck -Status Fail -Mappings @{
        'cis-m365-v7' = @{ controlId = '5.1.1'; profiles = @('E5-L2') }
        'nist-800-53' = @{ controlId = 'IA-1'; profiles = @('High','Privacy') }
        'fedramp' = @{ controlId = 'AC-2'; profiles = @('LI-SaaS','Low') }
        'cmmc' = @{ controlId = 'AC.L3-3'; profiles = @('L3') }
        'mitre-attack' = @{ controlId = (1001..1012 | ForEach-Object { "T$_.001" }) -join ';' }
    }
    New-MappedCheck -Status Review -Mappings @{
        'cis-m365-v7' = @{ profiles = @('E3-L2') }
        'cmmc' = @{ controlId = 'AC.L2-4'; profiles = @('L2') }
    }
    New-MappedCheck -Status Warning -Mappings @{
        'cis-m365-v7' = @{ controlId = '7.1'; profiles = @('E5-L1') }
    }
)
$scriptText = Build-ReportDataJson -AllFindings $checks -FrameworkDefs $defs -SectionData @{} -CmmcHandoff $handoff -XlsxFileName 'Example Report.xlsx' -HeadlineFrameworks @('cis-m365-v7')
$scriptText.Substring('window.REPORT_DATA = '.Length).TrimEnd(';')
