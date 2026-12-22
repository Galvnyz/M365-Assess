BeforeAll {
    function Invoke-MgGraphRequest { param($Method, $Uri, $ErrorAction) }
    $collector = "$PSScriptRoot/../../src/M365-Assess/Entra/Get-EntraAdminRoleSeparationConfig.ps1"
}
Describe 'Authoritative admin-role separation evidence' {
    BeforeEach {
        $script:fixtureRoleRows = @(@{roleDefinitionId='62e90394-69f5-4237-9190-012177145e10';principal=@{id='user-001';'@odata.type'='#microsoft.graph.user'}})
        $script:plans = @()
        Mock Invoke-MgGraphRequest {
            if ($Uri -match 'roleAssignments') { return @{value=$script:fixtureRoleRows} }
            if ($Uri -match 'licenseDetails') { return @{value=@(@{servicePlans=$script:plans})} }
            if ($Uri -match 'transitiveMembers') { return @{value=@(@{id='user-001';'@odata.type'='#microsoft.graph.user'})} }
            throw "Unexpected request: $Uri"
        }
    }
    It 'passes only after verifying the user has no mailbox plans' {
        (. $collector).Status | Should -Be 'Pass'
        Should -Invoke Invoke-MgGraphRequest -Times 1 -Exactly -ParameterFilter { $Uri -match 'roleAssignments' -and $Uri -notmatch 'filter=' }
    }
    It 'detects every Exchange mailbox plan (<_>)' -ForEach @(
        '9aaf7827-d63c-4b61-89c3-182f06f82e5c'  # Plan 1, as in Microsoft 365 Business Premium
        'efb87545-963c-4e0d-99df-69c6916d9eb0'  # Plan 2
        '4a82b400-a79f-41a4-b4e2-e94f5787b113'  # Kiosk
        '8c3069c0-ccdb-44be-ab77-986203a67df2'  # Plan 2, government
    ) {
        $script:plans = @(@{servicePlanId=$_})
        (. $collector).Status | Should -Be 'Fail'
    }
    It 'does not count a mailbox plan that is switched off, or Exchange Foundation' {
        $script:plans = @(
            @{servicePlanId='efb87545-963c-4e0d-99df-69c6916d9eb0';provisioningStatus='Disabled'}
            @{servicePlanId='113feb6c-3fe4-4440-bddc-54d774bf0318';provisioningStatus='Success'}
        )
        (. $collector).Status | Should -Be 'Pass'
    }
    It 'checks Exchange Administrators' {
        $script:fixtureRoleRows[0].roleDefinitionId = '29232cdf-9323-42fd-ade2-1d097af3e4de'
        $script:plans = @(@{servicePlanId='efb87545-963c-4e0d-99df-69c6916d9eb0'})
        (. $collector).Status | Should -Be 'Fail'
    }
    It 'does not query service principals as users' {
        $script:fixtureRoleRows += @{roleDefinitionId='62e90394-69f5-4237-9190-012177145e10';principal=@{id='app-001';'@odata.type'='#microsoft.graph.servicePrincipal'}}
        (. $collector).Status | Should -Be 'Pass'
        Should -Invoke Invoke-MgGraphRequest -Times 0 -ParameterFilter { $Uri -match '/users/app-001/' }
    }
    It 'includes group members and deduplicates users assigned through multiple paths' {
        $script:fixtureRoleRows += @{roleDefinitionId='62e90394-69f5-4237-9190-012177145e10';principal=@{id='group-001';'@odata.type'='#microsoft.graph.group'}}
        (. $collector).Status | Should -Be 'Pass'
        Should -Invoke Invoke-MgGraphRequest -Times 1 -Exactly -ParameterFilter { $Uri -match 'transitiveMembers' }
        Should -Invoke Invoke-MgGraphRequest -Times 1 -Exactly -ParameterFilter { $Uri -match 'licenseDetails' }
    }
    It 'requires review when no privileged users are found' {
        $script:fixtureRoleRows=@()
        (. $collector).Status | Should -Be 'Review'
    }
    It 'does not turn unavailable principals into a pass' {
        $script:fixtureRoleRows[0].principal = $null
        (. $collector -WarningAction SilentlyContinue).Status | Should -Be 'Unknown'
    }
    It 'does not turn a failed role enumeration into a pass' -ForEach @('403 Forbidden','404 Not Found') {
        $script:failure=$_
        Mock Invoke-MgGraphRequest { throw $script:failure }
        (. $collector -WarningAction SilentlyContinue).Status | Should -Be 'Unknown'
    }
    It 'does not skip a confirmed user whose license request fails' {
        Mock Invoke-MgGraphRequest { throw '404 Not Found' } -ParameterFilter { $Uri -match 'licenseDetails' }
        (. $collector -WarningAction SilentlyContinue).Status | Should -Be 'Unknown'
    }
    Context 'a partner group from another tenant holds a role (#1290)' {
        BeforeEach {
            $script:partnerRow = @{roleDefinitionId='62e90394-69f5-4237-9190-012177145e10';principal=@{id='partner-001';'@odata.type'='#microsoft.graph.group'}}
            Mock Invoke-MgGraphRequest {
                $exception = [System.Exception]::new('Response status code does not indicate success: NotFound (Not Found).')
                $exception | Add-Member -NotePropertyName ResponseStatusCode -NotePropertyValue 404
                throw $exception
            } -ParameterFilter { $Uri -match 'groups/partner-001/transitiveMembers' }
        }
        It 'evaluates the accounts it can read, names the gap and logs no warning' {
            $script:fixtureRoleRows = @($script:partnerRow) + $script:fixtureRoleRows
            $output = @(. $collector 3>&1)
            @($output | Where-Object { $_ -is [System.Management.Automation.WarningRecord] }) | Should -BeNullOrEmpty
            $output.Status | Should -Be 'Pass'
            $output.CurrentValue | Should -Match 'Admin accounts checked: 1 .*not checked: 1 partner group that holds a privileged role'
        }
        It 'still fails an account in this tenant that has a mailbox plan' {
            $script:fixtureRoleRows += $script:partnerRow
            $script:plans = @(@{servicePlanId='efb87545-963c-4e0d-99df-69c6916d9eb0'})
            (. $collector).Status | Should -Be 'Fail'
        }
        It 'does not pass when only the partner group holds a role' {
            $script:fixtureRoleRows = @($script:partnerRow)
            $row = . $collector
            $row.Status | Should -Be 'Review'
            $row.CurrentValue | Should -Match 'partner group'
        }
    }
    It 'does not pass when group membership cannot be read' {
        $script:fixtureRoleRows[0].principal = @{id='group-001';'@odata.type'='#microsoft.graph.group'}
        Mock Invoke-MgGraphRequest { throw '403 Forbidden' } -ParameterFilter { $Uri -match 'transitiveMembers' }
        (. $collector -WarningAction SilentlyContinue).Status | Should -Be 'Unknown'
    }
}
