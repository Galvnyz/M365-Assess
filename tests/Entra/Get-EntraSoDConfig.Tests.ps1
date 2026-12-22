Describe 'Get-EntraSoDConfig - Separated Roles' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }

        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            # Two distinct Global Admins
            if ($Uri -match 'roleDefinitionId eq .62e90394') {
                return @{ value = @(
                    @{ principalId = 'user-aa' }
                    @{ principalId = 'user-bb' }
                ) }
            }
            # One Priv Role Admin (different user)
            if ($Uri -match 'roleDefinitionId eq .e8611ab8') {
                return @{ value = @(
                    @{ principalId = 'user-cc' }
                ) }
            }
            return @{ value = @() }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-EntraSoDConfig.ps1"
    }

    It 'Returns a non-empty settings list' {
        $settings.Count | Should -BeGreaterThan 0
    }

    It 'All settings have required properties' {
        foreach ($s in $settings) {
            $s.PSObject.Properties.Name | Should -Contain 'Category'
            $s.PSObject.Properties.Name | Should -Contain 'Setting'
            $s.PSObject.Properties.Name | Should -Contain 'Status'
            $s.PSObject.Properties.Name | Should -Contain 'CheckId'
        }
    }

    It 'Status is Pass when roles are separated' {
        $check = $settings | Where-Object { $_.CheckId -like 'ENTRA-SOD-001*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'CheckId follows naming convention' {
        $check = $settings | Where-Object { $_.CheckId -like 'ENTRA-SOD-001*' }
        $check.CheckId | Should -Match '^ENTRA-SOD-001\.\d+$'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-EntraSoDConfig - Overlapping Roles' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }

        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            # Same single user holds both roles
            if ($Uri -match 'roleDefinitionId eq') {
                return @{ value = @(
                    @{ principalId = 'user-aa' }
                ) }
            }
            return @{ value = @() }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-EntraSoDConfig.ps1"
    }

    It 'Status is Fail when a single user holds both roles' {
        $check = $settings | Where-Object { $_.CheckId -like 'ENTRA-SOD-001*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-EntraSoDConfig - No Privileged Role Administrator (#1240)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }

        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -match 'roleDefinitionId eq .62e90394') {
                return @{ value = @(
                    @{ principalId = 'user-aa' }
                    @{ principalId = 'user-bb' }
                    @{ principalId = 'user-cc' }
                    @{ principalId = 'user-dd' }
                ) }
            }
            return @{ value = @() }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-EntraSoDConfig.ps1"
    }

    It 'passes with 4 Global Admins, 0 Privileged Role Admins and no overlap' {
        $check = $settings | Where-Object { $_.CheckId -like 'ENTRA-SOD-001*' }
        $check.CurrentValue | Should -Be 'Global Administrator: 4 people (user-aa, user-bb, user-cc, user-dd). Privileged Role Administrator: 0 people. Held by both: nobody'
        $check.Status | Should -Be 'Pass'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-EntraSoDConfig - Single Global Admin' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -match 'roleDefinitionId eq .62e90394') { return @{ value = @(@{ principalId = 'user-aa' }) } }
            return @{ value = @() }
        }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-EntraSoDConfig.ps1"
    }

    It 'still fails with fewer than 2 Global Admins' {
        ($settings | Where-Object { $_.CheckId -like 'ENTRA-SOD-001*' }).Status | Should -Be 'Fail'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-EntraSoDConfig - names every holder by type (#1312)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function New-Holder([string]$Id, [string]$Type, [string]$Name) { @{ principalId = $Id; principal = @{ id = $Id; '@odata.type' = "#microsoft.graph.$Type"; displayName = $Name } } }
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            switch -Regex ($Uri) {
                'roleDefinitionId eq .62e90394' { return @{ value = @(
                    (New-Holder 'u1' 'user' 'Admin One'), (New-Holder 'u2' 'user' 'Break Glass 1'), (New-Holder 'sp1' 'servicePrincipal' 'Backup App')
                    (New-Holder 'g1' 'group' 'Admins'), (New-Holder 'g2' 'group' 'AdminAgents @(fabrikam.com)')
                ) } }
                'roleDefinitionId eq .e8611ab8' { return @{ value = @(@($script:praHolders) | Where-Object { $_ }) } }
                'groups/g1/' { return @{ value = @(@{ id = 'u3'; displayName = 'Admin Three' }) } }
                'groups/g2/' { throw 'Response status code does not indicate success: NotFound (Not Found).' }
            }
            @{ value = @() }
        }
        function Get-SodRow([object[]]$PrivilegedRoleAdmin) {
            $script:praHolders = $PrivilegedRoleAdmin
            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-EntraSoDConfig.ps1" 3>$null
        }
    }
    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }

    It 'counts people through groups and names apps and partner groups apart' {
        $row = Get-SodRow
        $row.Status | Should -Be 'Pass'
        $row.CurrentValue | Should -Be ('Global Administrator: 3 people (Admin One, Admin Three, Break Glass 1), 1 of them emergency access; ' +
            '1 service principal(s) (Backup App); 1 partner group(s) (AdminAgents @(fabrikam.com)), whose members are in another tenant. ' +
            'Privileged Role Administrator: 0 people. Held by both: nobody')
        $row.Limitations | Should -BeLike 'ENTRA-ADMIN-001 leaves the 1 emergency access account*'
    }

    It 'fails and names a person who holds one role directly and the other through a group' {
        $row = Get-SodRow -PrivilegedRoleAdmin (New-Holder 'u3' 'user' 'Admin Three')
        $row.Status | Should -Be 'Fail'
        $row.CurrentValue | Should -BeLike '*Held by both: Admin Three'
    }
}
