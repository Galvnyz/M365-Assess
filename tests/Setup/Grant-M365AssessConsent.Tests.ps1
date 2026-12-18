BeforeAll {
    # Grant-M365AssessConsent.ps1 dot-sources PermissionDefinitions.ps1, so stub the
    # interactive and external dependencies before loading.

    # Stub all Graph, EXO, and interactive cmdlets to prevent actual calls
    function global:Connect-MgGraph { param($TenantId, $ClientId, $CertificateThumbprint, $Scopes, $NoWelcome, $Environment) }
    function global:Disconnect-MgGraph { }
    function global:Get-MgApplication { param($Filter, $All) return @() }
    function global:New-MgApplication { param($DisplayName, $SignInAudience, $RequiredResourceAccess) return [PSCustomObject]@{ AppId = 'test-app-id'; Id = 'test-obj-id' } }
    function global:New-MgServicePrincipal { param($AppId) return [PSCustomObject]@{ Id = 'test-sp-id' } }
    function global:Get-MgServicePrincipal { param($Filter) return @() }
    function global:Get-MgServicePrincipalAppRoleAssignment { param($ServicePrincipalId) return @() }
    function global:New-MgServicePrincipalAppRoleAssignment { param($ServicePrincipalId, $BodyParameter) }
    function global:New-MgApplicationPassword { param($ApplicationId, $PasswordCredential) return [PSCustomObject]@{ SecretText = 'fake-secret' } }
    function global:New-MgDirectoryRoleMemberByRef { param($DirectoryRoleId, $BodyParameter) }
    function global:Get-MgDirectoryRole { param($Filter, $All) return @() }
    function global:Get-MgDirectoryRoleMember { param($DirectoryRoleId) return @() }
    function global:New-SelfSignedCertificate { param($Subject, $CertStoreLocation, $KeyExportPolicy, $NotAfter, $HashAlgorithm) return [PSCustomObject]@{ Thumbprint = 'GENERATED-THUMB' } }
    function global:Connect-ExchangeOnline { param($UserPrincipalName, $ShowProgress, $ShowBanner) }
    function global:Disconnect-ExchangeOnline { param($Confirm) }
    function global:Get-RoleGroup { param($Identity) return $null }
    function global:Add-RoleGroupMember { param($Identity, $Member) }
    function global:Get-RoleGroupMember { param($Identity) return @() }
    function global:Get-ServicePrincipal { param($Identity) return $null }
    function global:New-ServicePrincipal { param($AppId, $ObjectId, $DisplayName) }
    function global:Start-Process { param($FilePath, $ArgumentList) }
    function global:Read-Host { param($Prompt) return '' }
    function global:Get-Item { param($Path) return $null }
    function global:Export-Certificate { param($Cert, $FilePath, $Type) }

    # Load the script (which dot-sources PermissionDefinitions.ps1 and defines Grant-M365AssessConsent)
    . "$PSScriptRoot/../../src/M365-Assess/Setup/Grant-M365AssessConsent.ps1"
}

AfterAll {
    @(
        'Connect-MgGraph', 'Disconnect-MgGraph', 'Get-MgApplication', 'New-MgApplication',
        'New-MgServicePrincipal', 'Get-MgServicePrincipal', 'Get-MgServicePrincipalAppRoleAssignment',
        'New-MgServicePrincipalAppRoleAssignment', 'New-MgApplicationPassword',
        'New-MgDirectoryRoleMemberByRef', 'Get-MgDirectoryRole', 'Get-MgDirectoryRoleMember',
        'New-SelfSignedCertificate', 'Connect-ExchangeOnline', 'Disconnect-ExchangeOnline',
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
        $content | Should -Match "writeCapableComplianceRoles = @\('Compliance Administrator'\)"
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
        ([regex]::Matches($content, 'Restore-GraphWamLogin -State \$wamState')).Count | Should -Be 2
        $content | Should -Match 'exoParams\[''DisableWAM''\] = \$true'
    }

    It 'registers an Exchange service principal and adds role groups by its object ID' {
        Mock Get-Module { [PSCustomObject]@{ Name = 'stub' } }
        Mock Connect-MgGraph { }
        Mock Get-MgContext { [PSCustomObject]@{ Account = 'admin@contoso.onmicrosoft.com'; TenantId = '11111111-2222-3333-4444-555555555555' } }
        Mock Get-MgServicePrincipal { [PSCustomObject]@{ Id = 'sp-object-id'; AppId = 'assessor-app-id'; DisplayName = 'Example Security - M365 Security Assessment' } }
        Mock Connect-ExchangeOnline { }
        Mock Disconnect-ExchangeOnline { }
        Mock Get-ServicePrincipal { throw "Couldn't find object" }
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
        $content = Get-Content "$PSScriptRoot/../../src/M365-Assess/Setup/Grant-M365AssessConsent.ps1" -Raw
        $resolveAt = $content.IndexOf('$resolvedTenantId = if ($ctx')
        $disconnectAt = $content.LastIndexOf('Disconnect-MgGraph -ErrorAction SilentlyContinue')
        $resolveAt | Should -BeGreaterThan 0
        $resolveAt | Should -BeLessThan $disconnectAt
    }

    It 'points a missing local app registration at -MultiTenantApp' {
        $content = Get-Content "$PSScriptRoot/../../src/M365-Assess/Setup/Grant-M365AssessConsent.ps1" -Raw
        $content | Should -Match 'add -MultiTenantApp'
        $content | Should -Match 'Remove-MgServicePrincipal -ServicePrincipalId'
    }
}

Describe 'PermissionDefinitions.ps1 - Data Tables' {
    # PermissionDefinitions.ps1 is dot-sourced by Grant-M365AssessConsent.ps1
    # The script variables are in function scope, so verify the definitions via reflection

    It 'should define required Graph permissions constant in script' {
        $content = Get-Content "$PSScriptRoot/../../src/M365-Assess/Setup/PermissionDefinitions.ps1" -Raw
        $content | Should -Match 'RequiredGraphPermissions'
    }

    It 'looks up Purview.ApplicationAccess on the Azure Purview service principal' {
        # 00000007-0000-0ff1-ce00-000000000000 has no such role, so setup always said
        # "role not found" (seen live, Dec 2026).
        $content = Get-Content "$PSScriptRoot/../../src/M365-Assess/Setup/Grant-M365AssessConsent.ps1" -Raw
        $content | Should -Match "purviewResourceAppId = '73c2949e-da2d-457a-9607-fcc665198967'"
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
