BeforeAll {
    # PermissionDefinitions.ps1 uses $script: scope, so we dot-source in a wrapper
    # and capture the variables via a helper script block
    $script:defsPath = "$PSScriptRoot/../../src/M365-Assess/Setup/PermissionDefinitions.ps1"
    $script:defsContent = Get-Content $script:defsPath -Raw

    # Dot-source in the test scope to access $script: variables
    . $script:defsPath
}

Describe 'PermissionDefinitions.ps1' {
    Context 'structure validation' {
        It 'should define $script:RequiredGraphPermissions' {
            $script:defsContent | Should -Match '\$script:RequiredGraphPermissions'
        }

        It 'should define $script:RequiredExoRoleGroups' {
            $script:defsContent | Should -Match '\$script:RequiredExoRoleGroups'
        }

        It 'should define $script:RequiredComplianceRoles' {
            $script:defsContent | Should -Match '\$script:RequiredComplianceRoles'
        }
    }

    Context 'Graph permissions' {
        BeforeAll {
            # Parse out permission names from the file content
            $script:graphPerms = @([regex]::Matches($script:defsContent, "Name\s*=\s*'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
        }

        It 'should list User.Read.All permission' {
            $script:defsContent | Should -Match "User\.Read\.All"
        }

        It 'should list Policy.Read.All permission' {
            $script:defsContent | Should -Match "Policy\.Read\.All"
        }

        It 'should list Organization.Read.All permission' {
            $script:defsContent | Should -Match "Organization\.Read\.All"
        }

        It 'should list Directory.Read.All permission' {
            $script:defsContent | Should -Match "Directory\.Read\.All"
        }

        It 'should list AuditLog.Read.All permission' {
            $script:defsContent | Should -Match "AuditLog\.Read\.All"
        }

        It 'should list SecurityEvents.Read.All permission' {
            $script:defsContent | Should -Match "SecurityEvents\.Read\.All"
        }

        It 'should have a Sections key for each Graph permission entry' {
            $script:defsContent | Should -Match "Sections\s*="
        }

        It 'should have a Reason key for each Graph permission entry' {
            $script:defsContent | Should -Match "Reason\s*="
        }
    }

    Context 'EXO role groups' {
        It 'should list View-Only Organization Management role group' {
            $script:defsContent | Should -Match 'View-Only Organization Management'
        }

        It 'should list Compliance Management role group' {
            $script:defsContent | Should -Match 'Compliance Management'
        }

        It 'should include RoleGroup key for each EXO entry' {
            $script:defsContent | Should -Match "RoleGroup\s*="
        }
    }

    Context 'Compliance roles' {
        It 'should request only read-only directory roles' {
            $script:RequiredComplianceRoles.DisplayName | Sort-Object | Should -Be @('Global Reader', 'Security Reader')
        }

        It 'should not request any role listed as write-capable' {
            $script:WriteCapableDirectoryRoles.TemplateId | Should -Contain '17315797-102d-40b4-93e0-432062caca18'
            $script:RequiredComplianceRoles.TemplateId | Where-Object { $_ -in $script:WriteCapableDirectoryRoles.TemplateId } | Should -BeNullOrEmpty
        }

        It 'should list Security Reader role' {
            $script:defsContent | Should -Match 'Security Reader'
        }

        It 'should list Global Reader role' {
            $script:defsContent | Should -Match 'Global Reader'
        }

        It 'should include TemplateId for built-in roles' {
            $script:defsContent | Should -Match 'TemplateId'
        }
    }
}

Describe 'Intune enrollment permission registration (#1031)' {
    It 'Includes the read-only service configuration permission for Intune consent' {
        $permission = @($script:RequiredGraphPermissions | Where-Object Name -eq 'DeviceManagementServiceConfig.Read.All')
        $permission.Count | Should -Be 1
        $permission[0].Sections | Should -Be 'Intune'
    }

    It 'Keeps the standalone consent helper permission definitions synchronized' {
        $standalone = Get-Content "$PSScriptRoot/../../Setup/Add-M365AssessmentPermissions.txt" -Raw
        $expected = [regex]::Match($script:defsContent, '(?m)^.*Name = ''DeviceManagementServiceConfig.Read.All''.*$').Value.Trim()
        $expected | Should -Not -BeNullOrEmpty
        $standalone | Should -Match ([regex]::Escape($expected))
    }
}
