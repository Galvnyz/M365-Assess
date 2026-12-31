# Issue #715: dot-source the lane helper so callers (Export-AssessmentReport and
# Pester tests alike) don't have to know about it. Idempotent — re-sourcing the
# function on each load is harmless.
. (Join-Path -Path $PSScriptRoot -ChildPath 'Get-RemediationLane.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath 'Get-RemediationOrder.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath 'Resolve-FrameworkScope.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath 'Resolve-SetupStep.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath 'Resolve-MicrosoftAnswer.ps1')

function Get-CheckDomain {
    <#
    .SYNOPSIS
        Maps a base CheckId prefix to the React report domain label.
    #>
    param([string]$CheckId)
    switch -Wildcard ($CheckId) {
        'CA-*'           { return 'Conditional Access' }
        'ENTRA-ENTAPP-*' { return 'Enterprise Apps' }
        'ENTRA-*'        { return 'Entra ID' }
        'EXO-*'          { return 'Exchange Online' }
        'DNS-*'          { return 'Exchange Online' }
        'INTUNE-*'       { return 'Intune' }
        'DEFENDER-*'     { return 'Defender' }
        'SPO-*'          { return 'SharePoint & OneDrive' }
        'TEAMS-*'        { return 'Teams' }
        'PURVIEW-*'      { return 'Purview / Compliance' }
        'DLP-*'          { return 'Purview / Compliance' }
        'COMPLIANCE-*'   { return 'Purview / Compliance' }
        'POWERBI-*'      { return 'Power BI' }
        'PBI-*'          { return 'Power BI' }
        'PP-*'           { return 'Power Platform' }
        'FORMS-*'        { return 'Forms' }
        'AD-*'           { return 'Active Directory' }
        'AZ-*'           { return 'Azure' }
        'SOC2-*'         { return 'SOC 2' }
        'VO-*'           { return 'Value Opportunity' }
        'IOC-*'          { return 'Compromise Indicators' }
        default          { return 'Other' }
    }
}

function Build-ReportDataJson {
    <#
    .SYNOPSIS
        Transforms M365-Assess collector output into the window.REPORT_DATA JSON for the React report.
    .DESCRIPTION
        Accepts pre-loaded assessment data and produces a JavaScript assignment statement
        (window.REPORT_DATA = {...};) safe for inline embedding in an HTML <script> block.
        HTML characters in JSON strings are Unicode-escaped for safe script embedding.
    .PARAMETER AllFindings
        Array of enriched security-config check rows (output of Build-SectionHtml.ps1's
        $allCisFindings). Each row must have: CheckId, Category, Setting, CurrentValue,
        RecommendedValue (or Recommended), Status, Remediation, Section.
        Rows with RiskSeverity and Frameworks fields are used directly; missing fields
        fall back to $RegistryData lookup.
    .PARAMETER SectionData
        Hashtable of pre-loaded section data keyed by: 'tenant', 'users', 'score', 'score-items', 'mfa',
        'admin-roles', 'licenses', 'dns', 'ca'. Values are arrays of PSCustomObjects or
        Import-Csv rows. Missing keys produce empty arrays in the output.
    .PARAMETER RegistryData
        Control registry hashtable (output of Import-ControlRegistry). Used for
        riskSeverity and frameworks fallback when AllFindings rows lack those fields.
    .PARAMETER WhiteLabel
        When set, REPORT_DATA.whiteLabel is true — the React app hides Galvnyz attribution.
    .PARAMETER TenantLogo
        Company logo as a PNG or JPEG data URI. Emitted as REPORT_DATA.tenantLogo for
        white label reports only.
    .PARAMETER ReportLogo
        Logo supplied with -LogoPath, as a data URI. Emitted as REPORT_DATA.reportLogo
        for white label reports only. The header shows it instead of the company name.
    .PARAMETER FrameworkDefs
        Array of framework definition hashtables from Import-FrameworkDefinitions.
        Produces REPORT_DATA.frameworks as [{id, full}] for the React FrameworkQuilt
        component. When omitted, frameworks is an empty array and the React app falls
        back to its own hardcoded list.
    .PARAMETER XlsxFileName
        Relative filename of the companion XLSX (e.g., "MyClient_Assessment-Report.xlsx").
        Embedded as REPORT_DATA.xlsxFileName for the download anchor in the report.
    .PARAMETER HeadlineFrameworks
        Framework id(s) that headline the Executive Briefing first screen. Emitted
        verbatim as REPORT_DATA.headlineFrameworks; validation happens upstream.
        The React app owns the cis-m365-v6 default so data files generated without
        this parameter render identically to pre-#963 reports.
    .PARAMETER ApplicableFrameworks
        Framework id(s) that apply to the organization (#1468). Emitted as
        REPORT_DATA.applicableFrameworks, and each finding that maps only to other
        ones gets otherFrameworksOnly. Without it, neither field is present.
    .PARAMETER AssessedAt
        Assessment run timestamp (from the assessment log's Started line), shown on
        the Executive Briefing header as REPORT_DATA.assessedAt.
    .PARAMETER IncludeReportExtras
        Emit optional versioned metadata and exact record links for the candidate.
        The source catalog is collected by Build-SectionHtml -IncludeReportExtras.
    .PARAMETER ReportRun
        Additional generation metadata for the candidate.
    .PARAMETER ReportArtifacts
        Private workbook and bridge attachment results from isolated staging.
    .PARAMETER ReportDrift
        Optional baseline comparison for the candidate report, independent of aggregate trend display.
    .PARAMETER InventoryChanges
        Optional comparison of accounts, roles, apps, mailbox access and devices with the baseline.
    .PARAMETER CompactReport
        Whether to render the compact, findings-focused report. Omitted when unspecified.
    .PARAMETER QuickScan
        Whether the assessment was a quick scan. Omitted when unspecified.
    .EXAMPLE
        $json = Build-ReportDataJson -AllFindings $allCisFindings -SectionData $sectionData `
            -RegistryData $controlRegistry -FrameworkDefs $allFrameworks `
            -XlsxFileName 'Contoso_Assessment-Report.xlsx'
        Get-ReportTemplate -ReportDataJson $json -ReportTitle 'M365 Assessment'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter()]
        [AllowEmptyCollection()]
        [PSCustomObject[]]$AllFindings = @(),

        [Parameter()]
        [hashtable]$SectionData = @{},

        [Parameter()]
        [hashtable]$RegistryData = @{},

        [Parameter()]
        [switch]$WhiteLabel,

        [Parameter()]
        [string]$TenantLogo = '',

        [Parameter()]
        [string]$ReportLogo = '',

        [Parameter()]
        [AllowEmptyCollection()]
        [hashtable[]]$FrameworkDefs = @(),

        [Parameter()]
        [string]$XlsxFileName = '',

        [Parameter()]
        [hashtable]$CmmcHandoff = $null,

        [Parameter()]
        [switch]$IncludeTrend,

        # #812 -- per-section app-role / scope deficits surfaced on the React
        # Permissions panel. Loaded from <AssessmentFolder>/_PermissionDeficits.json
        # by Export-AssessmentReport when present.
        [Parameter()]
        [object]$PermissionDeficits = $null,

        # #963 -- Executive Briefing headline framework id(s) + run timestamp.
        [Parameter()]
        [AllowEmptyCollection()]
        [string[]]$HeadlineFrameworks = @(),

        [Parameter()]
        [AllowEmptyCollection()]
        [string[]]$ApplicableFrameworks = @(),

        [Parameter()]
        [string]$AssessedAt = '',
        [object]$Collection = $null,
        [object]$AssessmentDecisions = $null,
        [switch]$IncludeReportExtras,
        [switch]$CompactReport,
        [switch]$QuickScan,
        [hashtable]$ReportDrift,
        [System.Collections.IDictionary]$InventoryChanges,
        [hashtable]$ReportRun,
        [object[]]$ReportArtifacts
    )

    # ------------------------------------------------------------------
    # 1. Map findings → REPORT_DATA.findings shape
    # ------------------------------------------------------------------
    $findings = [System.Collections.Generic.List[PSCustomObject]]::new()
    # Compromise indicators (IOC-*) are hunt results, not posture checks. They
    # are emitted as REPORT_DATA.indicators so that nothing built on .findings
    # (scores, domain and framework rollups, roadmap) counts them.
    $indicators = [System.Collections.Generic.List[PSCustomObject]]::new()

    $recordLinks = [System.Collections.Generic.List[object]]::new()

    $fixOrder = Get-RemediationOrder -Row $AllFindings
    # #1465: the setup step that an unread check waits on. Only the full report shows it.
    $setupSteps = @(if ($IncludeReportExtras) { Get-SetupStep })
    $waitingSteps = [ordered]@{}

    foreach ($f in $AllFindings) {
        $baseCheckId = $f.CheckId -replace '\.\d+$', ''
        $regEntry    = if ($RegistryData.ContainsKey($baseCheckId)) { $RegistryData[$baseCheckId] } else { $null }

        $severity = if ($f.PSObject.Properties['RiskSeverity'] -and $f.RiskSeverity) {
            $f.RiskSeverity.ToLower()
        } elseif ($regEntry -and $regEntry.riskSeverity) {
            $regEntry.riskSeverity.ToLower()
        } else {
            'medium'
        }

        # frameworks — array of IDs for React filtering/display
        # Source may be a hashtable (from Build-SectionHtml) or PSCustomObject (from ConvertFrom-Json)
        $fwSource = if ($f.PSObject.Properties['Frameworks'] -and $f.Frameworks) { $f.Frameworks }
                    elseif ($regEntry -and $regEntry.frameworks)                  { $regEntry.frameworks }
                    else                                                           { $null }
        $frameworks = if ($fwSource -is [hashtable])  { [string[]]($fwSource.Keys) }
                      elseif ($fwSource)               { [string[]]($fwSource.PSObject.Properties.Name) }
                      else                             { [string[]]@() }

        # fwMeta — per-framework { controlId, profiles } for Control # column and L1/L2/E3/E5 breakdown
        $fwMeta = [ordered]@{}
        if ($fwSource -is [hashtable]) {
            foreach ($fwId in $fwSource.Keys) {
                $ent = $fwSource[$fwId]
                $cid = if ($ent -is [hashtable] -and $ent.ContainsKey('controlId')) { [string]$ent['controlId'] }
                       elseif ($ent -and $ent.PSObject.Properties['controlId'])      { [string]$ent.controlId }
                       else                                                            { '' }
                $prf = @(if ($ent -is [hashtable] -and $ent.ContainsKey('profiles'))  { @($ent['profiles']) }
                       elseif ($ent -and $ent.PSObject.Properties['profiles'])       { @($ent.profiles) }
                       else                                                            { @() })
                $fwMeta[$fwId] = [ordered]@{ controlId = $cid; profiles = @($prf | Where-Object { $null -ne $_ }) }
            }
        } elseif ($fwSource) {
            foreach ($prop in $fwSource.PSObject.Properties) {
                $ent = $prop.Value
                $cid = if ($ent -and $ent.PSObject.Properties['controlId']) { [string]$ent.controlId } else { '' }
                $prf = @(if ($ent -and $ent.PSObject.Properties['profiles'])  { @($ent.profiles) } else { @() })
                $fwMeta[$prop.Name] = [ordered]@{ controlId = $cid; profiles = @($prf | Where-Object { $null -ne $_ }) }
            }
        }

        $recommended = if ($f.PSObject.Properties['RecommendedValue']) { $f.RecommendedValue }
                       elseif ($f.PSObject.Properties['Recommended'])   { $f.Recommended }
                       else                                              { '' }

        $references = if ($regEntry -and $regEntry.references -and $regEntry.references.Count -gt 0) {
                         # The report turns these into links, so only a web address gets through.
                         @($regEntry.references | Where-Object { [string]$_.url -match '^https://[^\s\\<>"]+$' } | Select-Object url, title)
                     } else { @() }
        $impact     = if ($regEntry) { $regEntry.impact }    else { $null }
        $rationale  = if ($regEntry) { $regEntry.rationale } else { $null }
        # Checks without a narrative rationale (the compromise indicators among
        # them) still carry a one-line reason in impactRating; use it so the
        # report can say why a result matters.
        if (-not $rationale -and $regEntry -and $regEntry.impactRating -and $regEntry.impactRating.rationale) {
            $rationale = [string]$regEntry.impactRating.rationale
        }
        # D1 #785 -- structured evidence schema. Emit a typed object so the React
        # appendix can render a per-field table; preserve legacy free-form Evidence
        # blob under .raw for backwards compat with collectors that haven't migrated.
        $evidence = $null
        $hasStructured = $false
        $structured = [ordered]@{}
        foreach ($field in @('ObservedValue','ExpectedValue','EvidenceSource','EvidenceTimestamp','CollectionMethod','PermissionRequired','Confidence','Limitations')) {
            if ($f.PSObject.Properties[$field]) {
                $val = $f.$field
                $isEmpty = ($null -eq $val) -or ($val -is [string] -and [string]::IsNullOrWhiteSpace($val))
                if (-not $isEmpty) {
                    $structured[([char]::ToLower($field[0])) + $field.Substring(1)] = $val
                    $hasStructured = $true
                }
            }
        }
        $rawEvidence = if ($f.PSObject.Properties['Evidence'] -and $null -ne $f.Evidence) {
                           $f.Evidence | ConvertTo-Json -Depth 5 -Compress
                       } else { $null }
        if ($hasStructured -or $rawEvidence) {
            $evidence = [ordered]@{}
            foreach ($k in $structured.Keys) { $evidence[$k] = $structured[$k] }
            if ($rawEvidence) { $evidence['raw'] = $rawEvidence }
        }

        $effort = if ($regEntry) { $e = if ($regEntry -is [hashtable]) { $regEntry['effort'] } else { $regEntry.effort }; if ($e) { $e } else { 'medium' } } else { 'medium' }

        # Issue #715: precompute the remediation lane so the HTML report and the
        # XLSX export agree without recomputing the bucketing rules in two places.
        $lane = Get-RemediationLane -Status $f.Status -Severity $severity -Effort $effort

        $isIndicator = ($baseCheckId -like 'IOC-*') -or [bool]($regEntry -and $regEntry.collector -eq 'CompromiseHunt')
        # #1467: a fix that is unsafe before another one says so first.
        $fixFirst = if ($f.Status -in 'Fail', 'Warning', 'Review') { $fixOrder[$baseCheckId] }
        # Plain assignment, not an if-expression: an empty List sent through the
        # pipeline is enumerated to $null.
        $targetList = $findings
        if ($isIndicator) { $targetList = $indicators }
        if ($IncludeReportExtras -and $f.PSObject.Properties['SourceRecord'] -and $f.SourceRecord) {
            # Record before the append. Each target array has its own zero-based index.
            $record = $f.SourceRecord
            $recordLinks.Add([ordered]@{
                kind     = if ($isIndicator) { 'indicators' } else { 'findings' }
                index    = $targetList.Count
                sourceId = $record.sourceId
                ordinal  = $record.ordinal
                checkId  = $record.checkId
                setting  = $record.setting
            })
        }
        $reportRow = [PSCustomObject]@{
            checkId      = $f.CheckId
            status       = $f.Status
            decision     = $f.Decision
            actionable   = if ($f.PSObject.Properties['Actionable']) { [bool]$f.Actionable } else { $f.Status -in @('Fail','Warning','Review') }
            severity     = $severity
            domain       = Get-CheckDomain -CheckId $baseCheckId
            # #968: flag the curated "Critical exposure" check set so the React report
            # can render its dedicated section. Derived from the registry collector;
            # both the legacy and renamed ids are accepted so the upstream CheckID
            # collector rename (StrykerReadiness -> CriticalExposure) needs no report change.
            criticalExposure = [bool]($regEntry -and $regEntry.collector -in @('StrykerReadiness', 'CriticalExposure'))
            section      = $f.Section
            category     = $f.Category
            setting      = $f.Setting
            current      = $f.CurrentValue
            recommended  = $recommended
            remediation  = Add-RemediationOrderNote -Remediation $f.Remediation -First $fixFirst
            effort       = $effort
            lane         = $lane
            frameworks   = @($frameworks | Where-Object { $null -ne $_ })
            fwMeta       = $fwMeta
            intentDesign    = [bool]($f.PSObject.Properties['IntentDesign'] -and $f.IntentDesign)
            intentRationale = if ($f.PSObject.Properties['ImpactRationale'] -and $f.ImpactRationale) { [string]$f.ImpactRationale } else { $null }
            references   = @($references | Where-Object { $null -ne $_ })
            impact       = $impact
            rationale    = $rationale
            evidence     = $evidence
        }
        if ($fixFirst) {
            $reportRow | Add-Member -NotePropertyName fixFirst -NotePropertyValue ([ordered]@{ checkId = $fixFirst.CheckId; setting = $fixFirst.Setting; reason = $fixFirst.Reason })
        }
        if (-not $isIndicator -and (Test-OtherFrameworkOnly -CheckId $f.CheckId -Severity $severity -Framework $reportRow.frameworks -Applicable $ApplicableFrameworks)) {
            $reportRow | Add-Member -NotePropertyName otherFrameworksOnly -NotePropertyValue $true
        }
        $setupStep = if ($setupSteps.Count) { Resolve-SetupStep -Row $f -Step $setupSteps }
        if ($setupStep) {
            $reportRow | Add-Member -NotePropertyName setupStep -NotePropertyValue $setupStep.id
            $waitingSteps[$setupStep.id] = $setupStep | Select-Object id, title, action, command, role
        }
        $targetList.Add($reportRow)
    }
    foreach ($waiting in @($findings | Where-Object { $_.fixFirst })) {
        foreach ($first in @($findings | Where-Object { $_.actionable -and ($_.checkId -replace '\.\d+$', '') -eq $waiting.fixFirst.checkId })) {
            $waiting.lane = Get-OrderedLane -Lane $waiting.lane -FirstLane $first.lane
        }
    }

    # ------------------------------------------------------------------
    # 2. Compute domainStats
    # ------------------------------------------------------------------
    $domainStats = [ordered]@{}
    foreach ($finding in $findings) {
        $d = $finding.domain
        if (-not $domainStats.Contains($d)) {
            $domainStats[$d] = [ordered]@{
                pass=0; warn=0; fail=0; review=0; info=0
                skipped=0; unknown=0; notApplicable=0; notLicensed=0; total=0
            }
        }
        $domainStats[$d].total++
        switch ($finding.status) {
            'Pass'    { $domainStats[$d].pass++   }
            'Warning' { $domainStats[$d].warn++   }
            'Fail'    { $domainStats[$d].fail++   }
            'Review'  { $domainStats[$d].review++ }
            'Info'    { $domainStats[$d].info++   }
            'Skipped'       { $domainStats[$d].skipped++       }
            'Unknown'       { $domainStats[$d].unknown++       }
            'NotApplicable' { $domainStats[$d].notApplicable++ }
            'NotLicensed'   { $domainStats[$d].notLicensed++   }
        }
    }

    # ------------------------------------------------------------------
    # 3. Compute mfaStats
    # ------------------------------------------------------------------
    $mfaAllRows = @(if ($SectionData.ContainsKey('mfa')) { @($SectionData['mfa']) } else { @() })
    # Entra can't tell a Bookings scheduling mailbox from a person. The mailbox inventory,
    # when the run has one, can (#1318). Rows are copied so the caller's data stays as collected.
    $bookings = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($mailbox in @(if ($SectionData.ContainsKey('mailboxes')) { $SectionData['mailboxes'] })) {
        if ($mailbox.RecipientTypeDetails -ne 'SchedulingMailbox') { continue }
        foreach ($name in $mailbox.UserPrincipalName, $mailbox.PrimarySmtpAddress) { if ($name) { [void]$bookings.Add([string]$name) } }
    }
    if ($bookings.Count) {
        $mfaAllRows = @($mfaAllRows | ForEach-Object {
            if ($_.MfaScope -eq 'Excluded' -or -not $bookings.Contains([string]$_.UserPrincipalName)) { return $_ }
            $_ | Select-Object -Property *, @{ Name = 'MfaScope'; Expression = { 'Excluded' } }, @{ Name = 'MfaScopeReason'; Expression = { 'Bookings scheduling mailbox' } } -ExcludeProperty MfaScope, MfaScopeReason
        })
    }
    # Accounts that cannot complete MFA (directory sync, Exchange system mailboxes, disabled if Graph returns them)
    # stay in the CSV but are left out of every coverage figure. Rows from older runs carry no MfaScope
    # column and count as in scope.
    $mfaExcludedRows = @($mfaAllRows | Where-Object { $_.MfaScope -eq 'Excluded' })
    $mfaRows = @($mfaAllRows | Where-Object { $_.MfaScope -ne 'Excluded' })
    # One readable string (e.g. 'Directory sync account: 1; Disabled account: 12') so
    # every report view can print it as a plain field.
    $mfaExcludedReasons = (@($mfaExcludedRows | Group-Object -Property MfaScopeReason | Sort-Object -Property Name) | ForEach-Object {
        $reason = if ($_.Name) { $_.Name } else { 'Not MFA capable' }
        "${reason}: $($_.Count)"
    }) -join '; '

    # A user counts as having MFA only when Entra reports them MFA capable: a strong
    # method registered AND allowed by the authentication methods policy. A user whose
    # only registered methods the policy blocks (isMfaCapable false) counts as None,
    # whatever MfaStrength says. A missing flag (older runs) falls back to MfaStrength.
    $mfaEffective = @($mfaRows | ForEach-Object {
        $capable = [string]$_.IsMfaCapable
        $strength = if ($capable -eq 'False') { 'None' } elseif ($_.MfaStrength) { [string]$_.MfaStrength } else { 'None' }
        [pscustomobject]@{
            Strength           = $strength
            IsAdmin            = ($_.IsAdmin -eq 'True' -or $_.IsAdmin -eq $true)
            NotCapable         = ($capable -eq 'False' -and $_.MfaStrength -and $_.MfaStrength -ne 'None')
        }
    })

    $mfaStats = [ordered]@{
        phishResistant   = @($mfaEffective | Where-Object { $_.Strength -eq 'Phishing-Resistant' }).Count
        standard         = @($mfaEffective | Where-Object { $_.Strength -eq 'Standard' }).Count
        weak             = @($mfaEffective | Where-Object { $_.Strength -eq 'Weak' }).Count
        none             = @($mfaEffective | Where-Object { $_.Strength -eq 'None' }).Count
        total            = $mfaRows.Count
        admins           = @($mfaEffective | Where-Object { $_.IsAdmin }).Count
        adminsWithoutMfa = @($mfaEffective | Where-Object { $_.IsAdmin -and $_.Strength -eq 'None' }).Count
        # Registered a method that the policy no longer allows; already counted in none.
        registeredNotCapable = @($mfaEffective | Where-Object { $_.NotCapable }).Count
        excluded         = $mfaExcludedRows.Count
        excludedReasons  = $mfaExcludedReasons
    }

    # ------------------------------------------------------------------
    # 4. Assemble REPORT_DATA
    # ------------------------------------------------------------------
    $get = { param($key) if ($SectionData.ContainsKey($key)) { @($SectionData[$key]) } else { @() } }

    $tenantRows    = & $get 'tenant'
    $usersRows     = & $get 'users'
    $scoreRows     = & $get 'score'
    $licenseRows   = & $get 'licenses'
    $dnsRows       = & $get 'dns'
    $caRows        = & $get 'ca'
    $adminRoleRows = & $get 'admin-roles'

    # Issue #751: surface the framework's native taxonomy (groupBy + groupLabel +
    # groups map) so the React FrameworkQuilt can render per-framework
    # section/family rows. Import-FrameworkDefinitions promotes these to
    # top-level on the framework hashtable, including aliasing legacy field
    # names (sections / controls / families / etc.) to 'groups'.
    $frameworkList = @($FrameworkDefs | ForEach-Object {
        $entry = @{ id = $_['frameworkId']; full = $_['label']; desc = $_['description']; url = $_['homepageUrl'] }
        if ($_.ContainsKey('groupBy')    -and $_['groupBy'])    { $entry['groupBy']    = $_['groupBy'] }
        if ($_.ContainsKey('groupLabel') -and $_['groupLabel']) { $entry['groupLabel'] = $_['groupLabel'] }
        if ($_.ContainsKey('groups')     -and $_['groups'])     { $entry['groups']     = $_['groups'] }
        if ($_.ContainsKey('controlGroups') -and $_['controlGroups']) { $entry['controlGroups'] = $_['controlGroups'] }
        $entry
    })

    # ------------------------------------------------------------------
    # Mailbox summary — pivot Metric/Count rows into a single object
    # ------------------------------------------------------------------
    $mbxRows = & $get 'mailbox-summary'
    $mbxMap  = [ordered]@{}
    foreach ($r in $mbxRows) { if ($r.Metric) { $mbxMap[$r.Metric] = [int]($r.Count -replace '[^\d]', '0') } }

    # Mail flow — count items by type (only enabled connectors/rules)
    $mfRows = & $get 'mailflow'
    $mailflowStats = [ordered]@{
        transportRules     = @($mfRows | Where-Object { $_.ItemType -eq 'TransportRule' -and $_.Status -eq 'Enabled'  }).Count
        inboundConnectors  = @($mfRows | Where-Object { $_.ItemType -eq 'InboundConnector'  }).Count
        outboundConnectors = @($mfRows | Where-Object { $_.ItemType -eq 'OutboundConnector' }).Count
    }

    # Device summary — aggregate Intune-managed device counts by compliance state
    $deviceRows = & $get 'device-summary'
    $deviceStats = $null
    if ($deviceRows.Count -gt 0) {
        $deviceStats = [ordered]@{
            total         = $deviceRows.Count
            compliant     = @($deviceRows | Where-Object { $_.ComplianceState -match '^(?i)compliant$' }).Count
            nonCompliant  = @($deviceRows | Where-Object { $_.ComplianceState -match '^(?i)noncompliant$' }).Count
        }
    }

    # CMMC coverage — per-level pass/fail/warn/review/info counts from findings
    # with a CMMC framework mapping. Each finding's cmmc.profiles (e.g., ["L1","L2"])
    # drives which levels it contributes to. Combined with CmmcHandoff.Summary
    # (gap counts) this gives the React panel a full "covered + gaps" picture.
    $cmmcNewBucket = { [ordered]@{ pass = 0; warn = 0; fail = 0; review = 0; info = 0; total = 0 } }
    $cmmcCoverage  = [ordered]@{ L1 = & $cmmcNewBucket; L2 = & $cmmcNewBucket; L3 = & $cmmcNewBucket }
    foreach ($finding in $findings) {
        $cmmcEntry = $finding.fwMeta['cmmc']
        if (-not $cmmcEntry) { continue }
        $profiles = @($cmmcEntry['profiles'])
        foreach ($level in $profiles) {
            if (-not $cmmcCoverage.Contains($level)) { continue }
            $cmmcCoverage[$level].total++
            switch ($finding.status) {
                'Pass'    { $cmmcCoverage[$level].pass++   }
                'Warning' { $cmmcCoverage[$level].warn++   }
                'Fail'    { $cmmcCoverage[$level].fail++   }
                'Review'  { $cmmcCoverage[$level].review++ }
                'Info'    { $cmmcCoverage[$level].info++   }
            }
        }
    }

    # Trend data — historical baselines for the trend chart (#642)
    # Only emit when ≥2 snapshots exist; a single point isn't a trend.
    $trendSnapshots = & $get 'trend-snapshots'
    $trendData = $null
    if ($trendSnapshots.Count -ge 2) {
        $trendData = @($trendSnapshots | ForEach-Object {
            $snapshot = [ordered]@{
                label   = $_.Label
                savedAt = $_.SavedAt
                version = $_.Version
                pass    = $_.Pass
                warn    = $_.Warn
                fail    = $_.Fail
                review  = $_.Review
                info    = $_.Info
                skipped = $_.Skipped
                total   = $_.Total
            }
            if ($IncludeReportExtras) {
                $snapshot.unknown = $_.Unknown
                $snapshot.notApplicable = $_.NotApplicable
                $snapshot.notLicensed = $_.NotLicensed
            }
            $snapshot
        })
    }

    # AD/Hybrid panel — shape hybrid sync + security data for the AdHybridPanel component
    $adHybridRows   = & $get 'ad-hybrid'
    $adSecurityRows = & $get 'ad-security'
    $adHybridData   = $null
    if ($adHybridRows.Count -gt 0) {
        $row = $adHybridRows[0]
        $highRiskCount = @($adSecurityRows | Where-Object { $_.RiskLevel -eq 'High' -or $_.RiskLevel -eq 'Critical' }).Count
        $adHybridData  = [ordered]@{
            syncEnabled      = [bool]($row.OnPremisesSyncEnabled -eq 'True')
            lastSyncTime     = if ($row.LastDirSyncTime) { [string]$row.LastDirSyncTime } else { $null }
            syncType         = if ($row.SyncType) { [string]$row.SyncType } else { $null }
            pwHashSync       = if ($row.PasswordHashSyncEnabled -eq 'True') { $true } elseif ($row.PasswordHashSyncEnabled -eq 'Unknown') { $null } else { $false }
            securityFindings = $adSecurityRows.Count
            highRiskFindings = $highRiskCount
            syncErrorCount   = 0
            entraOnly        = $false
        }
    }

    # Entra-side fallback: populate adHybridData from tenant info when AD section was not run.
    # Get-TenantInfo writes OnPremisesSyncEnabled + PHS datetime fields to 01-Tenant-Info.csv.
    if ($null -eq $adHybridData -and $tenantRows.Count -gt 0) {
        $t = $tenantRows[0]
        $hasSyncField = $t.PSObject.Properties['OnPremisesSyncEnabled']
        if ($hasSyncField -and $t.OnPremisesSyncEnabled -eq 'True') {
            $lastSync = if ($t.PSObject.Properties['OnPremisesLastSyncDateTime']) { $t.OnPremisesLastSyncDateTime } else { $null }
            $phsDate  = if ($t.PSObject.Properties['OnPremisesLastPasswordSyncDateTime']) { $t.OnPremisesLastPasswordSyncDateTime } else { $null }
            $errCount = if ($t.PSObject.Properties['OnPremisesProvisioningErrorCount']) { [int]$t.OnPremisesProvisioningErrorCount } else { 0 }
            $adHybridData = [ordered]@{
                syncEnabled      = $true
                lastSyncTime     = if ($lastSync) { [string]$lastSync } else { $null }
                syncType         = $null
                pwHashSync       = if ($null -ne $phsDate -and $phsDate -ne '') { $true } else { $null }
                securityFindings = 0
                highRiskFindings = 0
                syncErrorCount   = $errCount
                entraOnly        = $true
            }
        }
    }

    # A sharing default, a tenant limit and permission to reshare are separate settings.
    # Strip only the numeric instance suffix emitted by Add-SecuritySetting.
    $spoRows = & $get 'sharepoint-config'
    $spoConfig = [ordered]@{}
    $sharingFields = @{
        'SPO-SHARING-001' = 'SharingLevel'
        'SPO-OD-001'      = 'OneDriveSharingLevel'
        'SPO-SHARING-004' = 'DefaultLinkType'
    }
    foreach ($row in $spoRows) {
        $field = $sharingFields[($row.CheckId -replace '\.\d+$', '')]
        if (-not $field) { continue }
        $value = ([string]$row.CurrentValue).Trim()
        if ($row.Status -in @('Unknown','Skipped','NotLicensed','NotApplicable','Unsupported') -and $row.Status -ne $value) {
            $value = if ($value) { "$($row.Status) ($value)" } else { $row.Status }
        }
        if (-not $value) { $value = 'Unknown' }
        if ($spoConfig.Contains($field) -and $spoConfig[$field] -ne $value) {
            $value = 'Conflicting records — check the source table'
        }
        $spoConfig[$field] = $value
    }

    $tenantRows = @($tenantRows | ForEach-Object {
        $ageYears = $null
        $isoCreated = $null
        $rawCreated = $_.CreatedDateTime  # capture before try -- in catch, $_ is the error record
        if ($rawCreated) {
            try {
                $parsed = [datetime]$rawCreated
                $ageYears = [math]::Round(((Get-Date) - $parsed).TotalDays / 365.25, 1)
                $isoCreated = $parsed.ToString('yyyy-MM-dd')
            }
            catch {
                Write-Verbose "Could not parse tenant CreatedDateTime: $rawCreated"
                # Fallback: emit the original string so the report still shows a value
                $isoCreated = $rawCreated
            }
        }
        $_ | Select-Object OrgDisplayName, TenantId, DefaultDomain,
            @{ N = 'CreatedDateTime'; E = { $isoCreated } },
            @{ N = 'tenantAgeYears'; E = { $ageYears } }
    })

    # Value Opportunity: left out when the section did not run, so the report can tell
    # "not collected" from "nothing to show" (#1394).
    $valueOpportunity = $null
    $licenseUse = & $get 'license-use'
    if ($licenseUse.Count) {
        . (Join-Path -Path $PSScriptRoot -ChildPath '../ValueOpportunity/Measure-ValueOpportunity.ps1')
        . (Join-Path -Path $PSScriptRoot -ChildPath '../ValueOpportunity/Measure-LicenseSeat.ps1')
        $controls = Join-Path -Path $PSScriptRoot -ChildPath '../controls'
        $subscriptions = & $get 'subscriptions'
        $valueParams = @{
            LicenseUtilization = $licenseUse
            FeatureAdoption    = & $get 'feature-use'
            FeatureReadiness   = & $get 'feature-readiness'
            FeatureMap         = Get-Content -LiteralPath (Join-Path -Path $controls -ChildPath 'sku-feature-map.json') -Raw | ConvertFrom-Json
            Subscription       = $subscriptions
        }
        $valueOpportunity = Measure-ValueOpportunity @valueParams
        if ($valueOpportunity) {
            # Seats, renewal dates and active users (#1396 to #1398). Each part is left out
            # when its data was not collected.
            $seatRule = Get-Content -LiteralPath (Join-Path -Path $controls -ChildPath 'license-seats.json') -Raw | ConvertFrom-Json
            $collected = [datetime]::MinValue
            if (-not [datetime]::TryParse($AssessedAt, [cultureinfo]::InvariantCulture, 'None', [ref]$collected)) { $collected = [datetime]::UtcNow }
            $licenseRows = & $get 'licenses'
            if ($licenseRows.Count) {
                $seatParams = @{
                    License      = $licenseRows
                    User         = & $get 'user-inventory'
                    Subscription = $subscriptions
                    ProductRow   = @(Import-Csv -LiteralPath (Join-Path -Path $PSScriptRoot -ChildPath '../assets/sku-friendly-names.csv'))
                    Rule         = $seatRule
                    AsOf         = $collected
                }
                $valueOpportunity.seats = Measure-LicenseSeat @seatParams
            }
            if ($subscriptions.Count) {
                $valueOpportunity.subscriptions = @(Measure-SubscriptionDate -Subscription $subscriptions -Rule $seatRule -AsOf $collected)
            }
            $usage = & $get 'service-usage'
            if ($usage.Count) {
                $valueOpportunity.usage = @(foreach ($row in $usage) {
                    $isRead = $row.DataStatus -eq 'Read'
                    [ordered]@{
                        area        = [string]$row.Area
                        service     = [string]$row.Service
                        users       = if ($isRead) { [int]$row.UserCount } else { $null }
                        active      = if ($isRead) { [int]$row.ActiveUsers } else { $null }
                        periodDays  = [int]$row.PeriodDays
                        refreshDate = [string]$row.RefreshDate
                        status      = [string]$row.DataStatus
                    }
                })
            }
        }
    }

    # Microsoft's own items for on-premises Active Directory (Defender for Identity)
    # and devices (Defender for Endpoint), which no check here covers (#1457). Files
    # from before 3.4.0 have no titles, and the codes alone say nothing to a reader.
    $secureScoreItems = @(foreach ($row in (& $get 'score-items')) {
        $area = switch -Wildcard ($row.ActionName) { 'AATP_*' { 'Active Directory' } 'scid_*' { 'Devices' } }
        if (-not $area -or -not $row.PSObject.Properties['Title'] -or -not $row.Title) { continue }
        $number = { param($Value) $parsed = 0.0; if ([double]::TryParse([string]$Value, 'Float', [cultureinfo]::InvariantCulture, [ref]$parsed)) { $parsed } }
        $exposed = if ($row.ImplementationStatus -match '^(\d+)/(\d+) exposed device') { [int]$Matches[1], [int]$Matches[2] }
        [ordered]@{
            id             = [string]$row.ActionName
            area           = $area
            title          = [string]$row.Title
            points         = & $number $row.CurrentScore
            maxPoints      = & $number $row.MaxScore
            exposedDevices = if ($exposed) { $exposed[0] } else { $null }
            devices        = if ($exposed) { $exposed[1] } else { $null }
            status         = if ($exposed -or $row.ImplementationStatus -eq 'N/A') { '' } else { [string]$row.ImplementationStatus }
            userImpact     = if ($row.UserImpact -eq 'N/A') { '' } else { [string]$row.UserImpact }
            url            = [string]$row.ActionUrl
        }
    })

    # Microsoft's answer next to ours, for the checks that look at the same setting (#1458).
    $microsoftAnswers = @(foreach ($row in (& $get 'score-items')) { ConvertTo-MicrosoftAnswer -InputObject $row })
    if ($microsoftAnswers.Count) {
        foreach ($match in (Resolve-MicrosoftAnswer -Row $findings -Answer $microsoftAnswers -Map (Get-MicrosoftAnswerMap))) {
            $findings[$match.Index] | Add-Member -NotePropertyName microsoft -NotePropertyValue $match.Answer -Force
        }
    }

    $reportData = [ordered]@{
        schemaVersion = '1.4'
        collection = $Collection
        assessmentDecisions = $AssessmentDecisions
        tenant         = @($tenantRows)
        users          = @($usersRows  | Select-Object TotalUsers, Licensed, GuestUsers, SyncedFromOnPrem, DisabledUsers, NeverSignedIn, StaleMember)
        score          = @($scoreRows  | Select-Object Percentage, AverageComparativeScore, CurrentScore, MaxScore, CreatedDateTime, MicrosoftScore, CustomerScore)
        mfaStats       = $mfaStats
        findings       = @($findings)
        indicators     = @($indicators)
        domainStats    = $domainStats
        frameworks     = $frameworkList
        licenses       = @($licenseRows  | Select-Object License, Assigned, Total)
        dns            = @($dnsRows      | Select-Object Domain, SPF, DMARC, DMARCPolicy, DKIM, DKIMStatus)
        ca             = @($caRows       | Select-Object DisplayName, State)
        'admin-roles'  = @($adminRoleRows | Where-Object { $_.AssignmentType -ne 'Eligible' } | Select-Object RoleName, MemberDisplayName)
        summary        = @($findings | Group-Object -Property Section | ForEach-Object { [ordered]@{ Section = $_.Name; Items = $_.Count } })
        whiteLabel     = [bool]$WhiteLabel
        xlsxFileName   = $XlsxFileName
        mailboxSummary = if ($mbxMap.Count) { $mbxMap } else { $null }
        mailflowStats  = if ($mfRows.Count) { $mailflowStats } else { $null }
        sharepointConfig = if ($spoConfig.Count) { $spoConfig } else { $null }
        adHybrid       = $adHybridData
        deviceStats    = $deviceStats
        trendData      = $trendData
        trendOptIn     = [bool]$IncludeTrend
        cmmcHandoff    = $CmmcHandoff
        cmmcCoverage   = $cmmcCoverage
        permissions    = $PermissionDeficits
        headlineFrameworks = @($HeadlineFrameworks)
        assessedAt     = $AssessedAt
    }
    if ($ApplicableFrameworks) { $reportData.applicableFrameworks = @($ApplicableFrameworks) }
    if ($valueOpportunity) { $reportData.valueOpportunity = $valueOpportunity }
    if ($secureScoreItems.Count) { $reportData.secureScoreItems = $secureScoreItems }
    if ($WhiteLabel -and $TenantLogo) { $reportData.tenantLogo = $TenantLogo }
    if ($WhiteLabel -and $ReportLogo) { $reportData.reportLogo = $ReportLogo }
    if ($PSBoundParameters.ContainsKey('CompactReport')) { $reportData.compactReport = [bool]$CompactReport }
    if ($PSBoundParameters.ContainsKey('QuickScan')) { $reportData.quickScan = [bool]$QuickScan }
    if ($IncludeReportExtras) {
        $run = [ordered]@{}
        foreach ($key in $ReportRun.Keys) { $run[$key] = $ReportRun[$key] }
        if ($PSBoundParameters.ContainsKey('CompactReport')) { $run.compact = [bool]$CompactReport }
        if ($PSBoundParameters.ContainsKey('QuickScan')) { $run.quickScan = [bool]$QuickScan }
        $reportData.reportExtras = [ordered]@{
            schemaVersion = '1.0'
            run = $run
            sources = @(& $get 'report-sources')
            references = $recordLinks.ToArray()
        }
        if ($run.includeReportSources) { $reportData.reportExtras.artifacts = @($ReportArtifacts) }
        if ($ReportDrift) { $reportData.reportExtras.drift = $ReportDrift }
        if ($InventoryChanges) { $reportData.reportExtras.inventoryChanges = $InventoryChanges }
        if ($waitingSteps.Count) { $reportData.reportExtras.setupSteps = @($waitingSteps.Values) }

        # Candidate inventory adds aggregates only. Preserve missing flags as
        # unknown instead of treating every missing registration as a negative.
        $inventory = [ordered]@{}
        $directory = @(& $get 'tenant')
        if ($directory.Count -and $null -ne $directory[0].SecurityDefaultsEnabled) {
            $inventory.securityDefaultsEnabled = $directory[0].SecurityDefaultsEnabled
        }
        if ($usersRows) {
            $inventory.users = @($usersRows)[0] | Select-Object CloudOnly, SignedIn
        }
        $registration = [ordered]@{}
        foreach ($field in 'IsMfaRegistered', 'IsMfaCapable', 'IsSsprRegistered', 'IsSsprCapable', 'IsPasswordlessCapable') {
            $known = 0
            $enabled = 0
            foreach ($row in $mfaRows) {
                $flag = [string]$row.$field
                if ($flag -notin 'True', 'False') { continue }
                $known++
                if ($flag -eq 'True') { $enabled++ }
            }
            if ($known) {
                $registration[$field] = [ordered]@{ yes = $enabled; known = $known; unknown = $mfaRows.Count - $known }
            }
        }
        if ($registration.Count) { $inventory.registration = $registration }
        if ($inventory.Count) { $reportData.reportExtras.inventory = $inventory }

    }

    # ------------------------------------------------------------------
    # 5. Serialize with HTML escaping to preserve the enclosing script boundary.
    # ------------------------------------------------------------------
    $json = ConvertTo-Json -InputObject $reportData -Depth 20 -EscapeHandling EscapeHtml
    return "window.REPORT_DATA = $json;"
}
