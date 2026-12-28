BeforeAll {
    # Keep the permission tests offline, including hosts with a signed-in SDK.
    function Get-MgContext { throw 'Unexpected Graph context lookup' }
    function Get-MgServicePrincipal { param($Filter, $Top, $Property) throw 'Unexpected service principal lookup' }
    function Get-MgServicePrincipalAppRoleAssignment { param($ServicePrincipalId, [switch]$All) throw 'Unexpected grant lookup' }
    function Invoke-MgGraphRequest { param($Method, $Uri) throw 'Unexpected Graph request' }

    function global:Write-AssessmentLog {
        param(
            [string]$Level,
            [string]$Message,
            [string]$Section
        )
        # Capture calls for assertion
        $global:AssessmentLogCalls += @([PSCustomObject]@{ Level = $Level; Message = $Message; Section = $Section })
    }

    . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/Test-GraphPermissions.ps1"
}

AfterAll {
    Remove-Item Function:\Write-AssessmentLog -ErrorAction SilentlyContinue
    Remove-Variable -Name AssessmentLogCalls -Scope Global -ErrorAction SilentlyContinue
}

Describe 'Test-GraphPermissions' {
    BeforeEach {
        $global:AssessmentLogCalls = @()
    }

    Context 'when all required scopes are granted' {
        BeforeAll {
            $sectionScopeMap = @{
                Identity = @('User.Read.All', 'Directory.Read.All')
                Email    = @('MailboxSettings.Read')
            }
            $activeSections   = @('Identity', 'Email')
            $requiredScopes   = @('User.Read.All', 'Directory.Read.All', 'MailboxSettings.Read')
        }

        BeforeEach {
            Mock Get-MgContext {
                return [PSCustomObject]@{
                    Scopes = @('User.Read.All', 'Directory.Read.All', 'MailboxSettings.Read', 'openid', 'profile')
                }
            }
        }

        It 'should complete without error' {
            { Test-GraphPermissions -RequiredScopes $requiredScopes -SectionScopeMap $sectionScopeMap -ActiveSections $activeSections } | Should -Not -Throw
        }

        It 'should log an INFO message when all scopes are granted' {
            Test-GraphPermissions -RequiredScopes $requiredScopes -SectionScopeMap $sectionScopeMap -ActiveSections $activeSections
            $infoLogs = @($global:AssessmentLogCalls | Where-Object { $_.Level -eq 'INFO' })
            $infoLogs.Count | Should -BeGreaterOrEqual 1
        }

        It 'should not log any WARN messages' {
            Test-GraphPermissions -RequiredScopes $requiredScopes -SectionScopeMap $sectionScopeMap -ActiveSections $activeSections
            $warnLogs = @($global:AssessmentLogCalls | Where-Object { $_.Level -eq 'WARN' -and $_.Message -match 'Missing' })
            $warnLogs.Count | Should -Be 0
        }
    }

    Context 'when a required scope is missing' {
        BeforeAll {
            $sectionScopeMap = @{
                Identity = @('User.Read.All', 'AuditLog.Read.All')
                Email    = @('MailboxSettings.Read')
            }
            $activeSections   = @('Identity', 'Email')
            $requiredScopes   = @('User.Read.All', 'AuditLog.Read.All', 'MailboxSettings.Read')
        }

        BeforeEach {
            Mock Get-MgContext {
                return [PSCustomObject]@{
                    # AuditLog.Read.All is NOT in the granted scopes
                    Scopes = @('User.Read.All', 'MailboxSettings.Read', 'openid')
                }
            }
        }

        It 'should log a WARN message about missing scopes' {
            Test-GraphPermissions -RequiredScopes $requiredScopes -SectionScopeMap $sectionScopeMap -ActiveSections $activeSections
            $warnLogs = @($global:AssessmentLogCalls | Where-Object { $_.Level -eq 'WARN' })
            $warnLogs.Count | Should -BeGreaterOrEqual 1
        }

        It 'should identify the missing scope in the warning message' {
            Test-GraphPermissions -RequiredScopes $requiredScopes -SectionScopeMap $sectionScopeMap -ActiveSections $activeSections
            $warnLog = $global:AssessmentLogCalls | Where-Object { $_.Level -eq 'WARN' -and $_.Message -match 'Missing' }
            $warnLog.Message | Should -Match 'auditlog.read.all'
        }
    }

    Context 'when an app-only token lists its app roles as scopes' {
        BeforeEach {
            Mock Get-MgContext {
                return [PSCustomObject]@{
                    AuthType = 'AppOnly'
                    Scopes   = @('User.Read.All', 'MailboxSettings.Read')
                }
            }
            $script:folder = Join-Path $TestDrive 'Assessment_apponly'
            New-Item -Path $script:folder -ItemType Directory -Force | Out-Null
        }

        It 'labels the permission deficits file AppOnly, not Delegated' {
            $params = @{
                RequiredScopes  = @('User.Read.All', 'AuditLog.Read.All', 'MailboxSettings.Read')
                SectionScopeMap = @{ Identity = @('User.Read.All', 'AuditLog.Read.All'); Email = @('MailboxSettings.Read') }
                ActiveSections  = @('Identity', 'Email')
                OutputFolder    = $script:folder
            }
            Test-GraphPermissions @params
            $payload = Get-Content -Path (Join-Path $script:folder '_PermissionDeficits.json') -Raw | ConvertFrom-Json
            $payload.authMode | Should -Be 'AppOnly'
        }
    }

    Context 'when Graph context is not available' {
        BeforeEach {
            Mock Get-MgContext { return $null }
        }

        It 'should not throw' {
            {
                Test-GraphPermissions `
                    -RequiredScopes @('User.Read.All') `
                    -SectionScopeMap @{ Identity = @('User.Read.All') } `
                    -ActiveSections @('Identity')
            } | Should -Not -Throw
        }

        It 'should log a WARN about context not available' {
            Test-GraphPermissions `
                -RequiredScopes @('User.Read.All') `
                -SectionScopeMap @{ Identity = @('User.Read.All') } `
                -ActiveSections @('Identity')
            $warnLog = $global:AssessmentLogCalls | Where-Object { $_.Level -eq 'WARN' }
            $warnLog | Should -Not -BeNullOrEmpty
        }
    }

    Context 'when app-only auth context returns .default scope (B2 #773)' {
        BeforeEach {
            Mock Get-MgContext {
                return [PSCustomObject]@{
                    Scopes   = @('.default')
                    ClientId = 'fake-client-id'
                }
            }
        }

        It 'should hand off to app-role validation and not throw' {
            # An unavailable service principal lookup should produce a warning.
            {
                Test-GraphPermissions `
                    -RequiredScopes @('User.Read.All') `
                    -SectionScopeMap @{ Identity = @('User.Read.All') } `
                    -ActiveSections @('Identity')
            } | Should -Not -Throw
        }

        It 'should emit a structured WARN when the validator cannot verify (no app-role data)' {
            # AC: "If full validation can't be done, emit a structured warning, not silence"
            Test-GraphPermissions `
                -RequiredScopes @('User.Read.All') `
                -SectionScopeMap @{ Identity = @('User.Read.All') } `
                -ActiveSections @('Identity')
            $warnLog = $global:AssessmentLogCalls | Where-Object { $_.Level -eq 'WARN' -and $_.Message -match 'could not be performed|not found|not in context' }
            $warnLog | Should -Not -BeNullOrEmpty
        }
    }

    Context 'Test-GraphAppRolePermissions -- happy path' {
        BeforeAll {
            $graphAppRoles = @(
                [pscustomobject]@{ Id = [guid]'11111111-1111-1111-1111-111111111111'; Value = 'User.Read.All' }
                [pscustomobject]@{ Id = [guid]'22222222-2222-2222-2222-222222222222'; Value = 'AuditLog.Read.All' }
                [pscustomobject]@{ Id = [guid]'33333333-3333-3333-3333-333333333333'; Value = 'Organization.Read.All' }
            )
            $script:appRoles = $graphAppRoles
        }

        BeforeEach {
            Mock Get-MgServicePrincipal {
                # First call: lookup of the running app's SP
                # Second call: lookup of Microsoft Graph SP
                if ($Filter -match "appId eq '00000003-0000-0000-c000-000000000000'") {
                    return [pscustomobject]@{ Id = 'graph-sp-id'; AppRoles = $script:appRoles }
                }
                return [pscustomobject]@{ Id = 'running-sp-id' }
            }
            Mock Get-MgServicePrincipalAppRoleAssignment {
                return @(
                    [pscustomobject]@{ ResourceId = 'graph-sp-id'; AppRoleId = $script:appRoles[0].Id }
                    [pscustomobject]@{ ResourceId = 'graph-sp-id'; AppRoleId = $script:appRoles[1].Id }
                    [pscustomobject]@{ ResourceId = 'graph-sp-id'; AppRoleId = $script:appRoles[2].Id }
                )
            }
        }

        It 'should log INFO when all required roles are granted' {
            # 'Licensing' section only requires Organization.Read.All + User.Read.All,
            # both of which our mock grants. (Tenant requires more roles than our
            # minimal fixture covers, so we use Licensing here.)
            $context = [pscustomobject]@{ ClientId = 'fake-client'; Scopes = @('.default') }
            Test-GraphAppRolePermissions -Context $context -ActiveSections @('Licensing')
            $infoLog = $global:AssessmentLogCalls | Where-Object { $_.Level -eq 'INFO' -and $_.Message -match 'app-role validation passed' }
            $infoLog | Should -Not -BeNullOrEmpty
        }

        It 'should log WARN when a required role is missing' {
            # Mock the assignment list to omit one of the granted roles
            Mock Get-MgServicePrincipalAppRoleAssignment {
                return @(
                    [pscustomobject]@{ ResourceId = 'graph-sp-id'; AppRoleId = $script:appRoles[0].Id }
                    # AuditLog.Read.All NOT granted
                )
            }
            $context = [pscustomobject]@{ ClientId = 'fake-client'; Scopes = @('.default') }
            Test-GraphAppRolePermissions -Context $context -ActiveSections @('Identity')
            $warnLog = $global:AssessmentLogCalls | Where-Object { $_.Level -eq 'WARN' -and $_.Message -match 'Missing Graph app roles' }
            $warnLog | Should -Not -BeNullOrEmpty
            $warnLog.Message | Should -Match 'AuditLog.Read.All'
        }
    }

    Context 'Test-GraphAppRolePermissions -- failure paths' {
        It 'should emit a WARN when ClientId is missing from context' {
            $context = [pscustomobject]@{ Scopes = @('.default') }  # no ClientId
            Test-GraphAppRolePermissions -Context $context -ActiveSections @('Identity')
            $warnLog = $global:AssessmentLogCalls | Where-Object { $_.Level -eq 'WARN' -and $_.Message -match 'ClientId missing' }
            $warnLog | Should -Not -BeNullOrEmpty
        }

        It 'should emit a structured WARN when SP lookup throws' {
            Mock Get-MgServicePrincipal { throw 'Insufficient permissions to read service principal' }
            $context = [pscustomobject]@{ ClientId = 'fake-client'; Scopes = @('.default') }
            Test-GraphAppRolePermissions -Context $context -ActiveSections @('Identity')
            $warnLog = $global:AssessmentLogCalls | Where-Object { $_.Level -eq 'WARN' -and $_.Message -match 'could not be performed' }
            $warnLog | Should -Not -BeNullOrEmpty
        }
    }

    Context 'when context has empty scopes array' {
        BeforeEach {
            Mock Get-MgContext {
                return [PSCustomObject]@{
                    Scopes = @()
                }
            }
        }

        It 'should skip validation without throwing' {
            {
                Test-GraphPermissions `
                    -RequiredScopes @('User.Read.All') `
                    -SectionScopeMap @{ Identity = @('User.Read.All') } `
                    -ActiveSections @('Identity')
            } | Should -Not -Throw
        }
    }

    Context 'when SectionScopeMap correctly maps missing scope to affected section' {
        BeforeEach {
            Mock Get-MgContext {
                return [PSCustomObject]@{
                    Scopes = @('User.Read.All')
                    # AuditLog.Read.All is missing
                }
            }
        }

        It 'should identify Identity as affected section when AuditLog.Read.All is missing' {
            $sectionScopeMap = @{
                Identity = @('User.Read.All', 'AuditLog.Read.All')
            }
            Test-GraphPermissions `
                -RequiredScopes @('User.Read.All', 'AuditLog.Read.All') `
                -SectionScopeMap $sectionScopeMap `
                -ActiveSections @('Identity')

            $warnLog = $global:AssessmentLogCalls | Where-Object { $_.Level -eq 'WARN' -and $_.Message -match 'auditlog' }
            $warnLog | Should -Not -BeNullOrEmpty
        }
    }
}

Describe 'Test-AssessmentAppDirectoryRoles' {
    BeforeAll {
        $script:appOnlyContext = [PSCustomObject]@{ AuthType = 'AppOnly'; ClientId = 'assessor-app-id'; Scopes = @('User.Read.All') }
        $script:globalReader   = 'f2ef992c-3afb-46b9-b7cf-a126ee74c451'
        $script:securityReader = '5d6b6bb7-de71-4623-b4af-96380a352509'
        $script:globalAdmin    = '62e90394-69f5-4237-9190-012177145e10'
    }

    BeforeEach {
        $global:AssessmentLogCalls = @()
        $script:assignedRoles = @()
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*servicePrincipals(appId=*') { return @{ id = 'assessor-sp-id' } }
            if ($Uri -like '*roleAssignments*') {
                return @{ value = @($script:assignedRoles | ForEach-Object { @{ roleDefinitionId = $_; directoryScopeId = '/' } }) }
            }
            return @{}
        }
    }

    It 'warns per section when consent was granted but no roles are assigned' {
        $result = Test-AssessmentAppDirectoryRoles -Context $script:appOnlyContext -ActiveSections @('Identity', 'Email', 'Security')
        $result.MissingRoles | Should -Be @('Global Reader', 'Security Reader')
        $result.AffectedSections | Should -Contain 'Email'
        $result.AffectedSections | Should -Not -Contain 'Identity'
        $warn = $global:AssessmentLogCalls | Where-Object { $_.Level -eq 'WARN' -and $_.Message -match 'missing Entra role' }
        $warn | Should -Not -BeNullOrEmpty
    }

    It 'passes when Global Reader and Security Reader are assigned' {
        $script:assignedRoles = @($script:globalReader, $script:securityReader)
        $result = Test-AssessmentAppDirectoryRoles -Context $script:appOnlyContext -ActiveSections @('Email', 'Security')
        $result.MissingRoles.Count | Should -Be 0
        $global:AssessmentLogCalls | Where-Object { $_.Level -eq 'INFO' -and $_.Message -match 'required Entra read roles' } | Should -Not -BeNullOrEmpty
    }

    It 'treats Global Administrator as covering both read roles' {
        $script:assignedRoles = @($script:globalAdmin)
        $result = Test-AssessmentAppDirectoryRoles -Context $script:appOnlyContext -ActiveSections @('Email', 'Security')
        $result.MissingRoles.Count | Should -Be 0
    }

    It 'ignores a role scoped to an administrative unit' {
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*servicePrincipals(appId=*') { return @{ id = 'assessor-sp-id' } }
            return @{ value = @(@{ roleDefinitionId = $script:globalReader; directoryScopeId = '/administrativeUnits/au-1' }) }
        }
        $result = Test-AssessmentAppDirectoryRoles -Context $script:appOnlyContext -ActiveSections @('Email')
        $result.MissingRoles | Should -Contain 'Global Reader'
    }

    It 'does not warn when no selected section needs the roles' {
        $result = Test-AssessmentAppDirectoryRoles -Context $script:appOnlyContext -ActiveSections @('Identity', 'Tenant')
        $result.MissingRoles.Count | Should -Be 0
    }

    It 'warns and continues when the role assignments cannot be read' {
        Mock Invoke-MgGraphRequest { throw 'Forbidden' }
        { Test-AssessmentAppDirectoryRoles -Context $script:appOnlyContext -ActiveSections @('Email') } | Should -Not -Throw
        $global:AssessmentLogCalls | Where-Object { $_.Level -eq 'WARN' -and $_.Message -match 'could not be performed' } | Should -Not -BeNullOrEmpty
    }

    It 'lists each needed role with its sections for the report' {
        $script:assignedRoles = @($script:securityReader)
        $result = Test-AssessmentAppDirectoryRoles -Context $script:appOnlyContext -ActiveSections @('Identity', 'Email', 'Security')
        $result.Roles.Count | Should -Be 2
        $gr = $result.Roles | Where-Object Name -eq 'Global Reader'
        $gr.Assigned | Should -BeFalse
        $gr.Sections | Should -Be @('Email', 'Security')
        ($result.Roles | Where-Object Name -eq 'Security Reader').Assigned | Should -BeTrue
    }

    It 'marks roles as not verified when the assignments cannot be read' {
        Mock Invoke-MgGraphRequest { throw 'Forbidden' }
        $result = Test-AssessmentAppDirectoryRoles -Context $script:appOnlyContext -ActiveSections @('Email')
        $result.Checked | Should -BeFalse
        $result.Roles.Count | Should -Be 1
        $result.Roles[0].Assigned | Should -BeNullOrEmpty
    }

    It 'records missing roles in the deficit file so the section shows a deficit' {
        Mock Get-MgContext { return $script:appOnlyContext }
        $folder = Join-Path $TestDrive 'roles-deficit'
        New-Item -Path $folder -ItemType Directory -Force | Out-Null
        Test-GraphPermissions -RequiredScopes @('User.Read.All') -SectionScopeMap @{ Email = @(); Identity = @('User.Read.All') } `
            -ActiveSections @('Identity', 'Email') -OutputFolder $folder
        $payload = Get-Content (Join-Path $folder '_PermissionDeficits.json') -Raw | ConvertFrom-Json
        $payload.missing | Should -BeNullOrEmpty
        $payload.directoryRoles.checked | Should -BeTrue
        $payload.sections.Email.roles.missing | Should -Contain 'Global Reader'
        $payload.sections.Email.ok | Should -BeFalse
        $payload.sections.Identity.ok | Should -BeTrue
    }

    It 'runs from Test-GraphPermissions for app-only tokens and still completes the scope check' {
        Mock Get-MgContext { return $script:appOnlyContext }
        Test-GraphPermissions -RequiredScopes @('User.Read.All') -SectionScopeMap @{ Email = @(); Identity = @('User.Read.All') } -ActiveSections @('Identity', 'Email')
        $global:AssessmentLogCalls | Where-Object { $_.Message -match 'missing Entra role' } | Should -Not -BeNullOrEmpty
        $global:AssessmentLogCalls | Where-Object { $_.Message -match 'Graph scope validation passed' } | Should -Not -BeNullOrEmpty
    }
}


Describe 'App-only permission preflight across services' {
    BeforeAll {
        $script:exoId = 'dc50a0fb-09a3-484d-be87-e023b12c6440'
        $script:ippsId = '455e5cd2-84e8-4751-8344-5672145dfa17'
        function Read-PreflightResult {
            Get-Content -LiteralPath (Join-Path $TestDrive '_PermissionDeficits.json') -Raw | ConvertFrom-Json
        }
    }
    BeforeEach {
        $global:AssessmentLogCalls = @()
        $script:params = @{
            ActiveSections = @('Email', 'Security', 'Identity')
            RequiredScopes = @('User.Read.All', 'CopilotPolicySettings.Read')
            SectionScopeMap = @{ Identity = @('User.Read.All', 'CopilotPolicySettings.Read'); Security = @(); Email = @() }
            OutputFolder = $TestDrive
        }
        $script:context = [pscustomobject]@{ ClientId = 'assessment'; AuthType = 'AppOnly'; Environment = 'USGov'; Scopes = @('User.Read.All') }
        $script:assignments = @(
            @{ ResourceId = 'graph'; AppRoleId = 'user' }
            @{ ResourceId = 'exo'; AppRoleId = $script:exoId }
            @{ ResourceId = 'ipps'; AppRoleId = $script:ippsId }
        )
        $script:readers = @(
            @{ roleDefinitionId = 'f2ef992c-3afb-46b9-b7cf-a126ee74c451'; directoryScopeId = '/' }
            @{ roleDefinitionId = '5d6b6bb7-de71-4623-b4af-96380a352509'; directoryScopeId = '/' }
        )
        Mock Get-MgContext { $script:context }
        Mock Invoke-MgGraphRequest {
            if ($Uri -like '*servicePrincipals(appId=*') { return @{ id = 'app-sp' } }
            return @{ value = $script:readers }
        }
        Mock Get-MgServicePrincipal {
            switch ($Filter) {
                "appId eq 'assessment'" { return @{ Id = 'app-sp' } }
                "appId eq '00000003-0000-0000-c000-000000000000'" {
                    return @{ Id = 'graph'; AppRoles = @(
                        @{ Id = 'user'; Value = 'User.Read.All'; IsEnabled = $true }
                        @{ Id = 'groups'; Value = 'Group.Read.All'; IsEnabled = $true }
                    ) }
                }
                "appId eq '00000002-0000-0ff1-ce00-000000000000'" {
                    return @{ Id = 'exo'; AppRoles = @(@{ Id = $script:exoId; Value = 'Exchange.ManageAsApp'; IsEnabled = $true; AllowedMemberTypes = @('Application') }) }
                }
                "appId eq '00000007-0000-0ff1-ce00-000000000000'" {
                    return @{ Id = 'ipps'; AppRoles = @(@{ Id = $script:ippsId; Value = 'Exchange.ManageAsApp'; IsEnabled = $true; AllowedMemberTypes = @('Application') }) }
                }
                default { throw "Unrecognized filter: $Filter" }
            }
        }
        Mock Get-MgServicePrincipalAppRoleAssignment { $script:assignments }
    }

    It 'saves missing reader roles by section even if all Graph and other API roles passed' {
        $script:readers = @()
        $issues = [System.Collections.Generic.List[PSCustomObject]]::new()
        Test-GraphPermissions @params -IssueList $issues
        $issues.Count | Should -Be 1
        $issues[0].ErrorMessage | Should -Match 'Global Reader.*Security Reader'
        $issues[0].Action | Should -Match 'Grant-M365AssessConsent'
        $data = Read-PreflightResult
        $data.missing | Should -BeNullOrEmpty
        $data.sections.Security.roles.missing | Should -Be @('Global Reader', 'Security Reader')
        $data.sections.Email.roles.missing | Should -Be @('Global Reader')
        $data.sections.Security.ok | Should -BeFalse
        $data.sections.Identity.ok | Should -BeTrue
        $data.sections.Identity.required | Should -Be @('User.Read.All')
        $global:AssessmentLogCalls.Message | Should -Contain 'Security - Missing - Entra / Global Reader, Entra / Security Reader'
        $global:AssessmentLogCalls.Message -match 'Grant-M365AssessConsent' | Should -Not -BeNullOrEmpty
        $global:AssessmentLogCalls.Message -match 'Permission preflight passed' | Should -BeNullOrEmpty
    }

    It 'requires both the resource and the role ID even if the token contains Exchange.ManageAsApp' {
        $script:context.Scopes += 'Exchange.ManageAsApp'
        $script:assignments[2].ResourceId = 'exo'
        Test-GraphPermissions @params
        $data = Read-PreflightResult
        ($data.servicePermissions | Where-Object service -eq ExchangeOnline).status | Should -Be 'Granted'
        ($data.servicePermissions | Where-Object service -eq Purview).status | Should -Be 'Missing'
        $data.missing | Should -BeNullOrEmpty
        $data.sections.Email.ok | Should -BeTrue
        $data.sections.Security.ok | Should -BeFalse
        Should -Invoke Get-MgServicePrincipalAppRoleAssignment -Times 1 -Exactly -ParameterFilter { $All -and $ServicePrincipalId -eq 'app-sp' }
    }

    # Purview connects through Office 365 Exchange Online in commercial and GCC tenants (#1452).
    It 'does not ask for the protection grant outside GCC High and DoD (<_>)' -ForEach 'Global', 'China' {
        $script:context.Environment = $_
        $script:assignments = @($script:assignments | Where-Object { $_.ResourceId -ne 'ipps' })
        $script:params.ActiveSections += 'SOC2'
        $script:params.SectionScopeMap.SOC2 = @()
        Test-GraphPermissions @params
        $data = Read-PreflightResult
        $data.servicePermissions.service | Should -Be 'ExchangeOnline'
        $data.servicePermissions.status | Should -Be 'Granted'
        $data.sections.SOC2.servicePermissions.service | Should -Be 'ExchangeOnline'
        $data.sections.Security.ok | Should -BeTrue
        $global:AssessmentLogCalls.Message -match 'Protection' | Should -BeNullOrEmpty
        Should -Invoke Get-MgServicePrincipal -Times 0 -ParameterFilter { $Filter -match '00000007' }
    }

    It 'still reports the missing protection grant in <_>' -ForEach 'USGov', 'USGovDoD' {
        $script:context.Environment = $_
        $script:assignments = @($script:assignments | Where-Object { $_.ResourceId -ne 'ipps' })
        Test-GraphPermissions @params
        $data = Read-PreflightResult
        ($data.servicePermissions | Where-Object service -eq Purview).status | Should -Be 'Missing'
        $data.sections.Security.ok | Should -BeFalse
    }

    It 'checks Email alone and skips unused resources' {
        $script:params.ActiveSections = @('Email')
        $script:params.RequiredScopes = @()
        $script:assignments = @()
        Test-GraphPermissions @params
        $data = Read-PreflightResult
        $data.servicePermissions.service | Should -Be 'ExchangeOnline'
        $data.servicePermissions.status | Should -Be 'Missing'
        $data.sections.Email.roles.required | Should -Not -Contain 'Security Reader'
        Should -Invoke Get-MgServicePrincipal -Times 0 -ParameterFilter { $Filter -match '00000007' }
    }

    It 'includes the Graph tenant lookup on an Email-only connection' {
        $script:params.ActiveSections = @('Email')
        $script:params.RequiredScopes = @('Organization.Read.All')
        Test-GraphPermissions @params
        $data = Read-PreflightResult
        $data.sections.Email.missing | Should -Be @('Organization.Read.All')
        $data.sections.Email.ok | Should -BeFalse
        $script:params.SectionScopeMap.Email.Count | Should -Be 0
    }

    It 'checks managed identity application roles without requiring a Purview app grant' {
        $script:context.AuthType = 'ManagedIdentity'
        $script:readers = @()
        $issues = [System.Collections.Generic.List[PSCustomObject]]::new()
        Test-GraphPermissions @params -IssueList $issues
        $issues[0].Action | Should -Match 'managed identity'
        $data = Read-PreflightResult
        $data.authMode | Should -Be 'AppOnly'
        $data.servicePermissions.service | Should -Be @('ExchangeOnline')
        $data.sections.Security.roles.required | Should -Contain 'Security Reader'
    }

    It 'honors SkipPurview without hiding Exchange requirements' {
        Test-GraphPermissions @params -SkipPurview
        $data = Read-PreflightResult
        $data.servicePermissions.service | Should -Be @('ExchangeOnline')
        Should -Invoke Get-MgServicePrincipal -Times 0 -ParameterFilter { $Filter -match '00000007' }
    }

    It 'resolves .default token assignments once, with the effective section map and both services' {
        $script:context.Scopes = @('https://graph.microsoft.com/.default')
        $script:params.ActiveSections += 'Collaboration'
        $script:params.SectionScopeMap.Collaboration = @('GroupMember.Read.All', 'Sites.Read.All')
        $script:params.RequiredScopes += $script:params.SectionScopeMap.Collaboration
        $script:assignments += @{ ResourceId = 'graph'; AppRoleId = 'groups' }
        Test-GraphPermissions @params
        $data = Read-PreflightResult
        $data.missing | Should -Be @('Sites.Read.All')
        $data.sections.Collaboration.missing | Should -Be @('Sites.Read.All')
        $data.sections.Identity.required | Should -Be @('User.Read.All')
        $data.sections.Security.ok | Should -BeTrue
        $data.sections.Security.servicePermissions.service | Should -Be @('ExchangeOnline', 'Purview')
        Should -Invoke Get-MgServicePrincipalAppRoleAssignment -Times 1 -Exactly
    }

    It 'distinguishes lookup failures from missing permissions and keeps independent evidence' {
        Mock Get-MgServicePrincipalAppRoleAssignment { throw 'Forbidden' }
        Mock Invoke-MgGraphRequest { throw 'Forbidden' }
        Test-GraphPermissions @params
        $data = Read-PreflightResult
        $data.missing.Count | Should -Be 0
        $data.unverified.Count | Should -Be 0
        $data.sections.Security.ok | Should -BeFalse
        $data.sections.Security.servicePermissions.status | Should -Be @('Unverified','Unverified')
        $data.sections.Security.roles.unverified | Should -Contain 'Security Reader'
        $data.sections.Identity.ok | Should -BeTrue
        $global:AssessmentLogCalls.Message -match '0 missing, 4 unverified' | Should -Not -BeNullOrEmpty
    }

    It 'does not discard Exchange and reader results if the IPPS resource cannot be resolved' {
        Mock Get-MgServicePrincipal { return $null } -ParameterFilter { $Filter -match '00000007' }
        Test-GraphPermissions @params
        $data = Read-PreflightResult
        ($data.servicePermissions | Where-Object status -eq Unverified).service | Should -Be 'Purview'
        $data.sections.Email.ok | Should -BeTrue
        $data.sections.Security.ok | Should -BeFalse
    }

    It 'saves an unverified map even when no app context ID is available' {
        $script:context.ClientId = ''
        $script:context.Scopes = @('.default')
        Test-GraphPermissions @params
        $data = Read-PreflightResult
        $data.unverified | Should -Contain 'User.Read.All'
        $data.servicePermissions.status | Should -Contain 'Unverified'
        $data.missing.Count | Should -Be 0
        $data.sections.Identity.ok | Should -BeFalse
    }

    It 'reports a clean preflight only when all selected grants and readers are verified' {
        Test-GraphPermissions @params
        $data = Read-PreflightResult
        $data.unverified.Count | Should -Be 0
        $data.missing.Count | Should -Be 0
        $data.sections.Email.ok | Should -BeTrue
        $data.sections.Security.ok | Should -BeTrue
        $global:AssessmentLogCalls.Message -match 'Permission preflight passed' | Should -Not -BeNullOrEmpty
    }

    It 'preserves an unverified service grant after successful sign-ins without inflating Graph counts' {
        Mock Get-MgServicePrincipal { return $null } -ParameterFilter { $Filter -match '00000007' }
        Test-GraphPermissions @params
        Update-PermissionDeficitsAccess -OutputFolder $TestDrive -ActiveSections $params.ActiveSections -AuthMode AppOnly `
            -SectionServiceMap @{Identity=@('Graph'); Email=@('ExchangeOnline'); Security=@('Graph','ExchangeOnline','Purview')} `
            -ServiceSignIns @{Graph='Connected';ExchangeOnline='Connected';Purview='Connected'}
        $data = Read-PreflightResult
        $data.required | Should -Be @('User.Read.All')
        $data.sections.Security.ok | Should -BeFalse
        $data.sections.Email.ok | Should -BeTrue
        $data.sections.Security.servicePermissions.status | Should -Contain 'Unverified'
    }

    It 'records unavailable commands only for affected sections despite a successful service connection' {
        Test-GraphPermissions @params
        $commands = @{
            ExchangeOnline = @{ status='Missing'; sections=@('Email','Security'); missing=@('Get-AntiPhishPolicy')
                bySection=@{Email=@(); Security=@('Get-AntiPhishPolicy')} }
        }
        Update-PermissionDeficitsAccess -OutputFolder $TestDrive -ActiveSections @('Email','Security') `
            -SectionServiceMap @{Email=@('ExchangeOnline'); Security=@('ExchangeOnline','Purview')} `
            -ServiceSignIns @{ExchangeOnline='Connected';Purview='Connected'} -WorkloadAccess $commands
        $data = Read-PreflightResult
        $data.sections.Email.ok | Should -BeTrue
        $data.sections.Security.ok | Should -BeFalse
        $data.sections.Security.services[0].status | Should -Be 'Connected'
        $data.sections.Security.services[0].commands.missing | Should -Be @('Get-AntiPhishPolicy')
        $data.sections.Email.services[0].commands.status | Should -Be 'Available'
    }

    It 'keeps delegated authentication separate' {
        $script:context.AuthType = 'Delegated'
        Test-GraphPermissions @params
        $data = Read-PreflightResult
        $data.authMode | Should -Be 'Delegated'
        $data.missing | Should -Be @('CopilotPolicySettings.Read')
        Should -Invoke Get-MgServicePrincipal -Times 0
        Should -Invoke Invoke-MgGraphRequest -Times 0
    }
}
