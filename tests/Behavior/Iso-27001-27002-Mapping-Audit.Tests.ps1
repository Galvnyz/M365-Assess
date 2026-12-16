# Issue #858 / #871: ISO 27001 and ISO 27002 mappings.
#
# Decision (#871, December 2026): the registry keeps identical control IDs for
# iso-27001 and iso-27002. ISO/IEC 27001:2022 Annex A and ISO/IEC 27002:2022
# number the same 93 controls the same way, so a check that evidences control
# 5.17 maps to 5.17 in both. The concern raised in #618 (a Fail reading as an
# ISO 27001 certification gap) is addressed by labelling the iso-27001 view as
# Annex A reference controls, not by splitting the data.
# See docs/research/iso-27001-vs-27002-audit.md.

BeforeAll {
    $script:controlsPath = "$PSScriptRoot/../../src/M365-Assess/controls"
    $script:registry = Get-Content -Raw -Path "$script:controlsPath/registry.json" | ConvertFrom-Json
    $script:iso27001 = Get-Content -Raw -Path "$script:controlsPath/frameworks/iso-27001.json" | ConvertFrom-Json

    $script:totalBoth   = 0
    $script:totalSameId = 0
    $script:totalDiffId = 0
    foreach ($check in $script:registry.checks) {
        $a = $check.frameworks.'iso-27001'
        $b = $check.frameworks.'iso-27002'
        if ($a -and $b) {
            $script:totalBoth++
            if ($a.controlId -eq $b.controlId) { $script:totalSameId++ }
            else { $script:totalDiffId++ }
        }
    }
}

Describe 'ISO 27001 vs ISO 27002 mappings (#871)' {
    It 'labels the ISO 27001 view as Annex A reference controls' {
        $script:iso27001.label | Should -Match 'Annex A'
        $script:iso27001.description | Should -Match 'not a certification finding'
    }

    It 'maps both frameworks to the same Annex A control IDs' {
        $script:totalBoth | Should -BeGreaterThan 0
        $script:totalDiffId | Should -Be 0 -Because 'ISO 27001 Annex A and ISO 27002 share control numbering; a divergence means one side drifted'
    }

    It 'reports current ISO 27001 vs 27002 mapping counts (informational)' {
        Write-Host ("    [INFO] Both-mapped checks: $script:totalBoth")
        Write-Host ("    [INFO] Identical controlId:  $script:totalSameId")
        Write-Host ("    [INFO] Different controlId:  $script:totalDiffId")
        $script:totalBoth | Should -BeGreaterThan 0
    }
}
