function Show-InteractiveWizard {
    <#
    .SYNOPSIS
        Presents an interactive menu-driven wizard for configuring the assessment.
    .DESCRIPTION
        Walks the user through selecting sections, tenant, auth method, and output
        folder. Returns a hashtable of parameter values to drive the assessment.
    #>
    [CmdletBinding()]
    param(
        [string[]]$PreSelectedSections,
        [string]$PreSelectedOutputFolder,
        [ValidateSet('Full','Lightweight','Legacy')]
        [string]$PreSelectedReportMode,
        [switch]$Comprehensive
    )

    # Colorblind-friendly palette
    $cBorder  = 'Cyan'
    $cPrompt  = 'Yellow'
    $cNormal  = 'White'
    $cMuted   = 'DarkGray'
    $cSuccess = 'Cyan'
    $errorDisplayDelay = 1  # seconds to pause after validation errors
    $cError   = 'Magenta'

    # Section definitions with default selection state
    # Use string keys to avoid OrderedDictionary int-key vs ordinal-index ambiguity (GitHub #3)
    $sections = [ordered]@{
        '1'  = @{ Name = 'Tenant';          Label = 'Tenant Information';           Selected = $true }
        '2'  = @{ Name = 'Identity';        Label = 'Identity & Access';            Selected = $true }
        '3'  = @{ Name = 'Licensing';       Label = 'Licensing';                    Selected = $true }
        '4'  = @{ Name = 'Email';           Label = 'Email & Exchange';             Selected = $true }
        '5'  = @{ Name = 'Intune';          Label = 'Intune Devices';               Selected = $true }
        '6'  = @{ Name = 'Security';        Label = 'Security';                     Selected = $true }
        '7'  = @{ Name = 'Collaboration';   Label = 'Collaboration';                Selected = $true }
        '8'  = @{ Name = 'Hybrid';          Label = 'Hybrid Sync';                  Selected = $true }
        '9'  = @{ Name = 'PowerBI';         Label = 'Power BI';                     Selected = $true }
        '10' = @{ Name = 'PowerPlatform';   Label = 'Power Platform (app-only)';    Selected = $true }
        '11' = @{ Name = 'Inventory';       Label = 'M&A Inventory (opt-in)';       Selected = $false }
        '12' = @{ Name = 'ActiveDirectory'; Label = 'Active Directory (RSAT)';      Selected = $false }
        '13' = @{ Name = 'SOC2';            Label = 'SOC 2 Readiness (opt-in)';     Selected = $false }
        '14' = @{ Name = 'ValueOpportunity'; Label = 'Value Opportunity (opt-in)';  Selected = $false }
        '15' = @{ Name = 'Compromise';      Label = 'Compromise Indicators (opt-in, reads every mailbox)'; Selected = $false }
    }

    # --- Header ---
    function Show-Header {
        Clear-Host
        Show-AssessmentHeader
    }

    function Show-StepHeader {
        param([int]$Step, [int]$Total, [string]$Title)
        Write-Host "  STEP $Step of $Total`: $Title" -ForegroundColor $cPrompt
        Write-Host '  ─────────────────────────────────────────────────────────' -ForegroundColor $cMuted
        Write-Host ''
    }

    # Determine which steps to show and compute dynamic numbering
    # A comprehensive run covers every section and report option, so both steps are skipped.
    $skipSections = $PreSelectedSections.Count -gt 0 -or $Comprehensive
    $skipOutput   = $PreSelectedOutputFolder -ne ''
    $totalSteps   = 4  # Tenant + Auth + Report Options + Confirmation
    if ($Comprehensive)     { $totalSteps-- }
    if (-not $skipSections) { $totalSteps++ }
    if (-not $skipOutput)   { $totalSteps++ }
    $currentStep  = 0

    # ================================================================
    # STEP: Select Assessment Sections (skipped when -Section provided)
    # ================================================================
    if ($skipSections) {
        $selectedSections = @(if ($PreSelectedSections.Count) { $PreSelectedSections } else { $sections.Values.Name })
    }
    else {
        $step1Done = $false
        while (-not $step1Done) {
            Show-Header
            $currentStep = 1
            Show-StepHeader -Step $currentStep -Total $totalSteps -Title 'Select Assessment Sections'
            Write-Host '  Enter section numbers separated by spaces to toggle them.' -ForegroundColor $cNormal
            Write-Host '  Leave the prompt blank and press Enter to continue.' -ForegroundColor $cMuted
            Write-Host ''

            foreach ($key in $sections.Keys) {
                $s = $sections[$key]
                $marker = if ($s.Selected) { '●' } else { '○' }
                $color = if ($s.Selected) { $cNormal } else { $cMuted }
                Write-Host ('  {0,-4} {1} {2}' -f "[$key]", $marker, $s.Label) -ForegroundColor $color
            }

            Write-Host ''
            Write-Host '  [S] Standard    [A] Select all    [N] Select none' -ForegroundColor $cPrompt
            Write-Host '  [C] Comprehensive: collect everything and write every output (can take hours)' -ForegroundColor $cPrompt
            Write-Host ''
            Write-Host '  > ' -ForegroundColor $cPrompt -NoNewline
            $userChoice = (Read-Host) ?? ''

            switch ($userChoice.Trim().ToUpper()) {
                'S' {
                    $optInSections = @('Inventory', 'ActiveDirectory', 'Compromise')
                    $rebuilt = [ordered]@{}
                    foreach ($k in @($sections.Keys)) {
                        $rebuilt["$k"] = @{ Name = $sections[$k].Name; Label = $sections[$k].Label; Selected = ($sections[$k].Name -notin $optInSections) }
                    }
                    $sections = $rebuilt
                }
                'A' {
                    $rebuilt = [ordered]@{}
                    foreach ($k in @($sections.Keys)) {
                        $rebuilt["$k"] = @{ Name = $sections[$k].Name; Label = $sections[$k].Label; Selected = $true }
                    }
                    $sections = $rebuilt
                }
                'N' {
                    $rebuilt = [ordered]@{}
                    foreach ($k in @($sections.Keys)) {
                        $rebuilt["$k"] = @{ Name = $sections[$k].Name; Label = $sections[$k].Label; Selected = $false }
                    }
                    $sections = $rebuilt
                }
                'C' {
                    foreach ($k in @($sections.Keys)) { $sections[$k].Selected = $true }
                    $Comprehensive = $true
                    $totalSteps--
                    $step1Done = $true
                }
                '' {
                    $selectedNames = @($sections.Values | Where-Object { $_.Selected } | ForEach-Object { $_.Name })
                    if ($selectedNames.Count -eq 0) {
                        Write-Host ''
                        Write-Host '  ✗ Please select at least one section.' -ForegroundColor $cError
                        Start-Sleep -Seconds $errorDisplayDelay
                    }
                    else {
                        $step1Done = $true
                    }
                }
                default {
                    $tokens = $userChoice.Trim() -split '[,\s]+'
                    foreach ($token in $tokens) {
                        $num = 0
                        if ($token -ne '' -and [int]::TryParse($token, [ref]$num) -and $sections.Contains("$num")) {
                            $sections["$num"].Selected = -not $sections["$num"].Selected
                        }
                    }
                }
            }
        }

        $selectedSections = @($sections.Values | Where-Object { $_.Selected } | ForEach-Object { $_.Name })
    }

    # ================================================================
    # STEP: Tenant Identity
    # ================================================================
    $currentStep++
    Show-Header
    Show-StepHeader -Step $currentStep -Total $totalSteps -Title 'Tenant Identity'
    Write-Host '  Enter your tenant ID or domain' -ForegroundColor $cNormal
    Write-Host '  (e.g., contoso.onmicrosoft.com):' -ForegroundColor $cMuted
    Write-Host ''
    Write-Host '  > ' -ForegroundColor $cPrompt -NoNewline
    $tenantInput = (Read-Host) ?? ''

    # ================================================================
    # STEP: Authentication Method
    # ================================================================
    $currentStep++
    $step3Done = $false
    $authMethod = 'Interactive'
    $wizClientId = ''
    $wizCertThumb = ''
    $wizUpn = ''

    while (-not $step3Done) {
        Show-Header
        Show-StepHeader -Step $currentStep -Total $totalSteps -Title 'Authentication Method'

        # Check for saved profiles
        $profileHelper = Join-Path -Path $ProjectRoot -ChildPath 'Setup\Get-M365ConnectionProfile.ps1'
        $savedProfiles = @()
        if (Test-Path -Path $profileHelper) {
            . $profileHelper
            $savedProfiles = @(Get-M365ConnectionProfile -ErrorAction SilentlyContinue)
        }

        Write-Host '  [1] Interactive login (browser popup)' -ForegroundColor $cNormal
        Write-Host '  [2] Device code login (choose your browser)' -ForegroundColor $cNormal
        Write-Host '  [3] Certificate-based (app-only)' -ForegroundColor $cNormal
        Write-Host '  [4] Skip connection (already connected)' -ForegroundColor $cNormal
        if ($savedProfiles.Count -gt 0) {
            Write-Host '  [5] Use saved connection profile' -ForegroundColor $cNormal
        }
        Write-Host ''
        Write-Host '  > ' -ForegroundColor $cPrompt -NoNewline
        $authInput = (Read-Host) ?? ''

        switch ($authInput.Trim()) {
            '1' {
                $authMethod = 'Interactive'
                Write-Host ''
                Write-Host '  Enter admin UPN for EXO/Purview (optional, press ENTER to skip):' -ForegroundColor $cNormal
                Write-Host '  > ' -ForegroundColor $cPrompt -NoNewline
                $wizUpn = (Read-Host) ?? ''
                $step3Done = $true
            }
            '2' {
                $authMethod = 'DeviceCode'
                $step3Done = $true
            }
            '3' {
                $authMethod = 'Certificate'
                Write-Host ''
                Write-Host '  Enter Application (Client) ID:' -ForegroundColor $cNormal
                Write-Host '  > ' -ForegroundColor $cPrompt -NoNewline
                $wizClientId = (Read-Host) ?? ''
                Write-Host '  Enter Certificate Thumbprint:' -ForegroundColor $cNormal
                Write-Host '  > ' -ForegroundColor $cPrompt -NoNewline
                $wizCertThumb = (Read-Host) ?? ''
                $step3Done = $true
            }
            '4' {
                $authMethod = 'Skip'
                $step3Done = $true
            }
            '5' {
                if ($savedProfiles.Count -eq 0) {
                    Write-Host '  No saved profiles found.' -ForegroundColor $cError
                    Start-Sleep -Seconds $errorDisplayDelay
                }
                else {
                    Write-Host ''
                    Write-Host '  Saved profiles:' -ForegroundColor $cNormal
                    for ($i = 0; $i -lt $savedProfiles.Count; $i++) {
                        $sp = $savedProfiles[$i]
                        $envLabel = if ($sp.Environment -and $sp.Environment -ne 'commercial') { " [$($sp.Environment)]" } else { '' }
                        Write-Host "    [$($i + 1)] $($sp.Name) -- $($sp.TenantId) ($($sp.AuthMethod))$envLabel" -ForegroundColor $cNormal
                    }
                    Write-Host ''
                    Write-Host '  > ' -ForegroundColor $cPrompt -NoNewline
                    $profileInput = (Read-Host) ?? ''
                    $profileIdx = 0
                    if ([int]::TryParse($profileInput.Trim(), [ref]$profileIdx) -and $profileIdx -ge 1 -and $profileIdx -le $savedProfiles.Count) {
                        $selected = $savedProfiles[$profileIdx - 1]
                        $authMethod = $selected.AuthMethod
                        $wizConnectionProfile = $selected.Name
                        if ($selected.TenantId) { $wizTenantId = $selected.TenantId }
                        if ($selected.ClientId) { $wizClientId = $selected.ClientId }
                        if ($selected.Thumbprint) { $wizCertThumb = $selected.Thumbprint }
                        if ($selected.UPN) { $wizUpn = $selected.UPN }
                        $step3Done = $true
                    }
                    else {
                        Write-Host '  Invalid selection.' -ForegroundColor $cError
                        Start-Sleep -Seconds $errorDisplayDelay
                    }
                }
            }
            default {
                $maxOpt = if ($savedProfiles.Count -gt 0) { '5' } else { '4' }
                Write-Host "  Please enter 1 through $maxOpt." -ForegroundColor $cError
                Start-Sleep -Seconds $errorDisplayDelay
            }
        }
    }

    # ================================================================
    # STEP: Output Folder (skipped when -OutputFolder provided)
    # ================================================================
    if ($skipOutput) {
        $wizOutputFolder = $PreSelectedOutputFolder
    }
    else {
        $currentStep++
        $defaultOutput = '.\M365-Assessment'
        Show-Header
        Show-StepHeader -Step $currentStep -Total $totalSteps -Title 'Output Folder'
        Write-Host '  Assessment results will be saved to:' -ForegroundColor $cNormal
        Write-Host "    $defaultOutput\" -ForegroundColor $cSuccess
        Write-Host ''
        Write-Host '  Press ENTER to accept, or type a custom path:' -ForegroundColor $cMuted
        do {
            $outputValid = $true
            Write-Host '  > ' -ForegroundColor $cPrompt -NoNewline
            $outputInput = (Read-Host) ?? ''
            if ($outputInput.Trim()) {
                if ($outputInput.Trim() -match '@') {
                    Write-Host ''
                    Write-Host '  That looks like an email address or UPN, not a folder path.' -ForegroundColor $cError
                    Write-Host "  Press ENTER to use the default ($defaultOutput), or type a valid path:" -ForegroundColor $cMuted
                    $outputValid = $false
                }
                elseif ($outputInput.Trim() -match '[<>"|?*]') {
                    Write-Host ''
                    Write-Host '  Path contains invalid characters ( < > " | ? * ).' -ForegroundColor $cError
                    Write-Host "  Press ENTER to use the default ($defaultOutput), or type a valid path:" -ForegroundColor $cMuted
                    $outputValid = $false
                }
            }
        } while (-not $outputValid)
        $wizOutputFolder = if ($outputInput.Trim()) { $outputInput.Trim() } else { $defaultOutput }
    }

    # ================================================================
    # STEP: Report Options
    # ================================================================
    if (-not $Comprehensive) { $currentStep++ }
    $reportOptions = [ordered]@{
        '1' = @{ Name = 'CompactReport'; Label = 'Compact Report (open in Findings)'; Selected = $false }
        '2' = @{ Name = 'QuickScan';     Label = 'Quick Scan (Critical + High findings, plus the 10 riskiest SharePoint sites)'; Selected = $false }
    }

    if (!$PreSelectedReportMode) {
        $reportOptions['3'] = @{ Name = 'Lightweight'; Label = 'Lightweight report (keep source records and exports separate)'; Selected = $false }
    }
    if ($selectedSections -match '^(All|Inventory|Collaboration)$' -and $PreSelectedReportMode -ne 'Legacy') {
        $reportOptions['4'] = @{ Name = 'SharePointReview'; Label = 'SharePoint review (inventory, optional reports and permission checks)'; Selected = $false }
    }
    $reportOptions['5'] = @{ Name = 'Decisions'; Label = 'Accepted risks and attestations (use a decisions file you downloaded from a report)'; Selected = $false }
    $reportStepDone = [bool]$Comprehensive
    if ($Comprehensive) {
        $reportMode = if ($PreSelectedReportMode) { $PreSelectedReportMode } else { 'Full' }
    }
    while (-not $reportStepDone) {
        Show-Header
        Show-StepHeader -Step $currentStep -Total $totalSteps -Title 'Report Options'
        Write-Host '  Toggle options by number, separated by spaces.' -ForegroundColor $cNormal
        Write-Host '  Press ENTER when done.' -ForegroundColor $cMuted
        Write-Host ''

        $reportMode = if ($PreSelectedReportMode) { $PreSelectedReportMode }
            elseif ($reportOptions['3'].Selected) { 'Lightweight' } else { 'Full' }
        Write-Host "  Report mode: $reportMode" -ForegroundColor $cNormal
        if ($reportMode -eq 'Full') {
            Write-Host '  Full embeds source records and available exports. Keep the HTML private.' -ForegroundColor Yellow
        } elseif ($reportMode -eq 'Lightweight') {
            Write-Host '  Lightweight includes the same sensitive findings as Full. Source files and exports stay separate.' -ForegroundColor $cMuted
        }
        foreach ($key in $reportOptions.Keys) {
            $opt = $reportOptions[$key]
            $marker = if ($opt.Selected) { [char]0x25CF } else { [char]0x25CB }
            $color = if ($opt.Selected) { $cNormal } else { $cMuted }
            Write-Host "  [$key] $marker $($opt.Label)" -ForegroundColor $color
        }

        Write-Host ''
        Write-Host '  > ' -ForegroundColor $cPrompt -NoNewline
        $reportChoice = (Read-Host) ?? ''

        switch ($reportChoice.Trim().ToUpper()) {
            '' { $reportStepDone = $true }
            default {
                $tokens = $reportChoice.Trim() -split '[,\s]+'
                foreach ($token in $tokens) {
                    $num = 0
                    if ($token -ne '' -and [int]::TryParse($token, [ref]$num) -and $reportOptions.Contains("$num")) {
                        $reportOptions["$num"].Selected = -not $reportOptions["$num"].Selected
                    }
                }
            }
        }
    }

    # ================================================================
    # Confirmation
    # ================================================================
    $decisionsPath = ''
    if ($reportOptions['5'].Selected) {
        . (Join-Path -Path $PSScriptRoot -ChildPath '../Common/AssessmentDecisions.ps1')
        # Check the file here so a typing error does not end the wizard.
        while ($true) {
            $decisionsPath = ((Read-Host '  Decisions file (Enter to skip)') ?? '').Trim().Trim('"')
            if (-not $decisionsPath) { break }
            try {
                $null = Import-AssessmentDecisions -Path $decisionsPath -SkipTenantCheck
                break
            }
            catch { Write-Host "  $($_.Exception.Message)" -ForegroundColor $cError }
        }
    }
    if ($reportOptions['4'].Selected) {
        Write-Host '  SharePoint review reads site metadata. Permission checks are optional.' -ForegroundColor $cNormal
        $reviewPath = ((Read-Host '  Local SharePoint report folder (Enter to skip)') ?? '').Trim()
        Write-Host '  [A] Inspect all eligible sites in the inventory (-SharePointInspectAll).' -ForegroundColor $cNormal
        Write-Host '  [Number] Inspect up to that many eligible sites, for example 100.' -ForegroundColor $cNormal
        Write-Host '  Both options check sites with the strongest signs of oversharing first.' -ForegroundColor $cMuted
        Write-Host '  [P] Pick up to 25 sites from the inventory after collection.' -ForegroundColor $cNormal
        Write-Host '  Or paste up to 25 site URLs or Graph site IDs, separated by spaces.' -ForegroundColor $cNormal
        Write-Host '  Use the site address, e.g. https://contoso.sharepoint.com/sites/Finance. Omit page and sharing links.' -ForegroundColor $cMuted
        # Split at a new address or composite ID so spaces in site names survive.
        # Keep the complete selection for validation before collection.
        $pickSites = $false
        $inspectAll = $false
        $inspectCount = 0
        $siteIdPattern = '[a-z0-9.-]+,[a-f0-9-]{36},[a-f0-9-]{36}(?=\s|$)'
        while ($true) {
            $selection = ((Read-Host '  SharePoint sites (Enter to skip targeted reads)') ?? '').Trim()
            $reviewTargets = @()
            if (!$selection) { break }
            if ($selection -eq 'P') {
                $pickSites = $true
                break
            }
            if ($selection -eq 'A') {
                $inspectAll = $true
                break
            }
            if ($selection -match '^[0-9]+$' -and [int]::TryParse($selection, [ref]$inspectCount) -and $inspectCount -gt 0) {
                break
            }
            $reviewTargets = $selection -split "\s+(?=https?://|$siteIdPattern)"
            if ($reviewTargets.Count -gt 25) {
                Write-Host '  Paste at most 25 site URLs or IDs. Use A or a number for automatic inspection.' -ForegroundColor $cError
            } elseif ($reviewTargets -notmatch "^(https://|$siteIdPattern)") {
                Write-Host '  Enter A, a positive whole number, P, HTTPS site URLs or composite Graph site IDs.' -ForegroundColor $cError
            } else { break }
        }
        $reviewUrls = @($reviewTargets -match '^https://')
        $reviewIds = @($reviewTargets -notmatch '^https://')
        $targetSummary = if ($pickSites) { 'Pick sites after inventory' }
            elseif ($inspectAll) { 'Inspect all eligible sites' }
            elseif ($inspectCount) { "Inspect up to $inspectCount eligible sites" }
            elseif ($reviewTargets.Count) { "Selected sites ($($reviewTargets.Count))" }
        $verifyPeople = (Read-Host '  Check owners and nested groups using Graph directory read access (y/N)') -eq 'y'
        if ($targetSummary) {
            $readSites = (Read-Host '  Also read site settings through an existing SharePoint Online Management Shell session (y/N)') -eq 'y'
        }
    }
    Show-Header

    $sectionDisplay = $selectedSections -join ', '
    $tenantDisplay = if ($tenantInput.Trim()) { $tenantInput.Trim() } else { '(not specified)' }
    $authDisplay = switch ($authMethod) {
        'Interactive'  {
            if ($wizUpn.Trim()) { "Interactive login ($($wizUpn.Trim()))" }
            else { 'Interactive login' }
        }
        'DeviceCode'   { 'Device code login' }
        'Certificate'  { 'Certificate-based (app-only)' }
        'Skip'         { 'Pre-existing connections' }
    }

    Write-Host '  ═══════════════════════════════════════════════════════' -ForegroundColor $cBorder
    Write-Host ''
    Write-Host '  Ready to start assessment:' -ForegroundColor $cPrompt
    Write-Host ''
    Write-Host "    Sections:  $sectionDisplay" -ForegroundColor $cNormal
    Write-Host "    Tenant:    $tenantDisplay" -ForegroundColor $cNormal
    Write-Host "    Auth:      $authDisplay" -ForegroundColor $cNormal
    if ($M365Environment -ne 'commercial') {
        Write-Host "    Cloud:     $M365Environment" -ForegroundColor $cNormal
    }
    Write-Host "    Output:    $wizOutputFolder\" -ForegroundColor $cNormal

    # Report options summary
    if ($Comprehensive) {
        Write-Host '    Mode:      Comprehensive (every section, SharePoint site and output)' -ForegroundColor $cNormal
        Write-Host '               Reads every mailbox and site, so a large tenant can take hours.' -ForegroundColor $cPrompt
    }
    $reportModes = @($reportMode)
    if ($reportOptions['1'].Selected) { $reportModes += 'Compact' }
    if ($reportOptions['2'].Selected) { $reportModes += 'Quick Scan' }
    $reportDisplay = $reportModes -join ', '
    Write-Host "    Report:    $reportDisplay" -ForegroundColor $cNormal
    if ($decisionsPath) { Write-Host "    Decisions: $decisionsPath" -ForegroundColor $cNormal }
    if ($reportOptions['4'].Selected -and $targetSummary) {
        Write-Host "    SharePoint: $targetSummary. Requires Sites.Read.All." -ForegroundColor $cNormal
        Write-Host '    Checks folder permissions without reading file contents.' -ForegroundColor $cMuted
        if ($inspectAll -or $inspectCount) {
            Write-Host '    Automatic inspection processes one batch of up to 25 sites at a time.' -ForegroundColor $cPrompt
            Write-Host '    Each batch has a default limit of 500 items, 1000 requests or 120 seconds.' -ForegroundColor $cPrompt
            Write-Host '    More batches require more requests and can take considerably longer.' -ForegroundColor $cPrompt
        } else {
            Write-Host '    Up to 500 items, 1000 requests or 120 seconds.' -ForegroundColor $cPrompt
        }
    }
    Write-Host ''
    Write-Host '  Press ENTER to begin, or Q to quit.' -ForegroundColor $cPrompt
    Write-Host '  > ' -ForegroundColor $cPrompt -NoNewline
    $confirmInput = (Read-Host) ?? ''

    if ($confirmInput.Trim().ToUpper() -eq 'Q') {
        Write-Host ''
        Write-Host '  Assessment cancelled.' -ForegroundColor $cMuted
        return $null
    }

    # Build result hashtable
    $wizardResult = @{
        Section      = $selectedSections
        OutputFolder = $wizOutputFolder
        ReportMode = $reportMode
    }

    if ($Comprehensive) { $wizardResult['Comprehensive'] = $true }

    # Report options
    if ($reportOptions['4'].Selected) {
        $wizardResult.SharePointReview = $true
        if ($verifyPeople) { $wizardResult.SharePointResolveAccess = $true }
        if ($pickSites) { $wizardResult.SharePointSelectSites = $true }
        if ($inspectAll) { $wizardResult.SharePointInspectAll = $true }
        if ($inspectCount) { $wizardResult.SharePointInspectSites = $inspectCount }
        if ($targetSummary -and $readSites) { $wizardResult.SharePointReadSitePolicy = $true }
        if ($reviewPath) { $wizardResult.SharePointReportPath = $reviewPath }
        if ($reviewUrls.Count) { $wizardResult.SharePointSiteUrl = $reviewUrls }
        if ($reviewIds.Count) { $wizardResult.SharePointSiteId = $reviewIds }
    }
    if ($reportOptions['1'].Selected) { $wizardResult['CompactReport'] = $true }
    if ($reportOptions['2'].Selected) { $wizardResult['QuickScan'] = $true }
    if ($decisionsPath) { $wizardResult['AssessmentDecisionsPath'] = $decisionsPath }

    if ($wizConnectionProfile) {
        $wizardResult['ConnectionProfile'] = $wizConnectionProfile
        # Profile overrides tenant input when selected
        if ($wizTenantId) { $wizardResult['TenantId'] = $wizTenantId }
    }
    elseif ($tenantInput.Trim()) {
        $wizardResult['TenantId'] = $tenantInput.Trim()
    }

    switch ($authMethod) {
        'Skip' {
            $wizardResult['SkipConnection'] = $true
        }
        'Certificate' {
            if ($wizClientId.Trim()) { $wizardResult['ClientId'] = $wizClientId.Trim() }
            if ($wizCertThumb.Trim()) { $wizardResult['CertificateThumbprint'] = $wizCertThumb.Trim() }
        }
        'DeviceCode' {
            $wizardResult['UseDeviceCode'] = $true
        }
        'Interactive' {
            if ($wizUpn.Trim()) { $wizardResult['UserPrincipalName'] = $wizUpn.Trim() }
        }
    }

    return $wizardResult
}
