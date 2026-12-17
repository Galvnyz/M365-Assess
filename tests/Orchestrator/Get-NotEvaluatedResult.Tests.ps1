# Issue #1049: a check that a collector never reported because of a collection
# error must appear as not evaluated, not vanish from the report and score.

BeforeAll {
    $script:srcRoot = (Resolve-Path "$PSScriptRoot/../../src/M365-Assess").ProviderPath
    . "$script:srcRoot/Orchestrator/Get-NotEvaluatedResult.ps1"
    . "$script:srcRoot/Common/Import-ControlRegistry.ps1"
    $script:registry = Import-ControlRegistry -ControlsPath "$script:srcRoot/controls"
    $script:registryIds = @($script:registry.Keys | Where-Object { $_ -ne '__cisReverseLookup' })
    $script:stryker = Join-Path $script:srcRoot 'Security/Get-StrykerIncidentReadiness.ps1'
}

Describe 'Get-CollectorCheckId' {
    It 'lists the registry checks a collector emits' {
        $ids = @(Get-CollectorCheckId -ScriptPath $script:stryker -RegistryCheckId $script:registryIds)
        $ids | Should -Contain 'ENTRA-STALEADMIN-001'
        $ids | Should -Contain 'ENTRA-BREAKGLASS-001'
        $ids | Should -Contain 'INTUNE-WIPEAUDIT-001'
        $ids.Count | Should -Be 9
    }

    It 'follows sibling check files the collector dot-sources' {
        $ids = @(Get-CollectorCheckId -ScriptPath (Join-Path $script:srcRoot 'Entra/Get-EntraSecurityConfig.ps1') -RegistryCheckId $script:registryIds)
        $ids | Should -Contain 'ENTRA-ADMIN-004'   # Entra/EntraAdminRoleChecks.ps1
    }

    It 'ignores CheckIds that only appear in comments' {
        # EntraAdminRoleChecks.ps1 mentions ENTRA-BREAKGLASS-001 in a comment;
        # the check belongs to the Critical Exposure collector.
        $ids = @(Get-CollectorCheckId -ScriptPath (Join-Path $script:srcRoot 'Entra/Get-EntraSecurityConfig.ps1') -RegistryCheckId $script:registryIds)
        $ids | Should -Not -Contain 'ENTRA-BREAKGLASS-001'
    }

    It 'returns nothing for a collector with no registry checks' {
        @(Get-CollectorCheckId -ScriptPath (Join-Path $script:srcRoot 'Entra/Get-UserSummary.ps1') -RegistryCheckId $script:registryIds).Count | Should -Be 0
    }

    It 'returns only ids the registry defines' {
        @(Get-CollectorCheckId -ScriptPath $script:stryker -RegistryCheckId @('ENTRA-STALEADMIN-001')) | Should -Be @('ENTRA-STALEADMIN-001')
    }
}

Describe 'Test-CollectorOwnWarning' {
    BeforeAll {
        $script:ownDir = Join-Path $TestDrive 'src'
        $null = New-Item -ItemType Directory -Path $script:ownDir -Force
        Set-Content -Path (Join-Path $script:ownDir 'collector.ps1') -Value 'Write-Warning "own problem"'
        Set-Content -Path (Join-Path $TestDrive 'module.ps1') -Value 'function Invoke-Vendor { Write-Warning "vendor notice" }; Invoke-Vendor'
        $script:ownWarning = @(& (Join-Path $script:ownDir 'collector.ps1') 3>&1)[0]
        $script:vendorWarning = @(& (Join-Path $TestDrive 'module.ps1') 3>&1)[0]
    }

    It 'accepts a warning written by code under the source root' {
        Test-CollectorOwnWarning -Warning $script:ownWarning -SourceRoot $script:ownDir | Should -BeTrue
    }

    It 'rejects a warning written by code outside it, whatever it says' {
        Test-CollectorOwnWarning -Warning $script:vendorWarning -SourceRoot $script:ownDir | Should -BeFalse
    }

    It 'rejects anything that is not a warning' {
        Test-CollectorOwnWarning -Warning 'Could not read' -SourceRoot $script:ownDir | Should -BeFalse
    }
}

Describe 'Get-NotEvaluatedResult' {
    It 'adds one Unknown row for each check with no row' {
        $rows = @([PSCustomObject]@{ CheckId = 'ENTRA-STALEADMIN-001.1'; Status = 'Pass' })
        $added = @(Get-NotEvaluatedResult -ScriptPath $script:stryker -Rows $rows -Reason "Could not read roles: Forbidden`nstack" -Registry $script:registry)
        $added.Count | Should -Be 8
        $added.CheckId | Should -Not -Contain 'ENTRA-STALEADMIN-001.1'
        foreach ($row in $added) {
            $row.Status | Should -Be 'Unknown'
            $row.CheckId | Should -Match '\.1$'
            $row.CurrentValue | Should -Be 'Not evaluated: collection error'
            $row.Limitations | Should -Match 'Could not read roles: Forbidden$'
            $row.Remediation | Should -Match 'No conclusion can be drawn'
        }
    }

    It 'names each row after its registry entry' {
        $added = @(Get-NotEvaluatedResult -ScriptPath $script:stryker -Rows @() -Reason 'x' -Registry $script:registry)
        $row = $added | Where-Object { $_.CheckId -eq 'ENTRA-STALEADMIN-001.1' }
        $row.Setting | Should -Be $script:registry['ENTRA-STALEADMIN-001'].name
    }

    It 'adds nothing when every check reported' {
        $rows = @(Get-CollectorCheckId -ScriptPath $script:stryker -RegistryCheckId $script:registryIds |
            ForEach-Object { [PSCustomObject]@{ CheckId = "$_.1"; Status = 'Fail' } })
        @(Get-NotEvaluatedResult -ScriptPath $script:stryker -Rows $rows -Reason 'x' -Registry $script:registry).Count | Should -Be 0
    }

    It 'backfills only the checks the collector run owns when CheckId is given' {
        $compromise = Join-Path $script:srcRoot 'Compromise/Get-CompromiseIndicators.ps1'
        $rows = @([PSCustomObject]@{ CheckId = 'IOC-RISKYSP-001.1'; Status = 'Unknown' })
        $added = @(Get-NotEvaluatedResult -ScriptPath $compromise -Rows $rows -Reason 'x' -Registry $script:registry -CheckId @('IOC-RISKYUSER-001', 'IOC-RISKYSP-001', 'IOC-RISKEVENT-001'))
        @($added.CheckId | Sort-Object) | Should -Be @('IOC-RISKEVENT-001.1', 'IOC-RISKYUSER-001.1')
    }

    It 'adds nothing without a registry' {
        @(Get-NotEvaluatedResult -ScriptPath $script:stryker -Rows @() -Reason 'x' -Registry @{}).Count | Should -Be 0
    }
}
