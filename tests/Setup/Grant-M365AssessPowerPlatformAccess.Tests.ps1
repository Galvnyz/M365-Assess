BeforeAll {
    # Stub the Power Apps admin cmdlets so they exist for Mock; nothing reaches a tenant.
    function global:Add-PowerAppsAccount { param($Endpoint) }
    function global:Get-PowerAppManagementApp { param($ApplicationId) }
    function global:New-PowerAppManagementApp { param($ApplicationId) }

    . "$PSScriptRoot/../../src/M365-Assess/Setup/Grant-M365AssessPowerPlatformAccess.ps1"

    $script:appId = '11111111-2222-3333-4444-555555555555'
}

AfterAll {
    @('Add-PowerAppsAccount', 'Get-PowerAppManagementApp', 'New-PowerAppManagementApp') |
        ForEach-Object { Remove-Item -Path "Function:\$_" -ErrorAction SilentlyContinue }
}

Describe 'Grant-M365AssessPowerPlatformAccess' {
    BeforeAll {
        Mock Write-Host { }
        Mock Import-Module { }
        Mock Install-Module { }
        Mock Get-Module { [PSCustomObject]@{ Name = 'Microsoft.PowerApps.Administration.PowerShell' } }
        Mock Add-PowerAppsAccount { }
        Mock New-PowerAppManagementApp { [PSCustomObject]@{ Code = 200 } }
    }

    Context 'when the app is not registered yet' {
        BeforeAll {
            # Not registered until New-PowerAppManagementApp runs, then found by the verify lookup.
            Mock New-PowerAppManagementApp { $script:registered = $true; [PSCustomObject]@{ Code = 200 } }
            Mock Get-PowerAppManagementApp {
                if ($script:registered) { [PSCustomObject]@{ applicationId = '11111111-2222-3333-4444-555555555555' } }
            }
        }

        It 'registers the app and reports it' {
            $script:registered = $false
            $result = Grant-M365AssessPowerPlatformAccess -ClientId $script:appId -Force
            $result.Status | Should -Be 'Registered'
            $result.Detail | Should -Be 'Registered and verified'
            Should -Invoke New-PowerAppManagementApp -Times 1 -Exactly -ParameterFilter { $ApplicationId -eq '11111111-2222-3333-4444-555555555555' }
        }

        It 'signs in to the cloud that matches the environment' {
            $script:registered = $false
            $null = Grant-M365AssessPowerPlatformAccess -ClientId $script:appId -M365Environment gcchigh -Force
            Should -Invoke Add-PowerAppsAccount -Times 1 -Exactly -ParameterFilter { $Endpoint -eq 'usgovhigh' }
        }
    }

    Context 'when the app is already registered' {
        BeforeAll {
            Mock Get-PowerAppManagementApp { [PSCustomObject]@{ applicationId = '11111111-2222-3333-4444-555555555555' } }
        }

        It 'changes nothing' {
            $result = Grant-M365AssessPowerPlatformAccess -ClientId $script:appId -Force
            $result.Status | Should -Be 'AlreadyRegistered'
            Should -Invoke New-PowerAppManagementApp -Times 0 -Exactly
        }
    }

    Context 'when the Power Apps admin module is missing' {
        BeforeAll {
            Mock Get-Module { $null }
            Mock Get-PowerAppManagementApp { $null }
        }

        It 'stops with the install command' {
            { Grant-M365AssessPowerPlatformAccess -ClientId $script:appId -Force } | Should -Throw -ExpectedMessage '*Install-Module -Name Microsoft.PowerApps.Administration.PowerShell*'
            Should -Invoke New-PowerAppManagementApp -Times 0 -Exactly
        }

        It 'installs it with -InstallModule' {
            $null = Grant-M365AssessPowerPlatformAccess -ClientId $script:appId -InstallModule -Force
            Should -Invoke Install-Module -Times 1 -Exactly
        }
    }

    Context 'with -WhatIf' {
        BeforeAll {
            Mock Get-PowerAppManagementApp { $null }
        }

        It 'signs in to nothing and registers nothing' {
            $result = Grant-M365AssessPowerPlatformAccess -ClientId $script:appId -WhatIf
            $result.Status | Should -Be 'NotConfirmed'
            Should -Invoke Add-PowerAppsAccount -Times 0 -Exactly
            Should -Invoke New-PowerAppManagementApp -Times 0 -Exactly
        }
    }

    Context 'when registration is refused' {
        BeforeAll {
            Mock Get-PowerAppManagementApp { $null }
            Mock New-PowerAppManagementApp { [PSCustomObject]@{ Code = 403; Error = [PSCustomObject]@{ message = 'Caller is not a Power Platform administrator' } } }
        }

        It 'throws with the service error' {
            { Grant-M365AssessPowerPlatformAccess -ClientId $script:appId -Force } | Should -Throw -ExpectedMessage '*HTTP 403*not a Power Platform administrator*'
        }
    }

    It 'rejects a client ID that is not a GUID' {
        { Grant-M365AssessPowerPlatformAccess -ClientId 'not-a-guid' -Force } | Should -Throw
    }
}
