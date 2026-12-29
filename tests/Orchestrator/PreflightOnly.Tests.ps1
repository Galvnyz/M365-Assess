Describe 'Invoke-M365Assessment -PreflightOnly' {
    BeforeAll {
        # Exercise the public command and real access checks in an isolated
        # module tree. No real connection script or collector is reachable.
        $source = "$PSScriptRoot/../../src/M365-Assess"
        $root = Join-Path $TestDrive 'module'
        $null = New-Item -ItemType Directory -Path "$root/Common" -Force
        foreach ($file in 'Invoke-M365Assessment.ps1', 'M365-Assess.psd1', 'Common/ReportSources.ps1') {
            Copy-Item -LiteralPath "$source/$file" -Destination "$root/$file"
        }
        Set-Content "$root/Common/Connect-Service.ps1" -Value {
            param($Service, $Scopes)
            $probe.connections.Add($Service)
            if ($Service -eq $probe.deny) { throw 'Synthetic denial' }
            if ($Service -eq 'Graph') { $probe.scopes = @($Scopes | Where-Object { $_ -ne $probe.omit }) }
        }.ToString()
        . "$root/Invoke-M365Assessment.ps1"
        foreach ($file in 'AssessmentHelpers', 'AssessmentMaps', 'Test-GraphPermissions', 'Connect-RequiredService') {
            . "$source/Orchestrator/$file.ps1"
        }
        function Show-InteractiveWizard { throw 'Unexpected wizard' }
        function Test-ModuleCompatibility {
            param($Section, [switch]$CheckOnly)
            if (-not $CheckOnly) { throw 'Unexpected module repair' }
            @{ Passed = $true; Section = $Section }
        }
        function Test-BlockedScripts { $true }
        function Get-MgContext { [pscustomobject]@{ AuthType = 'Delegated'; Scopes = $probe.scopes; TenantId = 'tenant' } }
        function Get-MgOrganization {
            [pscustomobject]@{ Id = 'tenant'; VerifiedDomains = @([pscustomobject]@{ IsInitial = $true; Name = 'example.onmicrosoft.com' }) }
        }
        function Get-ConnectionInformation { @() }
        function Disconnect-MgGraph { $probe.disconnects.Add('Graph') }
        function Disconnect-ExchangeOnline { $probe.disconnects.Add('Exchange') }
        Mock Write-Host {}
    }

    BeforeEach {
        $probe = @{
            connections = [System.Collections.Generic.List[string]]::new()
            disconnects = [System.Collections.Generic.List[string]]::new()
        }
        $options = @{
            PreflightOnly = $true; NonInteractive = $true; UseDeviceCode = $true
            TenantId = '11111111-1111-1111-1111-111111111111'; M365Environment = 'commercial'
            OutputFolder = Join-Path $TestDrive 'output'
        }
    }

    It 'returns a single result and leaves only a log and permission record outside assessment history' {
        $result = Invoke-M365Assessment @options -Section Tenant -WarningVariable warnings -WarningAction SilentlyContinue
        @($result).Count | Should -Be 1
        $result.Status | Should -Be 'Verified'
        $warnings -join ' ' | Should -Not -Match 'progress display disabled'
        $result.OutputFolder | Split-Path -Leaf | Should -BeLike 'Preflight_*'
        @(Get-ChildItem -LiteralPath $result.OutputFolder).Count | Should -Be 2
        (Get-Content $result.PermissionsPath -Raw | ConvertFrom-Json).sections.Tenant.ok | Should -BeTrue
        (Get-ChildItem -LiteralPath $options.OutputFolder -Directory -Filter 'Assessment_*') | Should -BeNullOrEmpty
        $probe.connections -join ',' | Should -Be 'Graph'
        $probe.disconnects -join ',' | Should -Be 'Graph'
    }

    It 'uses a saved profile without updating its last-used timestamp' {
        $null = New-Item -ItemType Directory -Path "$root/Setup" -Force
        Copy-Item "$source/Setup/Get-M365ConnectionProfile.ps1" -Destination "$root/Setup/"
        Set-Content "$root/Setup/Save-M365ConnectionProfile.ps1" -Value "throw 'Unexpected profile update'"
        function Resolve-ProfileConfigPath { Join-Path $root '.m365assess.json' }
        $profile = '{"profiles":{"Example":{"tenantId":"example.org","authMethod":"DeviceCode","environment":"commercial","lastUsed":"original"}}}'
        Set-Content (Resolve-ProfileConfigPath) -Value $profile
        $result = Invoke-M365Assessment -ConnectionProfile Example -Section Tenant -PreflightOnly -OutputFolder $options.OutputFolder -WarningAction SilentlyContinue
        $result.Status | Should -Be 'Verified'
        Get-Content (Resolve-ProfileConfigPath) | Should -Be $profile
        $probe.connections -join ',' | Should -Be 'Graph'
    }

    It 'retains a missing delegated permission after a successful connection' {
        $probe.omit = 'Domain.Read.All'
        $result = Invoke-M365Assessment @options -Section Tenant -WarningAction SilentlyContinue
        $result.Status | Should -Be 'NeedsAttention'
        $result.AffectedSections | Should -Contain 'Tenant'
        (Get-Content $result.PermissionsPath -Raw | ConvertFrom-Json).sections.Tenant.missing | Should -Contain $probe.omit
    }

    It 'attributes a missing tenant lookup scope to Graph sections that need it at sign-in' {
        $probe.omit = 'Organization.Read.All'
        $result = Invoke-M365Assessment @options -Section Intune, PowerPlatform -WarningAction SilentlyContinue
        $result.Status | Should -Be 'NeedsAttention'
        $result.AffectedSections | Should -Be @('Intune')
        $result.ManualReview | Should -Be @('PowerPlatform')
    }

    It 'drops Purview from mixed section dependencies and keeps the Graph check' {
        $result = Invoke-M365Assessment @options -Section SOC2 -SkipPurview -WarningAction SilentlyContinue
        $probe.connections -join ',' | Should -Be 'Graph'
        $result.Services.name | Should -Be 'Graph'
        $result.Status | Should -Be 'Verified'
    }

    It 'does not silently switch a managed identity check to browser sign-in for Purview' {
        $options.Remove('UseDeviceCode')
        $result = Invoke-M365Assessment @options -ManagedIdentity -Section SOC2 -WarningAction SilentlyContinue
        $probe.connections -join ',' | Should -Be 'Graph'
        $result.Status | Should -Be 'NeedsAttention'
        $result.Issues.Action | Should -Match 'certificate authentication'
    }

    It 'does not report a known unlicensed Teams service as a permission failure' {
        Mock Get-Module { [pscustomobject]@{ Name = 'MicrosoftTeams' } } -ParameterFilter { $Name -eq 'MicrosoftTeams' }
        Mock Get-MgOrganization { $script:tenantLicenses = @{ ActiveServicePlans = @('OTHER') } }
        $result = Invoke-M365Assessment @options -Section Collaboration -WarningAction SilentlyContinue
        ($result.Services | Where-Object name -eq 'Teams').status | Should -Be 'NotLicensed'
        $result.Status | Should -Be 'Verified'
        $result.AffectedSections | Should -BeNullOrEmpty
    }

    It 'limits sign-ins to selected services and reports an unverified Exchange session' {
        $result = Invoke-M365Assessment @options -Section Email, Security -SkipPurview -WarningAction SilentlyContinue
        $probe.connections -join ',' | Should -Be 'Graph,ExchangeOnline'
        $result.Status | Should -Be 'NeedsAttention'
        $result.Services.name | Should -Not -Contain 'Purview'
        $result.AffectedSections | Should -Contain 'Email'
        $probe.disconnects | Should -Contain 'Exchange'
    }

    It 'reports a failed connection and never attempts dependent sign-ins' {
        $probe.deny = 'Graph'
        $result = Invoke-M365Assessment @options -Section Security -WarningAction SilentlyContinue
        $probe.connections -join ',' | Should -Be 'Graph'
        $result.Status | Should -Be 'NeedsAttention'
        $result.AffectedSections | Should -Contain 'Security'
        $result.Issues.Count | Should -BeGreaterThan 0
        Join-Path $result.OutputFolder '_Assessment-Issues.log' | Should -Exist
    }

    It 'flags sections that require separate access checks' {
        $result = Invoke-M365Assessment @options -Section PowerBI -WarningAction SilentlyContinue
        $probe.connections.Count | Should -Be 0
        $result.Status | Should -Be 'ManualReview'
        $result.ManualReview | Should -Contain 'PowerBI'
    }

    # Issue #1432: the module keeps these values between runs.
    It 'forgets the domains of the previous tenant when a new run starts' {
        $script:cachedAcceptedDomains = @([pscustomobject]@{ DomainName = 'first-tenant.example' })
        $script:cachedDkimConfigs = @([pscustomobject]@{ Domain = 'first-tenant.example' })
        $script:graphVerifiedDomains = @([pscustomobject]@{ DomainName = 'first-tenant.example' })
        $script:dnsPrefetchJobs = @([pscustomobject]@{ Domain = 'first-tenant.example' })
        $null = Invoke-M365Assessment @options -Section Tenant -WarningAction SilentlyContinue

        . "$source/Common/Resolve-DnsRecord.ps1"
        . "$source/Orchestrator/Invoke-DnsAuthentication.ps1"
        function Get-AcceptedDomain { throw 'Exchange Online is not connected' }
        function Export-AssessmentCsv { param($Path, $Data, $Label) }
        $script:runDnsAuthentication = $true
        $script:dnsData = [System.Collections.Generic.List[object]]::new()
        Mock Export-AssessmentCsv { foreach ($row in $Data) { $script:dnsData.Add($row) }; 0 }
        Mock Resolve-DnsRecord { $null }
        Mock Test-DnsZoneAvailable { $true }
        $dns = @{
            AssessmentFolder = "$TestDrive"; ProjectRoot = $source; DnsCollector = @{ Name = '12-DNS-Email-Authentication'; Label = 'DNS Email Authentication' }
            SummaryResults = [System.Collections.Generic.List[PSCustomObject]]::new(); Issues = [System.Collections.Generic.List[PSCustomObject]]::new()
        }
        Invoke-DnsAuthentication @dns
        foreach ($name in 'cachedAcceptedDomains', 'cachedDkimConfigs', 'dnsPrefetchJobs') { Get-Variable -Name $name -Scope Script -ValueOnly | Should -BeNullOrEmpty }
        @($script:graphVerifiedDomains.DomainName) | Should -Be @('example.onmicrosoft.com')
        $script:dnsData | ConvertTo-Json -Depth 5 | Should -Not -Match 'first-tenant'
    }

    # Issue #1442: the wizard's answer was dropped, so the normal sign-in opened.
    It 'signs in with a device code when the wizard was told to' -Skip:(-not [Environment]::UserInteractive) {
        function Show-InteractiveWizard { @{ TenantId = 'example.org'; Section = @('Tenant'); OutputFolder = $options.OutputFolder; UseDeviceCode = $true } }
        # Called just before the first connection, with the run's own variables in reach.
        function Test-ModuleCompatibility { $probe.deviceCode = [bool]$UseDeviceCode; @{ Passed = $false } }
        $null = Invoke-M365Assessment -M365Environment commercial -WarningAction SilentlyContinue
        $probe.deviceCode | Should -BeTrue
    }

    It 'disconnects on an error writing the permission record' {
        Mock Update-PermissionDeficitsAccess { throw 'Cannot finish access record' }
        { Invoke-M365Assessment @options -Section Tenant -WarningAction SilentlyContinue } | Should -Throw '*Cannot finish access record*'
        $probe.disconnects -join ',' | Should -Be 'Graph'
    }

    It 'rejects conflicting modes before sign-in' {
        { Invoke-M365Assessment @options -DryRun } | Should -Throw '*-PreflightOnly*'
        { Invoke-M365Assessment -TenantId 'example.org' -PreflightOnly -SkipConnection } | Should -Throw '*-PreflightOnly*'
        { Invoke-M365Assessment @options -AutoBaseline } | Should -Throw '*-PreflightOnly*'
        { Invoke-M365Assessment -PreflightOnly } | Should -Throw '*-TenantId*'
        $probe.connections.Count | Should -Be 0
    }
}
