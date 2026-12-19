function Select-SharePointReviewSites {
    <#
    .SYNOPSIS
        Selects a bounded set of verified sites from this run's SharePoint inventory.
    .DESCRIPTION
        Uses stable collection GUID order for both the first N sites and the numbered
        picker. Returns the original rows so URL lookups can verify the collection ID.
        Cancelling the picker or finding no eligible sites returns no rows.
    .EXAMPLE
        Select-SharePointReviewSites -Sites $inventory -TenantId $tenant -InspectSites 5
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Sites,
        [Parameter(Mandatory)][guid]$TenantId,
        [ValidateRange(0, 25)][int]$InspectSites,
        [switch]$SelectSites
    )

    if ($SelectSites -and $InspectSites) { throw 'Choose either a site count or interactive selection.' }
    if ((!$SelectSites -and !$InspectSites) -or $TenantId -eq [guid]::Empty) { return }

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
    $keys = @($eligible.Keys | Sort-Object)
    if ($InspectSites) {
        foreach ($key in ($keys | Select-Object -First $InspectSites)) { $eligible[$key] }
        return
    }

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
            foreach ($choice in $choices) { $eligible[$keys[[int]$choice - 1]] }
            return
        }
        Write-Host 'Enter 1 to 25 distinct numbers from the list.'
    }
}
