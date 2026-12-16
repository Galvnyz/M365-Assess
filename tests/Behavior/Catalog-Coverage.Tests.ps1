# Issue #1094: COVERAGE.md reports each framework's coverage as a share of its own
# catalog. Mapped IDs are normalized to the catalog's granularity first
# (scripts/CatalogCoverage.ps1); without that, SOC 2 points of focus, CMMC
# objectives and PCI sub-requirements pushed figures past 100%.

BeforeAll {
    $repoRoot = (Resolve-Path -Path (Join-Path -Path $PSScriptRoot -ChildPath '../..')).Path
    . (Join-Path -Path $repoRoot -ChildPath 'scripts/CatalogCoverage.ps1')

    $controlsPath = Join-Path -Path $repoRoot -ChildPath 'src/M365-Assess/controls'
    $script:registry = Get-Content -Path (Join-Path -Path $controlsPath -ChildPath 'registry.json') -Raw | ConvertFrom-Json
    $script:definitions = @{}
    foreach ($file in Get-ChildItem -Path (Join-Path -Path $controlsPath -ChildPath 'frameworks') -Filter '*.json') {
        $def = Get-Content -Path $file.FullName -Raw | ConvertFrom-Json
        $key = if ($def.registryKey) { $def.registryKey } else { $def.frameworkId }
        $script:definitions[$key] = $def
    }
}

Describe 'Get-CatalogControlId normalization (#1094)' {
    It 'folds a CMMC assessment objective into its Level 2 practice' {
        (Get-CatalogControlId -FrameworkKey 'cmmc' -ControlId 'AC.L2-3.1.1[a]').Id | Should -Be '3.1.1'
    }

    It 'maps a CMMC Level 1 FAR clause to its Level 2 practice' {
        (Get-CatalogControlId -FrameworkKey 'cmmc' -ControlId 'IA.L1-B.1.VI[c]').Id | Should -Be '3.5.2'
    }

    It 'puts CMMC Level 3 practices outside the 110-practice catalog' {
        (Get-CatalogControlId -FrameworkKey 'cmmc' -ControlId 'AC.L3-3.1.2E').Outside | Should -BeTrue
    }

    It 'folds a MITRE sub-technique into its technique' {
        (Get-CatalogControlId -FrameworkKey 'mitre-attack' -ControlId 'T1059.006').Id | Should -Be 'T1059'
    }

    It 'truncates a PCI DSS sub-requirement to the x.y requirement' {
        (Get-CatalogControlId -FrameworkKey 'pci-dss' -ControlId '8.3.10').Id | Should -Be '8.3'
        (Get-CatalogControlId -FrameworkKey 'pci-dss' -ControlId 'A2.1.1').Id | Should -Be 'A2.1'
    }

    It 'keeps ISO Annex A controls and puts management clauses outside' {
        (Get-CatalogControlId -FrameworkKey 'iso-27001' -ControlId '7.4(c)').Id | Should -Be '7.4'
        (Get-CatalogControlId -FrameworkKey 'iso-27001' -ControlId '10.1').Outside | Should -BeTrue
    }

    It 'matches an enumerated catalog entry at a segment boundary only' {
        $catalog = @('CC6.1', 'CC6.2', 'CC5')
        (Get-CatalogControlId -FrameworkKey 'soc2' -ControlId 'CC6.1-POF3' -Catalog $catalog).Id | Should -Be 'CC6.1'
        (Get-CatalogControlId -FrameworkKey 'soc2' -ControlId 'CC5.2' -Catalog $catalog).Id | Should -Be 'CC5'
        (Get-CatalogControlId -FrameworkKey 'soc2' -ControlId 'CC6.10' -Catalog @('CC6.1')).Outside | Should -BeTrue
    }

    It 'flags a SCuBA policy whose product is missing from the catalog groups' {
        (Get-CatalogControlId -FrameworkKey 'cisa-scuba' -ControlId 'MS.DEFENDER.1.2v1' -Groups @('MS.AAD', 'MS.SECURITYSUITE')).Outside | Should -BeTrue
    }
}

Describe 'Catalog coverage on the shipped registry (#1094)' {
    It 'no framework covers more than 100% of its catalog' {
        foreach ($key in $script:definitions.Keys) {
            $ids = [System.Collections.Generic.HashSet[string]]::new()
            foreach ($check in $script:registry.checks) {
                $block = $check.frameworks.$key
                if (-not $block -or -not $block.controlId) { continue }
                foreach ($cid in ([string]$block.controlId) -split '[;,]') {
                    if ($cid.Trim()) { [void]$ids.Add($cid.Trim()) }
                }
            }
            $result = Get-CatalogCoverage -FrameworkKey $key -ControlIds ([string[]]@($ids)) -Definition $script:definitions[$key]
            $result.Covered | Should -BeLessOrEqual $result.Total -Because "$key normalizes to $($result.Covered) controls against a catalog of $($result.Total)"
        }
    }

    It 'uses the per-product SCuBA policy lists as the catalog when present' {
        $definition = [pscustomobject]@{
            totalControls = 3
            scoring       = [pscustomobject]@{ products = [pscustomobject]@{ AAD = [pscustomobject]@{ policies = @('MS.AAD.1.1v1', 'MS.AAD.2.1v1') }; EXO = [pscustomobject]@{ policies = @('MS.EXO.1.1v1') } } }
        }
        $result = Get-CatalogCoverage -FrameworkKey 'cisa-scuba' -ControlIds @('MS.AAD.1.1v1', 'MS.DEFENDER.1.2v1') -Definition $definition
        $result.Total | Should -Be 3
        $result.Covered | Should -Be 1
        $result.Outside | Should -Be @('MS.DEFENDER.1.2v1')
        $result.Unmapped | Should -Be @('MS.AAD.2.1v1', 'MS.EXO.1.1v1')
    }
}
