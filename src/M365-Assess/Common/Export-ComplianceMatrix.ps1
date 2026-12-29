<#
.SYNOPSIS
    Exports compliance overview data as a formatted XLSX workbook.
.DESCRIPTION
    Reads security config CSVs from an assessment folder, looks up each CheckId
    in the control registry, and generates an XLSX file with these sheets:
      Sheet 1 - Compliance Matrix (one row per check; framework columns + SCF impact/domain)
      Sheet 2 - Summary (pass/fail counts and coverage per framework)
      Sheet 3 - Grouped by Profile (CIS M365 profile-level breakdown)
      Sheet 4 - Verification (one row per SCF assessment objective -- audit guidance)
      Sheet 5 - Remediation Roadmap (Now/Next/Later view; only when findings need fixing)
      Sheet 6 - Drift (only when -CompareBaseline was passed)
      Sheet 7 - Evidence Details (D1 #785; one row per finding with structured evidence)
      Device Baselines and Baseline Detail (only when the CIS device benchmarks
      were scored; one row per benchmark profile, and one per recommendation)
      Value Opportunity (only when that section ran; one row per licensed feature)
    Framework columns are auto-discovered from JSON definitions in controls/frameworks/.
    SCF impact and verification data require CheckID v2.0.0 registry entries.
    Requires the ImportExcel module. If not available, logs a warning and returns.
.PARAMETER AssessmentFolder
    Path to the assessment output folder containing collector CSVs and the summary file.
.PARAMETER AssessmentDecisionsPath
    Validated, tenant-scoped JSON sidecar containing accepted risks and manual
    attestations. Raw observations remain unchanged. Export decisions from the
    HTML assessor panel, then pass the file on subsequent runs or regeneration.
.PARAMETER ApplicableFramework
    Framework id(s) that apply to this organization. In the Remediation Roadmap,
    checks that map only to other frameworks come last, as 'Other frameworks'.
.PARAMETER TenantName
    Optional tenant name used in the output filename. If omitted, derived from the
    summary CSV filename.
.EXAMPLE
    .\Common\Export-ComplianceMatrix.ps1 -AssessmentFolder .\M365-Assessment\Assessment_20260311_033912_contoso
.NOTES
    Requires: ImportExcel module (Install-Module ImportExcel -Scope CurrentUser)
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$AssessmentFolder,

    [Parameter()]
    [string]$TenantName,

    [Parameter()]
    [hashtable]$CustomBranding,

    [Parameter()]
    [AllowEmptyCollection()]
    [PSCustomObject[]]$DriftReport = @(),
    [string]$AssessmentDecisionsPath,

    [Parameter()]
    [AllowEmptyCollection()]
    [string[]]$ApplicableFramework = @(),

    # The caller reports the final location itself (the Full report builds the
    # workbook in a temporary staging folder and copies it to the run folder).
    [Parameter()]
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'

# ------------------------------------------------------------------
# Check for ImportExcel module
# ------------------------------------------------------------------
if (-not (Get-Module -ListAvailable -Name ImportExcel)) {
    Write-Warning "ImportExcel module not available — skipping XLSX compliance matrix export. Install with: Install-Module ImportExcel -Scope CurrentUser"
    return
}
Import-Module ImportExcel -ErrorAction Stop

# ------------------------------------------------------------------
# Validate input
# ------------------------------------------------------------------
if (-not (Test-Path -Path $AssessmentFolder -PathType Container)) {
    Write-Error "Assessment folder not found: $AssessmentFolder"
    return
}

# ------------------------------------------------------------------
# Load control registry + framework definitions
# ------------------------------------------------------------------
$projectRoot = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
. (Join-Path -Path $PSScriptRoot -ChildPath 'ConvertTo-SafeCellValue.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath 'Import-ControlRegistry.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath 'Get-RemediationLane.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath 'Get-RemediationOrder.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath 'Resolve-FrameworkScope.ps1')
$controlsPath = Join-Path -Path $projectRoot -ChildPath 'controls'
$controlRegistry = Import-ControlRegistry -ControlsPath $controlsPath

$riskSeverityPath = Join-Path -Path $controlsPath -ChildPath 'risk-severity.json'
$riskSeverity = @{}
if (Test-Path -Path $riskSeverityPath) {
    $riskJson = Get-Content -Path $riskSeverityPath -Raw | ConvertFrom-Json -AsHashtable
    if ($riskJson.ContainsKey('checks')) {
        $riskSeverity = $riskJson['checks']
    }
}

if ($controlRegistry.Count -eq 0) {
    Write-Warning "Control registry is empty — cannot generate compliance matrix."
    return
}

. (Join-Path -Path $PSScriptRoot -ChildPath 'Import-FrameworkDefinitions.ps1')
$allFrameworks = Import-FrameworkDefinitions -FrameworksPath (Join-Path -Path $projectRoot -ChildPath 'controls/frameworks')

# ------------------------------------------------------------------
# Derive tenant name if not provided
# ------------------------------------------------------------------
if (-not $TenantName) {
    $summaryFile = Get-ChildItem -Path $AssessmentFolder -Filter '_Assessment-Summary*.csv' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($summaryFile -and $summaryFile.Name -match '_Assessment-Summary_(.+)\.csv$') {
        $TenantName = $Matches[1]
    } else {
        $TenantName = 'tenant'
    }
}

# ------------------------------------------------------------------
# Load assessment summary to identify collector CSVs
# ------------------------------------------------------------------
$summaryFile = Get-ChildItem -Path $AssessmentFolder -Filter '_Assessment-Summary*.csv' -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $summaryFile) {
    Write-Error "Assessment summary CSV not found in: $AssessmentFolder"
    return
}
$summary = Import-Csv -Path $summaryFile.FullName
. (Join-Path -Path $PSScriptRoot -ChildPath 'AssessmentDecisions.ps1')
$assessmentDecisions = Import-AssessmentFolderDecisions -AssessmentFolder $AssessmentFolder -Path $AssessmentDecisionsPath

# ------------------------------------------------------------------
# Scan CSVs and build findings with dynamic framework columns
# ------------------------------------------------------------------
$findings = [System.Collections.Generic.List[PSCustomObject]]::new()
$observed = [System.Collections.Generic.List[object]]::new()
# D1 #785 -- parallel collection of structured evidence per finding. Populated only
# for rows where at least one evidence field is non-empty; surfaced on Sheet 5.
$evidenceRows = [System.Collections.Generic.List[PSCustomObject]]::new()
$evidenceFieldNames = @('ObservedValue','ExpectedValue','EvidenceSource','EvidenceTimestamp','CollectionMethod','PermissionRequired','Confidence','Limitations')
# Opt-in Compromise section results (IOC-*), reported on their own sheet.
$indicatorRows = [System.Collections.Generic.List[PSCustomObject]]::new()
# One row per recommendation of a CIS device benchmark (#1155), reported on two sheets.
$baselineRows = @()

foreach ($c in $summary) {
    # Failed and Skipped collectors can carry not-evaluated rows for the
    # checks they own (#1049); a collector with no rows has nothing to read.
    if ($c.Status -notin @('Complete', 'Partial', 'Failed', 'Skipped') -or [int]$c.Items -eq 0) { continue }
    $csvFile = Join-Path -Path $AssessmentFolder -ChildPath $c.FileName
    if (-not (Test-Path -Path $csvFile)) { continue }

    $data = Import-Csv -Path $csvFile
    if (-not $data -or @($data).Count -eq 0) { continue }

    $columns = @($data[0].PSObject.Properties.Name)
    if ($columns -contains 'BaselineCheckId') { $baselineRows = @($data) }
    if ($columns -notcontains 'CheckId') { continue }

    foreach ($row in $data) {
        if (-not $row.CheckId -or $row.CheckId -eq '') { continue }

        $observed.Add(($row | Select-Object CheckId, Setting, Status))

        # Compromise indicators are hunt results, not posture checks. Keep them
        # out of the matrix and every pass rate; they get their own sheet.
        if ($row.CheckId -like 'IOC-*') {
            $eventJson = if ($columns -contains 'Evidence') { "$($row.Evidence)" } else { '' }
            if ($eventJson.Length -gt 30000) { $eventJson = $eventJson.Substring(0, 30000) + ' ...[truncated; see the collector CSV]' }
            $indicatorRows.Add([PSCustomObject][ordered]@{
                CheckId           = $row.CheckId
                Indicator         = $row.Setting
                Category          = $row.Category
                Status            = Get-ResultStatusLabel -Row $row
                Result            = $row.CurrentValue
                Limitations       = if ($columns -contains 'Limitations')       { $row.Limitations }       else { '' }
                EvidenceSource    = if ($columns -contains 'EvidenceSource')    { $row.EvidenceSource }    else { '' }
                EvidenceTimestamp = if ($columns -contains 'EvidenceTimestamp') { $row.EvidenceTimestamp } else { '' }
                Remediation       = $row.Remediation
                Events            = $eventJson
            })
            continue
        }

        # D1 #785 -- collect rows with structured evidence for the dedicated sheet
        $hasEvidence = $false
        foreach ($f in $evidenceFieldNames) {
            if ($columns -contains $f -and -not [string]::IsNullOrWhiteSpace($row.$f)) {
                $hasEvidence = $true
                break
            }
        }
        if ($hasEvidence) {
            $evidenceRows.Add([PSCustomObject][ordered]@{
                CheckId            = $row.CheckId
                Setting            = $row.Setting
                Status             = Get-ResultStatusLabel -Row $row
                ObservedValue      = if ($columns -contains 'ObservedValue')      { $row.ObservedValue }      else { '' }
                ExpectedValue      = if ($columns -contains 'ExpectedValue')      { $row.ExpectedValue }      else { '' }
                EvidenceSource     = if ($columns -contains 'EvidenceSource')     { $row.EvidenceSource }     else { '' }
                EvidenceTimestamp  = if ($columns -contains 'EvidenceTimestamp')  { $row.EvidenceTimestamp }  else { '' }
                CollectionMethod   = if ($columns -contains 'CollectionMethod')   { $row.CollectionMethod }   else { '' }
                PermissionRequired = if ($columns -contains 'PermissionRequired') { $row.PermissionRequired } else { '' }
                Confidence         = if ($columns -contains 'Confidence')         { $row.Confidence }         else { '' }
                Limitations        = if ($columns -contains 'Limitations')        { $row.Limitations }        else { '' }
            })
        }

        $baseCheckId = $row.CheckId -replace '\.\d+$', ''
        $entry = if ($controlRegistry.ContainsKey($baseCheckId)) { $controlRegistry[$baseCheckId] } else { $null }
        $fw = if ($entry) { $entry.frameworks } else { @{} }

        # Issue #715: precompute Horizon (Now/Next/Later) so the XLSX agrees
        # with the HTML report's Remediation Roadmap. Pass-status rows get an
        # empty Horizon — the lane is a remediation concept, not a finding one.
        $sevForLane = if ($riskSeverity.ContainsKey($baseCheckId)) { $riskSeverity[$baseCheckId] } else { 'medium' }
        $effortForLane = if ($entry -and $entry.effort) { $entry.effort } else { 'medium' }
        $horizon = Get-RemediationLane -Status $row.Status -Severity $sevForLane -Effort $effortForLane

        # Fixed columns
        $finding = [ordered]@{
            CheckId         = $row.CheckId
            Setting         = $row.Setting
            Category        = $row.Category
            Status          = Get-ResultStatusLabel -Row $row
            CurrentValue    = $row.CurrentValue
            Horizon         = $horizon
            RiskSeverity    = if ($riskSeverity.ContainsKey($baseCheckId)) { $riskSeverity[$baseCheckId] } else { '' }
            ImpactSeverity  = if ($entry -and $entry.impactRating) { $entry.impactRating.severity }  else { '' }
            ImpactRationale = if ($entry -and $entry.impactRating) { $entry.impactRating.rationale } else { '' }
            SCFDomain       = if ($entry -and $entry.scf)          { $entry.scf.domain }             else { '' }
            CSFFunction     = if ($entry -and $entry.scf)          { $entry.scf.csfFunction }        else { '' }
            SCFWeight       = if ($entry -and $entry.scf)          { $entry.scf.relativeWeighting }  else { '' }
            Effort          = $effortForLane
            Source          = $c.Collector
            Remediation     = $row.Remediation
        }

        # Dynamic framework columns (one per framework, sorted by displayOrder)
        foreach ($fwDef in $allFrameworks) {
            $fwData = $fw.($fwDef.frameworkId)
            if ($fwData -and $fwData.controlId) {
                $cellValue = $fwData.controlId
                # Profile-based frameworks: append inline profile tags
                if ($fwData.profiles -and @($fwData.profiles).Count -gt 0) {
                    $tags = @($fwData.profiles | ForEach-Object { "[$_]" }) -join ''
                    $cellValue = "$cellValue $tags"
                }
                $finding[$fwDef.label] = $cellValue
            }
            else {
                $finding[$fwDef.label] = ''
            }
        }

        $findings.Add([PSCustomObject]$finding)
    }
}

function Export-AssessorDecisionSheet {
    <# .SYNOPSIS
        Retains all assessor records, including currently unmatched decisions.
    #>
    param([string]$Path)
    if (-not $assessmentDecisions.decisions) { return }
    $rows = foreach ($decision in $assessmentDecisions.decisions) {
        $matched = @($findings | Where-Object { ($_.CheckId -replace '\.\d+$', '') -eq $decision.checkId -and $_.Setting -ceq $decision.setting })
        $state = if ($matched.Count -eq 1) { $matched[0].Decision_state } elseif ($matched.Count -gt 1) { 'Ambiguous' } else { 'Unmatched' }
        # Named columns: the sheet takes its headers from the first row, and only some decisions have a match rule.
        $decision | Select-Object checkId, setting, type, match, observedStatus, observedValue, justification, approvedBy, approvedAt, expiresAt, evidence,
            @{Name='EvaluationState'; Expression={ $state }.GetNewClosure()}
    }
    $rows | ConvertTo-SafeCellObject -FormulaLeadOnly | Export-Excel -Path $Path -WorksheetName 'Assessor Decisions' -ClearSheet -AutoSize -FreezeTopRow
}
function Export-IndicatorSheet {
    <# .SYNOPSIS
        Writes Compromise section results to their own sheet. They are hunt
        results and are deliberately absent from the matrix and pass rates.
    #>
    param([string]$Path)
    if ($indicatorRows.Count -eq 0) { return }
    $indicatorRows | ConvertTo-SafeCellObject -FormulaLeadOnly | Export-Excel -Path $Path -WorksheetName 'Compromise Indicators' -ClearSheet -AutoSize -FreezeTopRow -BoldTopRow
}
function Export-BaselineSheet {
    <# .SYNOPSIS
        Writes the CIS device benchmark scores and their recommendations.
    #>
    param([string]$Path)
    if ($baselineRows.Count -eq 0) { return }
    $scores = foreach ($group in ($baselineRows | Group-Object -Property Benchmark, Profile)) {
        $count = @{ Pass = 0; Fail = 0; Warning = 0; Review = 0 }
        foreach ($row in $group.Group) { $count[$row.Status]++ }
        [PSCustomObject][ordered]@{
            Benchmark              = $group.Group[0].Benchmark
            Profile                = $group.Group[0].Profile
            Recommendations        = $group.Count
            'Set as recommended'   = $count.Pass
            'Another value'        = $count.Fail
            'Policies disagree'    = $count.Warning
            'Not confirmed'        = $count.Review
            '% set as recommended' = [math]::Floor(100 * $count.Pass / $group.Count)
        }
    }
    $sheetParams = @{ Path = $Path; ClearSheet = $true; AutoSize = $true; AutoFilter = $true; FreezeTopRow = $true; BoldTopRow = $true }
    $scores | ConvertTo-SafeCellObject -FormulaLeadOnly | Export-Excel @sheetParams -WorksheetName 'Device Baselines'
    $baselineRows | ConvertTo-SafeCellObject -FormulaLeadOnly | Export-Excel @sheetParams -WorksheetName 'Baseline Detail'
}
function Export-ValueOpportunitySheet {
    <# .SYNOPSIS
        Writes the licensed features and whether they are in use, as on the report page (#1400).
    #>
    param([string]$Path)
    $read = {
        param($FileName)
        $entry = $summary | Where-Object { $_.FileName -eq $FileName } | Select-Object -First 1
        $csvPath = Join-Path -Path $AssessmentFolder -ChildPath $FileName
        # A collector that returned nothing can leave the file of an earlier run behind.
        if (($entry -and [int]$entry.Items -le 0) -or -not (Test-Path -LiteralPath $csvPath -PathType Leaf)) { return }
        Import-Csv -LiteralPath $csvPath
    }
    . (Join-Path -Path $projectRoot -ChildPath 'ValueOpportunity/Measure-ValueOpportunity.ps1')
    $value = Measure-ValueOpportunity -LicenseUtilization @(& $read '40-License-Utilization.csv') -FeatureAdoption @(& $read '41-Feature-Adoption.csv') `
        -FeatureReadiness @(& $read '42-Feature-Readiness.csv') -FeatureMap (Get-Content -LiteralPath (Join-Path -Path $controlsPath -ChildPath 'sku-feature-map.json') -Raw | ConvertFrom-Json)
    if (-not $value -or -not $value.features.Count) { return }
    $sheetParams = @{ Path = $Path; WorksheetName = 'Value Opportunity'; ClearSheet = $true; AutoSize = $true; AutoFilter = $true; FreezeTopRow = $true; BoldTopRow = $true }
    ConvertTo-ValueOpportunityRow -Value $value | ConvertTo-SafeCellObject -FormulaLeadOnly | Export-Excel @sheetParams
}
if ($findings.Count -eq 0) {
    $outputFile = Join-Path -Path $AssessmentFolder -ChildPath "_Compliance-Matrix_$TenantName.xlsx"
    $summary | Select-Object Section, Collector, Status, Items, Error | ConvertTo-SafeCellObject -FormulaLeadOnly | Export-Excel -Path $outputFile -WorksheetName 'Collection Status' -ClearSheet -AutoSize -FreezeTopRow
    Export-ValueOpportunitySheet -Path $outputFile
    Export-IndicatorSheet -Path $outputFile
    Export-AssessorDecisionSheet -Path $outputFile
    if ($indicatorRows.Count -gt 0) {
        # Expected for a Compromise-only run: hunt results are not CheckId
        # mapped, so there is nothing to warn about.
        Write-Verbose 'No CheckId-mapped findings; XLSX contains the Compromise Indicators sheet, collector status and assessor records.'
    }
    else {
        Write-Warning 'No CheckId-mapped findings found; XLSX contains collector status and assessor records.'
    }
    return
}

# #1467: a fix that is unsafe before another one says so, and never comes before it.
$fixOrder = Get-RemediationOrder -Row $observed.ToArray()
foreach ($finding in $findings) {
    $first = $fixOrder[($finding.CheckId -replace '\.\d+$', '')]
    if (-not $first -or $finding.Status -notin 'Fail', 'Warning', 'Review') { continue }
    $finding.Remediation = Add-RemediationOrderNote -Remediation $finding.Remediation -First $first
    foreach ($row in @($findings | Where-Object { ($_.CheckId -replace '\.\d+$', '') -eq $first.CheckId -and $_.Status -in 'Fail', 'Warning', 'Review' })) {
        $finding.Horizon = Get-OrderedLane -Lane $finding.Horizon -FirstLane $row.Horizon
    }
}

Add-AssessmentDecisions -Findings $findings -Document $assessmentDecisions
foreach ($finding in $findings) {
    foreach ($field in @('type','state','match','justification','approvedBy','approvedAt','expiresAt','evidence')) {
        $finding | Add-Member -NotePropertyName "Decision_$field" -NotePropertyValue $finding.Decision.$field
    }
    $finding.PSObject.Properties.Remove('Decision')
}
# Sort by CheckId
$sortedFindings = $findings | Sort-Object -Property CheckId

function Get-CompliancePassRate {
    <#
    .SYNOPSIS
        Pass rate in percent, counted the same way on every sheet (#802, #1414).
    .DESCRIPTION
        Pass / (Pass + Fail + Warning), see CHECK-STATUS-MODEL.md. Review, Skipped,
        Unknown, NotApplicable and NotLicensed are no verdict, so they don't count.
    #>
    [CmdletBinding()]
    [OutputType([double])]
    param([int]$Pass, [int]$Fail, [int]$Warning)
    $verdicts = $Pass + $Fail + $Warning
    if ($verdicts -eq 0) { return 0 }
    [math]::Round(($Pass / $verdicts) * 100, 1)
}

# ------------------------------------------------------------------
# Build summary data (one row per framework)
# ------------------------------------------------------------------
$summaryData = [System.Collections.Generic.List[PSCustomObject]]::new()

foreach ($fwDef in $allFrameworks) {
    $colLabel = $fwDef.label
    $mapped = @($sortedFindings | Where-Object { $_.$colLabel -and $_.$colLabel -ne '' -and $_.Status -ne 'Info' })
    $totalMapped = $mapped.Count

    if ($totalMapped -eq 0) {
        $summaryData.Add([PSCustomObject][ordered]@{
            Framework      = $colLabel
            'Total Mapped' = 0
            Pass           = 0
            Fail           = 0
            Warning        = 0
            Review         = 0
            'Pass Rate %'  = 'N/A'
        })
        continue
    }

    $pass   = @($mapped | Where-Object { $_.Status -eq 'Pass' }).Count
    $fail   = @($mapped | Where-Object { $_.Status -eq 'Fail' }).Count
    $warn   = @($mapped | Where-Object { $_.Status -eq 'Warning' }).Count
    $review = @($mapped | Where-Object { $_.Status -eq 'Review' }).Count
    $summaryData.Add([PSCustomObject][ordered]@{
        Framework      = $colLabel
        'Total Mapped' = $totalMapped
        Pass           = $pass
        Fail           = $fail
        Warning        = $warn
        Review         = $review
        'Pass Rate %'  = Get-CompliancePassRate -Pass $pass -Fail $fail -Warning $warn
    })
}

# ------------------------------------------------------------------
# Load scoring engine + build catalog findings (shared by Summary sub-rows + Sheet 3)
# ------------------------------------------------------------------
$catalogPath = Join-Path -Path $PSScriptRoot -ChildPath 'Export-FrameworkCatalog.ps1'
$catalogFindings = $null
if ((Test-Path -Path $catalogPath) -and $findings.Count -gt 0) {
    . $catalogPath
    $catalogFindings = @($sortedFindings | ForEach-Object {
        $fwHash = @{}
        foreach ($fwDef in $allFrameworks) {
            $baseId = $_.CheckId -replace '\.\d+$', ''
            if ($controlRegistry.ContainsKey($baseId) -and $controlRegistry[$baseId].frameworks) {
                $fwObj = $controlRegistry[$baseId].frameworks
                if ($fwObj -is [hashtable] -and $fwObj.ContainsKey($fwDef.frameworkId)) {
                    $fwHash[$fwDef.frameworkId] = $fwObj[$fwDef.frameworkId]
                }
                elseif ($fwObj -and $fwObj.PSObject.Properties.Name -contains $fwDef.frameworkId) {
                    $fwHash[$fwDef.frameworkId] = $fwObj.($fwDef.frameworkId)
                }
            }
        }
        [PSCustomObject]@{
            CheckId      = $_.CheckId
            Setting      = $_.Setting
            Status       = $_.Status
            RiskSeverity = 'Medium'
            Section      = $_.Source
            Frameworks   = $fwHash
        }
    })
}

# Build expanded summary: parent framework row + sub-rows for profile/maturity frameworks
# profile-compliance (CIS): individual profile rows + a Combined row per license tier
# maturity-level (CMMC): individual level rows only (already cumulative per level)
$summaryExpanded = [System.Collections.Generic.List[PSCustomObject]]::new()
$groupedByFwCache = @{}
foreach ($summaryRow in $summaryData) {
    $summaryExpanded.Add($summaryRow)
    if ($null -eq $catalogFindings) { continue }
    $fwDef = $allFrameworks | Where-Object { $_.label -eq $summaryRow.Framework } | Select-Object -First 1
    if (-not $fwDef -or $fwDef.scoringMethod -notin @('profile-compliance', 'maturity-level')) { continue }
    $grpResult = Export-FrameworkCatalog -Findings $catalogFindings -Framework $fwDef -ControlRegistry $controlRegistry -Mode Grouped -WarningAction SilentlyContinue
    if (-not $grpResult -or -not $grpResult.Groups) { continue }

    # Skip sub-rows when all non-gap groups have identical Mapped counts — indicates that
    # findings lack profile/level tags in the registry so every finding fell through to
    # "include in all groups," making the sub-rows useless and misleading.
    $uniqueMappedCounts = @($grpResult.Groups | Where-Object { -not $_.IsGap } |
        Select-Object -ExpandProperty Mapped | Sort-Object -Unique)
    if ($uniqueMappedCounts.Count -le 1) { continue }

    $groupedByFwCache[$fwDef.frameworkId] = $grpResult

    if ($fwDef.scoringMethod -eq 'profile-compliance') {
        # Detect tier groups: keys like 'E3-L1','E3-L2' share tier prefix 'E3'
        $tierMap = @{}
        foreach ($grp in $grpResult.Groups) {
            if ($grp.IsGap) { continue }
            if ($grp.Key -match '^(.+)-L\d+$') {
                $tk = $Matches[1]
                if (-not $tierMap.ContainsKey($tk)) { $tierMap[$tk] = [System.Collections.Generic.List[hashtable]]::new() }
                $tierMap[$tk].Add($grp)
            }
        }
        $emittedTiers = [System.Collections.Generic.HashSet[string]]::new()
        foreach ($group in $grpResult.Groups) {
            if ($group.IsGap) { continue }
            $summaryExpanded.Add([PSCustomObject][ordered]@{
                Framework      = "    $($group.Key) — $($group.Label)"
                'Total Mapped' = $group.Mapped
                Pass           = $group.Passed
                Fail           = $group.Failed
                Warning        = $group.Warning
                Review         = $group.Review
                'Pass Rate %'  = Get-CompliancePassRate -Pass $group.Passed -Fail $group.Failed -Warning $group.Warning
            })
            if ($group.Key -match '^(.+)-L\d+$') {
                $tierKey = $Matches[1]
                if ($tierMap.ContainsKey($tierKey) -and -not $emittedTiers.Contains($tierKey)) {
                    $sortedTierLevels = @($tierMap[$tierKey] | Sort-Object { $_.Key })
                    if ($group.Key -eq $sortedTierLevels[-1].Key) {
                        [void]$emittedTiers.Add($tierKey)
                        # Filter unique findings tagged with this tier; avoids L1/L2 double-counting
                        $colLabel     = $fwDef.label
                        $tierPattern  = "\[$tierKey-"
                        $tierFindings = @($sortedFindings | Where-Object {
                            $_.$colLabel -match $tierPattern -and $_.Status -ne 'Info'
                        })
                        if ($tierFindings.Count -gt 0) {
                            $cPass     = @($tierFindings | Where-Object Status -eq 'Pass').Count
                            $cFail     = @($tierFindings | Where-Object Status -eq 'Fail').Count
                            $cWarn     = @($tierFindings | Where-Object Status -eq 'Warning').Count
                            $cReview   = @($tierFindings | Where-Object Status -eq 'Review').Count
                            $levelKeys = @($sortedTierLevels | ForEach-Object { ($_.Key -split '-')[-1] }) -join '+'
                            $summaryExpanded.Add([PSCustomObject][ordered]@{
                                Framework      = "    $tierKey Combined ($levelKeys)"
                                'Total Mapped' = $tierFindings.Count
                                Pass           = $cPass
                                Fail           = $cFail
                                Warning        = $cWarn
                                Review         = $cReview
                                'Pass Rate %'  = Get-CompliancePassRate -Pass $cPass -Fail $cFail -Warning $cWarn
                            })
                        }
                    }
                }
            }
        }
    }
    else {
        # maturity-level: CMMC is already cumulative per level, emit groups as-is
        foreach ($group in $grpResult.Groups) {
            if ($group.IsGap) { continue }
            $summaryExpanded.Add([PSCustomObject][ordered]@{
                Framework      = "    $($group.Key) — $($group.Label)"
                'Total Mapped' = $group.Mapped
                Pass           = $group.Passed
                Fail           = $group.Failed
                Warning        = $group.Warning
                Review         = $group.Review
                'Pass Rate %'  = Get-CompliancePassRate -Pass $group.Passed -Fail $group.Failed -Warning $group.Warning
            })
        }
    }
}

# ------------------------------------------------------------------
# Export to XLSX
# ------------------------------------------------------------------
$outputFile = Join-Path -Path $AssessmentFolder -ChildPath "_Compliance-Matrix_$TenantName.xlsx"

# Remove existing file to avoid append issues
if (Test-Path -Path $outputFile) {
    Remove-Item -Path $outputFile -Force
}

# Build Prepared By header value for white-label mode
$preparedByHeader = ''
if ($CustomBranding) {
    $prepBy  = if ($CustomBranding.ContainsKey('CompanyName')) { $CustomBranding.CompanyName } else { '' }
    $prepFor = if ($CustomBranding.ContainsKey('ClientName'))  { $CustomBranding.ClientName }  else { $TenantName }
    $today   = Get-Date -Format 'MMMM d, yyyy'
    $parts   = @()
    if ($prepBy)  { $parts += "Prepared By: $prepBy" }
    if ($prepFor) { $parts += "Prepared For: $prepFor" }
    $parts += $today
    $preparedByHeader = $parts -join ' | '
}

# Issue #867: always emit a provenance Title row so the XLSX carries the
# tool version + timestamp regardless of whether Prepared By/For was supplied.
$assessmentVersion = ''
try {
    $manifestPath = Join-Path -Path $PSScriptRoot -ChildPath '..\M365-Assess.psd1'
    if (Test-Path -Path $manifestPath) {
        $assessmentVersion = (Import-PowerShellDataFile -Path $manifestPath).ModuleVersion
    }
}
catch {
    Write-Verbose "Could not read M365-Assess.psd1 ModuleVersion: $($_.Exception.Message)"
}
$provenanceLine = "M365-Assess v$assessmentVersion | Generated $((Get-Date).ToUniversalTime().ToString('yyyy-MM-dd HH:mm:ss')) UTC"
$titleHeader = if ($preparedByHeader) { "$preparedByHeader | $provenanceLine" } else { $provenanceLine }

# Sheet 1 - Compliance Matrix
$matrixParams = @{
    Path          = $outputFile
    WorksheetName = 'Compliance Matrix'
    AutoSize      = $true
    AutoFilter    = $true
    FreezeTopRow  = $true
    BoldTopRow    = $false  # title row above provides bold context
    TableStyle    = 'Medium2'
    Title                = $titleHeader
    TitleBold            = $true
    TitleSize            = 11
    TitleBackgroundColor = [System.Drawing.Color]::FromArgb(219, 234, 254)
}
# Issue #840: project Horizon → Sequence at export time, marking Pass rows as 'Done'
# so no cell is empty. The source object's Horizon property stays untouched —
# the Roadmap reads the internal Horizon value, where Pass remains '' and
# is correctly excluded from remediation.
$matrixCols = foreach ($propName in $sortedFindings[0].PSObject.Properties.Name) {
    if ($propName -eq 'Horizon') {
        @{ Name = 'Sequence'; Expression = { if ($_.Status -eq 'Pass') { 'Done' } else { $_.Horizon } }.GetNewClosure() }
    } else {
        $propName
    }
}
$sortedFindings | Select-Object -Property $matrixCols | ConvertTo-SafeCellObject -FormulaLeadOnly | Export-Excel @matrixParams

# Sheet 2 - Summary (with profile/maturity sub-rows for CIS and CMMC)
$summaryParams = @{
    Path          = $outputFile
    WorksheetName = 'Summary'
    AutoSize      = $true
    FreezeTopRow  = $true
    BoldTopRow    = $true
    TableStyle    = 'Medium6'
}
$summaryExpanded | ConvertTo-SafeCellObject -FormulaLeadOnly | Export-Excel @summaryParams

# Sheet 3 - Grouped by Profile (CIS M365 profile-compliance breakdown)
$cisFw = $allFrameworks | Where-Object { $_.frameworkId -like 'cis-m365-*' } | Select-Object -First 1
if ($cisFw -and $null -ne $catalogFindings) {
    $groupedResult = if ($groupedByFwCache.ContainsKey($cisFw.frameworkId)) {
        $groupedByFwCache[$cisFw.frameworkId]
    }
    else {
        Export-FrameworkCatalog -Findings $catalogFindings -Framework $cisFw -ControlRegistry $controlRegistry -Mode Grouped -WarningAction SilentlyContinue
    }
    if ($groupedResult -and $groupedResult.Groups) {
        $groupedRows = [System.Collections.Generic.List[PSCustomObject]]::new()
        $sheet3TierMap = @{}
        foreach ($grp in $groupedResult.Groups) {
            if ($grp.IsGap) { continue }
            if ($grp.Key -match '^(.+)-L\d+$') {
                $tk = $Matches[1]
                if (-not $sheet3TierMap.ContainsKey($tk)) { $sheet3TierMap[$tk] = [System.Collections.Generic.List[hashtable]]::new() }
                $sheet3TierMap[$tk].Add($grp)
            }
        }
        $sheet3EmittedTiers = [System.Collections.Generic.HashSet[string]]::new()
        foreach ($group in $groupedResult.Groups) {
            if ($group.IsGap) { continue }
            $groupedRows.Add([PSCustomObject][ordered]@{
                Profile      = $group.Key
                Label        = $group.Label
                Total        = if ($group.Total -gt 0) { $group.Total } else { $group.Mapped }
                Mapped       = $group.Mapped
                Passed       = $group.Passed
                Failed       = $group.Failed
                Warning      = $group.Warning
                Review       = $group.Review
                'Pass Rate %' = Get-CompliancePassRate -Pass $group.Passed -Fail $group.Failed -Warning $group.Warning
            })
            if ($group.Key -match '^(.+)-L\d+$') {
                $tierKey = $Matches[1]
                if ($sheet3TierMap.ContainsKey($tierKey) -and -not $sheet3EmittedTiers.Contains($tierKey)) {
                    $sortedTierLevels = @($sheet3TierMap[$tierKey] | Sort-Object { $_.Key })
                    if ($group.Key -eq $sortedTierLevels[-1].Key) {
                        [void]$sheet3EmittedTiers.Add($tierKey)
                        $colLabel     = $cisFw.label
                        $tierPattern  = "\[$tierKey-"
                        $tierFindings = @($sortedFindings | Where-Object {
                            $_.$colLabel -match $tierPattern -and $_.Status -ne 'Info'
                        })
                        if ($tierFindings.Count -gt 0) {
                            $cPass     = @($tierFindings | Where-Object Status -eq 'Pass').Count
                            $cFail     = @($tierFindings | Where-Object Status -eq 'Fail').Count
                            $cWarn     = @($tierFindings | Where-Object Status -eq 'Warning').Count
                            $cReview   = @($tierFindings | Where-Object Status -eq 'Review').Count
                            $levelKeys = @($sortedTierLevels | ForEach-Object { ($_.Key -split '-')[-1] }) -join '+'
                            $combinedTotal = ($sortedTierLevels | Measure-Object { $_.Total } -Sum).Sum
                            $groupedRows.Add([PSCustomObject][ordered]@{
                                Profile      = "$tierKey Combined ($levelKeys)"
                                Label        = "All $tierKey controls (L1 + L2)"
                                Total        = if ($combinedTotal -gt 0) { $combinedTotal } else { $tierFindings.Count }
                                Mapped       = $tierFindings.Count
                                Passed       = $cPass
                                Failed       = $cFail
                                Warning      = $cWarn
                                Review       = $cReview
                                'Pass Rate %' = Get-CompliancePassRate -Pass $cPass -Fail $cFail -Warning $cWarn
                            })
                        }
                    }
                }
            }
        }
        $groupedParams = @{
            Path          = $outputFile
            WorksheetName = 'Grouped by Profile'
            AutoSize      = $true
            FreezeTopRow  = $true
            BoldTopRow    = $true
            TableStyle    = 'Medium9'
        }
        $groupedRows | ConvertTo-SafeCellObject -FormulaLeadOnly | Export-Excel @groupedParams
    }
}

# Sheet 4 - Verification (one row per SCF assessment objective)
$verificationRows = [System.Collections.Generic.List[PSCustomObject]]::new()
$seenVerifIds = [System.Collections.Generic.HashSet[string]]::new()

foreach ($vFinding in $sortedFindings) {
    $vBaseId = $vFinding.CheckId -replace '\.\d+$', ''
    if (-not $seenVerifIds.Add($vBaseId)) { continue }
    $vEntry = if ($controlRegistry.ContainsKey($vBaseId)) { $controlRegistry[$vBaseId] } else { $null }
    if (-not $vEntry -or -not $vEntry.scf -or -not $vEntry.scf.assessmentObjectives) { continue }

    foreach ($ao in $vEntry.scf.assessmentObjectives) {
        $verificationRows.Add([PSCustomObject][ordered]@{
            CheckId    = $vBaseId
            'Check Name' = $vEntry.name
            'AO ID'    = $ao.aoId
            Objective  = $ao.text
        })
    }
}

if ($verificationRows.Count -gt 0) {
    $verifParams = @{
        Path          = $outputFile
        WorksheetName = 'Verification'
        AutoSize      = $true
        FreezeTopRow  = $true
        BoldTopRow    = $true
        TableStyle    = 'Medium15'
    }
    $verificationRows | ConvertTo-SafeCellObject -FormulaLeadOnly | Export-Excel @verifParams
}

# ------------------------------------------------------------------
# Remediation Roadmap sheet (issue #715)
# Mirrors the HTML report's Roadmap: one row per actionable finding,
# grouped by Now/Next/Later, sorted within each group by severity.
# ------------------------------------------------------------------
$severityOrder = @{ 'critical' = 0; 'high' = 1; 'medium' = 2; 'low' = 3; 'info' = 4; 'none' = 5 }
$horizonOrder  = @{ 'now' = 0; 'soon' = 1; 'later' = 2 }
$severityRank = { param($severity) if ($severityOrder.ContainsKey("$severity".ToLower())) { $severityOrder["$severity".ToLower()] } else { 99 } }
$roadmapRows = $sortedFindings | Where-Object { $_.Actionable -and $_.Horizon } | ForEach-Object {
    $first = $fixOrder[($_.CheckId -replace '\.\d+$', '')]
    $firstRow = if ($first) { $sortedFindings | Where-Object { ($_.CheckId -replace '\.\d+$', '') -eq $first.CheckId } | Select-Object -First 1 }
    $rank = & $severityRank $_.RiskSeverity
    $row = $_
    $mapped = @($allFrameworks | Where-Object { $row.($_.label) } | ForEach-Object { $_.frameworkId })
    $other = Test-OtherFrameworkOnly -CheckId $_.CheckId -Severity $_.RiskSeverity -Framework $mapped -Applicable $ApplicableFramework
    [PSCustomObject]@{
        Sequence      = if ($other) { 'Other frameworks' } else { switch ($_.Horizon) { 'now' { 'Now' } 'soon' { 'Next' } 'later' { 'Later' } default { $_.Horizon } } }
        CheckId       = $_.CheckId
        Setting       = $_.Setting
        Severity      = $_.RiskSeverity
        Effort        = $_.Effort
        Status        = $_.Status
        Remediation   = $_.Remediation
        _hOrder       = if ($other) { 9 } else { $horizonOrder[$_.Horizon] }
        _sOrder       = if ($firstRow) { [math]::Max($rank, (& $severityRank $firstRow.RiskSeverity)) } else { $rank }
        _waits        = [bool]$firstRow
    }
} | Sort-Object -Property _hOrder, _sOrder, _waits, CheckId | Select-Object Sequence, CheckId, Setting, Severity, Effort, Status, Remediation

if ($roadmapRows -and @($roadmapRows).Count -gt 0) {
    $roadmapParams = @{
        Path          = $outputFile
        WorksheetName = 'Remediation Roadmap'
        AutoSize      = $true
        FreezeTopRow  = $true
        BoldTopRow    = $true
        TableStyle    = 'Medium4'
    }
    $roadmapRows | ConvertTo-SafeCellObject -FormulaLeadOnly | Export-Excel @roadmapParams
}

# ------------------------------------------------------------------
# Drift sheet (if a baseline comparison was run)
# ------------------------------------------------------------------
if ($DriftReport -and $DriftReport.Count -gt 0) {
    $driftRows = $DriftReport | ForEach-Object {
        [PSCustomObject]@{
            CheckId       = $_.CheckId
            Setting       = $_.Setting
            Section       = $_.Section
            Category      = $_.Category
            ChangeType    = $_.ChangeType
            PreviousStatus = $_.PreviousStatus
            CurrentStatus  = $_.CurrentStatus
            PreviousValue  = $_.PreviousValue
            CurrentValue   = $_.CurrentValue
            Note           = $_.Note
        }
    }
    $driftParams = @{
        Path          = $outputFile
        WorksheetName = 'Drift'
        AutoSize      = $true
        FreezeTopRow  = $true
        BoldTopRow    = $true
        TableStyle    = 'Medium2'
    }
    $driftRows | ConvertTo-SafeCellObject -FormulaLeadOnly | Export-Excel @driftParams
}

# ------------------------------------------------------------------
# Sheet - Evidence Details (D1 #785)
# One row per finding with at least one structured evidence field populated.
# Kept on a dedicated sheet so the main Compliance Matrix stays scannable for
# compliance leaders who only need CheckId/Status/framework mappings.
# ------------------------------------------------------------------
if ($evidenceRows -and @($evidenceRows).Count -gt 0) {
    $evidenceParams = @{
        Path          = $outputFile
        WorksheetName = 'Evidence Details'
        AutoSize      = $true
        AutoFilter    = $true
        FreezeTopRow  = $true
        BoldTopRow    = $true
        TableStyle    = 'Medium3'
    }
    $evidenceRows | ConvertTo-SafeCellObject -FormulaLeadOnly | Export-Excel @evidenceParams
}

# ------------------------------------------------------------------
# Apply conditional formatting
# ------------------------------------------------------------------
# Preserve missing/failed collector visibility alongside scored observations.
$summary | Select-Object Section, Collector, Status, Items, Error | ConvertTo-SafeCellObject -FormulaLeadOnly | Export-Excel -Path $outputFile -WorksheetName 'Collection Status' -AutoSize -FreezeTopRow
Export-BaselineSheet -Path $outputFile
Export-ValueOpportunitySheet -Path $outputFile
Export-IndicatorSheet -Path $outputFile
Export-AssessorDecisionSheet -Path $outputFile

$pkg = Open-ExcelPackage -Path $outputFile

# Matrix sheet - color-code Status, Sequence, RiskSeverity, and ImpactSeverity columns
$matrixSheet = $pkg.Workbook.Worksheets['Compliance Matrix']
$matrixColumns = @{}
for ($column = 1; $column -le $matrixSheet.Dimension.End.Column; $column++) {
    $matrixColumns[[string]$matrixSheet.Cells[2, $column].Value] = $column
}
$statusCol = $matrixColumns['Status']
$sequenceCol = $matrixColumns['Sequence']
$riskSevCol = $matrixColumns['RiskSeverity']
$impactSevCol = $matrixColumns['ImpactSeverity']
$lastRow = $matrixSheet.Dimension.End.Row

for ($r = 3; $r -le $lastRow; $r++) {
    $val = $matrixSheet.Cells[$r, $statusCol].Value
    switch ($val) {
        'Pass'          { $matrixSheet.Cells[$r, $statusCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(21, 128, 61));   $matrixSheet.Cells[$r, $statusCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $statusCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(220, 252, 231)) }
        'Fail'          { $matrixSheet.Cells[$r, $statusCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(185, 28, 28));   $matrixSheet.Cells[$r, $statusCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $statusCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(254, 226, 226)) }
        'Warning'       { $matrixSheet.Cells[$r, $statusCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(146, 64, 14));   $matrixSheet.Cells[$r, $statusCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $statusCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(254, 243, 199)) }
        'Review'        { $matrixSheet.Cells[$r, $statusCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(30, 64, 175));   $matrixSheet.Cells[$r, $statusCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $statusCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(219, 234, 254)) }
        'Info'          { $matrixSheet.Cells[$r, $statusCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(107, 114, 128)); $matrixSheet.Cells[$r, $statusCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $statusCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(243, 244, 246)) }
        # New v2.9.0 statuses -- see docs/CHECK-STATUS-MODEL.md
        'Skipped'       { $matrixSheet.Cells[$r, $statusCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(75, 85, 99));    $matrixSheet.Cells[$r, $statusCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $statusCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(229, 231, 235)) }
        { $_ -in 'Unknown', 'Not collected' } { $matrixSheet.Cells[$r, $statusCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(133, 77, 14));   $matrixSheet.Cells[$r, $statusCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $statusCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(254, 249, 195)) }
        'NotApplicable' { $matrixSheet.Cells[$r, $statusCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(107, 114, 128)); $matrixSheet.Cells[$r, $statusCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $statusCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(249, 250, 251)) }
        'NotLicensed'   { $matrixSheet.Cells[$r, $statusCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(109, 40, 217));  $matrixSheet.Cells[$r, $statusCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $statusCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(237, 233, 254)) }
    }

    # Issue #715: color the Sequence cell so consultants can scan Now/Next/Later/Done visually
    # Issue #840: 'Done' added (Pass rows) using the same green palette as the Pass status cell
    $sequenceVal = $matrixSheet.Cells[$r, $sequenceCol].Value
    switch ($sequenceVal) {
        'now'   { $matrixSheet.Cells[$r, $sequenceCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(185, 28, 28));  $matrixSheet.Cells[$r, $sequenceCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $sequenceCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(254, 226, 226)) }
        'soon'  { $matrixSheet.Cells[$r, $sequenceCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(146, 64, 14));  $matrixSheet.Cells[$r, $sequenceCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $sequenceCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(254, 243, 199)) }
        'later' { $matrixSheet.Cells[$r, $sequenceCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(30, 64, 175));  $matrixSheet.Cells[$r, $sequenceCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $sequenceCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(219, 234, 254)) }
        'Done'  { $matrixSheet.Cells[$r, $sequenceCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(21, 128, 61));   $matrixSheet.Cells[$r, $sequenceCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $sequenceCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(220, 252, 231)) }
    }

    $sevVal = $matrixSheet.Cells[$r, $riskSevCol].Value
    switch ($sevVal) {
        'Critical' { $matrixSheet.Cells[$r, $riskSevCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(185, 28, 28));  $matrixSheet.Cells[$r, $riskSevCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $riskSevCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(254, 226, 226)) }
        'High'     { $matrixSheet.Cells[$r, $riskSevCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(154, 52, 18));  $matrixSheet.Cells[$r, $riskSevCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $riskSevCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(255, 237, 213)) }
        'Medium'   { $matrixSheet.Cells[$r, $riskSevCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(146, 64, 14));  $matrixSheet.Cells[$r, $riskSevCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $riskSevCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(254, 243, 199)) }
        'Low'      { $matrixSheet.Cells[$r, $riskSevCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(21, 128, 61));  $matrixSheet.Cells[$r, $riskSevCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $riskSevCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(220, 252, 231)) }
        'Info'     { $matrixSheet.Cells[$r, $riskSevCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(107, 114, 128)); $matrixSheet.Cells[$r, $riskSevCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $riskSevCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(243, 244, 246)) }
    }

    $impactVal = $matrixSheet.Cells[$r, $impactSevCol].Value
    switch ($impactVal) {
        'Critical' { $matrixSheet.Cells[$r, $impactSevCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(185, 28, 28));  $matrixSheet.Cells[$r, $impactSevCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $impactSevCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(254, 226, 226)) }
        'High'     { $matrixSheet.Cells[$r, $impactSevCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(154, 52, 18));  $matrixSheet.Cells[$r, $impactSevCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $impactSevCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(255, 237, 213)) }
        'Medium'   { $matrixSheet.Cells[$r, $impactSevCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(146, 64, 14));  $matrixSheet.Cells[$r, $impactSevCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $impactSevCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(254, 243, 199)) }
        'Low'      { $matrixSheet.Cells[$r, $impactSevCol].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(21, 128, 61));  $matrixSheet.Cells[$r, $impactSevCol].Style.Fill.PatternType = 'Solid'; $matrixSheet.Cells[$r, $impactSevCol].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(220, 252, 231)) }
    }
}

# Drift sheet - color-code ChangeType column
$driftSheet = $pkg.Workbook.Worksheets['Drift']
if ($driftSheet -and $driftSheet.Dimension) {
    $changeTypeCol = 5  # Column E = ChangeType
    $driftLastRow  = $driftSheet.Dimension.End.Row
    for ($r = 2; $r -le $driftLastRow; $r++) {
        $ct = $driftSheet.Cells[$r, $changeTypeCol].Value
        $fg = $null; $bg = $null
        switch ($ct) {
            'Regressed'    { $fg = [System.Drawing.Color]::FromArgb(185, 28, 28);  $bg = [System.Drawing.Color]::FromArgb(254, 226, 226) }
            'AssuranceLost'{ $fg = [System.Drawing.Color]::FromArgb(185, 28, 28);  $bg = [System.Drawing.Color]::FromArgb(254, 226, 226) }
            'Improved'     { $fg = [System.Drawing.Color]::FromArgb(21, 128, 61);  $bg = [System.Drawing.Color]::FromArgb(220, 252, 231) }
            'Modified'     { $fg = [System.Drawing.Color]::FromArgb(146, 64, 14);  $bg = [System.Drawing.Color]::FromArgb(254, 243, 199) }
            'New'          { $fg = [System.Drawing.Color]::FromArgb(30, 64, 175);  $bg = [System.Drawing.Color]::FromArgb(219, 234, 254) }
            'Removed'      { $fg = [System.Drawing.Color]::FromArgb(107, 114, 128);$bg = [System.Drawing.Color]::FromArgb(243, 244, 246) }
            'SchemaNew'    { $fg = [System.Drawing.Color]::FromArgb(30, 64, 175);  $bg = [System.Drawing.Color]::FromArgb(219, 234, 254) }
            'SchemaRemoved'{ $fg = [System.Drawing.Color]::FromArgb(107, 114, 128);$bg = [System.Drawing.Color]::FromArgb(243, 244, 246) }
        }
        if ($fg) {
            $driftSheet.Cells[$r, $changeTypeCol].Style.Font.Color.SetColor($fg)
            $driftSheet.Cells[$r, $changeTypeCol].Style.Fill.PatternType = 'Solid'
            $driftSheet.Cells[$r, $changeTypeCol].Style.Fill.BackgroundColor.SetColor($bg)
        }
    }
}

# Keep raw audit text intact without allowing auto-fit to create huge columns.
# Include collection errors, evidence details and assessor-decision sheets too.
foreach ($worksheet in $pkg.Workbook.Worksheets) {
    if (-not $worksheet.Dimension) { continue }
    $headerRow = if ($worksheet.Name -eq 'Compliance Matrix') { 2 } else { 1 }
    $lastDataRow = $worksheet.Dimension.End.Row
    $wrappedColumns = @()
    for ($column = 1; $column -le $worksheet.Dimension.End.Column; $column++) {
        if ($worksheet.Column($column).Width -gt 60) {
            $worksheet.Column($column).Width = 60
            $worksheet.Cells[$headerRow, $column, $lastDataRow, $column].Style.WrapText = $true
            $wrappedColumns += $column
        }
    }
    for ($row = $headerRow; $row -le $lastDataRow; $row++) {
        $lines = 1
        foreach ($column in $wrappedColumns) {
            $text = [string]$worksheet.Cells[$row, $column].Value
            $cellLines = 0
            foreach ($line in ($text -split '\r?\n')) {
                $cellLines += [math]::Max(1, [math]::Ceiling($line.Length / 55.0))
            }
            $lines = [math]::Max($lines, $cellLines)
        }
        if ($lines -gt 1) {
            # Keep rows scannable; full text remains available in the cell.
            $worksheet.Row($row).Height = [math]::Min(90, [math]::Max($worksheet.DefaultRowHeight, $lines * 15 + 4))
        }
    }
    if ($lastDataRow -gt $headerRow) {
        $worksheet.Cells[($headerRow + 1), 1, $lastDataRow, $worksheet.Dimension.End.Column].Style.VerticalAlignment = 'Top'
    }
}

Close-ExcelPackage $pkg

if (-not $Quiet) { Write-Host "  Compliance matrix exported: $outputFile" -ForegroundColor Green }
