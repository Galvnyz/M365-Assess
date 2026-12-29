#Requires -Version 7.0
<#
.SYNOPSIS
    Generates an HTML assessment report from M365 assessment output.
.DESCRIPTION
    Reads CSV data from an M365 assessment output folder and produces a self-contained
    HTML report powered by a React single-page application. The report bundles all
    JavaScript, CSS, and data inline — no external files or CDN calls required.

    A companion XLSX compliance matrix is also generated in the same folder.
.PARAMETER AssessmentFolder
    Path to the assessment output folder (e.g., .\M365-Assessment\Assessment_20260306_195618).
    Must contain _Assessment-Summary.csv.
.PARAMETER OutputPath
    Path for the generated HTML report. Defaults to _Assessment-Report_<domain>.html in
    the assessment folder.
.PARAMETER TenantName
    Tenant display name for the report title. Read from Tenant Information CSV if omitted.
.PARAMETER TenantId
    Tenant GUID written to the bridge JSON. Read from Tenant Information CSV when the
    Tenant section ran; otherwise this value is used, then the connected tenant ID
    recorded in the assessment log. Lets runs without the Tenant section (for example
    -Section Compromise) still identify their tenant.
.PARAMETER ReportTheme
    Theme the report opens with until the viewer picks one. Valid values: System
    (default), Neon, Console, Light, HighContrast. System follows the viewer's light or
    dark setting. Neon and Console open dark, Light opens light and HighContrast opens in
    high contrast. With -ReportMode Legacy, System opens as Neon.
.PARAMETER WhiteLabel
    Hides M365-Assess GitHub link and Galvnyz attribution from the report footer.
    The header shows the tenant's company name, with the company logo when the
    assessment folder has one (_Tenant-Logo.png or .jpg).
.PARAMETER LogoPath
    SVG, PNG or JPEG logo (up to 1 MB) to show in the header of a white label report,
    in place of the company name and the tenant's own logo. Requires -WhiteLabel.
.PARAMETER BrandColor
    One to four hex colors for a white label report, such as '#0078D4','#FFB900'. The
    first fills the header, colors links and buttons, and tints the backgrounds. The
    others form a band under the header, and the second colors the Export button. Colors that mean Fail, Warning, Pass or Review stay
    the same. Requires -WhiteLabel.
.PARAMETER OpenReport
    Automatically opens the generated HTML report in the default browser.
.PARAMETER QuickScan
    Marks the report as scoped to a quick scan. Defaults to findings first.
.PARAMETER CompactReport
    Start the report in Findings. With -ReportMode Legacy, produce a lean,
    findings-focused report without the overview, posture, scoring, trend,
    framework, domain and appendix sections. Use -CompactReport:$false to
    override QuickScan.
.PARAMETER ReportMode
    Full (default) embeds approved source records and available workbook and JSON
    exports in the offline HTML. Lightweight keeps those files separate. Both
    contain sensitive findings. Legacy uses the previous renderer for rollback.
.PARAMETER CandidateReport
    Compatibility switch for preview scripts. Used alone it selects Lightweight.
.PARAMETER IncludeReportSources
    Compatibility switch paired with -CandidateReport to select Full.
.PARAMETER DriftReport
    Drift rows from Compare-AssessmentBaseline for the XLSX and HTML report.
.PARAMETER DriftContext
    Optional metadata captured by Compare-AssessmentBaseline -ComparisonContext.
    Without it, the change list is available but per-record matches are unknown.
.PARAMETER InventoryChanges
    What was added, removed or changed in accounts, roles, apps, mailbox access and
    devices, from Compare-InventoryBaseline.
.PARAMETER DriftBaselineLabel
    Baseline label string — retained for downstream compatibility.
.PARAMETER DriftBaselineTimestamp
    Baseline timestamp string — retained for downstream compatibility.
.PARAMETER AssessmentDecisionsPath
    Validated, tenant-scoped JSON sidecar containing accepted risks and manual
    attestations. Raw observations remain unchanged. Export decisions from the
    HTML assessor panel, then pass the file on subsequent runs or regeneration.
.PARAMETER DecisionWarningDays
    Warn about, and mark in the report, decisions that expire within this many days.
    Default 30. Use 0 to turn the early warning off.
.PARAMETER HeadlineFramework
    Framework id(s) that headline the report's Executive Briefing first screen.
    Unknown ids are dropped with a warning (Invoke-M365Assessment validates with
    a hard throw before calling this script). When empty, the React app defaults
    to the newest CIS Microsoft 365 benchmark present (cis-m365-v7, else v6).
.PARAMETER ApplicableFramework
    Framework id(s) that apply to this organization. Open checks that map only to
    other frameworks leave the Briefing and the roadmap and get a list of their own.
    The pass rates still count them. Unknown ids are dropped with a warning.
.EXAMPLE
    PS> .\Common\Export-AssessmentReport.ps1 -AssessmentFolder '.\M365-Assessment\Assessment_20260306_195618'
.NOTES
    Author: Daren9m
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '')]
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$AssessmentFolder,

    [Parameter()]
    [string]$OutputPath,

    [Parameter()]
    [string]$TenantName,

    [Parameter()]
    [string]$TenantId,

    [Parameter()]
    [ValidateSet('System', 'Neon', 'Console', 'Light', 'HighContrast')]
    [string]$ReportTheme = 'System',

    [Parameter()]
    [ValidateSet('Compact', 'Comfort')]
    [string]$ReportDensity = 'Compact',

    [Parameter()]
    [switch]$WhiteLabel,

    [Parameter()]
    [string]$LogoPath,

    [Parameter()]
    [string[]]$BrandColor,

    [Parameter()]
    [switch]$CompactReport,

    [Parameter()]
    [switch]$OpenReport,

    [Parameter()]
    [switch]$QuickScan,

    [Parameter()]
    [switch]$IncludeTrend,

    [Parameter()]
    [AllowEmptyCollection()]
    [PSCustomObject[]]$DriftReport = @(),

    [Parameter()]
    [string]$DriftBaselineLabel = '',

    [Parameter()]
    [string]$DriftBaselineTimestamp = '',

    [Parameter()]
    [AllowEmptyCollection()]
    [string[]]$HeadlineFramework = @(),

    [Parameter()]
    [AllowEmptyCollection()]
    [string[]]$ApplicableFramework = @(),
    [string]$AssessmentDecisionsPath,

    [ValidateRange(0,366)]
    [int]$DecisionWarningDays = 30,

    [ValidateSet('Full','Lightweight','Legacy')]
    [string]$ReportMode = 'Full',

    [Parameter(DontShow)]
    [switch]$CandidateReport,

    [Parameter(DontShow)]
    [hashtable]$DriftContext,

    [Parameter(DontShow)]
    [System.Collections.IDictionary]$InventoryChanges,

    [Parameter(DontShow)]
    [switch]$IncludeReportSources
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent (Split-Path -Parent $PSCommandPath)

# ------------------------------------------------------------------
# Load control registry and framework definitions
# ------------------------------------------------------------------
. (Join-Path -Path $PSScriptRoot -ChildPath 'Import-ControlRegistry.ps1')
$controlsPath    = Join-Path -Path $projectRoot -ChildPath 'controls'
$cisFrameworkId  = 'cis-m365-v6'
$controlRegistry = Import-ControlRegistry -ControlsPath $controlsPath -CisFrameworkId $cisFrameworkId

. (Join-Path -Path $PSScriptRoot -ChildPath 'Import-FrameworkDefinitions.ps1')
$allFrameworks = Import-FrameworkDefinitions -FrameworksPath (Join-Path -Path $projectRoot -ChildPath 'controls/frameworks')

# #963: drop unknown headline framework ids (defence for direct callers --
# Invoke-M365Assessment validates with a hard throw before calling this script).
if ($HeadlineFramework.Count -gt 0) {
    $validHeadlineIds = @($allFrameworks | ForEach-Object { $_.frameworkId })
    $unknownHeadline  = @($HeadlineFramework | Where-Object { $_ -notin $validHeadlineIds })
    if ($unknownHeadline.Count -gt 0) {
        Write-Warning "Ignoring unknown -HeadlineFramework id(s): $($unknownHeadline -join ', ')"
        $HeadlineFramework = @($HeadlineFramework | Where-Object { $_ -in $validHeadlineIds })
    }
}
$unknownApplicable = @($ApplicableFramework | Where-Object { $_ -notin $allFrameworks.frameworkId })
if ($unknownApplicable.Count -gt 0) {
    Write-Warning "Ignoring unknown -ApplicableFramework id(s): $($unknownApplicable -join ', ')"
}
$ApplicableFramework = @($ApplicableFramework | Where-Object { $_ -in $allFrameworks.frameworkId } | Select-Object -Unique)

. (Join-Path -Path $PSScriptRoot -ChildPath 'Import-CmmcHandoff.ps1')
$cmmcHandoff = Import-CmmcHandoff -ControlsPath $controlsPath

# ------------------------------------------------------------------
# Validate input
# ------------------------------------------------------------------
if (-not (Test-Path -Path $AssessmentFolder -PathType Container)) {
    Write-Error "Assessment folder not found: $AssessmentFolder"
    return
}

. (Join-Path $PSScriptRoot 'ReportSources.ps1')
$ReportMode = Resolve-AssessmentReportMode -Arguments $PSBoundParameters
$CandidateReport = $ReportMode -ne 'Legacy'
$IncludeReportSources = $ReportMode -eq 'Full'
. (Join-Path $PSScriptRoot 'TenantLogo.ps1')
if ($LogoPath) { $LogoPath = Resolve-ReportLogo -Path $LogoPath -WhiteLabel:$WhiteLabel -ReportMode $ReportMode }
. (Join-Path $PSScriptRoot 'ReportBrand.ps1')
if ($BrandColor) { $BrandColor = Resolve-ReportBrandColor -Color $BrandColor -WhiteLabel:$WhiteLabel -ReportMode $ReportMode }
$reportRoot = $AssessmentFolder
$stage = $null
$priorManifest = $null
try {
    if ($IncludeReportSources) {
        $reportRoot = (Resolve-Path -LiteralPath $AssessmentFolder -ErrorAction Stop).ProviderPath
        if ($OutputPath -and $OutputPath -notmatch '\.html?$') { throw 'Private report output must be an HTML file.' }
        $summaries = @(Get-ChildItem -LiteralPath $reportRoot -File -Filter '_Assessment-Summary*.csv')
        if ($summaries.Count -ne 1) { throw 'Private reports require one unambiguous assessment summary.' }
        $stage = [IO.Directory]::CreateTempSubdirectory('m365-report-')
        $priorManifest = Initialize-ReportSnapshot -Folder $reportRoot -Stage $stage.FullName -SummaryPath $summaries[0].FullName `
            -TenantId $TenantId -DecisionPath $AssessmentDecisionsPath
        $AssessmentFolder = $stage.FullName
        if ($AssessmentDecisionsPath) { $AssessmentDecisionsPath = Join-Path $AssessmentFolder '_Assessment-Decisions.json' }
    }

    $summaryFiles = @(Get-ChildItem -LiteralPath $AssessmentFolder -File -Filter '_Assessment-Summary*.csv' -ErrorAction SilentlyContinue)
    $summaryPath = if ($summaryFiles.Count) { $summaryFiles[0].FullName } else { Join-Path -Path $AssessmentFolder -ChildPath '_Assessment-Summary.csv' }
    if (-not (Test-Path -Path $summaryPath)) {
        Write-Error "Summary CSV not found: $summaryPath"
        return
    }

    # ------------------------------------------------------------------
    # Load assessment metadata
    # ------------------------------------------------------------------
    $summary = Import-Csv -Path $summaryPath

    $tenantCsv  = Join-Path -Path $AssessmentFolder -ChildPath '01-Tenant-Info.csv'
    $tenantData = if (Test-Path -Path $tenantCsv) { Import-Csv -Path $tenantCsv } else { $null }

    if (-not $TenantName) {
        if ($tenantData -and @($tenantData).Count -gt 0 -and $tenantData[0].PSObject.Properties.Name -contains 'OrgDisplayName') {
            $TenantName = $tenantData[0].OrgDisplayName
        } elseif ($tenantData -and @($tenantData).Count -gt 0 -and $tenantData[0].PSObject.Properties.Name -contains 'DefaultDomain') {
            $TenantName = $tenantData[0].DefaultDomain
        } else {
            $TenantName = 'M365 Tenant'
        }
    }

    # Read domain prefix and version from the assessment log
    $reportDomainPrefix  = ''
    # Regenerating an older report must not give it today's assessment date.
    $assessedAt          = ''
    $assessmentVersion   = (Import-PowerShellDataFile -Path "$PSScriptRoot/../M365-Assess.psd1").ModuleVersion
    $logFile = Get-ChildItem -LiteralPath $AssessmentFolder -Filter '_Assessment-Log*.txt' -ErrorAction SilentlyContinue | Select-Object -First 1
    $logPath = if ($logFile) { $logFile.FullName } else { Join-Path -Path $AssessmentFolder -ChildPath '_Assessment-Log.txt' }
    if (Test-Path -LiteralPath $logPath) {
        $logHead = Get-Content -LiteralPath $logPath -TotalCount 10
        $versionLine = $logHead | Where-Object { $_ -match 'Version:\s+v(.+)' }
        if ($versionLine) { $assessmentVersion = $Matches[1] }
        $domainLine = $logHead | Where-Object { $_ -match 'Domain:\s+(\S+)' }
        if ($domainLine -and $Matches[1]) { $reportDomainPrefix = $Matches[1].Trim() }
        $startedLine = $logHead | Where-Object { $_ -match 'Started:\s+(.+)' }
        if ($startedLine -and $Matches[1]) { $assessedAt = $Matches[1].Trim() }
    }

    if ($IncludeReportSources -and $reportDomainPrefix -and $reportDomainPrefix -notmatch '^[\w.-]+$') {
        throw 'Unsafe domain suffix in the assessment log.'
    }

    # Determine output path
    if (-not $OutputPath) {
        $suffix  = if ($reportDomainPrefix) { "_$reportDomainPrefix" } else { '' }
        $OutputPath = Join-Path -Path $reportRoot -ChildPath "_Assessment-Report$suffix.html"
    }

    # ------------------------------------------------------------------
    # Load section data, build findings list, and export XLSX
    # ------------------------------------------------------------------
    . (Join-Path -Path $PSScriptRoot -ChildPath 'Get-RemediationLane.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath 'Build-ReportData.ps1')
    $sectionOptions = @{ IncludeReportExtras = $CandidateReport }
    if ($IncludeReportSources) {
        $sectionOptions.SkipWorkbook = $true
        $sectionOptions.BaselinesRoot = Join-Path (Split-Path $reportRoot -Parent) 'Baselines'
    }
    . (Join-Path -Path $PSScriptRoot -ChildPath 'Build-SectionHtml.ps1') @sectionOptions
    # $allCisFindings and $sectionData are now set in scope
    foreach ($notice in @(Get-DecisionExpiryWarning -Findings $allCisFindings -WarningDays $DecisionWarningDays)) { Write-Warning $notice }

    # ------------------------------------------------------------------
    # Build REPORT_DATA JSON
    # ------------------------------------------------------------------
    $xlsxName   = if ($reportDomainPrefix) { "_Compliance-Matrix_$reportDomainPrefix.xlsx" } else { '_Compliance-Matrix_tenant.xlsx' }
    $reportTitle = if ($TenantName -ne 'M365 Tenant') { "$TenantName — M365 Security Assessment" } else { 'M365 Security Assessment' }

    # #812: load the deficit map written by Test-GraphPermissions / Test-GraphAppRolePermissions.
    # Hashtable[]/PSCustomObject is fine -- Build-ReportDataJson just passes it through.
    $permissionDeficits = $null
    $deficitPath = Join-Path -Path $AssessmentFolder -ChildPath '_PermissionDeficits.json'
    if (Test-Path -Path $deficitPath) {
        try {
            $permissionDeficits = Get-Content -Path $deficitPath -Raw | ConvertFrom-Json
        } catch {
            Write-Warning "Could not parse $deficitPath -- skipping Permissions panel data: $($_.Exception.Message)"
        }
    }

    $reportJsonParams = @{
        Collection         = $collectionState
        AssessmentDecisions = $assessmentDecisions
        AllFindings        = $allCisFindings
        SectionData        = $sectionData
        RegistryData       = $controlRegistry
        WhiteLabel         = $WhiteLabel
        XlsxFileName       = $xlsxName
        FrameworkDefs      = $allFrameworks
        CmmcHandoff        = $cmmcHandoff
        IncludeTrend       = $IncludeTrend
        PermissionDeficits = $permissionDeficits
        HeadlineFrameworks = $HeadlineFramework
        ApplicableFrameworks = $ApplicableFramework
        AssessedAt         = $assessedAt
    }
    # Both renderers read these: the legacy report drops its overview sections
    # in compact mode, and the default report starts in Findings.
    $reportJsonParams['CompactReport'] = [bool]$CompactReport -or ($QuickScan -and -not $PSBoundParameters.ContainsKey('CompactReport'))
    $reportJsonParams['QuickScan'] = [bool]$QuickScan
    if ($CandidateReport) {
        $reportJsonParams['IncludeReportExtras'] = $true
        if ($WhiteLabel) {
            if ($LogoPath) { $reportJsonParams['ReportLogo'] = ConvertTo-LogoDataUri -Path $LogoPath }
            else { $reportJsonParams['TenantLogo'] = "$(Get-TenantLogoDataUri -AssessmentFolder $AssessmentFolder)" }
        }
        if ($DriftBaselineLabel -or $DriftBaselineTimestamp -or $DriftReport.Count -or $null -ne $DriftContext) {
            # Preserve workbook order, including prior-only rows and decision changes.
            # Pass no local paths, raw baseline manifests or unrelated sidecar properties.
            $reportJsonParams['ReportDrift'] = @{
                label = $DriftBaselineLabel
                timestamp = $DriftBaselineTimestamp
                mode = if ($DriftContext.mode) { $DriftContext.mode } else { 'provided' }
                previousRegistryVersion = $DriftContext.previousRegistryVersion
                currentRegistryVersion = $DriftContext.currentRegistryVersion
                previousVersion = $DriftContext.previousVersion
                currentVersion = $DriftContext.currentVersion
                incomplete = [bool]($DriftContext.incomplete -or $collectionState.state -eq 'Incomplete')
                unsupported = $DriftContext.unsupported
                sectionsNotCompared = @($DriftContext.sectionsNotCompared | Where-Object { $null -ne $_ })
                matches = @($DriftContext.matches | Where-Object { $null -ne $_ })
                changes = @($DriftReport | Select-Object CheckId, Setting, Section, Category, ChangeType,
                    PreviousStatus, CurrentStatus, PreviousValue, CurrentValue, Note)
            }
            if ($InventoryChanges) { $reportJsonParams['InventoryChanges'] = $InventoryChanges }
        }
    }
    # ------------------------------------------------------------------
    # Write bridge JSON for M365-Remediate integration
    # ------------------------------------------------------------------
    . (Join-Path -Path $PSScriptRoot -ChildPath 'Export-AssessmentBridgeJson.ps1')

    # Tenant ID: the Tenant section's CSV when it ran, then the caller's value (the
    # orchestrator passes the connected tenant), then the ID the orchestrator logged at
    # connect time. A run without the Tenant section must still produce the bridge (#1061).
    $tenantIdValue = if ($tenantData -and @($tenantData).Count -gt 0 -and $tenantData[0].PSObject.Properties.Name -contains 'TenantId') {
        "$($tenantData[0].TenantId)"
    } else { '' }
    if (-not $tenantIdValue -and $TenantId) { $tenantIdValue = $TenantId }
    if (-not $tenantIdValue -and (Test-Path -LiteralPath $logPath)) {
        $connectedLine = Select-String -LiteralPath $logPath -Pattern 'Connected tenant:.*\[ID:\s*([0-9a-fA-F-]{36})\]' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($connectedLine) { $tenantIdValue = $connectedLine.Matches[0].Groups[1].Value }
    }
    if (-not $tenantIdValue -and $priorManifest -and ($priorManifest.tenantId -as [guid])) {
        $tenantIdValue = [string]$priorManifest.tenantId
    }
    if ($IncludeReportSources -and $assessmentDecisions -and
        (-not $tenantIdValue -or $assessmentDecisions.tenantId -ne $tenantIdValue)) {
        throw 'The private assessment decisions could not be verified against the run tenant.'
    }
    if (-not $tenantIdValue) {
        Write-Warning 'Bridge JSON has no tenant ID: the Tenant section did not run and no connected tenant ID was recorded. tenantId is written as null.'
    }

    $registryVersionValue = ''
    $registryJsonPath = Join-Path -Path $projectRoot -ChildPath 'controls/registry.json'
    if (Test-Path -Path $registryJsonPath) {
        try {
            $regMeta = Get-Content -Path $registryJsonPath -Raw | ConvertFrom-Json
            $registryVersionValue = if ($regMeta.dataVersion) { $regMeta.dataVersion } else { $regMeta.schemaVersion }
        } catch { Write-Verbose "Could not read registry version: $_" }
    }

    $bridgeSuffix = if ($reportDomainPrefix) { "_$reportDomainPrefix" } else { '' }
    $bridgeName = "_Assessment$bridgeSuffix.json"
    $bridgeOptions = @{
        Collection = $collectionState
        AssessmentDecisions = $assessmentDecisions
        AllFindings = $allCisFindings
        RegistryData = $controlRegistry
        TenantId = $tenantIdValue
        TenantName = $TenantName
        AssessedAt = $assessedAt
        AssessmentVersion = $assessmentVersion
        RegistryVersion = $registryVersionValue
    }

    if ($CandidateReport) {
        if (!$IncludeReportSources) { $reportTitle = "Lightweight · $reportTitle" }
        $reportRun = @{
            toolVersion = $assessmentVersion
            registryDataVersion = $registryVersionValue
            generatedAtUtc = [datetime]::UtcNow.ToString('o')
            includeReportSources = [bool]$IncludeReportSources
            decisionWarningDays = $DecisionWarningDays
        }
        # The original summary closes collection after the SharePoint scan.
        # Its UTC timestamp survives replay, unlike the time this HTML is built.
        if ($summaryFiles.Count -eq 1) {
            $header = Get-Content -LiteralPath $summaryPath -TotalCount 1
            $collectedAt = [datetime]::MinValue
            if ($header -cmatch '^# M365-Assess v\d+(?:\.\d+){1,3} -- generated (\S+\dZ)$' -and
                [datetime]::TryParseExact($Matches[1], 'yyyy-MM-ddTHH:mm:ss.FFFFFFFZ', [cultureinfo]::InvariantCulture,
                    [Globalization.DateTimeStyles]::AdjustToUniversal, [ref]$collectedAt) -and $collectedAt -le [datetime]::UtcNow) {
                $reportRun.collectedAtUtc = $collectedAt.ToString('o')
            }
        }
        if ($tenantIdValue) { $reportRun.tenantId = $tenantIdValue }
        $reportJsonParams['ReportRun'] = $reportRun
    }
    if ($IncludeReportSources) {
        $defaultDomain = if ($tenantData) { $tenantData[0].DefaultDomain } else { '' }
        if ($TenantId -and $tenantIdValue -and $TenantId -ne $tenantIdValue -and $defaultDomain -ne $TenantId) {
            throw 'Collected identity does not match the requested tenant.'
        }
        if ($priorManifest) {
            if ($tenantIdValue -and $priorManifest.tenantId -ne $tenantIdValue -and
                $priorManifest.tenantId -ne $defaultDomain) {
                throw 'Collected identity does not match the provenance tenant.'
            }
            $reportRun.environment = $priorManifest.environment
            $reportRun.durationSeconds = $priorManifest.durationSeconds
            $reportRun.regenerated = $true
        }
        Write-Warning 'Full HTML contains sensitive records and exports. Restrict access or use -ReportMode Lightweight to keep source files separate.'
        Add-PrivateReportRows -Stage $AssessmentFolder -Sources $sectionData['report-sources']
        $workbookTenant = if ($reportDomainPrefix) { $reportDomainPrefix } else { 'tenant' }
        $workbook = New-ReportAttachment -Kind workbook -Stage $AssessmentFolder -Folder $reportRoot -FileName $xlsxName -Generate {
            & (Join-Path $PSScriptRoot 'Export-ComplianceMatrix.ps1') -AssessmentFolder $AssessmentFolder `
                -TenantName $workbookTenant -AssessmentDecisionsPath $AssessmentDecisionsPath -DriftReport $DriftReport `
                -ApplicableFramework $ApplicableFramework -Quiet
        }
        if ($workbook.availability -ne 'Available') { $reportJsonParams['XlsxFileName'] = '' }
        else { Write-Host "  Compliance matrix exported: $(Join-Path -Path $reportRoot -ChildPath $xlsxName)" -ForegroundColor Green }
        $bridge = New-ReportAttachment -Kind bridge -Stage $AssessmentFolder -Folder $reportRoot -FileName $bridgeName `
            -TenantId $tenantIdValue -FindingCount $allCisFindings.Count -Generate {
                param($Target)
                Export-AssessmentBridgeJson @bridgeOptions -OutputPath $Target
            }
        $reportJsonParams['ReportArtifacts'] = @($workbook, $bridge)
    }

    $reportJson = Build-ReportDataJson @reportJsonParams

    # ------------------------------------------------------------------
    # Assemble HTML and write output
    # ------------------------------------------------------------------
    . (Join-Path -Path $PSScriptRoot -ChildPath 'Get-ReportTemplate.ps1')

    # The original renderer has no system mode, so it keeps opening in Neon.
    $systemMode = if ($CandidateReport) { 'system' } else { 'dark' }
    $themeDefaults = @{
        'System'        = @{ Theme = 'neon';          Mode = $systemMode }
        'Neon'          = @{ Theme = 'neon';          Mode = 'dark'  }
        'Console'       = @{ Theme = 'console';       Mode = 'dark'  }
        'Light'         = @{ Theme = 'saas';          Mode = 'light' }
        'HighContrast'  = @{ Theme = 'high-contrast'; Mode = 'dark'  }
    }
    $htmlTheme = $themeDefaults[$ReportTheme]
    $html = Get-ReportTemplate `
        -ReportDataJson  $reportJson `
        -ReportTitle     $reportTitle `
        -DefaultTheme    $htmlTheme.Theme `
        -BrandColor      $BrandColor `
        -DefaultMode     $htmlTheme.Mode `
        -DefaultDensity  ($ReportDensity.ToLowerInvariant()) `
        -Candidate:$CandidateReport `
        -WhiteLabel:$WhiteLabel

    if ($IncludeReportSources) {
        Write-PrivateReportFile -OutputPath $OutputPath -Html $html
    } else {
        Set-Content -Path $OutputPath -Value $html -Encoding UTF8
    }
    Write-Output "HTML report generated: $OutputPath"

    if (-not $IncludeReportSources) {
        $bridgePath = Join-Path -Path $AssessmentFolder -ChildPath $bridgeName
        try {
            $written = Export-AssessmentBridgeJson @bridgeOptions -OutputPath $bridgePath
            Write-Output "Bridge JSON written: $written"
        } catch {
            Write-Warning "Bridge JSON export failed: $($_.Exception.Message)"
        }
    }
} finally {
    $AssessmentFolder = $reportRoot
    if ($stage -and $stage.Name.StartsWith('m365-report-') -and
        $stage.Parent.FullName -eq [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetTempPath())) {
        $stage.Delete($true)
    }
}

if ($OpenReport) {
    Start-Process -FilePath $OutputPath
}
