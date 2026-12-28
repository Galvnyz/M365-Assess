BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'DefenderAntiSpamChecks' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function global:Get-HostedContentFilterPolicy { }
        function global:Get-HostedOutboundSpamFilterPolicy { }

        function global:Test-PresetPolicy {
            param([string]$PolicyName)
            return $null
        }

        Mock Get-HostedContentFilterPolicy {
            return @([PSCustomObject]@{
                Name                      = 'Default'
                IsDefault                 = $true
                BulkThreshold             = 6
                SpamAction                = 'MoveToJmf'
                HighConfidenceSpamAction  = 'Quarantine'
                HighConfidencePhishAction = 'Quarantine'
                PhishSpamAction           = 'Quarantine'
                ZapEnabled                = $true
                SpamZapEnabled            = $true
                PhishZapEnabled           = $true
                AllowedSenderDomains      = @()
            })
        }

        Mock Get-HostedOutboundSpamFilterPolicy {
            return @([PSCustomObject]@{
                Name                       = 'Default'
                IsDefault                  = $true
                AutoForwardingMode         = 'Off'
                BccSuspiciousOutboundMail  = $true
                NotifyOutboundSpam         = $true
            })
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Security/DefenderPolicyAssignment.ps1"

        $ctx            = Initialize-SecurityConfig
        $settings       = $ctx.Settings
        $checkIdCounter = $ctx.CheckIdCounter

        function Add-Setting {
            param([string]$Category, [string]$Setting, [string]$CurrentValue,
                  [string]$RecommendedValue, [string]$Status,
                  [string]$CheckId = '', [string]$Remediation = '', [object]$Evidence = $null)
            Add-SecuritySetting -Settings $settings -CheckIdCounter $checkIdCounter `
                -Category $Category -Setting $Setting -CurrentValue $CurrentValue `
                -RecommendedValue $RecommendedValue -Status $Status `
                -CheckId $CheckId -Remediation $Remediation -Evidence $Evidence
        }

        . "$PSScriptRoot/../../src/M365-Assess/Security/DefenderAntiSpamChecks.ps1"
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
        $validStatuses = @('Pass', 'Fail', 'Warning', 'Review', 'Info', 'N/A')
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

    It 'BCL threshold passes with value 6' {
        $check = $settings | Where-Object { $_.Setting -like 'Bulk Complaint Level*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'High confidence phish action passes with Quarantine' {
        $check = $settings | Where-Object { $_.Setting -like 'High Confidence Phish Action*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'ZAP check passes when enabled' {
        $check = $settings | Where-Object { $_.Setting -like 'Zero-Hour Auto Purge*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Allowed sender domains passes when empty' {
        $check = $settings | Where-Object { $_.Setting -like 'Allowed Sender Domains*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Auto-forwarding passes when set to Off' {
        $check = $settings | Where-Object { $_.Setting -like 'Auto-Forwarding Mode*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'All checks use DEFENDER- prefix' {
        $withCheckId = $settings | Where-Object { $_.CheckId -and $_.CheckId.Trim() -ne '' }
        foreach ($s in $withCheckId) {
            $s.CheckId | Should -Match '^DEFENDER-' `
                -Because "CheckId '$($s.CheckId)' should start with DEFENDER-"
        }
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-HostedContentFilterPolicy -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-HostedOutboundSpamFilterPolicy -ErrorAction SilentlyContinue
        Remove-Item Function:\Test-PresetPolicy -ErrorAction SilentlyContinue
        Remove-Item Function:\Add-Setting -ErrorAction SilentlyContinue
    }
}

Describe 'DefenderAntiSpamChecks - Insecure Settings' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function global:Get-HostedContentFilterPolicy { }
        function global:Get-HostedOutboundSpamFilterPolicy { }

        function global:Test-PresetPolicy {
            param([string]$PolicyName)
            return $null
        }

        Mock Get-HostedContentFilterPolicy {
            return @([PSCustomObject]@{
                Name                      = 'Default'
                IsDefault                 = $true
                BulkThreshold             = 9
                SpamAction                = 'MoveToJmf'
                HighConfidenceSpamAction  = 'MoveToJmf'
                HighConfidencePhishAction = 'MoveToJmf'
                PhishSpamAction           = 'MoveToJmf'
                ZapEnabled                = $false
                SpamZapEnabled            = $false
                PhishZapEnabled           = $false
                AllowedSenderDomains      = @([PSCustomObject]@{ Domain = 'contoso.com' }, 'fabrikam.com')
                AllowedSenders            = @([PSCustomObject]@{ Sender = [PSCustomObject]@{ Address = 'boss@fabrikam.com' } }, 'news@contoso.com')
            })
        }

        Mock Get-HostedOutboundSpamFilterPolicy {
            return @([PSCustomObject]@{
                Name               = 'Default'
                IsDefault          = $true
                AutoForwardingMode = 'Automatic'
                BccSuspiciousOutboundMail = $false
                BccSuspiciousOutboundAdditionalRecipients = @()
                NotifyOutboundSpam = $true
                NotifyOutboundSpamRecipients = @('soc@fabrikam.com')
            })
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Security/DefenderPolicyAssignment.ps1"

        $ctx            = Initialize-SecurityConfig
        $settings       = $ctx.Settings
        $checkIdCounter = $ctx.CheckIdCounter

        function Add-Setting {
            param([string]$Category, [string]$Setting, [string]$CurrentValue,
                  [string]$RecommendedValue, [string]$Status,
                  [string]$CheckId = '', [string]$Remediation = '', [object]$Evidence = $null)
            Add-SecuritySetting -Settings $settings -CheckIdCounter $checkIdCounter `
                -Category $Category -Setting $Setting -CurrentValue $CurrentValue `
                -RecommendedValue $RecommendedValue -Status $Status `
                -CheckId $CheckId -Remediation $Remediation -Evidence $Evidence
        }

        . "$PSScriptRoot/../../src/M365-Assess/Security/DefenderAntiSpamChecks.ps1"
    }

    It 'BCL threshold fails or warns with value 9' {
        $check = $settings | Where-Object { $_.Setting -like 'Bulk Complaint Level*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -BeIn @('Fail', 'Warning')
    }

    It 'High confidence phish action fails when not Quarantine' {
        $check = $settings | Where-Object { $_.Setting -like 'High Confidence Phish Action*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'ZAP check fails when disabled' {
        $check = $settings | Where-Object { $_.Setting -like 'Zero-Hour Auto Purge*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'names the allowed senders and notification recipients for the Outside access page (#1321)' {
        $allowed = ($settings | Where-Object { $_.Setting -like 'Allowed Sender Domains*' }).Evidence
        @($allowed.Domains) | Should -Be @('contoso.com', 'fabrikam.com')
        @($allowed.Senders) | Should -Be @('boss@fabrikam.com', 'news@contoso.com')
        @(($settings | Where-Object { $_.Setting -like 'Notify Admins of Outbound Spam*' }).Evidence.Recipients) | Should -Be @('soc@fabrikam.com')
        @(($settings | Where-Object { $_.Setting -like 'BCC on Suspicious Outbound*' }).Evidence.Recipients).Count | Should -Be 0
    }

    It 'Allowed sender domains fails when domains are configured' {
        $check = $settings | Where-Object { $_.Setting -like 'Allowed Sender Domains*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'Auto-forwarding warns or fails when not Off' {
        $check = $settings | Where-Object { $_.Setting -like 'Auto-Forwarding Mode*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -BeIn @('Warning', 'Fail')
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-HostedContentFilterPolicy -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-HostedOutboundSpamFilterPolicy -ErrorAction SilentlyContinue
        Remove-Item Function:\Test-PresetPolicy -ErrorAction SilentlyContinue
        Remove-Item Function:\Add-Setting -ErrorAction SilentlyContinue
    }
}

Describe 'DefenderAntiSpamChecks - what an allow list lets in (#1454)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function global:Get-HostedContentFilterPolicy { }
        function global:Get-HostedOutboundSpamFilterPolicy { }
        function global:Get-AcceptedDomain { }
        function global:Test-PresetPolicy { param([string]$PolicyName) }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/Resolve-DnsRecord.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Security/DefenderPolicyAssignment.ps1"

        function Get-AllowResult {
            param([string[]]$AllowDomain = @(), [string[]]$AllowSender = @(), [hashtable]$Txt = @{}, [string]$DomainError = '')
            $script:fake = @{ Domain = $AllowDomain; Sender = $AllowSender; Txt = $Txt; Error = $DomainError }
            Mock Get-HostedContentFilterPolicy { [PSCustomObject]@{ Name = 'Default'; IsDefault = $true; BulkThreshold = 6; AllowedSenderDomains = $script:fake.Domain; AllowedSenders = $script:fake.Sender } }
            Mock Get-HostedOutboundSpamFilterPolicy { }
            Mock Get-AcceptedDomain {
                if ($script:fake.Error) { throw $script:fake.Error }
                'contoso.com', 'fabrikam.com' | ForEach-Object { [PSCustomObject]@{ DomainName = $_ } }
            }
            Mock Resolve-DnsRecord {
                if ($script:fake.Txt[$Name] -eq 'timeout') { throw 'timeout' }
                if ($script:fake.Txt[$Name]) { [PSCustomObject]@{ Type = 'TXT'; Strings = @($script:fake.Txt[$Name]) } }
            }
            $ctx = Initialize-SecurityConfig
            $settings = $ctx.Settings
            . "$PSScriptRoot/../../src/M365-Assess/Security/DefenderAntiSpamChecks.ps1"
            $settings | Where-Object { $_.Setting -like 'Allowed Sender Domains*' }
        }
    }

    It 'names own domains first and says when SPF and DMARC do not protect them' {
        $check = Get-AllowResult -AllowDomain 'vendor.example', 'gmail.com', 'fabrikam.com', 'contoso.com' -Txt @{
            'contoso.com' = 'v=spf1 -all'; '_dmarc.contoso.com' = 'v=DMARC1; p=reject'; '_dmarc.fabrikam.com' = 'v=DMARC1; p=none' }
        $check.Status | Should -Be 'Fail'
        $check.CurrentValue | Should -Be "4 allowed domains. This tenant's own domains: contoso.com, fabrikam.com (no SPF record, DMARC policy none). Free mail: gmail.com. Other domains: vendor.example"
        $check.Remediation | Should -Match "own domains.*Free mail"
        @($check.Evidence.Groups.OwnDomains) | Should -Be @('contoso.com', 'fabrikam.com')
    }

    It 'says nothing about SPF or DMARC when the lookup fails' {
        (Get-AllowResult -AllowDomain 'contoso.com' -Txt @{ 'contoso.com' = 'timeout'; '_dmarc.contoso.com' = 'timeout' }).CurrentValue | Should -Be "1 allowed domains. This tenant's own domains: contoso.com"
    }

    It 'warns about IP addresses, which belong in the connection filter' {
        $check = Get-AllowResult -AllowDomain '203.0.113.7', '198.51.100.0/24'
        $check.Status | Should -Be 'Warning'
        $check.CurrentValue | Should -Match 'IP addresses, which have no effect here: 198\.51\.100\.0/24, 203\.0\.113\.7'
        $check.Remediation | Should -Match 'connection filter'
    }

    It 'lists wildcards on their own' {
        (Get-AllowResult -AllowDomain '*.vendor.example', 'vendor.example').CurrentValue | Should -Match 'Wildcards: \*\.vendor\.example\. Other domains: vendor\.example'
    }

    It 'warns when an allowed sender address is on an own domain' {
        $check = Get-AllowResult -AllowSender 'ceo@contoso.com', 'news@vendor.example'
        $check.Status | Should -Be 'Warning'
        $check.CurrentValue | Should -Match 'Allowed sender addresses: 2, of which on own domains: ceo@contoso\.com'
    }

    It 'passes with no allowed domains and says how many addresses are allowed' {
        $check = Get-AllowResult -AllowSender 'news@vendor.example'
        $check.Status | Should -Be 'Pass'
        $check.CurrentValue | Should -Be '0 allowed domains. Allowed sender addresses: 1'
        (Get-AllowResult).CurrentValue | Should -Be '0 allowed domains'
        Should -Invoke Get-AcceptedDomain -Times 1 -Exactly
    }

    It 'says that own domains are not marked when they cannot be read' {
        $check = Get-AllowResult -AllowDomain 'contoso.com' -DomainError 'denied'
        $check.Status | Should -Be 'Fail'
        $check.Limitations | Should -Match 'accepted domains could not be read'
    }

    AfterAll {
        foreach ($name in 'Update-CheckProgress', 'Get-HostedContentFilterPolicy', 'Get-HostedOutboundSpamFilterPolicy', 'Get-AcceptedDomain', 'Test-PresetPolicy') {
            Remove-Item "Function:\$name" -ErrorAction SilentlyContinue
        }
    }
}
