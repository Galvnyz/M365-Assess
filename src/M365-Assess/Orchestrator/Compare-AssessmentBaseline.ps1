function Get-ComparisonRule {
    <#
    .SYNOPSIS
        Reads controls/comparison-rules.json: which checks changed in which version,
        which search a log, and which text to leave out of the comparison.
    .OUTPUTS
        Hashtable with ChangedChecks, NewChecks, LogWindowChecks, IgnoredText and SortedLists.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [string]$Path = (Join-Path -Path $PSScriptRoot -ChildPath '../controls/comparison-rules.json')
    )

    $rules = @{ ChangedChecks = @(); NewChecks = @(); LogWindowChecks = @(); IgnoredText = @(); SortedLists = @() }
    try {
        $data = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop | ConvertFrom-Json
        $rules.ChangedChecks = @($data.changedChecks)
        $rules.NewChecks = @($data.newChecks)
        $rules.LogWindowChecks = @($data.logWindowChecks.checkIds)
        $rules.IgnoredText = @($data.ignoredText.patterns)
        $rules.SortedLists = @($data.sortedLists)
    }
    catch { Write-Warning "Drift: the comparison rules could not be read, so entries that come from a tool update are not marked: $_" }
    return $rules
}

function Select-UpdateRule {
    <#
    .SYNOPSIS
        Returns the rules of the versions after the one that made the baseline, up to
        the current one, oldest first.
    .DESCRIPTION
        Empty when both versions are the same, or when one of them is unknown.
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyCollection()]
        [object[]]$Rules = @(),
        [string]$PreviousVersion,
        [string]$CurrentVersion
    )

    $before = $PreviousVersion -replace '^v|[-+].*$', '' -as [version]
    $now = $CurrentVersion -replace '^v|[-+].*$', '' -as [version]
    if (-not $before -or -not $now) { return }
    $Rules | Where-Object { $_ -and [version]$_.since -gt $before -and [version]$_.since -le $now } | Sort-Object { [version]$_.since }
}

function Get-OrderFreeText {
    <#
    .SYNOPSIS
        Returns a value with its lists sorted, so the same names in another order compare as equal (#1406).
    .DESCRIPTION
        Sorts the items between commas within each group, then the groups between
        semicolons, bars or sentences. 'A: x, y; B: z' never equals 'A: x, z; B: y'. The
        text up to the first colon stays in front.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowEmptyString()][string]$Text)

    $lead = ''
    if ($Text -match '^[^:;|]*: ') { $lead = $Matches[0] }
    $rest = $Text.Substring($lead.Length).TrimEnd('.')
    # 'Yes (2 policies: A; B)' ends with the bracket of the lead, 'A (on), B (off)' with one of its own.
    if ($rest.EndsWith(')') -and $rest.Split(')').Count -gt $rest.Split('(').Count) { $rest = $rest.Substring(0, $rest.Length - 1) }
    $groups = foreach ($group in $rest -split '; | \| |\. ') {
        $name = ''
        if ($group -match '^[^:]*: ') { $name = $Matches[0] }
        $name + (@($group.Substring($name.Length) -split ', ' | Sort-Object) -join ', ')
    }
    return $lead + (@($groups | Sort-Object) -join '; ')
}

function Get-AssessmentDrift {
    <#
    .SYNOPSIS
        Pairs two sets of check rows and classifies what changed between them (#1051).
    .DESCRIPTION
        Sub-numbers such as X-001.2 are assigned in collection order, so the same
        number can name a different policy in two runs. Rows are therefore paired
        on the base CheckId plus Setting, the stable human-readable key. Rows that
        repeat the same key are paired in order of appearance. When a base CheckId
        is left with exactly one unpaired row on each side (a single-row check whose
        Setting text changed), those two are paired with each other.

        Change types:
          Regressed      Pass -> Fail or Warning
          AssuranceLost  Pass -> any status that is not a verdict (Unknown,
                         Skipped, Review, NotApplicable, NotLicensed, Info, ...).
                         The control may still hold, but this run no longer shows it.
          Improved       Fail or Warning -> Pass
          Modified       any other status or value change
          CheckChanged   any difference in a check that works differently since
                         the version that made the baseline (#1459). Says
                         nothing about the tenant, so it is not Regressed,
                         Improved or AssuranceLost.
          LeftWindow     Fail or Warning -> Pass on a check that searches a log:
                         the events are now older than the log window (#1460)
          New / Removed  row only in the current / previous set
          SchemaNew / SchemaRemoved
                         cross-version only: the base CheckId is absent from the
                         other snapshot and also from (or new to) the registry. A
                         check the current registry still defines that produced no
                         rows is Removed, because a collection error, not a schema
                         change, is the likely cause.
    .PARAMETER Previous
        Rows from the earlier snapshot (CheckId, Setting, Status, CurrentValue, Category).
    .PARAMETER Current
        Rows from the later snapshot. A _Section note property, when present, is
        carried to the output.
    .PARAMETER CrossVersion
        The two snapshots were taken with different registry versions.
    .PARAMETER RegistryCheckIds
        Base CheckIds the current registry defines. Used in cross-version mode
        to tell a schema removal from a check that produced no rows. When empty,
        a base CheckId absent from the current rows is treated as a schema removal.
    .PARAMETER PreviousVersion
        M365-Assess version that made the earlier snapshot.
    .PARAMETER CurrentVersion
        M365-Assess version that made the later snapshot.
    .PARAMETER ComparisonContext
        Optional destination for the pairing basis, source identity and unchanged
        pairs. The returned change rows remain identical for workbook consumers.
    .OUTPUTS
        PSCustomObject[] with CheckId, Setting, Category, Section, ChangeType,
        PreviousStatus, CurrentStatus, PreviousValue, CurrentValue, Note.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param(
        [Parameter()]
        [AllowEmptyCollection()]
        [object[]]$Previous = @(),

        [Parameter()]
        [AllowEmptyCollection()]
        [object[]]$Current = @(),

        [Parameter()]
        [switch]$CrossVersion,

        [Parameter()]
        [AllowEmptyCollection()]
        [string[]]$RegistryCheckIds = @(),

        [string]$PreviousVersion,

        [string]$CurrentVersion,

        [hashtable]$ComparisonContext
    )

    $baseOf = { param($id) "$id" -replace '\.\d+$', '' }
    $rules = Get-ComparisonRule
    # The checks that work differently than in the version that made the baseline, each
    # with the version that changed it.
    $update = @{ PreviousVersion = $PreviousVersion; CurrentVersion = $CurrentVersion }
    $changedChecks = @{}
    foreach ($rule in @(Select-UpdateRule -Rules $rules.ChangedChecks @update)) {
        foreach ($id in $rule.checkIds) { $changedChecks[$id] = $rule.since }
    }
    # Local checks come with the tool and not with a registry release, so the registry
    # version says nothing about them.
    $newChecks = @{}
    foreach ($rule in @(Select-UpdateRule -Rules $rules.NewChecks @update)) {
        foreach ($id in $rule.checkIds) { $newChecks[$id] = $rule.since }
    }
    $ignoredText = @($rules.IgnoredText) + @((Select-UpdateRule -Rules $rules.SortedLists @update).patterns | Where-Object { $_ })
    # The value without the parts that move by themselves, such as '540 days ago'.
    $comparable = {
        param($row)
        $text = "$($row.CurrentValue)"
        $base = & $baseOf $row.CheckId
        foreach ($rule in $ignoredText) {
            if ($rule.checkId -in '*', $base) { $text = $text -replace $rule.pattern, '~' }
        }
        Get-OrderFreeText -Text $text
    }
    # A changed check explains any difference, also a row that came or went.
    $noteFor = {
        param($base, $changeType)
        if ($changedChecks.ContainsKey($base)) { return 'CheckChanged', "Checked differently since v$($changedChecks[$base])" }
        if ($changeType -eq 'New' -and $newChecks.ContainsKey($base)) { return 'SchemaNew', "Added in v$($newChecks[$base])" }
        if ($changeType -eq 'Improved' -and $base -in $rules.LogWindowChecks) { return 'LeftWindow', 'No longer in the log window' }
        return $changeType, ''
    }

    # Key every row by base CheckId + Setting; repeats get an occurrence suffix.
    $index = {
        param($rows)
        $map = [ordered]@{}
        $seen = @{}
        foreach ($row in @($rows)) {
            if (-not $row -or -not $row.CheckId) { continue }
            $key = "$(& $baseOf $row.CheckId)`n$("$($row.Setting)".Trim())"
            $n = if ($seen.ContainsKey($key)) { $seen[$key] + 1 } else { 1 }
            $seen[$key] = $n
            $map["$key`n$n"] = $row
        }
        $map
    }
    $prevMap = & $index $Previous
    $currMap = & $index $Current

    $pairs = [System.Collections.Generic.List[object]]::new()
    $prevLeft = [System.Collections.Generic.List[object]]::new()
    $currLeft = [System.Collections.Generic.List[object]]::new()
    foreach ($key in $currMap.Keys) {
        if ($prevMap.Contains($key)) {
            $basis = 'Setting'
            if ($null -ne $ComparisonContext) {
                # Flag the first occurrence too when either side has duplicates.
                $second = $key -replace "`n\d+$", "`n2"
                if ($prevMap.Contains($second) -or $currMap.Contains($second)) { $basis = 'Occurrence' }
            }
            $pairs.Add(@($prevMap[$key], $currMap[$key], $basis))
        }
        else { $currLeft.Add($currMap[$key]) }
    }
    foreach ($key in $prevMap.Keys) {
        if (-not $currMap.Contains($key)) { $prevLeft.Add($prevMap[$key]) }
    }

    # A lone unpaired row on each side of the same base CheckId is one check
    # whose Setting wording changed, not a removal plus an addition.
    $prevByBase = @{}; foreach ($r in $prevLeft) { $b = & $baseOf $r.CheckId; if (-not $prevByBase[$b]) { $prevByBase[$b] = [System.Collections.Generic.List[object]]::new() }; $prevByBase[$b].Add($r) }
    $currByBase = @{}; foreach ($r in $currLeft) { $b = & $baseOf $r.CheckId; if (-not $currByBase[$b]) { $currByBase[$b] = [System.Collections.Generic.List[object]]::new() }; $currByBase[$b].Add($r) }
    foreach ($b in @($currByBase.Keys)) {
        if ($prevByBase.ContainsKey($b) -and $prevByBase[$b].Count -eq 1 -and $currByBase[$b].Count -eq 1) {
            $pairs.Add(@($prevByBase[$b][0], $currByBase[$b][0], 'Rename'))
            [void]$prevLeft.Remove($prevByBase[$b][0])
            [void]$currLeft.Remove($currByBase[$b][0])
        }
    }

    $prevBases = @{}; foreach ($r in $prevMap.Values) { $prevBases[(& $baseOf $r.CheckId)] = $true }
    $currBases = @{}; foreach ($r in $currMap.Values) { $currBases[(& $baseOf $r.CheckId)] = $true }
    $registryBases = @{}; foreach ($id in $RegistryCheckIds) { if ($id) { $registryBases[$id] = $true } }

    $sectionOf = { param($row) if ($row -and $row.PSObject.Properties['_Section']) { $row._Section } else { '' } }
    $verdicts = @('Pass', 'Fail', 'Warning')
    $results = [System.Collections.Generic.List[PSCustomObject]]::new()

    # Link current records by file and logical CSV ordinal rather than public
    # check ID alone. A null changeIndex marks an explicitly unchanged pair.
    $matchesByRecord = [System.Collections.Generic.List[object]]::new()
    $addMatch = {
        param($before, $after, $basis, $changeIndex)
        $matchesByRecord.Add([ordered]@{
            basis = $basis
            fileName = $after._FileName
            ordinal = $after._RecordOrdinal
            checkId = $after.CheckId
            setting = $after.Setting
            previousCheckId = $before.CheckId
            previousSetting = $before.Setting
            previousStatus = $before.Status
            previousValue = $before.CurrentValue
            changeIndex = $changeIndex
        })
    }

    foreach ($pair in $pairs) {
        $p = $pair[0]; $c = $pair[1]
        $unchanged = $p.Status -eq $c.Status -and (& $comparable $p) -eq (& $comparable $c)
        if ($null -ne $ComparisonContext) {
            $changeIndex = if ($unchanged) { $null } else { $results.Count }
            & $addMatch $p $c $pair[2] $changeIndex
        }
        if ($unchanged) { continue }
        $changeType = if ($p.Status -in @('Fail', 'Warning') -and $c.Status -eq 'Pass') { 'Improved' }
                      elseif ($p.Status -eq 'Pass' -and $c.Status -in @('Fail', 'Warning')) { 'Regressed' }
                      elseif ($p.Status -eq 'Pass' -and $c.Status -notin $verdicts) { 'AssuranceLost' }
                      else { 'Modified' }
        $changeType, $note = & $noteFor (& $baseOf $c.CheckId) $changeType
        $results.Add([PSCustomObject]@{
            CheckId = $c.CheckId; Setting = $c.Setting; Category = $c.Category; Section = (& $sectionOf $c)
            ChangeType = $changeType
            PreviousStatus = $p.Status; CurrentStatus = $c.Status
            PreviousValue = $p.CurrentValue; CurrentValue = $c.CurrentValue
            Note = $note
        })
    }

    foreach ($c in $currLeft) {
        $base = & $baseOf $c.CheckId
        if ($null -ne $ComparisonContext) {
            $basis = if ($prevByBase.ContainsKey($base)) { 'Ambiguous' } else { 'Unmatched' }
            & $addMatch $null $c $basis $results.Count
        }
        $changeType = if ($CrossVersion -and -not $prevBases.ContainsKey($base)) { 'SchemaNew' } else { 'New' }
        $changeType, $note = & $noteFor $base $changeType
        $results.Add([PSCustomObject]@{
            CheckId = $c.CheckId; Setting = $c.Setting; Category = $c.Category; Section = (& $sectionOf $c)
            ChangeType = $changeType
            PreviousStatus = ''; CurrentStatus = $c.Status
            PreviousValue = ''; CurrentValue = $c.CurrentValue
            Note = $note
        })
    }

    foreach ($p in $prevLeft) {
        $base = & $baseOf $p.CheckId
        $schemaGone = $CrossVersion -and -not $currBases.ContainsKey($base) -and
                      ($registryBases.Count -eq 0 -or -not $registryBases.ContainsKey($base))
        $changeType, $note = & $noteFor $base $(if ($schemaGone) { 'SchemaRemoved' } else { 'Removed' })
        $results.Add([PSCustomObject]@{
            CheckId = $p.CheckId; Setting = $p.Setting; Category = $p.Category; Section = ''
            ChangeType = $changeType
            PreviousStatus = $p.Status; CurrentStatus = ''
            PreviousValue = $p.CurrentValue; CurrentValue = ''
            Note = $note
        })
    }

    if ($null -ne $ComparisonContext) { $ComparisonContext.matches = $matchesByRecord.ToArray() }
    return @($results)
}

function Compare-AssessmentBaseline {
    <#
    .SYNOPSIS
        Compares the current assessment results against a saved baseline.
    .DESCRIPTION
        Loads baseline JSON files from the given baseline folder and compares
        them with the security-config CSVs in the current assessment folder.
        Rows are paired on base CheckId plus Setting, not on the sub-numbered
        CheckId, and classified by Get-AssessmentDrift: Regressed,
        AssuranceLost (Pass to a non-verdict status), Improved, Modified, New,
        Removed, and in cross-version mode SchemaNew / SchemaRemoved. CheckChanged
        and LeftWindow mark differences that say nothing about the tenant.

        Unchanged checks are excluded from the returned list.
    .PARAMETER AssessmentFolder
        Path to the current assessment output folder (with live CSVs).
    .PARAMETER BaselineFolder
        Path to the named baseline folder created by Export-AssessmentBaseline.
    .PARAMETER RegistryVersion
        Registry data version of the current run (from controls/registry.json).
        Compared against the baseline manifest's RegistryVersion to decide
        whether to do a full or intersect-only comparison.
    .PARAMETER RegistryCheckIds
        Base CheckIds the current registry defines. Lets a cross-version
        comparison tell a check the registry dropped from one that produced no
        rows. Defaults to the checks in controls/registry.json.
    .PARAMETER AssessmentVersion
        M365-Assess version of the current run. Compared with the version in the
        baseline manifest to mark the checks that work differently since then.
        Defaults to the version of this module.
    .PARAMETER ComparisonContext
        Optional report metadata. Contains the exact row pairing and gaps in the comparison.
    .PARAMETER Sections
        Sections the current run requested. When both this and the baseline
        manifest list sections, the files of a section that ran on only one
        side are left out of the comparison, so an opt-in section such as
        Compromise is not reported as Removed (or New) because it was not
        requested this time (#1232). ComparisonContext.sectionsNotCompared
        lists them.
    .PARAMETER TenantGuid
        When supplied, reject baselines from a different tenant.
    .PARAMETER TenantId
        Tenant identity used for legacy domain-keyed baselines without a GUID.
    .OUTPUTS
        [PSCustomObject[]] One entry per changed check with fields:
          CheckId, Setting, Category, Section, ChangeType,
          PreviousStatus, CurrentStatus, PreviousValue, CurrentValue, Note
    .EXAMPLE
        $drift = Compare-AssessmentBaseline `
            -AssessmentFolder $assessmentFolder `
            -BaselineFolder '.\M365-Assessment\Baselines\Q1-2026_contoso.com'
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$AssessmentFolder,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$BaselineFolder,

        [Parameter()]
        [string]$RegistryVersion = '',

        [Parameter()]
        [string[]]$RegistryCheckIds,

        [string]$AssessmentVersion,

        [hashtable]$ComparisonContext,
        [string[]]$Sections,
        [string]$TenantGuid,
        [string]$TenantId
    )

    if (-not $AssessmentVersion) {
        $AssessmentVersion = "$((Import-PowerShellDataFile -LiteralPath (Join-Path -Path $PSScriptRoot -ChildPath '../M365-Assess.psd1')).ModuleVersion)"
    }
    $capture = $null -ne $ComparisonContext
    if ($capture) {
        $ComparisonContext.matches = @()
        $ComparisonContext.incomplete = $false
        $ComparisonContext.unsupported = $null
        $ComparisonContext.currentRegistryVersion = $RegistryVersion
        $ComparisonContext.currentVersion = $AssessmentVersion
    }

    if (-not (Test-Path -Path $BaselineFolder -PathType Container)) {
        if ($capture) { $ComparisonContext.incomplete = $true }
        Write-Error "Baseline folder not found: '$BaselineFolder'"
        return @()
    }

    # Read baseline manifest for version metadata
    $manifestData = $null
    $baselineRegistryVersion = ''
    $manifestPath = Join-Path -Path $BaselineFolder -ChildPath 'manifest.json'
    if (Test-Path -Path $manifestPath) {
        try {
            $manifestData = Get-Content -Path $manifestPath -Raw -ErrorAction Stop | ConvertFrom-Json
            $baselineRegistryVersion = $manifestData.RegistryVersion
        }
        catch { Write-Verbose "Drift: could not read manifest: $_" }
    }

    if ($capture) {
        $ComparisonContext.previousRegistryVersion = $baselineRegistryVersion
        $ComparisonContext.previousVersion = "$($manifestData.AssessmentVersion)"
        if (-not $manifestData) { $ComparisonContext.incomplete = $true }
    }
    # Folder names alone cannot override a conflicting manifest. Legacy
    # snapshots can identify tenants only by the original domain or ID.
    $guidConflict = $TenantGuid -and $manifestData.TenantGuid -and $manifestData.TenantGuid -ne $TenantGuid
    $legacyConflict = -not ($TenantGuid -and $manifestData.TenantGuid) -and $TenantId -and $manifestData.TenantId -and
        $manifestData.TenantId -notin @($TenantId, $TenantGuid) -and $manifestData.PrimaryDomain -ne $TenantId
    if ($guidConflict -or $legacyConflict) {
        if ($capture) {
            $ComparisonContext.incomplete = $true
            $ComparisonContext.unsupported = 'TenantMismatch'
        }
        Write-Warning 'Drift: baseline tenant does not match this assessment. Comparison skipped.'
        return @()
    }

    $crossVersionCompare = $RegistryVersion -and $baselineRegistryVersion -and ($RegistryVersion -ne $baselineRegistryVersion)

    # #1232: a section requested on only one side (typically the opt-in
    # Compromise section) is not compared. Map each collector file to its section.
    $previousSections = @($manifestData.Sections | Where-Object { $_ })
    $currentSections = @($Sections | Where-Object { $_ })
    $skipFileSection = @{}
    if ($previousSections.Count -gt 0 -and $currentSections.Count -gt 0) {
        $onlyPrevious = @($previousSections | Where-Object { $_ -notin $currentSections })
        $onlyCurrent = @($currentSections | Where-Object { $_ -notin $previousSections })
        if ($onlyPrevious.Count -or $onlyCurrent.Count) {
            if (-not (Get-Command -Name Get-AssessmentMaps -ErrorAction SilentlyContinue)) {
                . (Join-Path -Path $PSScriptRoot -ChildPath 'AssessmentMaps.ps1')
            }
            $assessmentMaps = Get-AssessmentMaps
            $fileSection = @{}
            foreach ($sectionName in $assessmentMaps.CollectorMap.Keys) {
                foreach ($collector in @($assessmentMaps.CollectorMap[$sectionName])) { $fileSection[$collector.Name] = $sectionName }
            }
            if ($assessmentMaps.DnsCollector) { $fileSection[$assessmentMaps.DnsCollector.Name] = 'Email' }
            # Written by Invoke-DnsAuthentication together with the DNS collector above.
            $fileSection['12b-DNS-Security-Config'] = 'Email'
            foreach ($fileName in @($fileSection.Keys)) {
                $owner = $fileSection[$fileName]
                if ($owner -in $onlyPrevious) { $skipFileSection["previous`n$fileName"] = $owner }
                if ($owner -in $onlyCurrent) { $skipFileSection["current`n$fileName"] = $owner }
            }
        }
    }
    $notCompared = [ordered]@{}
    $baselineSkippedRows = 0

    # Rows are kept as lists: pairing on the sub-numbered CheckId matched
    # different policies whenever collection order changed (#1051).
    $baselineRows = [System.Collections.Generic.List[object]]::new()
    $baselineJsonFiles = Get-ChildItem -Path $BaselineFolder -Filter '*.json' -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ne 'manifest.json' -and $_.Name -notlike '_*' }

    foreach ($jsonFile in $baselineJsonFiles) {
        try {
            $rows = Get-Content -Path $jsonFile.FullName -Raw -ErrorAction Stop | ConvertFrom-Json
            $skipSection = $skipFileSection["previous`n$($jsonFile.BaseName)"]
            foreach ($row in @($rows)) {
                if (-not $row.CheckId) { continue }
                if ($skipSection) {
                    $baselineSkippedRows++
                    $noteKey = "previous`n$skipSection"
                    if (-not $notCompared.Contains($noteKey)) { $notCompared[$noteKey] = [ordered]@{ section = $skipSection; ranIn = 'baseline'; checks = 0 } }
                    $notCompared[$noteKey].checks++
                    continue
                }
                $baselineRows.Add($row)
            }
        }
        catch {
            if ($capture) { $ComparisonContext.incomplete = $true }
            Write-Warning "Drift: could not load baseline file '$($jsonFile.Name)': $_"
        }
    }

    $currentRows = [System.Collections.Generic.List[object]]::new()
    $csvFiles = Get-ChildItem -Path $AssessmentFolder -Filter '*.csv' -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notlike '_*' }

    foreach ($csvFile in $csvFiles) {
        try {
            $rows = Import-Csv -Path $csvFile.FullName -ErrorAction Stop
            if (-not $rows) { continue }
            $firstRow = $rows | Select-Object -First 1
            $props = $firstRow.PSObject.Properties.Name
            if ('CheckId' -notin $props -or 'Status' -notin $props) { continue }

            # Derive a section label from the filename (e.g. '18b-Defender-Security-Config' -> 'Defender')
            $sectionLabel = $csvFile.BaseName -replace '^\d+[a-z]*-', '' -replace '-Security-Config$', '' -replace '-', ' '

            $skipSection = $skipFileSection["current`n$($csvFile.BaseName)"]
            if ($skipSection) {
                $noteKey = "current`n$skipSection"
                if (-not $notCompared.Contains($noteKey)) { $notCompared[$noteKey] = [ordered]@{ section = $skipSection; ranIn = 'current'; checks = 0 } }
                $notCompared[$noteKey].checks += @($rows | Where-Object { $_.CheckId }).Count
                continue
            }

            $ordinal = 0
            foreach ($row in $rows) {
                $ordinal++
                if ($row.CheckId) {
                    if ($capture) {
                        $row | Add-Member -NotePropertyName _FileName -NotePropertyValue $csvFile.Name -Force
                        $row | Add-Member -NotePropertyName _RecordOrdinal -NotePropertyValue $ordinal -Force
                    }
                    $row | Add-Member -MemberType NoteProperty -Name '_Section' -Value $sectionLabel -Force
                    $currentRows.Add($row)
                }
            }
        }
        catch {
            if ($capture) { $ComparisonContext.incomplete = $true }
            Write-Warning "Drift: could not read '$($csvFile.Name)': $_"
        }
    }

    if ($crossVersionCompare -and -not $PSBoundParameters.ContainsKey('RegistryCheckIds')) {
        $RegistryCheckIds = @()
        $registryPath = Join-Path -Path $PSScriptRoot -ChildPath '..\controls\registry.json'
        if (Test-Path -Path $registryPath) {
            try {
                $RegistryCheckIds = @((Get-Content -Path $registryPath -Raw | ConvertFrom-Json).checks | ForEach-Object { $_.checkId })
            }
            catch { Write-Verbose "Drift: could not read registry check ids: $_" }
        }
    }

    $driftResults = [System.Collections.Generic.List[PSCustomObject]]::new()

    if (-not (Get-Command -Name Update-DecisionDocument -ErrorAction SilentlyContinue)) {
        . (Join-Path -Path $PSScriptRoot -ChildPath '../Common/AssessmentDecisions.ps1')
    }
    $decisionRenames = @(Get-DecisionRename)
    $previousDecisions = @{}
    $currentDecisions = @{}
    $previousDocument = $null
    $currentDocument = $null
    foreach ($side in 'previous', 'current') {
        $folder = if ($side -eq 'previous') { $BaselineFolder } else { $AssessmentFolder }
        $map = if ($side -eq 'previous') { $previousDecisions } else { $currentDecisions }
        $sidecar = Join-Path -Path $folder -ChildPath '_Assessment-Decisions.json'
        if (Test-Path -LiteralPath $sidecar) {
            $document = Get-Content -LiteralPath $sidecar -Raw | ConvertFrom-Json
            # A baseline keeps the names and format of the release that saved it.
            Update-DecisionDocument -Document $document -Renames $decisionRenames
            if ($side -eq 'previous') { $previousDocument = $document } else { $currentDocument = $document }
            foreach ($decision in $document.decisions) {
                $map["$($decision.checkId)`n$($decision.setting)"] = $decision
            }
        }
    }

    # #1102: the sidecar text can stay the same while a decision stops (or starts)
    # applying: it expired, its approval date arrived, or the observation changed
    # so an accepted risk no longer matches. Evaluate each run's decisions against
    # that run's own findings and time, and compare the resulting state.
    $previousStates = @{}
    $currentStates = @{}
    $previousAsOf = $null
    if ($manifestData.SavedAt) {
        try { $previousAsOf = [datetimeoffset]$manifestData.SavedAt } catch { Write-Verbose "Drift: baseline SavedAt is not a date: $_" }
    }
    if (($previousDecisions.Count -or $currentDecisions.Count) -and $null -ne $previousAsOf) {
        $evaluations = @(
            @{ Rows = $baselineRows; Document = $previousDocument; AsOf = $previousAsOf; States = $previousStates }
            @{ Rows = $currentRows; Document = $currentDocument; AsOf = [datetimeoffset]::UtcNow; States = $currentStates }
        )
        foreach ($evaluation in $evaluations) {
            if (-not $evaluation.Document) { continue }
            # Copies: Add-AssessmentDecisions adds properties to what it is given.
            $copies = @($evaluation.Rows | ForEach-Object {
                    $scope = Resolve-DecisionScope -CheckId ([string]$_.CheckId -replace '\.\d+$', '') -Setting ([string]$_.Setting) -Renames $decisionRenames
                    [PSCustomObject]@{ CheckId = $scope.CheckId; Setting = $scope.Setting; Status = [string]$_.Status; CurrentValue = [string]$_.CurrentValue }
                })
            try { Add-AssessmentDecisions -Findings $copies -Document $evaluation.Document -AsOf $evaluation.AsOf }
            catch { Write-Verbose "Drift: could not evaluate assessor decisions: $_"; continue }
            foreach ($copy in $copies) {
                if ($copy.Decision) { $evaluation.States["$($copy.Decision.checkId)`n$($copy.Decision.setting)"] = [string]$copy.Decision.state }
            }
        }
    }

    foreach ($key in @(@($previousDecisions.Keys) + @($currentDecisions.Keys) | Sort-Object -Unique)) {
        $previous = ConvertTo-Json -InputObject $previousDecisions[$key] -Depth 8 -Compress
        $current = ConvertTo-Json -InputObject $currentDecisions[$key] -Depth 8 -Compress
        $scope = $key -split "`n", 2
        if ($previous -cne $current) {
            $driftResults.Add([PSCustomObject]@{
                CheckId = $scope[0]; Setting = $scope[1]; Category = 'Assessor decision'; Section = 'Assessor decisions'
                ChangeType = 'Modified'; PreviousStatus = ''; CurrentStatus = ''
                PreviousValue = $previous; CurrentValue = $current; Note = ''
            })
            continue
        }
        if ($null -eq $previousAsOf) { continue }
        $previousState = if ($previousStates.ContainsKey($key)) { $previousStates[$key] } else { 'NotMatched' }
        $currentState = if ($currentStates.ContainsKey($key)) { $currentStates[$key] } else { 'NotMatched' }
        if ($previousState -ceq $currentState) { continue }
        $driftResults.Add([PSCustomObject]@{
            CheckId = $scope[0]; Setting = $scope[1]; Category = 'Assessor decision'; Section = 'Assessor decisions'
            ChangeType = 'Modified'; PreviousStatus = ''; CurrentStatus = ''
            PreviousValue = "Decision state: $previousState"; CurrentValue = "Decision state: $currentState"; Note = ''
        })
    }
    $driftParams = @{
        Previous         = $baselineRows.ToArray()
        Current          = $currentRows.ToArray()
        CrossVersion     = [bool]$crossVersionCompare
        RegistryCheckIds = @($RegistryCheckIds | Where-Object { $_ })
        PreviousVersion  = "$($manifestData.AssessmentVersion)"
        CurrentVersion   = $AssessmentVersion
    }
    $decisionCount = $driftResults.Count
    if ($capture) {
        $driftParams.ComparisonContext = $ComparisonContext
        $ComparisonContext.sectionsNotCompared = @($notCompared.Values | ForEach-Object { [PSCustomObject]$_ })
        if ($null -ne $manifestData.CheckCount -and $manifestData.CheckCount -ne ($baselineRows.Count + $baselineSkippedRows)) {
            $ComparisonContext.incomplete = $true
        }
    }
    foreach ($row in @(Get-AssessmentDrift @driftParams)) { $driftResults.Add($row) }
    foreach ($note in $notCompared.Values) {
        $side = if ($note.ranIn -eq 'baseline') { 'only in the baseline' } else { 'only in this run' }
        Write-Verbose "Drift: $($note.section) ran $side; $($note.checks) check(s) not compared."
    }

    if ($capture -and $decisionCount) {
        # Decision changes precede observation changes in the workbook.
        foreach ($match in $ComparisonContext.matches) {
            if ($null -ne $match.changeIndex) { $match.changeIndex += $decisionCount }
        }
    }
    return @($driftResults)
}
