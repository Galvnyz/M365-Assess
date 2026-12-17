#Requires -Version 7.0
<#
.SYNOPSIS
    OSCAL assessment-results export (#960 phase 2).
.DESCRIPTION
    Converts a finished assessment (bridge JSON + control registry) into an
    OSCAL 1.1.3 assessment-results document. Control ids come from the
    registry's nist-800-53 or fedramp mapping (NIST SP 800-53 Rev. 5), or its
    nist-800-171 or cmmc mapping (the NIST SP 800-171 Rev. 2 and CMMC Level 2
    catalogs in controls/oscal, built by scripts/Build-OscalCatalogs.ps1).

    Mapping
      - Each check result becomes an observation (method TEST, type finding for
        Fail/Warning, control-objective otherwise) with the observed and
        expected values as relevant evidence and the M365 tenant as subject.
      - Each mapped control with at least one Pass, Fail or Warning
        observation becomes a finding targeting the control's assessment
        objective (<control>_obj): not-satisfied when any related check is
        Fail or Warning, satisfied when all determinable checks passed.
        Review, Unknown, NotLicensed, NotApplicable, Info and Skipped results
        are kept as observations but never decide a control.
      - Assessor decisions (accepted risk, attestation) are carried as
        observation properties; they do not change the control status.

    Scope caveat, written into the document: a finding covers only the
    Microsoft 365 configuration checks mapped to that control, not the whole
    control. The OSCAL model requires an assessment plan (import-ap); unless
    -AssessmentPlanHref is given, it points to a back-matter resource that says
    so, to be replaced with the authoritative plan before submission.

    UUIDs are name-based (UUIDv5) from the tenant, run time and check id, so
    the same run always exports the same document.
#>

$script:OscalVersion = '1.1.3'
$script:OscalPropNs = 'https://github.com/Galvnyz/M365-Assess/ns/oscal'
$script:OscalUuidNamespace = [guid]'6b1b9d3c-2f4e-5a8b-9c0d-1e2f3a4b5c6d'

function New-OscalUuid {
    <#
    .SYNOPSIS
        Returns a name-based (version 5, SHA-1) UUID for the given name.
    .EXAMPLE
        New-OscalUuid -Name 'tenant|2026-12-17T06:00:00Z|obs|EXO-FORWARD-001.1'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter()]
        [guid]$Namespace = $script:OscalUuidNamespace
    )
    # RFC 4122 network byte order for the namespace.
    $ns = $Namespace.ToByteArray()
    [Array]::Reverse($ns, 0, 4); [Array]::Reverse($ns, 4, 2); [Array]::Reverse($ns, 6, 2)
    $bytes = [byte[]]($ns + [System.Text.Encoding]::UTF8.GetBytes($Name))
    $hash = [System.Security.Cryptography.SHA1]::HashData($bytes)
    $u = [byte[]]$hash[0..15]
    $u[6] = ($u[6] -band 0x0F) -bor 0x50
    $u[8] = ($u[8] -band 0x3F) -bor 0x80
    $hex = -join ($u | ForEach-Object { $_.ToString('x2') })
    return '{0}-{1}-{2}-{3}-{4}' -f $hex.Substring(0, 8), $hex.Substring(8, 4), $hex.Substring(12, 4), $hex.Substring(16, 4), $hex.Substring(20, 12)
}

function ConvertTo-OscalControlId {
    <#
    .SYNOPSIS
        Converts a registry framework id to the OSCAL catalog control-id, or
        $null when it has no control in that catalog.
          nist-800-53 / fedramp  'AC-06(05)' -> 'ac-6.5' (NIST SP 800-53 Rev. 5)
          nist-800-171           '3.1.1' -> 'sp800-171r2-3.1.1' (controls/oscal)
          cmmc                   'AC.L2-3.1.1' -> 'ac.l2-3.1.1' (controls/oscal);
                                 Level 1 (FAR) and Level 3 (800-172) ids -> $null
    .EXAMPLE
        ConvertTo-OscalControlId -ControlId 'AC-06(05)'
    .EXAMPLE
        ConvertTo-OscalControlId -ControlId 'AC.L2-3.1.1' -Framework cmmc
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$ControlId,

        [Parameter()]
        [ValidateSet('nist-800-53', 'fedramp', 'nist-800-171', 'cmmc')]
        [string]$Framework = 'nist-800-53'
    )
    if ($Framework -eq 'nist-800-171') {
        $n = [regex]::Match($ControlId.Trim(), '^3\.(\d+)\.(\d+)$')
        if (-not $n.Success) { return $null }
        return 'sp800-171r2-3.{0}.{1}' -f [int]$n.Groups[1].Value, [int]$n.Groups[2].Value
    }
    if ($Framework -eq 'cmmc') {
        $c = [regex]::Match($ControlId.Trim(), '^([A-Za-z]{2})\.L2-3\.(\d+)\.(\d+)$')
        if (-not $c.Success) { return $null }
        return '{0}.l2-3.{1}.{2}' -f $c.Groups[1].Value.ToLowerInvariant(), [int]$c.Groups[2].Value, [int]$c.Groups[3].Value
    }
    $m = [regex]::Match($ControlId.Trim(), '^([A-Za-z]{2})-0*(\d+)(?:\s*\(0*(\d+)\))?$')
    if (-not $m.Success) { return $null }
    $id = '{0}-{1}' -f $m.Groups[1].Value.ToLowerInvariant(), $m.Groups[2].Value
    if ($m.Groups[3].Success) { $id += '.' + $m.Groups[3].Value }
    return $id
}

function Get-OscalControlSortKey {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$ControlId)
    $m = [regex]::Match($ControlId, '^([a-z]{2})-(\d+)(?:\.(\d+))?$')
    if (-not $m.Success) {
        # 800-171 / CMMC ids end in 3.<family>.<requirement>; order numerically.
        $r = [regex]::Match($ControlId, '3\.(\d+)\.(\d+)$')
        if ($r.Success) { return '3.{0:D3}.{1:D3}' -f [int]$r.Groups[1].Value, [int]$r.Groups[2].Value }
        return $ControlId
    }
    $enh = if ($m.Groups[3].Success) { [int]$m.Groups[3].Value } else { 0 }
    return '{0}-{1:D3}.{2:D3}' -f $m.Groups[1].Value, [int]$m.Groups[2].Value, $enh
}

function ConvertTo-OscalAssessmentResults {
    <#
    .SYNOPSIS
        Builds the OSCAL assessment-results document (ordered dictionary) from
        a parsed bridge JSON object and a registry lookup.
    .PARAMETER Bridge
        Parsed _Assessment*.json (bridge schema 1.1).
    .PARAMETER Registry
        Hashtable keyed by base checkId (Import-ControlRegistry output); each
        entry needs name and frameworks.
    .PARAMETER Framework
        nist-800-53 (default) or fedramp (NIST SP 800-53 Rev. 5 ids), or
        nist-800-171 / cmmc (ids from the catalogs in controls/oscal).
    .PARAMETER AssessmentPlanHref
        URI of the authoritative OSCAL assessment plan. Defaults to a
        back-matter placeholder resource.
    .EXAMPLE
        ConvertTo-OscalAssessmentResults -Bridge $bridge -Registry $registry -Framework fedramp
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param(
        [Parameter(Mandatory)]
        [object]$Bridge,

        [Parameter(Mandatory)]
        [hashtable]$Registry,

        [Parameter()]
        [ValidateSet('nist-800-53', 'fedramp', 'nist-800-171', 'cmmc')]
        [string]$Framework = 'nist-800-53',

        [Parameter()]
        [string]$AssessmentPlanHref = '',

        [Parameter()]
        [string]$ToolVersion = ''
    )

    $tenantId = if ($Bridge.tenantId) { [string]$Bridge.tenantId } else { [string]$Bridge.tenantName }
    $tenantName = if ($Bridge.tenantName) { [string]$Bridge.tenantName } else { $tenantId }
    $assessedAt = if ($Bridge.assessedAt) { ([datetimeoffset]::Parse([string]$Bridge.assessedAt, [cultureinfo]::InvariantCulture)).ToUniversalTime() } else { [datetimeoffset]::UtcNow }
    $assessedIso = $assessedAt.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
    $version = if ($ToolVersion) { $ToolVersion } elseif ($Bridge.assessmentVersion) { [string]$Bridge.assessmentVersion } else { 'unknown' }
    $seed = "$tenantId|$assessedIso|$Framework"
    $u = { param($n) New-OscalUuid -Name "$seed|$n" }

    $toolUuid = New-OscalUuid -Name 'component|m365-assess'
    $platformUuid = New-OscalUuid -Name 'platform|m365-assess'
    $tenantComponentUuid = New-OscalUuid -Name "component|tenant|$tenantId"
    $apResourceUuid = & $u 'resource|assessment-plan'
    $toolParty = New-OscalUuid -Name 'party|m365-assess'

    $statusDecides = @{ Pass = 'satisfied'; Fail = 'not-satisfied'; Warning = 'not-satisfied' }

    $observations = [System.Collections.Generic.List[object]]::new()
    $controlObs = @{}    # control-id -> list of @{ uuid; status; checkId }
    $unmapped = 0

    foreach ($f in @($Bridge.findings)) {
        $checkId = [string]$f.checkId
        $baseId = $checkId -replace '\.\d+$', ''
        if ($baseId -like 'IOC-*') { continue }   # compromise hunt results are not control evidence
        $reg = $Registry[$baseId]
        $fwEntry = if ($reg -and $reg.frameworks) { $reg.frameworks[$Framework] } else { $null }
        $rawIds = @(if ($fwEntry -and $fwEntry.controlId) { ([string]$fwEntry.controlId) -split ';' })
        $controlIds = @($rawIds | ForEach-Object { ConvertTo-OscalControlId -ControlId $_ -Framework $Framework } | Where-Object { $_ } | Select-Object -Unique)
        if ($controlIds.Count -eq 0) { $unmapped++; continue }

        $status = [string]$f.status
        $obsUuid = & $u "obs|$checkId"
        $title = if ($reg -and $reg.name) { "$checkId $($reg.name)" } else { $checkId }
        $props = [System.Collections.Generic.List[object]]::new()
        $props.Add([ordered]@{ name = 'check-id'; ns = $script:OscalPropNs; value = $checkId })
        $props.Add([ordered]@{ name = 'check-status'; ns = $script:OscalPropNs; value = $status })
        if ($f.severity) { $props.Add([ordered]@{ name = 'severity'; ns = $script:OscalPropNs; value = ([string]$f.severity).ToLowerInvariant() }) }
        if ($f.decision -and $f.decision.type) {
            $props.Add([ordered]@{ name = 'assessor-decision'; ns = $script:OscalPropNs; value = [string]$f.decision.type })
            if ($f.decision.state) { $props.Add([ordered]@{ name = 'assessor-decision-state'; ns = $script:OscalPropNs; value = [string]$f.decision.state }) }
        }
        foreach ($cid in $controlIds) { $props.Add([ordered]@{ name = 'mapped-control'; ns = $script:OscalPropNs; value = $cid }) }

        $ev = $f.evidence
        $observed = if ($ev -and $ev.ObservedValue) { [string]$ev.ObservedValue } elseif ($null -ne $f.currentValue -and "$($f.currentValue)" -ne '') { [string]$f.currentValue } else { '' }
        $expected = if ($ev -and $ev.ExpectedValue) { [string]$ev.ExpectedValue } else { '' }
        $evidenceText = @(
            if ($observed) { "Observed: $observed" }
            if ($expected) { "Expected: $expected" }
            if ($ev -and $ev.EvidenceSource) { "Source: $($ev.EvidenceSource)" }
        ) -join "`n"
        if (-not $evidenceText) { $evidenceText = "Check result: $status" }

        $obs = [ordered]@{
            uuid        = $obsUuid
            title       = $title
            description = "Automated Microsoft 365 configuration check $checkId returned $status."
            props       = @($props)
            methods     = @('TEST')
            types       = @(if ($status -in @('Fail', 'Warning')) { 'finding' } else { 'control-objective' })
            origins     = @([ordered]@{ actors = @([ordered]@{ type = 'tool'; 'actor-uuid' = $toolUuid }) })
            subjects    = @([ordered]@{ 'subject-uuid' = $tenantComponentUuid; type = 'component' })
            'relevant-evidence' = @([ordered]@{ description = $evidenceText })
            collected   = if ($ev -and $ev.EvidenceTimestamp) { try { ([datetimeoffset]::Parse([string]$ev.EvidenceTimestamp, [cultureinfo]::InvariantCulture)).ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'") } catch { $assessedIso } } else { $assessedIso }
        }
        if ($f.remediation -and $status -in @('Fail', 'Warning')) { $obs['remarks'] = "Remediation: $($f.remediation)" }
        $observations.Add($obs)

        foreach ($cid in $controlIds) {
            if (-not $controlObs.ContainsKey($cid)) { $controlObs[$cid] = [System.Collections.Generic.List[object]]::new() }
            $controlObs[$cid].Add(@{ uuid = $obsUuid; status = $status; checkId = $checkId })
        }
    }

    $sortedControls = @($controlObs.Keys | Sort-Object { Get-OscalControlSortKey -ControlId $_ })
    $findings = [System.Collections.Generic.List[object]]::new()
    $satisfied = 0; $notSatisfied = 0
    foreach ($cid in $sortedControls) {
        $rows = @($controlObs[$cid])
        $determinable = @($rows | Where-Object { $statusDecides.ContainsKey($_.status) })
        if ($determinable.Count -eq 0) { continue }
        $failing = @($determinable | Where-Object { $_.status -in @('Fail', 'Warning') })
        $state = if ($failing.Count -gt 0) { 'not-satisfied' } else { 'satisfied' }
        if ($state -eq 'satisfied') { $satisfied++ } else { $notSatisfied++ }
        $label = $cid.ToUpperInvariant()
        $findings.Add([ordered]@{
            uuid        = & $u "finding|$cid"
            title       = "$label - Microsoft 365 configuration"
            description = "$($determinable.Count) mapped Microsoft 365 check(s) were determinable: $($determinable.Count - $failing.Count) passed, $($failing.Count) failed or warned. This covers the tenant configuration mapped to $label, not the whole control."
            target      = [ordered]@{
                type        = 'objective-id'
                'target-id' = "${cid}_obj"
                status      = [ordered]@{ state = $state; reason = if ($state -eq 'satisfied') { 'pass' } else { 'fail' } }
            }
            origins     = @([ordered]@{ actors = @([ordered]@{ type = 'tool'; 'actor-uuid' = $toolUuid }) })
            'related-observations' = @($rows | ForEach-Object { [ordered]@{ 'observation-uuid' = $_.uuid } })
        })
    }

    $catalogLabel = switch ($Framework) {
        'fedramp'      { 'FedRAMP (NIST SP 800-53 Rev. 5 control ids)' }
        'nist-800-171' { 'NIST SP 800-171 Rev. 2' }
        'cmmc'         { 'CMMC Level 2' }
        default        { 'NIST SP 800-53 Rev. 5' }
    }
    $catalogHref = switch ($Framework) {
        'nist-800-171' { 'https://github.com/Galvnyz/M365-Assess/blob/main/src/M365-Assess/controls/oscal/nist-800-171-r2_catalog.json' }
        'cmmc'         { 'https://github.com/Galvnyz/M365-Assess/blob/main/src/M365-Assess/controls/oscal/cmmc-l2_catalog.json' }
        default        { 'https://github.com/usnistgov/oscal-content/blob/main/nist.gov/SP800-53/rev5/json/NIST_SP-800-53_rev5_catalog.json' }
    }
    $resultDescription = "Automated, read-only configuration assessment of the Microsoft 365 tenant by M365-Assess v$version. " +
        "Findings are per $catalogLabel control and reflect only the Microsoft 365 configuration checks mapped to each control " +
        "($satisfied satisfied, $notSatisfied not satisfied). Controls without a determinable check are listed as reviewed without a finding."

    $now = [datetimeoffset]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
    $reviewed = [ordered]@{
        description = "Controls with at least one mapped M365-Assess check in this run ($catalogLabel)."
        'control-selections' = @(
            [ordered]@{ 'include-controls' = @($sortedControls | ForEach-Object { [ordered]@{ 'control-id' = $_ } }) }
        )
    }
    if ($sortedControls.Count -eq 0) {
        $reviewed['control-selections'] = @([ordered]@{ description = 'No mapped checks were present in this run.' })
    }

    $result = [ordered]@{
        uuid        = & $u 'result'
        title       = "M365-Assess automated assessment ($catalogLabel)"
        description = $resultDescription
        start       = $assessedIso
        props       = @(
            [ordered]@{ name = 'framework'; ns = $script:OscalPropNs; value = $Framework }
            [ordered]@{ name = 'unmapped-checks'; ns = $script:OscalPropNs; value = [string]$unmapped }
        )
        'local-definitions' = [ordered]@{
            components = @(
                [ordered]@{
                    uuid = $tenantComponentUuid; type = 'service'; title = "Microsoft 365 tenant $tenantName"
                    description = 'The Microsoft 365 tenant whose configuration was assessed.'
                    props = @([ordered]@{ name = 'tenant-id'; ns = $script:OscalPropNs; value = $tenantId })
                    status = [ordered]@{ state = 'operational' }
                }
            )
            'assessment-assets' = [ordered]@{
                components = @(
                    [ordered]@{
                        uuid = $toolUuid; type = 'software'; title = 'M365-Assess'
                        description = 'Read-only PowerShell security assessment tool for Microsoft 365.'
                        props = @([ordered]@{ name = 'version'; value = $version })
                        links = @([ordered]@{ href = 'https://github.com/Galvnyz/M365-Assess'; rel = 'homepage' })
                        status = [ordered]@{ state = 'operational' }
                    }
                )
                'assessment-platforms' = @(
                    [ordered]@{ uuid = $platformUuid; title = 'M365-Assess'; 'uses-components' = @([ordered]@{ 'component-uuid' = $toolUuid }) }
                )
            }
        }
        links       = @([ordered]@{ href = $catalogHref; rel = 'reference'; text = "$catalogLabel OSCAL catalog" })
        'reviewed-controls' = $reviewed
    }
    if ($observations.Count -gt 0) { $result['observations'] = @($observations) }
    if ($findings.Count -gt 0) { $result['findings'] = @($findings) }

    $doc = [ordered]@{
        uuid     = & $u 'document'
        metadata = [ordered]@{
            title           = "M365-Assess assessment results: $tenantName"
            'last-modified' = $now
            version         = $version
            'oscal-version' = $script:OscalVersion
            props           = @([ordered]@{ name = 'bridge-schema-version'; ns = $script:OscalPropNs; value = [string]$Bridge.schemaVersion })
            roles           = @([ordered]@{ id = 'assessor'; title = 'Assessor' })
            parties         = @([ordered]@{ uuid = $toolParty; type = 'organization'; name = 'M365-Assess (automated)' })
        }
        'import-ap' = [ordered]@{
            href = if ($AssessmentPlanHref) { $AssessmentPlanHref } else { "#$apResourceUuid" }
        }
        results = @($result)
    }
    if (-not $AssessmentPlanHref) {
        $doc['import-ap']['remarks'] = 'Placeholder: replace with the authoritative assessment plan before submission.'
        $doc['back-matter'] = [ordered]@{
            resources = @([ordered]@{
                uuid = $apResourceUuid
                title = 'Assessment plan (placeholder)'
                description = 'M365-Assess does not produce an assessment plan. This run was an automated configuration test of one Microsoft 365 tenant. Point import-ap at the authoritative OSCAL assessment plan (Export-M365AssessmentOscal -AssessmentPlanHref) before submitting these results.'
            })
        }
    }

    return [ordered]@{ 'assessment-results' = $doc }
}

function Export-M365AssessmentOscal {
    <#
    .SYNOPSIS
        Writes an OSCAL assessment-results JSON file for a completed assessment.
    .DESCRIPTION
        Reads the assessment folder's bridge JSON (_Assessment*.json) and the
        control registry, and writes <AssessmentFolder>/_Assessment-OSCAL-<framework>.json
        (or -OutputPath). Does not re-run the assessment and makes no network calls.
    .PARAMETER AssessmentFolder
        Path to the completed assessment output folder.
    .PARAMETER Framework
        nist-800-53 (default), fedramp, nist-800-171 or cmmc.
    .PARAMETER OutputPath
        Output file path. Defaults to the assessment folder.
    .PARAMETER AssessmentPlanHref
        URI of the authoritative OSCAL assessment plan for import-ap.
    .OUTPUTS
        [string] Full path of the written file.
    .EXAMPLE
        Export-M365AssessmentOscal -AssessmentFolder ./M365-Assessment/Assessment_20261217_060000_contoso
    .EXAMPLE
        Export-M365AssessmentOscal -AssessmentFolder $folder -Framework fedramp -AssessmentPlanHref 'https://example.org/ap.json'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$AssessmentFolder,

        [Parameter()]
        [ValidateSet('nist-800-53', 'fedramp', 'nist-800-171', 'cmmc')]
        [string]$Framework = 'nist-800-53',

        [Parameter()]
        [string]$OutputPath,

        [Parameter()]
        [string]$AssessmentPlanHref = ''
    )

    if (-not (Test-Path -Path $AssessmentFolder -PathType Container)) {
        throw "AssessmentFolder not found: $AssessmentFolder"
    }
    $bridgeFile = Get-ChildItem -Path $AssessmentFolder -Filter '_Assessment*.json' -File |
        Where-Object { $_.Name -match '^_Assessment(_.*)?\.json$' } |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $bridgeFile) {
        throw "No bridge JSON (_Assessment*.json) in '$AssessmentFolder'. Regenerate the report with Export-AssessmentReport.ps1 first."
    }
    $bridge = Get-Content -Path $bridgeFile.FullName -Raw | ConvertFrom-Json -Depth 30

    if (-not (Get-Command -Name Import-ControlRegistry -ErrorAction SilentlyContinue)) {
        . (Join-Path -Path $PSScriptRoot -ChildPath 'Import-ControlRegistry.ps1')
    }
    $controlsPath = Join-Path -Path (Split-Path -Parent $PSScriptRoot) -ChildPath 'controls'
    $registry = Import-ControlRegistry -ControlsPath $controlsPath

    $doc = ConvertTo-OscalAssessmentResults -Bridge $bridge -Registry $registry -Framework $Framework -AssessmentPlanHref $AssessmentPlanHref
    if (-not $OutputPath) {
        $OutputPath = Join-Path -Path $AssessmentFolder -ChildPath "_Assessment-OSCAL-$Framework.json"
    }
    ConvertTo-Json -InputObject $doc -Depth 30 | Set-Content -Path $OutputPath -Encoding UTF8
    return (Resolve-Path -Path $OutputPath).Path
}
