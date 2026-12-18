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

# Issue #1246: an unprovisioned workload is a licensing result, not a collection failure.
Describe 'Test-NotProvisionedMessage' {
    It 'recognises the Intune and SharePoint not-provisioned answers' {
        Test-NotProvisionedMessage -Message '[BadRequest] : Request not applicable to target tenant' | Should -BeTrue
        Test-NotProvisionedMessage -Message 'Could not read SharePoint settings: Tenant does not have a SPO license.' | Should -BeTrue
    }

    It 'does not match other errors' {
        Test-NotProvisionedMessage -Message 'Response status code does not indicate success: Forbidden (403)' | Should -BeFalse
        Test-NotProvisionedMessage -Message '' | Should -BeFalse
    }
}

Describe 'Get-UnlicensedWorkload' {
    BeforeAll {
        function New-Licenses([string[]]$Plan) {
            $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($p in $Plan) { [void]$set.Add($p) }
            @{ ActiveServicePlans = $set }
        }
        $script:entraOnly = New-Licenses @('AAD_PREMIUM', 'AAD_PREMIUM_P2')
    }

    It 'names the workload when no active plan belongs to it' {
        Get-UnlicensedWorkload -Collector @{ LicensedBy = 'Intune' } -TenantLicenses $script:entraOnly | Should -Be 'Intune'
        Get-UnlicensedWorkload -Collector @{ LicensedBy = 'SharePoint' } -TenantLicenses $script:entraOnly | Should -Be 'SharePoint'
        Get-UnlicensedWorkload -Collector @{ LicensedBy = 'Teams' } -TenantLicenses $script:entraOnly | Should -Be 'Teams'
    }

    It 'counts government plan variants by prefix' {
        $gov = New-Licenses @('SHAREPOINTENTERPRISE_GOV', 'INTUNE_A', 'TEAMS_AR_GCCHIGH')
        Get-UnlicensedWorkload -Collector @{ LicensedBy = 'SharePoint' } -TenantLicenses $gov | Should -BeNullOrEmpty
        Get-UnlicensedWorkload -Collector @{ LicensedBy = 'Intune' } -TenantLicenses $gov | Should -BeNullOrEmpty
        Get-UnlicensedWorkload -Collector @{ LicensedBy = 'Teams' } -TenantLicenses $gov | Should -BeNullOrEmpty
    }

    It 'lets the collector run when the plans are unknown or it declares no workload' {
        Get-UnlicensedWorkload -Collector @{ LicensedBy = 'Intune' } -TenantLicenses $null | Should -BeNullOrEmpty
        Get-UnlicensedWorkload -Collector @{ LicensedBy = 'Intune' } -TenantLicenses (New-Licenses @()) | Should -BeNullOrEmpty
        Get-UnlicensedWorkload -Collector @{ Name = 'x' } -TenantLicenses $script:entraOnly | Should -BeNullOrEmpty
    }
}

Describe 'Not-provisioned results' {
    It 'backfills NotLicensed rows when the reason is an unprovisioned workload' {
        $rows = @(Get-NotEvaluatedResult -ScriptPath $script:stryker -Rows @() -Reason 'Request not applicable to target tenant' -Registry $script:registry)
        $rows.Count | Should -BeGreaterThan 0
        @($rows | Where-Object Status -ne 'NotLicensed').Count | Should -Be 0
        $rows[0].CurrentValue | Should -Be 'Not licensed'
    }

    It 'keeps Unknown for other collection errors' {
        $rows = @(Get-NotEvaluatedResult -ScriptPath $script:stryker -Rows @() -Reason 'HTTP 500' -Registry $script:registry)
        @($rows | Where-Object Status -ne 'Unknown').Count | Should -Be 0
    }

    It 'turns Unknown rows caused by an unprovisioned workload into NotLicensed' {
        $rows = @(
            [PSCustomObject]@{ Status = 'Unknown'; CurrentValue = ''; Remediation = 'x'; Limitations = 'Evidence gap: device configurations could not be read ([BadRequest] : Request not applicable to target tenant)' }
            [PSCustomObject]@{ Status = 'Unknown'; CurrentValue = ''; Remediation = 'x'; Limitations = 'Evidence gap: HTTP 403 Forbidden' }
            [PSCustomObject]@{ Status = 'Pass'; CurrentValue = 'ok'; Remediation = 'x'; Limitations = '' }
        )
        $out = @(ConvertTo-NotLicensedResult -Rows $rows)
        $out.Status | Should -Be @('NotLicensed', 'Unknown', 'Pass')
        $out[0].CurrentValue | Should -Be 'Not licensed'
    }
}
