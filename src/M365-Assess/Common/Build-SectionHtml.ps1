<#
.SYNOPSIS
    Loads assessment section data and builds the findings list for the React report engine.
.DESCRIPTION
    Dot-sourced by Export-AssessmentReport.ps1. Reads completed collector CSVs from the
    assessment folder and produces two shared-scope variables:

      $allCisFindings — List[PSCustomObject] of enriched check rows (CheckId, Status,
                        RiskSeverity, Frameworks, etc.) used by Build-ReportDataJson and
                        Export-ComplianceMatrix.

      $sectionData    — Hashtable keyed by section name (tenant, users, mfa, score,
                        admin-roles, ca, licenses, dns) containing raw Import-Csv rows
                        for the REPORT_DATA sidebar tables.

    Also invokes Export-ComplianceMatrix.ps1 to produce the companion XLSX file.
.PARAMETER IncludeReportExtras
    Track the source catalog and logical CSV record ordinals for the candidate report.
.PARAMETER BaselinesRoot
    Optional original baseline location when the current run is staged.
.PARAMETER SkipWorkbook
    Load the run without creating a workbook. Used when comparing renderers.

    Caller scope must provide: $AssessmentFolder, $summary, $controlRegistry,
    $allFrameworks, $cisFrameworkId, $reportDomainPrefix, $WhiteLabel, $DriftReport.
.NOTES
    Author: Daren9m
#>
# Variables set here are consumed by Export-AssessmentReport.ps1 via shared scope.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '')]
param([switch]$IncludeReportExtras, [switch]$SkipWorkbook, [string]$BaselinesRoot)

. (Join-Path -Path $PSScriptRoot -ChildPath 'AssessmentDecisions.ps1')


# Only a leaf CSV named by this run can have a record link. Never return an
# absolute path or raw CSV content in the public metadata.
function Read-ReportSource {
    [CmdletBinding()]
    param(
        [string]$Folder, [object]$Entry, [int]$Position,
        [System.Collections.Generic.List[object]]$Catalog
    )
    $source = [ordered]@{
        sourceId     = "s$Position"
        fileName     = $null
        collector    = $Entry.Collector
        section      = $Entry.Section
        status       = $Entry.Status
        availability = 'Blocked'
        headers      = @()
        rowCount     = $null
        sha256       = $null
    }
    $Catalog.Add($source)
    $name = [string]$Entry.FileName
    if ($name -notmatch '^[^\\/:*?"<>|\x00-\x1F]+\.csv\z') { return }
    $source.fileName = $name
    if ($Entry.Status -notin @('Complete', 'Partial', 'Failed', 'Skipped') -or [int]$Entry.Items -le 0) {
        # Files from older runs may still be adjacent to this summary.
        $source.availability = 'Excluded'
        $source.exclusionReason = if ([int]$Entry.Items -le 0) {
            'The summary reported no records. Any adjacent file could belong to a different run.'
        } else {
            'The collector status does not allow this file to be used.'
        }
        return
    }
    $path = Join-Path -Path $Folder -ChildPath $name
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        $source.availability = 'Missing'
        return
    }
    try {
        $file = Get-Item -LiteralPath $path -ErrorAction Stop
        if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { return }
        # Keep scoped operational sources bounded in both report modes. Never
        # embed or attach a truncated subset as if it were the complete table.
        $reviewTable = $name -in '31b-SharePoint-Review.csv','31c-SharePoint-Changes.csv'
        if ($reviewTable -and $file.Length -gt 32MB) {
            $source.availability = 'Excluded'
            $source.exclusionReason = 'SharePoint table exceeds 32 MiB. Repeat with fewer sites or libraries.'
            return
        }
        $rows = @(Import-Csv -LiteralPath $path -ErrorAction Stop)
        if ($reviewTable -and $rows.Count -ne [int]$Entry.Items) {
            $source.availability = 'Excluded'
            $source.exclusionReason = 'SharePoint record count differs from the run summary. Recover the original table or repeat the same scope.'
            return
        }
        $source.rowCount = $rows.Count
        if ($rows.Count) { $source.headers = @($rows[0].PSObject.Properties.Name) }
        $source.availability = if ($rows.Count) { 'Available' } else { 'Empty' }
    } catch {
        $source.availability = 'Unreadable'
        return
    }
    try {
        $source.sha256 = (Get-FileHash -LiteralPath $path -Algorithm SHA256 -ErrorAction Stop).Hash
    } catch {
        # A missing fingerprint prevents attaching a local file. Keep observed checks.
        Write-Verbose "Source $Position could not be hashed."
    }
    return $rows
}

function Get-ReportSectionData {
    [CmdletBinding()]
    param(
        [string]$AssessmentFolder, [object[]]$Summary, [hashtable]$ControlRegistry,
        [object[]]$AllFrameworks, [string]$CisFrameworkId, [string]$ReportDomainPrefix,
        [object[]]$TenantData, [string]$AssessmentDecisionsPath, [switch]$IncludeReportExtras, [string]$BaselinesRoot
    )

    # ------------------------------------------------------------------
    # 1. Load named section CSVs for REPORT_DATA sidebar tables
    # ------------------------------------------------------------------
    $excludedFiles = @{}
    if ($IncludeReportExtras) {
        foreach ($entry in $Summary) {
            if ([int]$entry.Items -le 0 -or $entry.Status -notin @('Complete','Partial','Failed','Skipped')) {
                $excludedFiles[[string]$entry.FileName] = $true
            }
        }
    }
    $loadCsv = {
        param([string]$FileName)
        if ($excludedFiles.ContainsKey($FileName)) { return }
        $csvPath = Join-Path -Path $AssessmentFolder -ChildPath $FileName
        if (-not (Test-Path -LiteralPath $csvPath -PathType Leaf)) { return }
        if (-not $IncludeReportExtras) { return Import-Csv -LiteralPath $csvPath }
        try {
            if ((Get-Item -LiteralPath $csvPath -ErrorAction Stop).Attributes -band [IO.FileAttributes]::ReparsePoint) { return }
            Import-Csv -LiteralPath $csvPath -ErrorAction Stop
        } catch {
            # Report a failed import via the catalog, preserving all other sections.
            Write-Verbose "Report section $FileName could not be imported."
        }
    }

    $dnsCsvRaw = & $loadCsv '12-DNS-Email-Authentication.csv'

    $sectionData = @{
        'tenant'      = & $loadCsv '01-Tenant-Info.csv'
        'users'       = & $loadCsv '02-User-Summary.csv'
        'mfa'         = & $loadCsv '03-MFA-Report.csv'
        'admin-roles' = & $loadCsv '04-Admin-Roles.csv'
        'ca'          = & $loadCsv '05-Conditional-Access.csv'
        'licenses'    = & $loadCsv '08-License-Summary.csv'
        'score'            = & $loadCsv '16-Secure-Score.csv'
        'score-items'      = & $loadCsv '17-Improvement-Actions.csv'
        'dns'              = @($dnsCsvRaw | Where-Object { $_.Domain -notmatch '\.onmicrosoft\.com$' })
        'mailbox-summary'  = & $loadCsv '09-Mailbox-Summary.csv'
        'mailboxes'        = & $loadCsv '28-Mailbox-Inventory.csv'
        'mailflow'         = & $loadCsv '10-Mail-Flow.csv'
        'device-summary'   = & $loadCsv '13-Device-Summary.csv'
        'trend-snapshots'  = & {
            # Enumerate saved baselines for this tenant to power the trend view (#642).
            # Baselines live at <OutputFolder>/Baselines/ which is the parent of <AssessmentFolder>/Baselines
            # (Export-AssessmentBaseline writes to parent of assessment folder per convention).
            #
            # Identifier convention (see #733): Invoke-M365Assessment passes the tenant DOMAIN
            # as -TenantId to Export-AssessmentBaseline, so baselines are named with the full
            # domain suffix (e.g. 'auto-20260424-164223_contoso.com'). Match on DefaultDomain
            # from the tenant CSV first. The log may contain only 'contoso', so use it as a
            # last resort. TenantId (GUID) only matches hand-labelled GUID fixtures.
            if (-not $BaselinesRoot) { $baselinesRoot = Join-Path -Path (Split-Path -Parent $AssessmentFolder) -ChildPath 'Baselines' }
            $tenantIdForTrend = if ($tenantData -and @($tenantData).Count -gt 0 -and $tenantData[0].DefaultDomain) { $tenantData[0].DefaultDomain }
                                elseif ($reportDomainPrefix)                                                        { $reportDomainPrefix }
                                elseif ($tenantData -and @($tenantData).Count -gt 0 -and $tenantData[0].TenantId)   { $tenantData[0].TenantId }
                                else                                                                                  { '' }
            # C1 #780: also pass the tenant GUID so v2.9.0+ baselines (which use
            # _<GUID> folder suffix) are picked up alongside legacy _<domain> ones.
            $tenantGuidForTrend = if ($tenantData -and @($tenantData).Count -gt 0 -and $tenantData[0].TenantId) { $tenantData[0].TenantId } else { '' }
            if (-not $tenantIdForTrend -or -not (Test-Path -Path $baselinesRoot)) { return @() }
            . (Join-Path -Path $PSScriptRoot -ChildPath 'Get-BaselineTrend.ps1')
            @(Get-BaselineTrend -BaselinesRoot $baselinesRoot -TenantId $tenantIdForTrend -TenantGuid $tenantGuidForTrend)
        }
        'sharepoint-config'= & $loadCsv '20b-SharePoint-Security-Config.csv'
        'ad-hybrid'        = & $loadCsv '23-Hybrid-Sync.csv'
        'ad-security'      = & $loadCsv '26-AD-Security.csv'
        'license-use'      = & $loadCsv '40-License-Utilization.csv'
        'feature-use'      = & $loadCsv '41-Feature-Adoption.csv'
        'feature-readiness' = & $loadCsv '42-Feature-Readiness.csv'
        'subscriptions'    = & $loadCsv '43-Subscriptions.csv'
        'service-usage'    = & $loadCsv '44-Service-Usage.csv'
        'user-inventory'   = & $loadCsv '27-User-Inventory.csv'
    }

    # ------------------------------------------------------------------
    # 2. Build allCisFindings from all completed collector CSVs
    # ------------------------------------------------------------------
    $allCisFindings = [System.Collections.Generic.List[PSCustomObject]]::new()

    $catalog = [System.Collections.Generic.List[object]]::new()
    foreach ($c in $summary) {
        if ($IncludeReportExtras) {
            $data = @(Read-ReportSource -Folder $AssessmentFolder -Entry $c -Position ($catalog.Count + 1) -Catalog $catalog)
        } else {
            # Failed and Skipped collectors can carry not-evaluated rows for the
            # checks they own (#1049); a collector with no rows has nothing to read.
            if ($c.Status -notin @('Complete', 'Partial', 'Failed', 'Skipped') -or [int]$c.Items -eq 0) { continue }
            $csvFile = Join-Path -Path $AssessmentFolder -ChildPath $c.FileName
            if (-not (Test-Path -Path $csvFile)) { continue }

            $data = Import-Csv -Path $csvFile
        }
        if (-not $data -or @($data).Count -eq 0) { continue }

        $columns = @($data[0].PSObject.Properties.Name)
        if ($columns -notcontains 'CheckId') { continue }

        $ordinal = 0
        foreach ($row in $data) {
            # Count logical CSV records, including non-check rows and multiline fields.
            $ordinal++
            if (-not $row.CheckId -or $row.CheckId -eq '') { continue }
            $baseCheckId = $row.CheckId -replace '\.\d+$', ''
            $entry = if ($controlRegistry.ContainsKey($baseCheckId)) { $controlRegistry[$baseCheckId] } else { $null }
            $fw    = if ($entry) { $entry.frameworks } else { @{} }

            $fwHash = @{}
            foreach ($fwDef in $allFrameworks) {
                $fwData = $fw.($fwDef.frameworkId)
                if ($fwData) {
                    $fwHash[$fwDef.frameworkId] = @{ controlId = $fwData.controlId }
                    if ($fwData.profiles) { $fwHash[$fwDef.frameworkId].profiles = @($fwData.profiles) }
                }
            }

            $finding = [PSCustomObject]@{
                CheckId         = $row.CheckId
                CisControl      = if ($fwHash[$cisFrameworkId]) { $fwHash[$cisFrameworkId].controlId } else { '' }
                Category        = $row.Category
                Setting         = $row.Setting
                CurrentValue    = $row.CurrentValue
                RecommendedValue = $row.RecommendedValue
                Status          = $row.Status
                Remediation     = $row.Remediation
                Section         = $c.Section
                Source          = $c.Collector
                RiskSeverity    = if ($entry) { $entry.riskSeverity } else { 'Medium' }
                ImpactRationale = if ($entry -and $entry.impactRating -and $entry.impactRating.rationale) { $entry.impactRating.rationale } else { '' }
                Frameworks      = $fwHash
                Evidence = $row.Evidence
                ObservedValue = $row.ObservedValue
                ExpectedValue = $row.ExpectedValue
                EvidenceSource = $row.EvidenceSource
                EvidenceTimestamp = $row.EvidenceTimestamp
                CollectionMethod = $row.CollectionMethod
                PermissionRequired = $row.PermissionRequired
                Confidence = $row.Confidence
                Limitations = $row.Limitations
            }
            if ($IncludeReportExtras) {
                $record = [ordered]@{
                    sourceId = $catalog[-1].sourceId
                    ordinal  = $ordinal
                    checkId  = $row.CheckId
                    setting  = $row.Setting
                }
                $finding | Add-Member -NotePropertyName SourceRecord -NotePropertyValue $record
            }
            $allCisFindings.Add($finding)
        }
    }
    if ($IncludeReportExtras) { $sectionData['report-sources'] = $catalog.ToArray() }

    $decisions = Import-AssessmentFolderDecisions -AssessmentFolder $AssessmentFolder -Path $AssessmentDecisionsPath
    Add-AssessmentDecisions -Findings $allCisFindings -Document $decisions
    return [PSCustomObject]@{
        Findings     = $allCisFindings
        SectionData  = $sectionData
        Decisions    = $decisions
        Collection   = Get-AssessmentCollectionState -Summary $summary -Findings $allCisFindings
    }
}

function Export-ReportWorkbook {
    [CmdletBinding()]
    param(
        [string]$AssessmentFolder, [string]$ReportDomainPrefix,
        [string]$AssessmentDecisionsPath, [object[]]$DriftReport, [string[]]$ApplicableFramework
    )

    try {
        $xlsxScript = Join-Path -Path $PSScriptRoot -ChildPath 'Export-ComplianceMatrix.ps1'
        if (Test-Path -Path $xlsxScript) {
            $xlsxParams = @{ AssessmentFolder = $AssessmentFolder; TenantName = $reportDomainPrefix }
            if ($AssessmentDecisionsPath) { $xlsxParams['AssessmentDecisionsPath'] = $AssessmentDecisionsPath }
            if ($DriftReport -and $DriftReport.Count -gt 0) { $xlsxParams['DriftReport'] = $DriftReport }
            if ($ApplicableFramework) { $xlsxParams['ApplicableFramework'] = $ApplicableFramework }
            & $xlsxScript @xlsxParams
        }
    } catch {
        Write-Warning "XLSX compliance matrix export failed: $($_.Exception.Message)"
    }
}

# Keep the original dot-sourced contract for Export-AssessmentReport.ps1.
$reportInputs = @{
    AssessmentFolder = $AssessmentFolder
    ReportDomainPrefix = $reportDomainPrefix
    AssessmentDecisionsPath = $AssessmentDecisionsPath
}
$assembled = Get-ReportSectionData @reportInputs -Summary $summary -ControlRegistry $controlRegistry `
    -AllFrameworks $allFrameworks -CisFrameworkId $cisFrameworkId -TenantData $tenantData `
    -IncludeReportExtras:$IncludeReportExtras -BaselinesRoot $BaselinesRoot
$allCisFindings = $assembled.Findings
$sectionData = $assembled.SectionData
$assessmentDecisions = $assembled.Decisions
$collectionState = $assembled.Collection
if (-not $SkipWorkbook) { Export-ReportWorkbook @reportInputs -DriftReport $DriftReport -ApplicableFramework $ApplicableFramework }
