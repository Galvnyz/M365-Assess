function Get-SharePointSiteReview {
    <#
    .SYNOPSIS
        Read selected site metadata from an existing SharePoint Online Management Shell session.
    .DESCRIPTION
        Use per-identity reads only on Graph-verified sites. No sign-in, module installation,
        site admin grants or writes. A missing cmdlet or incomplete list remains a gap.
    .EXAMPLE
        Get-SharePointSiteReview -TenantId $tenant -AccessContext $access -ResolveAccess
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][guid]$TenantId,
        [Parameter(Mandatory)][hashtable]$AccessContext,
        [switch]$ResolveAccess, [int]$MaxRequests = 1000, [int]$MaxSeconds = 120
    )
    . (Join-Path $PSScriptRoot 'SharePointReviewGraph.ps1')
    function Assert-SiteReadBudget {
        if ($AccessContext.Clock.Elapsed.TotalSeconds -ge $MaxSeconds) { $AccessContext.Budget.Stop = 'TimeLimit' }
        if ($AccessContext.Budget.Requests -ge $MaxRequests) { $AccessContext.Budget.Stop = 'RequestLimit' }
        if ($AccessContext.Budget.Stop) { throw 'Budget' }
        $AccessContext.Budget.Requests++
    }
    function Write-SiteGap([string]$Message) {
        [pscustomobject]@{
            Kind = 'Coverage'; TenantId = $TenantId.ToString(); SiteId = $id; ObservedAtUtc = $stamp
            Source = 'SharePointOnline'; ReportType = 'Site properties'
            Status = if ($AccessContext.Budget.Stop) { 'Capped' } else { 'Partial' }
            Reason = $Message
            NextStep = 'Use an authorized SharePoint Online Management Shell session or supply dated site and access CSVs.'
        }
    }
    $stamp = [datetime]::UtcNow.ToString('o')
    $id = ''
    if (!(Get-Command Get-SPOSite -ErrorAction SilentlyContinue)) {
        Write-SiteGap 'The SharePoint Online Management Shell is unavailable in this session.'
        return
    }
    foreach ($id in @($AccessContext.Sites.Keys | Sort-Object)) {
        $site = $AccessContext.Sites[$id]
        $hostName, $collection, $web = $id.Split(',')
        $url = $site.webUrl -as [uri]
        if ($site.id -ne $id -or $site.isPersonalSite -ne $false -or !$url.IsAbsoluteUri -or $url.Scheme -ne 'https' -or
            !$url.IsDefaultPort -or $url.UserInfo -or $url.Query -or $url.Fragment -or $url.Host -ne $hostName -or
            $hostName -notmatch '^[a-z0-9-]+\.sharepoint(?:-mil)?\.(com|us|cn|de)$' -or
            ($site.sharepointIds.tenantId -and $site.sharepointIds.tenantId -ne $TenantId.ToString()) -or
            ($site.sharepointIds.siteId -and $site.sharepointIds.siteId -ne $collection) -or
            ($site.sharepointIds.webId -and $site.sharepointIds.webId -ne $web)) {
            Write-SiteGap 'The requested site address could not be verified.'
            continue
        }
        $address = $url.AbsoluteUri.TrimEnd('/')
        try {
            Assert-SiteReadBudget
            $detail = Get-SPOSite -Identity $address -ErrorAction Stop -WarningAction SilentlyContinue
            if (!$detail.Url -or $detail.Url.TrimEnd('/') -ne $address -or
                ($detail.SiteId -and $detail.SiteId -ne $collection)) { throw 'Wrong site' }
            $policy = [ordered]@{
                Kind = 'Policy'; SiteId = $id; TenantId = $TenantId.ToString(); Status = 'Observed'
                Source = 'SharePointOnline'; ReportType = 'Site policy'; ObservedAtUtc = $stamp
            }
            $fields = @{
                SharingCapability = 'SharingCapability'; DefaultLinkType = 'DefaultSharingLinkType'
                RestrictedContentDiscovery = 'RestrictContentOrgWideSearch'; RestrictedAccessControl = 'RestrictedAccessControl'
                DefaultLinkPermission = 'DefaultLinkPermission'; DomainRestriction = 'SharingDomainRestrictionMode'
                LinkExpiryDays = 'AnonymousLinkExpirationInDays'; GuestExpiryDays = 'ExternalUserExpirationInDays'
                OverrideLinkExpiry = 'OverrideTenantAnonymousLinkExpirationPolicy'
                OverrideGuestExpiry = 'OverrideTenantExternalUserExpirationPolicy'
                SiteSensitivity = 'SensitivityLabel'; LockState = 'LockState'; ArchiveStatus = 'ArchiveStatus'
            }
            foreach ($field in $fields.Keys) {
                $value = [string]$detail.($fields[$field])
                if ($value -match '^[a-z0-9][a-z0-9-]{0,79}$') { $policy[$field] = $value }
            }
            if ($detail.DisableSharingForNonOwners -is [bool]) { $policy.MembersCanShare = !$detail.DisableSharingForNonOwners }
            $group = $detail.GroupId -as [guid]
            if ($detail.IsTeamsChannelConnected -eq $true -or $detail.Template -like 'TEAMCHANNEL*') {
                $policy.SiteKind = switch ($detail.TeamsChannelType) {
                    'Private' { 'PrivateChannel' }
                    'Shared' { 'SharedChannel' }
                    default { 'Channel' }
                }
            } elseif ($group -and $group -ne [guid]::Empty) {
                $policy.SiteKind = 'Group'
                $policy.GroupId = $group.ToString()
            } elseif ($detail.Template -like 'SITEPAGEPUBLISHING*') { $policy.SiteKind = 'Communication' }
            [pscustomobject]$policy
        } catch {
            Write-SiteGap 'The per-site metadata read failed or returned another site.'
            continue
        }
        if (!$ResolveAccess) { continue }
        if ($detail.Owner) { $AccessContext.Primary[$collection] = [string]$detail.Owner -replace '^i:0#\.f\|membership\|','' }
        try {
            Assert-SiteReadBudget
            $principals = @(Get-SPOUser -Site $address -Limit 201 -ErrorAction Stop -WarningAction SilentlyContinue)
            $complete = $principals.Count -lt 201 -and $principals.Count -gt 0
            $admins = @(foreach ($principal in $principals) {
                if ($principal.IsSiteAdmin -isnot [bool]) { $complete = $false; continue }
                if ($principal.IsSiteAdmin) { [string]$principal.LoginName -replace '^i:0#\.f\|membership\|','' }
            })
            $AccessContext.Admins[$collection] = @{ Users = $admins; Complete = $complete -and $admins.Count -gt 0 }
        } catch { Write-SiteGap 'Site administrator membership could not be read.' }

        # Site group numeric IDs are site-local. Never match a group on its title alone.
        $requested = @($AccessContext.Subjects.Values | Where-Object { $_.SiteId -eq $id -and $_.Type -eq 'SharePointGroup' })
        if (!$requested) { continue }
        try {
            Assert-SiteReadBudget
            $groups = @(Get-SPOSiteGroup -Site $address -Limit 200 -ErrorAction Stop -WarningAction SilentlyContinue)
            foreach ($subject in $requested) {
                $localId = if ($subject.LocalId) { $subject.LocalId } else { $subject.Id }
                $match = @($groups | Where-Object { $_.Id -and [string]$_.Id -eq $localId })
                if ($match.Count -ne 1 -or !$match[0].Title) {
                    Write-SiteGap 'A SharePoint group ID could not be matched. Supply its roster separately.'
                    continue
                }
                Assert-SiteReadBudget
                $members = @(Get-SPOUser -Site $address -Group $match[0].Title -Limit 201 -ErrorAction Stop -WarningAction SilentlyContinue)
                $subject.Members = @($members | ForEach-Object { [string]$_.LoginName })
                $subject.Label = Get-ReviewLabel $match[0].Title
            }
        } catch { Write-SiteGap 'One or more SharePoint group rosters were unavailable.' }
    }
}
