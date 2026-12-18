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

    It 'wraps calls to array-returning functions in @( ) when assigning the result' {
        # A function that ends with `@(...)` still has its output enumerated, so one
        # result arrives on its own (ENTRA-ADMIN-001 showed "excluding 12 break-glass"
        # for one break-glass account). Assignments must wrap the call: $x = @(Get-Foo).
        $files = Get-ChildItem -Path $srcRoot -Recurse -Include '*.ps1', '*.psm1'
        $asts = foreach ($file in $files) {
            [pscustomobject]@{
                Path = $file.FullName
                Ast  = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$null)
            }
        }
        $arrayFunctions = @{}
        foreach ($entry in $asts) {
            $definitions = $entry.Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
            foreach ($definition in $definitions) {
                if (-not $definition.Body.EndBlock) { continue }
                $statements = @($definition.Body.EndBlock.Statements)
                if ($statements.Count -eq 0) { continue }
                $last = $statements[-1].Extent.Text.Trim()
                if ($last -match '^(return\s+)?@\(' -or $last -match '\.ToArray\(\)$') { $arrayFunctions[$definition.Name] = $true }
            }
        }
        $arrayFunctions.Count | Should -BeGreaterThan 0

        $unwrapped = foreach ($entry in $asts) {
            $assignments = $entry.Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true)
            foreach ($assignment in $assignments) {
                # Discarding output ($null = Foo) keeps nothing, so it cannot unroll.
                if ($assignment.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
                    $assignment.Left.VariablePath.UserPath -eq 'null') { continue }
                $right = $assignment.Right
                if ($right -isnot [System.Management.Automation.Language.PipelineAst]) { continue }
                $first = $right.PipelineElements[0]
                if ($first -isnot [System.Management.Automation.Language.CommandAst]) { continue }
                $name = $first.GetCommandName()
                if ($name -and $arrayFunctions.ContainsKey($name)) {
                    "$($entry.Path.Substring($srcRoot.Length + 1)):$($assignment.Extent.StartLineNumber): $($assignment.Extent.Text.Split("`n")[0].Trim())"
                }
            }
        }
        @($unwrapped) | Should -BeNullOrEmpty -Because "wrap the call in @( ... ) so a single result stays an array:`n$(@($unwrapped) -join "`n")"
    }
}
