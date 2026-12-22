<#
.SYNOPSIS
    Lists the check and setting names that collectors emit, as written in source.
.DESCRIPTION
    An assessor decision (accepted risk or attestation) is matched on the check ID
    and the exact Setting name, so a shipped Setting name is a contract (#1104).
    This script reads every hashtable or command call in the module that gives both
    a CheckId and a Setting as text, and returns the pairs. Parts filled in at run
    time, such as a policy name, are returned as an asterisk.

    Used by tests/Behavior/Setting-Rename-Guard.Tests.ps1, which compares the list
    with tests/Fixtures/emitted-settings.json. A name that disappears needs an entry
    in src/M365-Assess/controls/setting-renames.json.
.PARAMETER ModuleRoot
    Path to src/M365-Assess. Defaults to the module folder next to this script.
.PARAMETER UpdateSnapshot
    Adds the current names to tests/Fixtures/emitted-settings.json. Run it after
    adding or renaming a Setting.
.EXAMPLE
    PS> ./scripts/Get-EmittedSetting.ps1
    Returns objects with CheckId and Setting.
.EXAMPLE
    PS> ./scripts/Get-EmittedSetting.ps1 -UpdateSnapshot
    Records names added since the last update.
#>
[CmdletBinding()]
[OutputType([PSCustomObject])]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$ModuleRoot = (Join-Path -Path (Split-Path -Parent (Split-Path -Parent $PSCommandPath)) -ChildPath 'src/M365-Assess'),

    [Parameter()]
    [switch]$UpdateSnapshot
)

function Get-TextTemplate {
    # Literal text with run-time parts replaced by '*', or $null when the value is
    # not a string literal at all (a variable or an expression).
    param([System.Management.Automation.Language.Ast]$Ast)
    $node = $Ast
    if ($node -is [System.Management.Automation.Language.PipelineAst]) { $node = $node.GetPureExpression() }
    if ($node -is [System.Management.Automation.Language.CommandExpressionAst]) { $node = $node.Expression }
    if ($node -is [System.Management.Automation.Language.StringConstantExpressionAst]) { return $node.Value }
    if ($node -isnot [System.Management.Automation.Language.ExpandableStringExpressionAst]) { return $null }
    $text = $node.Extent.Text
    $offset = $node.Extent.StartOffset
    foreach ($part in @($node.NestedExpressions | Sort-Object -Property { $_.Extent.StartOffset } -Descending)) {
        $from = $part.Extent.StartOffset - $offset
        $text = $text.Remove($from, $part.Extent.EndOffset - $part.Extent.StartOffset).Insert($from, '*')
    }
    return $text.Trim('"')
}

$controlsPath = Join-Path -Path $ModuleRoot -ChildPath 'controls'
$pairs = [System.Collections.Generic.Dictionary[string, PSCustomObject]]::new()
$sourceFiles = Get-ChildItem -Path $ModuleRoot -Recurse -File -Include '*.ps1', '*.psm1' |
    Where-Object { -not $_.FullName.StartsWith($controlsPath) }
foreach ($file in $sourceFiles) {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$null)
    $nodes = $ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.HashtableAst] -or
            $node -is [System.Management.Automation.Language.CommandAst]
        }, $true)
    foreach ($node in $nodes) {
        $found = @{}
        if ($node -is [System.Management.Automation.Language.HashtableAst]) {
            foreach ($entry in $node.KeyValuePairs) {
                $key = [string]$entry.Item1.Extent.Text.Trim("'", '"')
                if ($key -in 'CheckId', 'Setting') { $found[$key] = Get-TextTemplate -Ast $entry.Item2 }
            }
        }
        else {
            $elements = $node.CommandElements
            for ($i = 0; $i -lt $elements.Count - 1; $i++) {
                if ($elements[$i] -is [System.Management.Automation.Language.CommandParameterAst] -and
                    $elements[$i].ParameterName -in 'CheckId', 'Setting' -and -not $elements[$i].Argument) {
                    $found[$elements[$i].ParameterName] = Get-TextTemplate -Ast $elements[$i + 1]
                }
            }
        }
        # A name made only of run-time text has nothing to rename.
        if ($found['CheckId'] -notmatch '^[A-Z][A-Z0-9-]+-\d{3}$' -or $found['Setting'] -notmatch '[A-Za-z]') { continue }
        $pairs["$($found['CheckId'])`n$($found['Setting'])"] = [PSCustomObject]@{ CheckId = $found['CheckId']; Setting = $found['Setting'] }
    }
}

$sorted = @($pairs.Keys)
[Array]::Sort($sorted, [System.StringComparer]::Ordinal)
$result = @($sorted | ForEach-Object { $pairs[$_] })

if ($UpdateSnapshot) {
    # Names are only added here. A name that is gone from the source stays listed, so
    # the guard keeps asking for a rename entry or a reason under "retired".
    $path = Join-Path -Path $ModuleRoot -ChildPath '../../tests/Fixtures/emitted-settings.json'
    $names = [System.Collections.Generic.SortedDictionary[string, System.Collections.Generic.SortedSet[string]]]::new([System.StringComparer]::Ordinal)
    $retired = @()
    if (Test-Path -LiteralPath $path) {
        $saved = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -AsHashtable
        $retired = @($saved.retired)
        foreach ($id in $saved.settings.Keys) { $names[$id] = [System.Collections.Generic.SortedSet[string]]::new([string[]]@($saved.settings[$id]), [System.StringComparer]::Ordinal) }
    }
    foreach ($pair in $result) {
        if (-not $names.ContainsKey($pair.CheckId)) { $names[$pair.CheckId] = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::Ordinal) }
        [void]$names[$pair.CheckId].Add($pair.Setting)
    }
    $snapshot = [ordered]@{}
    foreach ($id in $names.Keys) { $snapshot[$id] = @($names[$id]) }
    $json = ([ordered]@{
            description = 'Setting names collectors emit or have emitted in a release, by check (#1104). Add names with scripts/Get-EmittedSetting.ps1 -UpdateSnapshot. An asterisk is filled in at run time. When a name goes away, add it to controls/setting-renames.json, or to "retired" with the reason decisions cannot follow it.'
            settings    = $snapshot
            retired     = $retired
        } | ConvertTo-Json -Depth 4) -replace "`r`n", "`n"
    Set-Content -Path $path -Value $json -Encoding utf8NoBOM
    Write-Verbose "Wrote $($names.Count) checks to $path"
    return
}
$result
