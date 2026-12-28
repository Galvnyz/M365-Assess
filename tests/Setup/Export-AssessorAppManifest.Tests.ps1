BeforeAll {
    $script:scriptPath = "$PSScriptRoot/../../scripts/Export-AssessorAppManifest.ps1"
    function global:Get-MgContext { }
    function global:Get-MgServicePrincipal { param($Filter, $Property) }
    . "$PSScriptRoot/../../src/M365-Assess/Setup/PermissionDefinitions.ps1"
    $script:graphRoleNames = @($script:RequiredGraphPermissions | ForEach-Object { $_.Name } | Sort-Object -Unique)
}

AfterAll {
    Remove-Item -Path 'Function:\Get-MgContext', 'Function:\Get-MgServicePrincipal' -ErrorAction SilentlyContinue
}

Describe 'Export-AssessorAppManifest.ps1' {
    BeforeEach {
        Mock Get-MgContext { [PSCustomObject]@{ Account = 'reader@contoso.onmicrosoft.com' } }
        Mock Get-MgServicePrincipal {
            $appId = ([regex]::Match($Filter, "'([^']+)'")).Groups[1].Value
            $roles = switch ($appId) {
                '00000003-0000-0000-c000-000000000000' {
                    foreach ($permission in $script:RequiredGraphPermissions) {
                        @{ Value = $permission.Name; Id = "graph-$($permission.Name)" }
                    }
                    @{ Value = 'Mail.Read'; Id = 'extra' }
                }
                '00000002-0000-0ff1-ce00-000000000000' {
                    @{ Value = 'Exchange.ManageAsApp'; Id = 'dc50a0fb-09a3-484d-be87-e023b12c6440' }
                    @{ Value = 'Organization.Read.All'; Id = 'extra' }
                    @{ Value = 'MailboxSettings.Read'; Id = 'extra' }
                }
                '00000007-0000-0ff1-ce00-000000000000' {
                    @{ Value = 'Exchange.ManageAsApp'; Id = '455e5cd2-84e8-4751-8344-5672145dfa17' }
                }
            }
            [PSCustomObject]@{
                AppId    = $appId
                AppRoles = @($roles | ForEach-Object {
                    [PSCustomObject]@{ Value = $_.Value; Id = $_.Id; AllowedMemberTypes = @('Application'); IsEnabled = $true }
                })
            }
        }
    }

    It 'uses the complete Graph list and the distinct Exchange and Security & Compliance grants' {
        $out = Join-Path -Path $TestDrive -ChildPath 'rra.json'
        & $script:scriptPath -OutputPath $out -M365Environment gcchigh
        $rra = Get-Content -Path $out -Raw | ConvertFrom-Json
        @($rra).Count | Should -Be 3
        $graph = $rra | Where-Object { $_.resourceAppId -eq '00000003-0000-0000-c000-000000000000' }
        @($graph.resourceAccess.id) | Should -Be @($script:graphRoleNames | ForEach-Object { "graph-$_" })
        $graph.resourceAccess.id | Should -Not -Contain 'graph-MailboxSettings.Read'
        $exo = $rra | Where-Object { $_.resourceAppId -eq '00000002-0000-0ff1-ce00-000000000000' }
        $exo.resourceAccess | Should -HaveCount 1
        $exo.resourceAccess[0].id | Should -Be 'dc50a0fb-09a3-484d-be87-e023b12c6440'
        $ipps = $rra | Where-Object { $_.resourceAppId -eq '00000007-0000-0ff1-ce00-000000000000' }
        $ipps.resourceAccess | Should -HaveCount 1
        $ipps.resourceAccess[0].id | Should -Be '455e5cd2-84e8-4751-8344-5672145dfa17'
        @($rra.resourceAccess.type | Sort-Object -Unique) | Should -Be @('Role')
    }

    # Office 365 Exchange Online covers both connections outside GCC High and DoD (#1452).
    It 'leaves out the protection resource for <_>' -ForEach 'commercial', 'gcc' {
        $out = Join-Path -Path $TestDrive -ChildPath "rra-$_.json"
        & $script:scriptPath -OutputPath $out -M365Environment $_
        $rra = Get-Content -Path $out -Raw | ConvertFrom-Json
        @($rra.resourceAppId) | Should -Be @('00000003-0000-0000-c000-000000000000', '00000002-0000-0ff1-ce00-000000000000')
    }

    It 'rejects a <reason> Exchange.ManageAsApp role on the protection resource' -ForEach @(
        @{ reason = 'disabled'; enabled = $false; member = 'Application'; mockRoleId = '455e5cd2-84e8-4751-8344-5672145dfa17' }
        @{ reason = 'user-only'; enabled = $true; member = 'User'; mockRoleId = '455e5cd2-84e8-4751-8344-5672145dfa17' }
        @{ reason = 'mismatched'; enabled = $true; member = 'Application'; mockRoleId = 'dc50a0fb-09a3-484d-be87-e023b12c6440' }
    ) {
        Mock Get-MgServicePrincipal -ParameterFilter { $Filter -like '*00000007-0000-*' } -MockWith {
            [PSCustomObject]@{
                AppId = '00000007-0000-0ff1-ce00-000000000000'
                AppRoles = @([PSCustomObject]@{
                    Value = 'Exchange.ManageAsApp'; Id = $mockRoleId; AllowedMemberTypes = @($member); IsEnabled = $enabled
                })
            }
        }
        $out = Join-Path -Path $TestDrive -ChildPath 'previous.json'
        Set-Content -Path $out -Value 'previous'
        { & $script:scriptPath -OutputPath $out -M365Environment dod } | Should -Throw -ExpectedMessage '*enabled application role*Exchange.ManageAsApp*455e5cd2-84e8-4751-8344-5672145dfa17*'
        Get-Content -Path $out | Should -Be 'previous'
    }

    It 'names a missing Exchange Online Protection service principal' {
        Mock Get-MgServicePrincipal -ParameterFilter { $Filter -like '*00000007-0000-*' } -MockWith { $null }
        $out = Join-Path -Path $TestDrive -ChildPath 'noProtection.json'
        { & $script:scriptPath -OutputPath $out -M365Environment dod } | Should -Throw -ExpectedMessage '*00000007-0000-0ff1-ce00-000000000000*service principal not found*'
        Test-Path -Path $out | Should -BeFalse
    }

    It 'fails instead of writing a partial list when a permission is missing' {
        Mock Get-MgServicePrincipal { [PSCustomObject]@{ AppId = 'x'; AppRoles = @() } }
        $out = Join-Path -Path $TestDrive -ChildPath 'partial.json'
        { & $script:scriptPath -OutputPath $out } | Should -Throw -ExpectedMessage '*Could not resolve*'
        Test-Path -Path $out | Should -BeFalse
    }

    It 'requires a Graph connection' {
        Mock Get-MgContext { $null }
        { & $script:scriptPath -OutputPath (Join-Path -Path $TestDrive -ChildPath 'none.json') } | Should -Throw -ExpectedMessage '*Connect to Microsoft Graph*'
    }
}
