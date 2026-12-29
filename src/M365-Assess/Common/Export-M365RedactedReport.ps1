<#
.SYNOPSIS
    Writes a redacted copy of an HTML report for people outside the organization (#1201).
.DESCRIPTION
    Removing names from a finished report is guesswork: a group or application name looks
    like any other text. This works the other way round. The copy starts empty and
    receives only
      - fields on a fixed list, and
      - text that ships with this module word for word: check names, guidance, framework
        controls and the fixed values that collectors write.
    Numbers, dates and true/false values on the list stay. Everything else is left out
    and marked as withheld, so text that nobody foresaw is withheld too.

    The finished file is read back and checked by separate code before it gets its name.
    If any check fails, no file is left behind.
#>

$script:redactionWithheld = 'Withheld'

# $Shipped is not marked Mandatory below: PowerShell would then inspect all of its
# thousands of entries on every call. A missing set stops the command instead.

function Get-ShippedText {
    # Every fixed string in the module's scripts and control files. Text that a script
    # puts together at run time is not among them, which is what makes the set safe.
    [CmdletBinding()]
    [OutputType([System.Collections.Generic.HashSet[string]])]
    param(
        [Parameter()]
        [ValidateNotNullOrEmpty()]
        [string]$ModuleRoot = (Split-Path -Parent $PSScriptRoot)
    )
    # Reading the module takes seconds, and its files don't change while it is loaded.
    if ($script:shippedText -and $script:shippedText.Root -eq $ModuleRoot) { return , $script:shippedText.Text }
    $text = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $isFixed = { param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }
    foreach ($file in Get-ChildItem -LiteralPath $ModuleRoot -Recurse -File -Filter '*.ps1') {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$null)
        foreach ($node in $ast.FindAll($isFixed, $true)) { $null = $text.Add($node.Value) }
    }
    $controls = Join-Path -Path $ModuleRoot -ChildPath 'controls'
    foreach ($file in Get-ChildItem -LiteralPath $controls -Recurse -File -Filter '*.json') {
        $document = [System.Text.Json.JsonDocument]::Parse([System.IO.File]::ReadAllText($file.FullName))
        try {
            $stack = [System.Collections.Generic.Stack[System.Text.Json.JsonElement]]::new()
            $stack.Push($document.RootElement)
            while ($stack.Count) {
                $node = $stack.Pop()
                switch ($node.ValueKind) {
                    'Object' { foreach ($property in $node.EnumerateObject()) { $null = $text.Add($property.Name); $stack.Push($property.Value) } }
                    'Array'  { foreach ($item in $node.EnumerateArray()) { $stack.Push($item) } }
                    'String' { $null = $text.Add($node.GetString()) }
                }
            }
        }
        finally { $document.Dispose() }
    }
    $script:shippedText = @{ Root = $ModuleRoot; Text = $text }
    return , $text
}

function Test-ShippedValue {
    # True for a value that cannot come from the tenant's own wording.
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter()][AllowNull()]$Value,
        [Parameter()][System.Collections.Generic.HashSet[string]]$Shipped
    )
    if ($null -eq $Value -or $Value -is [bool] -or $Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal]) { return $true }
    if ($Value -isnot [string]) { return $false }
    if ([string]::IsNullOrWhiteSpace($Value) -or $Shipped.Contains($Value)) { return $true }
    if ($Value -match '\A-?\d{1,7}(\.\d{1,4})?%?\z') { return $true }
    # Several controls of one framework are joined, for example "AC-2;AC-3".
    if ($Value -notmatch ';') { return $false }
    foreach ($part in $Value.Split(';')) { if (-not $Shipped.Contains($part.Trim())) { return $false } }
    return $true
}

function Get-ShippedProductName {
    # Microsoft product names from the license list in the module. They are kept apart from
    # the shipped text, because a group in the tenant can have the name of a product.
    [CmdletBinding()]
    [OutputType([System.Collections.Generic.HashSet[string]])]
    param()
    $names = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $file = Join-Path -Path (Split-Path -Parent $PSScriptRoot) -ChildPath 'assets/sku-friendly-names.csv'
    foreach ($row in Import-Csv -LiteralPath $file) {
        foreach ($name in $row.Product_Display_Name, $row.String_Id) { if ("$name".Trim()) { $null = $names.Add("$name".Trim()) } }
    }
    return , $names
}

function Select-ShippedValue {
    # Copies nested framework and count data, leaving out any key or value that did not ship.
    [CmdletBinding()]
    param(
        [Parameter()][AllowNull()]$Value,
        [Parameter()][System.Collections.Generic.HashSet[string]]$Shipped
    )
    if ($Value -is [System.Collections.IDictionary]) {
        $copy = [ordered]@{}
        foreach ($key in $Value.Keys) {
            if (-not (Test-ShippedValue -Value ([string]$key) -Shipped $Shipped)) { continue }
            $copy[[string]$key] = Select-ShippedValue -Value $Value[$key] -Shipped $Shipped
        }
        return $copy
    }
    if ($Value -is [System.Collections.IList] -and $Value -isnot [string]) {
        $items = [System.Collections.Generic.List[object]]::new()
        foreach ($item in $Value) {
            $kept = Select-ShippedValue -Value $item -Shipped $Shipped
            if ($null -ne $kept) { $items.Add($kept) }
        }
        return , $items.ToArray()
    }
    if (Test-ShippedValue -Value $Value -Shipped $Shipped) { return $Value }
    return $null
}

function ConvertTo-RedactedReportData {
    # Builds new report data from the listed fields. $Data comes from ConvertFrom-Json -AsHashtable.
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$Data,
        [Parameter()][System.Collections.Generic.HashSet[string]]$Shipped,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Registry
    )
    $count = [ordered]@{ names = 0; values = 0; steps = 0; decisions = 0 }
    $isShipped = { param($value) Test-ShippedValue -Value $value -Shipped $Shipped }
    $number = { param($value) if ("$value" -match '\A-?\d{1,9}(\.\d{1,4})?\z') { $value } else { $null } }
    $results = @{}
    foreach ($kind in 'findings', 'indicators') {
        $results[$kind] = @(foreach ($row in @($Data[$kind])) {
                if ($row -isnot [System.Collections.IDictionary]) { continue }
                $checkId = [string]$row['checkId']
                $base = $checkId -replace '\.\d+\z', ''
                if (-not $Shipped.Contains($base)) { $checkId = $base = '' }
                $known = if ($base) { $Registry[$base] }
                if ($row['decision']) { $count.decisions++ }

                $setting = $row['setting']
                if (-not (& $isShipped $setting)) {
                    $count.names++
                    $setting = if ($known) { $known['name'] } else { $script:redactionWithheld }
                }
                $remediation = $row['remediation']
                # The sentence about the fix that comes first is put together at run time, so
                # it is not shipped text. The copy names that fix in fixFirst instead (#1467).
                $first = Select-ShippedValue -Value $row['fixFirst'] -Shipped $Shipped
                if ($first) { $remediation = "$remediation" -replace '^Do this second\..*? Then: ', '' }
                if (-not (& $isShipped $remediation)) {
                    $count.steps++
                    # The registry knows where most settings are, without naming anything.
                    $portal = if ($known -and $known['remediation']) { $known['remediation']['portal'] }
                    $remediation = if ($portal -and $portal['path']) { $portal['path'] } else { $script:redactionWithheld }
                }
                $observed = $row['current']
                if ("$observed" -and -not (& $isShipped $observed)) { $count.values++ }

                $status = [string]$row['status']
                $copy = [ordered]@{
                    checkId     = $checkId
                    status      = $status
                    decision    = $null
                    # Decisions are not in the copy, so what they covered is open again.
                    actionable  = $status -in 'Fail', 'Warning', 'Review'
                    setting     = $setting
                    remediation = $remediation
                    fixFirst    = $first
                    setupStep   = Select-ShippedValue -Value $row['setupStep'] -Shipped $Shipped
                }
                if ($row['otherFrameworksOnly']) { $copy['otherFrameworksOnly'] = $true }
                foreach ($field in 'current', 'recommended', 'section', 'category', 'domain') {
                    $copy[$field] = if (& $isShipped $row[$field]) { $row[$field] } else { $script:redactionWithheld }
                }
                foreach ($field in 'severity', 'effort', 'lane', 'impact', 'rationale', 'intentRationale', 'criticalExposure', 'intentDesign',
                    'frameworks', 'fwMeta', 'references') {
                    $copy[$field] = Select-ShippedValue -Value $row[$field] -Shipped $Shipped
                }
                $method = if ($row['evidence'] -is [System.Collections.IDictionary]) { $row['evidence']['collectionMethod'] }
                $copy['evidence'] = if ($method -in 'Direct', 'Derived', 'Inferred') { [ordered]@{ collectionMethod = $method } } else { $null }
                $copy
            })
    }

    $copy = [ordered]@{
        schemaVersion = $Data['schemaVersion']
        assessedAt    = if ("$($Data['assessedAt'])" -match '\A\d{4}-\d\d-\d\d[T ]\d\d:\d\d:\d\d(?=(\.\d+)?(Z|[+-]\d\d:\d\d)?\z)') {
            $Matches[0] + $(if ("$($Data['assessedAt'])".EndsWith('Z')) { 'Z' })
        }
        whiteLabel    = $true
        redacted      = $count
    }
    $collection = $Data['collection']
    if ($collection -is [System.Collections.IDictionary]) {
        $copy['collection'] = [ordered]@{}
        foreach ($field in 'state', 'scope', 'unavailableFindings', 'incompleteCollectors') {
            $copy['collection'][$field] = Select-ShippedValue -Value $collection[$field] -Shipped $Shipped
        }
        $copy['collection']['collectors'] = @(foreach ($row in @($collection['collectors'])) {
                if ($row -isnot [System.Collections.IDictionary]) { continue }
                [ordered]@{
                    Section   = Select-ShippedValue -Value $row['Section'] -Shipped $Shipped
                    Collector = if (& $isShipped $row['Collector']) { $row['Collector'] } else { $script:redactionWithheld }
                    Status    = Select-ShippedValue -Value $row['Status'] -Shipped $Shipped
                    Error     = if ("$($row['Error'])") { $script:redactionWithheld } else { '' }
                }
            })
    }
    $copy['findings'] = $results['findings']
    $copy['indicators'] = $results['indicators']
    foreach ($field in 'domainStats', 'frameworks', 'headlineFrameworks', 'applicableFrameworks', 'cmmcCoverage', 'cmmcHandoff') {
        if (-not $Data.Contains($field) -and $field -eq 'applicableFrameworks') { continue }
        $copy[$field] = Select-ShippedValue -Value $Data[$field] -Shipped $Shipped
    }
    $score = @($Data['score'])[0]
    $copy['score'] = @(if ($score -is [System.Collections.IDictionary]) {
            $kept = [ordered]@{}
            foreach ($field in 'Percentage', 'AverageComparativeScore', 'CurrentScore', 'MaxScore') { $kept[$field] = & $number $score[$field] }
            $kept
        })
    if ($Data['mfaStats'] -is [System.Collections.IDictionary]) {
        $copy['mfaStats'] = [ordered]@{}
        foreach ($field in 'phishResistant', 'standard', 'weak', 'none', 'total', 'admins', 'adminsWithoutMfa', 'registeredNotCapable', 'excluded') {
            $copy['mfaStats'][$field] = & $number $Data['mfaStats'][$field]
        }
        $copy['mfaStats']['excludedReasons'] = 'reasons withheld'
    }
    $value = $Data['valueOpportunity']
    if ($value -is [System.Collections.IDictionary]) {
        $products = Get-ShippedProductName
        $copy['valueOpportunity'] = [ordered]@{ licensesRead = [bool]$value['licensesRead'] }
        $copy['valueOpportunity']['features'] = @(foreach ($row in @($value['features'])) {
                if ($row -isnot [System.Collections.IDictionary]) { continue }
                $kept = [ordered]@{}
                foreach ($field in 'id', 'name', 'description', 'category', 'learnUrl', 'result', 'evidence', 'effort') {
                    $kept[$field] = if (& $isShipped $row[$field]) { $row[$field] } else { $script:redactionWithheld }
                }
                foreach ($field in 'checks', 'needsFirst') { $kept[$field] = @(@($row[$field]) | Where-Object { $_ -and (& $isShipped $_) }) }
                $kept['products'] = @(@($row['products']) | Where-Object { $_ -is [string] -and $products.Contains($_) })
                # The copy has no source records to open.
                $kept['source'] = ''
                $kept
            })
        $copy['valueOpportunity']['notLicensed'] = @(foreach ($row in @($value['notLicensed'])) {
                if ($row -isnot [System.Collections.IDictionary]) { continue }
                $kept = [ordered]@{}
                foreach ($field in 'id', 'name', 'description', 'category', 'learnUrl', 'licenseName') {
                    $kept[$field] = if (& $isShipped $row[$field]) { $row[$field] } else { $script:redactionWithheld }
                }
                $kept
            })
    }
    foreach ($field in 'tenant', 'users', 'dns', 'ca', 'admin-roles', 'licenses', 'summary') { $copy[$field] = @() }
    $run = if ($Data['reportExtras'] -is [System.Collections.IDictionary]) { $Data['reportExtras']['run'] }
    $copy['reportExtras'] = [ordered]@{
        schemaVersion = '1.0'
        run           = [ordered]@{
            compact             = [bool]($run -and $run['compact'])
            quickScan           = [bool]($run -and $run['quickScan'])
            toolVersion         = if ($run -and "$($run['toolVersion'])" -match '\A\d+\.\d+\.\d+\z') { $run['toolVersion'] }
            registryDataVersion = if ($run -and "$($run['registryDataVersion'])" -match '\A\d{4}-\d\d-\d\d\z') { $run['registryDataVersion'] }
        }
    }
    # What changed in the lists of accounts, roles and devices keeps its counts and the fixed
    # words for each change. A role that ships with the module keeps its name (#1461).
    $changes = if ($Data['reportExtras'] -is [System.Collections.IDictionary]) { $Data['reportExtras']['inventoryChanges'] }
    if ($changes -is [System.Collections.IDictionary]) {
        $keep = {
            param($row, $fields)
            $kept = [ordered]@{}
            foreach ($field in $fields) { $kept[$field] = if (& $isShipped $row[$field]) { $row[$field] } else { $script:redactionWithheld } }
            $kept
        }
        $copy['reportExtras']['inventoryChanges'] = [ordered]@{
            areas   = @(foreach ($row in @($changes['areas'])) {
                    if ($row -is [System.Collections.IDictionary]) { & $keep $row @('key', 'label', 'compared', 'reason', 'before', 'after', 'added', 'removed', 'changed') }
                })
            changes = @(foreach ($row in @($changes['changes'])) {
                    if ($row -isnot [System.Collections.IDictionary]) { continue }
                    $kept = & $keep $row @('area', 'change', 'risk', 'what')
                    $kept['name'] = $script:redactionWithheld
                    $kept['id'] = ''
                    # Only role names. A forwarding address or a permission list belongs to the tenant.
                    $kept['access'] = if ($row['area'] -in 'adminRoles', 'mailboxAccess' -and (& $isShipped $row['access'])) { $row['access'] } else { '' }
                    $kept['details'] = @()
                    $kept
                })
            omitted = & $number $changes['omitted']
        }
    }
    # The setup steps are fixed text from controls/setup-steps.json (#1465).
    if ($Data['reportExtras'] -is [System.Collections.IDictionary] -and $Data['reportExtras']['setupSteps']) {
        $copy['reportExtras']['setupSteps'] = Select-ShippedValue -Value $Data['reportExtras']['setupSteps'] -Shipped $Shipped
    }
    return $copy
}

function Get-ReportDataText {
    # The JSON of a v3 report's data block, or $null unless there is exactly one.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Html)
    # '<' is always escaped in the data, so the first closing tag ends it.
    $blocks = [regex]::Matches($Html, '(?s)<script>\s*window\.REPORT_DATA\s*=\s*(.*?);\s*</script>')
    if ($blocks.Count -ne 1) { return $null }
    return $blocks[0].Groups[1].Value
}

function Test-RedactedReport {
    # Checks a finished copy without relying on the code that built it. Returns 'Passed',
    # or what is wrong. Only that exact answer lets the copy be saved.
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Html,
        [Parameter()][System.Collections.Generic.HashSet[string]]$Shipped,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Source
    )
    $json = Get-ReportDataText -Html $Html
    if (-not $json) { return 'The copy has no readable data.' }
    # 1. Outside the data, the file must be the empty report page that ships with the module.
    $empty = Get-ReportTemplate -Candidate -WhiteLabel -ReportTitle 'Redacted assessment' -ReportDataJson 'window.REPORT_DATA = {};'
    if ($Html.Replace($json, '{}') -cne $empty) { return 'The page around the data differs from the empty report page.' }

    # 2. Every key and every piece of text must have shipped with the module or be written here.
    $data = $json | ConvertFrom-Json -AsHashtable -Depth 100 -DateKind String
    $written = @($script:redactionWithheld, 'reasons withheld', $data['assessedAt'],
        $data['reportExtras']['run']['toolVersion'], $data['reportExtras']['run']['registryDataVersion'])
    $keys = 'schemaVersion', 'assessedAt', 'whiteLabel', 'redacted', 'collection', 'findings', 'indicators', 'domainStats', 'frameworks',
        'headlineFrameworks', 'applicableFrameworks', 'cmmcCoverage', 'cmmcHandoff', 'score', 'mfaStats', 'tenant', 'users', 'dns', 'ca', 'admin-roles',
        'licenses', 'summary', 'reportExtras', 'valueOpportunity'
    $extra = @($data.Keys | Where-Object { $_ -cnotin $keys })
    if ($extra) { return 'The copy has a field that is not on the list.' }
    if (@('tenant', 'users', 'dns', 'ca', 'admin-roles', 'licenses', 'summary' | Where-Object { @($data[$_]).Count })) { return 'The copy has inventory records.' }
    # Product names have their own list and are allowed in this one place.
    $products = Get-ShippedProductName
    $licensed = if ($data['valueOpportunity'] -is [System.Collections.IDictionary]) { $data['valueOpportunity']['features'] }
    foreach ($feature in @($licensed)) {
        if ($feature -isnot [System.Collections.IDictionary]) { continue }
        if (@($feature['products'] | Where-Object { $_ -isnot [string] -or -not $products.Contains($_) }).Count) { return 'The copy has an unknown product name.' }
        $feature['products'] = @()
    }
    $stack = [System.Collections.Generic.Stack[object]]::new()
    $stack.Push($data)
    while ($stack.Count) {
        $node = $stack.Pop()
        if ($node -is [System.Collections.IDictionary]) {
            foreach ($key in $node.Keys) {
                if (-not $Shipped.Contains($key)) { return 'The copy has a field name that did not ship with the module.' }
                if ($null -eq $node[$key]) { continue }
                if ($key -ceq 'checkId') {
                    if ($node[$key] -and -not $Shipped.Contains(($node[$key] -replace '\.\d{1,5}\z', ''))) { return 'The copy has an unknown check ID.' }
                    continue
                }
                $stack.Push($node[$key])
            }
        }
        elseif ($node -is [System.Collections.IList]) { foreach ($item in $node) { if ($null -ne $item) { $stack.Push($item) } } }
        elseif ($node -cnotin $written -and -not (Test-ShippedValue -Value $node -Shipped $Shipped)) { return 'The copy has text that did not ship with the module.' }
    }

    # 3. Results must add up to the same totals.
    foreach ($kind in 'findings', 'indicators') {
        $before = @($Source[$kind] | Group-Object -Property { $_['status'] } | Sort-Object -Property Name | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ' '
        $after = @($data[$kind] | Group-Object -Property { $_['status'] } | Sort-Object -Property Name | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ' '
        if ($before -cne $after) { return 'The copy does not have the same number of results as the report.' }
    }
    return 'Passed'
}

function Export-M365RedactedReport {
    <#
    .SYNOPSIS
        Creates a redacted copy of an assessment report to share outside the organization.
    .DESCRIPTION
        Reads a finished HTML report and writes a new one that keeps check results, scores,
        framework coverage and guidance. It leaves out the organization, accounts, groups,
        applications, domains, IDs, observed values, source records, attached files, notes,
        accepted risks, history and custom logos. The assessment folder and the original
        report are only read.

        Text stays only if it ships with the module word for word. Everything else shows as
        "Withheld". Use the module version that created the report, or more will be withheld.

        The copy still shows how well the organization is protected. Read it before you share
        it, and share it only with people who may know that. Use -WhatIf to see what would be
        withheld without writing a file.
    .PARAMETER AssessmentFolder
        A finished assessment folder with one HTML report in it.
    .PARAMETER ReportPath
        The HTML report itself, in place of the folder. A working copy or shared copy saved
        from the report is refused, because hidden findings would show again.
    .PARAMETER OutputPath
        Where to write the copy. The default is Redacted-Report_<date>.html next to the
        report. An existing file is never replaced.
    .OUTPUTS
        PSCustomObject with Path, Findings and the number of names, values, steps and
        decisions that were withheld.
    .EXAMPLE
        PS> Export-M365RedactedReport -AssessmentFolder .\M365-Assessment\Assessment_20260330_143000_contoso

        Writes Redacted-Report_2026-04-26.html into the assessment folder.
    .EXAMPLE
        PS> Export-M365RedactedReport -ReportPath .\report.html -OutputPath .\for-insurer.html -WhatIf

        Shows how much would be withheld. Nothing is written.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Folder')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory, ParameterSetName = 'Folder', Position = 0)]
        [ValidateNotNullOrEmpty()]
        [string]$AssessmentFolder,

        [Parameter(Mandatory, ParameterSetName = 'Report')]
        [ValidateNotNullOrEmpty()]
        [string]$ReportPath,

        [Parameter()]
        [ValidateNotNullOrEmpty()]
        [string]$OutputPath
    )

    # Any error has to stop the command, or an unchecked copy could be saved.
    $ErrorActionPreference = 'Stop'
    if ($PSCmdlet.ParameterSetName -eq 'Folder') {
        if (-not (Test-Path -LiteralPath $AssessmentFolder -PathType Container)) { throw "Assessment folder not found: $AssessmentFolder" }
        $reports = @(Get-ChildItem -LiteralPath $AssessmentFolder -File -Filter '*Assessment-Report*.html')
        if ($reports.Count -ne 1) { throw "Expected one HTML report in the assessment folder and found $($reports.Count). Use -ReportPath to choose one." }
        $ReportPath = $reports[0].FullName
    }
    elseif (-not (Test-Path -LiteralPath $ReportPath -PathType Leaf)) { throw "Report not found: $ReportPath" }
    $ReportPath = (Get-Item -LiteralPath $ReportPath).FullName

    $source = [System.IO.File]::ReadAllText($ReportPath)
    $json = Get-ReportDataText -Html $source
    if (-not $json -or $source -notmatch '<html[^>]*\bdata-report-candidate\b') {
        throw 'This is not a report that can be redacted. Use a Full or Lightweight report from version 3 or later.'
    }
    if ($source -notmatch '<script id="report-overrides">\s*window\.REPORT_OVERRIDES\s*=\s*null;\s*</script>') {
        throw 'This copy was saved from the report and can hold hidden findings and notes. Use the original report from the assessment folder.'
    }
    $data = $json | ConvertFrom-Json -AsHashtable -Depth 100 -DateKind String
    if ($data['schemaVersion'] -notin '1.0', '1.1', '1.2', '1.3', '1.4') { throw "Report data version '$($data['schemaVersion'])' is not supported." }

    $shipped = Get-ShippedText
    $registry = @{}
    $registryFile = Join-Path -Path (Split-Path -Parent $PSScriptRoot) -ChildPath 'controls/registry.json'
    foreach ($check in (Get-Content -LiteralPath $registryFile -Raw | ConvertFrom-Json -AsHashtable -DateKind String)['checks']) { $registry[$check['checkId']] = $check }
    $copy = ConvertTo-RedactedReportData -Data $data -Shipped $shipped -Registry $registry
    $withheld = $copy['redacted']

    if (-not $OutputPath) {
        $day = if ($copy['assessedAt']) { '_' + $copy['assessedAt'].Substring(0, 10) } else { '' }
        $OutputPath = Join-Path -Path (Split-Path -Parent $ReportPath) -ChildPath "Redacted-Report$day.html"
    }
    $OutputPath = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutputPath)
    if (Test-Path -LiteralPath $OutputPath) { throw "The file already exists and was not changed: $OutputPath" }
    if (-not (Test-Path -LiteralPath (Split-Path -Parent $OutputPath) -PathType Container)) { throw "The output folder does not exist: $(Split-Path -Parent $OutputPath)" }

    $plan = "Write a copy without organization, account and domain names, observed values, source records, notes and history. " +
        "Withheld in the results: $($withheld.values) observed values, $($withheld.names) check names, $($withheld.steps) remediation steps, $($withheld.decisions) assessor decisions"
    if (-not $PSCmdlet.ShouldProcess($OutputPath, $plan)) { return }

    . (Join-Path -Path $PSScriptRoot -ChildPath 'Get-ReportTemplate.ps1')
    # Escaped '<', '>' and '&' mean that no value can end the script element.
    $payload = $copy | ConvertTo-Json -Depth 100 -Compress -EscapeHandling EscapeHtml
    $html = Get-ReportTemplate -Candidate -WhiteLabel -ReportTitle 'Redacted assessment' -ReportDataJson "window.REPORT_DATA = $payload;"

    $temporary = Join-Path -Path (Split-Path -Parent $OutputPath) -ChildPath ".redacted-$([guid]::NewGuid().ToString('N')).tmp"
    try {
        [System.IO.File]::WriteAllText($temporary, $html, [System.Text.UTF8Encoding]::new($false))
        $answer = Test-RedactedReport -Html ([System.IO.File]::ReadAllText($temporary)) -Shipped $shipped -Source $data
        if ($answer -cne 'Passed') { throw "The redacted copy did not pass its check, so no file was written. $answer" }
        # Move never replaces a file that appeared in the meantime.
        [System.IO.File]::Move($temporary, $OutputPath)
    }
    finally {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force }
    }

    Write-Warning 'Read the redacted copy before you share it. It still shows which checks failed, scores, MFA counts and the assessment date.'
    [PSCustomObject]@{
        Path              = $OutputPath
        Findings          = @($copy['findings']).Count + @($copy['indicators']).Count
        WithheldValues    = $withheld.values
        WithheldNames     = $withheld.names
        WithheldSteps     = $withheld.steps
        WithheldDecisions = $withheld.decisions
    }
}
