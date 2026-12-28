BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Invoke-DnsAuthentication' {
    BeforeAll {
        # Stub external commands
        function Get-MgContext { }
        function Get-AcceptedDomain { }
        . "$PSScriptRoot/../../src/M365-Assess/Common/Resolve-DnsRecord.ps1"  # Get-DmarcPolicy
        function Resolve-DnsRecord { }
        function Show-CollectorResult { }
        function Export-AssessmentCsv { return 0 }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/Invoke-DnsAuthentication.ps1"

        Mock Write-Host { }
        Mock Write-AssessmentLog { }
        Mock Show-CollectorResult { }
    }

    Context 'when runDnsAuthentication is false' {
        BeforeAll {
            $script:runDnsAuthentication = $false
            $summaryResults = [System.Collections.Generic.List[PSCustomObject]]::new()
            $issues = [System.Collections.Generic.List[PSCustomObject]]::new()
            $dnsCollector = @{ Name = '12-DNS-Email-Authentication'; Label = 'DNS Email Authentication' }

            Invoke-DnsAuthentication -AssessmentFolder $TestDrive -ProjectRoot $TestDrive -SummaryResults $summaryResults -Issues $issues -DnsCollector $dnsCollector
        }

        It 'should not add any summary results' {
            $summaryResults.Count | Should -Be 0
        }

        It 'should not add any issues' {
            $issues.Count | Should -Be 0
        }
    }

    Context 'when runDnsAuthentication is true but no accepted domains' {
        BeforeAll {
            $script:runDnsAuthentication = $true
            $script:cachedAcceptedDomains = @()
            $summaryResults = [System.Collections.Generic.List[PSCustomObject]]::new()
            $issues = [System.Collections.Generic.List[PSCustomObject]]::new()
            $dnsCollector = @{ Name = '12-DNS-Email-Authentication'; Label = 'DNS Email Authentication' }

            Mock Get-AcceptedDomain { return @() }

            Invoke-DnsAuthentication -AssessmentFolder $TestDrive -ProjectRoot $TestDrive -SummaryResults $summaryResults -Issues $issues -DnsCollector $dnsCollector
        }

        It 'should not produce summary results when no domains available' {
            $summaryResults.Count | Should -Be 0
        }
    }

    Context 'when accepted domains exist and DNS resolves successfully' {
        BeforeAll {
            $script:runDnsAuthentication = $true
            $script:cachedAcceptedDomains = @(
                [PSCustomObject]@{ DomainName = 'contoso.com'; DomainType = 'Authoritative'; Default = $true }
            )
            $script:cachedDkimConfigs = @(
                [PSCustomObject]@{ Domain = 'contoso.com'; Enabled = $true }
            )
            $script:dnsPrefetchJobs = $null

            $summaryResults = [System.Collections.Generic.List[PSCustomObject]]::new()
            $issues = [System.Collections.Generic.List[PSCustomObject]]::new()
            $dnsCollector = @{ Name = '12-DNS-Email-Authentication'; Label = 'DNS Email Authentication' }
            $assessmentFolder = $TestDrive
            $projectRoot = Join-Path $PSScriptRoot '../../src/M365-Assess'

            # Create a mock DNS Security Config script
            $dnsSecScript = Join-Path $projectRoot 'Exchange-Online/Get-DnsSecurityConfig.ps1'

            Mock Export-AssessmentCsv { return 1 }

            # Mock Resolve-DnsRecord for various record types
            Mock Resolve-DnsRecord {
                [PSCustomObject]@{ Strings = @('v=spf1 include:spf.protection.outlook.com -all') }
            } -ParameterFilter { $Type -eq 'TXT' -and $Name -notlike '_dmarc.*' -and $Name -notlike '_mta-sts.*' -and $Name -notlike '_smtp._tls.*' }

            Mock Resolve-DnsRecord {
                [PSCustomObject]@{ Strings = @('v=DMARC1; p=reject; rua=mailto:dmarc@contoso.com') }
            } -ParameterFilter { $Type -eq 'TXT' -and $Name -like '_dmarc.*' }

            Mock Resolve-DnsRecord {
                [PSCustomObject]@{ NameHost = 'selector1-contoso-com._domainkey.contoso.onmicrosoft.com' }
            } -ParameterFilter { $Type -eq 'CNAME' -and $Name -like 'selector1.*' }

            Mock Resolve-DnsRecord {
                [PSCustomObject]@{ NameHost = 'selector2-contoso-com._domainkey.contoso.onmicrosoft.com' }
            } -ParameterFilter { $Type -eq 'CNAME' -and $Name -like 'selector2.*' }

            Mock Resolve-DnsRecord { $null } -ParameterFilter { $Name -like '_mta-sts.*' }
            Mock Resolve-DnsRecord { $null } -ParameterFilter { $Name -like '_smtp._tls.*' }

            # We need the DNS Security Config script path to exist for the & call
            # but we can't easily mock script invocation -- let it fail gracefully
            # The DNS Authentication enumeration (the main path we test) runs separately
        }

        It 'should add summary results for DNS collectors' {
            Invoke-DnsAuthentication -AssessmentFolder $assessmentFolder -ProjectRoot $projectRoot -SummaryResults $summaryResults -Issues $issues -DnsCollector $dnsCollector
            # At minimum, the DNS Security Config and DNS Authentication collectors add entries
            $summaryResults.Count | Should -BeGreaterOrEqual 1
        }

        It 'should set section to Email' {
            $emailResults = $summaryResults | Where-Object { $_.Section -eq 'Email' }
            $emailResults | Should -Not -BeNullOrEmpty
        }
    }

    Context 'when accepted domains include .onmicrosoft.com' {
        BeforeAll {
            $script:runDnsAuthentication = $true
            $script:cachedAcceptedDomains = @(
                [PSCustomObject]@{ DomainName = 'contoso.com'; DomainType = 'Authoritative'; Default = $true }
                [PSCustomObject]@{ DomainName = 'contoso.onmicrosoft.com'; DomainType = 'Authoritative'; Default = $false }
            )
            $script:cachedDkimConfigs = $null
            $script:dnsPrefetchJobs = $null

            $summaryResults = [System.Collections.Generic.List[PSCustomObject]]::new()
            $issues = [System.Collections.Generic.List[PSCustomObject]]::new()
            $dnsCollector = @{ Name = '12-DNS-Email-Authentication'; Label = 'DNS Email Authentication' }
            $assessmentFolder = $TestDrive
            $projectRoot = Join-Path $PSScriptRoot '../../src/M365-Assess'

            Mock Export-AssessmentCsv { return 1 }
            Mock Resolve-DnsRecord { $null }

            Invoke-DnsAuthentication -AssessmentFolder $assessmentFolder -ProjectRoot $projectRoot -SummaryResults $summaryResults -Issues $issues -DnsCollector $dnsCollector
        }

        It 'should not attempt DNS resolution for .onmicrosoft.com domains' {
            Should -Invoke Resolve-DnsRecord -ParameterFilter { $Name -like '*onmicrosoft*' } -Times 0 -Exactly
        }

        It 'should complete without issues' {
            $issues.Count | Should -Be 0
        }
    }

    Context 'when Get-AcceptedDomain throws (fallback from cache)' {
        BeforeAll {
            $script:runDnsAuthentication = $true
            $script:cachedAcceptedDomains = $null
            $script:graphVerifiedDomains = $null
            $summaryResults = [System.Collections.Generic.List[PSCustomObject]]::new()
            $issues = [System.Collections.Generic.List[PSCustomObject]]::new()
            $dnsCollector = @{ Name = '12-DNS-Email-Authentication'; Label = 'DNS Email Authentication' }

            Mock Get-AcceptedDomain { throw 'EXO not connected' }
        }

        It 'should log a warning and skip without error' {
            { Invoke-DnsAuthentication -AssessmentFolder $TestDrive -ProjectRoot $TestDrive -SummaryResults $summaryResults -Issues $issues -DnsCollector $dnsCollector } | Should -Not -Throw
            Should -Invoke Write-AssessmentLog -ParameterFilter { $Level -eq 'WARN' }
        }
    }

    Context 'when Exchange Online is unavailable but Graph verified domains are known' {
        BeforeAll {
            $script:runDnsAuthentication = $true
            $script:cachedAcceptedDomains = $null
            $script:cachedDkimConfigs = $null
            $script:dnsPrefetchJobs = $null
            $script:graphVerifiedDomains = @(
                [PSCustomObject]@{ DomainName = 'contoso.com'; DomainType = 'Authoritative' }
                [PSCustomObject]@{ DomainName = 'contoso.onmicrosoft.com'; DomainType = 'Authoritative' }
            )
            $summaryResults = [System.Collections.Generic.List[PSCustomObject]]::new()
            $issues = [System.Collections.Generic.List[PSCustomObject]]::new()
            $dnsCollector = @{ Name = '12-DNS-Email-Authentication'; Label = 'DNS Email Authentication' }
            $projectRoot = Join-Path $PSScriptRoot '../../src/M365-Assess'

            Mock Get-AcceptedDomain { throw 'EXO not connected' }
            Mock Export-AssessmentCsv { return 1 }
            Mock Resolve-DnsRecord { $null }

            Invoke-DnsAuthentication -AssessmentFolder $TestDrive -ProjectRoot $projectRoot -SummaryResults $summaryResults -Issues $issues -DnsCollector $dnsCollector
        }

        AfterAll {
            $script:graphVerifiedDomains = $null
        }

        It 'still checks the custom domain, not the onmicrosoft one' {
            Should -Invoke Export-AssessmentCsv -Scope Context -ParameterFilter {
                $Label -eq 'DNS Email Authentication' -and @($Data).Count -eq 1 -and @($Data)[0].Domain -eq 'contoso.com'
            }
        }

        It 'records the DNS collectors in the summary' {
            @($summaryResults | Where-Object { $_.Collector -eq 'DNS Email Authentication' }).Count | Should -Be 1
        }
    }

    Context 'when a DMARC record does not protect the domain (#1427)' {
        BeforeAll {
            $script:runDnsAuthentication = $true
            $script:cachedDkimConfigs = $null
            $script:dnsPrefetchJobs = $null
            $script:cachedAcceptedDomains = @(foreach ($name in 'none.example', 'zero.example', 'double.example', 'split.example', 'good.example') {
                [PSCustomObject]@{ DomainName = $name; DomainType = 'Authoritative'; Default = $false }
            })
            $script:dnsRows = $null
            Mock Test-DnsZoneAvailable { $true }  # never ask real DNS about a made-up domain
            Mock Invoke-WebRequest { throw 'no web requests in tests' }
            Mock Export-AssessmentCsv { if ($Path -like '*12-DNS*') { $script:dnsRows = $Data }; return 1 }
            Mock Resolve-DnsRecord {
                param($Name, $Type)
                $answers = @(switch ($Name) {
                    '_dmarc.none.example'   { , @('v=DMARC1; sp=reject; p=none') }
                    '_dmarc.zero.example'   { , @('v=DMARC1; p=reject; pct=0') }
                    '_dmarc.double.example' { , @('v=DMARC1; p=reject'); , @('v=DMARC1; p=reject') }
                    '_dmarc.split.example'  { , @('v=DMARC1; p=quaran', 'tine; pct=100') }
                    '_dmarc.good.example'   { , @('v=DMARC1; p=reject; rua=mailto:d@good.example') }
                })
                foreach ($strings in $answers) { [PSCustomObject]@{ Strings = $strings } }
            }
            $dnsParams = @{
                AssessmentFolder = $TestDrive
                ProjectRoot      = Join-Path $PSScriptRoot '../../src/M365-Assess'
                SummaryResults   = [System.Collections.Generic.List[PSCustomObject]]::new()
                Issues           = [System.Collections.Generic.List[PSCustomObject]]::new()
                DnsCollector     = @{ Name = '12-DNS-Email-Authentication'; Label = 'DNS Email Authentication' }
            }
            Invoke-DnsAuthentication @dnsParams
        }

        # The report counts a domain as enforcing when DMARCPolicy is exactly
        # "reject" or "quarantine", so anything weaker needs more than that word.
        It 'shows <Domain> as "<Policy>"' -ForEach @(
            @{ Domain = 'none.example'; Policy = 'none (monitoring only)' }
            @{ Domain = 'zero.example'; Policy = 'reject (pct=0)' }
            @{ Domain = 'double.example'; Policy = 'none (2 records, all ignored)' }
            @{ Domain = 'split.example'; Policy = 'quarantine' }
            @{ Domain = 'good.example'; Policy = 'reject' }
        ) {
            ($script:dnsRows | Where-Object Domain -EQ $Domain).DMARCPolicy | Should -Be $Policy
        }
    }
}
