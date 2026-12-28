BeforeAll {
    # Grant-M365AssessConsent.ps1 dot-sources PermissionDefinitions.ps1, so stub the
    # interactive and external dependencies before loading.

    # Stub all Graph, EXO, and interactive cmdlets to prevent actual calls
    function global:Connect-MgGraph { param($TenantId, $ClientId, $CertificateThumbprint, $Scopes, [switch]$NoWelcome, $Environment, $ContextScope) }
    function global:Disconnect-MgGraph { }
    function global:Get-MgContext { }
    function global:Get-MgGraphOption { }
    function global:Set-MgGraphOption { param($DisableLoginByWAM) }
    function global:Invoke-MgGraphRequest { param($Method, $Uri, $Body, $ContentType) throw "Unexpected Graph request $Method $Uri" }
    function global:Get-MgApplication { param($Filter, $All) return @() }
    function global:New-MgApplication { param($DisplayName, $SignInAudience, $RequiredResourceAccess, $Notes, $KeyCredentials) return [PSCustomObject]@{ AppId = 'test-app-id'; Id = 'test-obj-id' } }
    function global:New-MgServicePrincipal { param($AppId, $Notes) return [PSCustomObject]@{ Id = 'test-sp-id' } }
    function global:Get-MgServicePrincipal { param($Filter, $Property) return @() }
    function global:Get-MgServicePrincipalAppRoleAssignment { param($ServicePrincipalId, [switch]$All) return @() }
    function global:New-MgServicePrincipalAppRoleAssignment { param($ServicePrincipalId, $BodyParameter) }
    function global:New-SelfSignedCertificate { param($Subject, $CertStoreLocation, $KeyExportPolicy, $NotAfter, $HashAlgorithm) return [PSCustomObject]@{ Thumbprint = 'GENERATED-THUMB' } }
    function global:Connect-ExchangeOnline { param($UserPrincipalName, $ShowProgress, $ShowBanner, $ExchangeEnvironmentName, $Prefix) }
    function global:Disconnect-ExchangeOnline { param($ModulePrefix, [switch]$Confirm) }
    function global:Get-ConnectionInformation { param($ModulePrefix) throw 'Unexpected EXO session lookup' }
    function global:Get-RoleGroup { param($Identity) return $null }
    function global:Add-RoleGroupMember { param($Identity, $Member) }
    function global:Get-RoleGroupMember { param($Identity, $ResultSize) return @() }
    function global:Get-ServicePrincipal { param($Identity) return $null }
    function global:New-ServicePrincipal { param($AppId, $ObjectId, $DisplayName) }
    function global:Start-Process { param($FilePath, $ArgumentList) }
    function global:Read-Host { param($Prompt) return '' }
    function global:Get-Item { param($Path) return $null }
    function global:Export-Certificate { param($Cert, $FilePath, $Type) }

    function Set-TestExchangeSession {
        Mock Connect-ExchangeOnline { $script:sessionPrefix = $Prefix }
        Mock Disconnect-ExchangeOnline { }
        Mock Get-ConnectionInformation {
            [pscustomobject]@{
                State = 'Connected'; IsEopSession = $false; ModulePrefix = $script:sessionPrefix
                ModuleName = 'tmpEXOFixture.psm1'; TenantID = '11111111-2222-3333-4444-555555555555'
            }
        }
        $script:realGetCommand = Get-Command -Name Get-Command -CommandType Cmdlet
        Mock Get-Command {
            if ($Module) {
                & $script:realGetCommand -Name $Name -Module $Module -ListImported:$ListImported -CommandType $CommandType
            }
            else { & $script:realGetCommand -Name $Name }
        }
        # Only commands resolved from the session's module and per-run prefix
        # can reach the mocks. The test never imports a real Exchange module.
        Mock Get-Command {
            $Name[0] -replace "-$($script:sessionPrefix)", '-'
        } -ParameterFilter {
            $Module -contains 'tmpEXOFixture' -and $Name[0] -like "*-$($script:sessionPrefix)*" -and $ListImported
        }
    }

    # Load the script (which dot-sources PermissionDefinitions.ps1 and defines Grant-M365AssessConsent)
    . "$PSScriptRoot/../../src/M365-Assess/Setup/Grant-M365AssessConsent.ps1"
}

AfterAll {
    @(
        'Connect-MgGraph', 'Disconnect-MgGraph', 'Get-MgApplication', 'New-MgApplication',
        'Get-MgContext', 'Get-MgGraphOption', 'Set-MgGraphOption', 'Invoke-MgGraphRequest',
        'New-MgServicePrincipal', 'Get-MgServicePrincipal', 'Get-MgServicePrincipalAppRoleAssignment',
        'New-MgServicePrincipalAppRoleAssignment',
        'New-SelfSignedCertificate', 'Connect-ExchangeOnline', 'Disconnect-ExchangeOnline', 'Get-ConnectionInformation',
        'Get-RoleGroup', 'Add-RoleGroupMember', 'Get-RoleGroupMember', 'Get-ServicePrincipal', 'New-ServicePrincipal',
        'Start-Process', 'Read-Host', 'Get-Item', 'Export-Certificate'
    ) | ForEach-Object {
        Remove-Item "Function:\$_" -ErrorAction SilentlyContinue
    }
}

Describe 'Grant-M365AssessConsent' {
    It 'should be defined as a function' {
        (Get-Command -Name 'Grant-M365AssessConsent' -ErrorAction SilentlyContinue) | Should -Not -BeNullOrEmpty
    }

    It 'should have TenantId as a mandatory parameter' {
        $cmd = Get-Command -Name 'Grant-M365AssessConsent'
        $param = $cmd.Parameters['TenantId']
        $param | Should -Not -BeNullOrEmpty
    }

    It 'should have SkipGraph switch parameter' {
        $cmd = Get-Command -Name 'Grant-M365AssessConsent'
        $param = $cmd.Parameters['SkipGraph']
        $param | Should -Not -BeNullOrEmpty
    }

    It 'should have SkipExchangeRbac switch parameter' {
        $cmd = Get-Command -Name 'Grant-M365AssessConsent'
        $param = $cmd.Parameters['SkipExchangeRbac']
        $param | Should -Not -BeNullOrEmpty
    }

    It 'should have SkipComplianceRoles switch parameter' {
        $cmd = Get-Command -Name 'Grant-M365AssessConsent'
        $param = $cmd.Parameters['SkipComplianceRoles']
        $param | Should -Not -BeNullOrEmpty
    }

    It 'should have ProfileName parameter' {
        $cmd = Get-Command -Name 'Grant-M365AssessConsent'
        $param = $cmd.Parameters['ProfileName']
        $param | Should -Not -BeNullOrEmpty
    }

    Context 'high-impact ShouldProcess gate (E2 #791)' {
        It 'should declare SupportsShouldProcess on CmdletBinding' {
            $cmd = Get-Command -Name 'Grant-M365AssessConsent'
            $cmd.CmdletBinding | Should -BeTrue
            # SupportsShouldProcess surfaces a -WhatIf and -Confirm parameter
            $cmd.Parameters.ContainsKey('WhatIf')  | Should -BeTrue
            $cmd.Parameters.ContainsKey('Confirm') | Should -BeTrue
        }

        It 'should declare ConfirmImpact = High on CmdletBinding' {
            $cmd = Get-Command -Name 'Grant-M365AssessConsent'
            $attr = $cmd.ScriptBlock.Ast.Body.ParamBlock.Attributes |
                Where-Object { $_.TypeName.Name -eq 'CmdletBinding' }
            $attr | Should -Not -BeNullOrEmpty
            $confirmImpact = $attr.NamedArguments | Where-Object { $_.ArgumentName -eq 'ConfirmImpact' }
            $confirmImpact | Should -Not -BeNullOrEmpty
            $confirmImpact.Argument.Value | Should -Be 'High'
        }

        It 'should expose a -Force switch to bypass the confirmation prompt' {
            $cmd = Get-Command -Name 'Grant-M365AssessConsent'
            $param = $cmd.Parameters['Force']
            $param | Should -Not -BeNullOrEmpty
            $param.SwitchParameter | Should -BeTrue
        }

        It 'should not run any Graph mutation when -WhatIf is supplied' {
            # Track whether mutations were attempted; mocks would normally hit these
            $script:mutationAttempts = 0
            Mock New-MgApplication { $script:mutationAttempts++; [PSCustomObject]@{ AppId = 'x'; Id = 'y' } }
            Mock New-MgServicePrincipal { $script:mutationAttempts++; [PSCustomObject]@{ Id = 'sp' } }

            { Grant-M365AssessConsent -TenantId 'contoso.onmicrosoft.com' -CreateNew -AdminUpn 'admin@contoso.onmicrosoft.com' -WhatIf -ErrorAction Stop } |
                Should -Not -Throw

            $script:mutationAttempts | Should -Be 0
        }
    }
}

Describe 'Grant-M365AssessConsent - assessor onboarding' {
    BeforeAll {
        # Public-key-only .cer, the way an outside assessor would send it.
        $rsa = [System.Security.Cryptography.RSA]::Create(2048)
        $req = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new(
            'CN=Assessor Test',
            $rsa,
            [System.Security.Cryptography.HashAlgorithmName]::SHA256,
            [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
        $selfSigned = $req.CreateSelfSigned([DateTimeOffset]::Now.AddDays(-1), [DateTimeOffset]::Now.AddYears(1))
        $script:cerPath = Join-Path -Path $TestDrive -ChildPath 'assessor.cer'
        [System.IO.File]::WriteAllBytes($script:cerPath, $selfSigned.Export([System.Security.Cryptography.X509Certificates.X509ContentType]::Cert))
        $script:expectedThumbprint = $selfSigned.Thumbprint

        $expiredReq = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new(
            'CN=Expired Test',
            $rsa,
            [System.Security.Cryptography.HashAlgorithmName]::SHA256,
            [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
        $expired = $expiredReq.CreateSelfSigned([DateTimeOffset]::Now.AddYears(-2), [DateTimeOffset]::Now.AddDays(-1))
        $script:expiredCerPath = Join-Path -Path $TestDrive -ChildPath 'expired.cer'
        [System.IO.File]::WriteAllBytes($script:expiredCerPath, $expired.Export([System.Security.Cryptography.X509Certificates.X509ContentType]::Cert))
    }

    It 'offers -CertificatePath only when creating a new app' {
        $cmd = Get-Command -Name 'Grant-M365AssessConsent'
        $param = $cmd.Parameters['CertificatePath']
        $param | Should -Not -BeNullOrEmpty
        $param.ParameterSets.Keys | Should -Be @('CreateNew')
    }

    It 'offers -AssessorName and a -LeastPrivilege switch' {
        $cmd = Get-Command -Name 'Grant-M365AssessConsent'
        $cmd.Parameters['AssessorName'] | Should -Not -BeNullOrEmpty
        $cmd.Parameters['LeastPrivilege'].SwitchParameter | Should -BeTrue
    }

    It 'stops before any tenant connection when the certificate file is missing' {
        Mock Connect-MgGraph { }
        { Grant-M365AssessConsent -TenantId 'contoso.onmicrosoft.com' -CreateNew -AdminUpn 'admin@contoso.onmicrosoft.com' -CertificatePath (Join-Path -Path $TestDrive -ChildPath 'missing.cer') -Force -ErrorAction Stop } |
            Should -Throw -ExpectedMessage '*not found*'
        Should -Invoke Connect-MgGraph -Times 0 -Exactly
    }

    It 'rejects an expired assessor certificate before any tenant connection' {
        Mock Connect-MgGraph { }
        { Grant-M365AssessConsent -TenantId 'contoso.onmicrosoft.com' -CreateNew -AdminUpn 'admin@contoso.onmicrosoft.com' -CertificatePath $script:expiredCerPath -Force -ErrorAction Stop } |
            Should -Throw -ExpectedMessage '*expired*'
        Should -Invoke Connect-MgGraph -Times 0 -Exactly
    }

    It 'requires -AdminUpn with an assessor certificate' {
        Mock Read-Host { '' }
        Mock Connect-MgGraph { }
        { Grant-M365AssessConsent -TenantId 'contoso.onmicrosoft.com' -CreateNew -CertificatePath $script:cerPath -SkipExchangeRbac -SkipComplianceRoles -Force -ErrorAction Stop } |
            Should -Throw -ExpectedMessage '*requires -AdminUpn*'
        Should -Invoke Connect-MgGraph -Times 0 -Exactly
    }

    It 'uses the assessor public key and brands the app instead of generating a certificate' {
        Mock Connect-MgGraph { }
        Mock Get-MgContext { [PSCustomObject]@{ Account = 'admin@contoso.onmicrosoft.com'; TenantId = '11111111-2222-3333-4444-555555555555' } }
        Mock New-SelfSignedCertificate { [PSCustomObject]@{ Thumbprint = 'GENERATED-THUMB' } }
        Mock New-MgApplication { [PSCustomObject]@{ AppId = 'test-app-id'; Id = 'test-obj-id' } }
        Mock New-MgServicePrincipal { [PSCustomObject]@{ Id = 'test-sp-id' } }
        Mock Start-Sleep { }
        Mock Get-Module { [PSCustomObject]@{ Name = 'stub' } }

        Grant-M365AssessConsent -TenantId 'contoso.onmicrosoft.com' -CreateNew -AdminUpn 'admin@contoso.onmicrosoft.com' -CertificatePath $script:cerPath -AssessorName 'Example Security' -WhatIf -Force | Out-Null

        Should -Invoke New-SelfSignedCertificate -Times 0 -Exactly
    }

    It 'signs out after Graph accepts the elevated sign-in but creation fails' {
        Mock Get-Module { [pscustomobject]@{ Name = 'stub' } }
        Mock Connect-MgGraph { }
        Mock Disconnect-MgGraph { }
        Mock Get-MgContext { [pscustomobject]@{ Account = 'admin@contoso.com'; TenantId = '11111111-2222-3333-4444-555555555555' } }
        Mock Get-MgApplication { @() }
        Mock New-MgApplication { throw 'Creation denied' }
        Mock New-MgServicePrincipal { }
        { Grant-M365AssessConsent -TenantId 'contoso' -CreateNew -AdminUpn 'admin@contoso.com' -CertificatePath $script:cerPath -LeastPrivilege -Confirm:$false 6>$null } |
            Should -Throw '*Creation denied*'
        Should -Invoke Connect-MgGraph -Times 1 -Exactly -ParameterFilter { $ContextScope -eq 'Process' }
        Should -Invoke Disconnect-MgGraph -Times 1 -Exactly
        Should -Invoke New-MgServicePrincipal -Times 0 -Exactly
    }

    It 'names the app after the assessor and records removal guidance in its Notes' {
        $content = Get-Content "$PSScriptRoot/../../src/M365-Assess/Setup/Grant-M365AssessConsent.ps1" -Raw
        $content | Should -Match '\$AppDisplayName = "\$AssessorName - M365 Security Assessment"'
        $content | Should -Match 'New-MgApplication [^\r\n]*-Notes \$appNotes'
        $content | Should -Match 'To remove all access, delete this app registration'
    }

    It 'does not save a connection profile on the customer machine when the key is the assessor''s' {
        $content = Get-Content "$PSScriptRoot/../../src/M365-Assess/Setup/Grant-M365AssessConsent.ps1" -Raw
        $content | Should -Match 'if \(\$ClientId -and \$CertificateThumbprint -and -not \$assessorCert'
    }

    It 'drops only the write-capable grants with -LeastPrivilege' {
        $content = Get-Content "$PSScriptRoot/../../src/M365-Assess/Setup/Grant-M365AssessConsent.ps1" -Raw
        $script:WriteCapableDirectoryRoles.DisplayName | Should -Be 'Compliance Administrator'
        $content | Should -Match "writeCapableExoRoleGroups   = @\('Compliance Management'\)"
        $content | Should -Match 'foreach \(\$roleDef in \$complianceRolesToAssign\)'
        $content | Should -Match 'foreach \(\$entry in \$exoRoleGroupsToAssign\)'
        $content | Should -Not -Match 'foreach \(\$\w+ in \$script:Required(ComplianceRoles|ExoRoleGroups)\)'
    }
}

Describe 'Grant-M365AssessConsent - assessor multi-tenant app' {
    It 'offers -MultiTenantApp with an existing -ClientId only' {
        $cmd = Get-Command -Name 'Grant-M365AssessConsent'
        $param = $cmd.Parameters['MultiTenantApp']
        $param | Should -Not -BeNullOrEmpty
        $param.SwitchParameter | Should -BeTrue
        $param.ParameterSets.Keys | Should -Be @('Existing')
    }

    It 'requires -AdminUpn' {
        Mock Read-Host { '' }
        Mock Connect-MgGraph { }
        { Grant-M365AssessConsent -TenantId 'contoso.onmicrosoft.com' -ClientId 'assessor-app-id' -MultiTenantApp -SkipExchangeRbac -SkipComplianceRoles -Force -ErrorAction Stop } |
            Should -Throw -ExpectedMessage '*requires -AdminUpn*'
        Should -Invoke Connect-MgGraph -Times 0 -Exactly
    }

    It 'adds the app as an enterprise application without looking for a local app registration or certificate' {
        Mock Get-Module { [PSCustomObject]@{ Name = 'stub' } }
        Mock Connect-MgGraph { }
        Mock Get-MgContext { [PSCustomObject]@{ Account = 'admin@contoso.onmicrosoft.com'; TenantId = '11111111-2222-3333-4444-555555555555' } }
        Mock Get-MgServicePrincipal { @() }
        Mock New-MgServicePrincipal { [PSCustomObject]@{ Id = 'sp-object-id'; AppId = 'assessor-app-id'; DisplayName = 'Example Security - M365 Security Assessment' } }
        Mock Get-MgApplication { @() }
        Mock Get-Item { $null }
        Mock Start-Sleep { }

        $result = Grant-M365AssessConsent -TenantId 'contoso.onmicrosoft.com' -ClientId 'assessor-app-id' -MultiTenantApp -AdminUpn 'admin@contoso.onmicrosoft.com' -AssessorName 'Example Security' -SkipGraph -SkipExchangeRbac -SkipComplianceRoles -Force -Confirm:$false

        Should -Invoke New-MgServicePrincipal -Times 1 -Exactly -ParameterFilter { $AppId -eq 'assessor-app-id' }
        Should -Invoke Get-MgApplication -Times 0 -Exactly
        Should -Invoke Get-Item -Times 0 -Exactly
        $result.MultiTenantApp | Should -BeTrue
        $result.ServicePrincipalCreated | Should -BeTrue
        $result.AppDisplayName | Should -Be 'Example Security - M365 Security Assessment'
        $result.ResolvedTenantId | Should -Be '11111111-2222-3333-4444-555555555555'
    }

    It 'reuses an enterprise application that already exists' {
        Mock Get-Module { [PSCustomObject]@{ Name = 'stub' } }
        Mock Connect-MgGraph { }
        Mock Get-MgContext { [PSCustomObject]@{ Account = 'admin@contoso.onmicrosoft.com'; TenantId = '11111111-2222-3333-4444-555555555555' } }
        Mock Get-MgServicePrincipal { [PSCustomObject]@{ Id = 'sp-object-id'; AppId = 'assessor-app-id'; DisplayName = 'Example Security - M365 Security Assessment' } }
        Mock New-MgServicePrincipal { }
        Mock Start-Sleep { }

        $result = Grant-M365AssessConsent -TenantId 'contoso.onmicrosoft.com' -ClientId 'assessor-app-id' -MultiTenantApp -AdminUpn 'admin@contoso.onmicrosoft.com' -SkipGraph -SkipExchangeRbac -SkipComplianceRoles -Force -Confirm:$false

        Should -Invoke New-MgServicePrincipal -Times 0 -Exactly
        $result.ServicePrincipalCreated | Should -BeFalse
    }

    It 'turns WAM off for setup sign-ins and restores the setting afterwards' {
        # Graph SDK 2.x ignores MSAL_ALLOW_WAM; WAM sign-in failed with "A window handle
        # must be configured" in a terminal without a console window (lab run, Dec 2026).
        $content = Get-Content "$PSScriptRoot/../../src/M365-Assess/Setup/Grant-M365AssessConsent.ps1" -Raw
        $content | Should -Match 'Set-MgGraphOption -DisableLoginByWAM \$true'
        ([regex]::Matches($content, 'Restore-GraphWamLogin -State \$wamState')).Count | Should -Be 1
        $content | Should -Match 'exoParams\[''DisableWAM''\] = \$true'
    }

    It 'registers an Exchange service principal and adds role groups by its object ID' {
        Mock Get-Module { [PSCustomObject]@{ Name = 'stub' } }
        Mock Connect-MgGraph { }
        Mock Get-MgContext { [PSCustomObject]@{ Account = 'admin@contoso.onmicrosoft.com'; TenantId = '11111111-2222-3333-4444-555555555555' } }
        Mock Get-MgServicePrincipal { [PSCustomObject]@{ Id = 'sp-object-id'; AppId = 'assessor-app-id'; DisplayName = 'Example Security - M365 Security Assessment' } }
        Set-TestExchangeSession
        Mock Get-ServicePrincipal { [pscustomobject]@{ AppId = 'unrelated'; ObjectId = 'different-sp' } }
        Mock New-ServicePrincipal { [PSCustomObject]@{ Identity = 'sp-object-id' } }
        Mock Get-RoleGroupMember { @() }
        Mock Add-RoleGroupMember { }
        Mock Start-Sleep { }

        $result = Grant-M365AssessConsent -TenantId 'contoso.onmicrosoft.com' -ClientId 'assessor-app-id' -MultiTenantApp -AdminUpn 'admin@contoso.onmicrosoft.com' -SkipGraph -SkipComplianceRoles -LeastPrivilege -Force -Confirm:$false

        Should -Invoke New-ServicePrincipal -Times 1 -Exactly -ParameterFilter { $AppId -eq 'assessor-app-id' -and $ObjectId -eq 'sp-object-id' }
        Should -Invoke Add-RoleGroupMember -Times 1 -Exactly -ParameterFilter { $Identity -eq 'View-Only Organization Management' -and $Member -eq 'sp-object-id' }
        $result.TotalFailed | Should -Be 0
    }

    It 'reports the tenant GUID from the sign-in, not the domain that was typed' {
        Mock Get-Module { [PSCustomObject]@{ Name = 'stub' } }
        Mock Connect-MgGraph { }
        Mock Disconnect-MgGraph { }
        Mock Get-MgContext { [PSCustomObject]@{ Account = 'admin@contoso.onmicrosoft.com'; TenantId = '11111111-2222-3333-4444-555555555555' } }
        Mock Get-MgServicePrincipal { [PSCustomObject]@{ Id = 'sp-object-id'; AppId = 'assessor-app-id'; DisplayName = 'App' } }
        Mock Start-Sleep { }

        $result = Grant-M365AssessConsent -TenantId 'contoso.onmicrosoft.com' -ClientId 'assessor-app-id' -MultiTenantApp -AdminUpn 'admin@contoso.onmicrosoft.com' -SkipGraph -SkipExchangeRbac -SkipComplianceRoles -Force -Confirm:$false

        $result.ResolvedTenantId | Should -Be '11111111-2222-3333-4444-555555555555'
        Should -Invoke Connect-MgGraph -Times 1 -Exactly -ParameterFilter { $ContextScope -eq 'Process' }
        Should -Invoke Disconnect-MgGraph -Times 1 -Exactly
    }

    It 'points a missing local app registration at -MultiTenantApp' {
        $content = Get-Content "$PSScriptRoot/../../src/M365-Assess/Setup/Grant-M365AssessConsent.ps1" -Raw
        $content | Should -Match 'add -MultiTenantApp'
        $content | Should -Match 'Remove-MgServicePrincipal -ServicePrincipalId'
    }
}

Describe 'Grant-M365AssessConsent - permission assignment and repair' {
    BeforeEach {
        $script:consentParams = @{
            TenantId = 'contoso.onmicrosoft.com'; ClientId = 'client-id'; AdminUpn = 'admin@contoso.onmicrosoft.com'
            LeastPrivilege = $true; Confirm = $false
        }
        # Model a tenant where Graph consent succeeded but both PowerShell resources
        # and the Entra readers are missing. Object IDs differ from application IDs.
        $script:catalog = @{
            'client-id' = @{ Id = 'app-sp'; AppId = 'client-id'; DisplayName = 'Reader' }
            '00000003-0000-0000-c000-000000000000' = @{ Id = 'graph-sp'; AppRoles = @(
                foreach ($perm in $script:RequiredGraphPermissions) {
                    @{ Id = "graph-$($perm.Name)"; Value = $perm.Name; AllowedMemberTypes = @('Application'); IsEnabled = $true }
                }
            ) }
            '00000002-0000-0ff1-ce00-000000000000' = @{ Id = 'exo-sp'; AppRoles = @(
                @{ Id = 'dc50a0fb-09a3-484d-be87-e023b12c6440'; Value = 'Exchange.ManageAsApp'; AllowedMemberTypes = @('Application'); IsEnabled = $true }
            ) }
            '00000007-0000-0ff1-ce00-000000000000' = @{ Id = 'ipps-sp'; AppRoles = @(
                @{ Id = '455e5cd2-84e8-4751-8344-5672145dfa17'; Value = 'Exchange.ManageAsApp'; AllowedMemberTypes = @('Application'); IsEnabled = $true }
            ) }
        }
        $script:existingGrants = @(
            foreach ($perm in $script:RequiredGraphPermissions) {
                @{ ResourceId = 'graph-sp'; AppRoleId = "graph-$($perm.Name)" }
            }
        )
        Mock Get-Module { [pscustomobject]@{ Name = 'stub' } }
        Mock Connect-MgGraph { }
        Mock Get-MgContext { [pscustomobject]@{ Account = 'admin@contoso.onmicrosoft.com'; TenantId = '11111111-2222-3333-4444-555555555555' } }
        Mock Disconnect-MgGraph { }
        Mock Get-MgApplication { [pscustomobject]@{ Id = 'registration'; AppId = 'client-id'; DisplayName = 'Reader' } }
        Mock Get-MgServicePrincipal {
            $id = ($Filter -split "'")[1]
            if ($script:catalog.ContainsKey($id)) { [pscustomobject]$script:catalog[$id] }
        }
        Mock Get-MgServicePrincipalAppRoleAssignment { $script:existingGrants }
        Mock New-MgServicePrincipalAppRoleAssignment { }
        Mock Invoke-MgGraphRequest { if ($Method -eq 'GET') { @{ value = @() } } }
        Set-TestExchangeSession
        Mock Get-ServicePrincipal { [pscustomobject]@{ ObjectId = 'app-sp'; AppId = 'client-id' } }
        Mock New-ServicePrincipal { }
        Mock Get-RoleGroupMember { [pscustomobject]@{ DisplayName = 'Reader'; ExternalDirectoryObjectId = 'other-sp' } }
        Mock Add-RoleGroupMember { }
    }

    It 'repairs an existing app as the administrator without a local certificate and assigns only the two readers and view-only group' {
        Mock Get-Item { throw 'No private key is stored here' }
        $result = Grant-M365AssessConsent @consentParams 6>$null
        $result.ConfigurationStatus | Should -Be 'Configured'
        $result.TotalFailed | Should -Be 0
        $result.ServicePermissions.Status | Should -Be @('Added')
        Should -Invoke Get-Item -Times 0 -Exactly
        Should -Invoke Connect-MgGraph -Times 1 -Exactly -ParameterFilter { $Scopes -contains 'RoleManagement.ReadWrite.Directory' -and -not $CertificateThumbprint }
        Should -Invoke Get-MgServicePrincipalAppRoleAssignment -Times 1 -Exactly -ParameterFilter { $ServicePrincipalId -eq 'app-sp' -and $All }
        Should -Invoke New-MgServicePrincipalAppRoleAssignment -Times 1 -Exactly
        Should -Invoke New-MgServicePrincipalAppRoleAssignment -Times 1 -Exactly -ParameterFilter {
            $ServicePrincipalId -eq 'app-sp' -and $BodyParameter.PrincipalId -eq 'app-sp' -and
            $BodyParameter.ResourceId -eq 'exo-sp' -and $BodyParameter.AppRoleId -eq 'dc50a0fb-09a3-484d-be87-e023b12c6440'
        }
        Should -Invoke Invoke-MgGraphRequest -Times 2 -Exactly -ParameterFilter { $Method -eq 'POST' }
        foreach ($id in '5d6b6bb7-de71-4623-b4af-96380a352509', 'f2ef992c-3afb-46b9-b7cf-a126ee74c451') {
            Should -Invoke Invoke-MgGraphRequest -Times 1 -Exactly -ParameterFilter {
                if ($Method -ne 'POST') { return $false }
                $payload = $Body | ConvertFrom-Json
                $Uri -eq '/v1.0/roleManagement/directory/roleAssignments' -and $ContentType -eq 'application/json' -and
                $payload.principalId -eq 'app-sp' -and $payload.directoryScopeId -eq '/' -and $payload.roleDefinitionId -eq $id
            }
        }
        Should -Invoke Add-RoleGroupMember -Times 1 -Exactly
        Should -Invoke Add-RoleGroupMember -Times 1 -Exactly -ParameterFilter { $Member -eq 'app-sp' -and $Identity -eq 'View-Only Organization Management' }
    }

    It 'routes <Cloud> setup to the same environment for Graph and Exchange' -ForEach @(
        @{ Cloud = 'gcchigh'; GraphEnv = 'USGov'; ExoEnv = 'O365USGovGCCHigh' }
        @{ Cloud = 'dod'; GraphEnv = 'USGovDoD'; ExoEnv = 'O365USGovDoD' }
    ) {
        $result = Grant-M365AssessConsent @consentParams -M365Environment $Cloud 6>$null
        $result.ConfigurationStatus | Should -Be 'Configured'
        Should -Invoke Connect-MgGraph -Times 1 -Exactly -ParameterFilter { $Environment -eq $GraphEnv }
        Should -Invoke Connect-ExchangeOnline -Times 1 -Exactly -ParameterFilter { $ExchangeEnvironmentName -eq $ExoEnv }
    }

    It 'does not request write scopes on a read-only lookup or report skipped steps as ready' {
        $result = Grant-M365AssessConsent @consentParams -SkipGraph -SkipComplianceRoles -SkipExchangeRbac 6>$null
        $result.ConfigurationStatus | Should -Be 'Partial'
        $result.SkippedSteps.Count | Should -Be 3
        Should -Invoke Connect-MgGraph -Times 1 -Exactly -ParameterFilter { ($Scopes -join ',') -eq 'Application.Read.All' }
    }

    It 'does not grant access when the returned service principal belongs to another application' {
        $script:catalog['client-id'].AppId = 'unrelated'
        { Grant-M365AssessConsent @consentParams 6>$null } | Should -Throw '*did not match*'
        Should -Invoke New-MgServicePrincipalAppRoleAssignment -Times 0
        Should -Invoke Invoke-MgGraphRequest -Times 0
        Should -Invoke Connect-ExchangeOnline -Times 0
    }

    It 'recognizes existing grants on the correct resources and the enterprise application by object ID' {
        $script:existingGrants += @(
            @{ ResourceId = 'exo-sp'; AppRoleId = 'dc50a0fb-09a3-484d-be87-e023b12c6440' }
            @{ ResourceId = 'ipps-sp'; AppRoleId = '455e5cd2-84e8-4751-8344-5672145dfa17' }
        )
        Mock Get-RoleGroupMember { [pscustomobject]@{ ExternalDirectoryObjectId = 'app-sp' } }
        $result = Grant-M365AssessConsent @consentParams -M365Environment gcchigh -MultiTenantApp 6>$null
        $result.ServicePermissions.Status | Should -Be @('AlreadyPresent', 'AlreadyPresent')
        $result.ExoRoleGroups[0].Status | Should -Be 'AlreadyPresent'
        Should -Invoke New-MgServicePrincipalAppRoleAssignment -Times 0 -Exactly
        Should -Invoke Add-RoleGroupMember -Times 0 -Exactly
    }

    It 'rejects a disabled role and an unavailable resource and names both in the failed summary' {
        $script:catalog['00000002-0000-0ff1-ce00-000000000000'].AppRoles[0].IsEnabled = $false
        $script:catalog.Remove('00000007-0000-0ff1-ce00-000000000000')
        $events = @(Grant-M365AssessConsent @consentParams -M365Environment gcchigh 6>&1)
        $result = $events[-1]
        $result.ConfigurationStatus | Should -Be 'Failed'
        $result.TotalFailed | Should -Be 2
        $result.ServicePermissions.Status | Should -Be @('NotFound', 'Failed')
        $summary = ($events -join "`n") -split 'Configuration Summary' | Select-Object -Last 1
        $summary | Should -Match 'Office 365 Exchange Online / Exchange\.ManageAsApp'
        $summary | Should -Match 'Microsoft Exchange Online Protection / Exchange\.ManageAsApp'
        $summary | Should -Not -Match 'All selected grants are configured'
        Should -Invoke New-MgServicePrincipalAppRoleAssignment -Times 0 -Exactly
    }

    It 'counts a denied IPPS grant even when its role ID is already present on another resource' {
        $script:existingGrants += @{ ResourceId = 'other-sp'; AppRoleId = '455e5cd2-84e8-4751-8344-5672145dfa17' }
        Mock New-MgServicePrincipalAppRoleAssignment { throw '403 consent denied' } -ParameterFilter { $BodyParameter.ResourceId -eq 'ipps-sp' }
        $events = @(Grant-M365AssessConsent @consentParams -M365Environment dod -MultiTenantApp 6>&1)
        $result = $events[-1]
        $result.ConfigurationStatus | Should -Be 'Failed'
        $result.TotalFailed | Should -Be 1
        $result.ServicePermissions.Status | Should -Be @('Added', 'Failed')
        $result.ServicePermissions[1].Error | Should -Match '403 consent denied'
        ($events -join "`n") | Should -Match "Grant-M365AssessConsent -TenantId '11111111-2222-3333-4444-555555555555' -ClientId 'client-id' -MultiTenantApp .* -LeastPrivilege"
    }

    It 'does not attempt API grants if the assignment list cannot be read' {
        Mock Get-MgServicePrincipalAppRoleAssignment { throw '403 cannot read assignments' }
        $result = Grant-M365AssessConsent @consentParams 6>$null
        $result.ConfigurationStatus | Should -Be 'Failed'
        $result.TotalFailed | Should -Be ($script:RequiredGraphPermissions.Count + 1)
        $result.ServicePermissions[0].Error | Should -Match '403 cannot read assignments'
        Should -Invoke New-MgServicePrincipalAppRoleAssignment -Times 0 -Exactly
    }

    It 'follows directory role pages and adds only the missing tenant-wide assignment' {
        Mock Invoke-MgGraphRequest {
            if ($Method -eq 'POST') { return }
            if ($Uri -eq 'https://graph.microsoft.com/next') {
                return @{ value = @(@{ directoryScopeId = '/'; roleDefinitionId = '5d6b6bb7-de71-4623-b4af-96380a352509' }) }
            }
            return @{
                value = @(@{ directoryScopeId = '/administrativeUnits/one'; roleDefinitionId = 'f2ef992c-3afb-46b9-b7cf-a126ee74c451' })
                '@odata.nextLink' = 'https://graph.microsoft.com/next'
            }
        }
        $result = Grant-M365AssessConsent @consentParams -SkipGraph -SkipExchangeRbac 6>$null
        $result.ConfigurationStatus | Should -Be 'Partial'
        $result.SkippedSteps | Should -Be @('API grants', 'Exchange role groups')
        $result.TotalFailed | Should -Be 0
        ($result.ComplianceRoles | Where-Object Role -eq 'Security Reader').Status | Should -Be 'AlreadyPresent'
        ($result.ComplianceRoles | Where-Object Role -eq 'Global Reader').Status | Should -Be 'Added'
        Should -Invoke Invoke-MgGraphRequest -Times 1 -Exactly -ParameterFilter { $Method -eq 'GET' -and $Uri -like "*principalId eq 'app-sp'*" }
        Should -Invoke Invoke-MgGraphRequest -Times 1 -Exactly -ParameterFilter { $Method -eq 'POST' }
        Should -Invoke New-MgServicePrincipalAppRoleAssignment -Times 0 -Exactly
        Should -Invoke Connect-ExchangeOnline -Times 0 -Exactly
    }

    It 'reports unreadable directory assignments without attempting to add roles' {
        Mock Invoke-MgGraphRequest { throw '403 role lookup denied' }
        $result = Grant-M365AssessConsent @consentParams -SkipGraph -SkipExchangeRbac 6>$null
        $result.ConfigurationStatus | Should -Be 'Failed'
        $result.TotalFailed | Should -Be 2
        $result.ComplianceRoles.Status | Should -Be @('Failed', 'Failed')
        $result.ComplianceRoles[0].Error | Should -Match '403 role lookup denied'
        Should -Invoke Invoke-MgGraphRequest -Times 0 -Exactly -ParameterFilter { $Method -eq 'POST' }
    }

    It 'reports the denied directory role even if the other reader was granted' {
        Mock Invoke-MgGraphRequest { throw '403 forbidden' } -ParameterFilter {
            $Method -eq 'POST' -and $Body -match '5d6b6bb7-de71-4623-b4af-96380a352509'
        }
        $result = Grant-M365AssessConsent @consentParams 6>$null
        $result.ConfigurationStatus | Should -Be 'Failed'
        $result.TotalFailed | Should -Be 1
        ($result.ComplianceRoles | Where-Object Role -eq 'Security Reader').Error | Should -Match '403 forbidden'
        ($result.ComplianceRoles | Where-Object Role -eq 'Global Reader').Status | Should -Be 'Added'
    }

    It 'reports a write-capable role the app still holds, without removing it or failing setup' {
        Mock Invoke-MgGraphRequest {
            if ($Method -eq 'GET') { @{ value = @(@{ directoryScopeId = '/'; roleDefinitionId = '17315797-102d-40b4-93e0-432062caca18' }) } }
        }
        $output = Grant-M365AssessConsent @consentParams 6>&1
        $result = $output | Where-Object { $_ -isnot [System.Management.Automation.InformationRecord] }
        $console = ($output | Where-Object { $_ -is [System.Management.Automation.InformationRecord] }) -join "`n"

        ($result.ComplianceRoles | Where-Object Role -eq 'Compliance Administrator').Status | Should -Be 'StillAssigned'
        $result.ConfigurationStatus | Should -Be 'Configured'
        $console | Should -Match 'Compliance Administrator is still assigned to Reader'
        $console | Should -Match 'Roles and administrators > Compliance Administrator'
        $console | Should -Match 'Still assigned\s+: 1'
        Should -Invoke Invoke-MgGraphRequest -Times 0 -Exactly -ParameterFilter { $Method -notin 'GET', 'POST' }
        Should -Invoke Invoke-MgGraphRequest -Times 0 -Exactly -ParameterFilter { $Method -eq 'POST' -and $Body -match '17315797-102d-40b4-93e0-432062caca18' }
    }

    It 'assigns only the two reader roles by default, and both Exchange role groups' {
        $script:consentParams.Remove('LeastPrivilege')
        $result = Grant-M365AssessConsent @consentParams -WarningVariable warnings -WarningAction SilentlyContinue 6>$null
        $result.ComplianceRoles.Role | Should -Be @('Security Reader', 'Global Reader')
        $result.ExoRoleGroups.RoleGroup | Should -Be @('View-Only Organization Management', 'Compliance Management')
        $result.ConfigurationStatus | Should -Be 'Configured'
        Should -Invoke Invoke-MgGraphRequest -Times 2 -Exactly -ParameterFilter { $Method -eq 'POST' }
        Should -Invoke Invoke-MgGraphRequest -Times 0 -Exactly -ParameterFilter { $Method -eq 'POST' -and $Body -match '17315797-102d-40b4-93e0-432062caca18' }
        $warnings -join ' ' | Should -Match 'Exchange Compliance Management'
        $warnings -join ' ' | Should -Not -Match 'Compliance Administrator'
    }

    It 'reports Compliance Administrator from an earlier setup by default too' {
        $script:consentParams.Remove('LeastPrivilege')
        Mock Invoke-MgGraphRequest {
            if ($Method -eq 'GET') { @{ value = @(@{ directoryScopeId = '/'; roleDefinitionId = '17315797-102d-40b4-93e0-432062caca18' }) } }
        }
        $result = Grant-M365AssessConsent @consentParams -WarningAction SilentlyContinue 6>$null
        ($result.ComplianceRoles | Where-Object Role -eq 'Compliance Administrator').Status | Should -Be 'StillAssigned'
        $result.ConfigurationStatus | Should -Be 'Configured'
    }

    It 'does not warn about write-capable access when the Exchange step is skipped' {
        $script:consentParams.Remove('LeastPrivilege')
        $null = Grant-M365AssessConsent @consentParams -SkipExchangeRbac -WarningVariable warnings -WarningAction SilentlyContinue 6>$null
        $warnings | Should -BeNullOrEmpty
    }

    It 'does not mention a write-capable role the app does not hold tenant-wide' {
        Mock Invoke-MgGraphRequest {
            if ($Method -eq 'GET') { @{ value = @(@{ directoryScopeId = '/administrativeUnits/one'; roleDefinitionId = '17315797-102d-40b4-93e0-432062caca18' }) } }
        }
        $result = Grant-M365AssessConsent @consentParams 6>$null
        $result.ComplianceRoles.Role | Should -Be @('Security Reader', 'Global Reader')
    }

    It 'rejects a different requested tenant before application creation or grants' {
        $script:consentParams.TenantId = '99999999-2222-3333-4444-555555555555'
        Mock New-MgServicePrincipal { }
        { Grant-M365AssessConsent @consentParams -MultiTenantApp 6>$null } | Should -Throw '*does not match the requested tenant*'
        Should -Invoke Get-MgServicePrincipal -Times 0
        Should -Invoke New-MgServicePrincipal -Times 0
        Should -Invoke New-MgServicePrincipalAppRoleAssignment -Times 0
        Should -Invoke Invoke-MgGraphRequest -Times 0
        Should -Invoke Connect-ExchangeOnline -Times 0
        Should -Invoke Disconnect-MgGraph -Times 1 -Exactly
    }

    It 'requires a real Graph tenant even when a domain was supplied' {
        Mock Get-MgContext { [pscustomobject]@{ Account = 'admin@contoso.com'; TenantId = '' } }
        { Grant-M365AssessConsent @consentParams 6>$null } | Should -Throw '*verify the Graph tenant*'
        Should -Invoke Get-MgApplication -Times 0
        Should -Invoke Disconnect-MgGraph -Times 1 -Exactly
    }

    It 'ends elevated Graph access on a failed application lookup' {
        Mock Get-MgApplication { @() }
        { Grant-M365AssessConsent @consentParams 6>$null } | Should -Throw '*No application found*'
        Should -Invoke Connect-MgGraph -Times 1 -Exactly -ParameterFilter { $ContextScope -eq 'Process' }
        Should -Invoke Disconnect-MgGraph -Times 1 -Exactly
        Should -Invoke Connect-ExchangeOnline -Times 0
    }

    It 'requires a tenant-specific authority before administrative sign-in' {
        foreach ($authority in 'common', 'organizations', 'consumers') {
            $script:consentParams.TenantId = $authority
            { Grant-M365AssessConsent @consentParams } | Should -Throw '*single customer tenant*'
        }
        Should -Invoke Connect-MgGraph -Times 0 -Exactly
    }

    It 'verifies the new Exchange session and disconnects only the generated prefix' {
        $result = Grant-M365AssessConsent @consentParams 6>$null
        $result.ConfigurationStatus | Should -Be 'Configured'
        $script:sessionPrefix | Should -Match '^Assess[0-9a-f]{12}$'
        Should -Invoke Get-ConnectionInformation -Times 1 -Exactly -ParameterFilter { $ModulePrefix -eq $script:sessionPrefix }
        Should -Invoke Get-Command -Times 1 -Exactly -ParameterFilter {
            $Module -contains 'tmpEXOFixture' -and $Name -contains "Add-$($script:sessionPrefix)RoleGroupMember"
        }
        Should -Invoke Disconnect-ExchangeOnline -Times 1 -Exactly -ParameterFilter { $ModulePrefix -eq $script:sessionPrefix }
        Should -Invoke Disconnect-MgGraph -Times 1 -Exactly
    }

    It 'uses only the prefixed commands exported by the selected session module' {
        Mock Connect-ExchangeOnline {
            $script:sessionPrefix = $Prefix
            $testModule = New-Module -Name 'tmpEXODynamicConsent' -ArgumentList $Prefix -ScriptBlock {
                param($Tag)
                Set-Item -Path "Function:Get-${Tag}ServicePrincipal" -Value { [pscustomobject]@{ AppId = 'client-id'; ObjectId = 'app-sp' } }
                Set-Item -Path "Function:Get-${Tag}RoleGroupMember" -Value { param($Identity, $ResultSize) }
                Set-Item -Path "Function:Add-${Tag}RoleGroupMember" -Value {
                    param($Identity, $Member)
                    if ($Identity -ne 'View-Only Organization Management' -or $Member -ne 'app-sp') {
                        throw 'Unexpected membership'
                    }
                }
            }
            Import-Module -ModuleInfo $testModule -Global
        }
        Mock Get-ConnectionInformation {
            [pscustomobject]@{
                State = 'Connected'; IsEopSession = $false; ModulePrefix = $script:sessionPrefix
                ModuleName = 'tmpEXODynamicConsent.psm1'; TenantID = '11111111-2222-3333-4444-555555555555'
            }
        }
        try {
            $result = Grant-M365AssessConsent @consentParams 6>$null
            $result.ExoRoleGroups[0].Error | Should -BeNullOrEmpty
            $result.ExoRoleGroups[0].Status | Should -Be 'Added'
            Should -Invoke Get-ServicePrincipal -Times 0
            Should -Invoke Add-RoleGroupMember -Times 0
        }
        finally { Remove-Module -Name 'tmpEXODynamicConsent' -Force -ErrorAction SilentlyContinue }
    }

    It 'makes no Exchange changes for a <problem> session and still disconnects' -ForEach @(
        @{ problem = 'different tenant' }
        @{ problem = 'missing' }
        @{ problem = 'ambiguous' }
        @{ problem = 'Purview' }
        @{ problem = 'disconnected' }
        @{ problem = 'different prefix' }
        @{ problem = 'missing module' }
    ) {
        Mock Get-ConnectionInformation {
            $session = [pscustomobject]@{
                State = 'Connected'; IsEopSession = $false; ModulePrefix = $script:sessionPrefix
                ModuleName = 'tmpEXOFixture.psm1'; TenantID = '11111111-2222-3333-4444-555555555555'
            }
            switch ($problem) {
                'different tenant' { $session.TenantID = '88888888-2222-3333-4444-555555555555' }
                'missing' { return @() }
                'ambiguous' { return @($session, $session) }
                'Purview' { $session.IsEopSession = $true }
                'disconnected' { $session.State = 'Disconnected' }
                'different prefix' { $session.ModulePrefix = 'Other' }
                'missing module' { $session.ModuleName = '' }
            }
            $session
        }
        $result = Grant-M365AssessConsent @consentParams -SkipGraph -SkipComplianceRoles 6>$null
        $result.ConfigurationStatus | Should -Be 'Failed'
        $result.TotalFailed | Should -Be 1
        Should -Invoke Get-ServicePrincipal -Times 0
        Should -Invoke New-ServicePrincipal -Times 0
        Should -Invoke Add-RoleGroupMember -Times 0
        Should -Invoke Disconnect-ExchangeOnline -Times 1 -Exactly -ParameterFilter { $ModulePrefix -eq $script:sessionPrefix }
    }

    It 'never treats an Exchange lookup denial as a missing principal' {
        Mock Get-ServicePrincipal { throw '403 lookup denied' }
        $result = Grant-M365AssessConsent @consentParams 6>$null
        $result.ConfigurationStatus | Should -Be 'Failed'
        $result.ExoRoleGroups[0].Error | Should -Match '403 lookup denied'
        Should -Invoke New-ServicePrincipal -Times 0
        Should -Invoke Add-RoleGroupMember -Times 0
        Should -Invoke Disconnect-ExchangeOnline -Times 1 -Exactly
    }

    It 'refuses a stale registration for the same app ID but a different Entra object ID' {
        Mock Get-ServicePrincipal { [pscustomobject]@{ AppId = 'client-id'; ObjectId = 'stale-sp' } }
        $result = Grant-M365AssessConsent @consentParams 6>$null
        $result.ConfigurationStatus | Should -Be 'Failed'
        $result.ExoRoleGroups[0].Error | Should -Match 'match both'
        Should -Invoke New-ServicePrincipal -Times 0
        Should -Invoke Add-RoleGroupMember -Times 0
    }

    It 'fails when the verified module lacks a write command despite an unrelated global command' {
        Mock Get-Command { @() } -ParameterFilter { $Name[0] -like 'Add-*RoleGroupMember' -and $Module -contains 'tmpEXOFixture' }
        $result = Grant-M365AssessConsent @consentParams 6>$null
        $result.ConfigurationStatus | Should -Be 'Failed'
        $result.ExoRoleGroups[0].Error | Should -Match 'Add-RoleGroupMember'
        Should -Invoke Add-RoleGroupMember -Times 0
        Should -Invoke Disconnect-ExchangeOnline -Times 1 -Exactly
    }

    It 'reports failed Exchange <step> and never adds a group member by display name' -ForEach @(
        @{ step = 'connection' }
        @{ step = 'registration' }
    ) {
        if ($step -eq 'connection') { Mock Connect-ExchangeOnline { throw 'EXO denied' } }
        else {
            Mock Get-ServicePrincipal { $null }
            Mock New-ServicePrincipal { throw 'EXO denied' }
        }
        $result = Grant-M365AssessConsent @consentParams 6>$null
        $result.ConfigurationStatus | Should -Be 'Failed'
        $result.TotalFailed | Should -Be 1
        $result.ExoRoleGroups[0].Status | Should -Be 'Failed'
        $result.ExoRoleGroups[0].Error | Should -Match 'EXO denied'
        Should -Invoke Add-RoleGroupMember -Times 0 -Exactly
        if ($step -eq 'registration') { Should -Invoke New-ServicePrincipal -Times 1 -Exactly }
    }

    # Office 365 Exchange Online covers Exchange and Purview outside GCC High and DoD (#1452).
    It 'does not give a commercial app the Exchange Online Protection grant' {
        $result = Grant-M365AssessConsent @consentParams -MultiTenantApp 6>$null
        $result.ConfigurationStatus | Should -Be 'Configured'
        @($result.ServicePermissions.Label) | Should -Be @('Office 365 Exchange Online / Exchange.ManageAsApp')
        Should -Invoke New-MgServicePrincipalAppRoleAssignment -Times 0 -Exactly -ParameterFilter { $BodyParameter.ResourceId -eq 'ipps-sp' }
    }

    It 'previews the Exchange API and only selected roles offline even with Force' {
        Mock New-SelfSignedCertificate { }
        $preview = (Grant-M365AssessConsent -TenantId 'contoso' -CreateNew -WhatIf -Force -LeastPrivilege 6>&1) -join "`n"
        $preview | Should -Match 'Office 365 Exchange Online - Exchange\.ManageAsApp'
        $preview | Should -Not -Match 'Microsoft Exchange Online Protection'
        $preview | Should -Match 'Entra roles: Security Reader, Global Reader'
        $preview | Should -Match 'Exchange role groups: View-Only Organization Management'
        $preview | Should -Not -Match 'Entra roles: .*Compliance Administrator|Exchange role groups: .*Compliance Management'
        Should -Invoke Connect-MgGraph -Times 0 -Exactly
        Should -Invoke Connect-ExchangeOnline -Times 0 -Exactly
        Should -Invoke New-SelfSignedCertificate -Times 0 -Exactly
    }
}

Describe 'PermissionDefinitions.ps1 - Data Tables' {
    # PermissionDefinitions.ps1 is dot-sourced by Grant-M365AssessConsent.ps1
    # The script variables are in function scope, so verify the definitions via reflection

    It 'should define required Graph permissions constant in script' {
        $content = Get-Content "$PSScriptRoot/../../src/M365-Assess/Setup/PermissionDefinitions.ps1" -Raw
        $content | Should -Match 'RequiredGraphPermissions'
    }

    It 'makes every permission grant a terminating error so a denied grant is counted as failed' {
        # Graph SDK cmdlets write non-terminating errors by default: without -ErrorAction Stop
        # a 403 slipped past the catch and was reported as Added (seen live, Dec 2026).
        $content = Get-Content "$PSScriptRoot/../../src/M365-Assess/Setup/Grant-M365AssessConsent.ps1" -Raw
        $calls = [regex]::Matches($content, '(?m)^\s*New-MgServicePrincipalAppRoleAssignment\s[^\r\n]*')
        $calls.Count | Should -BeGreaterThan 0
        foreach ($call in $calls) { $call.Value | Should -Match '-ErrorAction Stop' }
    }

    It 'should define required EXO role groups constant in script' {
        $content = Get-Content "$PSScriptRoot/../../src/M365-Assess/Setup/PermissionDefinitions.ps1" -Raw
        $content | Should -Match 'RequiredExoRoleGroups'
    }

    It 'should define required compliance roles constant in script' {
        $content = Get-Content "$PSScriptRoot/../../src/M365-Assess/Setup/PermissionDefinitions.ps1" -Raw
        $content | Should -Match 'RequiredComplianceRoles'
    }
}
