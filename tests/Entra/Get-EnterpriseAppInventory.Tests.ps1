Describe 'Get-EnterpriseAppInventory' {
    BeforeAll {
        function Assert-GraphConnection { return $true }
        function Get-MgContext { }
        function Invoke-MgGraphRequest { }
        $script:collector = "$PSScriptRoot/../../src/M365-Assess/Entra/Get-EnterpriseAppInventory.ps1"
        $script:tenant = '11111111-1111-1111-1111-111111111111'
        $script:vendor = '22222222-2222-2222-2222-222222222222'
        $script:unlisted = '33333333-3333-3333-3333-333333333333'
        $script:lookalike = '44444444-4444-4444-4444-444444444444'
        # What Graph says about each publisher tenant. It answers 404 for one it can't find.
        $script:publishers = @{
            $script:vendor    = @{ displayName = 'Vendor Group'; defaultDomainName = 'Vendor-Group.example' }
            $script:unlisted  = @{ displayName = 'Microsoft Research'; defaultDomainName = 'research.microsoft.com' }
            $script:lookalike = @{ displayName = 'Microsoft Services'; defaultDomainName = 'microsoftservices.onmicrosoft.com' }
        }
        $script:graphApp = '00000003-0000-0000-c000-000000000000'
        $script:exchangeApp = '00000002-0000-0ff1-ce00-000000000000'

        # Each test starts from this tenant and replaces only what it needs.
        $script:pages = [ordered]@{
            'filter=appId in'               = @(
                @{ id = 'graph-sp'; appId = $script:graphApp; appRoles = @(@{ id = 'r-role'; value = 'RoleManagement.ReadWrite.Directory' }, @{ id = 'r-mail'; value = 'Mail.Send' }, @{ id = 'r-user'; value = 'User.Read.All' }) }
                @{ id = 'exo-sp'; appId = $script:exchangeApp; appRoles = @(@{ id = 'x-full'; value = 'full_access_as_app' }) }
                @{ id = 'spo-sp'; appId = '00000003-0000-0ff1-ce00-000000000000'; appRoles = @(@{ id = 's-user'; value = 'User.ReadWrite.All' }) }
            )
            'graph-sp/appRoleAssignedTo'    = @(
                @{ principalId = 'sp-vendor'; appRoleId = 'r-mail'; createdDateTime = '2024-03-05T09:00:00Z' }
                @{ principalId = 'sp-vendor'; appRoleId = 'r-user'; createdDateTime = '2023-11-02T08:30:00Z' }
                @{ principalId = 'sp-own'; appRoleId = 'r-role'; createdDateTime = '2025-01-01T00:00:00Z' }
            )
            'exo-sp/appRoleAssignedTo'      = @(@{ principalId = 'sp-backup'; appRoleId = 'x-full'; createdDateTime = '2022-06-01T00:00:00Z' })
            'spo-sp/appRoleAssignedTo'      = @(@{ principalId = 'sp-home'; appRoleId = 's-user'; createdDateTime = '2022-06-01T00:00:00Z' })
            'agentIdentity?$select=id,agentIdentityBlueprintId,createdByAppId,disabledByMicrosoftStatus&$expand=owners' = @(
                @{ id = 'sp-agent'; agentIdentityBlueprintId = 'app-vendor'; createdByAppId = 'app-ms'; disabledByMicrosoftStatus = $null; owners = @(
                        @{ '@odata.type' = '#microsoft.graph.user'; id = 'u-1'; displayName = 'Ana'; userPrincipalName = 'ana@contoso.com' }
                        @{ '@odata.type' = '#microsoft.graph.servicePrincipal'; id = 'sp-own'; displayName = 'Automation' }) }
                @{ id = 'sp-agent2'; agentIdentityBlueprintId = 'gone-blueprint'; createdByAppId = $null; disabledByMicrosoftStatus = 'DisabledDueToViolationOfServicesAgreement'; owners = @() }
            )
            'agentIdentity?$select=id,agentIdentityBlueprintId,createdByAppId,disabledByMicrosoftStatus&$expand=sponsors' = @(
                @{ id = 'sp-agent'; agentIdentityBlueprintId = 'app-vendor'; createdByAppId = 'app-ms'; disabledByMicrosoftStatus = $null; sponsors = @(
                        @{ '@odata.type' = '#microsoft.graph.group'; id = 'g-1'; displayName = 'Sales leads' }) }
                @{ id = 'sp-agent2'; agentIdentityBlueprintId = 'gone-blueprint'; createdByAppId = $null; disabledByMicrosoftStatus = 'DisabledDueToViolationOfServicesAgreement'; sponsors = @() }
            )
            '/v1.0/servicePrincipals?$select' = @(
                @{ id = 'sp-vendor'; appId = 'app-vendor'; displayName = 'Vendor Mailer'; appOwnerOrganizationId = $script:vendor; servicePrincipalType = 'Application'; accountEnabled = $true; createdDateTime = '2023-11-02T08:29:00Z'; verifiedPublisher = @{ displayName = 'Vendor Inc.' }; homepage = 'https://www.vendor.example/start'; replyUrls = @('https://login.vendor.co.uk/callback', 'https://vendor.azurewebsites.net/', 'http://localhost:8080', 'urn:ietf:wg:oauth:2.0:oob', 'https://10.0.0.4/', 'https://app.vendor.example/') }
                @{ id = 'sp-backup'; appId = 'app-backup'; displayName = 'Backup'; appOwnerOrganizationId = $script:vendor; servicePrincipalType = 'Application'; accountEnabled = $false; createdDateTime = '2022-06-01T00:00:00Z'; verifiedPublisher = @{ displayName = $null } }
                @{ id = 'sp-own'; appId = 'app-own'; displayName = 'Automation'; appOwnerOrganizationId = $script:tenant; servicePrincipalType = 'Application'; accountEnabled = $true; createdDateTime = '2025-01-01T00:00:00Z'; homepage = 'https://contoso.com' }
                @{ id = 'sp-sso'; appId = 'app-sso'; displayName = 'Single sign-on'; appOwnerOrganizationId = $script:vendor; servicePrincipalType = 'Application'; accountEnabled = $true }
                @{ id = 'sp-ms'; appId = 'app-ms'; displayName = 'Teams'; appOwnerOrganizationId = 'f8cdef31-a31e-4b4a-93e4-5f571e91255a'; servicePrincipalType = 'Application'; accountEnabled = $true }
                @{ id = 'sp-ms2'; appId = 'app-ms2'; displayName = 'Research tool'; appOwnerOrganizationId = $script:unlisted; servicePrincipalType = 'Application'; accountEnabled = $true; homepage = 'https://research.microsoft.com' }
                @{ id = 'sp-fake'; appId = 'app-fake'; displayName = 'Mail helper'; appOwnerOrganizationId = $script:lookalike; servicePrincipalType = 'Application'; accountEnabled = $true; homepage = 'https://notmicrosoft.com'; replyUrls = @('https://global.consent.azure-apim.net/redirect', 'https://oauth.pstmn.io/v1/callback', 'https://demo.trycloudflare.com/', 'https://login.microsoftservices.onmicrosoft.com/') }
                @{ id = 'sp-home'; appId = 'app-home'; displayName = 'Hobby tool'; appOwnerOrganizationId = '9188040d-6c67-4c5b-b112-36a304b66dad'; servicePrincipalType = 'Application'; accountEnabled = $true; homepage = 'https://hobby.example' }
                @{ id = 'sp-mi'; appId = 'app-mi'; displayName = 'Function app'; servicePrincipalType = 'ManagedIdentity'; accountEnabled = $true }
                @{ id = 'sp-agent'; appId = 'app-agent'; displayName = 'Helper agent'; servicePrincipalType = 'ServiceIdentity'; accountEnabled = $true }
                @{ id = 'sp-agent2'; appId = 'app-agent2'; displayName = 'Old agent'; servicePrincipalType = 'ServiceIdentity'; accountEnabled = $false }
            )
            '/v1.0/organization'            = @(@{ id = $script:tenant })
            'servicePrincipalSignInActivities' = @(@{ appId = 'app-vendor'; lastSignInActivity = @{ lastSignInDateTime = '2026-12-01T12:00:00Z' } })
            'oauth2PermissionGrants'        = @(
                @{ clientId = 'sp-sso'; consentType = 'AllPrincipals'; scope = 'User.Read openid User.Read' }
                @{ clientId = 'sp-sso'; consentType = 'Principal'; principalId = 'u-1'; scope = 'Mail.Read' }
                @{ clientId = 'sp-sso'; consentType = 'Principal'; principalId = 'u-2'; scope = 'Mail.Read' }
            )
            'roleDefinitions'               = @(@{ id = 'd-reader'; displayName = 'Global Reader' }, @{ id = 'd-exo'; displayName = 'Exchange Administrator' })
            'roleAssignments'               = @(@{ principalId = 'sp-own'; roleDefinitionId = 'd-reader' }, @{ principalId = 'sp-own'; roleDefinitionId = 'd-exo' }, @{ principalId = 'sp-mi'; roleDefinitionId = 'd-hidden' }, @{ principalId = 'a-user'; roleDefinitionId = 'd-other' })
        }

        function Invoke-Collector {
            param([string]$Deny = '^$', [hashtable]$SignedInAs = @{ Environment = 'Global'; AuthType = 'AppOnly'; ClientId = 'app-own' })
            $script:deny = $Deny
            $script:session = $SignedInAs
            $script:lookupStatus = 404
            $script:uris = [System.Collections.Generic.List[string]]::new()
            Mock Get-MgContext { [PSCustomObject]$script:session }
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri, $Body)
                $script:uris.Add($Uri)
                if ($Uri -match $script:deny) { throw 'Forbidden (403)' }
                if ($Uri.EndsWith('$batch')) {
                    return @{ responses = @(foreach ($request in ($Body | ConvertFrom-Json).requests) {
                        $publisher = $script:publishers[$request.id]
                        if ($publisher) { @{ id = $request.id; status = 200; body = $publisher } } else { @{ id = $request.id; status = $script:lookupStatus } }
                    }) }
                }
                if ($Uri.Contains('roleDefinitions/')) { return @{ id = 'd-hidden'; displayName = 'AdHoc License Administrator' } }
                foreach ($part in $script:pages.Keys) {
                    if (-not $Uri.Contains($part)) { continue }
                    # Like Graph, return the created date of an app only when it was asked for.
                    return @{ value = @($script:pages[$part] | ForEach-Object {
                        $item = $_.Clone()
                        if ($Uri.Contains('$select=') -and -not $Uri.Contains('createdDateTime')) { $item.Remove('createdDateTime') }
                        $item
                    }) }
                }
                throw "Unexpected request: $Uri"
            }
            $script:warnings = @()
            $script:order = [System.Collections.Generic.List[string]]::new()
            $byApp = @{}
            foreach ($row in @(. $script:collector 3>&1)) {
                if ($row -is [System.Management.Automation.WarningRecord]) { $script:warnings += $row.Message } else { $byApp[$row.AppId] = $row; $script:order.Add($row.Origin) }
            }
            return $byApp
        }
    }

    Context 'when every source is readable' {
        BeforeAll { $script:apps = Invoke-Collector }

        It 'Writes one row per app without a warning' {
            $script:apps.Count | Should -Be 11
            $script:warnings | Should -BeNullOrEmpty
        }

        It 'Says who publishes each app' {
            $script:apps['app-vendor'].Origin | Should -Be 'Outside publisher'
            $script:apps['app-vendor'].PublisherTenantId | Should -Be $script:vendor
            $script:apps['app-vendor'].VerifiedPublisher | Should -Be 'Vendor Inc.'
            $script:apps['app-backup'].VerifiedPublisher | Should -BeNullOrEmpty
            $script:apps['app-own'].Origin | Should -Be 'This tenant'
            $script:apps['app-ms'].Origin | Should -Be 'Microsoft'
            $script:apps['app-mi'].Origin | Should -Be 'Managed identity'
            $script:apps['app-agent'].Origin | Should -Be 'Agent identity'
        }

        It 'Names each publisher from its tenant and knows Microsoft by its domain, not its name' {
            $script:apps['app-vendor'].PublisherName | Should -Be 'Vendor Group'
            $script:apps['app-ms2'].Origin | Should -Be 'Microsoft' -Because 'only Microsoft can verify a subdomain of microsoft.com'
            $script:apps['app-ms2'].Domains | Should -BeNullOrEmpty
            $script:apps['app-fake'].Origin | Should -Be 'Outside publisher' -Because 'anyone can choose that display name and onmicrosoft.com prefix'
            $script:apps['app-own'].PublisherName | Should -BeNullOrEmpty
            $script:apps['app-home'].Origin | Should -Be 'Outside publisher' -Because 'anyone can register an app with a personal account'
            $script:apps['app-home'].PublisherName | Should -Be 'Personal Microsoft account'
            $script:apps['app-home'].Domains | Should -Be 'hobby.example'
            @($script:uris | Where-Object { $_ -like '*$batch' }).Count | Should -Be 1
        }

        It 'Lists outside publishers first and Microsoft last' {
            $script:order[0] | Should -Be 'Outside publisher'
            $script:order[-1] | Should -Be 'Microsoft'
        }

        It 'Names the publisher domains of outside apps, without shared hosting or local addresses' {
            $script:apps['app-vendor'].Domains | Should -Be 'vendor-group.example; vendor.co.uk; vendor.example'
            $script:apps['app-sso'].Domains | Should -Be 'vendor-group.example'
            $script:apps['app-fake'].Domains | Should -Be 'microsoftservices.onmicrosoft.com; notmicrosoft.com'
            $script:apps['app-own'].Domains | Should -BeNullOrEmpty -Because 'the tenant is not an outside party'
        }

        It 'Dates the app from its creation and its oldest permission' {
            $script:apps['app-vendor'].CreatedDateTime | Should -Be '2023-11-02T08:29:00Z'
            $script:apps['app-vendor'].FirstGrantDateTime | Should -Be '2023-11-02T08:30:00Z'
            $script:apps['app-sso'].FirstGrantDateTime | Should -BeNullOrEmpty -Because 'Graph records no date for delegated consent'
        }

        It 'Summarizes the highest permission tier' {
            $script:apps['app-own'].PermissionTier | Should -Be 'Tier 0'
            $script:apps['app-vendor'].PermissionTier | Should -Be 'Tier 1'
            $script:apps['app-sso'].PermissionTier | Should -Be 'Delegated only'
            $script:apps['app-ms'].PermissionTier | Should -Be 'None'
        }

        It 'Includes permissions on the Exchange interface and names it' {
            $script:apps['app-backup'].PermissionTier | Should -Be 'Tier 1'
            $script:apps['app-backup'].ApplicationPermissions | Should -Be 'full_access_as_app (Exchange Online)'
        }

        It 'Does not take a SharePoint permission for the Graph permission of the same name' {
            $script:apps['app-home'].ApplicationPermissions | Should -Be 'User.ReadWrite.All (SharePoint Online)'
            $script:apps['app-home'].PermissionTier | Should -Be 'Other' -Because 'in SharePoint it only reaches user profiles'
        }

        It 'Separates consent for everyone from consent by single users' {
            $script:apps['app-sso'].DelegatedPermissions | Should -Be 'openid; User.Read'
            $script:apps['app-sso'].UserConsents | Should -Be 2
            $script:apps['app-sso'].UserConsentPermissions | Should -Be 'Mail.Read'
        }

        It 'Lists directory roles by name' {
            $script:apps['app-own'].DirectoryRoles | Should -Be 'Exchange Administrator; Global Reader'
            $script:apps['app-vendor'].DirectoryRoles | Should -BeNullOrEmpty
            $script:apps['app-mi'].DirectoryRoles | Should -Be 'AdHoc License Administrator' -Because 'Graph leaves some roles out of its list'
            @($script:uris | Where-Object { $_ -like '*roleDefinitions/*' }).Count | Should -Be 1 -Because 'roles held only by users need no name here'
        }

        It 'Keeps "never signed in" apart from "not read"' {
            $script:apps['app-vendor'].LastSignInDateTime | Should -Be '2026-12-01T12:00:00Z'
            $script:apps['app-backup'].LastSignInDateTime | Should -BeNullOrEmpty
            $script:apps['app-backup'].SignInDataStatus | Should -Be 'Available'
        }

        It 'Says where an AI agent comes from and who is responsible for it (#1484)' {
            $agent = $script:apps['app-agent']
            $agent.AgentBlueprint | Should -Be 'Vendor Mailer'
            $agent.AgentBlueprintOrigin | Should -Be 'Outside publisher'
            $agent.AgentBlueprintAccess | Should -Be 'Mail.Send; User.Read.All' -Because 'an agent can inherit what its blueprint holds'
            $agent.ApplicationPermissions | Should -BeNullOrEmpty -Because 'the agent itself was given nothing'
            $agent.AgentCreatedBy | Should -Be 'Teams'
            $agent.AgentOwners | Should -Be 'ana@contoso.com; Automation (app)'
            $agent.AgentSponsors | Should -Be 'Sales leads (group)'
            $agent.AgentDataStatus | Should -Be 'Available'
        }

        It 'Keeps the ID of a blueprint that is not in the tenant' {
            $agent = $script:apps['app-agent2']
            $agent.AgentBlueprint | Should -Be 'gone-blueprint'
            $agent.AgentBlueprintOrigin | Should -BeNullOrEmpty
            $agent.AgentCreatedBy | Should -BeNullOrEmpty
            $agent.AgentOwners | Should -BeNullOrEmpty
            $agent.AgentMicrosoftStatus | Should -Be 'DisabledDueToViolationOfServicesAgreement'
        }

        It 'Leaves the agent columns blank for other apps' {
            $script:apps['app-vendor'].AgentBlueprint | Should -BeNullOrEmpty
            $script:apps['app-vendor'].AgentDataStatus | Should -BeNullOrEmpty
        }

        It 'Marks the app this assessment signs in with' {
            $script:apps['app-own'].IsAssessmentApp | Should -BeTrue
            $script:apps['app-vendor'].IsAssessmentApp | Should -BeFalse
        }
    }

    Context 'when a source is not readable' {
        It 'Keeps the inventory when Graph refuses the created date' {
            $apps = Invoke-Collector -Deny 'createdDateTime'
            $apps.Count | Should -Be 11
            $apps['app-vendor'].CreatedDateTime | Should -BeNullOrEmpty
            $script:warnings | Should -BeNullOrEmpty -Because 'the property is not in the Graph reference, so losing it is not a collection problem'
        }

        It 'Keeps the app addresses and gives no warning when the publisher lookup is refused' {
            $apps = Invoke-Collector -Deny '\$batch'
            $apps['app-vendor'].Domains | Should -Be 'vendor.co.uk; vendor.example'
            $apps['app-vendor'].PublisherName | Should -BeNullOrEmpty
            $apps['app-vendor'].Origin | Should -Be 'Outside publisher'
            $script:warnings | Should -BeNullOrEmpty -Because 'every row still carries the publisher tenant ID'
        }

        It 'Keeps the agents and warns once when their owners are not readable' {
            $apps = Invoke-Collector -Deny 'agentIdentity'
            $apps['app-agent'].Origin | Should -Be 'Agent identity'
            $apps['app-agent'].AgentDataStatus | Should -Be 'Unavailable'
            @($script:warnings).Count | Should -Be 1
            $script:warnings | Should -Match 'Could not read who is responsible for the AI agents'
        }

        It 'Does not call "no sponsor" when only the sponsors are not readable' {
            $apps = Invoke-Collector -Deny 'expand=sponsors'
            $apps['app-agent'].AgentBlueprint | Should -Be 'Vendor Mailer'
            $apps['app-agent'].AgentDataStatus | Should -Be 'Unavailable'
        }

        It 'Does not ask for agents in a tenant without them' {
            $saved = $script:pages['/v1.0/servicePrincipals?$select']
            $script:pages['/v1.0/servicePrincipals?$select'] = @($saved | Where-Object { $_.servicePrincipalType -ne 'ServiceIdentity' })
            try { $null = Invoke-Collector }
            finally { $script:pages['/v1.0/servicePrincipals?$select'] = $saved }
            @($script:uris | Where-Object { $_ -like '*agentIdentity*' }).Count | Should -Be 0
        }

        It 'Leaves the permission tier blank instead of None' {
            $apps = Invoke-Collector -Deny 'appRoleAssignedTo'
            $apps['app-own'].PermissionTier | Should -BeNullOrEmpty
            ($script:warnings -join ' ') | Should -Match 'Could not read application permissions'
        }

        It 'Leaves delegated columns blank instead of zero' {
            $apps = Invoke-Collector -Deny 'oauth2PermissionGrants'
            $apps['app-sso'].UserConsents | Should -BeNullOrEmpty
            $apps['app-sso'].PermissionTier | Should -BeNullOrEmpty
            $apps['app-vendor'].PermissionTier | Should -Be 'Tier 1'
        }

        It 'Marks sign-in data unavailable and warns' {
            $apps = Invoke-Collector -Deny 'SignInActivities'
            $apps['app-vendor'].SignInDataStatus | Should -Be 'Unavailable'
            ($script:warnings -join ' ') | Should -Match 'Could not read app sign-in activity'
        }

        It 'Does not warn about sign-in data in a cloud that has no such report' {
            $apps = Invoke-Collector -Deny 'SignInActivities' -SignedInAs @{ Environment = 'USGov'; AuthType = 'Delegated' }
            $apps['app-vendor'].SignInDataStatus | Should -Be 'Unavailable'
            $script:warnings | Should -BeNullOrEmpty
        }

        It 'Does not call an app an outside app when the tenant ID is unknown' {
            $apps = Invoke-Collector -Deny '/v1.0/organization'
            $apps['app-vendor'].Origin | Should -Be 'Unknown'
            $apps['app-ms'].Origin | Should -Be 'Microsoft'
        }

        It 'Reports an error when the apps themselves are not readable' {
            { Invoke-Collector -Deny '/v1.0/servicePrincipals\?\$select' } | Should -Throw '*Failed to retrieve enterprise applications*'
        }
    }
}
