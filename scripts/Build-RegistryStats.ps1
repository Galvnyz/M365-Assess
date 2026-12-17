<#
.SYNOPSIS
    Generates registry statistics blocks in docs and the coverage reference page
    from controls/registry.json.
.DESCRIPTION
    Reads the control data files (registry.json, sync-scope.json, risk-severity.json,
    learn-more.json, local-extensions.json, planned-checks.json, frameworks/*.json),
    plus the check IDs collectors emit (scripts/Get-EmittedCheckId.ps1), and regenerates:

      - Marker-delimited stat blocks in README.md, src/M365-Assess/controls/README.md,
        and docs/user/COMPLIANCE.md (between <!-- registry-stats:NAME:begin/end -->
        comments)
      - docs/reference/COVERAGE.md in full (registry summary, per-framework mapping
        coverage, CISA SCuBA product pillars, per-collector counts)

    Every public check count and framework statistic comes from this script so the
    numbers can never drift from the shipped registry. CI runs this with -Check to
    enforce the invariant; if you change registry data, re-run this script and commit
    the regenerated docs alongside it.
.PARAMETER RepoRoot
    Repository root. Defaults to the parent of the script's directory.
.PARAMETER Check
    Compare existing file content against freshly-generated output. Exit 0 if all
    files match, exit 1 with the list of drifted files if not. Used by CI.
.EXAMPLE
    PS> ./scripts/Build-RegistryStats.ps1
    Regenerates all stat blocks and docs/reference/COVERAGE.md.
.EXAMPLE
    PS> ./scripts/Build-RegistryStats.ps1 -Check
    Used by CI; exits 1 if any generated content is out of sync.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [string]$RepoRoot = (Split-Path -Parent (Split-Path -Parent $PSCommandPath)),

    [Parameter()]
    [switch]$Check
)

$ErrorActionPreference = 'Stop'

# ------------------------------------------------------------------
# Load control data
# ------------------------------------------------------------------
$controlsPath = Join-Path -Path $RepoRoot -ChildPath 'src/M365-Assess/controls'
$registry = Get-Content -Path (Join-Path -Path $controlsPath -ChildPath 'registry.json') -Raw | ConvertFrom-Json
$scope = Get-Content -Path (Join-Path -Path $controlsPath -ChildPath 'sync-scope.json') -Raw | ConvertFrom-Json
$severity = Get-Content -Path (Join-Path -Path $controlsPath -ChildPath 'risk-severity.json') -Raw | ConvertFrom-Json
$learnMore = Get-Content -Path (Join-Path -Path $controlsPath -ChildPath 'learn-more.json') -Raw | ConvertFrom-Json
$localExt = Get-Content -Path (Join-Path -Path $controlsPath -ChildPath 'local-extensions.json') -Raw | ConvertFrom-Json
$planned = Get-Content -Path (Join-Path -Path $controlsPath -ChildPath 'planned-checks.json') -Raw | ConvertFrom-Json
# Check IDs a collector actually emits (literal scan of module source, #1091)
$emittedIds = & (Join-Path -Path $RepoRoot -ChildPath 'scripts/Get-EmittedCheckId.ps1') -ModuleRoot (Join-Path -Path $RepoRoot -ChildPath 'src/M365-Assess')

$checks = @($registry.checks)
$severityIds = @($severity.checks.PSObject.Properties.Name)
$learnMoreIds = @($learnMore.checks.PSObject.Properties.Name)

# Framework definition files shipped for the report view
$frameworkFiles = @(Get-ChildItem -Path (Join-Path -Path $controlsPath -ChildPath 'frameworks') -Filter '*.json')
$frameworkDefs = @{}
foreach ($file in $frameworkFiles) {
    $def = Get-Content -Path $file.FullName -Raw | ConvertFrom-Json
    $key = if ($def.registryKey) { $def.registryKey } else { $def.frameworkId }
    $frameworkDefs[$key] = $def
}

# ------------------------------------------------------------------
# Compute statistics
# ------------------------------------------------------------------
$checkCount = $checks.Count
$automatedCount = @($checks | Where-Object { $_.hasAutomatedCheck -eq $true }).Count
$collectors = @($scope.collectors | Sort-Object)
$collectorCount = $collectors.Count
$localExtCount = @($localExt).Count
$ratedCount = @($checks | Where-Object { $severityIds -contains $_.checkId }).Count
$unratedCount = $checkCount - $ratedCount
$learnMoreCount = @($checks | Where-Object { $learnMoreIds -contains $_.checkId }).Count
$frameworkFileCount = $frameworkFiles.Count
$emittedCount = @($checks | Where-Object { $emittedIds -contains $_.checkId }).Count
$plannedCount = @($planned.checks).Count
$excludedCount = if ($scope.excludedCheckIds) { @($scope.excludedCheckIds.PSObject.Properties).Count } else { 0 }

# Per-framework: checks mapped + distinct controls mapped (controlId may be comma-separated)
# NB: loop variable must not be named $check — it would collide with the [switch]$Check
# script parameter (PowerShell variables are case-insensitive) and throw on assignment.
$frameworkStats = @{}
foreach ($regCheck in $checks) {
    if (-not $regCheck.frameworks) { continue }
    foreach ($prop in $regCheck.frameworks.PSObject.Properties) {
        if (-not $frameworkStats.ContainsKey($prop.Name)) {
            $frameworkStats[$prop.Name] = @{
                Checks   = 0
                Controls = [System.Collections.Generic.HashSet[string]]::new()
            }
        }
        $frameworkStats[$prop.Name].Checks++
        if ($prop.Value.controlId) {
            # Split on the same delimiters as the report's group extractors
            # (tests/Behavior/Framework-Taxonomy.Tests.ps1 mirrors report-app.jsx)
            foreach ($cid in ([string]$prop.Value.controlId) -split '[;,]') {
                $trimmed = $cid.Trim()
                if ($trimmed) { [void]$frameworkStats[$prop.Name].Controls.Add($trimmed) }
            }
        }
    }
}

# Catalog-relative coverage (#1094): distinct controls mapped by checks a collector
# actually emits, normalized to each catalog's granularity (scripts/CatalogCoverage.ps1).
. (Join-Path -Path $RepoRoot -ChildPath 'scripts/CatalogCoverage.ps1')
$emittedControlIds = @{}
foreach ($regCheck in $checks) {
    if (-not $regCheck.frameworks -or $emittedIds -notcontains $regCheck.checkId) { continue }
    foreach ($prop in $regCheck.frameworks.PSObject.Properties) {
        if (-not $emittedControlIds.ContainsKey($prop.Name)) {
            $emittedControlIds[$prop.Name] = [System.Collections.Generic.HashSet[string]]::new()
        }
        foreach ($cid in ([string]$prop.Value.controlId) -split '[;,]') {
            $trimmed = $cid.Trim()
            if ($trimmed) { [void]$emittedControlIds[$prop.Name].Add($trimmed) }
        }
    }
}
$catalogStats = foreach ($key in ($frameworkDefs.Keys | Sort-Object)) {
    $ids = if ($emittedControlIds.ContainsKey($key)) { [string[]]@($emittedControlIds[$key]) } else { [string[]]@() }
    Get-CatalogCoverage -FrameworkKey $key -ControlIds $ids -Definition $frameworkDefs[$key]
}

# CISA SCuBA product pillars from controlId prefixes (MS.<PRODUCT>.x.y).
# Labels come from scoring.products, falling back to the groups map (which the
# Framework-Taxonomy test guarantees covers every registry-mapped MS.* key).
$scubaProducts = [ordered]@{}
$scubaGroups = @{}
if ($frameworkDefs.ContainsKey('cisa-scuba')) {
    if ($frameworkDefs['cisa-scuba'].scoring.products) {
        foreach ($prop in $frameworkDefs['cisa-scuba'].scoring.products.PSObject.Properties) {
            $scubaProducts[$prop.Name.ToUpperInvariant()] = @{
                Label    = $prop.Value.label
                Mapped   = 0
                Total    = if ($prop.Value.policies) { @($prop.Value.policies).Count } else { $null }
                Policies = @($prop.Value.policies | Where-Object { $_ })
                Stale    = 0
            }
        }
    }
    if ($frameworkDefs['cisa-scuba'].groups) {
        foreach ($prop in $frameworkDefs['cisa-scuba'].groups.PSObject.Properties) {
            $scubaGroups[$prop.Name.ToUpperInvariant()] = [string]$prop.Value
        }
    }
}
if ($frameworkStats.ContainsKey('cisa-scuba')) {
    foreach ($cid in $frameworkStats['cisa-scuba'].Controls) {
        if ($cid -match '^MS\.([A-Za-z]+)\.') {
            $product = $Matches[1].ToUpperInvariant()
            if (-not $scubaProducts.Contains($product)) {
                $label = if ($scubaGroups.ContainsKey("MS.$product")) { $scubaGroups["MS.$product"] } else { $product }
                $scubaProducts[$product] = @{ Label = $label; Mapped = 0; Total = $null; Policies = @(); Stale = 0 }
            }
            $scubaProducts[$product].Mapped++
            # Stale: the catalog enumerates this product's policies and the ID is not
            # among them, or the product is missing from the catalog altogether.
            $productPolicies = $scubaProducts[$product].Policies
            if (($productPolicies.Count -gt 0 -and $productPolicies -notcontains $cid) -or
                ($null -eq $scubaProducts[$product].Total -and $scubaGroups.Count -gt 0 -and -not $scubaGroups.ContainsKey("MS.$product"))) {
                $scubaProducts[$product].Stale++
            }
        }
    }
}

# Per-collector counts
$collectorStats = foreach ($collector in $collectors) {
    $own = @($checks | Where-Object { $_.collector -eq $collector })
    [pscustomobject]@{
        Collector = $collector
        Checks    = $own.Count
        Emitted   = @($own | Where-Object { $emittedIds -contains $_.checkId }).Count
        Rated     = @($own | Where-Object { $severityIds -contains $_.checkId }).Count
        LearnMore = @($own | Where-Object { $learnMoreIds -contains $_.checkId }).Count
    }
}

# ------------------------------------------------------------------
# Render generated content
# ------------------------------------------------------------------
$summaryBlock = "**$emittedCount security checks** · **$frameworkFileCount compliance frameworks** · [Explore coverage](https://github.com/Galvnyz/M365-Assess/wiki/Coverage)"

$filesBlock = "``registry.json`` currently contains **$checkCount checks** across **$collectorCount collector families**, including **$localExtCount local extension checks**. Mappings span **$($frameworkStats.Keys.Count) framework keys**, $frameworkFileCount of which have report-view definitions in ``frameworks/``."

$notBuiltCount = $checkCount - $emittedCount
$checksBlock = "The assessment suite runs **$emittedCount security checks** across **$collectorCount collector families** ($($collectors -join ', ')), each mapped to one or more compliance frameworks."
if ($notBuiltCount -gt 0) {
    $checksBlock += " The registry holds $checkCount; the other $notBuiltCount are mapped but not built yet."
}

$registryBlock = "Framework mappings are defined in ``controls/registry.json``, which contains **$checkCount control entries** — the M365-scoped subset of the upstream CheckID registry plus **$localExtCount local extension checks**."

$coverage = [System.Text.StringBuilder]::new()
[void]$coverage.AppendLine('# Coverage Statistics')
[void]$coverage.AppendLine()
[void]$coverage.AppendLine('> Generated by `scripts/Build-RegistryStats.ps1` from `controls/registry.json` (data version ' + $registry.dataVersion + '). Do not edit by hand — regenerate with `./scripts/Build-RegistryStats.ps1`; CI fails PRs where this page drifts from the registry.')
[void]$coverage.AppendLine()
[void]$coverage.AppendLine('## Registry summary')
[void]$coverage.AppendLine()
[void]$coverage.AppendLine("- **Checks:** $checkCount ($automatedCount automated)")
if ($notBuiltCount -gt 0) {
    [void]$coverage.AppendLine("- **Emitted by a collector:** $emittedCount of $checkCount; the other $notBuiltCount are registered but not built yet, each tracked by an issue in ``controls/planned-checks.json`` ($plannedCount entries)")
}
else {
    [void]$coverage.AppendLine("- **Emitted by a collector:** all $checkCount")
}
[void]$coverage.AppendLine("- **Upstream duplicates excluded at sync:** $excludedCount (``excludedCheckIds`` in ``controls/sync-scope.json``)")
[void]$coverage.AppendLine("- **Collector families:** $collectorCount (see ``controls/sync-scope.json``)")
[void]$coverage.AppendLine("- **Local extension checks:** $localExtCount (pending upstream CheckID adoption)")
[void]$coverage.AppendLine("- **Severity-rated:** $ratedCount of $checkCount ($unratedCount unrated checks display the default Medium severity)")
[void]$coverage.AppendLine("- **Learn-more links:** $learnMoreCount of $checkCount")
[void]$coverage.AppendLine()
[void]$coverage.AppendLine('## Per-framework mapping coverage')
[void]$coverage.AppendLine()
[void]$coverage.AppendLine('"Checks mapped" counts registry checks carrying a mapping for the framework; "distinct controls" counts the unique framework control IDs those mappings reference. Raw distinct counts can exceed a catalog''s size because mappings are often finer-grained than the catalog; the next section normalizes them.')
[void]$coverage.AppendLine()
[void]$coverage.AppendLine('| Framework key | Report view | Checks mapped | Distinct controls mapped | Avg checks / control |')
[void]$coverage.AppendLine('|---|---|---|---|---|')
$orderedFw = $frameworkStats.GetEnumerator() | Sort-Object -Property @{ Expression = { $_.Value.Checks }; Descending = $true }, @{ Expression = { $_.Key } }
foreach ($fw in $orderedFw) {
    $hasView = if ($frameworkDefs.ContainsKey($fw.Key)) { 'yes' } else { '—' }
    $controlCount = $fw.Value.Controls.Count
    # Keep midpoint rounding (e.g. 77/20) identical on PowerShell 7.6 and 7.7.
    $depth = if ($controlCount -gt 0) {
        [math]::Round([decimal]$fw.Value.Checks / $controlCount, 1).ToString('0.#', [cultureinfo]::InvariantCulture)
    } else { '—' }
    [void]$coverage.AppendLine("| ``$($fw.Key)`` | $hasView | $($fw.Value.Checks) | $controlCount | $depth |")
}
[void]$coverage.AppendLine()
[void]$coverage.AppendLine('## Catalog coverage')
[void]$coverage.AppendLine()
[void]$coverage.AppendLine('How much of each framework''s catalog the checks that run (emitted by a collector) reach. Registry mappings are often finer-grained than the catalog (SOC 2 points of focus, CMMC assessment objectives, PCI DSS sub-requirements, MITRE sub-techniques), so mapped IDs are first normalized to the catalog''s own granularity (`scripts/CatalogCoverage.ps1`): `CC6.1-POF3` counts as `CC6.1`, `AC.L2-3.1.1[a]` as practice `3.1.1`, `8.3.10` as requirement `8.3`, `T1059.001` as `T1059`. Where the framework file enumerates its catalog (SOC 2 and HIPAA criteria, SCuBA policies), that list is the denominator and any mapped ID matching no entry is counted as outside the catalog; otherwise the denominator is `totalControls`.')
[void]$coverage.AppendLine()
[void]$coverage.AppendLine('**What this is not:** a percentage here means at least one check that runs is *mapped* to the control. It is not assurance that the control is met, and a single check rarely satisfies a whole control. "Outside catalog" IDs are mappings below or beside the catalog the denominator counts (CMMC Level 3, NIST 800-171 NFO controls, ISO management clauses, criteria the file does not enumerate) or stale IDs that no longer exist in it.')
[void]$coverage.AppendLine()
[void]$coverage.AppendLine('| Framework key | Catalog controls covered | Catalog size | % of catalog | Mapped IDs outside catalog | Catalog source |')
[void]$coverage.AppendLine('|---|---|---|---|---|---|')
foreach ($row in $catalogStats) {
    $pct = if ($null -ne $row.Percent) { "$($row.Percent)%" } else { '—' }
    $source = if ($row.Enumerated) { 'enumerated in framework file' } else { '`totalControls`' }
    [void]$coverage.AppendLine("| ``$($row.FrameworkKey)`` | $($row.Covered) | $($row.Total) | $pct | $($row.Outside.Count) | $source |")
}
[void]$coverage.AppendLine()
$withOutside = @($catalogStats | Where-Object { $_.Outside.Count -gt 0 })
if ($withOutside.Count -gt 0) {
    [void]$coverage.AppendLine('<details><summary>Mapped IDs outside each catalog</summary>')
    [void]$coverage.AppendLine()
    foreach ($row in $withOutside) {
        [void]$coverage.AppendLine("- ``$($row.FrameworkKey)`` ($($row.Outside.Count)): $(($row.Outside | ForEach-Object { '`' + $_ + '`' }) -join ', ')")
    }
    [void]$coverage.AppendLine()
    [void]$coverage.AppendLine('</details>')
    [void]$coverage.AppendLine()
}
$withUnmapped = @($catalogStats | Where-Object { $_.Enumerated -and $_.Unmapped.Count -gt 0 })
if ($withUnmapped.Count -gt 0) {
    [void]$coverage.AppendLine('<details><summary>Enumerated catalog entries no check that runs is mapped to</summary>')
    [void]$coverage.AppendLine()
    foreach ($row in $withUnmapped) {
        [void]$coverage.AppendLine("- ``$($row.FrameworkKey)`` ($($row.Unmapped.Count)): $(($row.Unmapped | ForEach-Object { '`' + $_ + '`' }) -join ', ')")
    }
    [void]$coverage.AppendLine()
    [void]$coverage.AppendLine('</details>')
    [void]$coverage.AppendLine()
}
[void]$coverage.AppendLine('## CISA SCuBA product pillars')
[void]$coverage.AppendLine()
[void]$coverage.AppendLine('Distinct SCuBA policy IDs mapped (all registry checks), by product prefix (`MS.<PRODUCT>.*`). Products with zero mapped policies are coverage gaps, not absences of the product from SCuBA. "Stale" counts mapped IDs that the catalog no longer contains; "In catalog" comes from the per-product policy lists when the framework file has them.')
[void]$coverage.AppendLine()
[void]$coverage.AppendLine('| Product | Label | Distinct policies mapped | In catalog | Stale |')
[void]$coverage.AppendLine('|---|---|---|---|---|')
foreach ($key in $scubaProducts.Keys) {
    $total = if ($null -ne $scubaProducts[$key].Total) { $scubaProducts[$key].Total } else { '—' }
    [void]$coverage.AppendLine("| MS.$key | $($scubaProducts[$key].Label) | $($scubaProducts[$key].Mapped) | $total | $($scubaProducts[$key].Stale) |")
}
[void]$coverage.AppendLine()
[void]$coverage.AppendLine('## Per-collector check counts')
[void]$coverage.AppendLine()
[void]$coverage.AppendLine('"Registered" counts the collector''s checks in `registry.json`; "Emitted" counts the ones its code actually produces. The difference is checks that are mapped but not built yet (see `controls/planned-checks.json`).')
[void]$coverage.AppendLine()
[void]$coverage.AppendLine('| Collector | Registered | Emitted | Severity-rated | Learn-more links |')
[void]$coverage.AppendLine('|---|---|---|---|---|')
foreach ($row in $collectorStats) {
    [void]$coverage.AppendLine("| $($row.Collector) | $($row.Checks) | $($row.Emitted) | $($row.Rated) | $($row.LearnMore) |")
}

# ------------------------------------------------------------------
# Apply: marker blocks + full COVERAGE.md
# ------------------------------------------------------------------
function Update-MarkerBlock {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Content,

        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter(Mandatory)]
        [string]$Replacement,

        [Parameter(Mandatory)]
        [string]$FilePath
    )

    $begin = "<!-- registry-stats:${Name}:begin -->"
    $end = "<!-- registry-stats:${Name}:end -->"
    $pattern = [regex]::Escape($begin) + '(?s).*?' + [regex]::Escape($end)
    if ($Content -notmatch $pattern) {
        throw "Marker block '$Name' not found in $FilePath - add $begin / $end markers first."
    }
    return [regex]::Replace($Content, $pattern, ($begin + "`n" + $Replacement + "`n" + $end))
}

$targets = @(
    @{ Path = 'README.md'; Blocks = @{ summary = $summaryBlock } }
    @{ Path = 'src/M365-Assess/controls/README.md'; Blocks = @{ files = $filesBlock } }
    @{ Path = 'docs/user/COMPLIANCE.md'; Blocks = @{ checks = $checksBlock; registry = $registryBlock } }
)

$drifted = [System.Collections.Generic.List[string]]::new()

foreach ($target in $targets) {
    $fullPath = Join-Path -Path $RepoRoot -ChildPath $target.Path
    # Normalize CRLF -> LF: .gitattributes 'text=auto' gives Windows runners a
    # CRLF working tree while the generated replacement blocks use LF; without
    # normalization the -Check gate reports pure line-ending noise as drift.
    $original = (Get-Content -Path $fullPath -Raw).Replace("`r`n", "`n")
    $updated = $original
    foreach ($blockName in $target.Blocks.Keys) {
        $updated = Update-MarkerBlock -Content $updated -Name $blockName -Replacement $target.Blocks[$blockName] -FilePath $target.Path
    }
    # -cne: default -ne is case-insensitive and would miss case-only drift
    if ($updated -cne $original) {
        if ($Check) {
            $drifted.Add($target.Path)
        } else {
            Set-Content -Path $fullPath -Value $updated -NoNewline
            Write-Host "updated: $($target.Path)"
        }
    }
}

$coveragePath = Join-Path -Path $RepoRoot -ChildPath 'docs/reference/COVERAGE.md'
# StringBuilder.AppendLine uses the platform newline (CRLF on Windows); pin to
# LF so the generated file is identical regardless of where it was produced.
$coverageText = $coverage.ToString().Replace("`r`n", "`n")
$existingCoverage = if (Test-Path -Path $coveragePath) { (Get-Content -Path $coveragePath -Raw).Replace("`r`n", "`n") } else { '' }
if ($coverageText -cne $existingCoverage) {
    if ($Check) {
        $drifted.Add('docs/reference/COVERAGE.md')
    } else {
        Set-Content -Path $coveragePath -Value $coverageText -NoNewline
        Write-Host 'updated: docs/reference/COVERAGE.md'
    }
}

if ($Check) {
    if ($drifted.Count -gt 0) {
        Write-Host 'Registry stats are out of sync with controls/registry.json in:'
        $drifted | ForEach-Object { Write-Host "  - $_" }
        Write-Host 'Run ./scripts/Build-RegistryStats.ps1 and commit the regenerated files.'
        exit 1
    }
    Write-Host 'Registry stats are in sync.'
}
