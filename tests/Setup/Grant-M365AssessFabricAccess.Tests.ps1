BeforeAll {
    # Stubs so the commands exist for Mock; nothing reaches a tenant.
    function global:Connect-MgGraph { param($TenantId, $Scopes, $ContextScope, [switch]$NoWelcome) }
    function global:Disconnect-MgGraph { }
    function global:Get-MgContext { }
    function global:Invoke-MgGraphRequest { [CmdletBinding(SupportsShouldProcess)] param($Method, $Uri, $Body, $ContentType) }

    . "$PSScriptRoot/../../src/M365-Assess/Setup/Grant-M365AssessFabricAccess.ps1"

    $script:tenant = 'aaaaaaaa-0000-0000-0000-000000000001'
    $script:appId = '11111111-2222-3333-4444-555555555555'
    $script:groupId = 'bbbbbbbb-0000-0000-0000-000000000002'
    $script:otherGroup = [PSCustomObject]@{ graphId = 'cccccccc-0000-0000-0000-000000000003'; name = 'Data platform team' }
    $script:ourGroup = [PSCustomObject]@{ graphId = $script:groupId; name = 'M365-Assess Fabric readers' }

    function Get-Token {
        param([string]$Tid)
        $payload = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes("{`"tid`":`"$Tid`"}")).TrimEnd('=').Replace('+', '-').Replace('/', '_')
        "Bearer head.$payload.sign"
    }
}

AfterAll {
    'Connect-MgGraph', 'Disconnect-MgGraph', 'Get-MgContext', 'Invoke-MgGraphRequest' |
        ForEach-Object { Remove-Item -Path "Function:\$_" -ErrorAction SilentlyContinue }
}

Describe 'Grant-M365AssessFabricAccess' {
    BeforeEach {
        # The tenant as Fabric and Graph have it. Each test changes what it needs.
        $script:setting = [PSCustomObject]@{
            settingName = 'AllowServicePrincipalsUseReadAdminAPIs'; title = 'Read-only admin APIs'; enabled = $true
            canSpecifySecurityGroups = $true; delegateToCapacity = $false
            enabledSecurityGroups = @($script:otherGroup)
        }
        $script:groups = @()
        $script:memberOf = @()
        $script:assignments = @()
        $script:sent = [System.Collections.Generic.List[object]]::new()
        $script:graphWrites = [System.Collections.Generic.List[string]]::new()

        Mock Write-Host { }
        Mock Start-Sleep { }
        Mock Connect-MgGraph { }
        Mock Disconnect-MgGraph { }
        Mock Get-MgContext { [PSCustomObject]@{ TenantId = $script:tenant } }
        Mock Get-FabricAdminToken { Get-Token -Tid $script:tenant }
        Mock Invoke-RestMethod {
            if ($Method -eq 'POST') {
                $change = $Body | ConvertFrom-Json
                $script:sent.Add([PSCustomObject]@{ Uri = "$Uri"; Body = $change })
                $script:setting.enabled = $change.enabled
                $script:setting | Add-Member -Force -NotePropertyName enabledSecurityGroups -NotePropertyValue @($change.enabledSecurityGroups | Where-Object { $_ })
                return [PSCustomObject]@{ tenantSettings = @($script:setting) }
            }
            # The setting is on the second page.
            if ("$Uri" -notlike '*continuationToken=*') { return [PSCustomObject]@{ value = @([PSCustomObject]@{ settingName = 'PublishToWeb'; enabled = $true }); continuationToken = 'next' } }
            [PSCustomObject]@{ value = @($script:setting) }
        }
        Mock Invoke-MgGraphRequest {
            if ($Method -eq 'POST') {
                $script:graphWrites.Add("$Uri")
                if ("$Uri" -eq '/v1.0/groups') { return @{ id = $script:groupId } }
                return
            }
            switch -Wildcard ("$Uri") {
                '*/appRoleAssignments'        { return @{ value = $script:assignments } }
                '*/memberOf*'                 { return @{ value = $script:memberOf } }
                '/v1.0/servicePrincipals[?]*' { return @{ value = @(@{ id = 'sp-1'; displayName = 'Assessment app' }) } }
                '/v1.0/groups/*'              { return $script:groups[0] }
                '/v1.0/groups[?]*'            { return @{ value = $script:groups } }
            }
        }
        $script:params = @{ TenantId = $script:tenant; ClientId = $script:appId }
        $script:existing = @{ id = $script:groupId; displayName = 'M365-Assess Fabric readers'; securityEnabled = $true; groupTypes = @() }
    }

    It 'Creates the group, adds the app and keeps the groups that are on the setting' {
        $result = Grant-M365AssessFabricAccess @script:params -Force
        $result.Status | Should -Be 'Granted'
        $result.GroupId | Should -Be $script:groupId
        $script:graphWrites | Should -Be '/v1.0/groups', "/v1.0/groups/$($script:groupId)/members/`$ref"
        $script:sent.Count | Should -Be 1
        $script:sent[0].Uri | Should -Be 'https://api.fabric.microsoft.com/v1/admin/tenantsettings/AllowServicePrincipalsUseReadAdminAPIs/update'
        $script:sent[0].Body.enabled | Should -BeTrue
        $script:sent[0].Body.enabledSecurityGroups.graphId | Should -Be $script:otherGroup.graphId, $script:groupId
        $script:sent[0].Body.delegateToCapacity | Should -BeFalse
        Should -Invoke Disconnect-MgGraph -Times 1 -Exactly
    }

    It 'Turns the setting on for its own group only when it was off' {
        $script:setting.enabled = $false
        (Grant-M365AssessFabricAccess @script:params -Force).Status | Should -Be 'Granted'
        $script:sent[0].Body.enabled | Should -BeTrue
        @($script:sent[0].Body.enabledSecurityGroups.graphId) | Should -Be $script:groupId -Because 'groups left over from before must not get access again'
    }

    It 'Changes nothing when the setting is on for the whole organization' {
        $script:setting.enabledSecurityGroups = @()
        $result = Grant-M365AssessFabricAccess @script:params -Force
        $result.Status | Should -Be 'AlreadyGranted'
        $result.Detail | Should -Match 'whole organization'
        $script:sent.Count | Should -Be 0
        Should -Invoke Connect-MgGraph -Times 0 -Exactly
    }

    It 'Changes nothing when the app already has access' {
        $script:setting.enabledSecurityGroups = @($script:otherGroup, $script:ourGroup)
        $script:groups = @($script:existing)
        $script:memberOf = @(@{ id = $script:groupId })
        (Grant-M365AssessFabricAccess @script:params -Force).Status | Should -Be 'AlreadyGranted'
        $script:sent.Count + $script:graphWrites.Count | Should -Be 0
    }

    It 'Uses an existing group' {
        $script:groups = @($script:existing)
        $null = Grant-M365AssessFabricAccess @script:params -GroupId $script:groupId -Force
        $script:graphWrites | Should -Be "/v1.0/groups/$($script:groupId)/members/`$ref"
        $script:sent[0].Body.enabledSecurityGroups.Count | Should -Be 2
    }

    It 'Reads and changes nothing with -WhatIf' {
        $result = Grant-M365AssessFabricAccess @script:params -WhatIf
        $result.Status | Should -Be 'NotConfirmed'
        $script:sent.Count + $script:graphWrites.Count | Should -Be 0
        (Grant-M365AssessFabricAccess -TenantId $script:tenant -Remove -GroupId $script:otherGroup.graphId -WhatIf).Status | Should -Be 'NotConfirmed'
        $script:sent.Count | Should -Be 0
    }

    It 'Stops before any change when <Because>' -ForEach @(
        @{ Because = 'two groups have the name'; Message = '*2 groups named*'; Arrange = { $script:groups = @($script:existing, @{ id = 'x'; displayName = 'M365-Assess Fabric readers'; securityEnabled = $true }) } }
        @{ Because = 'the group is a Microsoft 365 group'; Message = '*not a security group*'; Arrange = { $script:existing.groupTypes = @('Unified'); $script:groups = @($script:existing) } }
        @{ Because = 'the setting excludes the group'; Message = '*excluded groups*'; Arrange = { $script:groups = @($script:existing); $script:setting | Add-Member excludedSecurityGroups @($script:ourGroup) } }
        @{ Because = 'the sign-ins are in different tenants'; Message = '*different tenants*'; Arrange = { Mock Get-MgContext { [PSCustomObject]@{ TenantId = 'dddddddd-0000-0000-0000-000000000004' } } } }
        @{ Because = 'the app is not in the tenant'; Message = '*not in this tenant*'; Arrange = { Mock Invoke-MgGraphRequest { @{ value = @() } } } }
        @{ Because = 'the account is not a Fabric administrator'; Message = '*Fabric Administrator role*'; Arrange = { Mock Invoke-RestMethod { throw 'Response status code does not indicate success: 403 (Forbidden).' } } }
        @{ Because = 'Fabric does not list the setting'; Message = '*did not list the setting*'; Arrange = { Mock Invoke-RestMethod { [PSCustomObject]@{ value = @() } } } }
    ) {
        . $Arrange
        { Grant-M365AssessFabricAccess @script:params -Force } | Should -Throw $Message
        $script:sent.Count + $script:graphWrites.Count | Should -Be 0
    }

    It 'Warns when the app holds Power BI permissions, which Fabric refuses' {
        $script:assignments = @(@{ resourceDisplayName = 'Power BI Service' }, @{ resourceDisplayName = 'Microsoft Graph' })
        $null = Grant-M365AssessFabricAccess @script:params -Force -WarningVariable warned -WarningAction SilentlyContinue
        "$warned" | Should -Match 'holds 1 application permission'
    }

    It 'Undoes it and keeps the other groups' {
        $script:setting.enabledSecurityGroups = @($script:otherGroup, $script:ourGroup)
        $result = Grant-M365AssessFabricAccess -TenantId $script:tenant -Remove -Force
        $result.Status | Should -Be 'Removed'
        $script:sent[0].Body.enabled | Should -BeTrue
        @($script:sent[0].Body.enabledSecurityGroups.graphId) | Should -Be $script:otherGroup.graphId
    }

    It 'Turns the setting off when it removes the last group' {
        $script:setting.enabledSecurityGroups = @($script:ourGroup)
        $null = Grant-M365AssessFabricAccess -TenantId $script:tenant -Remove -Force
        $script:sent[0].Body.enabled | Should -BeFalse -Because 'an empty list on a setting that is on means the whole organization'
    }

    It 'Has nothing to undo when the group is not on the setting' {
        (Grant-M365AssessFabricAccess -TenantId $script:tenant -Remove -Force).Status | Should -Be 'NotGranted'
        $script:sent.Count | Should -Be 0
    }
}
