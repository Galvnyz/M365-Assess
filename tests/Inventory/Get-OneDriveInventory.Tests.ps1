BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Get-OneDriveInventory' {
    BeforeAll {
        # Stub Graph cmdlets so Mock can find them
        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

        # Mock Import-Module to prevent actual module loading
        Mock Import-Module { }

        # Mock Invoke-MgGraphRequest with switch for different endpoints
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri, $OutputFilePath, $Headers)
            switch -Wildcard ($Uri) {
                '*/users?*accountEnabled*' {
                    return @{
                        value = @(
                            @{
                                id                = 'user-001'
                                displayName       = 'Alice Smith'
                                userPrincipalName = 'alice@contoso.com'
                            }
                            @{
                                id                = 'user-002'
                                displayName       = 'Bob Jones'
                                userPrincipalName = 'bob@contoso.com'
                            }
                        )
                        '@odata.nextLink' = $null
                    }
                }
                '*/users/user-001/drive*' {
                    return @{
                        webUrl               = 'https://contoso-my.sharepoint.com/personal/alice_contoso_com'
                        lastModifiedDateTime = '2025-01-15T10:30:00Z'
                        quota = @{
                            used  = 1073741824   # 1 GB
                            total = 1099511627776 # 1 TB
                        }
                    }
                }
                '*/users/user-002/drive*' {
                    # Simulate user with no OneDrive provisioned
                    $exception = [System.Exception]::new('User mysite not found')
                    $exception | Add-Member -NotePropertyName ResponseStatusCode -NotePropertyValue 404
                    throw $exception
                }
                default {
                    return @{ value = @() }
                }
            }
        }

        # Dot-source the collector and capture pipeline output
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        $script:results = . "$PSScriptRoot/../../src/M365-Assess/Inventory/Get-OneDriveInventory.ps1"
    }

    It 'Returns results for users with OneDrive provisioned' {
        $script:results | Should -Not -BeNullOrEmpty
        # Only Alice has OneDrive; Bob gets a 404
        $script:results.Count | Should -Be 1
    }

    It 'Each result has all expected properties' {
        $expectedProps = @(
            'OwnerDisplayName', 'OwnerPrincipalName', 'SiteUrl', 'IsDeleted',
            'StorageUsedMB', 'StorageAllocatedMB', 'FileCount', 'ActiveFileCount',
            'LastActivityDate', 'LockState'
        )
        foreach ($result in $script:results) {
            foreach ($prop in $expectedProps) {
                $result.PSObject.Properties.Name | Should -Contain $prop `
                    -Because "result should have property '$prop'"
            }
        }
    }

    It 'Correctly maps owner name and UPN' {
        $alice = $script:results | Where-Object { $_.OwnerPrincipalName -eq 'alice@contoso.com' }
        $alice | Should -Not -BeNullOrEmpty
        $alice.OwnerDisplayName | Should -Be 'Alice Smith'
    }

    It 'Calculates storage values in MB' {
        $alice = $script:results | Where-Object { $_.OwnerPrincipalName -eq 'alice@contoso.com' }
        $alice.StorageUsedMB | Should -BeGreaterThan 0
        $alice.StorageAllocatedMB | Should -BeGreaterThan 0
    }

    Context 'When a drive request fails (#1299)' {
        BeforeAll {
            function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
            $driveMock = @{ Status = @{} }
            Mock Invoke-MgGraphRequest {
                if ($Uri -match '/users\?') {
                    return @{ value = @($driveMock.Status.Keys | Sort-Object | ForEach-Object {
                        @{ id = $_; displayName = "User $_"; userPrincipalName = "$_@contoso.com" }
                    }) }
                }
                $status = $driveMock.Status[($Uri -replace '^.*/users/([^/]+)/drive.*$', '$1')]
                if ($status -eq 200) {
                    return @{ webUrl = 'https://contoso-my.sharepoint.com/personal/a'; quota = @{ used = 1MB; total = 1GB } }
                }
                $exception = [System.Exception]::new("Response status code does not indicate success: $status")
                $exception | Add-Member -NotePropertyName ResponseStatusCode -NotePropertyValue $status
                throw $exception
            }
            function Invoke-OneDriveInventory {
                param([hashtable]$Status)
                $driveMock.Status = $Status
                $output = @(& "$PSScriptRoot/../../src/M365-Assess/Inventory/Get-OneDriveInventory.ps1" 3>&1)
                @{
                    Warnings = @($output | Where-Object { $_ -is [System.Management.Automation.WarningRecord] })
                    Rows     = @($output | Where-Object { $_ -isnot [System.Management.Automation.WarningRecord] })
                }
            }
        }

        It 'is complete when users have no OneDrive or a locked one' {
            $run = Invoke-OneDriveInventory -Status @{ a = 200; b = 404; c = 423; d = 404 }
            $run.Warnings.Count | Should -Be 0
            $run.Rows.OwnerPrincipalName | Should -Be @('a@contoso.com', 'c@contoso.com')
        }

        It 'keeps a locked OneDrive as a row without storage figures' {
            $run = Invoke-OneDriveInventory -Status @{ a = 200; c = 423 }
            $locked = $run.Rows | Where-Object OwnerPrincipalName -EQ 'c@contoso.com'
            $locked.LockState | Should -Be 'Locked'
            $locked.StorageUsedMB | Should -BeNullOrEmpty
            $locked.SiteUrl | Should -BeNullOrEmpty
            ($run.Rows | Where-Object OwnerPrincipalName -EQ 'a@contoso.com').LockState | Should -BeNullOrEmpty
        }

        It 'still reports an incomplete collection for HTTP <_>' -ForEach 403, 500 {
            $run = Invoke-OneDriveInventory -Status @{ a = 200; b = $_ }
            $run.Rows.Count | Should -Be 1
            $run.Warnings.Count | Should -Be 1
            "$($run.Warnings[0])" | Should -Match "GraphCollectionIncomplete.*HTTP=$_"
        }
    }

    Context 'When not connected to Microsoft Graph' {
        It 'Writes an error' {
            function Get-MgContext { return $null }

            $caughtError = $null
            try {
                . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
                . "$PSScriptRoot/../../src/M365-Assess/Inventory/Get-OneDriveInventory.ps1"
            }
            catch {
                $caughtError = $_
            }
            $caughtError | Should -Not -BeNullOrEmpty
            $caughtError.ToString() | Should -Match 'Not connected to Microsoft Graph'
        }
    }

    Context 'When no users are found' {
        It 'Returns nothing' {
            function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }

            Mock Invoke-MgGraphRequest {
                return @{ value = @(); '@odata.nextLink' = $null }
            }

            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            $output = . "$PSScriptRoot/../../src/M365-Assess/Inventory/Get-OneDriveInventory.ps1"
            $output | Should -BeNullOrEmpty
        }
    }
}
