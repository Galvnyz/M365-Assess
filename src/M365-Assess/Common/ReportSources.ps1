# Preserve the disclosure boundary of scripts written against the opt-in preview.
function Resolve-AssessmentReportMode {
    [CmdletBinding()]
    param([System.Collections.IDictionary]$Arguments)

    if ($Arguments.ContainsKey('ReportMode')) {
        if ($Arguments.ContainsKey('CandidateReport') -or $Arguments.ContainsKey('IncludeReportSources')) {
            throw 'Use ReportMode by itself instead of combining it with CandidateReport or IncludeReportSources.'
        }
        return $Arguments['ReportMode']
    }
    if ($Arguments['IncludeReportSources'] -and -not $Arguments['CandidateReport']) {
        throw 'IncludeReportSources requires CandidateReport. Use -ReportMode Full instead.'
    }
    if ($Arguments.ContainsKey('CandidateReport') -and -not $Arguments['CandidateReport']) { return 'Legacy' }
    if (!$Arguments['IncludeReportSources'] -and ($Arguments['CandidateReport'] -or $Arguments.ContainsKey('IncludeReportSources'))) {
        return 'Lightweight'
    }
    return 'Full'
}

# Full report generation. Stage only files owned by the selected run,
# keeping all original inputs outside the attachment search path.
function Initialize-ReportSnapshot {
    [CmdletBinding()]
    param(
        [string]$Folder, [string]$Stage, [string]$TenantId,
        [string]$DecisionPath, [string]$SummaryPath
    )
    . (Join-Path $PSScriptRoot '../Orchestrator/AssessmentMaps.ps1')
    $maps = Get-AssessmentMaps
    $allowed = @{}
    foreach ($section in $maps.CollectorMap.Values) {
        foreach ($item in $section) {
            $allowed["$($item.Name).csv"] = $true
            if ($item.HasSecondary -and $item.SecondaryName) { $allowed["$($item.SecondaryName).csv"] = $true }
        }
    }
    $allowed["$($maps.DnsCollector.Name).csv"] = $true
    $allowed['12b-DNS-Security-Config.csv'] = $true
    foreach ($name in $maps.ReviewSources) { $allowed[$name] = $true }
    # Historical collector names in the public sample. Only a matching entry
    # in the run summary can authorize any of these files.
    foreach ($name in '11-Email-Security.csv','12-DNS-Authentication.csv','22-Hybrid-Sync.csv') {
        $allowed[$name] = $true
    }

    $provenancePath = Join-Path $Folder '_Assessment-Provenance.json'
    $manifest = $null
    $expected = @{}
    if (Test-Path -LiteralPath $provenancePath) {
        if ((Get-Item -LiteralPath $provenancePath).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Linked provenance file.' }
        $manifest = Get-Content -LiteralPath $provenancePath -Raw -ErrorAction Stop | ConvertFrom-Json -DateKind String -ErrorAction Stop
        if (-not $manifest.tenantId -or -not $manifest.outputArtifacts) { throw 'Invalid assessment provenance.' }
        if ($TenantId -and $manifest.tenantId -ne $TenantId -and $manifest.tenantPrimaryDomain -ne $TenantId) {
            throw 'Assessment provenance is for a different tenant.'
        }
        foreach ($item in $manifest.outputArtifacts) {
            if (-not $item.name -or $expected.ContainsKey($item.name) -or $item.sha256 -notmatch '^[0-9a-f]{64}$') {
                throw 'Invalid or ambiguous provenance entry.'
            }
            $expected[$item.name] = $item.sha256
        }
    }
    $stageFile = {
        param([string]$Path)
        $file = Get-Item -LiteralPath $Path -ErrorAction Stop
        if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Linked input files are not supported.' }
        $target = Join-Path $Stage $file.Name
        [IO.File]::Copy($file.FullName, $target)
        if ($manifest -and (Get-FileHash -LiteralPath $target -Algorithm SHA256 -ErrorAction Stop).Hash -ne $expected[$file.Name]) {
            throw "Source hash does not match the assessment manifest for $($file.Name)."
        }
    }
    & $stageFile $SummaryPath
    # The log contributes tenant identity and output filenames. Treat it as
    # an input, exactly like a CSV. Never select the first arbitrary match.
    $logs = @(Get-ChildItem -LiteralPath $Folder -File -Filter '_Assessment-Log*.txt' -ErrorAction Stop)
    if ($logs.Count -gt 1) { throw 'Private reports require an unambiguous assessment log.' }
    if ($logs.Count) { & $stageFile $logs[0].FullName }
    $summary = Import-Csv -LiteralPath (Join-Path $Stage (Split-Path -Leaf $SummaryPath)) -ErrorAction Stop
    $seen = @{}
    foreach ($entry in $summary) {
        $name = [string]$entry.FileName
        if (-not $allowed.ContainsKey($name)) { throw 'The summary contains an unregistered CSV source or unsafe path.' }
        if ($seen.ContainsKey($name)) { throw "Ambiguous source $name in the assessment summary." }
        $seen[$name] = $true
        if ($entry.Status -notin @('Complete','Partial','Failed','Skipped') -or [int]$entry.Items -le 0) { continue }
        $source = Join-Path $Folder $name
        if (Test-Path -LiteralPath $source -PathType Leaf) { & $stageFile $source }
    }
    # Never infer a tenant from an unrelated, adjacent CSV. An older run
    # without a tenant entry must attest to that file via its sealed manifest.
    $tenantName = '01-Tenant-Info.csv'
    $tenantPath = Join-Path $Folder $tenantName
    if (-not $seen.ContainsKey($tenantName) -and $expected.ContainsKey($tenantName) -and
        (Test-Path -LiteralPath $tenantPath -PathType Leaf)) { & $stageFile $tenantPath }
    $deficits = Join-Path $Folder '_PermissionDeficits.json'
    if (Test-Path -LiteralPath $deficits -PathType Leaf) { & $stageFile $deficits }
    foreach ($name in '_Tenant-Logo.png','_Tenant-Logo.jpg') {
        $logo = Join-Path $Folder $name
        if ((-not $manifest -or $expected.ContainsKey($name)) -and (Test-Path -LiteralPath $logo -PathType Leaf)) { & $stageFile $logo }
    }
    $sidecar = Join-Path $Folder '_Assessment-Decisions.json'
    if ($DecisionPath) {
        # The explicit document may be newer than a sealed run. Both producers
        # validate the same staged copy against the collected tenant GUID.
        $decisionFile = Get-Item -LiteralPath $DecisionPath -ErrorAction Stop
        if ($decisionFile.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Linked decision file.' }
        [IO.File]::Copy($decisionFile.FullName, (Join-Path $Stage '_Assessment-Decisions.json'))
    } elseif (Test-Path -LiteralPath $sidecar -PathType Leaf) {
        & $stageFile $sidecar
    }
    return $manifest
}

function Add-PrivateReportRows {
    [CmdletBinding()]
    param([string]$Stage, [object[]]$Sources)
    foreach ($source in $Sources) {
        if ($source.availability -notin @('Available', 'Empty')) { continue }
        $path = Join-Path $Stage $source.fileName
        if (-not $source.sha256 -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $source.sha256) {
            throw "Cannot verify staged source $($source.sourceId)."
        }
        # Parse the original text as positional strings. Do not turn leading
        # zeros, empty values, booleans or quoted dates into other JSON types.
        $parser = [Microsoft.VisualBasic.FileIO.TextFieldParser]::new($path)
        try {
            $parser.SetDelimiters(',')
            $parser.TrimWhiteSpace = $false
            while (-not $parser.EndOfData -and $parser.PeekChars(1) -eq '#') { $null = $parser.ReadLine() }
            $headers = @()
            if (-not $parser.EndOfData) { $headers = $parser.ReadFields() }
            if ($source.rowCount) {
                if ($headers.Count -ne $source.headers.Count) { throw 'Header count mismatch.' }
                for ($i = 0; $i -lt $headers.Count; $i++) {
                    if ($headers[$i] -cne $source.headers[$i]) { throw 'Headers differ from the parsed source.' }
                }
            }
            $rows = [System.Collections.Generic.List[object]]::new()
            while (-not $parser.EndOfData) {
                $fields = $parser.ReadFields()
                if ($fields.Count -ne $headers.Count) { throw 'Record width mismatch.' }
                $rows.Add($fields)
            }
            if ($rows.Count -ne $source.rowCount) { throw 'Record count mismatch.' }
            $source.headers = $headers
            $source.rows = $rows.ToArray()
        } catch {
            # Import-Csv already enforces distinct property names. Never guess
            # at positions if the two parsers disagree about a header or row.
            $source.availability = 'Unreadable'
            Write-Warning "Source $($source.sourceId) has inconsistent records. Raw rows were omitted."
        } finally {
            $parser.Dispose()
        }
    }
}

function New-ReportAttachment {
    [CmdletBinding()]
    param(
        [ValidateSet('bridge','workbook')][string]$Kind,
        [string]$Stage, [string]$Folder, [string]$FileName,
        [string]$TenantId, [int]$FindingCount, [scriptblock]$Generate
    )
    $artifact = [ordered]@{
        kind = $Kind
        fileName = $FileName
        mediaType = if ($Kind -eq 'bridge') { 'application/json' } else { 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' }
        availability = 'Unavailable'
    }
    try {
        $path = Join-Path $Stage $FileName
        if (Test-Path -LiteralPath $path) { throw 'Attachment location was not empty.' }
        $null = & $Generate $path
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw 'The exporter returned no file.' }
        if ($Kind -eq 'bridge') {
            $json = Get-Content -LiteralPath $path -Raw -ErrorAction Stop
            $schema = Join-Path $PSScriptRoot '../schemas/assessment-bridge.schema.json'
            if (-not (Test-Json -Json $json -SchemaFile $schema -ErrorAction Stop)) { throw 'Bridge schema mismatch.' }
            $bridge = ConvertFrom-Json -InputObject $json -ErrorAction Stop
            if ([string]$bridge.tenantId -ne $TenantId -or $bridge.findings.Count -ne $FindingCount) {
                throw 'Bridge identity or finding count mismatch.'
            }
        } else {
            $zip = [IO.Compression.ZipFile]::OpenRead($path)
            try {
                if (-not $zip.GetEntry('xl/workbook.xml')) { throw 'Missing workbook metadata.' }
            } finally {
                $zip.Dispose()
            }
        }
        $destination = Join-Path $Folder $FileName
        if ((Test-Path -LiteralPath $destination) -and
            ((Get-Item -LiteralPath $destination).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Unsupported linked output path.'
        }
        $bytes = [IO.File]::ReadAllBytes($path)
        [IO.File]::Copy($path, $destination, $true)
        $artifact.size = $bytes.Length
        $artifact.sha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes))
        $artifact.base64 = [Convert]::ToBase64String($bytes)
        $artifact.availability = 'Available'
    } catch {
        Write-Warning "Private report $Kind unavailable: $($_.Exception.Message)"
    }
    return $artifact
}

function Write-PrivateReportFile {
    [CmdletBinding()]
    param([string]$OutputPath, [string]$Html)
    $absolute = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
    $folder = Split-Path -Parent $absolute
    $temp = Join-Path $folder ('.m365-report-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllText($temp, $Html)
        [IO.File]::Move($temp, $absolute, $true)
    } finally {
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
}
