BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Connect-Service' {
    BeforeAll {
        $script:scriptPath = "$PSScriptRoot/../../src/M365-Assess/Common/Connect-Service.ps1"
    }

    Context 'parameter validation' {
        It 'Should reject invalid service names' {
            { & $script:scriptPath -Service 'InvalidService' } | Should -Throw
        }

        It 'Should accept Graph as a valid service' {
            Mock Get-Module { $null }
            { & $script:scriptPath -Service 'Graph' -ErrorAction Stop 2>$null } | Should -Throw -ExpectedMessage "*Microsoft.Graph.Authentication*"
        }

        It 'Should accept ExchangeOnline as a valid service' {
            Mock Get-Module { $null }
            { & $script:scriptPath -Service 'ExchangeOnline' -ErrorAction Stop 2>$null } | Should -Throw -ExpectedMessage "*ExchangeOnlineManagement*"
        }

        It 'Should accept Purview as a valid service' {
            Mock Get-Module { $null }
            { & $script:scriptPath -Service 'Purview' -ErrorAction Stop 2>$null } | Should -Throw -ExpectedMessage "*ExchangeOnlineManagement*"
        }

        It 'Should accept PowerBI as a valid service' {
            Mock Get-Module { $null }
            { & $script:scriptPath -Service 'PowerBI' -ErrorAction Stop 2>$null } | Should -Throw -ExpectedMessage "*MicrosoftPowerBIMgmt*"
        }

        It 'Should validate M365Environment values' {
            { & $script:scriptPath -Service 'Graph' -M365Environment 'invalid' } | Should -Throw
        }
    }

    Context 'module check' {
        It 'Should error when required module is not installed' {
            Mock Get-Module { $null }

            { & $script:scriptPath -Service 'Graph' -ErrorAction Stop } | Should -Throw -ExpectedMessage "*not installed*"
        }
    }

    Context 'client-secret warning (#790)' {
        BeforeAll {
            # CI runners may not have Microsoft.Graph.Authentication or MicrosoftPowerBIMgmt
            # installed -- Pester's Mock requires the command to exist before it can shim it.
            # Stub the connect cmdlets globally if missing so Mock has something to replace.
            if (-not (Get-Command -Name Connect-MgGraph -ErrorAction SilentlyContinue)) {
                function global:Connect-MgGraph { param() }
            }
            if (-not (Get-Command -Name Connect-PowerBIServiceAccount -ErrorAction SilentlyContinue)) {
                function global:Connect-PowerBIServiceAccount { param() }
            }

            # Modules appear installed
            Mock Get-Module { @{ Name = 'Microsoft.Graph.Authentication' } }
            # No-op the actual connections so we don't reach out to a tenant
            Mock Connect-MgGraph { }
            Mock Connect-PowerBIServiceAccount { }
            # Get-Command introspection for the Graph NoWelcome check
            Mock Get-Command {
                [pscustomobject]@{ Parameters = @{ NoWelcome = $true } }
            } -ParameterFilter { $Name -eq 'Connect-MgGraph' }
        }

        AfterAll {
            # Tear down any global stubs we created so they don't leak into other tests
            Remove-Item -Path 'function:global:Connect-MgGraph' -ErrorAction SilentlyContinue
            Remove-Item -Path 'function:global:Connect-PowerBIServiceAccount' -ErrorAction SilentlyContinue
        }

        It 'Graph client-secret path emits a warning recommending certificate auth' {
            $secret = ConvertTo-SecureString 'fake-secret-value' -AsPlainText -Force
            $warningVar = $null
            & $script:scriptPath -Service 'Graph' -ClientId 'fake-app-id' -ClientSecret $secret -WarningVariable warningVar -WarningAction SilentlyContinue
            ($warningVar -join ' ') | Should -Match '(?i)certificate'
        }

        It 'Power BI client-secret path emits a warning recommending certificate auth' {
            $secret = ConvertTo-SecureString 'fake-secret-value' -AsPlainText -Force
            $warningVar = $null
            & $script:scriptPath -Service 'PowerBI' -ClientId 'fake-app-id' -ClientSecret $secret -WarningVariable warningVar -WarningAction SilentlyContinue
            ($warningVar -join ' ') | Should -Match '(?i)certificate'
        }

        It 'Graph certificate path does not emit the client-secret warning' {
            $warningVar = $null
            & $script:scriptPath -Service 'Graph' -ClientId 'fake-app-id' -CertificateThumbprint 'AB12CD34EF56' -WarningVariable warningVar -WarningAction SilentlyContinue
            ($warningVar -join ' ') | Should -Not -Match '(?i)client secret'
        }
    }

    Context 'Graph managed identity tenant verification' {
        BeforeAll {
            # Keep Graph fully offline and enforce the SDK's parameter sets.
            function Connect-MgGraph {
                [CmdletBinding(DefaultParameterSetName = 'Interactive')]
                param(
                    [Parameter(ParameterSetName = 'Identity')][switch]$Identity,
                    [Parameter(ParameterSetName = 'Interactive')][string]$TenantId,
                    [Parameter(ParameterSetName = 'Interactive')][string[]]$Scopes,
                    [string]$Environment, [switch]$NoWelcome
                )
                $graphProbe.parameters = $PSBoundParameters
            }
            function Get-MgContext { $graphProbe.context }
            function Invoke-MgGraphRequest {
                param($Method, $Uri)
                $graphProbe.request = "$Method $Uri"
                if ($graphProbe.denied) { throw 'Organization.Read.All required' }
                @{ value = @($graphProbe.org) }
            }
            function Disconnect-MgGraph {
                $graphProbe.disconnects++
                if ($graphProbe.disconnectError) { throw 'Cleanup failed' }
            }
            Mock Get-Module { @{ Name = 'Microsoft.Graph.Authentication' } }
        }

        BeforeEach {
            $tenant = '11111111-1111-1111-1111-111111111111'
            $graphProbe = @{
                context = @{ TenantId = $tenant; AuthType = 'ManagedIdentity' }
                org = @{ id = $tenant; verifiedDomains = @(@{ name = 'example.onmicrosoft.us' }, @{ name = 'example.org' }) }
            }
            $graphProbe.disconnects = 0
        }

        It 'uses the identity parameter set and checks the tenant GUID locally' {
            & $script:scriptPath -Service Graph -ManagedIdentity -TenantId $tenant
            $graphProbe.parameters.Identity | Should -BeTrue
            $graphProbe.parameters.ContainsKey('TenantId') | Should -BeFalse
            $graphProbe.request | Should -BeNullOrEmpty
            $graphProbe.disconnects | Should -Be 0
        }

        It 'accepts an app-only session identified by a managed identity credential' {
            $graphProbe.context = @{ TenantId = $tenant; AuthType = 'AppOnly'; TokenCredentialType = 'ManagedIdentity' }
            & $script:scriptPath -Service Graph -ManagedIdentity -TenantId $tenant
            $graphProbe.disconnects | Should -Be 0
        }

        It 'verifies <Domain> using the connected sovereign cloud' -ForEach @(
            @{ Domain = 'EXAMPLE.ORG' }, @{ Domain = 'example.onmicrosoft.us' }
        ) {
            & $script:scriptPath -Service Graph -ManagedIdentity -TenantId $Domain -M365Environment gcchigh
            $graphProbe.parameters.Environment | Should -Be 'USGov'
            $graphProbe.request | Should -Be 'GET /v1.0/organization?$select=id,verifiedDomains'
            $graphProbe.disconnects | Should -Be 0
        }

        It 'disconnects when <Target> is not the connected tenant' -ForEach @(
            @{ Target = '22222222-2222-2222-2222-222222222222' },
            @{ Target = 'other.onmicrosoft.us' },
            @{ Target = '*.org' }
        ) {
            { & $script:scriptPath -Service Graph -ManagedIdentity -TenantId $Target } |
                Should -Throw '*Could not verify managed identity*'
            $graphProbe.disconnects | Should -Be 1
        }

        It 'rejects a matching domain from a different organization' {
            $graphProbe.org.id = '22222222-2222-2222-2222-222222222222'
            { & $script:scriptPath -Service Graph -ManagedIdentity -TenantId example.org } |
                Should -Throw '*Could not verify managed identity*'
            $graphProbe.disconnects | Should -Be 1
        }

        It 'disconnects when the organization lookup fails' {
            $graphProbe.denied = $true
            { & $script:scriptPath -Service Graph -ManagedIdentity -TenantId example.org } |
                Should -Throw '*Organization.Read.All required*'
            $graphProbe.disconnects | Should -Be 1
        }

        It 'disconnects on a missing or unrelated session (<AuthType>)' -ForEach @(
            @{ AuthType = $null }, @{ AuthType = 'Delegated' }
        ) {
            $graphProbe.context = if ($AuthType) { @{ AuthType = $AuthType; TenantId = $tenant } }
            { & $script:scriptPath -Service Graph -ManagedIdentity -TenantId $tenant } |
                Should -Throw '*managed identity context*'
            $graphProbe.disconnects | Should -Be 1
        }

        It 'reports cleanup failure without losing the original denial' {
            $graphProbe.disconnectError = $true
            { & $script:scriptPath -Service Graph -ManagedIdentity -TenantId other.example } |
                Should -Throw '*Could not verify managed identity*Cleanup failed*'
        }

        It 'still allows an implicit tenant and passes explicit delegated tenants to the SDK' {
            $graphProbe.context = $null
            & $script:scriptPath -Service Graph -ManagedIdentity
            $graphProbe.parameters.Identity | Should -BeTrue
            & $script:scriptPath -Service Graph -TenantId $tenant
            $graphProbe.parameters.TenantId | Should -Be $tenant
            $graphProbe.request | Should -BeNullOrEmpty
            $graphProbe.disconnects | Should -Be 0
        }
    }

    Context 'Power BI sovereign-cloud environment routing (#943)' {
        BeforeAll {
            # Define the stub UNCONDITIONALLY with the parameters the collector
            # passes. On CI (no MicrosoftPowerBIMgmt module) the earlier client-
            # secret context leaves a param()-less residual command, so a
            # conditional `if (-not Get-Command)` stub would never be created and
            # the collector's -Environment arg would fail to bind before the mock
            # recorded the call -- invisible locally where the real module supplies
            # -Environment. Forcing our own param-ful stub makes binding (and the
            # ParameterFilter) reliable in both environments.
            function global:Connect-PowerBIServiceAccount {
                [CmdletBinding()]
                param(
                    $Environment, $Tenant, [switch]$ServicePrincipal,
                    $ApplicationId, $CertificateThumbprint, $Credential
                )
            }
            Mock Get-Module { @{ Name = 'MicrosoftPowerBIMgmt' } }
            Mock Connect-PowerBIServiceAccount { }
        }

        AfterAll {
            Remove-Item -Path 'function:global:Connect-PowerBIServiceAccount' -ErrorAction SilentlyContinue
        }

        It 'routes <Cloud> to the Power BI <PbiEnv> environment' -ForEach @(
            @{ Cloud = 'gcc';      PbiEnv = 'USGov' }
            @{ Cloud = 'gcchigh';  PbiEnv = 'USGovHigh' }
            @{ Cloud = 'dod';      PbiEnv = 'USGovMil' }
        ) {
            & $script:scriptPath -Service 'PowerBI' -M365Environment $Cloud -WarningAction SilentlyContinue
            Should -Invoke Connect-PowerBIServiceAccount -ParameterFilter {
                $Environment -eq $PbiEnv
            }
        }

        It 'does not pass an Environment for commercial' {
            & $script:scriptPath -Service 'PowerBI' -M365Environment 'commercial' -WarningAction SilentlyContinue
            Should -Invoke Connect-PowerBIServiceAccount -ParameterFilter {
                -not $PSBoundParameters.ContainsKey('Environment')
            }
        }
    }

    Context 'Microsoft Teams connection' {
        BeforeAll {
            function global:Connect-MicrosoftTeams {
                [CmdletBinding()]
                param(
                    $TenantId, $AccountId, $ApplicationId, $Certificate, $CertificateThumbprint,
                    [switch]$Identity, [switch]$UseDeviceAuthentication, $TeamsEnvironmentName
                )
            }
            Mock Get-Module { @{ Name = 'MicrosoftTeams' } }
            Mock Connect-MicrosoftTeams { }
        }

        AfterAll {
            Remove-Item -Path 'Function:\Connect-MicrosoftTeams' -ErrorAction SilentlyContinue
        }

        It 'reports the MicrosoftTeams module when it is missing' {
            Mock Get-Module { $null }
            { & $script:scriptPath -Service 'Teams' -ErrorAction Stop 2>$null } | Should -Throw -ExpectedMessage '*MicrosoftTeams*'
        }

        It 'passes the app and certificate thumbprint for app-only auth' {
            & $script:scriptPath -Service 'Teams' -TenantId 'tenant.example' -ClientId 'app-id' -CertificateThumbprint 'ABC123'
            Should -Invoke Connect-MicrosoftTeams -ParameterFilter {
                $ApplicationId -eq 'app-id' -and $CertificateThumbprint -eq 'ABC123' -and $TenantId -eq 'tenant.example'
            }
        }

        It 'refuses client secret auth, which Teams PowerShell does not support' {
            $secret = ConvertTo-SecureString 'not-a-real-secret' -AsPlainText -Force
            { & $script:scriptPath -Service 'Teams' -TenantId 'tenant.example' -ClientId 'app-id' -ClientSecret $secret } |
                Should -Throw -ExpectedMessage '*client secret*'
        }

        It 'routes <Cloud> to <TeamsEnv>' -ForEach @(
            @{ Cloud = 'gcchigh'; TeamsEnv = 'TeamsGCCH' }
            @{ Cloud = 'dod';     TeamsEnv = 'TeamsDOD' }
        ) {
            & $script:scriptPath -Service 'Teams' -TenantId 'tenant.example' -ClientId 'app-id' -CertificateThumbprint 'ABC123' -M365Environment $Cloud
            Should -Invoke Connect-MicrosoftTeams -ParameterFilter { $TeamsEnvironmentName -eq $TeamsEnv }
        }

        It 'does not pass an environment for commercial' {
            & $script:scriptPath -Service 'Teams' -TenantId 'tenant.example' -ClientId 'app-id' -CertificateThumbprint 'ABC123'
            Should -Invoke Connect-MicrosoftTeams -ParameterFilter { -not $PSBoundParameters.ContainsKey('TeamsEnvironmentName') }
        }

        It 'does not pass an account hint on interactive sign-in' {
            & $script:scriptPath -Service 'Teams' -TenantId 'tenant.example' -UserPrincipalName 'admin@tenant.example'
            Should -Invoke Connect-MicrosoftTeams -ParameterFilter { -not $PSBoundParameters.ContainsKey('AccountId') }
        }

        It 'uses device code sign-in when asked' {
            & $script:scriptPath -Service 'Teams' -TenantId 'tenant.example' -UseDeviceCode
            Should -Invoke Connect-MicrosoftTeams -ParameterFilter { $UseDeviceAuthentication }
        }
    }

    Context 'Exchange/Purview authentication (PowerShell 7.6+, #1009, #231)' -Skip:($PSVersionTable.PSVersion -lt [version]'7.6') {
        BeforeAll {
            # Stub the Exchange/Purview cmdlets + Graph request so nothing reaches a tenant.
            function global:Connect-ExchangeOnline {
                param($AppId, $Organization, $Certificate, $CertificateThumbprint,
                      $ManagedIdentity, $Device, $UserPrincipalName, $ExchangeEnvironmentName, $DisableWAM)
            }
            function global:Connect-IPPSSession {
                param($AppId, $Organization, $Certificate, $CertificateThumbprint,
                      $UserPrincipalName, $ConnectionUri, $AzureADAuthorizationEndpointUri, $DisableWAM)
            }
            if (-not (Get-Command -Name Invoke-MgGraphRequest -ErrorAction SilentlyContinue)) {
                function global:Invoke-MgGraphRequest { param($Method, $Uri) }
            }
            function global:Get-MgContext { @{ Account = 'admin@contoso.example' } }
            Mock Get-Module { @{ Name = 'ExchangeOnlineManagement'; Version = [version]'3.10.1' } }
            Mock Import-Module { }
            Mock Connect-ExchangeOnline { }
            Mock Connect-IPPSSession { }
            # Relative-URI Graph lookup returns an initial domain distinct from -TenantId.
            Mock Invoke-MgGraphRequest {
                @{ value = @{ verifiedDomains = @(
                    @{ name = 'primary.example.com';        isInitial = $false }
                    @{ name = 'contoso.onmicrosoft.com';    isInitial = $true  }
                ) } }
            } -ParameterFilter { $Uri -like '*organization*' }

            # Cross-platform ephemeral self-signed certificate (no Windows Cert: provider).
            $rsa = [System.Security.Cryptography.RSA]::Create(2048)
            $req = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new(
                'CN=M365Assess-Test', $rsa,
                [System.Security.Cryptography.HashAlgorithmName]::SHA256,
                [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
            $script:testCert  = $req.CreateSelfSigned([System.DateTimeOffset]::UtcNow.AddDays(-1), [System.DateTimeOffset]::UtcNow.AddDays(1))
            $script:testThumb = $script:testCert.Thumbprint
        }

        AfterAll {
            Remove-Item -Path 'function:global:Get-MgContext' -ErrorAction SilentlyContinue
            Remove-Item -Path 'function:global:Connect-ExchangeOnline' -ErrorAction SilentlyContinue
            Remove-Item -Path 'function:global:Connect-IPPSSession' -ErrorAction SilentlyContinue
            Remove-Item -Path 'function:global:Invoke-MgGraphRequest' -ErrorAction SilentlyContinue
        }

        It 'omits Organization for interactive login and retains WAM by default' {
            & $script:scriptPath -Service ExchangeOnline -TenantId contoso.example
            Should -Invoke Connect-ExchangeOnline -ParameterFilter { -not $Organization -and $UserPrincipalName -eq 'admin@contoso.example' -and -not $DisableWAM }
        }
        It 'passes explicit DisableWAM to Exchange and Purview' {
            & $script:scriptPath -Service ExchangeOnline -DisableWAM
            & $script:scriptPath -Service Purview -DisableWAM
            Should -Invoke Connect-ExchangeOnline -ParameterFilter { $DisableWAM }
            Should -Invoke Connect-IPPSSession -ParameterFilter { $DisableWAM -and -not $Organization }
        }
        It 'keeps the original exception as InnerException when the connection fails' {
            Mock Connect-ExchangeOnline { throw [System.NullReferenceException]::new('Object reference not set to an instance of an object.') }
            # The script runs with ErrorActionPreference Stop, so the error is terminating.
            $connectError = $null
            try { & $script:scriptPath -Service ExchangeOnline } catch { $connectError = $_ }
            $connectError | Should -Not -BeNullOrEmpty
            $connectError.Exception.Message | Should -Match 'Failed to connect to ExchangeOnline'
            $connectError.Exception.InnerException | Should -BeOfType ([System.NullReferenceException])
        }
        It 'honors DisableWAM for Purview when device code falls back to interactive login' {
            & $script:scriptPath -Service Purview -UseDeviceCode -DisableWAM -WarningAction SilentlyContinue
            Should -Invoke Connect-IPPSSession -ParameterFilter { $DisableWAM }
        }
        It 'requires Graph before importing EXO' {
            Mock Get-MgContext { $null }
            { & $script:scriptPath -Service ExchangeOnline } | Should -Throw '*Connect Microsoft Graph*'
            Should -Invoke Import-Module -Times 0
            Should -Invoke Connect-ExchangeOnline -Times 0
        }
        It 'resolves the initial domain for certificate thumbprints too' -Skip:(-not $IsWindows) {
            & $script:scriptPath -Service ExchangeOnline -TenantId contoso.example -ClientId app-id -CertificateThumbprint AB12
            Should -Invoke Connect-ExchangeOnline -ParameterFilter { $Organization -eq 'contoso.onmicrosoft.com' -and $CertificateThumbprint -eq 'AB12' }
        }

        It 'Exchange Online with -Certificate connects with the object + resolved Organization' {
            & $script:scriptPath -Service 'ExchangeOnline' -TenantId '00000000-0000-0000-0000-000000000000' `
                -ClientId 'app-id' -Certificate $script:testCert -WarningAction SilentlyContinue
            Should -Invoke Connect-ExchangeOnline -ParameterFilter {
                $Certificate.Thumbprint -eq $script:testThumb -and
                $Organization -eq 'contoso.onmicrosoft.com' -and
                $AppId -eq 'app-id' -and
                -not $CertificateThumbprint
            }
        }

        It 'Purview with -Certificate connects with the object + resolved Organization' {
            & $script:scriptPath -Service 'Purview' -TenantId '00000000-0000-0000-0000-000000000000' `
                -ClientId 'app-id' -Certificate $script:testCert -WarningAction SilentlyContinue
            Should -Invoke Connect-IPPSSession -ParameterFilter {
                $Certificate.Thumbprint -eq $script:testThumb -and
                $Organization -eq 'contoso.onmicrosoft.com' -and
                $AppId -eq 'app-id'
            }
        }

        It 'resolves the initial domain via a RELATIVE Graph request (sovereign-cloud safe)' {
            & $script:scriptPath -Service 'ExchangeOnline' -TenantId '00000000-0000-0000-0000-000000000000' `
                -ClientId 'app-id' -Certificate $script:testCert -WarningAction SilentlyContinue
            Should -Invoke Invoke-MgGraphRequest -ParameterFilter {
                $Uri -notmatch '^https?://' -and $Uri -like '/v1.0/organization*'
            }
        }

        It 'uses -TenantId directly when it already is an initial domain (no Graph call)' {
            & $script:scriptPath -Service 'ExchangeOnline' -TenantId 'fabrikam.onmicrosoft.com' `
                -ClientId 'app-id' -Certificate $script:testCert -WarningAction SilentlyContinue
            Should -Invoke Connect-ExchangeOnline -ParameterFilter { $Organization -eq 'fabrikam.onmicrosoft.com' }
            Should -Not -Invoke Invoke-MgGraphRequest
        }

        It 'loads the certificate from -CertificatePath' {
            $certPwd = ConvertTo-SecureString 'p@ss' -AsPlainText -Force
            $pfxBytes = $script:testCert.Export([System.Security.Cryptography.X509Certificates.X509ContentType]::Pfx, $certPwd)
            $pfxPath  = Join-Path ([System.IO.Path]::GetTempPath()) ("m365a-test-{0}.pfx" -f [System.IO.Path]::GetRandomFileName())
            [System.IO.File]::WriteAllBytes($pfxPath, $pfxBytes)
            try {
                & $script:scriptPath -Service 'ExchangeOnline' -TenantId 'fabrikam.onmicrosoft.com' `
                    -ClientId 'app-id' -CertificatePath $pfxPath -CertificatePassword $certPwd -WarningAction SilentlyContinue
                Should -Invoke Connect-ExchangeOnline -ParameterFilter { $Certificate.Thumbprint -eq $script:testThumb }
            }
            finally { Remove-Item -Path $pfxPath -ErrorAction SilentlyContinue }
        }

        It 'uses -CertificateThumbprint on Windows' -Skip:(-not $IsWindows) {
            & $script:scriptPath -Service 'ExchangeOnline' -TenantId 'fabrikam.onmicrosoft.com' `
                -ClientId 'app-id' -CertificateThumbprint 'AB12CD34EF56' -WarningAction SilentlyContinue
            Should -Invoke Connect-ExchangeOnline -ParameterFilter {
                $CertificateThumbprint -eq 'AB12CD34EF56' -and -not $Certificate
            }
        }

        It 'throws for a bare thumbprint on Linux/macOS (Cert store is Windows-only)' -Skip:($IsWindows) {
            { & $script:scriptPath -Service 'ExchangeOnline' -TenantId 'fabrikam.onmicrosoft.com' `
                -ClientId 'app-id' -CertificateThumbprint 'AB12CD34EF56' -ErrorAction Stop } |
                Should -Throw -ExpectedMessage '*Windows-only*'
        }
    }
}
