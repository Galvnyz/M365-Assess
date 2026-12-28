# Issue #1091: every check in controls/registry.json must have a collector that
# emits it, or an entry in controls/planned-checks.json that names a tracking issue.
# A registry check that nothing emits still counts toward framework coverage, so an
# orphan inflates every coverage number without anything being assessed. The 14
# PBI-* duplicates removed in #585 came back on a CheckID sync and nothing noticed;
# this guard makes a sync that brings orphans back fail its PR instead.
#
# Upstream duplicates of live checks don't belong in planned-checks.json: list them
# in sync-scope.json excludedCheckIds so the sync drops them.

BeforeAll {
    $repoRoot = (Resolve-Path -Path (Join-Path -Path $PSScriptRoot -ChildPath '../..')).Path
    $controlsPath = Join-Path -Path $repoRoot -ChildPath 'src/M365-Assess/controls'

    $script:registryIds = @(
        (Get-Content -Path (Join-Path -Path $controlsPath -ChildPath 'registry.json') -Raw | ConvertFrom-Json).checks |
            ForEach-Object { $_.checkId }
    )
    $script:planned = @(
        (Get-Content -Path (Join-Path -Path $controlsPath -ChildPath 'planned-checks.json') -Raw | ConvertFrom-Json).checks
    )
    $script:plannedIds = @($script:planned | ForEach-Object { $_.checkId })
    $script:emitted = & (Join-Path -Path $repoRoot -ChildPath 'scripts/Get-EmittedCheckId.ps1')
}

Describe 'Registry checks have an emitting collector (#1091)' {
    It 'finds emitted check IDs in collector source' {
        # Sanity check on the scanner itself: an empty result would make every
        # other test here pass or fail for the wrong reason.
        $script:emitted.Count | Should -BeGreaterThan 100
        $script:emitted | Should -Contain 'CA-LEGACYAUTH-001'
    }

    It 'every registry check is emitted by a collector or allowlisted in planned-checks.json' {
        $orphans = @($script:registryIds | Where-Object { $script:emitted -notcontains $_ -and $script:plannedIds -notcontains $_ })
        $because = "these registry checks have no collector emitting them; build them, add them to controls/planned-checks.json with a tracking issue, or list upstream duplicates in sync-scope.json excludedCheckIds: $($orphans -join ', ')"
        $orphans | Should -BeNullOrEmpty -Because $because
    }

    # A result under an unregistered ID has no framework mapping, no severity and no plain name (#1436).
    It 'every check ID a collector emits is in the registry' {
        # These two explain the other DNS results for one domain. They are not controls of their own.
        $explanatory = 'DNS-ZONE-001', 'DNS-LOCKDOWN-001'
        $unregistered = @($script:emitted | Where-Object { $script:registryIds -notcontains $_ -and $explanatory -notcontains $_ })
        $unregistered | Should -BeNullOrEmpty -Because "these IDs are not in registry.json: $($unregistered -join ', ')"
    }

    It 'planned-checks.json has no entry for a check that is now emitted' {
        $built = @($script:plannedIds | Where-Object { $script:emitted -contains $_ })
        $because = "these checks are emitted now, so delete their planned-checks.json entries: $($built -join ', ')"
        $built | Should -BeNullOrEmpty -Because $because
    }

    It 'planned-checks.json has no entry for a check missing from the registry' {
        $stale = @($script:plannedIds | Where-Object { $script:registryIds -notcontains $_ })
        $because = "these planned-checks.json entries are not in registry.json any more: $($stale -join ', ')"
        $stale | Should -BeNullOrEmpty -Because $because
    }

    It 'every planned-checks.json entry names a tracking issue and a reason' {
        $incomplete = @($script:planned | Where-Object { -not ($_.issue -as [int]) -or [string]::IsNullOrWhiteSpace($_.reason) })
        $because = "each allowlisted check needs an issue number and a reason: $(@($incomplete.checkId) -join ', ')"
        $incomplete | Should -BeNullOrEmpty -Because $because
    }

    It 'planned-checks.json has no duplicate entries' {
        $dupes = @($script:plannedIds | Group-Object | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name })
        $dupes | Should -BeNullOrEmpty
    }
}
