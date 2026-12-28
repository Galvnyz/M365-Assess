BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Resolve-DnsRecord' {
    BeforeAll {
        # Reset the cached backend so each context can set its own
        $script:DnsBackend = $null
        . "$PSScriptRoot/../../src/M365-Assess/Common/Resolve-DnsRecord.ps1"
    }

    Context 'when using Resolve-DnsName backend (Windows)' {
        BeforeAll {
            $script:DnsBackend = $null
            . "$PSScriptRoot/../../src/M365-Assess/Common/Resolve-DnsRecord.ps1"
            # Resolve-DnsName only exists on Windows. A stand-in lets Pester mock it elsewhere.
            if (-not (Get-Command -Name Resolve-DnsName -ErrorAction SilentlyContinue)) {
                function Resolve-DnsName { [CmdletBinding()] param($Name, $Type, $Server, [switch]$DnsOnly) }
            }
            Mock Get-Command { [PSCustomObject]@{ Name = 'Resolve-DnsName' } } -ParameterFilter { $Name -eq 'Resolve-DnsName' }
            Mock Get-Command { $null } -ParameterFilter { $Name -eq 'dig' }
        }

        It 'Should return TXT records from Resolve-DnsName' {
            Mock Resolve-DnsName {
                @([PSCustomObject]@{
                    Name    = 'contoso.com'
                    Type    = 'TXT'
                    Strings = @('v=spf1 include:spf.protection.outlook.com -all')
                })
            }

            $result = Resolve-DnsRecord -Name 'contoso.com' -Type TXT
            $result | Should -Not -BeNullOrEmpty
            $result[0].Strings | Should -Contain 'v=spf1 include:spf.protection.outlook.com -all'
        }

        It 'Should return CNAME records from Resolve-DnsName' {
            Mock Resolve-DnsName {
                @([PSCustomObject]@{
                    Name     = 'selector1._domainkey.contoso.com'
                    Type     = 'CNAME'
                    NameHost = 'selector1-contoso._domainkey.contoso.onmicrosoft.com'
                })
            }

            $result = Resolve-DnsRecord -Name 'selector1._domainkey.contoso.com' -Type CNAME
            $result | Should -Not -BeNullOrEmpty
            $result[0].NameHost | Should -Be 'selector1-contoso._domainkey.contoso.onmicrosoft.com'
        }

        # Windows answers with the zone's SOA record when the name has no record of the type (#1449).
        It 'Should return nothing for <Type> when only an SOA record comes back' -ForEach @{ Type = 'MX' }, @{ Type = 'TXT' }, @{ Type = 'CNAME' } {
            Mock Resolve-DnsName { [PSCustomObject]@{ Name = 'contoso.com'; Type = 'SOA'; PrimaryServer = 'ns1.contoso.com' } }
            @(Resolve-DnsRecord -Name 'contoso.com' -Type $Type).Count | Should -Be 0
        }

        It 'Should keep the answer and drop the alias record for a TXT lookup' {
            Mock Resolve-DnsName {
                [PSCustomObject]@{ Name = '_dmarc.contoso.com'; Type = 'CNAME'; NameHost = 'contoso.dmarc.example' }
                [PSCustomObject]@{ Name = 'contoso.dmarc.example'; Type = 'TXT'; Strings = @('v=DMARC1; p=reject') }
            }
            $result = @(Resolve-DnsRecord -Name '_dmarc.contoso.com' -Type TXT)
            $result.Count | Should -Be 1
            $result[0].Strings | Should -Be 'v=DMARC1; p=reject'
        }

        It 'Should pass Server parameter when specified' {
            Mock Resolve-DnsName {
                @([PSCustomObject]@{ Name = 'test.com'; Type = 'TXT'; Strings = @('test') })
            }

            Resolve-DnsRecord -Name 'test.com' -Type TXT -Server '8.8.8.8'
            Should -Invoke Resolve-DnsName -Times 1 -ParameterFilter { $Server -eq '8.8.8.8' }
        }
    }

    Context 'when using dig backend (macOS/Linux)' {
        BeforeAll {
            $script:DnsBackend = $null
            . "$PSScriptRoot/../../src/M365-Assess/Common/Resolve-DnsRecord.ps1"
            # Define dig as a function so Pester can mock it (dig is an external binary)
            function dig { }
            Mock Get-Command { $null } -ParameterFilter { $Name -eq 'Resolve-DnsName' }
            Mock Get-Command { [PSCustomObject]@{ Name = 'dig' } } -ParameterFilter { $Name -eq 'dig' }
        }

        It 'Should parse dig TXT output into Strings property' {
            Mock dig { '"v=spf1 include:spf.protection.outlook.com -all"' }
            $script:LASTEXITCODE = 0

            $result = Resolve-DnsRecord -Name 'contoso.com' -Type TXT
            $result | Should -Not -BeNullOrEmpty
            $result[0].Strings | Should -Contain 'v=spf1 include:spf.protection.outlook.com -all'
            $result[0].Type | Should -Be 'TXT'
        }

        It 'Should parse dig CNAME output into NameHost property' {
            Mock dig { 'selector1-contoso._domainkey.contoso.onmicrosoft.com.' }
            $script:LASTEXITCODE = 0

            $result = Resolve-DnsRecord -Name 'selector1._domainkey.contoso.com' -Type CNAME
            $result | Should -Not -BeNullOrEmpty
            $result[0].NameHost | Should -Be 'selector1-contoso._domainkey.contoso.onmicrosoft.com'
        }

        It 'Should return null on empty dig output' {
            Mock dig { '' }
            $script:LASTEXITCODE = 0

            $result = Resolve-DnsRecord -Name 'nonexistent.com' -Type TXT
            $result | Should -BeNullOrEmpty
        }
    }

    Context 'when no DNS backend is available' {
        BeforeAll {
            $script:DnsBackend = $null
            . "$PSScriptRoot/../../src/M365-Assess/Common/Resolve-DnsRecord.ps1"
            # Force backend to None (simulates no Resolve-DnsName and no dig)
            $script:DnsBackend = 'None'
        }

        It 'Should return null with Continue error action' {
            $result = Resolve-DnsRecord -Name 'test.com' -Type TXT -ErrorAction Continue -WarningAction SilentlyContinue
            $result | Should -BeNullOrEmpty
        }

        It 'Should throw with Stop error action' {
            { Resolve-DnsRecord -Name 'test.com' -Type TXT -ErrorAction Stop } | Should -Throw -ExpectedMessage "*No DNS resolution backend*"
        }
    }

    Context 'parameter validation' {
        BeforeAll {
            $script:DnsBackend = $null
            . "$PSScriptRoot/../../src/M365-Assess/Common/Resolve-DnsRecord.ps1"
        }

        It 'Should reject invalid record types' {
            { Resolve-DnsRecord -Name 'test.com' -Type 'A' } | Should -Throw
        }

        It 'Should require Name parameter' {
            { Resolve-DnsRecord -Type 'TXT' } | Should -Throw
        }
    }
}

Describe 'Get-DmarcPolicy (#1427)' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Common/Resolve-DnsRecord.ps1"
        function New-TxtRecord { param([string[]]$Strings) [PSCustomObject]@{ Strings = $Strings } }
    }

    It 'reads <Record> as <Effective>, enforced: <Enforced>' -ForEach @(
        @{ Record = 'v=DMARC1; p=reject; rua=mailto:d@contoso.com'; Policy = 'reject'; Effective = 'reject'; Enforced = $true }
        @{ Record = 'v=DMARC1; p=quarantine'; Policy = 'quarantine'; Effective = 'quarantine'; Enforced = $true }
        @{ Record = 'v=DMARC1; p=none; sp=reject'; Policy = 'none'; Effective = 'none'; Enforced = $false }
        @{ Record = 'v=DMARC1; sp=reject; p=none'; Policy = 'none'; Effective = 'none'; Enforced = $false }
        @{ Record = 'v=DMARC1; sp=reject; rua=mailto:d@contoso.com'; Policy = 'none'; Effective = 'none'; Enforced = $false }
        @{ Record = 'v=DMARC1; p=rejct'; Policy = 'none'; Effective = 'none'; Enforced = $false }
        @{ Record = 'v=DMARC1; p=reject; pct=0'; Policy = 'reject'; Effective = 'quarantine'; Enforced = $false }
        @{ Record = 'v=DMARC1; p=quarantine; pct=0'; Policy = 'quarantine'; Effective = 'none'; Enforced = $false }
        @{ Record = 'v=DMARC1; p=reject; t=y'; Policy = 'reject'; Effective = 'quarantine'; Enforced = $false }
        @{ Record = 'v=DMARC1; p=reject; pct=50'; Policy = 'reject'; Effective = 'reject'; Enforced = $false }
        @{ Record = 'v=DMARC1; p=reject; pct=lots'; Policy = 'reject'; Effective = 'reject'; Enforced = $true }
        @{ Record = 'v = DMARC1 ;P = Reject '; Policy = 'reject'; Effective = 'reject'; Enforced = $true }
    ) {
        $result = Get-DmarcPolicy -Record (New-TxtRecord $Record)
        $result.RecordCount | Should -Be 1
        $result.Policy | Should -Be $Policy
        $result.EffectivePolicy | Should -Be $Effective
        $result.Enforced | Should -Be $Enforced
    }

    It 'joins a record that is split over several strings' {
        $result = Get-DmarcPolicy -Record (New-TxtRecord 'v=DMARC1; p=rej', 'ect; sp=no', 'ne; pct=25; rua=mailto:a@contoso.com; ruf=mailto:f@contoso.com')
        $result.Text | Should -Be 'v=DMARC1; p=reject; sp=none; pct=25; rua=mailto:a@contoso.com; ruf=mailto:f@contoso.com'
        $result.Policy | Should -Be 'reject'
        $result.SubdomainPolicy | Should -Be 'none'
        $result.Percentage | Should -Be 25
        $result.AggregateReport | Should -Be 'mailto:a@contoso.com'
        $result.ForensicReport | Should -Be 'mailto:f@contoso.com'
    }

    It 'gives subdomains the domain policy when there is no sp tag' {
        (Get-DmarcPolicy -Record (New-TxtRecord 'v=DMARC1; p=reject')).SubdomainPolicy | Should -Be 'reject'
    }

    It 'enforces nothing when there is more than one record' {
        $result = Get-DmarcPolicy -Record @((New-TxtRecord 'v=DMARC1; p=reject'), (New-TxtRecord 'v=DMARC1; p=reject'))
        $result.RecordCount | Should -Be 2
        $result.EffectivePolicy | Should -Be 'none'
        $result.Enforced | Should -BeFalse
    }

    It 'ignores TXT answers that are not DMARC records' {
        $other = @((New-TxtRecord 'google-site-verification=p=reject'), (New-TxtRecord 'v=DMARC10; p=reject'), [PSCustomObject]@{ Name = 'cname' })
        (Get-DmarcPolicy -Record $other).RecordCount | Should -Be 0
        (Get-DmarcPolicy -Record $null).RecordCount | Should -Be 0
        (Get-DmarcPolicy -Record ($other + (New-TxtRecord 'v=DMARC1; p=reject'))).Enforced | Should -BeTrue
    }
}
