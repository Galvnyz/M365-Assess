# Issue #1072: `$x = if (...) { @($y) } else { @() }` does not give an array.
# PowerShell enumerates the output of the if statement, so a single element comes
# back on its own. For a Graph hashtable, `$x.Count` is then the number of keys
# (a Global Administrator role with one member reported 36 admins). Wrap the
# whole statement instead: `$x = @(if (...) { $y })`.

Describe 'Array assignments from if statements stay arrays (#1072)' {
    BeforeAll {
        $srcRoot = (Resolve-Path (Join-Path $PSScriptRoot '../../src/M365-Assess')).Path
        # An `= if (...)` assignment whose else branch builds an array, without an
        # outer @( ... ) around the if statement.
        $pattern = '=\s*if\s*\(.*\}\s*else\s*\{\s*@\('
        $script:violations = @(Get-ChildItem -Path $srcRoot -Recurse -Include '*.ps1', '*.psm1' |
            Select-String -Pattern $pattern |
            ForEach-Object { "$($_.Path.Substring($srcRoot.Length + 1)):$($_.LineNumber): $($_.Line.Trim())" })
    }

    It 'confirms the unrolling this guards against' {
        $single = @{ value = @(@{ id = 'u1'; displayName = 'One'; userPrincipalName = 'one@contoso.com' }) }
        $unwrapped = if ($single['value']) { @($single['value']) } else { @() }
        $wrapped = @(if ($single['value']) { $single['value'] })
        $unwrapped.Count | Should -Be 3
        $wrapped.Count | Should -Be 1
    }

    It 'has no unwrapped array assignments from if statements in src' {
        $script:violations | Should -BeNullOrEmpty -Because "wrap the if statement in @( ... ) so a single element stays an array:`n$($script:violations -join "`n")"
    }
}
