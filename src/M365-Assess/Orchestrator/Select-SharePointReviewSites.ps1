# Rank the inspection queue only. Context and sharing events cannot establish
# current access. Keep the reason independent of private source text and counts.
function Get-SharePointReviewPriority {
    param([hashtable]$Eligible, [guid]$TenantId, [object[]]$Evidence)

    $signals = [ordered]@{
        Anyone       = @{ Priority = 'High';     Reason = 'An Anyone link was reported.' }
        BroadEdit    = @{ Priority = 'High';     Reason = 'An Everyone or EEEU edit permission was reported.' }
        Broad        = @{ Priority = 'High';     Reason = 'An Everyone or EEEU permission was reported.' }
        Organization = @{ Priority = 'Elevated'; Reason = 'An organization link was reported.' }
        External     = @{ Priority = 'Elevated'; Reason = 'Guest or external participant access was reported.' }
        AnonymousUse = @{ Priority = 'Elevated'; Reason = 'The report recorded Anyone link activity.' }
        BroadUse     = @{ Priority = 'Elevated'; Reason = 'The report recorded organization link or EEEU activity.' }
        GuestUse     = @{ Priority = 'Elevated'; Reason = 'The report recorded guest link activity.' }
        PriorAnyone  = @{ Priority = 'Elevated'; Reason = 'The last automatic assessment recorded an Anyone link.' }
        PriorBroad   = @{ Priority = 'Elevated'; Reason = 'The last automatic assessment recorded broad access or an organization link.' }
        AnyonePolicy = @{ Priority = 'Context';  Reason = 'Site settings allow Anyone links.' }
        ExternalRule = @{ Priority = 'Context';  Reason = 'Site settings allow external sharing.' }
        Public       = @{ Priority = 'Context';  Reason = 'Site privacy was reported as public.' }
        None         = @{ Priority = 'Unranked'; Reason = 'No current sharing signal was available.' }
    }
    $order = 0
    foreach ($signal in $signals.Values) { $signal.Order = $order++ }
    $now = [datetimeoffset]::UtcNow
    $oldest = $now.AddDays(-30)
    $positive = '^(?=[0-9]{1,15}\z)0*[1-9][0-9]*\z'

    function Get-ReviewDate([string]$Value) {
        $stamp = [datetimeoffset]::MinValue
        if ($Value -match '^\d{4}-\d\d-\d\d(?:[T ]\d\d:\d\d(?::\d\d(?:\.\d+)?)?(?:Z|[+-]\d\d:\d\d))?\z' -and
            [datetimeoffset]::TryParse($Value, [cultureinfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$stamp)) { $stamp }
    }

    function Get-ReviewPolicySignal($Capability, $Privacy) {
        if ($Capability -in 'ExternalUserAndGuestSharing','Anyone') { return $signals.AnyonePolicy }
        if ($Capability -in 'ExternalUserSharingOnly','ExistingExternalUserSharingOnly','Enabled','On','True') { return $signals.ExternalRule }
        if ($Privacy -eq 'Public') { return $signals.Public }
        return $signals.None
    }

    function Get-ReviewSignal($Row) {
        if ($Row.Capped -in 'True','1','Yes' -or $Row.Status -eq 'Capped') { return $signals.None }
        if ($Row.ExpiresUtc -and (Get-ReviewDate $Row.ExpiresUtc) -le $now) { return $signals.None }
        switch ($Row.Kind) {
            'Snapshot' {
                if ($Row.AnyoneLinks -match $positive) { return $signals.Anyone }
                if ($Row.EeeuPermissions -match $positive -or $Row.EveryonePermissions -match $positive) { return $signals.Broad }
                if ($Row.OrganizationLinks -match $positive) { return $signals.Organization }
                if ($Row.GuestPermissions -match $positive -or $Row.ExternalPermissions -match $positive) { return $signals.External }
                if ($Row.SitePrivacy -eq 'Public') { return $signals.Public }
            }
            'Grant' {
                if ($Row.LinkScope -in 'anonymous','Anyone') { return $signals.Anyone }
                if ($Row.PrincipalType -in 'EEEU','Everyone','Everyone except external users') {
                    if ($Row.Role -in 'Edit','Write','Contribute','Contributor','Owner','FullControl','Full Control') { return $signals.BroadEdit }
                    if ($Row.Role -in 'Read','View','Viewer','View Only','Read Only','Restricted Read') { return $signals.Broad }
                }
                if ($Row.LinkScope -eq 'organization') { return $signals.Organization }
                if ($Row.PrincipalType -in 'Guest','ExternalParticipant','External Participant') { return $signals.External }
            }
            'Activity' {
                if ($Row.ActivityCount -match $positive) {
                    if ($Row.LinkScope -in 'anonymous','Anyone') { return $signals.AnonymousUse }
                    if ($Row.LinkScope -eq 'organization' -or $Row.PrincipalType -eq 'EEEU') { return $signals.BroadUse }
                }
            }
            'Previous' {
                if ($Row.LinkScope -eq 'anonymous') { return $signals.PriorAnyone }
                if ($Row.LinkScope -eq 'organization' -or $Row.Broad) { return $signals.PriorBroad }
            }
            'Policy' { return Get-ReviewPolicySignal $Row.SharingCapability $Row.SitePrivacy }
        }
        return $signals.None
    }

    $priorities = @{}
    foreach ($key in $Eligible.Keys) {
        $site = $Eligible[$key]
        $priorities[$key] = $signals.None
        if (!$site.ReportRefreshDate) { continue }
        $refresh = Get-ReviewDate $site.ReportRefreshDate
        if ($refresh -lt $oldest -or $refresh -gt $now) { continue }
        $priorities[$key] = Get-ReviewPolicySignal $site.ExternalSharing $site.SitePrivacy
        if ($site.ActivitySource -ne 'SharePointSiteUsageDetail') { continue }
        if ($site.AnonymousLinkCount -match $positive) { $priorities[$key] = $signals.AnonymousUse }
        elseif ($site.CompanyLinkCount -match $positive) { $priorities[$key] = $signals.BroadUse }
        elseif ($site.GuestLinkCount -match $positive) { $priorities[$key] = $signals.GuestUse }
    }

    # Resolve each comparable observation once. A newer zero can supersede a
    # positive snapshot. Distinct grants and activity windows must not cancel
    # each other out or inflate priority through duplicate rows.
    $latest = @{}
    foreach ($row in $Evidence) {
        if ($row.Kind -notin 'Snapshot','Grant','Policy','Activity','Previous' -or $row.Status -notin 'Imported','Observed','Capped' -or
            $row.TenantId -ne $TenantId.ToString() -or ($row.Workload -and $row.Workload -ne 'SharePoint')) { continue }
        $id = [string]$row.SiteId
        $key = if ($id.Contains(',')) { $id.Split(',')[1] } else { $id }
        if (!$Eligible.ContainsKey($key) -or ($id -ne $key -and $id -ne $Eligible[$key].SiteId) -or
            ($row.SiteCollectionId -and $row.SiteCollectionId -ne $key)) { continue }
        $generated = if ($row.GeneratedUtc) { Get-ReviewDate $row.GeneratedUtc }
        $stamp = if ($row.ObservedAtUtc) { Get-ReviewDate $row.ObservedAtUtc } else { $generated }
        if ($stamp -lt $oldest -or $stamp -gt $now -or
            ($row.GeneratedUtc -and (!$generated -or $generated -gt $now -or $stamp -gt $generated))) { continue }
        $signal = Get-ReviewSignal $row
        $comparable = $row.ScopeId -and ($row.GrantId -or $row.PrincipalId -or $row.PrincipalType -in 'EEEU','Everyone','Everyone except external users') -and
            ($row.Inheritance -ne 'Indirect' -or $row.ParentId)
        if ($row.Kind -in 'Activity','Previous' -or ($row.Kind -eq 'Grant' -and !$comparable)) {
            if ($signal.Order -lt $priorities[$key].Order) { $priorities[$key] = $signal }
            continue
        }
        $group = "$key|$($row.Kind)"
        $facts = $null
        if ($row.Kind -eq 'Snapshot') {
            $facts = @($row.AnyoneLinks,$row.EeeuPermissions,$row.EveryonePermissions,$row.OrganizationLinks,
                $row.GuestPermissions,$row.ExternalPermissions,$row.SitePrivacy) -join [char]0
        } elseif ($row.Kind -eq 'Policy') {
            $facts = @($row.SharingCapability,$row.SitePrivacy) -join [char]0
        } else {
            $group += @($row.ReportType,$row.Filters,$row.WebId,$row.LibraryId,$row.ScopeId,$row.GrantId,
                $row.PrincipalId,$row.PrincipalType,$row.ParentId,$row.Inheritance) -join [char]0
        }
        $prior = $latest[$group]
        if (!$prior -or $stamp -gt $prior.Stamp) {
            $latest[$group] = @{ Key = $key; Stamp = $stamp; Signal = $signal; Facts = $facts }
        } elseif ($stamp -eq $prior.Stamp) {
            if ($row.Kind -eq 'Grant') {
                # Several roles can describe the same grant at one instant.
                if ($signal.Order -lt $prior.Signal.Order) { $prior.Signal = $signal }
            } elseif ($facts -ne $prior.Facts -or $signal.Order -ne $prior.Signal.Order) {
                $prior.Signal = $signals.None
            }
        }
    }
    foreach ($item in $latest.Values) {
        if ($item.Signal.Order -lt $priorities[$item.Key].Order) { $priorities[$item.Key] = $item.Signal }
    }
    return $priorities
}

function Select-SharePointReviewSites {
    <#
    .SYNOPSIS
        Selects verified sites from this run's SharePoint inventory.
    .DESCRIPTION
        Orders automatic inspections by the strongest recent sharing signal, then
        collection GUID. Keeps stable numbers in the interactive picker. Returns
        original inventory rows annotated with ReviewPriority and ReviewReason.
        Cancelling the picker or finding no eligible sites returns no rows.
    .EXAMPLE
        Select-SharePointReviewSites -Sites $inventory -TenantId $tenant -InspectSites 5
    .EXAMPLE
        Select-SharePointReviewSites -Sites $inventory -TenantId $tenant -InspectAll -Evidence $imported
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Sites,
        [Parameter(Mandatory)][guid]$TenantId,
        [ValidateRange(0, [int]::MaxValue)][int]$InspectSites,
        [switch]$InspectAll,
        [switch]$SelectSites,
        [object[]]$Evidence = @()
    )

    if (($SelectSites -and ($InspectSites -or $InspectAll)) -or ($InspectSites -and $InspectAll)) {
        throw 'Choose a site count, all sites or interactive selection.'
    }
    if ((!$SelectSites -and !$InspectSites -and !$InspectAll) -or $TenantId -eq [guid]::Empty) { return }

    $guid = '[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}'
    $guidPattern = '^' + $guid + '\z'
    $eligible = @{}
    $seen = @{}
    $byAddress = @{}
    foreach ($site in $Sites) {
        $key = [string]$site.SiteCollectionId
        if ($site.TenantId -ne $TenantId.ToString() -or $key -notmatch $guidPattern -or $key -eq [guid]::Empty) { continue }

        # A repeated collection ID is ambiguous even if only one row looks usable.
        if ($seen.ContainsKey($key)) {
            $eligible.Remove($key)
            continue
        }
        $seen[$key] = $true
        if ($site.IdentityStatus -ne 'Verified' -or [string]$site.IsDeleted -notin '','False','No','0' -or
            [string]$site.IsPersonalSite -notin '','False','No','0' -or $site.SiteType -match '^(SPSPERS|OneDrive|Personal)' -or
            [string]$site.ArchiveStatus -notin '','Active' -or [string]$site.LockState -notin '','Unlock') { continue }

        # Usage reports supply just the collection GUID. The application inventory
        # also carries a Graph web ID, which can be used even if the URL is hidden.
        $parts = [string]$site.SiteId -split ','
        $composite = $parts.Count -eq 3
        if ($composite) {
            if ($parts[1] -ne $key -or $parts[2] -notmatch $guidPattern -or $parts[2] -eq [guid]::Empty -or
                ($site.WebId -and $parts[2] -ne $site.WebId)) { continue }
        } elseif ($site.SiteId -ne $key) { continue }

        $hidden = !$site.SiteUrl -or $site.SiteUrl -match '^[0-9a-f]{16,}\z'
        try {
            if ($hidden) {
                if (!$composite -or ($site.InventorySource -notin 'Sites','SitesAndUsage' -and
                    [string]$site.IsPersonalSite -notin 'False','No','0')) { continue }
                $address = ConvertTo-ReviewSiteAddress -Value ('https://' + $parts[0])
                if ($address -ne $parts[0]) { continue }
            } else {
                $address = ConvertTo-ReviewSiteAddress -Value $site.SiteUrl
                if ($composite -and $address.Split(':')[0] -ne $parts[0]) { continue }
                if ($byAddress.ContainsKey($address)) {
                    $eligible.Remove($byAddress[$address])
                    continue
                }
                $byAddress[$address] = $key
            }
        } catch { continue }
        $eligible[$key] = $site
    }

    if (!$eligible.Count) { return }
    $priorities = Get-SharePointReviewPriority -Eligible $eligible -TenantId $TenantId -Evidence $Evidence
    function Get-SelectedSite([string]$Key) {
        $row = $eligible[$Key]
        $row.PSObject.Properties.Add([PSNoteProperty]::new('ReviewPriority', $priorities[$Key].Priority))
        $row.PSObject.Properties.Add([PSNoteProperty]::new('ReviewReason', $priorities[$Key].Reason))
        return $row
    }
    if ($InspectSites -or $InspectAll) {
        $keys = @($eligible.Keys | Sort-Object { $priorities[$_].Order }, { $_ })
        $count = if ($InspectAll) { $keys.Count } else { [math]::Min($InspectSites, $keys.Count) }
        for ($i = 0; $i -lt $count; $i++) { Get-SelectedSite $keys[$i] }
        return
    }

    $keys = @($eligible.Keys | Sort-Object)
    $allKeys = $keys
    $pageSize = 25
    $start = 0
    while ($true) {
        $end = [math]::Min($start + $pageSize, $keys.Count)
        Write-Host ("SharePoint sites {0}-{1} of {2}" -f ($start + 1), $end, $keys.Count)
        for ($i = $start; $i -lt $end; $i++) {
            $row = $eligible[$keys[$i]]
            $label = if ($row.SiteUrl -like 'https://*') { $row.SiteUrl } else { $row.SiteId }
            if ($row.SiteName) { $label = "$($row.SiteName)  $label" }
            # Keep inventory text on one line and remove terminal control sequences.
            Write-Host ('  {0}. {1}' -f ($i + 1), ($label -replace '[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]', ' '))
        }
        if ($keys.Count -gt $pageSize) { Write-Host 'N for next page, P for previous page. Site numbers apply across pages.' }
        Write-Host 'Type /text to filter by site name or address, or / to show all sites.'
        $answer = ([string](Read-Host 'Enter up to 25 site numbers separated by commas, or press Enter to cancel')).Trim()
        if (!$answer) { return }
        if ($answer.StartsWith('/')) {
            $term = $answer.Substring(1).Trim()
            $filtered = @(foreach ($key in $allKeys) {
                $row = $eligible[$key]
                if (!$term -or ([string]$row.SiteName).Contains($term, [StringComparison]::OrdinalIgnoreCase) -or
                    ([string]$row.SiteUrl).Contains($term, [StringComparison]::OrdinalIgnoreCase)) { $key }
            })
            if (!$filtered.Count) {
                Write-Host 'No matching sites. The list is unchanged.'
                continue
            }
            $keys = $filtered
            $start = 0
            continue
        }
        if ($answer -eq 'N' -and $end -lt $keys.Count) { $start = $end; continue }
        if ($answer -eq 'P' -and $start) { $start -= $pageSize; continue }

        $choices = $answer -split '\s*,\s*'
        $selected = [Collections.Generic.HashSet[int]]::new()
        foreach ($choice in $choices) {
            if ($choice -notmatch '^[1-9][0-9]{0,8}\z' -or [int]$choice -gt $keys.Count -or
                !$selected.Add([int]$choice)) { break }
        }
        # Validate the entire selection before emitting any site.
        if ($choices.Count -le 25 -and $selected.Count -eq $choices.Count) {
            foreach ($choice in $choices) { Get-SelectedSite $keys[[int]$choice - 1] }
            return
        }
        Write-Host 'Enter 1 to 25 distinct numbers from the list.'
    }
}
