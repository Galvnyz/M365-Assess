BeforeAll {
    . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/InventoryBaseline.ps1"
    $script:tenant = [guid]'11111111-2222-3333-4444-555555555555'

    function Write-Run {
        # A finished run with one CSV per inventory. $Change edits the rows, $Status the summary.
        param([string]$Name, [scriptblock]$Change, [hashtable]$Status = @{}, [string[]]$Skip = @())
        $folder = Join-Path $TestDrive $Name
        $null = New-Item -Path $folder -ItemType Directory -Force
        $data = [ordered]@{
            '04-Admin-Roles.csv' = @(
                [pscustomobject]@{ RoleName = 'Global Administrator'; RoleId = 'ga'; MemberDisplayName = 'Ada'; MemberUPN = 'ada@example.test'; MemberType = 'User'; MemberId = 'u1'; AssignmentType = 'Eligible'; Scope = '' }
                [pscustomobject]@{ RoleName = 'Global Reader'; RoleId = 'gr'; MemberDisplayName = 'Bo'; MemberUPN = 'bo@example.test'; MemberType = 'User'; MemberId = 'u2'; AssignmentType = 'Active'; Scope = '' })
            '06b-Enterprise-Apps.csv' = @(
                [pscustomobject]@{ DisplayName = 'CRM'; AppId = 'a1'; ObjectId = 'o1'; Origin = 'Outside publisher'; Enabled = 'True'; ApplicationPermissions = 'User.Read.All'; DelegatedPermissions = 'openid'; DirectoryRoles = ''; UserConsents = '0'; LastSignInDateTime = '2026-01-01' }
                [pscustomobject]@{ DisplayName = 'Microsoft App'; AppId = 'a2'; ObjectId = 'o2'; Origin = 'Microsoft'; Enabled = 'True'; ApplicationPermissions = ''; DelegatedPermissions = ''; DirectoryRoles = ''; UserConsents = '0'; LastSignInDateTime = '' })
            '28-Mailbox-Inventory.csv' = @(
                [pscustomobject]@{ DisplayName = 'Ada'; PrimarySmtpAddress = 'ada@example.test'; ObjectId = 'u1'; ForwardingAddress = ''; ForwardingSmtpAddress = ''; DeliverToMailboxAndForward = 'False'; TotalItemSizeMB = '10' }
                [pscustomobject]@{ DisplayName = 'Bo'; PrimarySmtpAddress = 'bo@example.test'; ObjectId = 'u2'; ForwardingAddress = ''; ForwardingSmtpAddress = 'smtp:ada@example.test'; DeliverToMailboxAndForward = 'True'; TotalItemSizeMB = '20' })
            '10-Mail-Flow.csv' = @(
                [pscustomobject]@{ ItemType = 'Domain'; Name = 'example.test'; Status = ''; Details = '' }
                [pscustomobject]@{ ItemType = 'InboundConnector'; Name = 'Scanner'; Status = 'Enabled'; Details = 'SenderDomains=smtp:*' })
            '07b-Entra-Security-Config.csv' = @(
                [pscustomobject]@{ CheckId = 'ENTRA-XTAP-002.1'; Status = 'Pass'; Evidence = '{"Partners":[{"TenantId":"p1","Grants":[]}]}' }
                [pscustomobject]@{ CheckId = 'ENTRA-OTHER-001.1'; Status = 'Unknown'; Evidence = '' })
            '11c-Mailbox-Permissions.csv' = @(
                [pscustomobject]@{ Mailbox = 'Ada'; MailboxAddress = 'ada@example.test'; PermissionType = 'FullAccess'; GrantedTo = 'bo@example.test'; Inherited = 'False' })
            '27-User-Inventory.csv' = @(
                [pscustomobject]@{ DisplayName = 'Ada'; UserPrincipalName = 'ada@example.test'; UserType = 'Member'; AccountEnabled = 'True'; Source = 'Cloud'; ExternalUserState = ''; ObjectId = 'u1'; LastSignInDateTime = '2026-01-01'; LicenseCount = '1' }
                [pscustomobject]@{ DisplayName = 'Bo'; UserPrincipalName = 'bo@example.test'; UserType = 'Member'; AccountEnabled = 'False'; Source = 'Cloud'; ExternalUserState = ''; ObjectId = 'u2'; LastSignInDateTime = ''; LicenseCount = '0' })
            '13-Device-Summary.csv' = @(
                [pscustomobject]@{ DeviceName = 'PC1'; SerialNumber = 'S1'; DeviceId = 'd1'; UserPrincipalName = 'ada@example.test'; ComplianceState = 'compliant'; OperatingSystem = 'Windows'; LastSyncDateTime = '2026-01-01' }
                [pscustomobject]@{ DeviceName = 'PC2'; SerialNumber = 'S2'; DeviceId = 'd2'; UserPrincipalName = 'bo@example.test'; ComplianceState = 'compliant'; OperatingSystem = 'Windows'; LastSyncDateTime = '2026-01-01' })
        }
        if ($Change) { & $Change $data }
        $summary = foreach ($file in $data.Keys) {
            if ($file -in $Skip) { continue }
            @($data[$file]) | Export-Csv -LiteralPath (Join-Path $folder $file)
            [pscustomobject]@{ FileName = $file; Status = $(if ($Status[$file]) { $Status[$file] } else { 'Complete' }); Items = @($data[$file]).Count }
        }
        Get-InventorySnapshot -AssessmentFolder $folder -TenantId $tenant -SummaryResults @($summary)
    }
    function Get-Area { param($Result, [string]$Key) $Result.areas | Where-Object { $_.key -eq $Key } }
}

Describe 'Inventory comparison (#1461)' {
    BeforeAll { $script:before = Write-Run -Name 'before' }

    It 'finds nothing between two equal runs, whatever moved in daily values' {
        $after = Write-Run -Name 'same' -Change {
            param($data)
            $data['27-User-Inventory.csv'][0].LastSignInDateTime = '2026-02-02'
            $data['28-Mailbox-Inventory.csv'][0].TotalItemSizeMB = '99'
            $data['13-Device-Summary.csv'][0].LastSyncDateTime = '2026-02-02'
            $data['06b-Enterprise-Apps.csv'][0].LastSignInDateTime = '2026-02-02'
            # Microsoft adds its own apps all the time.
            $data['06b-Enterprise-Apps.csv'] += [pscustomobject]@{ DisplayName = 'New Microsoft App'; AppId = 'a9'; ObjectId = 'o9'; Origin = 'Microsoft'; Enabled = 'True'; ApplicationPermissions = ''; DelegatedPermissions = ''; DirectoryRoles = ''; UserConsents = '0'; LastSignInDateTime = '' }
        }
        $result = Compare-InventorySnapshot -Before $before -After $after
        $result.changes | Should -BeNullOrEmpty
        @($result.areas | Where-Object { -not $_.compared }) | Should -BeNullOrEmpty
        @($result.areas).Count | Should -Be 8
    }

    It 'puts a new admin role holder first and keeps the order by risk' {
        $after = Write-Run -Name 'new-admin' -Change {
            param($data)
            $data['27-User-Inventory.csv'] += [pscustomobject]@{ DisplayName = 'Aaa'; UserPrincipalName = 'aaa@example.test'; UserType = 'Member'; AccountEnabled = 'True'; Source = 'Cloud'; ExternalUserState = ''; ObjectId = 'u3'; LastSignInDateTime = ''; LicenseCount = '0' }
            $data['27-User-Inventory.csv'] += [pscustomobject]@{ DisplayName = 'Guest'; UserPrincipalName = 'g_other.test#EXT#@example.test'; UserType = 'Guest'; AccountEnabled = 'True'; Source = 'Cloud'; ExternalUserState = 'Accepted'; ObjectId = 'u4'; LastSignInDateTime = ''; LicenseCount = '0' }
            $data['04-Admin-Roles.csv'] += [pscustomobject]@{ RoleName = 'Exchange Administrator'; RoleId = 'ex'; MemberDisplayName = 'Zoe'; MemberUPN = 'zoe@example.test'; MemberType = 'User'; MemberId = 'u5'; AssignmentType = 'Active'; Scope = '' }
            $data['28-Mailbox-Inventory.csv'][0].ForwardingSmtpAddress = 'smtp:me@outside.test'
        }
        $result = Compare-InventorySnapshot -Before $before -After $after
        $result.changes[0].name | Should -Be 'Zoe'
        $result.changes[0].risk | Should -Be 'High'
        $result.changes[0].access | Should -Be 'Exchange Administrator'
        $result.changes[1].what | Should -Be 'Mail is now forwarded to an outside address'
        $result.changes[1].access | Should -Be 'me@outside.test'
        @($result.changes.risk) | Should -Be @('High', 'High', 'Medium', 'Low')
        $result.changes[2].what | Should -Be 'New guest account'
        (Get-Area $result 'accounts').added | Should -Be 2
        (Get-Area $result 'accounts').after | Should -Be 4
    }

    It 'never lists accounts as removed when one of the lists was not read in full' -ForEach @(
        @{ Case = 'partial now'; Now = 'Partial'; Then = 'Complete'; Reason = 'Not complete in this run' }
        @{ Case = 'partial then'; Now = 'Complete'; Then = 'Partial'; Reason = 'Not complete in the baseline' }
        @{ Case = 'failed now'; Now = 'Failed'; Then = 'Complete'; Reason = 'Not collected in this run' }
    ) {
        $file = '27-User-Inventory.csv'
        $old = Write-Run -Name "$Case-old" -Status @{ $file = $Then }
        $new = Write-Run -Name "$Case-new" -Status @{ $file = $Now } -Change { param($data) $data['27-User-Inventory.csv'] = @($data['27-User-Inventory.csv'][0]) }
        $result = Compare-InventorySnapshot -Before $old -After $new
        $result.changes | Should -BeNullOrEmpty
        (Get-Area $result 'accounts').compared | Should -BeFalse
        (Get-Area $result 'accounts').reason | Should -Be $Reason
        (Get-Area $result 'devices').compared | Should -BeTrue
    }

    It 'treats a file with fewer rows than the summary says as incomplete' {
        $new = Write-Run -Name 'cut'
        @(Import-Csv "$TestDrive/cut/27-User-Inventory.csv")[0] | Export-Csv "$TestDrive/cut/27-User-Inventory.csv"
        $summary = [pscustomobject]@{ FileName = '27-User-Inventory.csv'; Status = 'Complete'; Items = 2 }
        $new = Get-InventorySnapshot -AssessmentFolder "$TestDrive/cut" -TenantId $tenant -SummaryResults @($summary)
        $new.Areas.accounts.State | Should -Be 'Partial'
        (Get-Area (Compare-InventorySnapshot -Before $before -After $new) 'accounts').reason | Should -Be 'Not complete in this run'
    }

    It 'does not list everything as removed when a list is suddenly empty' {
        $summary = [pscustomobject]@{ FileName = '13-Device-Summary.csv'; Status = 'Complete'; Items = 0 }
        $null = New-Item -Path "$TestDrive/none" -ItemType Directory
        $new = Get-InventorySnapshot -AssessmentFolder "$TestDrive/none" -TenantId $tenant -SummaryResults @($summary)
        $result = Compare-InventorySnapshot -Before $before -After $new
        (Get-Area $result 'devices').reason | Should -Be 'Empty in this run'
        $result.changes | Should -BeNullOrEmpty
    }

    It 'says so when a list was collected in only one run or in none' {
        $new = Write-Run -Name 'skipped' -Skip '27-User-Inventory.csv', '13-Device-Summary.csv'
        $old = Write-Run -Name 'skipped-old' -Skip '13-Device-Summary.csv', '28-Mailbox-Inventory.csv'
        $result = Compare-InventorySnapshot -Before $old -After $new
        (Get-Area $result 'accounts').reason | Should -Be 'Not collected in this run'
        (Get-Area $result 'devices').reason | Should -Be 'Not collected in either run'
        (Get-Area $result 'forwarding').reason | Should -Be 'Not collected in the baseline'
    }

    It 'compares nothing against a baseline from before this feature' {
        $result = Compare-InventorySnapshot -Before $null -After $before
        @($result.areas | Where-Object { $_.compared }) | Should -BeNullOrEmpty
        @($result.areas.reason | Select-Object -Unique) | Should -Be 'The baseline has no lists'
    }

    It 'tells a role activation from a new permanent role' {
        $activated = Write-Run -Name 'activated' -Change { param($data) $data['04-Admin-Roles.csv'] += $data['04-Admin-Roles.csv'][0].PSObject.Copy(); $data['04-Admin-Roles.csv'][2].AssignmentType = 'Active' }
        $permanent = Write-Run -Name 'permanent' -Change { param($data) $data['04-Admin-Roles.csv'][0].AssignmentType = 'Active' }
        $result = Compare-InventorySnapshot -Before $before -After $activated
        @($result.changes).Count | Should -Be 1
        $result.changes[0].risk | Should -Be 'Low'
        $result.changes[0].what | Should -Be 'Had activated this role during the run'
        (Compare-InventorySnapshot -Before $activated -After $before).changes | Should -BeNullOrEmpty
        $result = Compare-InventorySnapshot -Before $before -After $permanent
        $result.changes[0].risk | Should -Be 'High'
    }

    It 'rates new app permissions by what they allow' -ForEach @(
        @{ Permission = 'User.Read.All; RoleManagement.ReadWrite.Directory'; Risk = 'High' }
        @{ Permission = 'User.Read.All; Mail.ReadWrite'; Risk = 'High' }
        @{ Permission = 'User.Read.All; full_access_as_app (Exchange Online)'; Risk = 'High' }
        @{ Permission = 'User.Read.All; Device.Read.All'; Risk = 'Medium' }
        @{ Permission = ''; Risk = 'Low' }
    ) {
        $after = Write-Run -Name "app-$Risk-$($Permission.Length)" -Change { param($data) $data['06b-Enterprise-Apps.csv'][0].ApplicationPermissions = $Permission }
        $result = Compare-InventorySnapshot -Before $before -After $after
        @($result.changes).Count | Should -Be 1
        $result.changes[0].risk | Should -Be $Risk
        $result.changes[0].details[0].field | Should -Be 'ApplicationPermissions'
    }

    It 'reads connectors, partner organizations, mailbox access and devices' {
        $after = Write-Run -Name 'rest' -Change {
            param($data)
            $data['10-Mail-Flow.csv'] += [pscustomobject]@{ ItemType = 'OutboundConnector'; Name = 'Relay'; Status = 'Enabled'; Details = 'RecipientDomains=*' }
            $data['07b-Entra-Security-Config.csv'][0].Status = 'Review'
            $data['07b-Entra-Security-Config.csv'][0].Evidence = '{"Partners":[{"TenantId":"p1","Grants":["trusts MFA"]}]}'
            $data['11c-Mailbox-Permissions.csv'][0].GrantedTo = 'eve@example.test'
            $data['13-Device-Summary.csv'][0].ComplianceState = 'noncompliant'
        }
        $result = Compare-InventorySnapshot -Before $before -After $after
        $said = @($result.changes | ForEach-Object { "$($_.risk): $($_.what)" })
        $said | Should -Contain 'High: New mail connector'
        $said | Should -Contain 'High: Another organization is trusted more'
        $said | Should -Contain 'Medium: New access to a mailbox'
        $said | Should -Contain 'Low: Access to a mailbox was removed'
        $said | Should -Contain 'Medium: Device is no longer compliant'
        $said.Count | Should -Be 5
    }

    It 'cuts the least important changes first' {
        $after = Write-Run -Name 'many' -Change {
            param($data)
            $data['27-User-Inventory.csv'] += 1..20 | ForEach-Object { [pscustomobject]@{ DisplayName = "New $_"; UserPrincipalName = "n$_@example.test"; UserType = 'Member'; AccountEnabled = 'True'; Source = 'Cloud'; ExternalUserState = ''; ObjectId = "n$_"; LastSignInDateTime = ''; LicenseCount = '0' } }
            $data['04-Admin-Roles.csv'] += [pscustomobject]@{ RoleName = 'User Administrator'; RoleId = 'ua'; MemberDisplayName = 'Zoe'; MemberUPN = ''; MemberType = 'User'; MemberId = 'u5'; AssignmentType = 'Active'; Scope = '' }
        }
        $result = Compare-InventorySnapshot -Before $before -After $after -Maximum 5
        @($result.changes).Count | Should -Be 5
        $result.omitted | Should -Be 16
        $result.changes[0].name | Should -Be 'Zoe'
        (Get-Area $result 'accounts').added | Should -Be 20
    }

    It 'does not call access to shared mailboxes new when the baseline never read them' {
        $after = Write-Run -Name 'shared' -Change {
            param($data)
            $row = { param($Box, $Type, $To) [pscustomobject]@{ Mailbox = $Box; MailboxAddress = "$Box@example.test"; MailboxType = $Type; PermissionType = 'FullAccess'; GrantedTo = $To; Inherited = 'False' } }
            # Ada was a user mailbox and is shared now. Bo is a user mailbox with new access.
            $data['11c-Mailbox-Permissions.csv'] = @((& $row 'ada' 'SharedMailbox' 'bo@example.test'), (& $row 'info' 'SharedMailbox' 'bo@example.test'), (& $row 'bo' 'UserMailbox' 'ada@example.test'))
        }
        $old = $before | ConvertTo-Json -Depth 6 | ConvertFrom-Json -AsHashtable
        $old.Areas.mailboxAccess.Remove('AllMailboxTypes')
        $result = Compare-InventorySnapshot -Before $old -After $after
        @($result.changes).id | Should -Be 'bo@example.test'
        (Get-Area $result 'mailboxAccess').after | Should -Be 2
        # From the next run on both sides have them.
        @((Compare-InventorySnapshot -Before $before -After $after).changes).id | Sort-Object | Should -Be @('bo@example.test', 'info@example.test')
    }

    It 'survives being saved with the baseline' {
        $folder = (New-Item -Path "$TestDrive/saved" -ItemType Directory).FullName
        Save-InventoryBaseline -BaselineFolder $folder -Snapshot $before
        $after = Write-Run -Name 'reread' -Change { param($data) $data['27-User-Inventory.csv'][1].AccountEnabled = 'True' }
        $result = Compare-InventoryBaseline -BaselineFolder $folder -Snapshot $after
        @($result.changes).Count | Should -Be 1
        $result.changes[0].what | Should -Be 'Account can sign in again'
        $result.changes[0].risk | Should -Be 'Medium'
        (Compare-InventoryBaseline -BaselineFolder $folder -Snapshot $before).changes | Should -BeNullOrEmpty
    }

    It 'refuses a baseline of another tenant and skips one from another version of the file' {
        $folder = (New-Item -Path "$TestDrive/other" -ItemType Directory).FullName
        Save-InventoryBaseline -BaselineFolder $folder -Snapshot (@{ SchemaVersion = 1; TenantId = "$([guid]::NewGuid())"; Areas = @{} })
        { Compare-InventoryBaseline -BaselineFolder $folder -Snapshot $before } | Should -Throw '*another tenant*'
        Save-InventoryBaseline -BaselineFolder $folder -Snapshot (@{ SchemaVersion = 2; TenantId = "$tenant"; Areas = $before.Areas })
        (Compare-InventoryBaseline -BaselineFolder $folder -Snapshot $before).areas[0].reason | Should -Be 'The baseline has no lists'
    }

    It 'compares 20,000 accounts in seconds' {
        $big = @{ SchemaVersion = 1; TenantId = "$tenant"; Areas = @{} }
        foreach ($area in Get-InventoryArea) { $big.Areas[$area.Key] = @{ State = 'NotCollected'; Records = @{} } }
        $records = @{}
        foreach ($i in 1..20000) { $records["u$i"] = @{ Name = "User $i"; Id = "u$i@example.test"; SignInName = "u$i@example.test"; Enabled = 'True'; UserType = 'Member'; Source = 'Cloud'; Invitation = '' } }
        $big.Areas.accounts = @{ State = 'Complete'; Records = $records }
        $watch = [Diagnostics.Stopwatch]::StartNew()
        (Compare-InventorySnapshot -Before $big -After $big).changes | Should -BeNullOrEmpty
        $watch.Elapsed.TotalSeconds | Should -BeLessThan 30
    }
}
