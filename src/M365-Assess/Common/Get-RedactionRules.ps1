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
    # (user_example.com#EXT#@tenant.onmicrosoft.com) are matched whole.
    $emailPattern = '[A-Za-z0-9._%+#-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'
    $result = [regex]::Replace($result, $emailPattern, {
        param($m) Get-RedactionToken -Value $m.Value -Prefix 'user' -Salt $Salt
    })

    # Tenant domain pass -- after email (so addresses become user tokens
    # whole) and before the display-name pass. Bare domains in setting names,
    # URLs and free text match no other pattern. The initial
    # <prefix>.onmicrosoft.com domain also implies the SharePoint host names.
    $domainNames = [System.Collections.Generic.List[string]]::new()
    foreach ($d in @($TenantDomains)) {
        if ([string]::IsNullOrWhiteSpace($d)) { continue }
        $d = $d.Trim().TrimEnd('.').ToLowerInvariant()
        if ($d -notmatch '\.') { continue }
        $domainNames.Add($d)
        if ($d -match '^([a-z0-9-]+)\.onmicrosoft\.(com|us)$') {
            foreach ($suffix in '', '-admin', '-my') { $domainNames.Add("$($Matches[1])$suffix.sharepoint.com") }
        }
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

    # IPv4 (4 octets 0-255). Anchored to word boundaries to avoid matching
    # version strings like 1.2.3.4 inside paths.
    $ipv4Pattern = '\b(?:(?:25[0-5]|2[0-4]\d|1\d\d|\d{1,2})\.){3}(?:25[0-5]|2[0-4]\d|1\d\d|\d{1,2})\b'
    $result = [regex]::Replace($result, $ipv4Pattern, {
        param($m) Get-RedactionToken -Value $m.Value -Prefix 'ip' -Salt $Salt
    })

    # IPv6: full form (8 colon-separated segments) OR compact form (any
    # segments + :: + any segments). Loose -- catches common shapes without
    # enforcing full RFC 4291 validity.
    $ipv6Full    = '(?:[0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}'
    $ipv6Compact = '(?:[0-9a-fA-F]{1,4}(?::[0-9a-fA-F]{1,4})*)?::(?:[0-9a-fA-F]{1,4}(?::[0-9a-fA-F]{1,4})*)?'
    $ipv6Pattern = "(?:$ipv6Full|$ipv6Compact)"
    $result = [regex]::Replace($result, $ipv6Pattern, {
        param($m)
        # Skip false positives: pure '::', single-token, or no hex digits.
        $v = $m.Value
        if ($v -eq '::' -or $v.Length -lt 3) { return $v }
        if ($v -notmatch '[0-9a-fA-F]')      { return $v }
        Get-RedactionToken -Value $v -Prefix 'ip' -Salt $Salt
    })

    # GUIDs (8-4-4-4-12). Preserve the structural shape so consumers can still
    # spot "this is a GUID" while not seeing the value. Token is shorter than
    # a real GUID, so it's visually distinct.
    $guidPattern = '\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b'
    $result = [regex]::Replace($result, $guidPattern, {
        param($m) Get-RedactionToken -Value $m.Value -Prefix 'guid' -Salt $Salt
    })

    return $result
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
            # and 1.2 adds valueOpportunity, which holds no account or policy names.
            if ($data['schemaVersion'].GetValue[string]() -notin '1.0','1.1','1.2' -or
                $data['reportExtras']['schemaVersion'].GetValue[string]() -ne '1.0') {
                return $null
            }
            # Never run text redaction over base64 or local planning state.
            # Recreate the page from recognized properties with a fresh shell.
            $allowed = @('schemaVersion','assessedAt','summary','collection','users','score','mfaStats','findings',
                'indicators','domainStats','frameworks','licenses','mailboxSummary','mailflowStats','sharepointConfig',
                'adHybrid','deviceStats','trendOptIn','trendData','cmmcHandoff','cmmcCoverage','permissions','headlineFrameworks','valueOpportunity')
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
