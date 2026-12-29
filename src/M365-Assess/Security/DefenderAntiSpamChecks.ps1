# -------------------------------------------------------------------
# Defender -- Anti-Spam, Outbound Spam & Allowed Domains Checks
# Extracted from Get-DefenderSecurityConfig.ps1 (#257)
# Runs in shared scope: $settings, $checkIdCounter, Add-Setting,
#   Test-PresetPolicy, $script:presetPolicyNames
# -------------------------------------------------------------------
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '')]
param()
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/ExchangeActivity.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Resolve-DnsRecord.ps1')

# ------------------------------------------------------------------
# 2. Anti-Spam Policies
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking anti-spam policies..."
    $antiSpamPolicies = Get-HostedContentFilterPolicy -ErrorAction Stop
    $antiSpamAssignments = Get-DefenderPolicyAssignment -RuleCommand 'Get-HostedContentFilterRule' -PolicyProperty 'HostedContentFilterPolicy'

    foreach ($policy in @($antiSpamPolicies)) {
        $policyLabel = if ($policy.IsDefault) { 'Default' } else { $policy.Name }
        $presetTier = Test-PresetPolicy -PolicyName $policy.Name

        # Preset-managed policies enforce known-good values
        if ($presetTier) {
            $settingParams = @{
                Category         = 'Anti-Spam'
                Setting          = "Policy ($policyLabel)"
                CurrentValue     = "Managed by $presetTier preset security policy"
                RecommendedValue = 'Preset security policy active'
                Status           = 'Pass'
                CheckId          = 'DEFENDER-ANTISPAM-001'
                Remediation      = 'No action needed -- settings enforced by preset security policy.'
            }
            Add-Setting @settingParams
            continue
        }
        if (Test-DefenderPolicyUnassigned -Policy $policy -Assignments $antiSpamAssignments -Category 'Anti-Spam' -CheckId 'DEFENDER-ANTISPAM-001') { continue }
        $policyLabel = Get-DefenderPolicyLabel -Policy $policy -Assignments $antiSpamAssignments

        # Bulk complaint level threshold
        $bcl = $policy.BulkThreshold
        $settingParams = @{
            Category         = 'Anti-Spam'
            Setting          = "Bulk Complaint Level Threshold ($policyLabel)"
            CurrentValue     = "$bcl"
            RecommendedValue = '6 or lower'
            Status           = if ([int]$bcl -le 6) { 'Pass' } else { 'Warning' }
            RequiredValue    = @{ 'BulkThreshold' = $bcl }
            CheckId          = 'DEFENDER-ANTISPAM-001'
            Remediation      = 'Run: Set-HostedContentFilterPolicy -Identity <PolicyName> -BulkThreshold 6. Microsoft Defender portal > Email & collaboration > Policies & rules > Threat policies > Anti-spam > Inbound policy > Bulk email threshold > Set to 6 or lower.'
        }
        Add-Setting @settingParams

        # Spam action
        $spamAction = $policy.SpamAction
        $settingParams = @{
            Category         = 'Anti-Spam'
            Setting          = "Spam Action ($policyLabel)"
            CurrentValue     = "$spamAction"
            RecommendedValue = 'MoveToJmf or Quarantine'
            Status           = if ($spamAction -eq 'MoveToJmf' -or $spamAction -eq 'Quarantine') { 'Pass' } else { 'Warning' }
            CheckId          = 'DEFENDER-ANTISPAM-001'
            Remediation      = 'Run: Set-HostedContentFilterPolicy -Identity <PolicyName> -SpamAction MoveToJmf. Microsoft Defender portal > Email & collaboration > Policies & rules > Threat policies > Anti-spam > Inbound policy > Spam action > Move to Junk Email folder.'
        }
        Add-Setting @settingParams

        # High confidence spam action
        $hcSpamAction = $policy.HighConfidenceSpamAction
        $settingParams = @{
            Category         = 'Anti-Spam'
            Setting          = "High Confidence Spam Action ($policyLabel)"
            CurrentValue     = "$hcSpamAction"
            RecommendedValue = 'Quarantine'
            Status           = if ($hcSpamAction -eq 'Quarantine') { 'Pass' } else { 'Warning' }
            CheckId          = 'DEFENDER-ANTISPAM-001'
            Remediation      = 'Run: Set-HostedContentFilterPolicy -Identity <PolicyName> -HighConfidenceSpamAction Quarantine. Microsoft Defender portal > Email & collaboration > Policies & rules > Threat policies > Anti-spam > Inbound policy > High confidence spam action > Quarantine.'
        }
        Add-Setting @settingParams

        # High confidence phishing action
        $hcPhishAction = $policy.HighConfidencePhishAction
        $settingParams = @{
            Category         = 'Anti-Spam'
            Setting          = "High Confidence Phish Action ($policyLabel)"
            CurrentValue     = "$hcPhishAction"
            RecommendedValue = 'Quarantine'
            Status           = if ($hcPhishAction -eq 'Quarantine') { 'Pass' } else { 'Fail' }
            CheckId          = 'DEFENDER-ANTISPAM-001'
            Remediation      = 'Run: Set-HostedContentFilterPolicy -Identity <PolicyName> -HighConfidencePhishAction Quarantine. Microsoft Defender portal > Email & collaboration > Policies & rules > Threat policies > Anti-spam > Inbound policy > High confidence phishing action > Quarantine.'
        }
        Add-Setting @settingParams

        # Phishing action
        $phishAction = $policy.PhishSpamAction
        $settingParams = @{
            Category         = 'Anti-Spam'
            Setting          = "Phishing Action ($policyLabel)"
            CurrentValue     = "$phishAction"
            RecommendedValue = 'Quarantine'
            Status           = if ($phishAction -eq 'Quarantine') { 'Pass' } else { 'Warning' }
            CheckId          = 'DEFENDER-ANTISPAM-001'
            Remediation      = 'Run: Set-HostedContentFilterPolicy -Identity <PolicyName> -PhishSpamAction Quarantine. Microsoft Defender portal > Email & collaboration > Policies & rules > Threat policies > Anti-spam > Inbound policy > Phishing action > Quarantine.'
        }
        Add-Setting @settingParams

        # Zero-hour Auto Purge (ZAP)
        if ($null -ne $policy.ZapEnabled) {
            $zapEnabled = $policy.ZapEnabled
            $settingParams = @{
                Category         = 'Anti-Spam'
                Setting          = "Zero-Hour Auto Purge ($policyLabel)"
                CurrentValue     = "$zapEnabled"
                RecommendedValue = 'True'
                Status           = if ($zapEnabled) { 'Pass' } else { 'Fail' }
                CheckId          = 'DEFENDER-ANTISPAM-001'
                Remediation      = 'Run: Set-HostedContentFilterPolicy -Identity <PolicyName> -ZapEnabled $true. Microsoft Defender portal > Email & collaboration > Policies & rules > Threat policies > Anti-spam > Inbound policy > Zero-hour auto purge > Enabled.'
            }
            Add-Setting @settingParams
        }

        # Spam ZAP
        if ($null -ne $policy.SpamZapEnabled) {
            $spamZap = $policy.SpamZapEnabled
            $settingParams = @{
                Category         = 'Anti-Spam'
                Setting          = "Spam ZAP ($policyLabel)"
                CurrentValue     = "$spamZap"
                RecommendedValue = 'True'
                Status           = if ($spamZap) { 'Pass' } else { 'Fail' }
                CheckId          = 'DEFENDER-ANTISPAM-001'
                Remediation      = 'Run: Set-HostedContentFilterPolicy -Identity <PolicyName> -SpamZapEnabled $true. Microsoft Defender portal > Email & collaboration > Policies & rules > Threat policies > Anti-spam > Inbound policy > Zero-hour auto purge for spam > Enabled.'
            }
            Add-Setting @settingParams
        }

        # Phish ZAP
        if ($null -ne $policy.PhishZapEnabled) {
            $phishZap = $policy.PhishZapEnabled
            $settingParams = @{
                Category         = 'Anti-Spam'
                Setting          = "Phishing ZAP ($policyLabel)"
                CurrentValue     = "$phishZap"
                RecommendedValue = 'True'
                Status           = if ($phishZap) { 'Pass' } else { 'Fail' }
                CheckId          = 'DEFENDER-ANTISPAM-001'
                Remediation      = 'Run: Set-HostedContentFilterPolicy -Identity <PolicyName> -PhishZapEnabled $true. Microsoft Defender portal > Email & collaboration > Policies & rules > Threat policies > Anti-spam > Inbound policy > Zero-hour auto purge for phishing > Enabled.'
            }
            Add-Setting @settingParams
        }

        # Only assess default policy in detail
        if (-not $policy.IsDefault) { continue }
    }
}
catch {
    Write-Warning "Could not retrieve anti-spam policies: $_"
}

# ------------------------------------------------------------------
# 6. Outbound Spam Policy
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking outbound spam policies..."
    $outboundPolicies = Get-HostedOutboundSpamFilterPolicy -ErrorAction Stop
    $outboundAssignments = Get-DefenderPolicyAssignment -RuleCommand 'Get-HostedOutboundSpamFilterRule' -PolicyProperty 'HostedOutboundSpamFilterPolicy'

    foreach ($policy in @($outboundPolicies)) {
        if (Test-DefenderPolicyUnassigned -Policy $policy -Assignments $outboundAssignments -Category 'Outbound Spam' -CheckId 'DEFENDER-OUTBOUND-001') { continue }
        $policyLabel = Get-DefenderPolicyLabel -Policy $policy -Assignments $outboundAssignments

        # Auto-forwarding mode
        $autoForward = $policy.AutoForwardingMode
        $settingParams = @{
            Category         = 'Outbound Spam'
            Setting          = "Auto-Forwarding Mode ($policyLabel)"
            CurrentValue     = "$autoForward"
            RecommendedValue = 'Off'
            Status           = if ($autoForward -eq 'Off') { 'Pass' } else { 'Warning' }
            CheckId          = 'DEFENDER-OUTBOUND-001'
            Remediation      = 'Run: Set-HostedOutboundSpamFilterPolicy -Identity <PolicyName> -AutoForwardingMode Off. Microsoft Defender portal > Email & collaboration > Policies & rules > Threat policies > Anti-spam > Outbound policy > Auto-forwarding rules > Off.'
        }
        Add-Setting @settingParams

        # Notification
        if ($null -ne $policy.BccSuspiciousOutboundMail) {
            $bccNotify = $policy.BccSuspiciousOutboundMail
            $settingParams = @{
                Category         = 'Outbound Spam'
                Setting          = "BCC on Suspicious Outbound ($policyLabel)"
                CurrentValue     = "$bccNotify"
                Evidence         = [PSCustomObject]@{ Policy = $policyLabel; Recipients = @($policy.BccSuspiciousOutboundAdditionalRecipients | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
                RecommendedValue = 'True'
                Status           = if ($bccNotify) { 'Pass' } else { 'Warning' }
                CheckId          = 'DEFENDER-OUTBOUND-001'
                Remediation      = 'Run: Set-HostedOutboundSpamFilterPolicy -Identity <PolicyName> -BccSuspiciousOutboundMail $true -BccSuspiciousOutboundAdditionalRecipients admin@domain.com. Microsoft Defender portal > Email & collaboration > Policies & rules > Threat policies > Anti-spam > Outbound policy > Notifications > BCC suspicious outbound messages.'
            }
            Add-Setting @settingParams
        }

        if ($null -ne $policy.NotifyOutboundSpam) {
            $notifySpam = $policy.NotifyOutboundSpam
            $settingParams = @{
                Category         = 'Outbound Spam'
                Setting          = "Notify Admins of Outbound Spam ($policyLabel)"
                CurrentValue     = "$notifySpam"
                Evidence         = [PSCustomObject]@{ Policy = $policyLabel; Recipients = @($policy.NotifyOutboundSpamRecipients | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
                RecommendedValue = 'True'
                Status           = if ($notifySpam) { 'Pass' } else { 'Warning' }
                CheckId          = 'DEFENDER-OUTBOUND-001'
                Remediation      = 'Run: Set-HostedOutboundSpamFilterPolicy -Identity <PolicyName> -NotifyOutboundSpam $true -NotifyOutboundSpamRecipients admin@domain.com. Microsoft Defender portal > Email & collaboration > Policies & rules > Threat policies > Anti-spam > Outbound policy > Notifications > Notify admin of outbound spam.'
            }
            Add-Setting @settingParams
        }

        # Only assess default policy in detail
        if (-not $policy.IsDefault) { continue }
    }
}
catch {
    Write-Warning "Could not retrieve outbound spam policies: $_"
}

# ------------------------------------------------------------------
# 8. Anti-Spam Allowed Domains (CIS 2.1.14)
#
# Entries are sorted by what they let in, so the ones that let anyone in come first (#1454).
# ------------------------------------------------------------------
function Get-OwnDomainWeakness {
    # Without SPF and DMARC, nothing else stops mail that pretends to come from the domain.
    param([string]$Domain)
    $name = $Domain.Trim().TrimStart('@', '*', '.')
    $answers = @{}
    foreach ($record in $name, "_dmarc.$name") {
        try { $answers[$record] = @(Resolve-DnsRecord -Name $record -Type TXT -ErrorAction Stop | Where-Object { $_ -and $_.Strings }) }
        catch {
            # A name that does not exist has no record. Any other error proves nothing.
            if ("$_" -match 'does not exist') { $answers[$record] = @() } else { Write-Verbose "Could not look up $record`: $_" }
        }
    }
    if ($answers.ContainsKey($name) -and -not ($answers[$name] | Where-Object { (@($_.Strings) -join '') -match '^v=spf1' })) { 'no SPF record' }
    if ($answers.ContainsKey("_dmarc.$name")) {
        $dmarc = Get-DmarcPolicy -Record $answers["_dmarc.$name"]
        if ($dmarc.RecordCount -eq 0) { 'no DMARC record' }
        elseif ($dmarc.EffectivePolicy -eq 'none') { 'DMARC policy none' }
    }
}

function Format-AllowedEntry {
    param([string[]]$Entry, [int]$First = 10)
    $more = if ($Entry.Count -gt $First) { " (+$($Entry.Count - $First) more)" } else { '' }
    "$(($Entry | Select-Object -First $First) -join ', ')$more"
}

try {
    Write-Verbose "Checking anti-spam allowed sender domains..."
    # Reuse $antiSpamPolicies from section 2 if available
    if ($antiSpamPolicies) {
        $ownDomains = $null
        $ownWeakness = @{}
        foreach ($policy in @($antiSpamPolicies)) {
            # An unassigned custom policy was reported once in section 2 (#1050).
            if (-not $policy.IsDefault -and -not (Test-PresetPolicy -PolicyName $policy.Name) -and $null -ne $antiSpamAssignments -and
                -not ($antiSpamAssignments[[string]$policy.Name] -and $antiSpamAssignments[[string]$policy.Name].Enabled)) { continue }
            $policyLabel = Get-DefenderPolicyLabel -Policy $policy -Assignments $antiSpamAssignments
            $allowedDomains = @($policy.AllowedSenderDomains | Where-Object { $_ } | ForEach-Object { if ($_.Domain) { [string]$_.Domain } else { [string]$_ } })
            $allowedSenders = @($policy.AllowedSenders | Where-Object { $_ } | ForEach-Object { if ($_.Sender.Address) { [string]$_.Sender.Address } else { [string]$_ } })
            $limitation = ''
            if ($null -eq $ownDomains -and ($allowedDomains.Count -or $allowedSenders.Count)) {
                try { $ownDomains = @(Get-AcceptedDomain -ErrorAction Stop | ForEach-Object { [string]$_.DomainName } | Where-Object { $_ }) }
                catch { Write-Verbose "Could not read accepted domains: $_" }
            }
            if ($null -eq $ownDomains) { $limitation = "The tenant's accepted domains could not be read, so its own domains are not marked." }

            $groups = Get-AllowedSenderGroup -Domain $allowedDomains -OwnDomain @($ownDomains)
            $ownSenders = @($allowedSenders | Where-Object { (Get-AllowedSenderGroup -Domain (($_ -split '@')[-1]) -OwnDomain @($ownDomains)).OwnDomains.Count })
            $ownText = @(foreach ($entry in $groups.OwnDomains) {
                if (-not $ownWeakness.ContainsKey($entry)) { $ownWeakness[$entry] = @(Get-OwnDomainWeakness -Domain $entry) }
                if ($ownWeakness[$entry].Count) { "$entry ($($ownWeakness[$entry] -join ', '))" } else { $entry }
            })
            $current = @(
                "$($allowedDomains.Count) allowed domains"
                if ($ownText.Count) { "This tenant's own domains: $($ownText -join ', ')" }
                if ($groups.FreeMail.Count) { "Free mail: $(Format-AllowedEntry -Entry $groups.FreeMail)" }
                if ($groups.Wildcards.Count) { "Wildcards: $(Format-AllowedEntry -Entry $groups.Wildcards)" }
                if ($groups.Other.Count) { "Other domains: $(Format-AllowedEntry -Entry $groups.Other)" }
                if ($groups.IpAddresses.Count) { "IP addresses, which have no effect here: $(Format-AllowedEntry -Entry $groups.IpAddresses)" }
                if ($ownSenders.Count) { "Allowed sender addresses: $($allowedSenders.Count), of which on own domains: $(Format-AllowedEntry -Entry $ownSenders)" }
                elseif ($allowedSenders.Count) { "Allowed sender addresses: $($allowedSenders.Count)" }
            ) -join '. '

            $advice = @(
                if ($allowedDomains.Count) { "Remove the allowed domains: Microsoft Defender portal > Email & collaboration > Policies & rules > Threat policies > Anti-spam > $policyLabel > Allowed and blocked senders and domains > Allow domains." }
                if ($groups.OwnDomains.Count -or $ownSenders.Count) { "Start with this tenant's own domains, because mail that pretends to come from the tenant skips the spam filter. If an outside service sends for the tenant, add it to SPF and sign its mail with DKIM instead." }
                if ($groups.FreeMail.Count) { 'Free mail domains let anyone with a free address in. Allow the single sender in the Tenant Allow/Block List if needed.' }
                if ($groups.IpAddresses.Count) { 'To trust a mail server by IP address, use the connection filter policy (Anti-spam > Connection filter policy).' }
            ) -join ' '
            $settingParams = @{
                Category         = 'Anti-Spam'
                Setting          = "Allowed Sender Domains ($policyLabel)"
                CurrentValue     = $current
                RecommendedValue = 'No allowed domains'
                Status           = if ($allowedDomains.Count -gt $groups.IpAddresses.Count) { 'Fail' } elseif ($allowedDomains.Count -or $ownSenders.Count) { 'Warning' } else { 'Pass' }
                CheckId          = 'DEFENDER-ANTISPAM-002'
                # The report ties each allowed address and domain to the outside party behind it (#1321).
                Evidence         = [PSCustomObject]@{ Policy = $policyLabel; Domains = $allowedDomains; Senders = $allowedSenders; Groups = $groups }
                Limitations      = $limitation
                Remediation      = if ($advice) { $advice } else { 'No action needed.' }
            }
            Add-Setting @settingParams
        }
    }
}
catch {
    Write-Warning "Could not check anti-spam allowed domains: $_"
}
