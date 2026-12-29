<#
.SYNOPSIS
    Shared helpers for security-config collectors.
.DESCRIPTION
    Provides the standard Add-SecuritySetting and Export-SecurityConfigReport
    functions used by all security-config collectors (EXO, Entra, Defender,
    SharePoint, Teams, Intune, Forms, Compliance, DNS). Centralizes the output
    contract, CheckId sub-numbering, progress tracking, and CSV export logic
    that was previously duplicated in each collector.

    Dot-source this file at the top of each security-config collector:
        . "$PSScriptRoot\..\Common\SecurityConfigHelper.ps1"
.NOTES
    Author: Daren9m
#>

function Initialize-SecurityConfig {
    <#
    .SYNOPSIS
        Creates the standard settings collection and CheckId counter for a security-config collector.
    .OUTPUTS
        Hashtable with Settings (List[PSCustomObject]) and CheckIdCounter (hashtable).
    .EXAMPLE
        $ctx = Initialize-SecurityConfig
        $settings = $ctx.Settings
        $checkIdCounter = $ctx.CheckIdCounter
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param()

    $ctx = @{
        Settings       = [System.Collections.Generic.List[PSCustomObject]]::new()
        CheckIdCounter = @{}
        EvidenceGaps   = @{}
    }
    # #958 -- record the active context so the shared Add-Setting wrapper can find
    # Settings + CheckIdCounter without each collector redefining a local wrapper.
    # Dot-sourced per collector, so $script: is the collector's own scope and each
    # Initialize-SecurityConfig call resets it; sequential collectors stay isolated.
    $script:ActiveSecurityConfig = $ctx
    $ctx
}

function Add-Setting {
    <#
    .SYNOPSIS
        Adds a finding to the active collector context (#958).
    .DESCRIPTION
        Canonical replacement for the ~60 per-collector local Add-Setting wrappers.
        Pulls Settings + CheckIdCounter from the script-scoped active context that
        Initialize-SecurityConfig records, then forwards every other argument to
        Add-SecuritySetting. Call Initialize-SecurityConfig first.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Category,

        [Parameter(Mandatory)]
        [string]$Setting,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$CurrentValue,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$RecommendedValue,

        [Parameter(Mandatory)]
        [ValidateSet('Pass', 'Fail', 'Warning', 'Review', 'Info', 'Skipped', 'Unknown', 'NotApplicable', 'NotLicensed')]
        [string]$Status,

        [Parameter()]
        [string]$CheckId = '',

        [Parameter()]
        [string]$Remediation = '',

        [Parameter()]
        [switch]$IntentDesign,

        [Parameter()]
        [PSCustomObject]$Evidence = $null,

        [Parameter()]
        [string]$ObservedValue = '',

        [Parameter()]
        [string]$ExpectedValue = '',

        [Parameter()]
        [string]$EvidenceSource = '',

        [Parameter()]
        [string]$EvidenceTimestamp = '',

        [Parameter()]
        [ValidateSet('', 'Direct', 'Derived', 'Inferred', 'Not collected')]
        [string]$CollectionMethod = '',

        [Parameter()]
        [string]$PermissionRequired = '',

        [Parameter()]
        [Nullable[double]]$Confidence = $null,

        [Parameter()]
        [string]$Limitations = '',

        # Values the verdict was computed from, keyed by the property name the
        # service returns (#1050). When any is missing, "not on" and "not over
        # the limit" cannot be told apart from "not returned", so the result
        # becomes Unknown instead of a Pass or Fail reached on $null.
        [Parameter()]
        [System.Collections.IDictionary]$RequiredValue = $null
    )

    if (-not $script:ActiveSecurityConfig) {
        throw "Add-Setting was called before Initialize-SecurityConfig. Each collector must call Initialize-SecurityConfig before adding settings."
    }

    # Evidence-gap guard (#1048): when a data source this check depends on could
    # not be read, the collector's verdict was reached on an empty stand-in, not
    # on tenant data. Replace it with Unknown here so no caller can turn "we
    # could not look" into Pass or Fail.
    $forward = @{} + $PSBoundParameters
    $forward.Remove('RequiredValue')
    if ($RequiredValue -and $Status -notin @('Unknown', 'Skipped', 'NotApplicable', 'NotLicensed', 'Info')) {
        $missing = @(foreach ($key in $RequiredValue.Keys) {
            $value = $RequiredValue[$key]
            if ($null -eq $value -or ($value -is [string] -and [string]::IsNullOrWhiteSpace($value))) { [string]$key }
        })
        if ($missing.Count -gt 0) {
            $names = ($missing | Sort-Object) -join ', '
            $where = if ($EvidenceSource) { " by $EvidenceSource" } else { '' }
            $forward['Status']       = 'Unknown'
            $forward['CurrentValue'] = "Not evaluated: $names not returned"
            $forward['Remediation']  = 'The service did not return the setting this check reads. Confirm the value in the admin center and run the check again.'
            $forward['Limitations']  = (@($Limitations, "Missing value: $names was not returned$where, so the result cannot be read as on or off.") | Where-Object { $_ }) -join ' '
            $forward['CollectionMethod'] = 'Not collected'
            foreach ($stale in 'Evidence', 'ObservedValue', 'Confidence') { $forward.Remove($stale) }
            $Status = 'Unknown'
            $Limitations = $forward['Limitations']
        }
    }
    $gaps = @()
    if ($CheckId -and $script:ActiveSecurityConfig.EvidenceGaps -and
        $script:ActiveSecurityConfig.EvidenceGaps.ContainsKey($CheckId)) {
        $gaps = @($script:ActiveSecurityConfig.EvidenceGaps[$CheckId])
    }
    if ($gaps.Count -gt 0) {
        $gapNote = 'Evidence unavailable: ' + (($gaps | ForEach-Object { "$($_.Source) ($($_.Reason))" }) -join '; ') + '.'
        $blocking = @($gaps | Where-Object { $_.Status -contains $Status })
        if ($blocking.Count -gt 0) {
            $sources = ($blocking | ForEach-Object { $_.Source } | Select-Object -Unique) -join ', '
            $forward['Status']       = 'Unknown'
            $forward['CurrentValue'] = "Not evaluated: could not read $sources"
            $forward['Remediation']  = 'Resolve the collection problem described under Limitations and run the check again. No conclusion can be drawn from this result.'
            $forward['CollectionMethod'] = 'Not collected'
            foreach ($stale in 'Evidence', 'ObservedValue', 'Confidence') { $forward.Remove($stale) }
            $firstGap = $blocking[0]
            if (-not $forward['EvidenceSource'] -and $firstGap.EvidenceSource) { $forward['EvidenceSource'] = $firstGap.EvidenceSource }
            if (-not $forward['PermissionRequired'] -and $firstGap.PermissionRequired) { $forward['PermissionRequired'] = $firstGap.PermissionRequired }
        }
        $forward['Limitations'] = (@($Limitations, $gapNote) | Where-Object { $_ }) -join ' '
    }

    Add-SecuritySetting -Settings $script:ActiveSecurityConfig.Settings `
        -CheckIdCounter $script:ActiveSecurityConfig.CheckIdCounter @forward
}

function Register-EvidenceGap {
    <#
    .SYNOPSIS
        Records that a data source could not be read, so dependent checks report Unknown (#1048).
    .DESCRIPTION
        Call from the catch block of a fetch (or after a per-item lookup failed).
        From then on the shared Add-Setting rewrites any result for the listed
        CheckIds whose status is in -Status to Unknown, with the source and
        reason in Limitations. Results with other statuses are kept and gain
        the same Limitations note, so a verified violation stays visible.

        Checks that never emit a row (for example because their block was
        skipped) get an Unknown row from Complete-EvidenceGap, which
        Export-SecurityConfigReport runs automatically.
    .PARAMETER Source
        Plain name of what could not be read, for example 'Conditional Access policies'.
    .PARAMETER Reason
        Why. Usually the caught error. Trimmed to its first line.
    .PARAMETER CheckId
        Base CheckIds whose conclusions depend on the source.
    .PARAMETER Status
        Statuses that cannot be trusted without the source. Defaults to every
        status that states a conclusion about the tenant. Pass only 'Pass' when
        a found violation is still valid (per-item lookup errors).
    .PARAMETER Category
        Category for rows created by Complete-EvidenceGap.
    .PARAMETER SettingName
        Optional map of CheckId to Setting name for rows created by
        Complete-EvidenceGap. Falls back to the registry name, then the CheckId.
    .PARAMETER EvidenceSource
        Endpoint or cmdlet that failed.
    .PARAMETER PermissionRequired
        Permission needed to read the source.
    .EXAMPLE
        Register-EvidenceGap -Source 'Conditional Access policies' -Reason "$_" -CheckId 'CA-MFA-ALL-001', 'CA-LEGACYAUTH-001'
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Source,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Reason,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string[]]$CheckId,

        [Parameter()]
        [ValidateSet('Pass', 'Fail', 'Warning', 'Review', 'Info')]
        [string[]]$Status = @('Pass', 'Fail', 'Warning', 'Review'),

        [Parameter()]
        [string]$Category = '',

        [Parameter()]
        [hashtable]$SettingName = @{},

        [Parameter()]
        [string]$EvidenceSource = '',

        [Parameter()]
        [string]$PermissionRequired = ''
    )

    if (-not $script:ActiveSecurityConfig) {
        throw 'Register-EvidenceGap was called before Initialize-SecurityConfig.'
    }
    if (-not $script:ActiveSecurityConfig.EvidenceGaps) { $script:ActiveSecurityConfig.EvidenceGaps = @{} }

    # A Graph request error starts with the address, and the status is on the next line.
    # The status says why the read failed, and the query says nothing to a reader.
    $reasonText = (("$Reason" -split "`r?`n")[0]).Trim()
    if ($Reason -match '^\s*(?<request>(?:GET|POST) https?://[^\s?]+)[^\r\n]*\r?\nHTTP/[\d.]+ (?<answer>\d{3}\b[ \w]*)') {
        $reasonText = "HTTP $($Matches.answer.Trim()), $($Matches.request)"
    }
    if (-not $reasonText) { $reasonText = 'no detail returned' }
    if ($reasonText.Length -gt 300) { $reasonText = $reasonText.Substring(0, 300) + '...' }

    foreach ($id in $CheckId) {
        if (-not $script:ActiveSecurityConfig.EvidenceGaps.ContainsKey($id)) {
            $script:ActiveSecurityConfig.EvidenceGaps[$id] = [System.Collections.Generic.List[PSCustomObject]]::new()
        }
        $script:ActiveSecurityConfig.EvidenceGaps[$id].Add([PSCustomObject]@{
            Source             = $Source
            Reason             = $reasonText
            Status             = @($Status)
            Category           = $Category
            SettingName        = if ($SettingName.ContainsKey($id)) { [string]$SettingName[$id] } else { '' }
            EvidenceSource     = $EvidenceSource
            PermissionRequired = $PermissionRequired
        })
    }
}

function Complete-EvidenceGap {
    <#
    .SYNOPSIS
        Emits an Unknown row for every evidence-gap CheckId that produced no row (#1048).
    .DESCRIPTION
        A check whose block was skipped or threw after its source failed would
        otherwise vanish from the report. Returns the rows it added.
        Export-SecurityConfigReport calls this; collectors need not.
    .OUTPUTS
        PSCustomObject[] of the rows added (empty when nothing was missing).
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param()

    $ctx = $script:ActiveSecurityConfig
    if (-not $ctx -or -not $ctx.EvidenceGaps -or $ctx.EvidenceGaps.Count -eq 0) { return @() }

    $added = [System.Collections.Generic.List[PSCustomObject]]::new()
    $reg = Get-Variable -Name 'M365AssessRegistry' -Scope Global -ErrorAction SilentlyContinue
    foreach ($id in @($ctx.EvidenceGaps.Keys | Sort-Object)) {
        if ($ctx.CheckIdCounter.ContainsKey($id)) { continue }
        $gaps = @($ctx.EvidenceGaps[$id])
        $entry = if ($reg -and $reg.Value -and $reg.Value.ContainsKey($id)) { $reg.Value[$id] } else { $null }

        $name = ($gaps | Where-Object { $_.SettingName } | Select-Object -First 1).SettingName
        if (-not $name -and $entry -and $entry.name) { $name = [string]$entry.name }
        if (-not $name) { $name = $id }
        $category = ($gaps | Where-Object { $_.Category } | Select-Object -First 1).Category
        if (-not $category -and $entry -and $entry.category) { $category = [string]$entry.category }
        if (-not $category) { $category = 'Evidence collection' }

        $before = $ctx.Settings.Count
        $rowParams = @{
            Category         = $category
            Setting          = $name
            CurrentValue     = ''
            RecommendedValue = ''
            Status           = $gaps[0].Status[0]
            CheckId          = $id
        }
        # Routed through Add-Setting so the row gets the same Unknown wording
        # and Limitations as a rewritten verdict.
        Add-Setting @rowParams
        for ($i = $before; $i -lt $ctx.Settings.Count; $i++) { $added.Add($ctx.Settings[$i]) }
    }
    return $added.ToArray()
}

function Add-SecuritySetting {
    <#
    .SYNOPSIS
        Adds a security configuration finding to the collector's settings list.
    .DESCRIPTION
        Standard output contract for all security-config collectors. Handles
        CheckId sub-numbering (e.g., EXO-AUTH-001 becomes EXO-AUTH-001.1,
        EXO-AUTH-001.2) and invokes real-time progress tracking when available.
    .PARAMETER Settings
        The List[PSCustomObject] collection to add the finding to.
    .PARAMETER CheckIdCounter
        Hashtable tracking sub-number counts per base CheckId.
    .PARAMETER Category
        Logical grouping for the setting (e.g., 'Authentication', 'External Sharing').
    .PARAMETER Setting
        Human-readable name of the setting being checked.
    .PARAMETER CurrentValue
        The actual value found in the tenant.
    .PARAMETER RecommendedValue
        The expected/recommended value per the benchmark.
    .PARAMETER Status
        Assessment result: Pass, Fail, Warning, Review, or Info.
    .PARAMETER CheckId
        Registry check identifier (e.g., 'EXO-AUTH-001'). Sub-numbered automatically.
    .PARAMETER Remediation
        Guidance for fixing a non-passing result.
    .PARAMETER Evidence
        Optional structured evidence object attached to the finding (serialized to JSON in the report).
        Free-form -- prefer the typed evidence fields below for new code.
    .PARAMETER ObservedValue
        Machine-readable representation of what the tenant returned. CurrentValue is the
        human-readable summary; ObservedValue is the raw value (e.g. boolean, GUID, count).
    .PARAMETER ExpectedValue
        Machine-readable representation of what the benchmark expects. Companion to ObservedValue.
    .PARAMETER EvidenceSource
        The Graph endpoint, EXO cmdlet, or DNS query that produced the data
        (e.g. 'Get-AdminAuditLogConfig', '/identity/conditionalAccess/policies').
    .PARAMETER EvidenceTimestamp
        UTC ISO-8601 timestamp of when the upstream data was collected. Leave empty
        if the collector does not have a precise collection time -- do not synthesize one.
    .PARAMETER CollectionMethod
        How the value was determined: 'Direct' (read from API), 'Derived' (computed
        from API output), 'Inferred' (best-effort based on partial data) or
        'Not collected' (the data could not be read). An Unknown result with one of
        the first three is shown as Unknown; any other Unknown as Not collected.
    .PARAMETER PermissionRequired
        The Graph scope or RBAC role used to produce this finding (e.g. 'Policy.Read.All',
        'Exchange Online: View-Only Configuration'). Lets auditors verify the access path.
    .PARAMETER Confidence
        Number from 0.0 to 1.0 indicating confidence in the finding. Null = unspecified.
        Distinguishes 'this is definitely Pass' (1.0) from 'best-effort given missing scopes' (e.g. 0.6).
    .PARAMETER Limitations
        Free-text note explaining caveats (e.g. 'Required Reports.Read.All which was not
        granted; counted user signins from /auditLogs/signIns instead').
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [System.Collections.Generic.List[PSCustomObject]]$Settings,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [hashtable]$CheckIdCounter,

        [Parameter(Mandatory)]
        [string]$Category,

        [Parameter(Mandatory)]
        [string]$Setting,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$CurrentValue,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$RecommendedValue,

        [Parameter(Mandatory)]
        [ValidateSet('Pass', 'Fail', 'Warning', 'Review', 'Info', 'Skipped', 'Unknown', 'NotApplicable', 'NotLicensed')]
        [string]$Status,

        [Parameter()]
        [string]$CheckId = '',

        [Parameter()]
        [string]$Remediation = '',

        [Parameter()]
        [switch]$IntentDesign,

        [Parameter()]
        [PSCustomObject]$Evidence = $null,

        # D1 #785 -- standardized evidence schema (all optional; empty by default)
        [Parameter()]
        [string]$ObservedValue = '',

        [Parameter()]
        [string]$ExpectedValue = '',

        [Parameter()]
        [string]$EvidenceSource = '',

        [Parameter()]
        [string]$EvidenceTimestamp = '',

        [Parameter()]
        [ValidateSet('', 'Direct', 'Derived', 'Inferred', 'Not collected')]
        [string]$CollectionMethod = '',

        [Parameter()]
        [string]$PermissionRequired = '',

        [Parameter()]
        [Nullable[double]]$Confidence = $null,

        [Parameter()]
        [string]$Limitations = ''
    )

    # D1 #785 -- validate Confidence range manually so the [Nullable[double]] default
    # of $null does not trip ValidateRange (which rejects null on PS 7.x).
    if ($null -ne $Confidence -and ($Confidence -lt 0.0 -or $Confidence -gt 1.0)) {
        throw [System.Management.Automation.ValidationMetadataException]::new(
            "Confidence must be between 0.0 and 1.0 (or omitted). Received: $Confidence")
    }

    # Auto-generate sub-numbered CheckId for individual setting traceability
    $subCheckId = $CheckId
    if ($CheckId) {
        if (-not $CheckIdCounter.ContainsKey($CheckId)) { $CheckIdCounter[$CheckId] = 0 }
        $CheckIdCounter[$CheckId]++
        $subCheckId = "$CheckId.$($CheckIdCounter[$CheckId])"
    }

    # Registry remediation used as fallback so new collectors can omit the param
    if ([string]::IsNullOrWhiteSpace($Remediation) -and $CheckId) {
        $reg = Get-Variable -Name 'M365AssessRegistry' -Scope Global -ErrorAction SilentlyContinue
        if ($reg -and $reg.Value -and $reg.Value.ContainsKey($CheckId)) {
            $entry = $reg.Value[$CheckId]
            if ($entry -and $entry.remediation) { $Remediation = $entry.remediation }
        }
    }

    $Settings.Add([PSCustomObject]@{
        Category           = $Category
        Setting            = $Setting
        CurrentValue       = $CurrentValue
        RecommendedValue   = $RecommendedValue
        Status             = $Status
        CheckId            = $subCheckId
        Remediation        = $Remediation
        IntentDesign       = [bool]$IntentDesign
        Evidence           = $Evidence
        ObservedValue      = $ObservedValue
        ExpectedValue      = $ExpectedValue
        EvidenceSource     = $EvidenceSource
        EvidenceTimestamp  = $EvidenceTimestamp
        CollectionMethod   = $CollectionMethod
        PermissionRequired = $PermissionRequired
        Confidence         = $Confidence
        Limitations        = $Limitations
    })

    # Invoke real-time progress tracking if available (set up by Show-CheckProgress.ps1)
    if ($CheckId -and (Get-Command -Name Update-CheckProgress -ErrorAction SilentlyContinue)) {
        Update-CheckProgress -CheckId $subCheckId -Setting $Setting -Status $Status
    }
}

function ConvertTo-EvidenceText {
    <#
    .SYNOPSIS
        Turns structured evidence into the JSON text that a CSV column can hold (#1317).
    .DESCRIPTION
        Export-Csv writes a nested object as '@{Findings=System.Object[]; ...}', which
        loses the rows. Text is returned as it is, so evidence that a collector has
        already serialized is not encoded twice.
    .PARAMETER Evidence
        The Evidence value of a result.
    .EXAMPLE
        ConvertTo-EvidenceText -Evidence ([PSCustomObject]@{ Findings = @('App') })
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter()][AllowNull()][object]$Evidence)

    if ($null -eq $Evidence) { return $null }
    if ($Evidence -is [string]) { return $Evidence }
    return ConvertTo-Json -InputObject $Evidence -Depth 6 -Compress -WarningAction SilentlyContinue
}

function Export-SecurityConfigReport {
    <#
    .SYNOPSIS
        Exports security-config settings to CSV or pipeline.
    .DESCRIPTION
        Standard output handler for all security-config collectors. Writes to
        CSV when OutputPath is provided, otherwise returns objects to the pipeline.
        Structured evidence leaves as JSON text either way: a parallel run hands the
        rows to another process, and the orchestrator writes them to CSV.
    .PARAMETER Settings
        The collected settings list.
    .PARAMETER OutputPath
        Optional CSV file path. If omitted, objects are written to the pipeline.
    .PARAMETER ServiceLabel
        Display name for log messages (e.g., 'Exchange Online', 'Entra ID').
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Settings,

        [Parameter()]
        [string]$OutputPath,

        [Parameter(Mandatory)]
        [string]$ServiceLabel
    )

    # Rows for checks that vanished because their data source was unreadable.
    # $Settings was copied on binding, so append what the guard adds.
    $gapRows = @(Complete-EvidenceGap)
    $report = @(@($Settings) + $gapRows | ForEach-Object {
        if ($null -eq $_ -or -not $_.PSObject.Properties['Evidence'] -or $null -eq $_.Evidence -or $_.Evidence -is [string]) { return $_ }
        $row = $_ | Select-Object -Property *
        $row.Evidence = ConvertTo-EvidenceText -Evidence $_.Evidence
        $row
    })
    Write-Verbose "Collected $($report.Count) $ServiceLabel security configuration settings"

    if ($OutputPath) {
        $report | Export-Csv -Path $OutputPath -Encoding UTF8
        Write-Output "Exported $ServiceLabel security config ($($report.Count) settings) to $OutputPath"
    }
    else {
        Write-Output $report
    }
}

function Get-AdoptionSignals {
    # Snapshot the current collector only. Cross-collector scoring uses the
    # finalized CSVs for one assessment, including any evidence corrections.
    [CmdletBinding()]
    [OutputType([hashtable])]
    param()

    $signals = @{}
    foreach ($row in $script:ActiveSecurityConfig.Settings) {
        if ($row.CheckId) {
            $signals[$row.CheckId] = @{
                Status = $row.Status
                Setting = $row.Setting
                CurrentValue = $row.CurrentValue
                Category = $row.Category
            }
        }
    }
    return $signals
}
