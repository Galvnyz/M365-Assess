<#
.SYNOPSIS
    Deterministic PII redaction rules for the sanitized evidence package (D4 #788).
.DESCRIPTION
    Pure function module. Provides Invoke-RedactionRules for stripping
    user-identifiable information from arbitrary text content while preserving
    join keys via SHA-256-truncated tokens.

    Replacements use stable hashes: the same UPN always produces the same
    <user-xxxxxxxx> token across all artifacts in the package. This lets an
    auditor still see correlations ("user-a3f81b29 fails MFA on CA-001 and has
    admin role on ROLE-001") without ever seeing the underlying UPN.

    Categories redacted:
      - UPNs / email addresses        -> <user-{hash}>
      - The user in a OneDrive path   -> <user-{hash}>
      - Tenant host names (*.onmicrosoft.*, *.sharepoint.*)
                                      -> <domain-{hash}>
      - IPv4 / IPv6 addresses         -> <ip-{hash}>
      - Application/Tenant GUIDs      -> <guid-{hash}>  (preserves GUID structure)

    Tenant display name is redacted via -TenantDisplayName param when the
    caller knows it; we don't try to discover it from text alone since
    "Contoso" inside a control description shouldn't be touched.
.NOTES
    Without -Salt the token is SHA-256(value) truncated to 8 hex chars. That
    form is deterministic across packages, which also means anyone who can
    guess a UPN (the tenant domain is usually known) can confirm the guess by
    hashing it. Callers that produce shareable output should pass -Salt (see
    New-RedactionSalt): the token then becomes HMAC-SHA-256(salt, value)
    truncated to 16 hex chars. Tokens stay stable within one package, so join
    keys survive, but cannot be reversed or correlated across packages
    because the salt is never written anywhere.
#>

function New-RedactionSalt {
    <#
    .SYNOPSIS
        Returns 32 random bytes for use as a per-package redaction salt.
    .EXAMPLE
        $salt = New-RedactionSalt
    #>
    [CmdletBinding()]
    [OutputType([byte[]])]
    param()
    $bytes = [byte[]]::new(32)
    [System.Security.Cryptography.RandomNumberGenerator]::Fill($bytes)
    return , $bytes
}

function Get-RedactionToken {
    <#
    .SYNOPSIS
        Returns a deterministic redaction token for a single value.
    .PARAMETER Value
        The plaintext value to redact.
    .PARAMETER Prefix
        Token prefix (e.g. 'user', 'ip', 'guid').
    .PARAMETER Salt
        Optional key. When supplied the token is an HMAC-SHA-256 truncated to
        16 hex chars instead of a plain SHA-256 truncated to 8.
    .OUTPUTS
        String of the form '<{prefix}-{hex chars}>'.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Value,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Prefix,

        [Parameter()]
        [byte[]]$Salt
    )
    if ([string]::IsNullOrEmpty($Value)) { return "<$Prefix-empty>" }
    if ($Salt -and $Salt.Length -gt 0) {
        $hmac = [System.Security.Cryptography.HMACSHA256]::new($Salt)
        try {
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($Value.ToLowerInvariant())
            $hash  = $hmac.ComputeHash($bytes)
            $hex   = -join ($hash[0..7] | ForEach-Object { $_.ToString('x2') })
            return "<$Prefix-$hex>"
        }
        finally {
            $hmac.Dispose()
        }
    }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($Value.ToLowerInvariant())
        $hash  = $sha.ComputeHash($bytes)
        $hex   = -join ($hash[0..3] | ForEach-Object { $_.ToString('x2') })
        return "<$Prefix-$hex>"
    }
    finally {
        $sha.Dispose()
    }
}

function Test-Ipv6Text {
    <#
    .SYNOPSIS
        Says whether a text is an IPv6 address and not a piece of code.
    .PARAMETER Text
        One candidate, without spaces.
    .EXAMPLE
        Test-Ipv6Text -Text '2001:db8::1'
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Text
    )

    if ($Text -notmatch ':.*:' -or $Text -eq '::') { return $false }
    if ($Text -notmatch '\d' -and @($Text -split ':' | Where-Object { $_ }).Count -lt 3) { return $false }
    $address = $null
    return [System.Net.IPAddress]::TryParse($Text, [ref]$address)
}

function Invoke-RedactionRules {
    <#
    .SYNOPSIS
        Applies the full PII redaction ruleset to a string of text.
    .PARAMETER Text
        Input text. Returned unchanged if empty or null.
    .PARAMETER TenantDisplayName
        Optional. Tenant display name(s); every case-insensitive occurrence
        is replaced with <tenant>. Names shorter than 3 characters are ignored.
    .PARAMETER TenantDomains
        Optional. Tenant domains (verified, default, initial). Each occurrence
        outside an address is replaced with a <domain-{hash}> token.
    .PARAMETER Salt
        Optional per-package salt from New-RedactionSalt. See Get-RedactionToken.
    .OUTPUTS
        Redacted string.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [AllowNull()]
        [string]$Text,

        [Parameter()]
        [string[]]$TenantDisplayName,

        [Parameter()]
        [string[]]$TenantDomains,

        [Parameter()]
        [byte[]]$Salt
    )
    if ([string]::IsNullOrEmpty($Text)) { return $Text }
    $result = $Text

    # Email / UPN pass FIRST. Running tenant-name first would eat the domain
    # portion of any email containing the tenant name (admin@contoso.com ->
    # admin@<tenant>.com), leaving the address half-redacted and undetectable
    # by later regexes. Replacing the whole address with <user-{hash}> first
    # neutralises that risk.
    # '#' is allowed in the local part so guest UPNs
    # (user_example.com#EXT#@tenant.onmicrosoft.com) are matched whole. An
    # apostrophe is allowed inside the name (o'brien) but not at its edge, where
    # it is a quote (#1429).
    $userChar = "[\p{L}\p{N}._%+#!^~-]"
    $emailPattern = "$userChar(?:(?:$userChar|')*$userChar)?@[\p{L}\p{N}.-]+\.\p{L}{2,}"
    $result = [regex]::Replace($result, $emailPattern, {
        param($m) Get-RedactionToken -Value $m.Value -Prefix 'user' -Salt $Salt
    })

    # A OneDrive address holds the user name and domain (/personal/jane_contoso_com).
    $result = [regex]::Replace($result, '(?i)(?<=(?:/|%2F)personal(?:/|%2F))(?:(?!%2F)[^/\s"''<>?#,;()\[\]|])+', {
        param($m) Get-RedactionToken -Value $m.Value -Prefix 'user' -Salt $Salt
    })

    # Every initial domain and SharePoint host names an organization, also when
    # the caller does not know the domain. GCC High and DoD use other suffixes.
    $hostPattern = '(?i)(?<![A-Za-z0-9-])(?:[a-z0-9][a-z0-9-]*\.)+onmicrosoft\.(?:com|us|cn|de)(?![A-Za-z0-9-])|(?<![A-Za-z0-9-])[a-z0-9][a-z0-9-]*\.(?:sharepoint\.(?:com|us|cn|de)|dps\.mil)(?![A-Za-z0-9-])'
    $result = [regex]::Replace($result, $hostPattern, {
        param($m) Get-RedactionToken -Value $m.Value -Prefix 'domain' -Salt $Salt
    })

    # Tenant domain pass -- after email (so addresses become user tokens
    # whole) and before the display-name pass. Bare domains in setting names,
    # URLs and free text match no other pattern.
    $domainNames = [System.Collections.Generic.List[string]]::new()
    foreach ($d in @($TenantDomains)) {
        if ([string]::IsNullOrWhiteSpace($d)) { continue }
        $d = $d.Trim().TrimEnd('.').ToLowerInvariant()
        if ($d -notmatch '\.') { continue }
        $domainNames.Add($d)
    }
    foreach ($d in @($domainNames | Sort-Object -Property Length -Descending -Unique)) {
        $pattern = '(?<![A-Za-z0-9-])' + [regex]::Escape($d) + '(?![A-Za-z0-9-])'
        $result = [regex]::Replace($result, $pattern, {
            param($m) Get-RedactionToken -Value $m.Value -Prefix 'domain' -Salt $Salt
        }, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    }

    # Tenant display name pass -- runs after email so only bare mentions in
    # narrative text are caught. Case-insensitive.
    foreach ($name in @($TenantDisplayName | Where-Object { $_ -and $_.Trim().Length -ge 3 } |
            ForEach-Object { $_.Trim() } | Sort-Object -Property Length -Descending -Unique)) {
        $escaped = [regex]::Escape($name)
        $result = [regex]::Replace($result, $escaped, '<tenant>', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    }

    # IPv4 (4 octets 0-255). No letter, digit or dot next to it, so v1.2.3.4 and
    # longer version strings stay. An underscore can be next to it (host_10.0.0.1).
    $ipv4Pattern = '(?<![A-Za-z0-9.])(?:(?:25[0-5]|2[0-4]\d|1\d\d|\d{1,2})\.){3}(?:25[0-5]|2[0-4]\d|1\d\d|\d{1,2})(?![A-Za-z0-9]|\.\d)'
    $result = [regex]::Replace($result, $ipv4Pattern, {
        param($m) Get-RedactionToken -Value $m.Value -Prefix 'ip' -Salt $Salt
    })

    # IPv6: a run of hex digits and colons that parses as an address. Code can
    # look like one ([File]::Add, a::before), so a '::' after a bracket does not
    # start an address, and it needs a digit or at least three groups.
    $result = [regex]::Replace($result, '(?<![0-9A-Za-z])(?:(?<![\])])::|[0-9A-Fa-f])[0-9A-Fa-f:]*(?:[0-9A-Fa-f]|::)(?![0-9A-Za-z])', {
        param($m)
        $v = $m.Value
        if (-not (Test-Ipv6Text -Text $v)) { return $v }
        Get-RedactionToken -Value $v -Prefix 'ip' -Salt $Salt
    })

    # GUIDs (8-4-4-4-12). Preserve the structural shape so consumers can still
    # spot "this is a GUID" while not seeing the value. Token is shorter than
    # a real GUID, so it's visually distinct.
    $guidPattern = '(?<![0-9a-fA-F])[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}(?![0-9a-fA-F])'
    $result = [regex]::Replace($result, $guidPattern, {
        param($m) Get-RedactionToken -Value $m.Value -Prefix 'guid' -Salt $Salt
    })

    return $result
}

function Get-RedactionLeftover {
    <#
    .SYNOPSIS
        Looks for identifying text in a finished redacted file.
    .DESCRIPTION
        A second look with its own, looser patterns (#1429), so a value that the
        redaction rules miss does not ship without notice. It returns the kinds of
        text it found, never the text itself.
    .PARAMETER Text
        The redacted JSON or text.
    .PARAMETER TenantDisplayName
        Tenant display name(s) that must not appear.
    .PARAMETER TenantDomains
        Tenant domains that must not appear.
    .PARAMETER AllowGuid
        Accept GUIDs. A redacted OSCAL document holds new random ones.
    .OUTPUTS
        The kinds of text found. Nothing when the file is clean.
    .EXAMPLE
        Get-RedactionLeftover -Text $json -TenantDomains 'contoso.com'
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Text,

        [Parameter()]
        [string[]]$TenantDisplayName,

        [Parameter()]
        [string[]]$TenantDomains,

        [Parameter()]
        [switch]$AllowGuid
    )

    # JSON writes these as escapes, which would hide what is next to an address.
    $plain = $Text.Replace('\u003C', '<').Replace('\u003c', '<').Replace('\u003E', '>').Replace('\u003e', '>').Replace('\u0027', "'").Replace('\u0022', '"').Replace('\u0026', '&')
    $plain = $plain -creplace '\\[nrt]', ' ' -replace '\\/', '/'

    if ($plain -match '[\p{L}\p{N}]@[\p{L}\p{N}.-]+\.\p{L}{2}') { 'an email address' }
    if ($plain -match '(?:/|%2F)personal(?:/|%2F)[\p{L}\p{N}]') { 'a OneDrive address' }
    if ($plain -match '[a-z0-9]\.(?:(?:onmicrosoft|sharepoint)\.(?:com|us|cn|de)|dps\.mil)(?![a-z0-9-])') { 'a tenant host name' }
    if (-not $AllowGuid -and $plain -match '[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}') { 'an ID' }
    foreach ($candidate in [regex]::Matches($plain, '(?<![A-Za-z0-9.])\d{1,3}(?:\.\d{1,3}){3}(?![A-Za-z0-9]|\.\d)')) {
        if (@($candidate.Value -split '\.' | Where-Object { [int]$_ -gt 255 }).Count -eq 0) { 'an IP address'; break }
    }
    foreach ($candidate in [regex]::Matches($plain, '(?<![\]\):0-9A-Za-z])[0-9A-Fa-f:]*::?[0-9A-Fa-f:]+(?![0-9A-Za-z])')) {
        if (Test-Ipv6Text -Text $candidate.Value.TrimEnd(':')) { 'an IPv6 address'; break }
    }
    foreach ($known in @($TenantDomains | Where-Object { $_ -and $_ -match '\.' })) {
        if ($plain -match ('(?<![A-Za-z0-9-])' + [regex]::Escape($known.Trim().TrimEnd('.')) + '(?![A-Za-z0-9-])')) { 'a domain of the tenant'; break }
    }
    # Field names come from the tool, so a tenant called 'Current' does not count there.
    $values = $plain -replace '"[^"\\]*"\s*:', ' '
    foreach ($known in @($TenantDisplayName | Where-Object { $_ -and $_.Trim().Length -ge 3 })) {
        if ($values.Contains($known.Trim(), [StringComparison]::OrdinalIgnoreCase)) { 'the name of the organization'; break }
    }
}

function ConvertTo-RedactedJson {
    <#
    .SYNOPSIS
        Applies the redaction ruleset to every string value in a JSON document.
    .DESCRIPTION
        Parses the JSON, redacts each string value individually and serialises
        the result. Working on parsed values (not on the raw text) means an
        escape sequence next to an address cannot be half-consumed by a regex,
        and the output is always valid JSON. Property names are left as they
        are. The serialiser escapes '<', '>', '&' and quotes as \uXXXX, so the
        output is safe to embed in an HTML script element.
    .PARAMETER Json
        A JSON document (object or array).
    .PARAMETER TenantDisplayName
        Optional tenant display name(s) to replace with <tenant>.
    .PARAMETER TenantDomains
        Optional tenant domains to replace with <domain-{hash}> tokens.
    .PARAMETER Salt
        Optional per-package salt from New-RedactionSalt.
    .PARAMETER ForFile
        Write indented JSON with readable '<' and '>' for a standalone .json
        file. Do NOT use for JSON that will be embedded in HTML.
    .OUTPUTS
        Redacted JSON string.
    .EXAMPLE
        ConvertTo-RedactedJson -Json $json -TenantDisplayName 'Contoso' -Salt $salt
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Json,

        [Parameter()]
        [string[]]$TenantDisplayName,

        [Parameter()]
        [string[]]$TenantDomains,

        [Parameter()]
        [byte[]]$Salt,

        [Parameter()]
        [switch]$ForFile
    )

    $root = [System.Text.Json.Nodes.JsonNode]::Parse($Json)
    $stringKind = [System.Text.Json.JsonValueKind]::String

    # Iterative walk: report data can be deep and wide, so avoid recursion.
    $stack = [System.Collections.Generic.Stack[object]]::new()
    $stack.Push($root)
    while ($stack.Count -gt 0) {
        $node = $stack.Pop()
        $keys = if ($node -is [System.Text.Json.Nodes.JsonObject]) {
            @(foreach ($pair in $node) { $pair.Key })
        }
        elseif ($node -is [System.Text.Json.Nodes.JsonArray]) {
            @(0..($node.Count - 1) | Where-Object { $node.Count -gt 0 })
        }
        else {
            @()
        }

        foreach ($key in $keys) {
            # These fields can contain arbitrary notes, raw source rows or
            # local working state. Pattern redaction cannot make them safe.
            if ($node -is [System.Text.Json.Nodes.JsonObject] -and
                $key -in @('assessmentDecisions','decisions','decision','actionable','drillthrough','drillThroughData',
                           'reportExtras','reportOverrides','reportState','sourceRecord','sourceRows','attachments')) {
                $null = $node.Remove($key)
                continue
            }
            $child = $node[$key]
            if ($null -eq $child) { continue }
            if ($child -isnot [System.Text.Json.Nodes.JsonValue]) {
                $stack.Push($child)
                continue
            }
            if ($child.GetValueKind() -ne $stringKind) { continue }

            $original = $child.ToString()
            $redacted = Invoke-RedactionRules -Text $original -TenantDisplayName $TenantDisplayName -TenantDomains $TenantDomains -Salt $Salt
            if ($redacted -cne $original) {
                $node[$key] = [System.Text.Json.Nodes.JsonValue]::Create([string]$redacted)
            }
        }
    }

    if ($ForFile) {
        $options = [System.Text.Json.JsonSerializerOptions]::new()
        $options.WriteIndented = $true
        $options.Encoder = [System.Text.Encodings.Web.JavaScriptEncoder]::UnsafeRelaxedJsonEscaping
        return $root.ToJsonString($options)
    }
    return $root.ToJsonString()
}

function ConvertTo-RedactedReportHtml {
    <#
    .SYNOPSIS
        Redacts the embedded data of an M365-Assess HTML report.
    .DESCRIPTION
        The report is a single file: a JSON data island
        ('window.REPORT_DATA = {...};') followed by the inlined React bundle
        and CSS. Rebuild candidate reports from an allowlist of data fields
        without raw tables, attachments, decisions, overrides or source markup. Running the text rules over the whole file would corrupt
        the bundle (the IPv6 pattern matches CSS such as 'a::before').

        Returns $null when the data island cannot be located or parsed. The
        caller must then leave the report out; an unredacted report is never
        returned.
    .PARAMETER Html
        Full text of the HTML report.
    .PARAMETER TenantDisplayName
        Optional tenant display name(s) to replace with <tenant>.
    .PARAMETER TenantDomains
        Optional tenant domains to replace with <domain-{hash}> tokens.
    .PARAMETER Salt
        Optional per-package salt from New-RedactionSalt.
    .OUTPUTS
        Redacted HTML string, or $null when redaction was not possible.
    .EXAMPLE
        ConvertTo-RedactedReportHtml -Html $html -Salt $salt
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Html,

        [Parameter()]
        [string[]]$TenantDisplayName,

        [Parameter()]
        [string[]]$TenantDomains,

        [Parameter()]
        [byte[]]$Salt
    )

    # '<' is always escaped inside the island, so the first ';</script>' after
    # the assignment is the real end of the data.
    $pattern = '(?s)(<script[^>]*>\s*window\.REPORT_DATA\s*=\s*)(.*?)(;\s*</script>)'
    $islands = [regex]::Matches($Html, $pattern)
    if ($islands.Count -ne 1) { return $null }

    $island = $islands[0].Groups[2]
    try {
        $data = [System.Text.Json.Nodes.JsonNode]::Parse($island.Value)
        if ($data -isnot [System.Text.Json.Nodes.JsonObject]) { return $null }
        $candidate = $data.ContainsKey('reportExtras') -or $Html -match '<html[^>]*\bdata-report-candidate\b'
        if ($candidate) {
            # Report data 1.1 adds the collection cutoff inside the same private metadata block,
            # 1.2 adds valueOpportunity, which holds no account or policy names, 1.3 adds
            # secureScoreItems, which are Microsoft's titles, points and device counts, and
            # 1.4 adds setupStep and Microsoft's answer (microsoft) to a finding.
            if ($data['schemaVersion'].GetValue[string]() -notin '1.0','1.1','1.2','1.3','1.4' -or
                $data['reportExtras']['schemaVersion'].GetValue[string]() -ne '1.0') {
                return $null
            }
            # Never run text redaction over base64 or local planning state.
            # Recreate the page from recognized properties with a fresh shell.
            $allowed = @('schemaVersion','assessedAt','summary','collection','users','score','mfaStats','findings',
                'indicators','domainStats','frameworks','licenses','mailboxSummary','mailflowStats','sharepointConfig',
                'adHybrid','deviceStats','trendOptIn','trendData','cmmcHandoff','cmmcCoverage','permissions','headlineFrameworks','applicableFrameworks','valueOpportunity','secureScoreItems')
            foreach ($name in @(foreach ($entry in $data) { $entry.Key })) {
                if ($name -cnotin $allowed) { $null = $data.Remove($name) }
            }
            foreach ($name in 'tenant','dns','ca','admin-roles') {
                $data[$name] = [System.Text.Json.Nodes.JsonArray]::new()
            }
            $data['whiteLabel'] = [System.Text.Json.Nodes.JsonValue]::Create($true)
            $safe = ConvertTo-RedactedJson -Json $data.ToJsonString() -TenantDisplayName $TenantDisplayName -TenantDomains $TenantDomains -Salt $Salt
            . (Join-Path $PSScriptRoot 'Get-ReportTemplate.ps1')
            return Get-ReportTemplate -Candidate -WhiteLabel -ReportTitle 'Redacted assessment' -ReportDataJson "window.REPORT_DATA = $safe;"
        }
        if ($Html -match '(?is)<script[^>]*>\s*window\.REPORT_OVERRIDES\s*=\s*(?!\s*null\s*;\s*</script>)') {
            return $null
        }
        $redactedJson = ConvertTo-RedactedJson -Json $island.Value -TenantDisplayName $TenantDisplayName -TenantDomains $TenantDomains -Salt $Salt
    }
    catch {
        Write-Verbose "Report data island could not be parsed for redaction: $_"
        return $null
    }

    $result = $Html.Substring(0, $island.Index) + $redactedJson + $Html.Substring($island.Index + $island.Length)

    # The page title is the only other place tenant text is written.
    $titleMatch = [regex]::Match($result, '(?s)(?<=<title>)(.*?)(?=</title>)')
    if ($titleMatch.Success -and $titleMatch.Length -gt 0) {
        $safeTitle = Invoke-RedactionRules -Text $titleMatch.Value -TenantDisplayName $TenantDisplayName -TenantDomains $TenantDomains -Salt $Salt
        $result = $result.Substring(0, $titleMatch.Index) + $safeTitle + $result.Substring($titleMatch.Index + $titleMatch.Length)
    }
    return $result
}

function ConvertTo-RedactedOscalJson {
    <#
    .SYNOPSIS
        Redacts an OSCAL assessment-results document and keeps it schema-valid.
    .DESCRIPTION
        Runs ConvertTo-RedactedJson over the document, then puts the OSCAL
        identifiers back into UUID shape. The exporter derives its UUIDs from
        the tenant id, so each redaction token in a 'uuid' or '*-uuid' field
        (and in a '#uuid' href) is swapped for a random UUID. One map is
        shared across the documents of a package, so a token always maps to
        the same UUID and every cross-reference still resolves. The tenant
        name the exporter wrote into the titles is replaced with <tenant>
        wherever it appears.
    .PARAMETER Json
        An OSCAL assessment-results document from Export-M365AssessmentOscal.
    .PARAMETER TenantDisplayName
        Optional tenant display name(s) to replace with <tenant>.
    .PARAMETER TenantDomains
        Optional tenant domains to replace with <domain-{hash}> tokens.
    .PARAMETER Salt
        Optional per-package salt from New-RedactionSalt.
    .PARAMETER UuidMap
        Redaction token to replacement UUID. Pass the same hashtable for
        every document in a package.
    .OUTPUTS
        Indented, redacted JSON string.
    .EXAMPLE
        $map = @{}
        ConvertTo-RedactedOscalJson -Json $json -Salt $salt -UuidMap $map
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Json,

        [Parameter()]
        [string[]]$TenantDisplayName,

        [Parameter()]
        [string[]]$TenantDomains,

        [Parameter()]
        [byte[]]$Salt,

        [Parameter()]
        [hashtable]$UuidMap = @{}
    )

    # Tenant labels the exporter embedded. Read them before redaction so a
    # name that matches no pattern (a domain, a display name) is still removed.
    $source = [System.Text.Json.Nodes.JsonNode]::Parse($Json)
    $labels = [System.Collections.Generic.List[string]]::new()
    $ar = $source['assessment-results']
    if ($null -ne $ar) {
        $title = [string]$ar['metadata']['title']
        if ($title -match '^M365-Assess assessment results: (.+)$') { $labels.Add($Matches[1]) }
        foreach ($result in @($ar['results'])) {
            if ($null -eq $result -or $null -eq $result['local-definitions']) { continue }
            foreach ($component in @($result['local-definitions']['components'])) {
                if ($null -eq $component) { continue }
                if ([string]$component['title'] -match '^Microsoft 365 tenant (.+)$') { $labels.Add($Matches[1]) }
                foreach ($prop in @($component['props'])) {
                    if ($null -ne $prop -and [string]$prop['name'] -eq 'tenant-id') { $labels.Add([string]$prop['value']) }
                }
            }
        }
    }
    $guidShape = '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
    $labels = @($labels | Where-Object { $_.Length -ge 3 -and $_ -notmatch $guidShape } |
        Sort-Object -Property Length -Descending -Unique)

    $redacted = ConvertTo-RedactedJson -Json $Json -TenantDisplayName $TenantDisplayName -TenantDomains $TenantDomains -Salt $Salt
    $root = [System.Text.Json.Nodes.JsonNode]::Parse($redacted)
    $stringKind = [System.Text.Json.JsonValueKind]::String
    $tokenShape = '^<guid-[0-9a-f]+>$'

    $stack = [System.Collections.Generic.Stack[object]]::new()
    $stack.Push($root)
    while ($stack.Count -gt 0) {
        $node = $stack.Pop()
        $isObject = $node -is [System.Text.Json.Nodes.JsonObject]
        $keys = if ($isObject) {
            @(foreach ($pair in $node) { $pair.Key })
        }
        elseif ($node -is [System.Text.Json.Nodes.JsonArray]) {
            @(0..($node.Count - 1) | Where-Object { $node.Count -gt 0 })
        }
        else {
            @()
        }
        foreach ($key in $keys) {
            $child = $node[$key]
            if ($null -eq $child) { continue }
            if ($child -isnot [System.Text.Json.Nodes.JsonValue]) {
                $stack.Push($child)
                continue
            }
            if ($child.GetValueKind() -ne $stringKind) { continue }

            $value = $child.ToString()
            $new = $value
            $isUuidKey = $isObject -and ($key -eq 'uuid' -or $key -like '*-uuid')
            if ($isUuidKey -and $value -match $tokenShape) {
                if (-not $UuidMap.ContainsKey($value)) { $UuidMap[$value] = [guid]::NewGuid().ToString() }
                $new = $UuidMap[$value]
            }
            elseif ($isObject -and $key -eq 'href' -and $value -match '^#(<guid-[0-9a-f]+>)$') {
                $token = $Matches[1]
                if (-not $UuidMap.ContainsKey($token)) { $UuidMap[$token] = [guid]::NewGuid().ToString() }
                $new = '#' + $UuidMap[$token]
            }
            else {
                foreach ($label in $labels) {
                    $new = [regex]::Replace($new, [regex]::Escape($label), '<tenant>', 'IgnoreCase')
                }
            }
            if ($new -cne $value) {
                $node[$key] = [System.Text.Json.Nodes.JsonValue]::Create([string]$new)
            }
        }
    }

    $options = [System.Text.Json.JsonSerializerOptions]::new()
    $options.WriteIndented = $true
    $options.Encoder = [System.Text.Encodings.Web.JavaScriptEncoder]::UnsafeRelaxedJsonEscaping
    return $root.ToJsonString($options)
}
