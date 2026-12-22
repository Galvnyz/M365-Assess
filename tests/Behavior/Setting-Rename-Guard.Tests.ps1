# Issue #1104: assessor decisions (accepted risks and attestations) match on the check
# ID and the exact Setting name. Rewording a Setting used to orphan every decision for
# that check without a sound. This guard fails when a name that shipped disappears from
# the collectors, until controls/setting-renames.json says what it is called now, or
# tests/Fixtures/emitted-settings.json lists it under "retired" with the reason.

BeforeAll {
    $repoRoot = (Resolve-Path -Path (Join-Path -Path $PSScriptRoot -ChildPath '../..')).Path
    . (Join-Path -Path $repoRoot -ChildPath 'src/M365-Assess/Common/AssessmentDecisions.ps1')
    $script:renames = @(Get-DecisionRename)
    $script:snapshot = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'tests/Fixtures/emitted-settings.json') -Raw | ConvertFrom-Json -AsHashtable
    $script:emitted = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($pair in (& (Join-Path -Path $repoRoot -ChildPath 'scripts/Get-EmittedSetting.ps1'))) {
        [void]$script:emitted.Add("$($pair.CheckId) | $($pair.Setting)")
    }
    $script:known = @(foreach ($id in $script:snapshot.settings.Keys) { foreach ($name in $script:snapshot.settings[$id]) { "$id | $name" } })
    $script:retired = @($script:snapshot.retired | ForEach-Object { "$($_.checkId) | $($_.setting)" })
}

Describe 'Shipped Setting names keep their decisions (#1104)' {
    It 'finds names in collector source' {
        $script:emitted.Count | Should -BeGreaterThan 300
        $script:emitted | Should -Contain 'ENTRA-PASSWORD-002 | Custom Banned Password List Enforced'
        $script:emitted | Should -Contain 'DEFENDER-ANTISPAM-001 | Spam Action (*)' -Because 'run-time parts are recorded as an asterisk'
    }

    It 'every name that disappeared has a rename entry or a reason' {
        $renamed = @($script:renames | ForEach-Object { "$($_.from.checkId) | $($_.from.setting)" })
        $lost = @($script:known | Where-Object { -not $script:emitted.Contains($_) -and $renamed -cnotcontains $_ -and $script:retired -cnotcontains $_ })
        $because = "accepted risks and attestations match on these names. If you renamed them, add each to src/M365-Assess/controls/setting-renames.json. If the check is gone, list it under retired in tests/Fixtures/emitted-settings.json with a reason: $($lost -join '; ')"
        $lost | Should -BeNullOrEmpty -Because $because
    }

    It 'every emitted name is recorded, so a later rename is noticed' {
        $new = @($script:emitted | Where-Object { $script:known -cnotcontains $_ })
        $new | Should -BeNullOrEmpty -Because "run ./scripts/Get-EmittedSetting.ps1 -UpdateSnapshot and commit the result: $($new -join '; ')"
    }

    It 'every rename leads to a name a collector emits, with the same number of run-time parts' {
        foreach ($rename in $script:renames) {
            $target = Resolve-DecisionScope -CheckId $rename.from.checkId -Setting $rename.from.setting -Renames $script:renames
            $script:emitted | Should -Contain "$($target.CheckId) | $($target.Setting)"
            ($rename.from.setting -split '\*').Count | Should -Be ($rename.to.setting -split '\*').Count
            $rename.since | Should -Match '^\d+\.\d+\.\d+$'
        }
    }

    It 'every retired name has a reason and is no longer emitted' {
        foreach ($entry in $script:snapshot.retired) {
            $entry.reason | Should -Not -BeNullOrEmpty
            $script:emitted.Contains("$($entry.checkId) | $($entry.setting)") | Should -BeFalse
        }
    }
}
