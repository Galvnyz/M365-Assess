<#
.SYNOPSIS
    Builds a sanitized evidence package ZIP for auditor handoff (D4 #788).
.DESCRIPTION
    Reads the post-processed assessment artifacts from a completed
    Invoke-M365Assessment run and bundles them into a single hash-manifested
    ZIP. When -Redact is supplied, scrubs UPNs, IPs, GUIDs, and the tenant
    display name from the content (deterministically -- the same UPN always
    becomes the same redaction token across the package).

    The package layout is documented in docs/EVIDENCE-PACKAGE.md and is
    intended to give an auditor everything they need to defend the findings
    without exposing PII.
.PARAMETER AssessmentFolder
    Path to the completed assessment output folder (the one Invoke-M365Assessment
    just wrote to). Must contain at minimum _Assessment-Summary*.csv and the
    HTML report.
.PARAMETER OutputPath
    Where to write the package ZIP. Defaults to a sibling of $AssessmentFolder
    named '<TenantName>_EvidencePackage_<UTCStamp>.zip'.
.PARAMETER TenantName
    Optional tenant identifier for the output filename. Defaults to the
    assessment-folder basename.
.PARAMETER Redact
    When set, applies the PII redaction ruleset to findings.json, the
    permissions summary and the data embedded in the HTML report. The XLSX
    matrix is left out of a redacted package, and the HTML report is left out
    if its data cannot be redacted. Redaction is pattern based (addresses,
    IPs, GUIDs, tenant display name); it does not remove display names.
.PARAMETER TenantDisplayName
    When -Redact is set, all case-insensitive occurrences of these strings
    are replaced with <tenant>. Pass the actual tenant display name from
    the run; the organization name in the Tenant Information CSV is added
    automatically.
.PARAMETER TenantDomains
    When -Redact is set, every occurrence of these domains outside an address
    is replaced with a <domain-...> token. The verified domains, default domain
    and organization name recorded in the run's Tenant Information CSV are
    added automatically.
.OUTPUTS
    [string] Full path to the written ZIP.
#>

function Export-EvidencePackage {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$AssessmentFolder,

        [Parameter()]
        [string]$OutputPath,

        [Parameter()]
        [string]$TenantName,

        [Parameter()]
        [switch]$Redact,

        [Parameter()]
        [string[]]$TenantDisplayName,

        [Parameter()]
        [string[]]$TenantDomains
    )

    if (-not (Test-Path -Path $AssessmentFolder -PathType Container)) {
        throw "AssessmentFolder not found: $AssessmentFolder"
    }

    # Load redaction rules only if needed -- avoids failure if the helper
    # isn't dot-sourced upstream.
    $redactionSalt = $null
    $redactionNotes = [System.Collections.Generic.List[string]]::new()
    if ($Redact) {
        $rulesPath = Join-Path -Path $PSScriptRoot -ChildPath 'Get-RedactionRules.ps1'
        if (-not (Get-Command -Name ConvertTo-RedactedReportHtml -ErrorAction SilentlyContinue)) {
            . $rulesPath
        }
        # One random salt per package: tokens correlate inside the package but
        # cannot be reversed by hashing guessed UPNs, and never match the
        # tokens of another package. The salt is not written anywhere.
        $redactionSalt = New-RedactionSalt

        # The run's own tenant record names the organization and every
        # verified domain, so redaction does not depend on the caller
        # passing them all.
        $names = [System.Collections.Generic.List[string]]::new()
        $domains = [System.Collections.Generic.List[string]]::new()
        foreach ($n in @($TenantDisplayName)) { if ($n) { $names.Add($n) } }
        foreach ($d in @($TenantDomains)) { if ($d) { $domains.Add($d) } }
        $tenantCsv = @(Get-ChildItem -LiteralPath $AssessmentFolder -File -Filter '*Tenant-Info*.csv' -ErrorAction SilentlyContinue |
            Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) })
        foreach ($csv in $tenantCsv) {
            foreach ($row in @(Import-Csv -LiteralPath $csv.FullName -ErrorAction SilentlyContinue)) {
                if ($row.PSObject.Properties['OrgDisplayName'] -and $row.OrgDisplayName) { $names.Add([string]$row.OrgDisplayName) }
                if ($row.PSObject.Properties['DefaultDomain'] -and $row.DefaultDomain) { $domains.Add([string]$row.DefaultDomain) }
                if ($row.PSObject.Properties['VerifiedDomains'] -and $row.VerifiedDomains) {
                    foreach ($d in ([string]$row.VerifiedDomains -split '[;,\s]+')) { if ($d) { $domains.Add($d) } }
                }
            }
        }
        $TenantDisplayName = @($names | Select-Object -Unique)
        $TenantDomains = @($domains | Select-Object -Unique)
    }

    # Resolve filename + staging dir
    if (-not $TenantName) {
        $TenantName = (Split-Path -Leaf $AssessmentFolder) -replace '[^A-Za-z0-9_-]', '_'
    }
    $stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
    if (-not $OutputPath) {
        $parent = Split-Path -Parent (Convert-Path -LiteralPath $AssessmentFolder)
        $archiveName = if ($Redact) { 'Redacted-' + [guid]::NewGuid().ToString('N').Substring(0, 8) } else { $TenantName }
        $OutputPath = Join-Path -Path $parent -ChildPath "${archiveName}_EvidencePackage_${stamp}.zip"
    }
    # ZipFile resolves a relative path against the process folder, which does not
    # follow Set-Location. The default output folder is relative.
    $OutputPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)

    $tempDir = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "m365-evpkg-$([Guid]::NewGuid().ToString('N'))"
    New-Item -Path $tempDir -ItemType Directory -Force | Out-Null

    try {
        # ----- 1. Stage source artifacts (with optional redaction) -----
        $stagedFiles = [System.Collections.Generic.List[string]]::new()

        # 1a. HTML report. All tenant data lives in the window.REPORT_DATA
        # island, so with -Redact that island is parsed and redacted. If it
        # cannot be redacted the report is left out: a redacted package must
        # never carry an unredacted artifact.
        $reports = @(Get-ChildItem -LiteralPath $AssessmentFolder -File -Filter '*Assessment-Report*.html' -ErrorAction SilentlyContinue)
        $htmlSrc = $null
        $candidateReport = $false
        $untrustedReport = $false
        $verifiedSources = @{}
        $extras = $null
        if ($reports.Count -eq 1 -and -not ($reports[0].Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            $htmlSrc = $reports[0]
        } elseif ($reports.Count) {
            $untrustedReport = $true
            $redactionNotes.Add('The HTML report, matrix and source CSVs were omitted because the report source was ambiguous or linked.')
            Write-Warning 'Evidence package: no unique local HTML report was found.'
        }
        if ($htmlSrc) {
            $htmlDst = Join-Path -Path $tempDir -ChildPath 'full-report.html'
            $htmlText = Get-Content -LiteralPath $htmlSrc.FullName -Raw
            $candidateReport = $htmlText -match '<html[^>]*\bdata-report-candidate\b'
            try {
                $islands = [regex]::Matches($htmlText, '(?s)<script[^>]*>\s*window\.REPORT_DATA\s*=\s*(.*?);\s*</script>')
                if ($islands.Count -gt 1 -or ($candidateReport -and $islands.Count -ne 1)) {
                    throw 'Missing or ambiguous report data'
                }
                if ($islands.Count) {
                    $root = [System.Text.Json.Nodes.JsonNode]::Parse($islands[0].Groups[1].Value)
                    $candidateReport = $candidateReport -or $root.ContainsKey('reportExtras')
                }
                if ($candidateReport) {
                    $extras = $root['reportExtras']
                    if ($extras['schemaVersion'].ToString() -ne '1.0') { throw 'Unknown candidate metadata' }
                    foreach ($source in $extras['sources']) {
                        if ($source['availability'].ToString() -ne 'Available') { continue }
                        $name = $source['fileName'].ToString()
                        if ($verifiedSources.ContainsKey($name)) { throw 'Ambiguous source' }
                        if ($source['sha256']) { $verifiedSources[$name] = $source['sha256'].ToString() }
                    }
                }
            } catch {
                $untrustedReport = $true
                $extras = $null
                $verifiedSources = @{}
                $redactionNotes.Add('The source inventory could not be verified. The matrix and source CSVs were omitted.')
            }
            if ($Redact) {
                $redactedHtml = ConvertTo-RedactedReportHtml -Html $htmlText -TenantDisplayName $TenantDisplayName -TenantDomains $TenantDomains -Salt $redactionSalt
                if ($null -ne $redactedHtml) {
                    if ($candidateReport) {
                        $redactionNotes.Add('Candidate report rebuilt without source tables, attachments, decisions or local edits.')
                    }
                    Set-Content -Path $htmlDst -Value $redactedHtml -Encoding UTF8 -NoNewline
                    $stagedFiles.Add($htmlDst)
                }
                else {
                    $redactionNotes.Add('full-report.html was omitted: its embedded data could not be redacted.')
                    Write-Warning 'Evidence package: the HTML report could not be redacted and was left out of the package.'
                }
            }
            else {
                Copy-Item -LiteralPath $htmlSrc.FullName -Destination $htmlDst -Force
                $stagedFiles.Add($htmlDst)
            }
        }

        # 1b. XLSX matrix. A workbook cannot be redacted in place without
        # rewriting every sheet, so with -Redact it is left out.
        $workbooks = @(Get-ChildItem -LiteralPath $AssessmentFolder -File -Filter '*Compliance-Matrix*.xlsx' -ErrorAction SilentlyContinue)
        $xlsxSrc = $null
        if (-not $untrustedReport -and $workbooks.Count -eq 1 -and -not ($workbooks[0].Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            $xlsxSrc = $workbooks[0]
        } elseif ($workbooks.Count -and -not $untrustedReport) {
            $redactionNotes.Add('compliance-matrix.xlsx was omitted because the workbook source was ambiguous or linked.')
        }
        if ($xlsxSrc -and -not $Redact -and $candidateReport) {
            # A failed optional export can leave an older workbook beside a new
            # private report. Include only the workbook this report attests to.
            try {
                if ($extras['run']['includeReportSources'].GetValue[bool]()) {
                    $attached = @($extras['artifacts'] | Where-Object { $_['kind'].ToString() -eq 'workbook' })
                    if ($attached.Count -ne 1 -or $attached[0]['availability'].ToString() -ne 'Available' -or
                        $attached[0]['fileName'].ToString() -ne $xlsxSrc.Name -or
                        $attached[0]['sha256'].ToString() -ne (Get-FileHash -LiteralPath $xlsxSrc.FullName -Algorithm SHA256).Hash) {
                        throw 'No matching workbook'
                    }
                }
            } catch {
                $redactionNotes.Add('compliance-matrix.xlsx was omitted because it could not be verified against the report.')
                $xlsxSrc = $null
            }
        }
        if ($xlsxSrc) {
            if ($Redact) {
                $redactionNotes.Add('compliance-matrix.xlsx was omitted: the workbook is not redacted. Share it separately only if the recipient may see tenant identifiers.')
            }
            else {
                $xlsxDst = Join-Path -Path $tempDir -ChildPath 'compliance-matrix.xlsx'
                Copy-Item -LiteralPath $xlsxSrc.FullName -Destination $xlsxDst -Force
                $stagedFiles.Add($xlsxDst)
            }
        }

        # 1c. findings.json -- aggregate all per-collector CSVs into one JSON
        # using the structured evidence fields. Redacted on demand.
        $allFindings = [System.Collections.Generic.List[PSCustomObject]]::new()
        $csvFiles = if (-not $untrustedReport) {
            . (Join-Path -Path $PSScriptRoot -ChildPath 'Get-FindingFile.ps1')
            Get-FindingFile -AssessmentFolder $AssessmentFolder
        }
        foreach ($csv in $csvFiles) {
            if ($csv.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($candidateReport -and (-not $verifiedSources.ContainsKey($csv.Name) -or
                (Get-FileHash -LiteralPath $csv.FullName -Algorithm SHA256).Hash -ne $verifiedSources[$csv.Name])) {
                $redactionNotes.Add('A collector CSV was omitted because its fingerprint did not match a source in this report.')
                continue
            }
            $rows = Import-Csv -LiteralPath $csv.FullName
            foreach ($r in $rows) { if ($r.CheckId) { $allFindings.Add($r) } }
        }
        $findingsJson = if ($allFindings.Count) { $allFindings | ConvertTo-Json -Depth 6 } else { '[]' }
        if ($Redact) {
            $findingsJson = if ($allFindings.Count -gt 0) {
                ConvertTo-RedactedJson -Json $findingsJson -TenantDisplayName $TenantDisplayName -TenantDomains $TenantDomains -Salt $redactionSalt -ForFile
            }
            else {
                '[]'
            }
        }
        $findingsPath = Join-Path -Path $tempDir -ChildPath 'findings.json'
        Set-Content -Path $findingsPath -Value $findingsJson -Encoding UTF8
        $stagedFiles.Add($findingsPath)

        # 1d. permissions-summary.json -- best-effort; if a deficit map was
        # written by Test-GraphAppRolePermissions, include it.
        $permSrc = Join-Path -Path $AssessmentFolder -ChildPath '_PermissionDeficits.json'
        $permDst = Join-Path -Path $tempDir -ChildPath 'permissions-summary.json'
        $permContent = $null
        if ($untrustedReport) {
            $redactionNotes.Add('Permissions omitted because a unique report could not be verified.')
        } elseif ($candidateReport) {
            # Use the permission snapshot already recorded by this report.
            # The adjacent sidecar may have changed after the assessment.
            if ($null -ne $root['permissions']) { $permContent = $root['permissions'].ToJsonString() }
        } elseif ((Test-Path -LiteralPath $permSrc -PathType Leaf) -and
            -not ((Get-Item -LiteralPath $permSrc).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            $permContent = Get-Content -LiteralPath $permSrc -Raw
        }
        if ($permContent -and $Redact) {
            try {
                $permContent = ConvertTo-RedactedJson -Json $permContent -TenantDisplayName $TenantDisplayName -TenantDomains $TenantDomains -Salt $redactionSalt -ForFile
            } catch {
                $permContent = $null
                $redactionNotes.Add('Permissions omitted because the permission data could not be redacted.')
            }
        }
        if ($permContent) {
            Set-Content -Path $permDst -Value $permContent -Encoding UTF8
        } else {
            # Stub so the schema is consistent even without B2 deficit data.
            Set-Content -Path $permDst -Value '{ "note": "No permissions deficit data available; run with delegated or app-only auth that includes Application.Read.All to populate." }' -Encoding UTF8
        }
        $stagedFiles.Add($permDst)

        # 1d2. Machine-readable outputs: OSCAL assessment results (#960) and
        # the CI gate verdict (#954). They are built from the assessment
        # folder, so they ship only with a verified original report.
        $oscalFiles = @(Get-ChildItem -LiteralPath $AssessmentFolder -File -Filter '_Assessment-OSCAL-*.json' -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^_Assessment-OSCAL-[a-z0-9-]+\.json$' -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } |
            Sort-Object -Property Name)
        $gateSrc = Get-Item -LiteralPath (Join-Path -Path $AssessmentFolder -ChildPath '_Gate-Result.json') -ErrorAction SilentlyContinue
        if ($gateSrc -and ($gateSrc.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $gateSrc = $null }
        $machineFiles = @($oscalFiles) + @($gateSrc | Where-Object { $_ })
        if ($machineFiles.Count -and $candidateReport -and -not $untrustedReport) {
            # A Full (default) report is written before these files, so its
            # source inventory cannot list them. Tie them to the report through
            # the run's sealed provenance instead: keep a file only when the
            # provenance records it, and this report, with the same hashes.
            $sealed = @{}
            $provPath = Join-Path -Path $AssessmentFolder -ChildPath '_Assessment-Provenance.json'
            $provItem = Get-Item -LiteralPath $provPath -ErrorAction SilentlyContinue
            if ($provItem -and -not ($provItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                try {
                    $prov = Get-Content -LiteralPath $provPath -Raw | ConvertFrom-Json -ErrorAction Stop
                    foreach ($artifact in @($prov.outputArtifacts)) {
                        if ($artifact.name -and $artifact.sha256) { $sealed[[string]$artifact.name] = ([string]$artifact.sha256).ToUpperInvariant() }
                    }
                }
                catch { $sealed = @{} }
            }
            $reportHash = (Get-FileHash -LiteralPath $htmlSrc.FullName -Algorithm SHA256).Hash
            $kept = @()
            if ($sealed[$htmlSrc.Name] -eq $reportHash) {
                $kept = @($machineFiles | Where-Object {
                    $sealed[$_.Name] -eq (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
                })
            }
            if ($kept.Count -lt $machineFiles.Count) {
                $redactionNotes.Add('OSCAL or gate results were omitted because the run provenance does not record them with this report.')
            }
            $machineFiles = $kept
        }
        elseif ($machineFiles.Count -and $untrustedReport) {
            $redactionNotes.Add('OSCAL and gate results were omitted because they could not be tied to the report in this package.')
            $machineFiles = @()
        }
        $uuidMap = @{}
        $oscalStaged = [System.Collections.Generic.List[string]]::new()
        $gateStaged = $false
        foreach ($src in $machineFiles) {
            $isOscal = $src.Name -like '_Assessment-OSCAL-*'
            $dstName = if ($isOscal) { $src.Name -replace '^_Assessment-OSCAL-', 'oscal-assessment-results-' } else { 'gate-result.json' }
            $content = Get-Content -LiteralPath $src.FullName -Raw
            if ($Redact) {
                try {
                    $content = if ($isOscal) {
                        ConvertTo-RedactedOscalJson -Json $content -TenantDisplayName $TenantDisplayName -TenantDomains $TenantDomains -Salt $redactionSalt -UuidMap $uuidMap
                    }
                    else {
                        ConvertTo-RedactedJson -Json $content -TenantDisplayName $TenantDisplayName -TenantDomains $TenantDomains -Salt $redactionSalt -ForFile
                    }
                }
                catch {
                    $redactionNotes.Add("$dstName was omitted because it could not be redacted.")
                    continue
                }
            }
            $dst = Join-Path -Path $tempDir -ChildPath $dstName
            Set-Content -Path $dst -Value $content -Encoding UTF8 -NoNewline
            $stagedFiles.Add($dst)
            if ($isOscal) { $oscalStaged.Add($dstName) } else { $gateStaged = $true }
        }

        # 1d3. Read every redacted file again with separate patterns. A file that
        # still names someone is left out: the package is meant to be shared.
        if ($Redact) {
            foreach ($staged in @($stagedFiles)) {
                $stagedName = Split-Path -Path $staged -Leaf
                $text = Get-Content -LiteralPath $staged -Raw
                if ($stagedName -eq 'full-report.html') { $text = [regex]::Match($text, '(?s)window\.REPORT_DATA\s*=\s*(.*?);\s*</script>').Groups[1].Value }
                $leftoverParams = @{
                    Text              = "$text"
                    TenantDisplayName = $TenantDisplayName
                    TenantDomains     = $TenantDomains
                    AllowGuid         = $oscalStaged.Contains($stagedName)
                }
                $leftover = @(Get-RedactionLeftover @leftoverParams)
                if ($leftover.Count -eq 0) { continue }
                Remove-Item -LiteralPath $staged -Force
                $null = $stagedFiles.Remove($staged)
                $null = $oscalStaged.Remove($stagedName)
                if ($stagedName -eq 'gate-result.json') { $gateStaged = $false }
                $redactionNotes.Add("$stagedName was omitted: a second check after redaction still found $($leftover -join ', ').")
                Write-Warning "Evidence package: $stagedName was left out because a second check after redaction still found $($leftover -join ', ')."
            }
        }

        # 1e. run-metadata.json
        $manifestPsd = Join-Path -Path $PSScriptRoot -ChildPath '..\M365-Assess.psd1'
        $assessVersion = if (Test-Path $manifestPsd) {
            (Import-PowerShellDataFile -Path $manifestPsd).ModuleVersion
        } else { 'unknown' }
        $registryPath = Join-Path -Path $PSScriptRoot -ChildPath '..\controls\registry.json'
        $registryDataVersion = if (Test-Path $registryPath) {
            try { (Get-Content -Path $registryPath -Raw | ConvertFrom-Json).dataVersion } catch { 'unknown' }
        } else { 'unknown' }

        $runMeta = [ordered]@{
            packageVersion        = '1.0'
            generatedAtUtc        = $stamp
            tenantName            = if ($Redact) { '<tenant>' } else { $TenantName }
            assessmentFolder      = if ($Redact) { '<redacted>' } else { $AssessmentFolder }
            assessmentVersion     = $assessVersion
            registryDataVersion   = $registryDataVersion
            redactionApplied      = [bool]$Redact
            redactionNotes        = @($redactionNotes)
            findingCount          = $allFindings.Count
            oscalResults          = @($oscalStaged)
            gateResultIncluded    = $gateStaged
        }
        $runMetaPath = Join-Path -Path $tempDir -ChildPath 'run-metadata.json'
        $runMeta | ConvertTo-Json -Depth 4 | Set-Content -Path $runMetaPath -Encoding UTF8
        $stagedFiles.Add($runMetaPath)

        # 1f. known-limitations.md (static reference)
        $limMd = @'
# Known limitations

This evidence package was generated by M365-Assess and bundles findings, evidence,
and supporting artifacts from a single assessment run.

If individual findings carry caveats (missing permissions, throttled APIs, sovereign
cloud restrictions), they are recorded in the `Limitations` field of each finding
in `findings.json`. This document is a generic preface; finding-specific limitations
override anything stated here.

When `-Redact` is in effect:

- UPNs, email addresses, the user in a OneDrive address, IPv4/IPv6 addresses,
  tenant host names (`*.onmicrosoft.com`, `*.sharepoint.com` and the government
  ones) and GUIDs are replaced with keyed hash tokens (e.g. `<user-a3f81b29c04d7e15>`).
- The tenant display name is replaced with `<tenant>` when it was supplied.
- Tokens are stable within the package -- the same UPN always produces the
  same `<user-...>` token, preserving join keys for cross-finding correlation.
  They use a random per-package key that is not stored, so they cannot be
  reversed by hashing guessed addresses and do not match other packages.
- The data embedded in the HTML report is redacted with the same rules.
- Each file is read again with separate patterns. One that still holds an address,
  ID, tenant domain or the organization's name is left out.
- The XLSX matrix is left out of a redacted package. See `redactionNotes` in
  `run-metadata.json` for anything that was omitted.
- Redaction is pattern based. Display names, group names and free text that
  identify a person or organisation without matching an address, IP or GUID
  pattern are NOT removed. Review before sharing outside your organisation.

See `docs/EVIDENCE-PACKAGE.md` in the M365-Assess repository for the full
package layout reference.
'@
        $limPath = Join-Path -Path $tempDir -ChildPath 'known-limitations.md'
        Set-Content -Path $limPath -Value $limMd -Encoding UTF8
        $stagedFiles.Add($limPath)

        # 1g. README.md (top-level package guide for the auditor)
        $readme = @"
# M365-Assess Evidence Package

Generated: $stamp UTC
Source assessment: $(if ($Redact) { '<redacted>' } else { $AssessmentFolder })
Redaction applied: $($Redact.IsPresent)
Finding count: $($allFindings.Count)
M365-Assess version: $assessVersion
Registry data version: $registryDataVersion

## Files

- ``full-report.html`` -- the full M365-Assess HTML report$(if ($Redact) { ' (embedded data redacted)' } else { ', the same file as _Assessment-Report in the assessment folder' })
- ``compliance-matrix.xlsx`` -- framework crosswalk + evidence sheets$(if ($Redact) { ' (omitted from redacted packages)' })
- ``findings.json`` -- structured findings with evidence schema (D1 #785)
- ``permissions-summary.json`` -- per-section app-role / scope coverage
$(if ($oscalStaged.Count) { "- ``oscal-assessment-results-<framework>.json`` -- OSCAL 1.1.3 assessment results ($($oscalStaged.Count) file(s))`n" })$(if ($gateStaged) { "- ``gate-result.json`` -- CI gate verdict and exit code`n" })- ``run-metadata.json`` -- run identifier, version, redaction state
- ``known-limitations.md`` -- generic caveats; finding-specific limitations
  live in the ``Limitations`` field of each finding
- ``manifest.json`` -- SHA-256 hash per file in this package

## Verifying the manifest

``````powershell
`$manifest = Get-Content manifest.json -Raw | ConvertFrom-Json
foreach (`$entry in `$manifest.files) {
    `$actual = (Get-FileHash -Path `$entry.path -Algorithm SHA256).Hash.ToLower()
    if (`$actual -ne `$entry.sha256) {
        Write-Error "Hash mismatch on `$(`$entry.path)"
    }
}
``````
"@
        $readmePath = Join-Path -Path $tempDir -ChildPath 'README.md'
        Set-Content -Path $readmePath -Value $readme -Encoding UTF8
        $stagedFiles.Add($readmePath)

        # ----- 2. Build manifest.json with SHA-256 hash per staged file -----
        $manifestEntries = foreach ($p in $stagedFiles) {
            $name = Split-Path -Leaf $p
            $hash = (Get-FileHash -Path $p -Algorithm SHA256).Hash.ToLower()
            [ordered]@{
                path   = $name
                sha256 = $hash
                bytes  = (Get-Item $p).Length
            }
        }
        $manifest = [ordered]@{
            packageVersion = '1.0'
            generatedAtUtc = $stamp
            files          = @($manifestEntries)
        }
        $manifestPath = Join-Path -Path $tempDir -ChildPath 'manifest.json'
        $manifest | ConvertTo-Json -Depth 5 | Set-Content -Path $manifestPath -Encoding UTF8
        # NB: manifest.json is intentionally NOT included in itself -- the
        # auditor uses it to verify everything else.

        # ----- 3. Zip the staging directory -----
        if (Test-Path -Path $OutputPath) { Remove-Item -Path $OutputPath -Force }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::CreateFromDirectory($tempDir, $OutputPath)

        return $OutputPath
    }
    finally {
        if (Test-Path -Path $tempDir) {
            Remove-Item -Path $tempDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
