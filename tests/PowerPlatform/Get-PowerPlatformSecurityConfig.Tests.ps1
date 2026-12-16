BeforeDiscovery {
    # Nothing needed at discovery time
}

# Each Context mocks Invoke-RestMethod with its own literal responses, keyed on
# the request URI, and runs the collector with app-only credentials. The fake
# token carries a tid claim so the tenant isolation URI can be built.

Describe 'Get-PowerPlatformSecurityConfig' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }
        $script:collector = "$PSScriptRoot/../../src/M365-Assess/PowerPlatform/Get-PowerPlatformSecurityConfig.ps1"
        $script:secret = ConvertTo-SecureString -String 'not-a-real-secret' -AsPlainText -Force
        $script:allIds = @('PP-CSP-001', 'PP-DLP-001', 'PP-DLP-002', 'PP-ENVCREATE-001', 'PP-ENVCREATE-002', 'PP-ISOLATION-001', 'PP-ISOLATION-002', 'PP-PORTALS-001', 'PP-SHARE-001')

        function Get-PpRow {
            param([object[]]$Rows, [string]$CheckId)
            $Rows | Where-Object { $_.CheckId -like "$CheckId*" } | Select-Object -First 1
        }
    }

    AfterAll {
        Remove-Item -Path Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }

    Context 'without app-only credentials' {
        BeforeAll {
            Mock Invoke-RestMethod { throw 'no call expected' }
            $script:rows = @(& $script:collector -WarningAction SilentlyContinue | Where-Object { $_ -isnot [string] })
        }

        It 'emits one row per check' {
            @($script:rows.CheckId | ForEach-Object { $_ -replace '\.\d+$', '' } | Sort-Object -Unique) | Should -Be $script:allIds
        }

        It 'reports the API checks as Unknown with setup guidance' {
            $row = Get-PpRow -Rows $script:rows -CheckId 'PP-DLP-001'
            $row.Status | Should -Be 'Unknown'
            $row.Limitations | Should -Match 'New-PowerAppManagementApp'
        }

        It 'still reports the manual CSP check for review' {
            (Get-PpRow -Rows $script:rows -CheckId 'PP-CSP-001').Status | Should -Be 'Review'
        }

        It 'makes no API calls' {
            Should -Invoke Invoke-RestMethod -Times 0 -Exactly -Scope Context
        }
    }

    Context 'with a compliant tenant' {
        BeforeAll {
            Mock Invoke-RestMethod {
                param($Method, $Uri, $Body, $Headers, $ContentType)
                $tid = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{"tid":"00000000-0000-0000-0000-000000000001"}')).TrimEnd('=')
                if ($Uri -match 'oauth2/v2.0/token') { return [PSCustomObject]@{ access_token = "eyJhbGciOiJub25lIn0.$tid.sig" } }
                if ($Uri -match 'listTenantSettings') {
                    return [PSCustomObject]@{
                        disableEnvironmentCreationByNonAdminUsers      = $true
                        disableTrialEnvironmentCreationByNonAdminUsers = $true
                        disablePortalsCreationByNonAdminUsers          = $true
                        powerPlatform = [PSCustomObject]@{ powerApps = [PSCustomObject]@{ disableShareWithEveryone = $true } }
                    }
                }
                if ($Uri -match 'apiPolicies') {
                    return [PSCustomObject]@{ value = @(
                        [PSCustomObject]@{ name = 'p1'; properties = [PSCustomObject]@{ displayName = 'Tenant-wide'; definition = [PSCustomObject]@{ constraints = [PSCustomObject]@{} } } }
                    ) }
                }
                if ($Uri -match 'scopes/admin/environments') {
                    return [PSCustomObject]@{ value = @(
                        [PSCustomObject]@{ name = 'Default-1'; properties = [PSCustomObject]@{ isDefault = $true; displayName = 'Default' } }
                        [PSCustomObject]@{ name = 'env-2'; properties = [PSCustomObject]@{ isDefault = $false; displayName = 'Sales' } }
                    ) }
                }
                if ($Uri -match 'tenantIsolationPolicy') {
                    return [PSCustomObject]@{ properties = [PSCustomObject]@{ isDisabled = $false; allowedTenants = @(
                        [PSCustomObject]@{ tenantId = 'partner-tenant'; direction = [PSCustomObject]@{ inbound = $true; outbound = $false } }
                    ) } }
                }
                throw "Unexpected URI $Uri"
            }
            $script:rows = @(& $script:collector -TenantId 'contoso.onmicrosoft.com' -ClientId 'app-id' -ClientSecret $script:secret -WarningAction SilentlyContinue | Where-Object { $_ -isnot [string] })
        }

        It 'passes every automated check' {
            foreach ($id in @('PP-ENVCREATE-001', 'PP-ENVCREATE-002', 'PP-PORTALS-001', 'PP-SHARE-001', 'PP-DLP-001', 'PP-DLP-002', 'PP-ISOLATION-001')) {
                (Get-PpRow -Rows $script:rows -CheckId $id).Status | Should -Be 'Pass' -Because $id
            }
        }

        It 'lists the allowlisted tenant for review' {
            $row = Get-PpRow -Rows $script:rows -CheckId 'PP-ISOLATION-002'
            $row.Status | Should -Be 'Review'
            $row.CurrentValue | Should -Match 'partner-tenant \(inbound\)'
        }

        It 'builds the isolation URI from the token tenant ID' {
            Should -Invoke Invoke-RestMethod -ParameterFilter { $Uri -match 'tenants/00000000-0000-0000-0000-000000000001/tenantIsolationPolicy' } -Times 1 -Exactly -Scope Context
        }

        It 'requests the token with the client secret' {
            Should -Invoke Invoke-RestMethod -ParameterFilter { $Uri -match 'login.microsoftonline.com/contoso.onmicrosoft.com/oauth2/v2.0/token' -and $Body.client_secret -eq 'not-a-real-secret' } -Times 1 -Exactly -Scope Context
        }
    }

    Context 'with a non-compliant tenant' {
        BeforeAll {
            Mock Invoke-RestMethod {
                param($Method, $Uri, $Body, $Headers, $ContentType)
                if ($Uri -match 'oauth2/v2.0/token') { return [PSCustomObject]@{ access_token = 'header.e30.sig' } }
                if ($Uri -match 'listTenantSettings') {
                    return [PSCustomObject]@{
                        disableEnvironmentCreationByNonAdminUsers      = $false
                        disableTrialEnvironmentCreationByNonAdminUsers = $false
                        disablePortalsCreationByNonAdminUsers          = $false
                    }
                }
                if ($Uri -match 'apiPolicies') {
                    return [PSCustomObject]@{ value = @(
                        [PSCustomObject]@{ name = 'p1'; properties = [PSCustomObject]@{ displayName = 'Sales only'; definition = [PSCustomObject]@{ constraints = [PSCustomObject]@{
                            environmentFilter1 = [PSCustomObject]@{ parameters = [PSCustomObject]@{ filterType = 'include'; environments = @([PSCustomObject]@{ name = 'env-2' }) } }
                        } } } }
                    ) }
                }
                if ($Uri -match 'scopes/admin/environments') {
                    return [PSCustomObject]@{ value = @(
                        [PSCustomObject]@{ name = 'Default-1'; properties = [PSCustomObject]@{ isDefault = $true; displayName = 'Default' } }
                        [PSCustomObject]@{ name = 'env-2'; properties = [PSCustomObject]@{ isDefault = $false; displayName = 'Sales' } }
                        [PSCustomObject]@{ name = 'env-3'; properties = [PSCustomObject]@{ isDefault = $false; displayName = 'Finance' } }
                    ) }
                }
                if ($Uri -match 'tenantIsolationPolicy') { return $null }
                throw "Unexpected URI $Uri"
            }
            $script:rows = @(& $script:collector -TenantId 'contoso.onmicrosoft.com' -ClientId 'app-id' -ClientSecret $script:secret -WarningAction SilentlyContinue | Where-Object { $_ -isnot [string] })
        }

        It 'fails the environment and portal creation checks' {
            foreach ($id in @('PP-ENVCREATE-001', 'PP-ENVCREATE-002', 'PP-PORTALS-001')) {
                (Get-PpRow -Rows $script:rows -CheckId $id).Status | Should -Be 'Fail' -Because $id
            }
        }

        It 'reports Share with everyone as Unknown when the field is missing' {
            (Get-PpRow -Rows $script:rows -CheckId 'PP-SHARE-001').Status | Should -Be 'Unknown'
        }

        It 'fails DLP coverage of the default environment' {
            (Get-PpRow -Rows $script:rows -CheckId 'PP-DLP-001').Status | Should -Be 'Fail'
        }

        It 'names the uncovered non-default environment' {
            $row = Get-PpRow -Rows $script:rows -CheckId 'PP-DLP-002'
            $row.Status | Should -Be 'Fail'
            $row.CurrentValue | Should -Match '1 of 2'
            $row.CurrentValue | Should -Match 'Finance'
        }

        It 'fails tenant isolation when it was never configured' {
            $row = Get-PpRow -Rows $script:rows -CheckId 'PP-ISOLATION-001'
            $row.Status | Should -Be 'Fail'
            $row.CurrentValue | Should -Match 'never been configured'
        }
    }

    Context 'when the app is not a management app' {
        BeforeAll {
            Mock Invoke-RestMethod {
                param($Method, $Uri, $Body, $Headers, $ContentType)
                if ($Uri -match 'oauth2/v2.0/token') { return [PSCustomObject]@{ access_token = 'header.e30.sig' } }
                throw 'Response status code does not indicate success: 403 (Forbidden).'
            }
            $script:rows = @(& $script:collector -TenantId '00000000-0000-0000-0000-000000000001' -ClientId 'app-id' -ClientSecret $script:secret -WarningAction SilentlyContinue | Where-Object { $_ -isnot [string] })
        }

        It 'reports every API check as Unknown, not Pass or Fail' {
            foreach ($id in @('PP-ENVCREATE-001', 'PP-ENVCREATE-002', 'PP-PORTALS-001', 'PP-SHARE-001', 'PP-DLP-001', 'PP-DLP-002', 'PP-ISOLATION-001', 'PP-ISOLATION-002')) {
                (Get-PpRow -Rows $script:rows -CheckId $id).Status | Should -Be 'Unknown' -Because $id
            }
        }

        It 'names the management app registration in the limitation' {
            (Get-PpRow -Rows $script:rows -CheckId 'PP-ISOLATION-001').Limitations | Should -Match 'management app'
        }
    }

    Context 'when the token request fails' {
        BeforeAll {
            Mock Invoke-RestMethod { throw 'AADSTS7000215: Invalid client secret provided.' }
            $script:rows = @(& $script:collector -TenantId 'contoso.onmicrosoft.com' -ClientId 'app-id' -ClientSecret $script:secret -WarningAction SilentlyContinue | Where-Object { $_ -isnot [string] })
        }

        It 'reports the API checks as Unknown with the token error' {
            $row = Get-PpRow -Rows $script:rows -CheckId 'PP-ENVCREATE-001'
            $row.Status | Should -Be 'Unknown'
            $row.Limitations | Should -Match 'AADSTS7000215'
        }
    }
}
