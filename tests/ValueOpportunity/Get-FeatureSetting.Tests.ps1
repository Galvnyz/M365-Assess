Describe 'Get-FeatureSetting (#1399)' {
    BeforeAll {
        $script:collector = "$PSScriptRoot/../../src/M365-Assess/ValueOpportunity/Get-FeatureSetting.ps1"
        $global:settingMock = @{}
        function global:Read-SettingMock {
            param([string]$Name)
            if ($global:settingMock["$Name-Error"]) { throw $global:settingMock["$Name-Error"] }
            $global:settingMock[$Name]
        }
        function global:Get-AtpPolicyForO365 { [CmdletBinding()] param() Read-SettingMock 'Atp' }
        function global:Get-OrganizationConfig { [CmdletBinding()] param() Read-SettingMock 'Org' }
        function global:Get-M365DataAtRestEncryptionPolicyAssignment { [CmdletBinding()] param() Read-SettingMock 'KeyAll' }
        function global:Get-DataEncryptionPolicy { [CmdletBinding()] param() Read-SettingMock 'KeyMailbox' }
        function global:Get-ComplianceTag { [CmdletBinding()] param() Read-SettingMock 'Label' }
        function global:Get-UnifiedAuditLogRetentionPolicy { [CmdletBinding()] param() Read-SettingMock 'Audit' }
        function global:Assert-GraphConnection { $true }
        function global:Invoke-MgGraphRequest {
            [CmdletBinding()] param($Method, $Uri)
            if ($Uri -like '*/remoteAssistanceSettings') { return Read-SettingMock 'Help' }
            if ($Uri -like '*/configurationPolicies*') { return @{ value = @(Read-SettingMock 'Policy') } }
            throw "Unexpected address $Uri"
        }
        function Get-Row { param($Rows, [string]$FeatureId) @($Rows | Where-Object FeatureId -eq $FeatureId) }
    }
    AfterAll {
        'Read-SettingMock', 'Get-AtpPolicyForO365', 'Get-OrganizationConfig', 'Get-M365DataAtRestEncryptionPolicyAssignment', 'Get-DataEncryptionPolicy',
        'Get-ComplianceTag', 'Get-UnifiedAuditLogRetentionPolicy', 'Assert-GraphConnection', 'Invoke-MgGraphRequest' |
            ForEach-Object { Remove-Item "function:global:$_" -ErrorAction SilentlyContinue }
        Remove-Variable -Name settingMock -Scope Global -ErrorAction SilentlyContinue
    }

    Context 'Exchange Online' {
        It 'reads the switches and counts key policies, without names' {
            $global:settingMock = @{
                Atp        = [PSCustomObject]@{ EnableSafeDocs = $true }
                Org        = [PSCustomObject]@{ ElevatedAccessControl = 'Enabled:True; Mode:Default; AdminGroup:secret@example.com; ApprovalPolicyCount:5; SystemAccounts:; NotificationMailbox:secret@example.com' }
                KeyAll     = [PSCustomObject]@{ Name = 'secret' }
                KeyMailbox = @([PSCustomObject]@{ Name = 'secret'; Enabled = $true }, [PSCustomObject]@{ Name = 'secret'; Enabled = $false })
            }
            $rows = @(& $collector -Service ExchangeOnline)
            (Get-Row $rows 'safe-documents').State | Should -Be 'On'
            (Get-Row $rows 'privileged-access-management').State | Should -Be 'On', 'On'
            (Get-Row $rows 'privileged-access-management')[0].Count | Should -Be 5
            (Get-Row $rows 'customer-key') | ForEach-Object Count | Should -Be 1, 1
            (Get-Row $rows 'customer-key').Total | Should -Be 1, 2
            $rows.DataStatus | Select-Object -Unique | Should -Be 'Read'
            ($rows | ConvertTo-Json) | Should -Not -Match 'secret'
        }

        It 'tells off apart from no answer' {
            $global:settingMock = @{
                Atp = [PSCustomObject]@{ EnableSafeDocs = $false }
                Org = [PSCustomObject]@{ ElevatedAccessControl = '' }
            }
            $rows = @(& $collector -Service ExchangeOnline)
            (Get-Row $rows 'safe-documents').State | Should -Be 'Off'
            (Get-Row $rows 'privileged-access-management').DataStatus | Should -Be 'Not read', 'Not read'
            (Get-Row $rows 'customer-key') | ForEach-Object Count | Should -Be 0, 0
        }

        It 'sees that approval is on without approvers or policies' {
            $global:settingMock = @{ Org = [PSCustomObject]@{ ElevatedAccessControl = 'Enabled:True; Mode:PartnerExecuteOnly; AdminGroup:; ApprovalPolicyCount:0; SystemAccounts:; NotificationMailbox:x' } }
            $rows = Get-Row @(& $collector -Service ExchangeOnline) 'privileged-access-management'
            $rows.State | Should -Be 'On', 'Off'
            $rows[0].Count | Should -Be 0
        }

        It 'keeps the other rows when one read fails, and gives no zero for it' {
            $global:settingMock = @{
                Atp            = [PSCustomObject]@{ EnableSafeDocs = $true }
                Org            = [PSCustomObject]@{ ElevatedAccessControl = 'Enabled:False' }
                'KeyAll-Error' = "The term is not recognized`nMore text"
            }
            $rows = @(& $collector -Service ExchangeOnline 3>&1)
            $rows.Count | Should -Be 5
            (Get-Row $rows 'privileged-access-management')[0].State | Should -Be 'Off'
            $failed = (Get-Row $rows 'customer-key')[0]
            $failed.DataStatus, $failed.Count, $failed.Detail | Should -Be 'Not read', '', 'The term is not recognized'
        }
    }

    Context 'Purview' {
        It 'counts labels that declare records and the audit policies of the tenant' {
            $global:settingMock = @{
                Label = @([PSCustomObject]@{ Name = 'secret'; IsRecordLabel = $true }, [PSCustomObject]@{ Name = 'secret'; IsRecordLabel = $false })
                Audit = $null
            }
            $rows = @(& $collector -Service Purview)
            (Get-Row $rows 'records-management').Count, (Get-Row $rows 'records-management').Total | Should -Be 1, 2
            (Get-Row $rows 'audit-premium').Count, (Get-Row $rows 'audit-premium').DataStatus | Should -Be 0, 'Read'
            ($rows | ConvertTo-Json) | Should -Not -Match 'secret'
        }
    }

    Context 'Graph' {
        It 'reads Remote Help (<State>) and counts assigned elevation policies' -ForEach @(
            @{ Help = @{ remoteAssistanceState = 'enabled' }; State = 'On' }
            @{ Help = @{ remoteAssistanceState = 'disabled' }; State = 'Off' }
        ) {
            $family = { param($Name, $Assigned) @{ isAssigned = $Assigned; templateReference = @{ templateFamily = $Name } } }
            $global:settingMock = @{
                Help   = $Help
                Policy = @((& $family 'endpointSecurityEndpointPrivilegeManagement' $true), (& $family 'endpointSecurityEndpointPrivilegeManagement' $false), (& $family 'none' $true), @{ isAssigned = $true })
            }
            $rows = @(& $collector -Service Graph)
            (Get-Row $rows 'remote-help').State | Should -Be $State
            (Get-Row $rows 'endpoint-privilege-management').Count, (Get-Row $rows 'endpoint-privilege-management').Total | Should -Be 1, 2
        }

        It 'says that nothing was read when the permission is missing' {
            $global:settingMock = @{ 'Help-Error' = 'Forbidden (403)'; 'Policy-Error' = 'Forbidden (403)' }
            $rows = @(& $collector -Service Graph 3>$null)
            $rows.DataStatus | Should -Be 'Not read', 'Not read'
        }

        It 'does not warn when only Remote Help is refused' {
            $refused = [System.Exception]::new('Forbidden')
            $refused | Add-Member -NotePropertyName ResponseStatusCode -NotePropertyValue 403
            $global:settingMock = @{ 'Help-Error' = $refused; Policy = @() }
            $output = @(& $collector -Service Graph 3>&1)
            @($output | Where-Object { $_ -is [System.Management.Automation.WarningRecord] }).Count | Should -Be 0
            (Get-Row $output 'remote-help').DataStatus | Should -Be 'Not read'
        }
    }
}
