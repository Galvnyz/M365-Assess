<#
.SYNOPSIS
    Backfills checks that a collector never reported because of a collection error (#1049).
.DESCRIPTION
    Collectors log a warning and continue when a call fails, and the check that
    depended on it then produces no row. A missing row is absent from the report
    and from every score denominator, so a reader cannot tell "skipped by an
    error" from "does not exist".

    After a collector runs, the orchestrator compares the checks the collector
    can emit with the rows it returned. When the collector reported a problem,
    each check with no row gets one Unknown row that says it was not evaluated
    and why. The status is chosen here, once, from structured input; collectors
    never write it themselves.

      Get-CollectorCheckId        Registry checks a collector script can emit,
                                  read from its string literals (comments and
                                  longer strings are ignored).
      Test-CollectorOwnWarning    Whether a captured warning was written by
                                  M365-Assess code rather than by a Microsoft
                                  module. This replaces matching warning text.
      Get-NotEvaluatedResult      The Unknown rows for checks with no result.
#>

$script:CollectorCheckIdCache = @{}

function Test-NotProvisionedMessage {
    <#
    .SYNOPSIS
        True when an error says the workload is not provisioned for the tenant (#1246).
    .DESCRIPTION
        Intune answers every /deviceManagement call with "Request not applicable
        to target tenant" when the tenant has no Intune plan, and SharePoint
        answers "Tenant does not have a SPO license". Those are licensing facts,
        not collection failures, so the checks that depend on them are
        NotLicensed and the collector is not Partial or Failed.
    .PARAMETER Message
        Error or warning text.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [AllowNull()]
        [string]$Message
    )

    if (-not $Message) { return $false }
    return [bool]($Message -match 'Request not applicable to target tenant|Tenant does not have an? (SPO|SharePoint( Online)?) licen[cs]e')
}

function Get-UnlicensedWorkload {
    <#
    .SYNOPSIS
        Names the workload a collector needs when the tenant has no active plan for it (#1246).
    .DESCRIPTION
        A collector map entry may declare LicensedBy = 'Intune', 'SharePoint' or
        'Teams'. When the tenant's active service plans were read and none of
        them belongs to that workload, the workload name is returned and the
        orchestrator reports the collector's checks as NotLicensed without
        running it. Plans are matched by name prefix so government variants
        (for example SHAREPOINTENTERPRISE_GOV) count. When the plans could not
        be read nothing is returned and the collector runs as usual.
    .PARAMETER Collector
        The collector map entry.
    .PARAMETER TenantLicenses
        Hashtable from Resolve-TenantLicenses (ActiveServicePlans HashSet).
    .OUTPUTS
        System.String - the workload name, or nothing when the collector should run.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Collector,

        [Parameter()]
        [AllowNull()]
        [object]$TenantLicenses
    )

    if (-not $Collector.ContainsKey('LicensedBy') -or -not $Collector.LicensedBy) { return }
    if (-not $TenantLicenses -or -not $TenantLicenses.ActiveServicePlans -or $TenantLicenses.ActiveServicePlans.Count -eq 0) { return }

    $planPattern = switch ([string]$Collector.LicensedBy) {
        'Intune'     { '^INTUNE' }
        'SharePoint' { '^SHAREPOINT' }
        'Teams'      { '^TEAMS(1|_GOV|_AR_GCCHIGH|_AR_DOD)$' }
        default      { $null }
    }
    if (-not $planPattern) { return }
    if (@($TenantLicenses.ActiveServicePlans | Where-Object { "$_" -match $planPattern }).Count -gt 0) { return }
    return [string]$Collector.LicensedBy
}

function ConvertTo-NotLicensedResult {
    <#
    .SYNOPSIS
        Turns Unknown rows whose cause is an unprovisioned workload into NotLicensed (#1246).
    .PARAMETER Rows
        Collector rows. Rows are changed in place and returned.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [Parameter()]
        [AllowNull()]
        [AllowEmptyCollection()]
        [object[]]$Rows = @()
    )

    foreach ($row in @($Rows)) {
        if ($null -eq $row) { continue }
        if ($row.PSObject.Properties['Status'] -and $row.Status -eq 'Unknown') {
            $why = "$(if ($row.PSObject.Properties['Limitations']) { $row.Limitations }) $(if ($row.PSObject.Properties['CurrentValue']) { $row.CurrentValue })"
            if (Test-NotProvisionedMessage -Message $why) {
                $row.Status = 'NotLicensed'
                $row.CurrentValue = 'Not licensed'
                if ($row.PSObject.Properties['Remediation']) {
                    $row.Remediation = 'Not assessed: this service is not provisioned for the tenant, so the setting does not apply. Re-run after licensing the service to assess it.'
                }
            }
        }
        $row
    }
}

function Get-CollectorCheckId {
    <#
    .SYNOPSIS
        Lists the registry CheckIds a collector script can emit.
    .DESCRIPTION
        Tokenizes the collector and the sibling check files it dot-sources
        (for example Entra/EntraAdminRoleChecks.ps1) and returns every string
        literal that is exactly a registry CheckId. Shared helpers under
        ..\Common are not followed. Results are cached per script.
    .PARAMETER ScriptPath
        Full path of the collector script.
    .PARAMETER RegistryCheckId
        CheckIds the registry defines. Only these are returned.
    .OUTPUTS
        System.String[] - sorted, unique base CheckIds.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [string]$ScriptPath,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$RegistryCheckId
    )

    if (-not (Test-Path -LiteralPath $ScriptPath)) { return @() }
    $key = (Resolve-Path -LiteralPath $ScriptPath).ProviderPath
    if (-not $script:CollectorCheckIdCache.ContainsKey($key)) {
        $files = [System.Collections.Generic.List[string]]::new()
        $files.Add($key)
        $dir = Split-Path -Path $key -Parent
        $text = Get-Content -LiteralPath $key -Raw
        foreach ($m in [regex]::Matches($text, "-ChildPath\s+'([^'\\/]+\.ps1)'")) {
            $sibling = Join-Path -Path $dir -ChildPath $m.Groups[1].Value
            if ((Test-Path -LiteralPath $sibling) -and -not $files.Contains($sibling)) { $files.Add($sibling) }
        }

        $found = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($file in $files) {
            $tokens = $null; $parseErrors = $null
            $null = [System.Management.Automation.Language.Parser]::ParseFile($file, [ref]$tokens, [ref]$parseErrors)
            foreach ($t in $tokens) {
                if ($t -is [System.Management.Automation.Language.StringToken] -and
                    $t.Value -match '^[A-Z][A-Z0-9]*(-[A-Z0-9]+)*-\d{3}$') {
                    [void]$found.Add($t.Value)
                }
            }
        }
        $script:CollectorCheckIdCache[$key] = @($found)
    }

    $registrySet = [System.Collections.Generic.HashSet[string]]::new([string[]]@($RegistryCheckId), [System.StringComparer]::Ordinal)
    return @($script:CollectorCheckIdCache[$key] | Where-Object { $registrySet.Contains($_) } | Sort-Object -Unique)
}

function Test-CollectorOwnWarning {
    <#
    .SYNOPSIS
        True when a captured warning came from M365-Assess code (#1049).
    .DESCRIPTION
        A WarningRecord carries the invocation of the command that wrote it.
        A warning written by a collector or a shared helper comes from a script
        file under the module root; one written by a Microsoft module (for
        example an Exchange Online deprecation notice) does not. Only the first
        kind is a collection problem in this tool.
    .PARAMETER Warning
        A captured WarningRecord.
    .PARAMETER SourceRoot
        The module's source folder.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        [object]$Warning,

        [Parameter(Mandatory)]
        [string]$SourceRoot
    )

    if ($Warning -isnot [System.Management.Automation.WarningRecord]) { return $false }
    $command = if ($Warning.InvocationInfo) { $Warning.InvocationInfo.MyCommand } else { $null }
    $file = if ($command -and $command.PSObject.Properties['ScriptBlock'] -and $command.ScriptBlock) { $command.ScriptBlock.File } else { $null }
    if (-not $file) { return $false }

    $root = [System.IO.Path]::GetFullPath($SourceRoot).TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar)
    $full = [System.IO.Path]::GetFullPath($file)
    return $full.StartsWith($root + [System.IO.Path]::DirectorySeparatorChar, [System.StringComparison]::OrdinalIgnoreCase)
}

function Get-NotEvaluatedResult {
    <#
    .SYNOPSIS
        Unknown rows for the checks a collector can emit that produced no row (#1049).
    .PARAMETER ScriptPath
        Full path of the collector script.
    .PARAMETER Rows
        Rows the collector returned (may be empty).
    .PARAMETER Reason
        The collection problem, usually the first warning or the error message.
    .PARAMETER Registry
        Hashtable from Import-ControlRegistry.
    .PARAMETER CheckId
        Base CheckIds this collector run owns. Needed when several collector
        entries run the same script in different modes (the Compromise
        collectors): without it, a problem in one mode would backfill the checks
        the other modes already scored. Empty means every check the script names.
    .OUTPUTS
        PSCustomObject[] in the collector row shape, Status 'Unknown'.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param(
        [Parameter(Mandatory)]
        [string]$ScriptPath,

        [Parameter()]
        [AllowNull()]
        [AllowEmptyCollection()]
        [object[]]$Rows = @(),

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Reason,

        [Parameter()]
        [hashtable]$Registry = @{},

        [Parameter()]
        [AllowNull()]
        [AllowEmptyCollection()]
        [string[]]$CheckId = @()
    )

    if (-not $Registry -or $Registry.Count -eq 0) { return @() }
    $registryIds = @($Registry.Keys | Where-Object { $_ -ne '__cisReverseLookup' -and $Registry[$_].hasAutomatedCheck -ne $false })
    $possible = @(Get-CollectorCheckId -ScriptPath $ScriptPath -RegistryCheckId $registryIds)
    $owned = @($CheckId | Where-Object { $_ })
    if ($owned.Count -gt 0) { $possible = @($possible | Where-Object { $_ -in $owned }) }
    if ($possible.Count -eq 0) { return @() }

    $emitted = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($row in @($Rows)) {
        if ($row -and $row.PSObject.Properties['CheckId'] -and $row.CheckId) {
            [void]$emitted.Add(([string]$row.CheckId -replace '\.\d+$', ''))
        }
    }

    $reasonText = (("$Reason" -split "`r?`n")[0]).Trim()
    if (-not $reasonText) { $reasonText = 'the collector reported an error' }
    if ($reasonText.Length -gt 300) { $reasonText = $reasonText.Substring(0, 300) + '...' }
    $collector = [System.IO.Path]::GetFileNameWithoutExtension($ScriptPath)

    # A workload the tenant is not licensed for is a result, not a gap (#1246)
    $notLicensed = Test-NotProvisionedMessage -Message $reasonText
    $missing = @($possible | Where-Object { -not $emitted.Contains($_) })
    foreach ($id in $missing) {
        $entry = $Registry[$id]
        [PSCustomObject]@{
            Category           = if ($entry.category) { [string]$entry.category } else { 'Evidence collection' }
            Setting            = if ($entry.name) { [string]$entry.name } else { $id }
            CurrentValue       = if ($notLicensed) { 'Not licensed' } else { 'Not evaluated: collection error' }
            RecommendedValue   = ''
            Status             = if ($notLicensed) { 'NotLicensed' } else { 'Unknown' }
            CheckId            = "$id.1"
            Remediation        = if ($notLicensed) { 'Not assessed: this service is not provisioned for the tenant, so the setting does not apply. Re-run after licensing the service to assess it.' } else { 'Resolve the collection problem described under Limitations and run the assessment again. No conclusion can be drawn from this result.' }
            IntentDesign       = $false
            Evidence           = $null
            ObservedValue      = $null
            ExpectedValue      = $null
            EvidenceSource     = $collector
            EvidenceTimestamp  = $null
            CollectionMethod   = 'Not collected'
            PermissionRequired = $null
            Confidence         = $null
            Limitations        = if ($notLicensed) { "Not assessed: $reasonText" } else { "Not evaluated: $collector reported a problem and this check produced no result. First problem: $reasonText" }
        }
    }
}

function Write-NotEvaluatedCsv {
    <#
    .SYNOPSIS
        Writes the not-evaluated rows of a collector that produced nothing (#1049).
    .DESCRIPTION
        Used when a collector was skipped or stopped with an error, so the
        checks it owns still appear in the report, the XLSX and the JSON, as
        Unknown. Returns the number of rows written (0 when the collector owns
        no registry checks).
    .PARAMETER ScriptPath
        Full path of the collector script.
    .PARAMETER CsvPath
        Path of the collector's CSV.
    .PARAMETER Reason
        Why the collector produced nothing.
    .PARAMETER Label
        Collector label, for the CSV export log line.
    .PARAMETER CheckId
        Base CheckIds this collector run owns (see Get-NotEvaluatedResult).
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)]
        [string]$ScriptPath,

        [Parameter(Mandatory)]
        [string]$CsvPath,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Reason,

        [Parameter()]
        [string]$Label = '',

        [Parameter()]
        [AllowNull()]
        [AllowEmptyCollection()]
        [string[]]$CheckId = @()
    )

    $registry = Get-Variable -Name 'M365AssessRegistry' -Scope Global -ValueOnly -ErrorAction SilentlyContinue
    if (-not $registry) { return 0 }
    $rows = @(Get-NotEvaluatedResult -ScriptPath $ScriptPath -Rows @() -Reason $Reason -Registry $registry -CheckId $CheckId)
    if ($rows.Count -eq 0) { return 0 }
    return [int](Export-AssessmentCsv -Path $CsvPath -Data $rows -Label $Label)
}
