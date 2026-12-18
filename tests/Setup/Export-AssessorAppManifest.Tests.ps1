BeforeAll {
    $script:scriptPath = "$PSScriptRoot/../../scripts/Export-AssessorAppManifest.ps1"
    function global:Get-MgContext { }
    function global:Get-MgServicePrincipal { param($Filter) }
    . "$PSScriptRoot/../../src/M365-Assess/Setup/PermissionDefinitions.ps1"
    $script:graphRoleNames = @($script:RequiredGraphPermissions | ForEach-Object { $_.Name } | Sort-Object -Unique)
}

AfterAll {
    Remove-Item -Path 'Function:\Get-MgContext', 'Function:\Get-MgServicePrincipal' -ErrorAction SilentlyContinue
}

Describe 'Export-AssessorAppManifest.ps1' {
    BeforeEach {
        Mock Get-MgContext { [PSCustomObject]@{ Account = 'reader@contoso.onmicrosoft.com' } }
        # Built as text so the mock carries the role names itself (a mock body does not
        # see this file's script-scope variables when the script under test calls it).
        $graphList = "'" + ($script:graphRoleNames -join "','") + "'"
        $mockBody = @"
            `$appId = ([regex]::Match(`$Filter, "'([^']+)'")).Groups[1].Value
            `$names = switch (`$appId) {
                '00000003-0000-0000-c000-000000000000' { @($graphList) }
                '00000002-0000-0ff1-ce00-000000000000' { @('Exchange.ManageAsApp', 'Organization.Read.All', 'MailboxSettings.Read', 'full_access_as_app') }
                '73c2949e-da2d-457a-9607-fcc665198967' { @('Purview.ApplicationAccess') }
            }
            `$i = 0
            [PSCustomObject]@{
                AppId    = `$appId
                AppRoles = @(`$names | ForEach-Object {
                    `$i++
                    [PSCustomObject]@{ Value = `$_; Id = ('{0}-{1:d4}' -f `$appId.Substring(0, 8), `$i); AllowedMemberTypes = @('Application') }
                })
            }
"@
        Mock Get-MgServicePrincipal -MockWith ([scriptblock]::Create($mockBody))
    }

    It 'lists every Graph permission plus the Exchange and Purview roles, and nothing else' {
        $out = Join-Path -Path $TestDrive -ChildPath 'rra.json'
        & $script:scriptPath -OutputPath $out
        $rra = Get-Content -Path $out -Raw | ConvertFrom-Json
        @($rra).Count | Should -Be 3
        $graph = $rra | Where-Object { $_.resourceAppId -eq '00000003-0000-0000-c000-000000000000' }
        @($graph.resourceAccess).Count | Should -Be $script:graphRoleNames.Count
        $exo = $rra | Where-Object { $_.resourceAppId -eq '00000002-0000-0ff1-ce00-000000000000' }
        @($exo.resourceAccess).Count | Should -Be 3
        @($rra.resourceAccess.type | Sort-Object -Unique) | Should -Be @('Role')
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
