BeforeAll {
    . (Join-Path $PSScriptRoot '../../src/M365-Assess/Common/Get-RedactionRules.ps1')
}

Describe 'Get-RedactionToken (D4 #788)' {
    It 'produces deterministic tokens (same input -> same output)' {
        $a = Get-RedactionToken -Value 'alice@contoso.com' -Prefix 'user'
        $b = Get-RedactionToken -Value 'alice@contoso.com' -Prefix 'user'
        $a | Should -Be $b
    }

    It 'is case-insensitive on the input value (UPNs are case-insensitive in M365)' {
        $a = Get-RedactionToken -Value 'Alice@Contoso.com' -Prefix 'user'
        $b = Get-RedactionToken -Value 'alice@contoso.com' -Prefix 'user'
        $a | Should -Be $b
    }

    It 'produces different tokens for different inputs' {
        $a = Get-RedactionToken -Value 'alice@contoso.com' -Prefix 'user'
        $b = Get-RedactionToken -Value 'bob@contoso.com'   -Prefix 'user'
        $a | Should -Not -Be $b
    }

    It 'uses the requested prefix' {
        Get-RedactionToken -Value 'x' -Prefix 'user' | Should -Match '^<user-[0-9a-f]{8}>$'
        Get-RedactionToken -Value 'x' -Prefix 'ip'   | Should -Match '^<ip-[0-9a-f]{8}>$'
        Get-RedactionToken -Value 'x' -Prefix 'guid' | Should -Match '^<guid-[0-9a-f]{8}>$'
    }
}

Describe 'Invoke-RedactionRules (D4 #788)' {

    Context 'UPN / email redaction' {
        It 'replaces a UPN with a deterministic user-hash token' {
            $out = Invoke-RedactionRules -Text 'Failed signin: alice@contoso.com from outside.'
            $out | Should -Match '<user-[0-9a-f]{8}>'
            $out | Should -Not -Match 'alice@contoso\.com'
        }

        It 'preserves correlation across multiple occurrences (same UPN -> same token)' {
            $text = 'alice@contoso.com is admin. alice@contoso.com also failed MFA.'
            $out  = Invoke-RedactionRules -Text $text
            # Expect the same token both times -- count occurrences of the pattern
            $matches = [regex]::Matches($out, '<user-[0-9a-f]{8}>')
            $matches.Count | Should -Be 2
            $matches[0].Value | Should -Be $matches[1].Value
        }
    }

    Context 'IP redaction' {
        It 'redacts IPv4 addresses' {
            $out = Invoke-RedactionRules -Text 'Connection from 10.20.30.40 blocked.'
            $out | Should -Match '<ip-[0-9a-f]{8}>'
            $out | Should -Not -Match '10\.20\.30\.40'
        }

        It 'redacts IPv6 addresses (compact form)' {
            $out = Invoke-RedactionRules -Text 'Source: 2001:db8::1 routed.'
            $out | Should -Match '<ip-[0-9a-f]{8}>'
        }

        It 'does NOT redact timestamp-like sequences (12:34:56)' {
            $out = Invoke-RedactionRules -Text 'Logged at 12:34:56 today.'
            $out | Should -Be 'Logged at 12:34:56 today.'
        }
    }

    Context 'GUID redaction' {
        It 'redacts GUIDs but preserves the guid-hash shape so consumers know it was a GUID' {
            $out = Invoke-RedactionRules -Text 'AppId: 11111111-2222-3333-4444-555555555555 found.'
            $out | Should -Match '<guid-[0-9a-f]{8}>'
            $out | Should -Not -Match '11111111-2222-3333-4444-555555555555'
        }
    }

    Context 'Tenant display name redaction' {
        It 'replaces case-insensitive occurrences of the tenant name with <tenant>' {
            $out = Invoke-RedactionRules -Text 'CONTOSO is the tenant. contoso failed audit.' -TenantDisplayName 'Contoso'
            $out | Should -Match '<tenant>.*<tenant>'
            $out | Should -Not -Match 'CONTOSO|contoso'
        }

        It 'leaves the text unchanged when no tenant name is provided and no other PII matches' {
            Invoke-RedactionRules -Text 'No PII here.' | Should -Be 'No PII here.'
        }
    }

    Context 'Tenant domains and guest accounts (#1197)' {
        It 'should redact a guest UPN whole, including the #EXT# marker' {
            $out = Invoke-RedactionRules -Text 'Guest: jane_example.com#EXT#@fabrikam.onmicrosoft.com' -TenantDomains 'fabrikam.onmicrosoft.com'
            $out | Should -Match '^Guest: <user-[0-9a-f]{8}>$'
            $out | Should -Not -Match 'EXT|fabrikam|jane'
        }

        It 'should redact bare tenant domains outside addresses' {
            $out = Invoke-RedactionRules -Text 'SPF missing for fabrikam.com and mail.fabrikam.com' -TenantDomains 'fabrikam.com'
            $out | Should -Not -Match 'fabrikam'
            $out | Should -Match '<domain-[0-9a-f]{8}>'
        }

        It 'should redact the SharePoint hosts implied by the initial domain' {
            $text = 'https://fabrikam-admin.sharepoint.com and https://fabrikam-my.sharepoint.com/personal'
            $out = Invoke-RedactionRules -Text $text -TenantDomains 'fabrikam.onmicrosoft.com'
            $out | Should -Not -Match 'fabrikam'
        }

        It 'should not redact a longer domain that merely ends with a tenant domain label' {
            $out = Invoke-RedactionRules -Text 'notfabrikam.com is unrelated' -TenantDomains 'fabrikam.com'
            $out | Should -Be 'notfabrikam.com is unrelated'
        }

        It 'should redact every tenant display name given' {
            $out = Invoke-RedactionRules -Text 'Fabrikam Holdings (fabrikam) report' -TenantDisplayName 'Fabrikam Holdings', 'fabrikam'
            $out | Should -Be '<tenant> (<tenant>) report'
        }

        It 'should ignore display names shorter than three characters' {
            Invoke-RedactionRules -Text 'a b c' -TenantDisplayName 'a' | Should -Be 'a b c'
        }
    }

    # Issue #1429
    Context 'values that used to stay' {
        It 'should redact <Name>' -ForEach @(
            @{ Name = 'a GCC High SharePoint host'; Text = 'https://contosogov.sharepoint.us/sites/hr'; Expected = '^https://<domain-[0-9a-f]{8}>/sites/hr$' }
            @{ Name = 'a DoD SharePoint host'; Text = 'https://contosogov-admin.dps.mil/'; Expected = '^https://<domain-[0-9a-f]{8}>/$' }
            @{ Name = 'the mail routing domain'; Text = 'contoso.mail.onmicrosoft.com'; Expected = '^<domain-[0-9a-f]{8}>$' }
            @{ Name = 'the user in a OneDrive path'; Text = '/personal/jane_doe_fabrikam_com/Documents'; Expected = '^/personal/<user-[0-9a-f]{8}>/Documents$' }
            @{ Name = 'the user in an encoded OneDrive path'; Text = 'id=%2Fpersonal%2Fjane_doe_fabrikam_com%2FDocuments'; Expected = '^id=%2Fpersonal%2F<user-[0-9a-f]{8}>%2FDocuments$' }
            @{ Name = 'an address with an apostrophe'; Text = "john.o'brien@contoso.com"; Expected = '^<user-[0-9a-f]{8}>$' }
            @{ Name = 'an address with an accent'; Text = 'josé@contoso.com'; Expected = '^<user-[0-9a-f]{8}>$' }
            @{ Name = 'a GUID after an underscore'; Text = 'site_11111111-2222-3333-4444-555555555555'; Expected = '^site_<guid-[0-9a-f]{8}>$' }
            @{ Name = 'an IPv4 address after an underscore'; Text = 'host_203.0.113.7'; Expected = '^host_<ip-[0-9a-f]{8}>$' }
            @{ Name = 'an IPv6 address after a label'; Text = 'ip:2001:db8::1: blocked'; Expected = '^ip:<ip-[0-9a-f]{8}>: blocked$' }
            @{ Name = 'a full IPv6 address'; Text = '[2001:db8:0:0:0:0:0:1]:443'; Expected = '^\[<ip-[0-9a-f]{8}>\]:443$' }
        ) {
            Invoke-RedactionRules -Text $Text | Should -Match $Expected
        }

        It 'should give a quoted address the same token as the bare one' {
            $bare = Invoke-RedactionRules -Text 'bob@contoso.com'
            Invoke-RedactionRules -Text "'bob@contoso.com'" | Should -Be "'$bare'"
        }

        It 'should leave <Text> alone' -ForEach @(
            @{ Text = "[System.IO.File]::AppendAllText('x')" }
            @{ Text = '[List]::Add(1)' }
            @{ Text = 'a::before { }' }
            @{ Text = 'Version v1.2.3.4 and 1.2.3.4.5' }
            @{ Text = 'https://*.sharepoint.com and https://<tenant>-admin.sharepoint.com' }
        ) {
            Invoke-RedactionRules -Text $Text | Should -Be $Text
        }
    }

    Context 'the second check on a finished file' {
        It 'should find <Kind>' -ForEach @(
            @{ Text = '{"a":"https://contosogov.sharepoint.us/sites/hr"}'; Kind = 'a tenant host name' }
            @{ Text = '{"a":"/personal/jane_doe_fabrikam_com/Documents"}'; Kind = 'a OneDrive address' }
            @{ Text = '{"a":"o\u0027brien@contoso.com"}'; Kind = 'an email address' }
            @{ Text = '{"a":"site_11111111-2222-3333-4444-555555555555"}'; Kind = 'an ID' }
            @{ Text = '{"a":"host_203.0.113.7"}'; Kind = 'an IP address' }
            @{ Text = '{"a":"from\n2001:db8::1"}'; Kind = 'an IPv6 address' }
            @{ Text = '{"a":"SPF for fabrikam.com"}'; Kind = 'a domain of the tenant' }
            @{ Text = '{"a":"Fabrikam Holdings"}'; Kind = 'the name of the organization' }
        ) {
            Get-RedactionLeftover -Text $Text -TenantDomains 'fabrikam.com' -TenantDisplayName 'Fabrikam Holdings' | Should -Contain $Kind
        }

        It 'should find nothing in redacted text, code or a field name' {
            $json = ConvertTo-RedactedJson -Json (@{
                    current = "jane.o'neil@fabrikam.com at https://fabrikam-my.sharepoint.com/personal/jane_fabrikam_com from 203.0.113.7 and 2001:db8::1, app 11111111-2222-3333-4444-555555555555"
                    fix     = '[List]::Add(1) on version 15.20.7452.28 at 12:34:56'
                } | ConvertTo-Json) -TenantDomains 'fabrikam.com'
            Get-RedactionLeftover -Text $json -TenantDomains 'fabrikam.com' -TenantDisplayName 'Current' | Should -BeNullOrEmpty
        }

        It 'should accept the new IDs of an OSCAL document' {
            Get-RedactionLeftover -Text '{"uuid":"11111111-2222-3333-4444-555555555555"}' -AllowGuid | Should -BeNullOrEmpty
        }
    }

    Context 'edge cases' {
        It 'returns an empty string unchanged' {
            Invoke-RedactionRules -Text '' | Should -Be ''
        }

        It 'returns null unchanged' {
            Invoke-RedactionRules -Text $null | Should -BeNullOrEmpty
        }

        It 'leaves text without any PII unchanged' {
            $clean = 'Pass: Modern Authentication enabled.'
            Invoke-RedactionRules -Text $clean | Should -Be $clean
        }
    }
}
