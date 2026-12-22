# These functions share a single serial request budget and stopwatch between
# permission, membership and ownership reads. Never log continuation URLs.
function Get-ReviewGraphHost([string]$Environment) {
    switch ($Environment) {
        'Global'   { 'graph.microsoft.com' }
        'USGov'    { 'graph.microsoft.us' }
        'USGovDoD' { 'dod-graph.microsoft.us' }
        'China'    { 'microsoftgraph.chinacloudapi.cn' }
        default    { throw 'Unknown Graph cloud for this review.' }
    }
}

# Convert only an HTTPS site address to a Graph site lookup. Validate the raw
# segments before URI processing can collapse traversal or encoded separators.
function ConvertTo-ReviewSiteAddress([string]$Value) {
    $invalid = 'Enter a SharePoint HTTPS site URL without a page, sharing link, query or fragment.'
    if ($Value.Length -gt 2048 -or
        $Value -notmatch '^https://(?<server>[a-z0-9][a-z0-9-]{0,62}\.sharepoint(?:-mil)?\.(?:com|us|cn|de))(?::443)?(?<path>/[^\\?#\x00-\x1f]*)?\z') {
        throw $invalid
    }
    $server = $Matches.server.ToLowerInvariant()
    $path = [string]$Matches.path
    if ($server -match '-(my|admin)\.' -or $path.Contains('//')) { throw $invalid }
    if (!$path -or $path -eq '/') { return $server }
    $segments = foreach ($raw in $path.Trim('/').Split('/')) {
        $part = [uri]::UnescapeDataString($raw)
        if ($part -ne $part.Trim() -or $part -in '.','..','personal','_layouts','_api','SitePages','Forms' -or
            $part -match '[\\/:?#%\x00-\x1f\x7f]|\.(?:aspx?|html?)$') { throw $invalid }
        [uri]::EscapeDataString($part)
    }
    return $server + ':/' + ($segments -join '/')
}

# A site GET can omit isPersonalSite even when explicitly selected. In that
# case require independent tenant, collection, web and HTTPS address evidence.
# Never coerce a present null or string flag to a Boolean.
function Assert-ReviewSiteIdentity {
    param($Site, [string]$Id, [string]$TenantId, [string]$ExpectedAddress, [string]$ExpectedCollection)

    if ($Site.id -isnot [string] -or $Site.id -ne $Id) { throw 'SiteIdMismatch' }
    $server, $collection, $web = $Id.Split(',')
    if (!($collection -as [guid]) -or !($web -as [guid]) -or $collection -eq [guid]::Empty -or $web -eq [guid]::Empty -or
        ($ExpectedCollection -and $ExpectedCollection -ne $collection)) { throw 'SiteIdMismatch' }

    $hasFlag = if ($Site -is [Collections.IDictionary]) { $Site.psbase.Keys -contains 'isPersonalSite' }
        else { $null -ne $Site.PSObject.Properties['isPersonalSite'] }
    if ($hasFlag -and $Site.isPersonalSite -isnot [bool]) { throw 'SiteFlagInvalid' }
    if ($Site.isPersonalSite) { throw 'PersonalSite' }

    if ($Site.sharepointIds -is [Collections.IList]) { throw 'SiteIdMismatch' }
    $expected = @{ tenantId = $TenantId; siteId = $collection; webId = $web }
    foreach ($field in $expected.Keys) {
        $value = $Site.sharepointIds.$field
        if ($null -eq $value) {
            if (!$hasFlag) { throw 'SiteIdentityIncomplete' }
        } elseif (($value -isnot [string] -and $value -isnot [guid]) -or [string]$value -ne $expected[$field]) {
            throw 'SiteIdMismatch'
        }
    }
    if ($server -match '-(my|admin)\.') { throw 'SiteAddressMismatch' }
    if (!$hasFlag -or $ExpectedAddress -or $null -ne $Site.webUrl) {
        if ($Site.webUrl -isnot [string] -or !$Site.webUrl) { throw 'SiteIdentityIncomplete' }
        try { $address = ConvertTo-ReviewSiteAddress -Value $Site.webUrl }
        catch { throw 'SiteAddressMismatch' }
        if ($address.Split(':')[0] -ne $server -or ($ExpectedAddress -and $address -ne $ExpectedAddress)) {
            throw 'SiteAddressMismatch'
        }
    }
}

function Get-ReviewKey([string]$Value) {
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($Value)))
}

# Invoke-SafeGraphRequest discards successful pages on a later failure, and its
# sampling mode removes nextLink. Reuse its retry policy while owning page boundaries
# here, so each call counts and sensitive continuation URLs never reach diagnostics.
function Read-ReviewGraph([string]$Uri, [hashtable]$Headers = @{}) {
    $optional = if ($Headers.Count) { @{ Headers = $Headers } } else { @{} }
    for ($attempt = 1; ; $attempt++) {
        if ($budget.Stop) { throw $budget.Stop }
        if ($budget.Clock.Elapsed.TotalSeconds -ge $MaxSeconds) { $budget.Stop = 'TimeLimit' }
        if ($budget.Requests -ge $MaxRequests) { $budget.Stop = 'RequestLimit' }
        if ($budget.Stop) { throw $budget.Stop }
        try { $activeTenant = (Get-MgContext -ErrorAction Stop).TenantId } catch { $activeTenant = $null }
        if ($activeTenant -ne $TenantId) {
            $budget.Stop = 'TenantChanged'
            throw 'TenantChanged'
        }
        $budget.Requests++
        try {
            return Invoke-MgGraphRequest -Method GET -Uri $Uri @optional -ErrorAction Stop -Verbose:$false -Debug:$false -WarningAction SilentlyContinue -ProgressAction SilentlyContinue
        } catch [OperationCanceledException] {
            $budget.Stop = 'Cancelled'
            throw 'Cancelled'
        } catch {
            $delay = Get-GraphRetryDelay -ErrorRecord $_ -Attempt $attempt
            if ($null -eq $delay) {
                if ($_.Exception.Response.StatusCode -eq 403 -or $_.Exception.ResponseStatusCode -eq 403 -or $_.Exception.Message -match '\b403\b') { throw 'AccessDenied' }
                throw 'RequestFailed'
            }
            # Starting a fresh batch must never bypass service backoff.
            $throttled = $_.Exception.Response.StatusCode -eq 429 -or $_.Exception.Message -match 'TooManyRequests|throttl|\b429\b'
            if ($attempt -ge 3) {
                if ($throttled) { $budget.Stop = 'Throttled'; throw 'Throttled' }
                throw 'ServiceFailure'
            }
            if ($budget.Requests -ge $MaxRequests -or $budget.Clock.Elapsed.TotalSeconds + $delay -ge $MaxSeconds) {
                # Keep the local cap visible while preventing a later batch
                # from starting before the requested Retry-After interval.
                $budget.RetryBlocked = if ($throttled) { 'Throttled' } else { 'ServiceFailure' }
                $budget.Stop = if ($budget.Requests -ge $MaxRequests) { 'RequestLimit' } else { 'TimeLimit' }
                throw $budget.Stop
            }
            Start-Sleep -Seconds $delay
        }
    }
}

function Read-ReviewCollection([string]$Path, [string]$Fields, [int]$PageSize = 0, [hashtable]$Headers = @{}) {
    $uri = if ($Fields) { $Path + '?$select=' + $Fields } else { $Path }
    if ($PageSize) { $uri += '&$top=' + $PageSize }
    $visitedPages = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    while ($uri) {
        if (-not $visitedPages.Add((Get-ReviewKey -Value $uri))) { throw 'UnsafeContinuation' }
        $response = Read-ReviewGraph -Uri $uri -Headers $Headers
        if ($response.value -isnot [Collections.IList]) {
            if ($Path -like '/v1.0/sites/*/drives') { throw 'DriveListInvalid' }
            throw 'InvalidResponse'
        }
        foreach ($record in $response.value) { $record }
        $next = [string]$response.'@odata.nextLink'
        if (-not $next) { break }
        if ($next.StartsWith('/v1.0/')) { $next = 'https://' + $budget.GraphHost + $next }
        $nextUri = $null
        if (-not [uri]::TryCreate($next, [UriKind]::Absolute, [ref]$nextUri) -or
            $nextUri.Scheme -ne 'https' -or $nextUri.Host -ne $budget.GraphHost -or -not $nextUri.IsDefaultPort -or
            $nextUri.UserInfo -or $nextUri.Fragment -or [uri]::UnescapeDataString($nextUri.AbsolutePath) -cne $Path) {
            throw 'UnsafeContinuation'
        }
        foreach ($pair in $nextUri.Query.TrimStart('?') -split '&') {
            $key, $val = $pair -split '=', 2
            $key = [uri]::UnescapeDataString($key)
            if ($key -eq '$select' -and [uri]::UnescapeDataString($val) -ceq $Fields) { continue }
            if ($key -eq '$top' -and $PageSize -and $val -eq [string]$PageSize) { continue }
            # A delta listing continues with its own token parameter.
            if ($key -eq 'token' -and $val -and $Path.EndsWith('/root/delta')) { continue }
            if ($key -ne '$skiptoken' -or -not $val) { throw 'UnsafeContinuation' }
        }
        $uri = $Path + $nextUri.Query
    }
}

# Directory keys are stable across sites in one tenant. Numeric SharePoint
# principal IDs are scoped to a site collection. Neither is a display name.
function Get-ReviewSubjectKey([string]$Tenant, [string]$Site, [string]$Type, [string]$Id) {
    $tenantKey = ([guid]$Tenant).ToString()
    if ($Type -eq 'SharePointGroup') {
        $collection = if ($Site.Contains(',')) { $Site.Split(',')[1] } else { $Site }
        if ($Id -match '^[1-9]\d{0,9}$') {
            return Get-ReviewKey ("$tenantKey|$collection|sp|$Id".ToLowerInvariant())
        }
    }
    $parsed = [guid]::Empty
    if (![guid]::TryParseExact($Id,'D',[ref]$parsed) -or $parsed -eq [guid]::Empty) { return }
    $family = if ($Type -eq 'SharePointGroup') { 'sharepoint' } else { 'directory' }
    # The owners of a Microsoft 365 group are a separate audience from its members.
    $part = if ($Type -eq 'GroupOwners') { '|owners' }
    Get-ReviewKey "$tenantKey|$family|$parsed$part"
}

function Get-ReviewLabel([string]$Value) {
    # Only approved aliases, owner names and group labels enter the private table.
    if ($Value -and $Value.Length -le 96 -and $Value -match '^[\p{L}\p{N}][\p{L}\p{M}\p{N} .,\x27()&_-]*$') {
        $Value
    }
}
