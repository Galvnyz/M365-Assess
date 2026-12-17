# Issues #1049 / #1053: run every security-config collector the orchestrator
# schedules with every Microsoft Graph, Exchange, Purview and Power BI call
# denied, the way the orchestrator runs it, and require that
#   - no row is a Pass (a denied read is never evidence of a good setting), and
#   - after the orchestrator's not-evaluated backfill, every registry check the
#     collector owns has a row, so nothing vanishes from the report or score.
#
# Collectors are discovered from Orchestrator/AssessmentMaps.ps1, so a new
# collector is covered without editing this file. Inventory and report
# collectors that write no verdict are left out.

BeforeDiscovery {
    $srcRoot = (Resolve-Path "$PSScriptRoot/../../src/M365-Assess").ProviderPath
    . "$srcRoot/Orchestrator/AssessmentMaps.ps1"
    . "$srcRoot/Orchestrator/Get-NotEvaluatedResult.ps1"
    . "$srcRoot/Common/Import-ControlRegistry.ps1"
    $registry = Import-ControlRegistry -ControlsPath "$srcRoot/controls"
    $registryIds = @($registry.Keys | Where-Object { $_ -ne '__cisReverseLookup' -and $registry[$_].hasAutomatedCheck -ne $false })
    $maps = Get-AssessmentMaps

    $script:collectorCases = foreach ($section in $maps.CollectorMap.Keys) {
        foreach ($collector in $maps.CollectorMap[$section]) {
            $relative = $collector.Script -replace '\\', '/'
            $path = Join-Path $srcRoot $relative
            # Covered: every collector that owns registry checks, plus any other
            # collector that writes a Pass verdict (SOC 2). Collectors that only
            # report inventory write no verdict and are left out.
            $writesVerdict = (Get-Content -LiteralPath $path -Raw) -match "(?i)Status\s*=\s*'Pass'|-Status\s+'Pass'|'Pass'\s*\}\s*else"
            if ($writesVerdict -or @(Get-CollectorCheckId -ScriptPath $path -RegistryCheckId $registryIds).Count -gt 0) {
                @{
                    Name     = $collector.Label; Script = $relative; Section = $section
                    Params   = if ($collector.ContainsKey('Params')) { $collector.Params } else { @{} }
                    CheckIds = @(if ($collector.ContainsKey('CheckIds')) { $collector.CheckIds })
                }
            }
        }
    }
}

BeforeAll {
    $script:srcRoot = (Resolve-Path "$PSScriptRoot/../../src/M365-Assess").ProviderPath
    . "$script:srcRoot/Orchestrator/AssessmentHelpers.ps1"
    . "$script:srcRoot/Orchestrator/Get-NotEvaluatedResult.ps1"
    . "$script:srcRoot/Common/Import-ControlRegistry.ps1"
    $script:registry = Import-ControlRegistry -ControlsPath "$script:srcRoot/controls"
    $script:registryIds = @($script:registry.Keys | Where-Object { $_ -ne '__cisReverseLookup' -and $script:registry[$_].hasAutomatedCheck -ne $false })
    $script:denied = 'Response status code does not indicate success: Forbidden (403).'

    # Every function this repository defines; never replaced by a stub.
    $script:ownFunctions = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($file in Get-ChildItem -Path $script:srcRoot -Recurse -Filter '*.ps1') {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$null)
        foreach ($fn in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
            [void]$script:ownFunctions.Add($fn.Name)
        }
    }

    # Replaces every external service command a collector calls with one that
    # throws Forbidden. Returns the stub names so they can be removed.
    function Set-DeniedServiceStub {
        param([string]$ScriptPath)
        $dir = Split-Path $ScriptPath -Parent
        $files = @($ScriptPath)
        $text = Get-Content -LiteralPath $ScriptPath -Raw
        foreach ($m in [regex]::Matches($text, "-ChildPath\s+'([^'\\/]+\.ps1)'")) {
            $sibling = Join-Path $dir $m.Groups[1].Value
            if (Test-Path $sibling) { $files += $sibling }
        }
        # Graph calls go through Invoke-SafeGraphRequest, so the collector may never
        # name Invoke-MgGraphRequest itself; another test file's global stub of it
        # must not answer for the tenant.
        $names = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        [void]$names.Add('Invoke-MgGraphRequest')
        foreach ($file in $files) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file, [ref]$null, [ref]$null)
            foreach ($cmd in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)) {
                $name = $cmd.GetCommandName()
                if (-not $name -or $name -notmatch '^[A-Za-z]+-[A-Za-z0-9]+$' -or $script:ownFunctions.Contains($name)) { continue }
                if ($name -in @('Get-MgContext', 'Import-Module')) { continue }   # provided by the test
                $existing = Get-Command -Name $name -ErrorAction SilentlyContinue
                $isService = $name -match '-(Mg|MgBeta)[A-Z]|PowerBI|^Invoke-MgGraphRequest$'
                if (-not $existing -or $isService) { [void]$names.Add($name) }
            }
        }
        foreach ($name in $names) {
            Save-GlobalFunction -Name $name
            $body = "[CmdletBinding()] param([Parameter(ValueFromRemainingArguments)]`$Rest) throw '$($script:denied)'"
            Set-Item -Path "function:global:$name" -Value ([scriptblock]::Create($body))
        }
        @($names)
    }

    # Global functions that other test files define (for example an
    # Invoke-MgGraphRequest stub for Mock to bind to) are put back afterwards,
    # not removed.
    if (-not $global:AllCollectorsDeniedSaved) { $global:AllCollectorsDeniedSaved = @{} }
    function Save-GlobalFunction {
        param([string]$Name)
        if ($global:AllCollectorsDeniedSaved.ContainsKey($Name)) { return }
        # Get-Item does not take a scope qualifier; called from the test scope it
        # sees the global function unless a test-local one shadows it.
        $existing = Get-Item -Path "Function:\$Name" -ErrorAction SilentlyContinue
        $global:AllCollectorsDeniedSaved[$Name] = if ($existing) { $existing.ScriptBlock } else { $null }
    }
    function Restore-GlobalFunction {
        foreach ($name in @($global:AllCollectorsDeniedSaved.Keys)) {
            # Remove-Item ignores a scope qualifier, so the plain path is used;
            # every stub this file makes is global.
            Remove-Item -Path "Function:\$name" -ErrorAction SilentlyContinue
            if ($global:AllCollectorsDeniedSaved[$name]) { Set-Item -Path "function:global:$name" -Value $global:AllCollectorsDeniedSaved[$name] }
        }
        $global:AllCollectorsDeniedSaved.Clear()
    }
}

Describe 'Collector with every service call denied: <Name>' -ForEach $script:collectorCases {
    BeforeAll {
        foreach ($name in 'Update-CheckProgress', 'Get-MgContext', 'Import-Module') { Save-GlobalFunction -Name $name }
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function global:Get-MgContext { @{ TenantId = 'test-tenant-id'; AuthType = 'Delegated'; Account = 'admin@contoso.com'; Environment = 'Global' } }
        function global:Import-Module { }
        $global:M365AssessRegistry = $script:registry

        $script:scriptPath = Join-Path $script:srcRoot $Script
        $script:stubs = @(Set-DeniedServiceStub -ScriptPath $script:scriptPath)

        $thrown = $null
        $raw = @()
        $collectorParams = $Params
        try { $raw = @(& $script:scriptPath @collectorParams 3>&1 2>$null) } catch { $thrown = $_ }
        $warnings = @($raw | Where-Object { $_ -is [System.Management.Automation.WarningRecord] })
        $script:rows = @($raw | Where-Object { $null -ne $_ -and $_ -isnot [System.Management.Automation.WarningRecord] -and $_.PSObject.Properties['CheckId'] -and $_.CheckId })
        $own = @($warnings | Where-Object { Test-CollectorOwnWarning -Warning $_ -SourceRoot $script:srcRoot })

        # The orchestrator backfills after an own warning (in-process run) or a
        # terminating error (catch path).
        $reason = if ($own.Count) { $own[0].Message } elseif ($thrown) { "$thrown" } else { '' }
        $script:backfill = @()
        if ($reason) {
            $script:backfill = @(Get-NotEvaluatedResult -ScriptPath $script:scriptPath -Rows $script:rows -Reason $reason -Registry $script:registry -CheckId @($CheckIds | Where-Object { $_ }))
        }
        $script:owned = @(Get-CollectorCheckId -ScriptPath $script:scriptPath -RegistryCheckId $script:registryIds)
        # Pester can hand an empty CheckIds over as $null; only a real list filters.
        $ownedIds = @($CheckIds | Where-Object { $_ })
        if ($ownedIds.Count -gt 0) { $script:owned = @($script:owned | Where-Object { $_ -in $ownedIds }) }
    }

    It 'reports no Pass for any check' {
        $passes = @($script:rows | Where-Object { $_.Status -eq 'Pass' } | ForEach-Object { "$($_.CheckId): $($_.CurrentValue)" })
        $passes | Should -BeNullOrEmpty
    }

    It 'accounts for every check it owns once the backfill runs' {
        $present = @(@($script:rows) + @($script:backfill) | ForEach-Object { $_.CheckId -replace '\.\d+$', '' } | Sort-Object -Unique)
        $missing = @($script:owned | Where-Object { $_ -notin $present })
        $missing | Should -BeNullOrEmpty
    }

    It 'backfills no check another run of the same script owns' {
        $foreign = @($script:backfill | Where-Object { ($_.CheckId -replace '\.\d+$', '') -notin $script:owned })
        $foreign.CheckId | Should -BeNullOrEmpty
    }

    It 'marks every backfilled check as not evaluated' {
        foreach ($row in $script:backfill) {
            $row.Status | Should -Be 'Unknown' -Because $row.CheckId
        }
    }

    AfterAll {
        Restore-GlobalFunction
    }
}
