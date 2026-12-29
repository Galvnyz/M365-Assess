BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Get-DnsSecurityConfig' {
    BeforeAll {
        # Stub the progress function so Add-Setting's guard passes
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        # Stub EXO/DNS cmdlets so Mock can find them
        function Get-AcceptedDomain { }
        function Resolve-DnsRecord { }
        function Get-DkimSigningConfig { }

        # Mock accepted domains with one authoritative domain
        Mock Get-AcceptedDomain {
            return @([PSCustomObject]@{
                DomainName = 'contoso.com'
                DomainType = 'Authoritative'
            })
        }

        # Mock cross-platform DNS resolution for SPF, DMARC, and MX
        Mock Resolve-DnsRecord {
            param($Name, $Type)
            if ($Name -eq 'contoso.com' -and $Type -eq 'TXT') {
                return @([PSCustomObject]@{
                    Strings = @('v=spf1 include:spf.protection.outlook.com -all')
                })
            }
            if ($Name -eq '_dmarc.contoso.com' -and $Type -eq 'TXT') {
                return @([PSCustomObject]@{
                    Strings = @('v=DMARC1; p=reject; rua=mailto:dmarc@contoso.com')
                })
            }
            if ($Name -eq 'contoso.com' -and $Type -eq 'MX') {
                return @([PSCustomObject]@{
                    NameExchange = 'contoso-com.mail.protection.outlook.com'
                    Preference   = 10
                })
            }
            return $null
        }

        # Mock Get-Command for Update-CheckProgress guard
        Mock Get-Command {
            param($Name, $ErrorAction)
            if ($Name -eq 'Update-CheckProgress') {
                return [PSCustomObject]@{ Name = 'Update-CheckProgress' }
            }
            return $null
        }

        # DKIM is now checked via try/catch instead of Get-Command guard
        Mock Get-DkimSigningConfig {
            return @([PSCustomObject]@{
                Domain  = 'contoso.com'
                Enabled = $true
            })
        }

        # Run the collector by dot-sourcing it
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-DnsSecurityConfig.ps1"
    }

    It 'Returns a non-empty settings list' {
        $settings.Count | Should -BeGreaterThan 0
    }

    It 'All settings have required properties' {
        foreach ($s in $settings) {
            $s.PSObject.Properties.Name | Should -Contain 'Category'
            $s.PSObject.Properties.Name | Should -Contain 'Setting'
            $s.PSObject.Properties.Name | Should -Contain 'Status'
            $s.PSObject.Properties.Name | Should -Contain 'CurrentValue'
            $s.PSObject.Properties.Name | Should -Contain 'RecommendedValue'
            $s.PSObject.Properties.Name | Should -Contain 'CheckId'
        }
    }

    It 'All Status values are valid' {
        $validStatuses = @('Pass', 'Fail', 'Warning', 'Review', 'Info', 'N/A', 'Skipped')
        foreach ($s in $settings) {
            $s.Status | Should -BeIn $validStatuses `
                -Because "Setting '$($s.Setting)' has status '$($s.Status)'"
        }
    }

    It 'All non-empty CheckIds follow naming convention' {
        $withCheckId = $settings | Where-Object { $_.CheckId -and $_.CheckId.Trim() -ne '' }
        $withCheckId.Count | Should -BeGreaterThan 0
        foreach ($s in $withCheckId) {
            $s.CheckId | Should -Match '^[A-Z]+(-[A-Z0-9]+)+-\d{3}(\.\d+)?$' `
                -Because "CheckId '$($s.CheckId)' should follow convention"
        }
    }

    It 'All CheckIds use the DNS- prefix' {
        $withCheckId = $settings | Where-Object { $_.CheckId -and $_.CheckId.Trim() -ne '' }
        foreach ($s in $withCheckId) {
            $s.CheckId | Should -Match '^DNS-' `
                -Because "CheckId '$($s.CheckId)' should start with DNS-"
        }
    }

    It 'SPF check passes for properly configured domain' {
        $check = $settings | Where-Object { $_.Setting -eq 'SPF Records' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'DKIM check passes for properly configured domain' {
        $check = $settings | Where-Object { $_.Setting -eq 'DKIM Signing' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'DMARC check passes for domain with p=reject' {
        $check = $settings | Where-Object { $_.Setting -eq 'DMARC Records' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'MX check passes when MX points to Exchange Online' {
        $check = $settings | Where-Object { $_.Setting -eq 'MX Records' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
        $check.CurrentValue | Should -Match 'Exchange Online'
    }

    It 'SPF enforcement passes for -all' {
        $check = $settings | Where-Object { $_.Setting -eq 'SPF Enforcement' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
        $check.CheckId | Should -Match '^DNS-SPF-002'
    }

    It 'MTA-STS fails when no _mta-sts record is published' {
        $check = $settings | Where-Object { $_.Setting -eq 'MTA-STS Policy' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
        $check.CheckId | Should -Match '^DNS-MTASTS-001'
        $check.CurrentValue | Should -Match 'no _mta-sts record'
        $check.CurrentValue | Should -Match 'TLS-RPT not published: contoso.com'
    }

    It 'Produces exactly 6 settings (SPF, SPF enforcement, DKIM, DMARC, MX, MTA-STS)' {
        $settings.Count | Should -Be 6
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-DnsSecurityConfig - Missing Records' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        # Stub EXO/DNS cmdlets so Mock can find them
        function Get-AcceptedDomain { }
        function Resolve-DnsRecord { }
        function Get-DkimSigningConfig { }

        Mock Get-AcceptedDomain {
            return @([PSCustomObject]@{
                DomainName = 'example.com'
                DomainType = 'Authoritative'
            })
        }

        # No DNS records found
        Mock Resolve-DnsRecord {
            return $null
        }

        Mock Get-Command {
            param($Name, $ErrorAction)
            if ($Name -eq 'Get-DkimSigningConfig') {
                return [PSCustomObject]@{ Name = 'Get-DkimSigningConfig' }
            }
            if ($Name -eq 'Update-CheckProgress') {
                return [PSCustomObject]@{ Name = 'Update-CheckProgress' }
            }
            return $null
        }

        Mock Get-DkimSigningConfig {
            return @()
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-DnsSecurityConfig.ps1"
    }

    It 'SPF check fails when no SPF record exists' {
        $check = $settings | Where-Object { $_.Setting -eq 'SPF Records' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'DKIM check fails when not configured' {
        $check = $settings | Where-Object { $_.Setting -eq 'DKIM Signing' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'DMARC check fails when no DMARC record exists' {
        $check = $settings | Where-Object { $_.Setting -eq 'DMARC Records' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'DMARC remediation says what to do, not the issue label (#1085)' {
        $check = $settings | Where-Object { $_.Setting -eq 'DMARC Records' }
        $check.Remediation | Should -Match '^Add a DMARC record for: '
        $check.Remediation | Should -Not -Match 'missing:'
    }

    It 'MX check fails when no MX record exists' {
        $check = $settings | Where-Object { $_.Setting -eq 'MX Records' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-DnsSecurityConfig - Third-party MX relay' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-AcceptedDomain { }
        function Resolve-DnsRecord { }
        function Get-DkimSigningConfig { }

        Mock Get-AcceptedDomain {
            return @([PSCustomObject]@{
                DomainName = 'fabrikam.com'
                DomainType = 'Authoritative'
            })
        }

        Mock Resolve-DnsRecord {
            param($Name, $Type)
            if ($Name -eq 'fabrikam.com' -and $Type -eq 'TXT') {
                return @([PSCustomObject]@{ Strings = @('v=spf1 include:spf.protection.outlook.com -all') })
            }
            if ($Name -eq '_dmarc.fabrikam.com' -and $Type -eq 'TXT') {
                return @([PSCustomObject]@{ Strings = @('v=DMARC1; p=reject;') })
            }
            if ($Name -eq 'fabrikam.com' -and $Type -eq 'MX') {
                # MX points to Proofpoint, not Exchange Online
                return @([PSCustomObject]@{
                    NameExchange = 'fabrikam.com.pphosted.com'
                    Preference   = 10
                })
            }
            return $null
        }

        Mock Get-Command {
            param($Name, $ErrorAction)
            if ($Name -eq 'Update-CheckProgress') {
                return [PSCustomObject]@{ Name = 'Update-CheckProgress' }
            }
            return $null
        }

        Mock Get-DkimSigningConfig {
            return @([PSCustomObject]@{ Domain = 'fabrikam.com'; Enabled = $true })
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-DnsSecurityConfig.ps1"
    }

    It 'MX check warns when MX points to a third-party relay' {
        $check = $settings | Where-Object { $_.Setting -eq 'MX Records' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Warning'
        $check.CurrentValue | Should -Match 'pphosted'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-DnsSecurityConfig - .onmicrosoft.com filtering' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function Get-AcceptedDomain { }
        function Resolve-DnsRecord { }
        function Get-DkimSigningConfig { }

        # Return one real domain plus one Microsoft-managed .onmicrosoft.com domain
        Mock Get-AcceptedDomain {
            return @(
                [PSCustomObject]@{ DomainName = 'contoso.com'; DomainType = 'Authoritative' }
                [PSCustomObject]@{ DomainName = 'contoso.onmicrosoft.com'; DomainType = 'Authoritative' }
            )
        }

        Mock Resolve-DnsRecord {
            param($Name, $Type)
            if ($Name -eq 'contoso.com' -and $Type -eq 'TXT') {
                return @([PSCustomObject]@{ Strings = @('v=spf1 include:spf.protection.outlook.com -all') })
            }
            if ($Name -eq '_dmarc.contoso.com' -and $Type -eq 'TXT') {
                return @([PSCustomObject]@{ Strings = @('v=DMARC1; p=reject; rua=mailto:dmarc@contoso.com') })
            }
            return $null
        }

        Mock Get-Command {
            param($Name, $ErrorAction)
            if ($Name -eq 'Update-CheckProgress') {
                return [PSCustomObject]@{ Name = 'Update-CheckProgress' }
            }
            return $null
        }

        Mock Get-DkimSigningConfig {
            return @([PSCustomObject]@{ Domain = 'contoso.com'; Enabled = $true })
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-DnsSecurityConfig.ps1"
    }

    It 'should produce a Pass verdict when the real domain passes (not penalized for .onmicrosoft.com)' {
        $check = $settings | Where-Object { $_.Setting -eq 'SPF Records' }
        $check.Status | Should -Be 'Pass'
    }

    It 'should report 1/1 in CurrentValue -- .onmicrosoft.com excluded from domain count' {
        $check = $settings | Where-Object { $_.Setting -eq 'SPF Records' }
        $check.CurrentValue | Should -Match '1/1'
    }

    It 'should not attempt DNS resolution for .onmicrosoft.com' {
        Should -Invoke Resolve-DnsRecord -ParameterFilter { $Name -like '*onmicrosoft*' } -Times 0 -Exactly
    }

    It 'DKIM check passes for the real domain only' {
        $check = $settings | Where-Object { $_.Setting -eq 'DKIM Signing' }
        $check.Status | Should -Be 'Pass'
    }

    It 'DMARC check passes for the real domain only' {
        $check = $settings | Where-Object { $_.Setting -eq 'DMARC Records' }
        $check.Status | Should -Be 'Pass'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-DnsSecurityConfig - SERVFAIL zone detection' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-AcceptedDomain { }
        function Resolve-DnsRecord { }
        function Get-DkimSigningConfig { }
        function Test-DnsZoneAvailable { }

        Mock Get-AcceptedDomain {
            return @(
                [PSCustomObject]@{ DomainName = 'healthy.com';  DomainType = 'Authoritative' }
                [PSCustomObject]@{ DomainName = 'broken.com'; DomainType = 'Authoritative' }
            )
        }

        # Test-DnsZoneAvailable returns $false only for broken.com
        Mock Test-DnsZoneAvailable {
            param($Name, $Server)
            return $Name -ne 'broken.com'
        }

        Mock Get-Command {
            param($Name, $ErrorAction)
            if ($Name -eq 'Update-CheckProgress')    { return [PSCustomObject]@{ Name = 'Update-CheckProgress' } }
            if ($Name -eq 'Test-DnsZoneAvailable')   { return [PSCustomObject]@{ Name = 'Test-DnsZoneAvailable' } }
            return $null
        }

        Mock Resolve-DnsRecord {
            param($Name, $Type)
            if ($Name -eq 'healthy.com' -and $Type -eq 'TXT') {
                return @([PSCustomObject]@{ Strings = @('v=spf1 include:spf.protection.outlook.com -all') })
            }
            if ($Name -eq '_dmarc.healthy.com' -and $Type -eq 'TXT') {
                return @([PSCustomObject]@{ Strings = @('v=DMARC1; p=reject;') })
            }
            if ($Name -eq 'healthy.com' -and $Type -eq 'MX') {
                return @([PSCustomObject]@{ NameExchange = 'healthy-com.mail.protection.outlook.com'; Preference = 10 })
            }
            return $null
        }

        Mock Get-DkimSigningConfig {
            return @([PSCustomObject]@{ Domain = 'healthy.com'; Enabled = $true })
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-DnsSecurityConfig.ps1"
    }

    It 'Emits DNS-ZONE-001 Fail finding for the broken zone' {
        $check = $settings | Where-Object { $_.Setting -eq 'DNS Zone Health' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
        $check.CurrentValue | Should -Match 'broken.com'
    }

    It 'DNS-ZONE-001 CheckId follows naming convention' {
        $check = $settings | Where-Object { $_.Setting -eq 'DNS Zone Health' }
        $check.CheckId | Should -Match '^DNS-ZONE-001'
    }

    It 'Broken domain is excluded from SPF check results' {
        $check = $settings | Where-Object { $_.Setting -eq 'SPF Records' }
        $check | Should -Not -BeNullOrEmpty
        $check.CurrentValue | Should -Not -Match 'broken.com'
    }

    It 'Healthy domain still passes all checks' {
        $spf   = $settings | Where-Object { $_.Setting -eq 'SPF Records' }
        $dkim  = $settings | Where-Object { $_.Setting -eq 'DKIM Signing' }
        $dmarc = $settings | Where-Object { $_.Setting -eq 'DMARC Records' }
        $mx    = $settings | Where-Object { $_.Setting -eq 'MX Records' }
        $spf.Status   | Should -Be 'Pass'
        $dkim.Status  | Should -Be 'Pass'
        $dmarc.Status | Should -Be 'Pass'
        $mx.Status    | Should -Be 'Pass'
    }

    It 'SPF count reflects evaluated domains only (excludes broken zone)' {
        $check = $settings | Where-Object { $_.Setting -eq 'SPF Records' }
        $check.CurrentValue | Should -Match '1/1'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-DnsSecurityConfig - Null MX (RFC 7505) and defensive lockdown' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-AcceptedDomain { }
        function Resolve-DnsRecord { }
        function Get-DkimSigningConfig { }

        Mock Get-AcceptedDomain {
            return @(
                # Sending domain: full EXO config
                [PSCustomObject]@{ DomainName = 'send.com';   DomainType = 'Authoritative' }
                # Parked/non-sending domain: null SPF + null MX + DMARC reject
                [PSCustomObject]@{ DomainName = 'parked.com'; DomainType = 'Authoritative' }
            )
        }

        Mock Get-Command {
            param($Name, $ErrorAction)
            if ($Name -eq 'Update-CheckProgress') { return [PSCustomObject]@{ Name = 'Update-CheckProgress' } }
            return $null  # Test-DnsZoneAvailable returns $null -> SERVFAIL pre-pass skipped
        }

        Mock Resolve-DnsRecord {
            param($Name, $Type)
            switch ("$Name|$Type") {
                'send.com|TXT'          { return @([PSCustomObject]@{ Strings = @('v=spf1 include:spf.protection.outlook.com -all') }) }
                '_dmarc.send.com|TXT'   { return @([PSCustomObject]@{ Strings = @('v=DMARC1; p=reject;') }) }
                'send.com|MX'           { return @([PSCustomObject]@{ NameExchange = 'send-com.mail.protection.outlook.com'; Preference = 10 }) }
                'parked.com|TXT'        { return @([PSCustomObject]@{ Strings = @('v=spf1 -all') }) }
                '_dmarc.parked.com|TXT' { return @([PSCustomObject]@{ Strings = @('v=DMARC1; p=reject;') }) }
                'parked.com|MX'         { return @([PSCustomObject]@{ NameExchange = '.'; Preference = 0 }) }
                default                 { return $null }
            }
        }

        Mock Get-DkimSigningConfig {
            return @([PSCustomObject]@{ Domain = 'send.com'; Enabled = $true })
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-DnsSecurityConfig.ps1"
    }

    It 'MX check passes when parked domain has RFC 7505 null MX' {
        $check = $settings | Where-Object { $_.Setting -eq 'MX Records' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'MX CurrentValue notes the null MX (non-sending) domain' {
        $check = $settings | Where-Object { $_.Setting -eq 'MX Records' }
        $check.CurrentValue | Should -Match 'null MX'
    }

    It 'Parked domain is excluded from DKIM evaluation' {
        $check = $settings | Where-Object { $_.Setting -eq 'DKIM Signing' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
        # Only send.com evaluated: 1/1
        $check.CurrentValue | Should -Match '1/1'
    }

    It 'SPF check passes (null SPF v=spf1 -all is a valid SPF record)' {
        $check = $settings | Where-Object { $_.Setting -eq 'SPF Records' }
        $check.Status | Should -Be 'Pass'
    }

    It 'Emits DNS-LOCKDOWN-001 Pass for fully locked-down parked domain' {
        $check = $settings | Where-Object { $_.Setting -eq 'Non-Sending Domain Lockdown' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
        $check.CurrentValue | Should -Match 'parked.com'
    }

    It 'DNS-LOCKDOWN-001 CheckId follows naming convention' {
        $check = $settings | Where-Object { $_.Setting -eq 'Non-Sending Domain Lockdown' }
        $check.CheckId | Should -Match '^DNS-LOCKDOWN-001'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-DnsSecurityConfig - Partial lockdown (null MX but no null SPF)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-AcceptedDomain { }
        function Resolve-DnsRecord { }
        function Get-DkimSigningConfig { }

        Mock Get-AcceptedDomain {
            # Domain has null MX but normal SPF (not a null/defensive SPF)
            return @([PSCustomObject]@{ DomainName = 'partial.com'; DomainType = 'Authoritative' })
        }

        Mock Get-Command {
            param($Name, $ErrorAction)
            if ($Name -eq 'Update-CheckProgress') { return [PSCustomObject]@{ Name = 'Update-CheckProgress' } }
            return $null
        }

        Mock Resolve-DnsRecord {
            param($Name, $Type)
            switch ("$Name|$Type") {
                'partial.com|TXT'          { return @([PSCustomObject]@{ Strings = @('v=spf1 include:spf.protection.outlook.com -all') }) }
                '_dmarc.partial.com|TXT'   { return @([PSCustomObject]@{ Strings = @('v=DMARC1; p=reject;') }) }
                'partial.com|MX'           { return @([PSCustomObject]@{ NameExchange = '.'; Preference = 0 }) }
                default                    { return $null }
            }
        }

        Mock Get-DkimSigningConfig {
            return @()
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-DnsSecurityConfig.ps1"
    }

    It 'MX still passes for null MX domain' {
        $check = $settings | Where-Object { $_.Setting -eq 'MX Records' }
        $check.Status | Should -Be 'Pass'
    }

    It 'DNS-LOCKDOWN-001 is NOT emitted without null SPF' {
        $check = $settings | Where-Object { $_.Setting -eq 'Non-Sending Domain Lockdown' }
        $check | Should -BeNullOrEmpty
    }

    It 'DKIM check fails because SPF is not null (domain appears to send but has no DKIM)' {
        $check = $settings | Where-Object { $_.Setting -eq 'DKIM Signing' }
        $check.Status | Should -Be 'Fail'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

# #1050: when every zone fails, nothing was checked, so no "0/0" Pass.
Describe 'Get-DnsSecurityConfig - every zone SERVFAIL (#1050)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-AcceptedDomain { }
        function Resolve-DnsRecord { }
        function Get-DkimSigningConfig { }
        function Test-DnsZoneAvailable { }

        Mock Get-AcceptedDomain {
            return @([PSCustomObject]@{ DomainName = 'broken.com'; DomainType = 'Authoritative' })
        }
        Mock Test-DnsZoneAvailable { return $false }
        Mock Get-Command {
            param($Name, $ErrorAction)
            if ($Name -eq 'Update-CheckProgress')  { return [PSCustomObject]@{ Name = 'Update-CheckProgress' } }
            if ($Name -eq 'Test-DnsZoneAvailable') { return [PSCustomObject]@{ Name = 'Test-DnsZoneAvailable' } }
            return $null
        }
        Mock Resolve-DnsRecord { return $null }
        Mock Get-DkimSigningConfig { return @() }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-DnsSecurityConfig.ps1"
    }

    It 'reports <_> as Unknown, not Pass 0/0' -ForEach @('SPF Records', 'SPF Enforcement', 'DKIM Signing', 'DMARC Records', 'MX Records', 'MTA-STS Policy') {
        $name = $_
        $check = $settings | Where-Object { $_.Setting -eq $name }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Unknown'
        $check.CurrentValue | Should -Match 'no domain could be checked'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-DnsSecurityConfig - only non-sending domains (#1050)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-AcceptedDomain { }
        function Resolve-DnsRecord { }
        function Test-DnsZoneAvailable { }
        function Get-DkimSigningConfig { }

        Mock Test-DnsZoneAvailable { return $true }  # never ask real DNS about a made-up domain
        Mock Get-AcceptedDomain {
            return @([PSCustomObject]@{ DomainName = 'parked.com'; DomainType = 'Authoritative' })
        }
        Mock Resolve-DnsRecord {
            param($Name, $Type)
            if ($Name -eq 'parked.com' -and $Type -eq 'TXT') { return @([PSCustomObject]@{ Strings = @('v=spf1 -all') }) }
            return $null
        }
        Mock Get-DkimSigningConfig { return @() }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-DnsSecurityConfig.ps1"
    }

    It 'reports DKIM as not applicable instead of Pass 0/0' {
        $check = $settings | Where-Object { $_.Setting -eq 'DKIM Signing' }
        $check.Status | Should -Be 'NotApplicable'
        $check.CurrentValue | Should -Match 'No sending domains'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-DnsSecurityConfig - SPF enforcement (DNS-SPF-002)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-AcceptedDomain { }
        function Resolve-DnsRecord { }
        function Test-DnsZoneAvailable { }
        function Get-DkimSigningConfig { }

        $script:spfDomains = @('soft-dmarc.com', 'soft-nodmarc.com', 'plusall.com', 'noall.com', 'twice.com', 'toomany.com', 'redirect.com', 'question.com')
        Mock Test-DnsZoneAvailable { return $true }  # never ask real DNS about a made-up domain
        Mock Get-AcceptedDomain {
            return @($script:spfDomains | ForEach-Object { [PSCustomObject]@{ DomainName = $_; DomainType = 'Authoritative' } })
        }
        Mock Resolve-DnsRecord {
            param($Name, $Type)
            $txt = {
                param([string[]]$Values)
                return @($Values | ForEach-Object { [PSCustomObject]@{ Strings = @($_) } })
            }
            if ($Type -eq 'MX' -and $script:spfDomains -contains $Name) {
                return @([PSCustomObject]@{ NameExchange = "$($Name -replace '\.', '-').mail.protection.outlook.com"; Preference = 0 })
            }
            if ($Type -ne 'TXT') { return $null }
            switch ($Name) {
                'soft-dmarc.com'         { return & $txt 'v=spf1 include:spf.protection.outlook.com ~all' }
                'soft-nodmarc.com'       { return & $txt 'v=spf1 include:spf.protection.outlook.com ~all' }
                'plusall.com'            { return & $txt 'v=spf1 include:spf.protection.outlook.com +all' }
                'question.com'           { return & $txt 'v=spf1 ip4:192.0.2.1 ?all' }
                'noall.com'              { return & $txt 'v=spf1 ip4:192.0.2.1' }
                'twice.com'              { return & $txt @('v=spf1 -all', 'v=spf1 include:spf.protection.outlook.com -all') }
                'toomany.com'            { return & $txt 'v=spf1 include:big.toomany.com mx -all' }
                'big.toomany.com'        { return & $txt 'v=spf1 a:h1.x a:h2.x a:h3.x a:h4.x a:h5.x a:h6.x a:h7.x a:h8.x a:h9.x -all' }
                'redirect.com'           { return & $txt 'v=spf1 redirect=_spf.redirect.com' }
                '_spf.redirect.com'      { return & $txt 'v=spf1 ip4:192.0.2.10 -all' }
                'spf.protection.outlook.com' { return & $txt 'v=spf1 ip4:40.92.0.0/15 ip4:40.107.0.0/16 -all' }
                '_dmarc.soft-dmarc.com'  { return & $txt 'v=DMARC1; p=reject;' }
                '_dmarc.soft-nodmarc.com' { return & $txt 'v=DMARC1; p=none;' }
            }
            return $null
        }
        Mock Get-DkimSigningConfig { return @() }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-DnsSecurityConfig.ps1"
        $script:spfCheck = $settings | Where-Object { $_.Setting -eq 'SPF Enforcement' }
    }

    It 'fails overall when any domain has an ineffective SPF record' {
        $script:spfCheck.Status | Should -Be 'Fail'
        $script:spfCheck.CurrentValue | Should -Match '^2/8 domains enforce SPF'
    }

    It 'flags <Domain> as <Reason>' -ForEach @(
        @{ Domain = 'plusall.com';      Reason = '\+all authorizes any server' }
        @{ Domain = 'question.com';     Reason = '\?all is neutral' }
        @{ Domain = 'noall.com';        Reason = 'no all mechanism' }
        @{ Domain = 'twice.com';        Reason = '2 SPF records, PermError' }
        @{ Domain = 'toomany.com';      Reason = '11 DNS lookups, limit 10, PermError' }
        @{ Domain = 'soft-nodmarc.com'; Reason = '~all without enforcing DMARC' }
    ) {
        $script:spfCheck.CurrentValue | Should -Match ([regex]::Escape($Domain) + ' \(' + $Reason)
    }

    It 'accepts ~all behind DMARC p=reject and follows redirect= to its -all' {
        $script:spfCheck.CurrentValue | Should -Not -Match 'soft-dmarc\.com \('
        $script:spfCheck.CurrentValue | Should -Not -Match 'redirect\.com \('
    }

    It 'does not change DNS-SPF-001, which only checks that a record exists' {
        ($settings | Where-Object { $_.Setting -eq 'SPF Records' }).Status | Should -Be 'Pass'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-DnsSecurityConfig - SPF soft fail without DMARC enforcement' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-AcceptedDomain { }
        function Resolve-DnsRecord { }
        function Test-DnsZoneAvailable { }
        function Get-DkimSigningConfig { }

        Mock Test-DnsZoneAvailable { return $true }  # never ask real DNS about a made-up domain
        Mock Get-AcceptedDomain { return @([PSCustomObject]@{ DomainName = 'soft.com'; DomainType = 'Authoritative' }) }
        Mock Resolve-DnsRecord {
            param($Name, $Type)
            if ($Name -eq 'soft.com' -and $Type -eq 'TXT') { return @([PSCustomObject]@{ Strings = @('v=spf1 include:spf.protection.outlook.com ~all') }) }
            if ($Name -eq '_dmarc.soft.com' -and $Type -eq 'TXT') { return @([PSCustomObject]@{ Strings = @('v=DMARC1; p=quarantine;') }) }
            return $null
        }
        Mock Get-DkimSigningConfig { return @() }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-DnsSecurityConfig.ps1"
    }

    It 'passes ~all when DMARC is at p=quarantine' {
        ($settings | Where-Object { $_.Setting -eq 'SPF Enforcement' }).Status | Should -Be 'Pass'
    }

    It 'skips MTA-STS as not applicable when no domain has an MX record' {
        $check = $settings | Where-Object { $_.Setting -eq 'MTA-STS Policy' }
        $check.Status | Should -Be 'NotApplicable'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-DnsSecurityConfig - SPF enforcement with no SPF records' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-AcceptedDomain { }
        function Resolve-DnsRecord { }
        function Test-DnsZoneAvailable { }
        function Get-DkimSigningConfig { }

        Mock Test-DnsZoneAvailable { return $true }  # never ask real DNS about a made-up domain
        Mock Get-AcceptedDomain { return @([PSCustomObject]@{ DomainName = 'bare.com'; DomainType = 'Authoritative' }) }
        Mock Resolve-DnsRecord { return $null }
        Mock Get-DkimSigningConfig { return @() }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-DnsSecurityConfig.ps1"
    }

    It 'leaves the missing record to DNS-SPF-001 and reports not applicable' {
        $check = $settings | Where-Object { $_.Setting -eq 'SPF Enforcement' }
        $check.Status | Should -Be 'NotApplicable'
        $check.Remediation | Should -Match 'DNS-SPF-001'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-DnsSecurityConfig - MTA-STS (DNS-MTASTS-001)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-AcceptedDomain { }
        function Resolve-DnsRecord { }
        function Test-DnsZoneAvailable { }
        function Get-DkimSigningConfig { }

        $script:stsDomains = @('enforced.com', 'testing.com', 'wrongmx.com', 'unreachable.com', 'nonemode.com', 'parked.com')
        Mock Test-DnsZoneAvailable { return $true }  # never ask real DNS about a made-up domain
        Mock Get-AcceptedDomain {
            return @($script:stsDomains | ForEach-Object { [PSCustomObject]@{ DomainName = $_; DomainType = 'Authoritative' } })
        }
        Mock Resolve-DnsRecord {
            param($Name, $Type)
            if ($Type -eq 'MX') {
                if ($Name -eq 'parked.com') { return @([PSCustomObject]@{ NameExchange = '.'; Preference = 0 }) }
                if ($script:stsDomains -contains $Name) {
                    return @([PSCustomObject]@{ NameExchange = "$($Name -replace '\.', '-').mail.protection.outlook.com."; Preference = 0 })
                }
                return $null
            }
            if ($Type -ne 'TXT') { return $null }
            if ($script:stsDomains -contains $Name) { return @([PSCustomObject]@{ Strings = @('v=spf1 -all') }) }
            if ($Name -like '_dmarc.*') { return @([PSCustomObject]@{ Strings = @('v=DMARC1; p=reject;') }) }
            if ($Name -like '_mta-sts.*' -and $Name -ne '_mta-sts.parked.com') {
                return @([PSCustomObject]@{ Strings = @('v=STSv1; id=20261218T000000;') })
            }
            if ($Name -eq '_smtp._tls.enforced.com') { return @([PSCustomObject]@{ Strings = @('v=TLSRPTv1; rua=mailto:tls@enforced.com') }) }
            return $null
        }
        Mock Invoke-WebRequest {
            $policy = switch -Wildcard ($Uri) {
                '*mta-sts.enforced.com/*'    { "version: STSv1`r`nmode: enforce`r`nmx: *.mail.protection.outlook.com`r`nmax_age: 604800" }
                '*mta-sts.testing.com/*'     { "version: STSv1`nmode: testing`nmx: *.mail.protection.outlook.com`nmax_age: 86400" }
                '*mta-sts.wrongmx.com/*'     { "version: STSv1`nmode: enforce`nmx: mail.example.net`nmax_age: 86400" }
                '*mta-sts.nonemode.com/*'    { "version: STSv1`nmode: none`nmax_age: 86400" }
                default { throw 'connection refused' }
            }
            return [PSCustomObject]@{ Content = $policy; StatusCode = 200 }
        }
        Mock Get-DkimSigningConfig { return @() }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-DnsSecurityConfig.ps1"
        $script:stsCheck = $settings | Where-Object { $_.Setting -eq 'MTA-STS Policy' }
    }

    It 'fails overall and counts only mail-receiving domains (null MX excluded)' {
        $script:stsCheck.Status | Should -Be 'Fail'
        $script:stsCheck.CurrentValue | Should -Match '^1/5 domains enforce MTA-STS'
        $script:stsCheck.CurrentValue | Should -Not -Match 'parked\.com \('
    }

    It 'reports <Domain> as <Reason>' -ForEach @(
        @{ Domain = 'testing.com';     Reason = 'mode: testing' }
        @{ Domain = 'wrongmx.com';     Reason = 'enforce policy does not list MX wrongmx-com\.mail\.protection\.outlook\.com' }
        @{ Domain = 'unreachable.com'; Reason = 'policy not reachable' }
        @{ Domain = 'nonemode.com';    Reason = 'mode: none' }
    ) {
        $script:stsCheck.CurrentValue | Should -Match ([regex]::Escape($Domain) + ' \(' + $Reason)
    }

    It 'notes domains without TLS-RPT but does not score them' {
        $script:stsCheck.CurrentValue | Should -Match 'TLS-RPT not published: .*testing\.com'
        $script:stsCheck.CurrentValue | Should -Not -Match 'TLS-RPT not published:[^)]*enforced\.com'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-DnsSecurityConfig - MTA-STS enforced everywhere' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-AcceptedDomain { }
        function Resolve-DnsRecord { }
        function Test-DnsZoneAvailable { }
        function Get-DkimSigningConfig { }

        Mock Test-DnsZoneAvailable { return $true }  # never ask real DNS about a made-up domain
        Mock Get-AcceptedDomain { return @([PSCustomObject]@{ DomainName = 'secure.com'; DomainType = 'Authoritative' }) }
        Mock Resolve-DnsRecord {
            param($Name, $Type)
            if ($Name -eq 'secure.com' -and $Type -eq 'MX') { return @([PSCustomObject]@{ NameExchange = 'secure-com.mail.protection.outlook.com'; Preference = 0 }) }
            if ($Name -eq '_mta-sts.secure.com') { return @([PSCustomObject]@{ Strings = @('v=STSv1; id=1;') }) }
            if ($Name -eq '_smtp._tls.secure.com') { return @([PSCustomObject]@{ Strings = @('v=TLSRPTv1; rua=mailto:tls@secure.com') }) }
            return $null
        }
        Mock Invoke-WebRequest {
            return [PSCustomObject]@{ Content = "version: STSv1`nmode: enforce`nmx: *.mail.protection.outlook.com`nmax_age: 604800"; StatusCode = 200 }
        }
        Mock Get-DkimSigningConfig { return @() }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-DnsSecurityConfig.ps1"
    }

    It 'passes when every receiving domain enforces a policy that covers its MX' {
        $check = $settings | Where-Object { $_.Setting -eq 'MTA-STS Policy' }
        $check.Status | Should -Be 'Pass'
        $check.CurrentValue | Should -Be '1/1 domains enforce MTA-STS'
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly -Scope Describe -ParameterFilter { $Uri -eq 'https://mta-sts.secure.com/.well-known/mta-sts.txt' }
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-DnsSecurityConfig - onmicrosoft.com / onmicrosoft.us are the only domains (#1242)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-AcceptedDomain { }
        function Resolve-DnsRecord { }
        function Get-DkimSigningConfig { }
        Mock Resolve-DnsRecord { return $null }
        Mock Get-Command { return $null }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        $onlyOnMicrosoft = @(
            [PSCustomObject]@{ DomainName = 'fixture.onmicrosoft.com'; DomainType = 'Authoritative' }
            # GCC High / DoD initial domain
            [PSCustomObject]@{ DomainName = 'fixture.onmicrosoft.us'; DomainType = 'Authoritative' }
        )
        . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-DnsSecurityConfig.ps1" -AcceptedDomains $onlyOnMicrosoft -DkimConfigs @()
    }

    It 'reports SPF, DKIM and DMARC as NotApplicable, not Unknown or Review' {
        foreach ($name in 'SPF Records', 'DKIM Signing', 'DMARC Records') {
            $check = $settings | Where-Object { $_.Setting -eq $name }
            $check | Should -Not -BeNullOrEmpty -Because "$name should be emitted"
            $check.Status | Should -Be 'NotApplicable'
            $check.CurrentValue | Should -Match 'only onmicrosoft'
        }
    }

    It 'does not tell the reader to connect Exchange Online' {
        @($settings | Where-Object { "$($_.Remediation)$($_.Limitations)" -match 'connect Exchange Online' }) | Should -BeNullOrEmpty
    }

    It 'does not resolve DNS for onmicrosoft.com' {
        Should -Invoke Resolve-DnsRecord -Times 0 -Exactly -Scope Describe
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-DnsSecurityConfig - accepted domains unreadable (#1242)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-AcceptedDomain { }
        function Resolve-DnsRecord { }
        Mock Get-AcceptedDomain { throw 'Exchange Online is not connected' }
        Mock Get-Command { return $null }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-DnsSecurityConfig.ps1" 3>$null
    }

    It 'keeps Unknown when the domain list could not be read' {
        $check = $settings | Where-Object { $_.Setting -eq 'SPF Records' }
        $check.Status | Should -Be 'Unknown'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-DnsSecurityConfig - no Exchange Online plan (#1246)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-AcceptedDomain { }
        function Resolve-DnsRecord { }
        function Test-DnsZoneAvailable { }
        function Get-DkimSigningConfig { }
        Mock Test-DnsZoneAvailable { return $true }  # never ask real DNS about a made-up domain
        Mock Resolve-DnsRecord { return $null }
        Mock Get-DkimSigningConfig { throw 'should not be called' }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        $domains = @([PSCustomObject]@{ DomainName = 'fixture.example'; DomainType = 'Authoritative' })
        . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-DnsSecurityConfig.ps1" -AcceptedDomains $domains -ExchangeNotLicensed
    }

    It 'reports DKIM as NotLicensed without reading DKIM configuration' {
        $check = $settings | Where-Object { $_.Setting -eq 'DKIM Signing' }
        $check.Status | Should -Be 'NotLicensed'
        Should -Invoke Get-DkimSigningConfig -Times 0 -Exactly -Scope Describe
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-DnsSecurityConfig - DMARC records that do not fully enforce (#1427)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-AcceptedDomain { }
        function Resolve-DnsRecord { }
        function Test-DnsZoneAvailable { }
        function Get-DkimSigningConfig { }

        Mock Test-DnsZoneAvailable { return $true }  # never ask real DNS about a made-up domain
        Mock Get-AcceptedDomain { return @([PSCustomObject]@{ DomainName = 'contoso.com'; DomainType = 'Authoritative' }) }
        Mock Get-DkimSigningConfig { return @() }
        Mock Resolve-DnsRecord {
            param($Name, $Type)
            if ($Name -eq 'contoso.com' -and $Type -eq 'TXT') { return @([PSCustomObject]@{ Strings = @('v=spf1 include:spf.protection.outlook.com ~all') }) }
            if ($Name -eq '_dmarc.contoso.com' -and $Type -eq 'TXT') { return @($script:dmarcAnswer | ForEach-Object { [PSCustomObject]@{ Strings = @($_) } }) }
            return $null
        }

        function Get-DnsResult {
            param([object[]]$Answer)
            $script:dmarcAnswer = $Answer
            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-DnsSecurityConfig.ps1" | Out-Null
            @{
                Dmarc = $settings | Where-Object { $_.Setting -eq 'DMARC Records' }
                Spf   = $settings | Where-Object { $_.Setting -eq 'SPF Enforcement' }
            }
        }
    }

    It '<Name>: DMARC <Dmarc>, SPF ~all <Spf>' -ForEach @(
        @{ Name = 'full enforcement'; Answer = @('v=DMARC1; p=reject; rua=mailto:d@contoso.com'); Dmarc = 'Pass'; Spf = 'Pass'; Says = '1/1' }
        @{ Name = 'sp=reject behind p=none'; Answer = @('v=DMARC1; p=none; sp=reject'); Dmarc = 'Fail'; Spf = 'Warning'; Says = 'p=none' }
        @{ Name = 'pct=0'; Answer = @('v=DMARC1; p=reject; pct=0'); Dmarc = 'Warning'; Spf = 'Warning'; Says = 'pct=0' }
        @{ Name = 'pct=50'; Answer = @('v=DMARC1; p=reject; pct=50'); Dmarc = 'Warning'; Spf = 'Warning'; Says = 'pct=50' }
        @{ Name = 'quarantine at pct=0'; Answer = @('v=DMARC1; p=quarantine; pct=0'); Dmarc = 'Fail'; Spf = 'Warning'; Says = 'pct=0' }
        @{ Name = 'testing mode'; Answer = @('v=DMARC1; p=reject; t=y'); Dmarc = 'Warning'; Spf = 'Warning'; Says = 't=y' }
        @{ Name = 'open subdomains'; Answer = @('v=DMARC1; p=reject; sp=none'); Dmarc = 'Warning'; Spf = 'Pass'; Says = 'sp=none' }
        @{ Name = 'two records'; Answer = @('v=DMARC1; p=reject', 'v=DMARC1; p=quarantine'); Dmarc = 'Fail'; Spf = 'Warning'; Says = '2 records' }
        @{ Name = 'pct in the second string'; Answer = @(, @('v=DMARC1; p=reject; rua=mailto:d@contoso.com; ', 'pct=10')); Dmarc = 'Warning'; Spf = 'Warning'; Says = 'pct=10' }
    ) {
        $result = Get-DnsResult -Answer $Answer
        $result.Dmarc.Status | Should -Be $Dmarc
        $result.Dmarc.CurrentValue | Should -Match ([regex]::Escape($Says))
        $result.Spf.Status | Should -Be $Spf
    }

    It 'tells the reader to remove the extra record' {
        (Get-DnsResult -Answer @('v=DMARC1; p=reject', 'v=DMARC1; p=reject')).Dmarc.Remediation | Should -Match 'one DMARC record'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-DnsSecurityConfig - MX hosts and missing MX records (#1439, #1449)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/Resolve-DnsRecord.ps1"
        Mock Invoke-WebRequest { throw 'offline' }

        function Get-MxResult {
            param([hashtable]$MxHost)
            $script:mxHost = $MxHost
            Mock Resolve-DnsRecord {
                if ($Type -eq 'MX' -and $script:mxHost[$Name]) { return [PSCustomObject]@{ Type = 'MX'; NameExchange = $script:mxHost[$Name]; Preference = 0 } }
                if ($Type -eq 'TXT' -and $Name -notlike '_*') { return [PSCustomObject]@{ Type = 'TXT'; Strings = @('v=spf1 include:spf.protection.outlook.com -all') } }
            }
            $rows = @($MxHost.Keys | Sort-Object | ForEach-Object { [PSCustomObject]@{ DomainName = $_; DomainType = 'Authoritative' } })
            $null = . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-DnsSecurityConfig.ps1" -AcceptedDomains $rows -DkimConfigs @()
            $settings | Where-Object { $_.Setting -eq 'MX Records' }
        }
    }

    It 'accepts <MxName>' -ForEach @(
        @{ MxName = 'contoso-com.mail.protection.outlook.com' }
        @{ MxName = 'contoso-com.mail.protection.office365.us' }
        @{ MxName = 'contoso-com.a-v1.mx.microsoft' }
        @{ MxName = 'contoso-com.mail.protection.outlook.com.' }
    ) {
        (Get-MxResult -MxHost @{ 'contoso.com' = $MxName }).Status | Should -Be 'Pass'
    }

    It 'does not accept a host that only contains the name' {
        (Get-MxResult -MxHost @{ 'contoso.com' = 'mail.protection.outlook.com.relay.example' }).Status | Should -Be 'Warning'
    }

    It 'says that a domain has no MX record instead of naming a relay' {
        $check = Get-MxResult -MxHost @{ 'contoso.com' = 'contoso-com.mail.protection.outlook.com'; 'fabrikam.com' = $null }
        $check.Status | Should -Be 'Fail'
        $check.CurrentValue | Should -Match 'no MX record: fabrikam\.com'
        $check.Remediation | Should -Match 'null MX'
    }

    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
}

Describe 'Get-DnsSecurityConfig - domains in a fixed order (#1406)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/Resolve-DnsRecord.ps1"
        Mock Invoke-WebRequest { throw 'offline' }
        Mock Resolve-DnsRecord { }
        function Get-Value {
            param([string[]]$InOrder)
            $rows = @($InOrder | ForEach-Object { [PSCustomObject]@{ DomainName = $_; DomainType = 'Authoritative' } })
            $null = . "$PSScriptRoot/../../src/M365-Assess/Exchange-Online/Get-DnsSecurityConfig.ps1" -AcceptedDomains $rows -DkimConfigs @()
            ($settings | ForEach-Object { "$($_.Setting)=$($_.CurrentValue)" }) -join "`n"
        }
    }

    It 'gives the same values when Exchange returns the domains in another order' {
        $value = Get-Value -InOrder 'fabrikam.com', 'contoso.com', 'tailspin.com'
        $value | Should -Match 'missing: contoso\.com, fabrikam\.com, tailspin\.com'
        Get-Value -InOrder 'tailspin.com', 'fabrikam.com', 'contoso.com' | Should -Be $value
    }

    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
}
