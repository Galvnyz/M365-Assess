<#
.SYNOPSIS
    Pester consistency tests that catch metadata drift between project files.

.DESCRIPTION
    Validates relationships BETWEEN files rather than individual file contents.
    Catches stale counts, framework mismatches, section list inconsistencies,
    and version drift across the manifest, registry, report script, and docs.
#>

BeforeAll {
    $projectRoot = Resolve-Path "$PSScriptRoot/../.."
    $moduleRoot  = Join-Path $projectRoot 'src/M365-Assess'
    $manifest    = Import-PowerShellDataFile -Path "$moduleRoot/M365-Assess.psd1"
    $registry    = Get-Content -Path "$moduleRoot/controls/registry.json" -Raw | ConvertFrom-Json
    $reportScript  = Get-Content -Path "$moduleRoot/Common/Export-AssessmentReport.ps1" -Raw
    $orchestrator  = @(
        Get-Content -Path "$moduleRoot/Invoke-M365Assessment.ps1" -Raw
        Get-ChildItem -Path "$moduleRoot/Orchestrator/*.ps1" | ForEach-Object { Get-Content $_.FullName -Raw }
    ) -join "`n"
}

Describe 'Metadata Consistency' {

    Context 'Manifest FileList coverage' {
        It 'Should list all production .ps1 files in FileList' {
            $actualPs1 = Get-ChildItem -Path $moduleRoot -Filter '*.ps1' -Recurse |
                Where-Object {
                    $_.FullName -notmatch '[\\/](tests|docs|\.claude|\.superpowers|M365-Assessment|node_modules|assets|controls)[\\/]' -and
                    $_.Name     -notmatch '^_tmp'
                } |
                ForEach-Object {
                    $_.FullName.Replace("$moduleRoot", '').TrimStart('\', '/').Replace('/', '\')
                } |
                Sort-Object

            $manifestList = @($manifest.FileList | Sort-Object)

            foreach ($file in $actualPs1) {
                $manifestList | Should -Contain $file -Because "'$file' exists on disk but is missing from the manifest FileList"
            }
        }

        It 'Includes every framework definition and runtime report asset in a manifest-only package' {
            $required = @(
                'controls\cmmc-ez-handoff.json', 'controls\microsoft-first-party-appids.json', 'controls\tier0-permissions.json',
                'assets\report-appearance.js', 'assets\report-candidate.css', 'assets\report-candidate.js',
                'assets\report-app.js', 'assets\report-shell.css', 'assets\report-themes.css',
                'assets\react.production.min.js', 'assets\react-dom.production.min.js'
            )
            $required += @(Get-ChildItem -LiteralPath "$moduleRoot/controls/frameworks" -File -Filter '*.json' |
                ForEach-Object { "controls\frameworks\$($_.Name)" })
            $required += @(Get-ChildItem -LiteralPath "$moduleRoot/controls/baselines" -File -Filter '*.json' |
                ForEach-Object { "controls\baselines\$($_.Name)" })
            foreach ($entry in $required) {
                $manifest.FileList | Should -Contain $entry -Because 'packages must be self-contained'
            }
        }

        It 'Should not list files in FileList that do not exist on disk' {
            foreach ($entry in $manifest.FileList) {
                $fullPath = Join-Path $moduleRoot $entry
                Test-Path -Path $fullPath | Should -Be $true -Because "FileList entry '$entry' does not exist on disk"
            }
        }
    }

    Context 'Framework definitions consistency' {
        It 'Should dot-source Import-FrameworkDefinitions in the report script' {
            $reportScript | Should -Match 'Import-FrameworkDefinitions\.ps1' -Because 'report must load framework definitions dynamically'
        }

        It 'Should load all framework JSONs via Import-FrameworkDefinitions' {
            . "$moduleRoot/Common/Import-FrameworkDefinitions.ps1"
            $fws = Import-FrameworkDefinitions -FrameworksPath "$moduleRoot/controls/frameworks"
            $fws.Count | Should -BeGreaterOrEqual 14 -Because 'all framework JSONs should load successfully'
        }

        It 'Should have every framework JSON specify a frameworkId matching a registry key' {
            . "$moduleRoot/Common/Import-FrameworkDefinitions.ps1"
            $fws = Import-FrameworkDefinitions -FrameworksPath "$moduleRoot/controls/frameworks"
            $regFwKeys = @($registry.checks | ForEach-Object {
                if ($_.frameworks) { $_.frameworks.PSObject.Properties.Name }
            } | Sort-Object -Unique)

            foreach ($fw in $fws) {
                $regFwKeys | Should -Contain $fw.frameworkId -Because "framework '$($fw.frameworkId)' should be referenced in at least one registry entry"
            }
        }
    }

    Context 'Section names consistency' {
        It 'Should define sectionServiceMap in the orchestrator' {
            $orchestrator | Should -Match '\$sectionServiceMap\s*=\s*@\{' -Because 'orchestrator must define $sectionServiceMap'
        }

        It 'Should have sectionServiceMap with at least 10 sections' {
            $sectionMatches = [regex]::Matches($orchestrator, "^\s+'(\w+)'\s*=\s*@\(", [System.Text.RegularExpressions.RegexOptions]::Multiline)
            # Filter to those inside the sectionServiceMap block
            $mapStart  = $orchestrator.IndexOf('$sectionServiceMap = @{')
            $mapEnd    = $orchestrator.IndexOf('}', $mapStart + 20)
            $mapBlock  = $orchestrator.Substring($mapStart, $mapEnd - $mapStart)
            $mapKeys   = [regex]::Matches($mapBlock, "^\s+'(\w+)'\s*=\s*@\(", [System.Text.RegularExpressions.RegexOptions]::Multiline) |
                         ForEach-Object { $_.Groups[1].Value }

            $mapKeys.Count | Should -BeGreaterOrEqual 10 -Because 'sectionServiceMap should cover at least 10 service sections'
        }
    }

    Context 'Registry integrity' {
        It 'Should have all automated checks reference a collector in sync-scope.json' {
            # controls/sync-scope.json is the single source of truth for which
            # collector families ship in this module. The sync workflow partitions
            # the upstream CheckID registry (which also carries WIN-*/AZ-* scopes)
            # to this list, so any collector outside it appearing here means the
            # partition was bypassed. 'Backup' is a known-but-unimplemented
            # collector (BACKUP-ENABLED-001, Microsoft 365 Backup) kept in scope
            # pending a src/M365-Assess/Backup/ collector.
            $scopeJson = Get-Content -Path "$moduleRoot/controls/sync-scope.json" -Raw | ConvertFrom-Json
            $validCollectors = @($scopeJson.collectors)
            $validCollectors.Count | Should -BeGreaterThan 0 -Because 'sync-scope.json must define the collector allowlist'

            $automated = @($registry.checks | Where-Object { $_.hasAutomatedCheck -eq $true })
            $automated.Count | Should -BeGreaterThan 0 -Because 'registry should contain automated checks'

            foreach ($check in $automated) {
                $check.collector | Should -BeIn $validCollectors -Because "$($check.checkId) references collector '$($check.collector)' which is not in controls/sync-scope.json"
            }
        }

        It 'Should allowlist both the legacy and renamed critical-exposure collector during the #968 transition' {
            # #968: the upstream CheckID collector rename (StrykerReadiness -> CriticalExposure)
            # and the local report revive land in separate PRs. Both names stay allowlisted so the
            # 9 critical-exposure checks survive a registry sync regardless of which name it carries.
            $scopeJson  = Get-Content -Path "$moduleRoot/controls/sync-scope.json" -Raw | ConvertFrom-Json
            $collectors = @($scopeJson.collectors)
            $collectors | Should -Contain 'StrykerReadiness' -Because 'the registry still carries the legacy collector name until the CheckID rename syncs'
            $collectors | Should -Contain 'CriticalExposure' -Because 'the renamed collector must be accepted ahead of the CheckID sync'
        }

        It 'Should have no duplicate checkIds in the registry' {
            $allIds   = @($registry.checks | Select-Object -ExpandProperty checkId)
            $uniqueIds = @($allIds | Sort-Object -Unique)
            $allIds.Count | Should -Be $uniqueIds.Count -Because 'every checkId must be unique in the registry'
        }

        It 'Should have COMPLIANCE.md mention the current registry check count' {
            # COMPLIANCE.md moved to docs/user/ in the #906 docs consolidation;
            # check the canonical location first so this assertion actually runs.
            $compliancePath = Join-Path $projectRoot.Path 'docs/user/COMPLIANCE.md'
            if (-not (Test-Path -Path $compliancePath)) {
                $compliancePath = Join-Path $projectRoot.Path 'COMPLIANCE.md'
            }
            if (-not (Test-Path -Path $compliancePath)) {
                Set-ItResult -Skipped -Because 'COMPLIANCE.md does not exist in this repo'
                return
            }
            $complianceMd = Get-Content -Path $compliancePath -Raw
            $regCount     = $registry.checks.Count
            $complianceMd | Should -Match "\b$regCount\b" -Because "COMPLIANCE.md should reference the registry check count ($regCount)"
        }
    }

    Context 'Workflow scripts' {
        It 'Should read event values from the environment, never from an expression inside a script' {
            $found = foreach ($file in Get-ChildItem -Path "$projectRoot/.github/workflows" -Filter '*.yml') {
                $indent = -1
                foreach ($line in Get-Content -Path $file.FullName) {
                    $depth = $line.Length - $line.TrimStart().Length
                    if ($indent -ge 0 -and $line.Trim() -and $depth -le $indent) { $indent = -1 }
                    if ($line -match '^\s*(?:- )?run:') { $indent = $depth }
                    if ($indent -ge 0 -and $line -match '\$\{\{[^}]*(?:github\.event\.|github\.head_ref|inputs\.)') { "$($file.Name): $($line.Trim())" }
                }
            }
            $found | Should -BeNullOrEmpty
        }
    }

    Context 'Version consistency' {
        It 'Should have SECURITY.md support the major version of the manifest, with links that work' {
            $security = Get-Content -Path "$projectRoot/SECURITY.md" -Raw
            $major    = ([version]$manifest.ModuleVersion).Major
            $security | Should -Match "Latest $major\.x release \| Yes" -Because 'the supported version was wrong for two major versions (#1489)'
            foreach ($link in [regex]::Matches($security, '\]\((?!https?:|#)([^)#]+)')) {
                Join-Path $projectRoot $link.Groups[1].Value | Should -Exist
            }
        }

        It 'Should have README badge matching manifest version' {
            $readme  = Get-Content -Path "$projectRoot/README.md" -Raw
            $version = $manifest.ModuleVersion
            $readme | Should -Match "version-$([regex]::Escape($version))-blue" -Because "README badge should reflect manifest version $version"
        }

        It 'Should have CHANGELOG entry for current manifest version' {
            $changelog = Get-Content -Path "$projectRoot/CHANGELOG.md" -Raw
            $version   = $manifest.ModuleVersion
            $changelog | Should -Match "\[$([regex]::Escape($version))\]" -Because "CHANGELOG should have a section for version $version"
        }

        It 'Should have manifest ReleaseNotes mention the current version' {
            $version      = $manifest.ModuleVersion
            $releaseNotes = $manifest.PrivateData.PSData.ReleaseNotes
            $releaseNotes | Should -Match "v$([regex]::Escape($version))" -Because "ReleaseNotes should reference the current version v$version"
        }
    }
}
