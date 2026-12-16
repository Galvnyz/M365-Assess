# Issues #1049 / #1053: run every security-config collector the orchestrator
# schedules with every Microsoft Graph, Exchange, Purview and Power BI call
# denied, the way the orchestrator runs it, and require that
#   - no row is a Pass (a denied read is never evidence of a good setting), and
#   - after the orchestrator's not-evaluated backfill, every registry check the
#     collector owns has a row, so nothing vanishes from the report or score.
#
# Collectors are discovered from Orchestrator/AssessmentMaps.ps1, so a new
# collector is covered without editing this file.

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
            if (@(Get-CollectorCheckId -ScriptPath $path -RegistryCheckId $registryIds).Count -gt 0) {
                @{ Name = $collector.Label; Script = $relative; Section = $section }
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
        $names = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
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
            $body = "[CmdletBinding()] param([Parameter(ValueFromRemainingArguments)]`$Rest) throw '$($script:denied)'"
            Set-Item -Path "function:global:$name" -Value ([scriptblock]::Create($body))
        }
        @($names)
    }
}

Describe 'Collector with every service call denied: <Name>' -ForEach $script:collectorCases {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function global:Get-MgContext { @{ TenantId = 'test-tenant-id'; AuthType = 'Delegated'; Account = 'admin@contoso.com'; Environment = 'Global' } }
        function global:Import-Module { }
        $global:M365AssessRegistry = $script:registry

        $script:scriptPath = Join-Path $script:srcRoot $Script
        $script:stubs = @(Set-DeniedServiceStub -ScriptPath $script:scriptPath)

        $thrown = $null
        $raw = @()
        try { $raw = @(& $script:scriptPath 3>&1 2>$null) } catch { $thrown = $_ }
        $warnings = @($raw | Where-Object { $_ -is [System.Management.Automation.WarningRecord] })
        $script:rows = @($raw | Where-Object { $null -ne $_ -and $_ -isnot [System.Management.Automation.WarningRecord] -and $_.PSObject.Properties['CheckId'] -and $_.CheckId })
        $own = @($warnings | Where-Object { Test-CollectorOwnWarning -Warning $_ -SourceRoot $script:srcRoot })

        # The orchestrator backfills after an own warning (in-process run) or a
        # terminating error (catch path).
        $reason = if ($own.Count) { $own[0].Message } elseif ($thrown) { "$thrown" } else { '' }
        $script:backfill = @()
        if ($reason) {
            $script:backfill = @(Get-NotEvaluatedResult -ScriptPath $script:scriptPath -Rows $script:rows -Reason $reason -Registry $script:registry)
        }
        $script:owned = @(Get-CollectorCheckId -ScriptPath $script:scriptPath -RegistryCheckId $script:registryIds)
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

    It 'marks every backfilled check as not evaluated' {
        foreach ($row in $script:backfill) {
            $row.Status | Should -Be 'Unknown' -Because $row.CheckId
        }
    }

    AfterAll {
        foreach ($name in $script:stubs) { Remove-Item -Path "function:global:$name" -ErrorAction SilentlyContinue }
        foreach ($name in 'Update-CheckProgress', 'Get-MgContext', 'Import-Module') {
            Remove-Item -Path "function:global:$name" -ErrorAction SilentlyContinue
        }
    }
}
