# A risk accepted by result must be renewed at least once a year (#1104). Keep in
# step with ReportModel.renewalLimit in assets/report/candidate/Model.jsx.
$script:DecisionRenewalDays = 366

function Get-DecisionRename {
    <#
    .SYNOPSIS
        Returns the check and setting names that changed between releases.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param([string]$Path = (Join-Path -Path $PSScriptRoot -ChildPath '../controls/setting-renames.json'))
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
    return @((Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json).renames)
}

function Resolve-DecisionScope {
    <#
    .SYNOPSIS
        Follows renames from a released check and setting name to today's name.
    .DESCRIPTION
        Names are matched exactly, including case. An asterisk stands for text that
        is filled in at run time, such as a policy name, and is carried over in order.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][AllowEmptyString()][string]$CheckId, [Parameter(Mandatory)][AllowEmptyString()][string]$Setting,
        [AllowEmptyCollection()][object[]]$Renames = @())
    # The limit only guards against a loop in the file; names change once or twice.
    for ($step = 0; $step -lt 20; $step++) {
        $next = $null
        foreach ($rename in $Renames) {
            if ($rename.from.checkId -ne $CheckId) { continue }
            $pattern = '^' + ([regex]::Escape($rename.from.setting) -replace '\\\*', '(.*)') + '$'
            $match = [regex]::Match($Setting, $pattern, [System.Text.RegularExpressions.RegexOptions]::Singleline)
            if (-not $match.Success) { continue }
            $parts = $rename.to.setting -split '\*'
            $name = $parts[0]
            for ($i = 1; $i -lt $parts.Count; $i++) { $name += $match.Groups[$i].Value + $parts[$i] }
            $next = [PSCustomObject]@{ CheckId = [string]$rename.to.checkId; Setting = $name }
            break
        }
        if (-not $next -or ($next.CheckId -ceq $CheckId -and $next.Setting -ceq $Setting)) { break }
        $CheckId = $next.CheckId
        $Setting = $next.Setting
    }
    return [PSCustomObject]@{ CheckId = $CheckId; Setting = $Setting }
}

function Update-DecisionDocument {
    <#
    .SYNOPSIS
        Brings a decisions document to the current format and check names.
    .DESCRIPTION
        Follows renamed checks and settings, so a decision survives a wording change,
        and writes the match rule that version 1.0 files left implicit. When a
        decision already exists under the new name, the older one is left alone and
        shows as unmatched instead of colliding with it.
    #>
    [CmdletBinding(SupportsShouldProcess = $false)]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Edits the object it is given and nothing else.')]
    param([Parameter(Mandatory)][object]$Document, [object[]]$Renames = (Get-DecisionRename))
    # The comparison reads saved files as they are, and one without a version must not end it.
    $Document | Add-Member -NotePropertyName schemaVersion -NotePropertyValue '1.1' -Force
    $taken = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($decision in $Document.decisions) { [void]$taken.Add("$($decision.checkId)`n$($decision.setting)") }
    foreach ($decision in $Document.decisions) {
        if ($decision.type -eq 'AcceptedRisk' -and -not $decision.match) {
            $decision | Add-Member -NotePropertyName match -NotePropertyValue 'ExactValue' -Force
        }
        $scope = Resolve-DecisionScope -CheckId $decision.checkId -Setting $decision.setting -Renames $Renames
        if ($scope.CheckId -ceq $decision.checkId -and $scope.Setting -ceq $decision.setting) { continue }
        if (-not $taken.Add("$($scope.CheckId)`n$($scope.Setting)")) { continue }
        Write-Verbose "Decision for $($decision.checkId) '$($decision.setting)' now follows $($scope.CheckId) '$($scope.Setting)'."
        $decision.checkId = $scope.CheckId
        $decision.setting = $scope.Setting
    }
}

function Import-AssessmentDecisions {
    <#
    .SYNOPSIS
        Validates a tenant-scoped assessor sidecar without changing observations.
    .DESCRIPTION
        -SkipTenantCheck validates the file's shape only. The orchestrator uses
        it before connecting, when the tenant GUID is not known yet, so a bad
        path or file fails in seconds instead of after every collector.
    #>
    [CmdletBinding()]
    param([string]$Path, [string]$TenantId, [switch]$SkipTenantCheck)
    if (-not $Path) { return $null }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Assessment decisions file not found: $Path" }
    $json = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop
    $schema = Join-Path -Path $PSScriptRoot -ChildPath '../schemas/assessment-decisions.schema.json'
    # Version 1.1 only adds optional fields, so check a 1.0 file against it too.
    $older = ConvertFrom-Json -InputObject $json -DateKind String
    if ($older.schemaVersion -ceq '1.0') {
        $older.schemaVersion = '1.1'
        $json = ConvertTo-Json -InputObject $older -Depth 10
    }
    if (-not (Test-Json -Json $json -SchemaFile $schema -ErrorAction Stop)) { throw 'Invalid assessment decisions.' }
    $document = ConvertFrom-Json -InputObject $json
    if (-not $SkipTenantCheck) {
        if (-not $TenantId) { throw 'Assessment decisions could not be checked: the tenant GUID was not collected. Include the Tenant section or connect to Microsoft Graph.' }
        if ($document.tenantId -ne $TenantId) { throw 'Assessment decisions tenantId must match the collected tenant GUID.' }
    }
    $keys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($decision in $document.decisions) {
        if (-not $keys.Add("$($decision.checkId)`n$($decision.setting)")) { throw 'Duplicate assessor decision scope.' }
        if ([datetimeoffset]$decision.expiresAt -le [datetimeoffset]$decision.approvedAt) { throw 'Decision expiry must follow approval.' }
        foreach ($field in @('setting', 'justification', 'approvedBy', 'evidence')) {
            if ([string]::IsNullOrWhiteSpace($decision.$field)) { throw "Decision $field must not be blank." }
        }
        if ($decision.match -eq 'SameResult' -and
            ([datetimeoffset]$decision.expiresAt - [datetimeoffset]$decision.approvedAt).TotalDays -gt $script:DecisionRenewalDays) {
            throw "A risk accepted by result must be renewed within 12 months: $($decision.checkId) $($decision.setting)."
        }
    }
    Update-DecisionDocument -Document $document
    return $document
}

function Find-SavedDecision {
    <#
    .SYNOPSIS
        Finds the newest decisions file saved with one of a tenant's baselines.
    .DESCRIPTION
        Every baseline keeps the decisions its run used. Only folders named for this
        tenant's GUID are considered, and the caller still checks the tenant inside
        the file. Returns nothing when no baseline holds decisions.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][string]$OutputFolder, [Parameter(Mandatory)][guid]$TenantGuid)
    $saved = foreach ($folder in @(Get-ChildItem -LiteralPath (Join-Path -Path $OutputFolder -ChildPath 'Baselines') -Directory -Filter "*_$TenantGuid" -ErrorAction SilentlyContinue)) {
        $path = Join-Path -Path $folder.FullName -ChildPath '_Assessment-Decisions.json'
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        # The manifest date survives copying the folder to another computer.
        $savedAt = [datetimeoffset]$folder.LastWriteTimeUtc
        try {
            $manifest = Get-Content -LiteralPath (Join-Path -Path $folder.FullName -ChildPath 'manifest.json') -Raw -ErrorAction Stop | ConvertFrom-Json
            if ($manifest.SavedAt) { $savedAt = [datetimeoffset]$manifest.SavedAt }
        }
        catch { Write-Verbose "Saved decisions: no usable manifest in $($folder.Name): $($_.Exception.Message)" }
        [PSCustomObject]@{ Path = $path; Label = $folder.Name -replace "_$TenantGuid$", ''; SavedAt = $savedAt }
    }
    return $saved | Sort-Object -Property SavedAt -Descending | Select-Object -First 1
}

function Get-DecisionExpiryWarning {
    <#
    .SYNOPSIS
        Returns warning text for decisions that have expired or soon will.
    .DESCRIPTION
        Looks only at decisions that still matter: active ones that keep a finding out
        of the open queue, and expired ones whose finding is open again. A decision for
        a check that now passes needs no renewal. Policy names stay out of the text
        because warnings go to the log.
    .PARAMETER Findings
        Findings that Add-AssessmentDecisions has already matched.
    .PARAMETER WarningDays
        How many days before expiry to start warning. 0 turns the early warning off.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param([AllowEmptyCollection()][object[]]$Findings, [int]$WarningDays = 30,
        [datetimeoffset]$AsOf = [datetimeoffset]::UtcNow)
    $describe = {
        param($Rows)
        $names = @($Rows | Sort-Object { [datetimeoffset]$_.Decision.expiresAt } | ForEach-Object {
            '{0} ({1:yyyy-MM-dd})' -f $_.Decision.checkId, ([datetimeoffset]$_.Decision.expiresAt).UtcDateTime })
        $text = @($names | Select-Object -First 5) -join ', '
        if ($names.Count -gt 5) { $text += " and $($names.Count - 5) more" }
        return $text
    }
    $noun = { param($Count) if ($Count -eq 1) { '1 assessor decision' } else { "$Count assessor decisions" } }
    $soon = @($Findings | Where-Object { $_.Decision.state -eq 'Active' -and [datetimeoffset]$_.Decision.expiresAt -le $AsOf.AddDays($WarningDays) })
    $expired = @($Findings | Where-Object { $_.Decision.state -eq 'Expired' -and $_.Actionable })
    if ($expired.Count) {
        $verb = if ($expired.Count -eq 1) { 'has expired and its finding is' } else { 'have expired and their findings are' }
        "$(& $noun $expired.Count) $verb open again: $(& $describe $expired)."
    }
    if ($soon.Count) {
        $verb = if ($soon.Count -eq 1) { 'expires' } else { 'expire' }
        "$(& $noun $soon.Count) $verb within $WarningDays days: $(& $describe $soon). Renew under Findings > Actions > Decisions in the report, or the findings open again."
    }
}

function Get-AssessmentDecisionTenant {
    <#
    .SYNOPSIS
        Returns the collected tenant GUID for an assessment folder, or ''.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$AssessmentFolder)
    $path = Join-Path -Path $AssessmentFolder -ChildPath '01-Tenant-Info.csv'
    if (-not (Test-Path -LiteralPath $path)) { return '' }
    $row = @(Import-Csv -LiteralPath $path) | Select-Object -First 1
    if ($row -and $row.TenantId) { return [string]$row.TenantId }
    return ''
}

function Import-AssessmentFolderDecisions {
    <#
    .SYNOPSIS
        Loads assessor decisions for report generation from an assessment folder.
    .DESCRIPTION
        An explicit -Path is always checked against the folder's collected tenant.
        Without one, the folder's own _Assessment-Decisions.json is used. The CLI
        writes that copy only after checking it against the tenant, so a run that
        skipped the Tenant section (no 01-Tenant-Info.csv) can still use it.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$AssessmentFolder, [string]$Path)
    $tenantId = Get-AssessmentDecisionTenant -AssessmentFolder $AssessmentFolder
    $skipTenantCheck = $false
    if (-not $Path) {
        $sidecar = Join-Path -Path $AssessmentFolder -ChildPath '_Assessment-Decisions.json'
        if (-not (Test-Path -LiteralPath $sidecar)) { return $null }
        $Path = $sidecar
        $skipTenantCheck = -not $tenantId
    }
    return Import-AssessmentDecisions -Path $Path -TenantId $tenantId -SkipTenantCheck:$skipTenantCheck
}

function Add-AssessmentDecisions {
    <#
    .SYNOPSIS
        Adds decision metadata; Status and CurrentValue always remain observations.
    .DESCRIPTION
        Matches a base check and exact setting, never a mutable sub-number alone.
        Accepted risks must match the original observed value, unless the assessor
        accepted the risk by result (match SameResult): then the value may change
        while the status is no worse than the one accepted. Attestations apply
        only to Review findings. Expired, future, ambiguous and changed evidence
        decisions stay visible but cannot remove findings from actionable work.
    #>
    [CmdletBinding()]
    param([AllowEmptyCollection()][object[]]$Findings, [object]$Document,
        [datetimeoffset]$AsOf = [datetimeoffset]::UtcNow)
    foreach ($finding in $Findings) {
        $baseId = $finding.CheckId -replace '\.\d+$', ''
        $scopedDecisions = @($Document.decisions | Where-Object { $_.checkId -eq $baseId -and $_.setting -ceq $finding.Setting })
        $decision = $null
        if ($scopedDecisions.Count -eq 1) {
            $source = $scopedDecisions[0]
            $state = 'Active'
            $instances = @($Findings | Where-Object { ($_.CheckId -replace '\.\d+$', '') -eq $baseId -and $_.Setting -ceq $finding.Setting })
            if ($instances.Count -ne 1) { $state = 'Ambiguous' }
            elseif ([datetimeoffset]$source.expiresAt -le $AsOf) { $state = 'Expired' }
            elseif ([datetimeoffset]$source.approvedAt -gt $AsOf) { $state = 'Future' }
            elseif ($source.type -eq 'ManualAttestation' -and $finding.Status -ne 'Review') { $state = 'Ineligible' }
            elseif ($source.type -eq 'AcceptedRisk') {
                $holds = if ($source.match -eq 'SameResult') { $finding.Status -eq 'Warning' -or $finding.Status -eq $source.observedStatus }
                else { [string]$finding.CurrentValue -ceq $source.observedValue }
                if ($finding.Status -notin @('Fail', 'Warning') -or -not $holds) { $state = 'EvidenceChanged' }
            }
            $decision = $source | Select-Object *
            $decision | Add-Member -NotePropertyName state -NotePropertyValue $state -Force
        }
        $finding | Add-Member -NotePropertyName Decision -NotePropertyValue $decision -Force
        $finding | Add-Member -NotePropertyName Actionable -NotePropertyValue ([bool]($finding.Status -in @('Fail','Warning','Review') -and -not ($decision -and $decision.state -eq 'Active'))) -Force
    }
}

function Get-ResultStatusLabel {
    <#
    .SYNOPSIS
        Names a result for the workbook, separating 'Not collected' from 'Unknown'.
    .DESCRIPTION
        An Unknown check is one whose data could not be read, unless the collector
        recorded how it obtained the data (CollectionMethod Direct, Derived or
        Inferred) and still could not settle the answer. Only the label changes:
        CSV, JSON, baselines and decisions keep the recorded status. Keep in step
        with outcome() in assets/report/candidate/Model.jsx.
    .PARAMETER Row
        A collector row with a Status and, when recorded, a CollectionMethod.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][object]$Row)
    if ($Row.Status -ne 'Unknown') { return [string]$Row.Status }
    $method = if ($Row.PSObject.Properties['CollectionMethod']) { [string]$Row.CollectionMethod } else { '' }
    if ($method -in @('Direct', 'Derived', 'Inferred')) { return 'Unknown' }
    return 'Not collected'
}

function Get-AssessmentCollectionState {
    <# .SYNOPSIS
        Summarizes collector completion separately from observed check scores.
    #>
    [CmdletBinding()]
    param([AllowEmptyCollection()][object[]]$Summary, [AllowEmptyCollection()][object[]]$Findings)
    $collectors = @($Summary | Select-Object Section, Collector, Status, Items, Error)
    $unavailable = @($Findings | Where-Object { $_.Status -in @('Unknown','Skipped','NotLicensed') }).Count
    # Not licensed checks count as unavailable but don't make the run Incomplete:
    # a missing licence is a tenant condition, not missing collection (#1231).
    $notCollected = @($Findings | Where-Object { $_.Status -in @('Unknown','Skipped') }).Count
    $incomplete = @($collectors | Where-Object { $_.Status -ne 'Complete' -or $_.Error }).Count
    return [ordered]@{
        state = if ($collectors.Count -eq 0) { 'Unspecified' } elseif ($incomplete -or $notCollected) { 'Incomplete' } else { 'Complete' }
        scope = 'Requested collectors only; completeness does not establish compliance.'
        unavailableFindings = $unavailable
        incompleteCollectors = $incomplete
        collectors = $collectors
    }
}
