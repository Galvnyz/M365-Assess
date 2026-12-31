BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Get-UserInventory' {
    BeforeAll {
        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        Mock Import-Module { }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        $script:collector = "$PSScriptRoot/../../src/M365-Assess/Inventory/Get-UserInventory.ps1"
        $script:users = @(
            @{
                id = 'u-1'; displayName = 'Zed Member'; userPrincipalName = 'zed@contoso.com'; userType = 'Member'
                accountEnabled = $true; onPremisesSyncEnabled = $true; createdDateTime = '2022-01-01T00:00:00Z'
                assignedLicenses = @(@{ skuId = 'sku-e5' }, @{ skuId = 'sku-unknown' })
                department = 'Finance'; jobTitle = 'Analyst'; lastPasswordChangeDateTime = '2024-02-01T00:00:00Z'
                signInActivity = @{ lastSignInDateTime = '2024-05-01T10:00:00Z'; lastNonInteractiveSignInDateTime = '2024-06-01T10:00:00Z' }
            }
            @{
                id = 'u-2'; displayName = 'Amy Guest'; userPrincipalName = 'amy_ext#EXT#@contoso.com'; userType = 'Guest'
                accountEnabled = $true; onPremisesSyncEnabled = $null; createdDateTime = '2023-03-01T00:00:00Z'
                assignedLicenses = @(); externalUserState = 'PendingAcceptance'
                signInActivity = $null
            }
            @{
                id = 'u-3'; displayName = 'Mia Attacked'; userPrincipalName = 'mia@contoso.com'; userType = 'Member'
                accountEnabled = $true; createdDateTime = '2022-01-01T00:00:00Z'; assignedLicenses = @()
                signInActivity = @{ lastSignInDateTime = '2026-12-20T10:00:00Z'; lastNonInteractiveSignInDateTime = $null; lastSuccessfulSignInDateTime = '2026-01-05T10:00:00Z' }
            }
        )
    }

    Context 'with sign-in activity' {
        BeforeAll {
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri, $OutputFilePath, $Headers)
                if ($Uri -like '*subscribedSkus*') { return @{ value = @(@{ skuId = 'sku-e5'; skuPartNumber = 'SPE_E5' }) } }
                return @{ value = $script:users; '@odata.nextLink' = $null }
            }
            $script:results = @(. $script:collector)
        }

        It 'Returns one row per account, sorted by display name' {
            $script:results.Count | Should -Be 3
            $script:results[0].DisplayName | Should -Be 'Amy Guest'
        }

        It 'Exposes the review columns' {
            foreach ($prop in 'DisplayName', 'UserPrincipalName', 'UserType', 'AccountEnabled', 'Source', 'CreatedDateTime',
                'LastSignInDateTime', 'LastNonInteractiveSignIn', 'LastActivityDateTime', 'LastAttemptDateTime', 'SignInDataStatus', 'LicenseCount',
                'Licenses', 'ExternalUserState', 'Department', 'JobTitle', 'LastPasswordChangeDateTime', 'ObjectId') {
                $script:results[0].PSObject.Properties.Name | Should -Contain $prop
            }
        }

        It 'Resolves licence names and keeps unknown SKU IDs' {
            $member = $script:results | Where-Object { $_.ObjectId -eq 'u-1' }
            $member.LicenseCount | Should -Be 2
            $member.Licenses | Should -Be 'sku-unknown; SPE_E5'
        }

        It 'Uses the later of interactive and non-interactive sign-in as last activity' {
            $member = $script:results | Where-Object { $_.ObjectId -eq 'u-1' }
            $member.LastSignInDateTime | Should -Be '2024-05-01T10:00:00Z'
            $member.LastActivityDateTime | Should -Be '2024-06-01T10:00:00Z'
            $member.Source | Should -Be 'Synced'
            $member.SignInDataStatus | Should -Be 'Available'
        }

        It 'Does not take a failed attempt for use' {
            $attacked = $script:results | Where-Object { $_.ObjectId -eq 'u-3' }
            $attacked.LastSignInDateTime | Should -Be '2026-12-20T10:00:00Z'
            $attacked.LastActivityDateTime | Should -Be '2026-01-05T10:00:00Z'
            $attacked.LastAttemptDateTime | Should -Be '2026-12-20T10:00:00Z'
        }

        It 'Leaves sign-in blank for an account that never signed in' {
            $guest = $script:results | Where-Object { $_.ObjectId -eq 'u-2' }
            $guest.LastActivityDateTime | Should -Be ''
            $guest.Source | Should -Be 'Cloud'
            $guest.ExternalUserState | Should -Be 'PendingAcceptance'
        }
    }

    Context 'without sign-in activity' {
        BeforeAll {
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri, $OutputFilePath, $Headers)
                if ($Uri -like '*subscribedSkus*') { throw 'Insufficient privileges' }
                if ($Uri -like '*signInActivity*') { throw 'Authentication_RequestFromNonPremiumTenantOrB2CTenant: signInActivity' }
                return @{ value = $script:users; '@odata.nextLink' = $null }
            }
            $script:results = @(. $script:collector 3>$null)
        }

        It 'Retries without sign-in data and marks it unavailable' {
            $script:results.Count | Should -Be 3
            $script:results | ForEach-Object { $_.SignInDataStatus | Should -Be 'Unavailable' }
            ($script:results | Where-Object { $_.ObjectId -eq 'u-1' }).LastActivityDateTime | Should -Be ''
        }

        It 'Lists SKU IDs when licence names cannot be read' {
            ($script:results | Where-Object { $_.ObjectId -eq 'u-1' }).Licenses | Should -Be 'sku-e5; sku-unknown'
        }
    }
}
