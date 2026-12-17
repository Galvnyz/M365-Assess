#Requires -Version 7.6
<#
.SYNOPSIS
    Exercises an unpacked, locally built report package with the synthetic sample.
.DESCRIPTION
    Requires Microsoft.PowerShell.PSResourceGet with Compress-PSResource, the
    module's declared dependencies, ImportExcel 7.8.10 and Pester 5.7.1.
    Builds a temporary NuGet archive from the manifest file list. Runs the
    packaged assessment with fixture collectors, checks private attachments,
    compares all legacy report data and rehearses rollback. No service
    connection, registration or publishing occurs.
.PARAMETER OutputRoot
    Optional parent for a new, unique copy of the sealed private assessment.
    The temporary package and historical replay are always removed by Pester.
    With no OutputRoot, the private assessment is removed too.
.EXAMPLE
    pwsh -NoProfile -File ./scripts/Test-ReportPackage.ps1
.EXAMPLE
    pwsh -NoProfile -File ./scripts/Test-ReportPackage.ps1 -OutputRoot ./M365-Assessment/report-package
#>
[CmdletBinding()]
param([string]$OutputRoot)

$ErrorActionPreference = 'Stop'
Import-Module Pester -RequiredVersion 5.7.1 -ErrorAction Stop
Import-Module ImportExcel -RequiredVersion 7.8.10 -ErrorAction Stop
$null = Get-Command Compress-PSResource -ErrorAction Stop
$runFolder = ''
if ($OutputRoot) {
    $name = 'run-{0}-{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'), [guid]::NewGuid().ToString('N')
    $runFolder = (New-Item -Path (Join-Path $OutputRoot $name) -ItemType Directory -ErrorAction Stop).FullName
}
$config = New-PesterConfiguration
$config.Run.Container = New-PesterContainer -Path (Join-Path $PSScriptRoot '../tests/Release/Report-Package.Tests.ps1') -Data @{
    PackageValidation = $true
    RetainFolder = $runFolder
}
$config.TestRegistry.Enabled = $false
$config.Output.Verbosity = 'Detailed'
$config.Run.PassThru = $true
$result = Invoke-Pester -Configuration $config
if ($result.Result -ne 'Passed' -or -not $result.PassedCount -or $result.SkippedCount) {
    throw 'Local report package validation failed.'
}
if ($runFolder) {
    $report = Join-Path $runFolder '_Assessment-Report_contoso.html'
    if (-not (Test-Path -LiteralPath $report -PathType Leaf)) { throw 'The private sample report was not retained.' }
    Write-Host "Synthetic private report: $report"
}
