<#
.SYNOPSIS
    Lists the registry check IDs that a collector in the module emits.
.DESCRIPTION
    Scans the module's PowerShell source (everything under src/M365-Assess except
    controls/) for quoted check-ID literals such as 'ENTRA-MFA-001' and returns the
    distinct IDs found. Every collector passes its CheckId to Add-Setting (or a
    wrapper) as a literal, so a registry check whose ID never appears here has no
    emitting collector.

    Used by tests/Behavior/Registry-Emitter-Coverage.Tests.ps1 (the orphan guard,
    #1091) and scripts/Build-RegistryStats.ps1 (emitted vs registered counts).
.PARAMETER ModuleRoot
    Path to src/M365-Assess. Defaults to the module folder next to this script.
.EXAMPLE
    PS> ./scripts/Get-EmittedCheckId.ps1
    Returns the check IDs that appear as literals in collector source.
#>
[CmdletBinding()]
[OutputType([string[]])]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$ModuleRoot = (Join-Path -Path (Split-Path -Parent (Split-Path -Parent $PSCommandPath)) -ChildPath 'src/M365-Assess')
)

$controlsPath = Join-Path -Path $ModuleRoot -ChildPath 'controls'
$pattern = '[''"]([A-Z][A-Z0-9]*(?:-[A-Z0-9]+)*-\d{3})[''"]'
$ids = [System.Collections.Generic.HashSet[string]]::new()

$sourceFiles = Get-ChildItem -Path $ModuleRoot -Recurse -File -Include '*.ps1', '*.psm1' |
    Where-Object { -not $_.FullName.StartsWith($controlsPath) }
foreach ($file in $sourceFiles) {
    $text = Get-Content -Path $file.FullName -Raw
    foreach ($match in [regex]::Matches($text, $pattern)) {
        [void]$ids.Add($match.Groups[1].Value)
    }
}

Write-Output -InputObject ([string[]]@($ids | Sort-Object)) -NoEnumerate
