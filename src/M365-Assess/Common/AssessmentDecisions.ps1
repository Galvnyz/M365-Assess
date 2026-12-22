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
    }
    return $document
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
        Accepted risks must match the original observed value. Attestations apply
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
            elseif ($source.type -eq 'AcceptedRisk' -and ($finding.Status -notin @('Fail', 'Warning') -or [string]$finding.CurrentValue -cne $source.observedValue)) { $state = 'EvidenceChanged' }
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
