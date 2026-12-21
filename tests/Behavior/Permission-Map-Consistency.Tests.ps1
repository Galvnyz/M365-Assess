BeforeAll {
    . (Join-Path $PSScriptRoot '../../src/M365-Assess/Orchestrator/AssessmentMaps.ps1')
    $script:maps = Get-AssessmentMaps
}

Describe 'Permission map consistency (C5 #784)' {

    Context 'SectionScopeMap' {
        It 'should be defined as a hashtable' {
            $script:maps.SectionScopeMap | Should -BeOfType [hashtable]
        }

        It 'should have at least the well-known Graph-using sections' {
            # Email is intentionally absent -- it uses EXO, not Graph delegated scopes.
            foreach ($s in @('Tenant', 'Identity', 'Intune', 'Security', 'Collaboration')) {
                $script:maps.SectionScopeMap.ContainsKey($s) | Should -BeTrue -Because "section '$s' uses Graph and is referenced throughout the codebase"
            }
        }

        It 'should have populated scope arrays for sections that touch Graph' {
            # Sections marked as using Graph in SectionServiceMap should have at least one delegated scope
            foreach ($section in $script:maps.SectionScopeMap.Keys) {
                $services = @($script:maps.SectionServiceMap[$section])
                if ($services -contains 'Graph') {
                    $scopes = @($script:maps.SectionScopeMap[$section])
                    # Section that touches Graph but has zero scopes is a documentation drift; allow only sections explicitly excluded
                    if ($scopes.Count -eq 0 -and $section -notin @('PowerBI', 'ActiveDirectory')) {
                        # PowerBI and ActiveDirectory are exceptions -- PowerBI runs in a child process, AD is local-only
                        throw "Section '$section' is mapped to Graph in SectionServiceMap but has zero entries in SectionScopeMap"
                    }
                }
            }
        }
    }

    Context 'every section in CollectorMap appears in SectionServiceMap' {
        It 'should be mapped to its services' {
            foreach ($section in $script:maps.CollectorMap.Keys) {
                $script:maps.SectionServiceMap.ContainsKey($section) | Should -BeTrue -Because "section '$section' has collectors but no service map entry"
            }
        }
    }

    Context 'Graph-using sections have a SectionScopeMap entry' {
        It 'should have a (possibly empty) scope array for every Graph-using collector section' {
            foreach ($section in $script:maps.CollectorMap.Keys) {
                $services = @($script:maps.SectionServiceMap[$section])
                if ($services -contains 'Graph') {
                    $script:maps.SectionScopeMap.ContainsKey($section) | Should -BeTrue -Because "section '$section' uses Graph but has no scope map entry"
                }
            }
        }
    }
}

Describe 'Intune enrollment delegated scopes (#1031)' {
    It 'Requests read-only service configuration access alongside existing Intune scopes' {
        foreach ($scope in @('DeviceManagementServiceConfig.Read.All', 'DeviceManagementConfiguration.Read.All', 'DeviceManagementManagedDevices.Read.All')) {
            $script:maps.SectionScopeMap.Intune | Should -Contain $scope
        }
    }
}

Describe 'Copilot policy settings delegated scope' {
    It 'Requests CopilotPolicySettings.Read for the Identity section, which the Copilot policy checks read' {
        $script:maps.SectionScopeMap.Identity | Should -Contain 'CopilotPolicySettings.Read'
    }

    It 'Grant-M365AssessConsent grants every app-only scope the assessment checks for' {
        # The startup scope check warned about Agreement.Read.All on a freshly configured
        # app because the setup list had drifted from SectionScopeMap (Dec 2026).
        . "$PSScriptRoot/../../src/M365-Assess/Setup/PermissionDefinitions.ps1"
        $granted = @($script:RequiredGraphPermissions | ForEach-Object { $_.Name })
        # Delegated-only scopes: they have no application permission to grant.
        $delegatedOnly = @('CopilotPolicySettings.Read')
        $checked = @($script:maps.SectionScopeMap.Values | ForEach-Object { $_ }) | Sort-Object -Unique
        $missing = @($checked | Where-Object { $_ -notin $granted -and $_ -notin $delegatedOnly })
        $missing | Should -BeNullOrEmpty -Because 'Grant-M365AssessConsent must add every scope the assessment requires'
    }
}


Describe 'Application permission coverage by section' {
    BeforeAll { . "$PSScriptRoot/../../src/M365-Assess/Setup/PermissionDefinitions.ps1" }
    It 'keeps each Graph section in sync, excluding the delegated-only Copilot policy' {
        foreach ($section in $script:maps.SectionServiceMap.Keys) {
            $expected = @($script:maps.SectionScopeMap[$section] | Where-Object { $_ -and $_ -ne 'CopilotPolicySettings.Read' } | Sort-Object -Unique)
            $actual = @($script:RequiredGraphPermissions | Where-Object { $section -in ($_.Sections -split ', *') } | ForEach-Object { $_.Name } | Sort-Object)
            ($actual -join ',') | Should -Be ($expected -join ',') -Because "the $section section uses those Graph permissions"
        }
    }
    It 'keeps both PowerShell resources aligned with the selected services' {
        foreach ($grant in $script:RequiredServicePermissions) {
            $sections = @($script:maps.SectionServiceMap.Keys | Where-Object { $grant.Service -in $script:maps.SectionServiceMap[$_] } | Sort-Object)
            ($grant.Sections -split ', *' | Sort-Object) | Should -Be $sections
        }
    }
}
