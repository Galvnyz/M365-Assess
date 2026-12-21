BeforeAll {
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
            # With no Get-MgServicePrincipal mock, the validator catches the
            # command-not-found and emits the structured "could not verify"
            # warning per the AC.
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
        if (-not (Get-Command -Name Invoke-MgGraphRequest -ErrorAction SilentlyContinue)) {
            function global:Invoke-MgGraphRequest { param($Method, $Uri, $Body, $OutputType) }
            $script:definedInvokeStub = $true
        }
        $script:appOnlyContext = [PSCustomObject]@{ AuthType = 'AppOnly'; ClientId = 'assessor-app-id'; Scopes = @('User.Read.All') }
        $script:globalReader   = 'f2ef992c-3afb-46b9-b7cf-a126ee74c451'
        $script:securityReader = '5d6b6bb7-de71-4623-b4af-96380a352509'
        $script:globalAdmin    = '62e90394-69f5-4237-9190-012177145e10'
    }

    AfterAll {
        if ($script:definedInvokeStub) { Remove-Item Function:\Invoke-MgGraphRequest -ErrorAction SilentlyContinue }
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
