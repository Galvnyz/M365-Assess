<#
.SYNOPSIS
    Evaluates DNS authentication records (SPF, DKIM, DMARC, MX, MTA-STS) against CIS requirements.
.DESCRIPTION
    Checks all authoritative accepted domains for proper SPF, DKIM, and DMARC
    configuration, SPF enforcement strength (DNS-SPF-002) and MTA-STS (DNS-MTASTS-001).
    Produces pass/fail verdicts via Add-Setting for each protocol.

    The MTA-STS check fetches each receiving domain's policy file over HTTPS
    (https://mta-sts.<domain>/.well-known/mta-sts.txt); it reads public data only.

    Requires an active Exchange Online connection for Get-AcceptedDomain and
    Get-DkimSigningConfig cmdlets, unless pre-cached data is provided via parameters.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned to the pipeline.
.PARAMETER AcceptedDomains
    Pre-cached accepted domain objects from the orchestrator. When provided,
    skips the Get-AcceptedDomain call (avoids EXO session timeout issues).
.PARAMETER DkimConfigs
    Pre-cached DKIM signing configuration objects from the orchestrator. When provided,
    skips the Get-DkimSigningConfig call (EXO may be disconnected during deferred DNS checks).
.EXAMPLE
    PS> . .\Common\Connect-Service.ps1
    PS> Connect-Service -Service ExchangeOnline
    PS> .\Exchange-Online\Get-DnsSecurityConfig.ps1

    Displays DNS security evaluation results.
.EXAMPLE
    PS> .\Exchange-Online\Get-DnsSecurityConfig.ps1 -OutputPath '.\dns-security-config.csv'

    Exports the DNS evaluation to CSV.
.NOTES
    Author:  Daren9m
    Settings checked are aligned with CIS Microsoft 365 Foundations Benchmark v6.0.1 recommendations.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath,

    [Parameter()]
    [object[]]$AcceptedDomains,

    [Parameter()]
    [object[]]$DkimConfigs,

    # The tenant has no Exchange Online plan, so DKIM signing does not apply (#1246)
    [Parameter()]
    [switch]$ExchangeNotLicensed
)

# Stop on errors: API failures should halt this collector rather than produce partial results.
$ErrorActionPreference = 'Stop'

# Load cross-platform DNS resolver (Resolve-DnsName on Windows, dig on macOS/Linux)
$dnsHelperPath = Join-Path -Path $PSScriptRoot -ChildPath '..\Common\Resolve-DnsRecord.ps1'
if (Test-Path -Path $dnsHelperPath) { . $dnsHelperPath }

# Load shared security-config helpers
$_scriptDir = if ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path } else { $PSScriptRoot }
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\SecurityConfigHelper.ps1')

$ctx = Initialize-SecurityConfig
$settings = $ctx.Settings


# ------------------------------------------------------------------
# Fetch authoritative domains
# ------------------------------------------------------------------
$authDomains = @()
# True once the accepted-domain list was actually read (cached or live), so an
# empty custom-domain list can be told apart from a failed read (#1242).
$domainsRead = $false
if ($AcceptedDomains -and $AcceptedDomains.Count -gt 0) {
    $domainsRead = $true
    # Use pre-cached domains passed by the orchestrator
    Write-Verbose "Using $($AcceptedDomains.Count) pre-cached accepted domain(s)"
    $authDomains = @($AcceptedDomains | Where-Object {
        $_.DomainType -eq 'Authoritative' -and $_.DomainName -notlike '*.onmicrosoft.com' -and $_.DomainName -notlike '*.onmicrosoft.us'
    })
}
else {
    try {
        Write-Verbose "Fetching accepted domains..."
        $allDomains = Get-AcceptedDomain -ErrorAction Stop
        $domainsRead = $true
        $authDomains = @($allDomains | Where-Object {
            $_.DomainType -eq 'Authoritative' -and $_.DomainName -notlike '*.onmicrosoft.com' -and $_.DomainName -notlike '*.onmicrosoft.us'
        })
    }
    catch {
        Write-Warning "Could not retrieve accepted domains: $_"
    }
}
# In a fixed order, so the same domains give the same value in the next run (#1406).
$authDomains = @($authDomains | Where-Object { $_ } | Sort-Object { [string]$_.DomainName })
if ($authDomains.Count -gt 0) {
    Write-Verbose "Found $($authDomains.Count) authoritative domain(s)"
}

if ($authDomains.Count -eq 0 -and $domainsRead) {
    # Only *.onmicrosoft.com domains: Microsoft manages SPF/DKIM/DMARC for them and
    # the tenant cannot publish records, so the checks do not apply (#1242).
    foreach ($dnsCheck in @(
            @{ CheckId = 'DNS-SPF-001'; Setting = 'SPF Records'; Recommended = 'SPF for all domains' }
            @{ CheckId = 'DNS-DKIM-001'; Setting = 'DKIM Signing'; Recommended = 'DKIM for all domains' }
            @{ CheckId = 'DNS-DMARC-001'; Setting = 'DMARC Records'; Recommended = 'DMARC for all domains' }
        )) {
        $settingParams = @{
            Category         = 'DNS Authentication'
            Setting          = $dnsCheck.Setting
            CurrentValue     = 'No custom domains (only onmicrosoft.com / onmicrosoft.us); their DNS records are managed by Microsoft'
            RecommendedValue = $dnsCheck.Recommended
            Status           = 'NotApplicable'
            CheckId          = $dnsCheck.CheckId
            Remediation      = 'No action needed. Applies once a custom domain is added to the tenant.'
        }
        Add-Setting @settingParams
    }
}
elseif ($authDomains.Count -eq 0) {
    # No accepted domains reached this collector (Exchange not connected and none
    # passed with -AcceptedDomains), so there is nothing to resolve.
    $gapParams = @{
        Source             = 'Accepted domains'
        Reason             = 'No authoritative domains were available to check; connect Exchange Online or pass -AcceptedDomains'
        CheckId            = 'DNS-SPF-001', 'DNS-DKIM-001', 'DNS-DMARC-001'
        Category           = 'DNS Authentication'
        SettingName        = @{ 'DNS-SPF-001' = 'SPF Records'; 'DNS-DKIM-001' = 'DKIM Signing'; 'DNS-DMARC-001' = 'DMARC Records' }
        EvidenceSource     = 'Get-AcceptedDomain'
        PermissionRequired = 'Exchange View-Only Configuration'
    }
    Register-EvidenceGap @gapParams
}
else {
    # DNS checks use Continue to prevent non-terminating errors (e.g., from
    # Resolve-DnsName SOA fallback records) from escalating under the script-level Stop.
    $ErrorActionPreference = 'Continue'

    # ---- Tracking collections used across all DNS checks -------------------------
    # Domains whose zones return SERVFAIL: skipped in all checks, DNS-ZONE-001 emitted.
    $servfailDomains = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    # Domains with null/defensive SPF (v=spf1 -all): excluded from DKIM evaluation.
    $spfNullDomains = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    # Domains with RFC 7505 null MX (0 .): treated as Pass in MX check.
    $nullMxDomains = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    # Domains whose DMARC policy (p=reject or p=quarantine) applies to all failing mail:
    # used for lockdown detection and to accept an SPF record that ends in ~all.
    $dmarcEnforcingDomains = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    # Full SPF record text per domain (one entry per v=spf1 record), used by DNS-SPF-002.
    $spfRecordMap = [ordered]@{}
    # MX hostnames per domain that receives mail (not null MX, not missing), used by DNS-MTASTS-001.
    $mxHostMap = [ordered]@{}

    # -- SERVFAIL pre-pass: probe each zone before evaluating records ---------------
    # Guarded by Get-Command so test environments that mock Get-Command to return $null
    # for unknown names automatically skip this block without any test changes.
    if (Get-Command -Name Test-DnsZoneAvailable -ErrorAction SilentlyContinue) {
        foreach ($domain in $authDomains) {
            $domainName = $domain.DomainName
            if (-not (Test-DnsZoneAvailable -Name $domainName)) {
                $null = $servfailDomains.Add($domainName)
                Write-Verbose "DNS SERVFAIL detected for zone: $domainName"
            }
        }
    }
    if ($servfailDomains.Count -gt 0) {
        $settingParams = @{
            Category         = 'DNS Authentication'
            Setting          = 'DNS Zone Health'
            CurrentValue     = "SERVFAIL: $($servfailDomains -join ', ')"
            RecommendedValue = 'All accepted domain zones must respond to DNS queries'
            Status           = 'Fail'
            CheckId          = 'DNS-ZONE-001'
            Remediation      = "Investigate DNS zone failures for: $($servfailDomains -join ', '). Contact your DNS provider -- the authoritative nameservers are not responding. SPF, DKIM, DMARC, and MX checks for these domains are suppressed to avoid false positives."
        }
        Add-Setting @settingParams
    }

    # A check that looked at no domain has no evidence for a Pass ("0/0"). Every
    # domain was either SERVFAIL (reported by DNS-ZONE-001) or, for DKIM, a
    # non-sending domain (#1050).
    function Write-DnsNoDomainSetting {
        param([string]$Setting, [string]$CheckId, [string]$RecommendedValue, [int]$NonSending = 0)
        if ($NonSending -gt 0 -and $servfailDomains.Count -eq 0) {
            $status = 'NotApplicable'
            $current = "No sending domains ($NonSending non-sending domain(s) with v=spf1 -all)"
            $remediation = 'No action needed.'
            $limitations = ''
        }
        else {
            $status = 'Unknown'
            $current = "Not evaluated: no domain could be checked ($($servfailDomains.Count) zone(s) did not respond)"
            $remediation = 'Resolve the DNS zone failures reported by DNS-ZONE-001 and run the check again.'
            $limitations = "Every accepted domain was skipped: $($servfailDomains -join ', ') returned SERVFAIL."
        }
        $noDomainParams = @{
            Category         = 'DNS Authentication'
            Setting          = $Setting
            CurrentValue     = $current
            RecommendedValue = $RecommendedValue
            Status           = $status
            CheckId          = $CheckId
            Remediation      = $remediation
            Limitations      = $limitations
        }
        Add-Setting @noDomainParams
    }

    # Walks an SPF record and its include:/redirect= targets (RFC 7208 4.6.4) and
    # returns the number of DNS-querying terms and the effective "all" qualifier.
    # An include or redirect target that cannot be resolved is noted, not failed:
    # a transient lookup error must not turn into a false PermError.
    function Get-SpfRecordSummary {
        param(
            [Parameter(Mandatory)][string]$Record,
            [System.Collections.Generic.HashSet[string]]$Visited,
            [int]$Depth = 0
        )
        if (-not $Visited) {
            $Visited = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        }
        $lookups = 0
        $allQualifier = $null
        $redirectTarget = $null
        $unresolved = [System.Collections.Generic.List[string]]::new()
        $terms = @($Record -split '\s+' | Where-Object { $_ } | Select-Object -Skip 1)
        foreach ($term in $terms) {
            if ($term -match '^([+\-~?]?)all$') {
                $allQualifier = if ($Matches[1]) { $Matches[1] } else { '+' }
                break   # terms after "all" are never evaluated
            }
            if ($term -match '^redirect=(.+)$') {
                $lookups++
                $redirectTarget = $Matches[1]
                continue
            }
            if ($term -match '^[+\-~?]?include:(.+)$') {
                $lookups++
                $target = $Matches[1]
                if ($Depth -ge 10 -or $target -match '%\{' -or -not $Visited.Add($target)) { continue }
                $child = Get-SpfIncludeRecord -Name $target
                if ($child) {
                    $sub = Get-SpfRecordSummary -Record $child -Visited $Visited -Depth ($Depth + 1)
                    $lookups += $sub.Lookups
                    foreach ($u in $sub.Unresolved) { $unresolved.Add($u) }
                }
                else { $unresolved.Add($target) }
                continue
            }
            if ($term -match '^[+\-~?]?(a|mx|ptr|exists)([:/]|$)') { $lookups++ }
        }
        # redirect= applies only when the record has no "all" (RFC 7208 6.1).
        if ($redirectTarget -and -not $allQualifier) {
            if ($Depth -lt 10 -and $redirectTarget -notmatch '%\{' -and $Visited.Add($redirectTarget)) {
                $child = Get-SpfIncludeRecord -Name $redirectTarget
                if ($child) {
                    $sub = Get-SpfRecordSummary -Record $child -Visited $Visited -Depth ($Depth + 1)
                    $lookups += $sub.Lookups
                    $allQualifier = $sub.AllQualifier
                    foreach ($u in $sub.Unresolved) { $unresolved.Add($u) }
                }
                else { $unresolved.Add($redirectTarget) }
            }
        }
        [PSCustomObject]@{
            Lookups      = $lookups
            AllQualifier = $allQualifier
            Redirected   = [bool]$redirectTarget
            Unresolved   = @($unresolved)
        }
    }

    function Get-SpfIncludeRecord {
        param([Parameter(Mandatory)][string]$Name)
        $records = @(Resolve-DnsRecord -Name $Name -Type TXT -ErrorAction SilentlyContinue)
        $spf = @($records | Where-Object { $_.Strings -and (($_.Strings -join '') -match '^v=spf1') })
        if ($spf.Count -ge 1) { return ($spf[0].Strings -join '') }
        return $null
    }

    # Fetches and parses an MTA-STS policy file (RFC 8461 3.2). Returns Mode, Mx
    # patterns and an Error string when the policy cannot be read or is invalid.
    function Get-MtaStsPolicy {
        param([Parameter(Mandatory)][string]$Domain)
        $uri = "https://mta-sts.$Domain/.well-known/mta-sts.txt"
        try {
            $response = Invoke-WebRequest -Uri $uri -Method Get -TimeoutSec 10 -MaximumRedirection 0 -UseBasicParsing -ErrorAction Stop
            $body = if ($response.Content -is [byte[]]) { [System.Text.Encoding]::UTF8.GetString($response.Content) } else { "$($response.Content)" }
        }
        catch {
            return [PSCustomObject]@{ Mode = $null; Mx = @(); Error = "policy not reachable at $uri" }
        }
        $fields = @{}
        $mx = [System.Collections.Generic.List[string]]::new()
        foreach ($line in ($body -split "`r?`n")) {
            if ($line -match '^\s*([A-Za-z_]+)\s*:\s*(.*?)\s*$') {
                $key = $Matches[1].ToLowerInvariant()
                if ($key -eq 'mx') { $mx.Add($Matches[2].TrimEnd('.')) }
                else { $fields[$key] = $Matches[2] }
            }
        }
        if ($fields['version'] -ne 'STSv1' -or -not $fields['mode']) {
            return [PSCustomObject]@{ Mode = $null; Mx = @($mx); Error = 'policy file is not a valid STSv1 policy' }
        }
        [PSCustomObject]@{ Mode = $fields['mode'].ToLowerInvariant(); Mx = @($mx); Error = $null }
    }

    # RFC 8461 4.1: "*.example.com" matches exactly one extra leftmost label.
    function Test-MtaStsMxMatch {
        param([string]$HostName, [string[]]$Patterns)
        foreach ($pattern in $Patterns) {
            if ($pattern.StartsWith('*.')) {
                $suffix = $pattern.Substring(1)
                if ($HostName.EndsWith($suffix, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $label = $HostName.Substring(0, $HostName.Length - $suffix.Length)
                    if ($label -and $label -notmatch '\.') { return $true }
                }
            }
            elseif ($HostName -ieq $pattern) { return $true }
        }
        return $false
    }

    # ------------------------------------------------------------------
    # 1. SPF Records (CIS 2.1.8)
    # ------------------------------------------------------------------
    try {
        Write-Verbose "Checking SPF records..."
        $spfMissing = @()
        $spfPresent = @()
        foreach ($domain in $authDomains) {
            $domainName = $domain.DomainName
            if ($servfailDomains.Contains($domainName)) { continue }
            $txtRecords = @(Resolve-DnsRecord -Name $domainName -Type TXT -ErrorAction SilentlyContinue)
            $spfRecord = $txtRecords | Where-Object { $_.Strings -and $_.Strings -match '^v=spf1' }
            if ($spfRecord) {
                $spfPresent += $domainName
                $spfRecordMap[$domainName] = @($spfRecord | ForEach-Object { $_.Strings -join '' })
                # Detect null/defensive SPF (v=spf1 -all with no mechanisms): domain is a
                # non-sending domain and should be excluded from the DKIM check.
                $spfFull = ($spfRecord.Strings -join '')
                if ($spfFull -match '^v=spf1\s+-all\s*$') {
                    $null = $spfNullDomains.Add($domainName)
                }
            }
            else { $spfMissing += $domainName }
        }

        $spfTotal = $spfPresent.Count + $spfMissing.Count
        if ($spfTotal -eq 0) {
            Write-DnsNoDomainSetting -Setting 'SPF Records' -CheckId 'DNS-SPF-001' -RecommendedValue 'SPF for all domains'
        }
        elseif ($spfMissing.Count -eq 0) {
            $settingParams = @{
                Category         = 'DNS Authentication'
                Setting          = 'SPF Records'
                CurrentValue     = "$($spfPresent.Count)/$spfTotal domains have SPF"
                RecommendedValue = 'SPF for all domains'
                Status           = 'Pass'
                CheckId          = 'DNS-SPF-001'
                Remediation      = 'No action needed.'
            }
            Add-Setting @settingParams
        }
        else {
            $settingParams = @{
                Category         = 'DNS Authentication'
                Setting          = 'SPF Records'
                CurrentValue     = "$($spfPresent.Count)/$spfTotal domains -- missing: $($spfMissing -join ', ')"
                RecommendedValue = 'SPF for all domains'
                Status           = 'Fail'
                CheckId          = 'DNS-SPF-001'
                Remediation      = "Add SPF TXT records for: $($spfMissing -join ', '). Example: v=spf1 include:spf.protection.outlook.com -all"
            }
            Add-Setting @settingParams
        }
    }
    catch {
        Write-Warning "Could not check SPF records: $_"
    }

    # ------------------------------------------------------------------
    # 2. DKIM Signing (CIS 2.1.9)
    # ------------------------------------------------------------------
    try {
        Write-Verbose "Checking DKIM configuration..."
        if ($ExchangeNotLicensed) {
            $settingParams = @{
                Category         = 'DNS Authentication'
                Setting          = 'DKIM Signing'
                CurrentValue     = 'Not licensed: no Exchange Online plan in this tenant'
                RecommendedValue = 'DKIM for all sending domains'
                Status           = 'NotLicensed'
                CheckId          = 'DNS-DKIM-001'
                Remediation      = 'Not assessed: Microsoft 365 does not send mail for this tenant, so it signs nothing with DKIM. If another service sends mail for these domains, enable DKIM there.'
            }
            Add-Setting @settingParams
        }
        else {
            # Use pre-cached DKIM data when available (orchestrator caches before EXO disconnect).
            # Fall back to direct cmdlet call with try/catch for standalone execution.
            if (-not $DkimConfigs) {
                $DkimConfigs = @(Get-DkimSigningConfig -ErrorAction Stop)
            }
            $dkimMissing = @()
            $dkimEnabled = @()
            foreach ($domain in $authDomains) {
                $domainName = $domain.DomainName
                if ($servfailDomains.Contains($domainName)) { continue }
                # Non-sending domains (v=spf1 -all) do not send email: DKIM is not applicable.
                if ($spfNullDomains.Contains($domainName)) { continue }
                $config = $DkimConfigs | Where-Object { $_.Domain -eq $domainName }
                if ($config -and $config.Enabled) { $dkimEnabled += $domainName }
                else { $dkimMissing += $domainName }
            }

            $dkimTotal = $dkimEnabled.Count + $dkimMissing.Count
            if ($dkimTotal -eq 0) {
                Write-DnsNoDomainSetting -Setting 'DKIM Signing' -CheckId 'DNS-DKIM-001' -RecommendedValue 'DKIM for all sending domains' -NonSending $spfNullDomains.Count
            }
            elseif ($dkimMissing.Count -eq 0) {
                $settingParams = @{
                    Category         = 'DNS Authentication'
                    Setting          = 'DKIM Signing'
                    CurrentValue     = "$($dkimEnabled.Count)/$dkimTotal domains have DKIM enabled"
                    RecommendedValue = 'DKIM for all sending domains'
                    Status           = 'Pass'
                    CheckId          = 'DNS-DKIM-001'
                    Remediation      = 'No action needed.'
                }
                Add-Setting @settingParams
            }
            else {
                $settingParams = @{
                    Category         = 'DNS Authentication'
                    Setting          = 'DKIM Signing'
                    CurrentValue     = "$($dkimEnabled.Count)/$dkimTotal domains -- missing: $($dkimMissing -join ', ')"
                    RecommendedValue = 'DKIM for all sending domains'
                    Status           = 'Fail'
                    CheckId          = 'DNS-DKIM-001'
                    Remediation      = "Enable DKIM for: $($dkimMissing -join ', '). Run: New-DkimSigningConfig -DomainName <domain> -Enabled `$true. Microsoft Defender portal > Email & collaboration > Policies & rules > Threat policies > Email authentication settings > DKIM."
                }
                Add-Setting @settingParams
            }
        }
    }
    catch [System.Management.Automation.CommandNotFoundException] {
        $gapParams = @{
            Source             = 'DKIM signing configuration'
            Reason             = 'Get-DkimSigningConfig is not available; connect Exchange Online PowerShell'
            CheckId            = 'DNS-DKIM-001'
            Category           = 'DNS Authentication'
            SettingName        = @{ 'DNS-DKIM-001' = 'DKIM Signing' }
            EvidenceSource     = 'Get-DkimSigningConfig'
            PermissionRequired = 'Exchange View-Only Configuration'
        }
        Register-EvidenceGap @gapParams
    }
    catch {
        Write-Warning "Could not check DKIM configuration: $_"
    }

    # ------------------------------------------------------------------
    # 3. DMARC Records (CIS 2.1.10)
    # ------------------------------------------------------------------
    try {
        Write-Verbose "Checking DMARC records..."
        $dmarcMissing    = @()
        $dmarcMultiple   = @()   # more than one record: receivers ignore all of them
        $dmarcNone       = @()   # p=none — monitoring only, no enforcement
        $dmarcInert      = @()   # p=quarantine, but pct=0 or t=y takes it back to none
        $dmarcQuarantine = @()   # p=quarantine — staged rollout in progress
        $dmarcPartial    = @()   # p=reject, but not for all mail or not for subdomains
        $dmarcReject     = @()   # p=reject — fully enforced
        foreach ($domain in $authDomains) {
            $domainName = $domain.DomainName
            if ($servfailDomains.Contains($domainName)) { continue }
            $dmarc = Get-DmarcPolicy -Record @(Resolve-DnsRecord -Name "_dmarc.$domainName" -Type TXT -ErrorAction SilentlyContinue)
            if ($dmarc.Enforced) { $null = $dmarcEnforcingDomains.Add($domainName) }
            $notes = @($dmarc.Weakness) + @(if ($dmarc.SubdomainWeaker) { "sp=$($dmarc.SubdomainPolicy)" })
            $label = if ($notes.Count -gt 0) { "$domainName ($($notes -join ', '))" } else { $domainName }
            if ($dmarc.RecordCount -eq 0) { $dmarcMissing += $domainName }
            elseif ($dmarc.RecordCount -gt 1) { $dmarcMultiple += "$domainName ($($dmarc.RecordCount) records)" }
            elseif ($dmarc.Policy -eq 'none') { $dmarcNone += $domainName }
            elseif ($dmarc.EffectivePolicy -eq 'none') { $dmarcInert += $label }
            elseif ($dmarc.Policy -eq 'quarantine') { $dmarcQuarantine += $label }
            elseif ($notes.Count -gt 0) { $dmarcPartial += $label }
            else { $dmarcReject += $domainName }
        }

        $dmarcFailing = $dmarcMissing.Count + $dmarcMultiple.Count + $dmarcNone.Count + $dmarcInert.Count
        $totalDomains = $dmarcReject.Count + $dmarcPartial.Count + $dmarcQuarantine.Count + $dmarcFailing
        if ($totalDomains -eq 0) {
            Write-DnsNoDomainSetting -Setting 'DMARC Records' -CheckId 'DNS-DMARC-001' -RecommendedValue 'DMARC p=reject for all domains'
        }
        elseif ($dmarcReject.Count -eq $totalDomains) {
            # All domains at p=reject
            $settingParams = @{
                Category         = 'DNS Authentication'
                Setting          = 'DMARC Records'
                CurrentValue     = "$($dmarcReject.Count)/$totalDomains domains at p=reject"
                RecommendedValue = 'DMARC p=reject for all domains'
                Status           = 'Pass'
                CheckId          = 'DNS-DMARC-001'
                Remediation      = 'No action needed.'
            }
            Add-Setting @settingParams
        }
        elseif ($dmarcFailing -eq 0) {
            # Every domain acts on failing mail, but not yet on all of it with p=reject
            $states = @()
            $fixes = @()
            if ($dmarcQuarantine.Count -gt 0) {
                $states += "$($dmarcQuarantine.Count) at p=quarantine (staged): $($dmarcQuarantine -join ', ')"
                $fixes += "Advance p=quarantine domains to p=reject once DMARC reports confirm no legitimate mail is failing: $($dmarcQuarantine -join ', ')"
            }
            if ($dmarcPartial.Count -gt 0) {
                $states += "$($dmarcPartial.Count) at p=reject with gaps: $($dmarcPartial -join ', ')"
                $fixes += "Close the gaps in p=reject by removing pct and t=y, and by raising sp to reject: $($dmarcPartial -join ', ')"
            }
            $settingParams = @{
                Category         = 'DNS Authentication'
                Setting          = 'DMARC Records'
                CurrentValue     = "$($dmarcReject.Count)/$totalDomains at p=reject; $($states -join '; ')"
                RecommendedValue = 'DMARC p=reject for all domains'
                Status           = 'Warning'
                CheckId          = 'DNS-DMARC-001'
                Remediation      = $fixes -join '. '
            }
            Add-Setting @settingParams
        }
        else {
            $issues = @()
            $fixes = @()
            if ($dmarcMissing.Count -gt 0) {
                $issues += "missing: $($dmarcMissing -join ', ')"
                $fixes += "Add a DMARC record for: $($dmarcMissing -join ', ')."
            }
            if ($dmarcMultiple.Count -gt 0) {
                $issues += "more than one record, so receivers ignore DMARC: $($dmarcMultiple -join ', ')"
                $fixes += "Keep one DMARC record and delete the others for: $($dmarcMultiple -join ', ')."
            }
            if ($dmarcNone.Count -gt 0) {
                $issues += "p=none: $($dmarcNone -join ', ')"
                $fixes += "Move from p=none to p=quarantine, then p=reject, for: $($dmarcNone -join ', ')."
            }
            if ($dmarcInert.Count -gt 0) {
                $issues += "p=quarantine without effect: $($dmarcInert -join ', ')"
                $fixes += "Remove pct and t=y so that p=quarantine applies for: $($dmarcInert -join ', ')."
            }
            if ($dmarcQuarantine.Count -gt 0) {
                $issues += "p=quarantine (staged): $($dmarcQuarantine -join ', ')"
                $fixes += "Advance to p=reject for: $($dmarcQuarantine -join ', ')."
            }
            if ($dmarcPartial.Count -gt 0) {
                $issues += "p=reject with gaps: $($dmarcPartial -join ', ')"
                $fixes += "Remove pct and t=y, and raise sp to reject, for: $($dmarcPartial -join ', ')."
            }
            $settingParams = @{
                Category         = 'DNS Authentication'
                Setting          = 'DMARC Records'
                CurrentValue     = "$($dmarcReject.Count)/$totalDomains at p=reject -- $($issues -join '; ')"
                RecommendedValue = 'DMARC p=reject for all domains'
                Status           = 'Fail'
                CheckId          = 'DNS-DMARC-001'
                Remediation      = "$($fixes -join ' ') Start new records at p=none with rua= to gather reports, then advance to p=quarantine, then p=reject. Example: v=DMARC1; p=reject; rua=mailto:dmarc@yourdomain.com"
            }
            Add-Setting @settingParams
        }
    }
    catch {
        Write-Warning "Could not check DMARC records: $_"
    }

    # ------------------------------------------------------------------
    # 3b. SPF Enforcement (DNS-SPF-002)
    # ------------------------------------------------------------------
    # DNS-SPF-001 only checks that a record exists (CIS 2.1.8). This scores what
    # the record does with mail from servers it does not list.
    try {
        Write-Verbose "Checking SPF enforcement..."
        $spfFail = @()
        $spfWarn = @()
        $spfOk   = @()
        $spfNotes = @()
        foreach ($domainName in @($spfRecordMap.Keys | Sort-Object)) {
            $records = @($spfRecordMap[$domainName])
            if ($records.Count -gt 1) {
                $spfFail += "$domainName ($($records.Count) SPF records, PermError)"
                continue
            }
            $summary = Get-SpfRecordSummary -Record $records[0]
            if ($summary.Unresolved.Count -gt 0) {
                $spfNotes += "$domainName could not resolve $($summary.Unresolved -join ', ')"
            }
            if ($summary.Lookups -gt 10) {
                $spfFail += "$domainName ($($summary.Lookups) DNS lookups, limit 10, PermError)"
                continue
            }
            switch ($summary.AllQualifier) {
                '-' { $spfOk += $domainName }
                '~' {
                    if ($dmarcEnforcingDomains.Contains($domainName)) { $spfOk += $domainName }
                    else { $spfWarn += "$domainName (~all without enforcing DMARC)" }
                }
                '+' { $spfFail += "$domainName (+all authorizes any server)" }
                '?' { $spfFail += "$domainName (?all is neutral)" }
                default { $spfFail += "$domainName (no all mechanism, defaults to neutral)" }
            }
        }

        $spfEvalTotal = $spfOk.Count + $spfWarn.Count + $spfFail.Count
        $spfRecommended = 'SPF ends in -all (or ~all with DMARC p=quarantine/reject), one record, 10 DNS lookups or fewer'
        $noteText = if ($spfNotes.Count -gt 0) { " (not counted: $($spfNotes -join '; '))" } else { '' }
        if ($spfEvalTotal -eq 0) {
            if ($spfMissing.Count -gt 0) {
                $settingParams = @{
                    Category         = 'DNS Authentication'
                    Setting          = 'SPF Enforcement'
                    CurrentValue     = 'No SPF records to evaluate'
                    RecommendedValue = $spfRecommended
                    Status           = 'NotApplicable'
                    CheckId          = 'DNS-SPF-002'
                    Remediation      = 'Publish SPF records first; DNS-SPF-001 lists the domains without one.'
                }
                Add-Setting @settingParams
            }
            else {
                Write-DnsNoDomainSetting -Setting 'SPF Enforcement' -CheckId 'DNS-SPF-002' -RecommendedValue $spfRecommended
            }
        }
        else {
            $parts = @()
            if ($spfFail.Count -gt 0) { $parts += "fail: $($spfFail -join '; ')" }
            if ($spfWarn.Count -gt 0) { $parts += "warning: $($spfWarn -join '; ')" }
            $status = if ($spfFail.Count -gt 0) { 'Fail' } elseif ($spfWarn.Count -gt 0) { 'Warning' } else { 'Pass' }
            $current = "$($spfOk.Count)/$spfEvalTotal domains enforce SPF"
            if ($parts.Count -gt 0) { $current += " -- $($parts -join ' | ')" }
            $current += $noteText
            $remediation = if ($status -eq 'Pass') { 'No action needed.' } else {
                'End each sending domain''s SPF record in -all once every legitimate sender is listed (~all is acceptable only behind DMARC p=quarantine or p=reject). Publish exactly one v=spf1 record per domain, and flatten or remove include: chains that exceed 10 DNS lookups. Example: v=spf1 include:spf.protection.outlook.com -all'
            }
            $settingParams = @{
                Category         = 'DNS Authentication'
                Setting          = 'SPF Enforcement'
                CurrentValue     = $current
                RecommendedValue = $spfRecommended
                Status           = $status
                CheckId          = 'DNS-SPF-002'
                Remediation      = $remediation
            }
            Add-Setting @settingParams
        }
    }
    catch {
        Write-Warning "Could not check SPF enforcement: $_"
    }

    # ------------------------------------------------------------------
    # 4. MX Records (DNS-MX-001)
    # ------------------------------------------------------------------
    try {
        Write-Verbose "Checking MX records..."
        # Exchange Online host names: worldwide and GCC, GCC High and DoD (#1439), and domains with
        # DNSSEC (https://learn.microsoft.com/purview/how-smtp-dane-works).
        $exoMxPattern = '\.(mail\.protection\.(outlook\.com|office365\.us)|mx\.microsoft)$'
        $exoMxAdvice = 'MX pointing to Exchange Online (*.mail.protection.outlook.com, or *.mail.protection.office365.us in GCC High and DoD) for all sending domains'
        $mxPass    = @()   # domains routed to Exchange Online
        $mxNullMx  = @()   # domains with RFC 7505 null MX (0 .): intentional non-sending
        $mxWarning = @()   # domains with third-party relay MX
        $mxFail    = @()   # domains with no MX record

        foreach ($domain in $authDomains) {
            $domainName = $domain.DomainName
            if ($servfailDomains.Contains($domainName)) { continue }
            $mxRecords = @(Resolve-DnsRecord -Name $domainName -Type MX -ErrorAction SilentlyContinue)

            if (-not $mxRecords -or $mxRecords.Count -eq 0) {
                $mxFail += $domainName
                continue
            }

            # RFC 7505 null MX: NameExchange is '.' — explicit declaration that the domain
            # accepts no mail. Treat as Pass; non-sending domain lockdown is intentional.
            $isNullMx = $mxRecords | Where-Object { $_.NameExchange -eq '.' -or $_.NameExchange -eq '' }
            if ($isNullMx) {
                $mxNullMx += $domainName
                $null = $nullMxDomains.Add($domainName)
                continue
            }

            $mxHostMap[$domainName] = @($mxRecords | ForEach-Object { "$($_.NameExchange)".TrimEnd('.') } | Where-Object { $_ })
            $pointsToExo = $mxRecords | Where-Object { "$($_.NameExchange)".TrimEnd('.') -match $exoMxPattern }
            if ($pointsToExo) { $mxPass += $domainName }
            else { $mxWarning += "$domainName ($($mxRecords[0].NameExchange))" }
        }

        $total = $mxPass.Count + $mxNullMx.Count + $mxWarning.Count + $mxFail.Count
        if ($total -eq 0) {
            Write-DnsNoDomainSetting -Setting 'MX Records' -CheckId 'DNS-MX-001' -RecommendedValue $exoMxAdvice
        }
        elseif ($mxFail.Count -eq 0 -and $mxWarning.Count -eq 0) {
            $nullNote = if ($mxNullMx.Count -gt 0) { "; $($mxNullMx.Count) null MX (non-sending)" } else { '' }
            $settingParams = @{
                Category         = 'DNS Authentication'
                Setting          = 'MX Records'
                CurrentValue     = "$($mxPass.Count)/$total domains route to Exchange Online$nullNote"
                RecommendedValue = $exoMxAdvice
                Status           = 'Pass'
                CheckId          = 'DNS-MX-001'
                Remediation      = 'No action needed.'
            }
            Add-Setting @settingParams
        }
        elseif ($mxFail.Count -gt 0) {
            $details = @()
            if ($mxPass.Count -gt 0)    { $details += "$($mxPass.Count) EXO" }
            if ($mxNullMx.Count -gt 0)  { $details += "$($mxNullMx.Count) null MX" }
            if ($mxWarning.Count -gt 0) { $details += "$($mxWarning.Count) third-party" }
            if ($mxFail.Count -gt 0)    { $details += "no MX record: $($mxFail -join ', ')" }
            $settingParams = @{
                Category         = 'DNS Authentication'
                Setting          = 'MX Records'
                CurrentValue     = "$($mxPass.Count)/$total to EXO -- $($details -join '; ')"
                RecommendedValue = $exoMxAdvice
                Status           = 'Fail'
                CheckId          = 'DNS-MX-001'
                Remediation      = "These domains have no MX record: $($mxFail -join ', '). If a domain receives mail, add the MX record that the M365 admin center shows under Settings > Domains > DNS records. If it does not, publish a null MX record (0 .) to say so."
            }
            Add-Setting @settingParams
        }
        else {
            # All domains have MX but some point to third-party relays (Proofpoint, Mimecast, etc.)
            $settingParams = @{
                Category         = 'DNS Authentication'
                Setting          = 'MX Records'
                CurrentValue     = "$($mxPass.Count)/$total to EXO; third-party relay: $($mxWarning -join '; ')"
                RecommendedValue = $exoMxAdvice
                Status           = 'Warning'
                CheckId          = 'DNS-MX-001'
                Remediation      = 'Verify third-party relay is intentional (e.g. Proofpoint, Mimecast). If not, use the MX record that the M365 admin center shows under Settings > Domains > DNS records.'
            }
            Add-Setting @settingParams
        }
    }
    catch {
        Write-Warning "Could not check MX records: $_"
    }

    # ------------------------------------------------------------------
    # 5. MTA-STS (DNS-MTASTS-001)
    # ------------------------------------------------------------------
    # Inbound transport security, so only domains that receive mail (real MX,
    # not null MX) are in scope. TLS-RPT is reported alongside but not scored.
    try {
        Write-Verbose "Checking MTA-STS policies..."
        $stsPass = @()
        $stsWarn = @()
        $stsFail = @()
        $tlsRptMissing = @()
        foreach ($domainName in @($mxHostMap.Keys | Sort-Object)) {
            $tlsRpt = @(Resolve-DnsRecord -Name "_smtp._tls.$domainName" -Type TXT -ErrorAction SilentlyContinue) |
                Where-Object { $_.Strings -and (($_.Strings -join '') -match '^v=TLSRPTv1') }
            if (-not $tlsRpt) { $tlsRptMissing += $domainName }

            $stsTxt = @(Resolve-DnsRecord -Name "_mta-sts.$domainName" -Type TXT -ErrorAction SilentlyContinue) |
                Where-Object { $_.Strings -and (($_.Strings -join '') -match '^v=STSv1') }
            if (-not $stsTxt) {
                $stsFail += "$domainName (no _mta-sts record)"
                continue
            }
            $policy = Get-MtaStsPolicy -Domain $domainName
            if ($policy.Error) {
                $stsFail += "$domainName ($($policy.Error))"
                continue
            }
            switch ($policy.Mode) {
                'enforce' {
                    $uncovered = @($mxHostMap[$domainName] | Where-Object { -not (Test-MtaStsMxMatch -HostName $_ -Patterns $policy.Mx) })
                    if ($uncovered.Count -gt 0) {
                        $stsFail += "$domainName (enforce policy does not list MX $($uncovered -join ', '); compliant senders will refuse delivery)"
                    }
                    else { $stsPass += $domainName }
                }
                'testing' { $stsWarn += "$domainName (mode: testing)" }
                default   { $stsFail += "$domainName (mode: $($policy.Mode))" }
            }
        }

        $stsTotal = $stsPass.Count + $stsWarn.Count + $stsFail.Count
        $stsRecommended = 'MTA-STS policy in mode: enforce covering every MX host, for all mail-receiving domains'
        if ($stsTotal -eq 0) {
            if ($servfailDomains.Count -gt 0) {
                Write-DnsNoDomainSetting -Setting 'MTA-STS Policy' -CheckId 'DNS-MTASTS-001' -RecommendedValue $stsRecommended
            }
            else {
                $settingParams = @{
                    Category         = 'DNS Authentication'
                    Setting          = 'MTA-STS Policy'
                    CurrentValue     = 'No mail-receiving domains (no MX or null MX on every domain)'
                    RecommendedValue = $stsRecommended
                    Status           = 'NotApplicable'
                    CheckId          = 'DNS-MTASTS-001'
                    Remediation      = 'No action needed.'
                }
                Add-Setting @settingParams
            }
        }
        else {
            $parts = @()
            if ($stsFail.Count -gt 0) { $parts += "fail: $($stsFail -join '; ')" }
            if ($stsWarn.Count -gt 0) { $parts += "warning: $($stsWarn -join '; ')" }
            $status = if ($stsFail.Count -gt 0) { 'Fail' } elseif ($stsWarn.Count -gt 0) { 'Warning' } else { 'Pass' }
            $current = "$($stsPass.Count)/$stsTotal domains enforce MTA-STS"
            if ($parts.Count -gt 0) { $current += " -- $($parts -join ' | ')" }
            if ($tlsRptMissing.Count -gt 0) { $current += " (TLS-RPT not published: $($tlsRptMissing -join ', '))" }
            $remediation = if ($status -eq 'Pass') { 'No action needed.' } else {
                'Publish a _mta-sts TXT record (v=STSv1; id=<date>) and host a policy at https://mta-sts.<domain>/.well-known/mta-sts.txt with mx: lines covering every MX host (for Exchange Online: mx: *.mail.protection.outlook.com, or *.mail.protection.office365.us in GCC High and DoD). Publish TLS-RPT (_smtp._tls TXT, v=TLSRPTv1; rua=mailto:...) and run mode: testing until reports are clean, then switch to mode: enforce.'
            }
            $settingParams = @{
                Category         = 'DNS Authentication'
                Setting          = 'MTA-STS Policy'
                CurrentValue     = $current
                RecommendedValue = $stsRecommended
                Status           = $status
                CheckId          = 'DNS-MTASTS-001'
                Remediation      = $remediation
            }
            Add-Setting @settingParams
        }
    }
    catch {
        Write-Warning "Could not check MTA-STS policies: $_"
    }

    # -- Defensive lockdown Info: domains with full non-sending lockdown pattern ----
    # Requires all three signals: null SPF (v=spf1 -all) + null MX (RFC 7505) +
    # enforcing DMARC (p=reject or p=quarantine). Missing any one signal means the
    # domain is only partially protected.
    $lockdownDomains = @($authDomains | Where-Object {
        $spfNullDomains.Contains($_.DomainName) -and
        $nullMxDomains.Contains($_.DomainName) -and
        $dmarcEnforcingDomains.Contains($_.DomainName)
    } | ForEach-Object { $_.DomainName })
    if ($lockdownDomains.Count -gt 0) {
        $settingParams = @{
            Category         = 'DNS Authentication'
            Setting          = 'Non-Sending Domain Lockdown'
            CurrentValue     = "$($lockdownDomains.Count) domain(s) fully locked down: $($lockdownDomains -join ', ')"
            RecommendedValue = 'v=spf1 -all, null MX (0 . per RFC 7505), DMARC p=reject for non-sending domains'
            Status           = 'Pass'
            CheckId          = 'DNS-LOCKDOWN-001'
            Remediation      = 'No action needed.'
        }
        Add-Setting @settingParams
    }

    $ErrorActionPreference = 'Stop'
}

# ------------------------------------------------------------------
# Output
# ------------------------------------------------------------------
Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'DNS Authentication'
