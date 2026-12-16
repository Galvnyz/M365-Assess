# Issue #884: lock-down regression preventing silent growth in Review /
# Unknown / Skipped status emissions across collectors. The full audit
# catalogue + classification framework lives at
# docs/research/review-status-audit.md.
#
# When a contributor adds a new emission site, this test fails, forcing
# them to:
#   1. Justify the new emission in the PR description (genuine limitation
#      vs. collector bug?)
#   2. Add the new site to the audit catalogue in
#      docs/research/review-status-audit.md
#   3. Raise the ceiling in this test
#
# Without this guardrail, "I couldn't measure it, returning Review"
# silently accumulates and erodes the report's credibility.
#
# Ceiling values are the snapshot taken 2026-12-16 (#1049). Adjust ONLY
# when the audit doc has been updated to reflect the new state.
#
# #1049 rework: the scan now also matches the `-Status 'X'` parameter form
# (it previously saw only `Status = 'X'`, so collectors with their own
# Add-Setting were invisible to it), and it leaves out the shared helpers that
# choose Unknown centrally from structured input (evidence gaps, indicator
# coverage, not-evaluated backfill). Reporting a check as not evaluated in one
# of those places is the honest fix this test must not discourage.

BeforeAll {
    $script:srcRoot = "$PSScriptRoot/../../src/M365-Assess"
    $script:emissionPattern = "(?:Status\s*=\s*|-Status\s+)'(Review|Unknown|Skipped)'"
    # Central status choosers: they set Unknown from structured input on behalf
    # of every collector, so they are not per-site emissions.
    $script:centralFiles = @('SecurityConfigHelper.ps1', 'Get-CollectionCoverage.ps1', 'Get-NotEvaluatedResult.ps1')

    $script:emissions = Get-ChildItem -Path $script:srcRoot -Recurse -Filter '*.ps1' |
        Where-Object { $_.Name -notin $script:centralFiles } |
        Select-String -Pattern $script:emissionPattern |
        ForEach-Object {
            [pscustomobject]@{
                File   = $_.Path
                Line   = $_.LineNumber
                Status = $_.Matches[0].Groups[1].Value
            }
        }

    $script:counts = @{
        Review  = ($script:emissions | Where-Object Status -EQ 'Review').Count
        Skipped = ($script:emissions | Where-Object Status -EQ 'Skipped').Count
        Unknown = ($script:emissions | Where-Object Status -EQ 'Unknown').Count
    }
}

Describe 'Review/Unknown/Skipped emission count lock-down (#884)' {
    # Ceiling values capture the audited state as of 2026-12-16. Raising
    # these requires a corresponding entry in docs/research/review-status-
    # audit.md classifying the new emission as genuine-limitation vs.
    # collector-bug.

    It "Review emissions stay at or below the audited ceiling (92)" {
        $script:counts.Review |
            Should -BeLessOrEqual 92 -Because 'a new Review emission was added without updating docs/research/review-status-audit.md — see issue #884'
    It "Review emissions stay at or below the audited ceiling (91)" {
        $script:counts.Review |
            Should -BeLessOrEqual 91 -Because 'a new Review emission was added without updating docs/research/review-status-audit.md — see issue #884'
    }

    It "Skipped emissions stay at or below the audited ceiling (36)" {
        $script:counts.Skipped |
            Should -BeLessOrEqual 36 -Because 'a new Skipped emission was added without updating docs/research/review-status-audit.md — see issue #884'
    }

    It "Unknown emissions stay at or below the audited ceiling (27)" {
        $script:counts.Unknown |
            Should -BeLessOrEqual 27 -Because 'a new Unknown emission was added without updating docs/research/review-status-audit.md — see issue #884'
    }

    It 'reports current emission counts for visibility (informational)' {
        Write-Host ("    [INFO] Review:  $($script:counts.Review) / 92")
        Write-Host ("    [INFO] Review:  $($script:counts.Review) / 91")
        Write-Host ("    [INFO] Skipped: $($script:counts.Skipped) / 36")
        Write-Host ("    [INFO] Unknown: $($script:counts.Unknown) / 27")
        Write-Host ("    [INFO] Total:   $($script:emissions.Count)")
        $script:emissions.Count | Should -BeGreaterThan 0
    }
}

Describe 'Central not-evaluated choosers stay central (#1049)' {
    It 'keeps the shared helpers that choose Unknown present, so the exclusion list stays meaningful' {
        foreach ($name in $script:centralFiles) {
            @(Get-ChildItem -Path $script:srcRoot -Recurse -Filter $name).Count | Should -Be 1 -Because "$name is excluded from the ceiling as a central status chooser"
        }
    }
}
