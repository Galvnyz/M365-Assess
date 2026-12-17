#Requires -Version 7.6
<#
.SYNOPSIS
    Runs the synthetic report qualification suite in a new local folder.
.DESCRIPTION
    Requires the dependencies of Test-ReportPackage.ps1, Node 24, npm ci and
    Playwright Chromium, Firefox and WebKit. No tenant or credentials are used.
    A successful run records automated evidence only. It cannot authorize a
    renderer switch, confirm live results, or sign off accessibility.
.PARAMETER OutputRoot
    Parent directory for a new run. Existing evidence is never overwritten.
.PARAMETER Trials
    Cold and warm samples per scenario. Fewer than 20 is a smoke run.
.EXAMPLE
    pwsh -NoProfile -File ./scripts/Test-ReportQualification.ps1
#>
[CmdletBinding()]
param(
    [string]$OutputRoot = (Join-Path $PSScriptRoot '../M365-Assessment/report-qualification'),
    [ValidateRange(1, 100)][int]$Trials = 20
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$run = (New-Item -Path (Join-Path $OutputRoot ("run-" + [guid]::NewGuid().ToString('N'))) -ItemType Directory).FullName
Write-Host "Report qualification output $run"

function Invoke-ReportProbe {
    param([string]$Log, [string[]]$Arguments)
    & node @Arguments 2> (Join-Path $run "$Log.err.log") | Set-Content -LiteralPath (Join-Path $run $Log) -Encoding utf8NoBOM
    if ($LASTEXITCODE) { throw "Report check failed. Inspect $Log and $Log.err.log in $run" }
}

function Test-ReportCheckoutChanged {
    # Avoid a false change on Windows when Git normalizes regenerated LF assets.
    git diff --quiet HEAD --
    if ($LASTEXITCODE -gt 1) { throw 'Cannot compare tracked files.' }
    if ($LASTEXITCODE -eq 1) { return $true }
    $others = @(git ls-files --others --exclude-standard)
    if ($LASTEXITCODE) { throw 'Cannot inspect untracked files.' }
    return $others.Count -gt 0
}

Push-Location $repo
try {
    Import-Module Pester -RequiredVersion 5.7.1
    Import-Module ImportExcel -RequiredVersion 7.8.10 -DisableNameChecking
    $revision = git rev-parse HEAD
    if ($LASTEXITCODE) { throw 'Cannot identify the current Git revision.' }
    $assets = @('report-app.js','report-candidate.js','report-candidate.css') | ForEach-Object {
        "src/M365-Assess/assets/$_"
    }
    # Check sync without overwriting uncommitted work in the generated bundles.
    git diff --quiet HEAD -- $assets
    if ($LASTEXITCODE) { throw 'Commit or set aside local bundle changes before qualification.' }
    $dirty = Test-ReportCheckoutChanged
    # Smoke runs record the initial dirty state in build.json.
    if ($dirty -and $Trials -ge 20) { throw 'Full qualification requires a clean checkout. Use fewer trials for a local smoke run.' }
    Invoke-ReportProbe 'build.log' @('scripts/build-report.mjs')
    git diff --quiet HEAD -- $assets
    if ($LASTEXITCODE) { throw 'Generated report assets differ from the checked-in bundles.' }
    $hashes = [ordered]@{}
    foreach ($asset in $assets) { $hashes[$asset] = (Get-FileHash -LiteralPath $asset).Hash }

    Write-Host 'Running JavaScript and report-specific PowerShell tests'
    Invoke-ReportProbe 'javascript.tap' @('--test','--test-reporter=tap','tests/JavaScript/*.test.mjs')
    $cfg = New-PesterConfiguration
    $cfg.Run.Path = @('ReportModel','ReportSources','ReportChanges','ReportInventory','RemediationParity') |
        ForEach-Object { "./tests/Common/$_.Tests.ps1" }
    $cfg.Run.PassThru = $true
    $cfg.TestRegistry.Enabled = $false
    $cfg.Output.Verbosity = 'Normal'
    $result = Invoke-Pester -Configuration $cfg
    $tests = @($result.Tests | ForEach-Object {
        [ordered]@{ name = $_.ExpandedPath; file = (Split-Path $_.ScriptBlock.File -Leaf); result = $_.Result }
    })
    ConvertTo-Json -InputObject $tests -Depth 4 | Set-Content -LiteralPath "$run/powershell.json"
    if ($result.Result -ne 'Passed' -or !$result.PassedCount -or $result.SkippedCount) {
        throw 'Report PowerShell checks failed or were skipped.'
    }

    Write-Host 'Validating offline release artifacts and a clean local package'
    & pwsh -NoProfile -File ./scripts/Test-ReleaseValidation.ps1 -OutputRoot "$run/release" *> "$run/release.log"
    if ($LASTEXITCODE) { throw "Inspect $run/release.log" }
    $package = & ./scripts/Test-ReportPackage.ps1 -PassThru -InstalledModulePath "$run/module/M365-Assess" -OutputRoot "$run/sample" 3> "$run/package-warnings.log" 6> "$run/package.log"
    if (!$package.InstalledModulePath -or !$package.ReportPath -or !$package.Passed) {
        throw "No package or sample was produced. Inspect $run/package.log"
    }
    $meta = [ordered]@{
        revision = $revision
        dirty = $dirty
        assets = $hashes
        trials = $Trials
        packageTests = @($package.Tests)
        sample = [IO.Path]::GetRelativePath($run,$package.ReportPath).Replace('\','/')
    }
    $meta | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath "$run/build.json"

    Write-Host 'Exercising the standalone report and both scale fixtures'
    Invoke-ReportProbe 'browsers.jsonl' @('tests/Browser/report.mjs','--candidate','--strict','--trials',"$Trials")
    $scale = @('tests/Browser/large-report.mjs','--trials',"$Trials")
    Invoke-ReportProbe 'checkout.jsonl' $scale
    Invoke-ReportProbe 'installed.jsonl' ($scale + @('--module',$package.InstalledModulePath))
    $finalRevision = git rev-parse HEAD
    if ($LASTEXITCODE -or $finalRevision -ne $revision) { throw 'Revision changed during qualification.' }
    $changed = Test-ReportCheckoutChanged
    if ($changed -and !$dirty) { throw 'Worktree changed during qualification.' }
    foreach ($asset in $assets) {
        if ((Get-FileHash -LiteralPath $asset).Hash -ne $hashes[$asset]) { throw "Bundle changed during qualification: $asset" }
    }
    & node scripts/report-qualification.mjs $run
    if ($LASTEXITCODE) { throw "Incomplete qualification. Inspect $run" }
    Write-Host "Synthetic verification record $run/Qualification.md"
}
finally { Pop-Location }
