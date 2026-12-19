function Import-SharePointReviewEvidence {
    <#
    .SYNOPSIS
        Reads selected SharePoint governance exports from a local folder.
    .DESCRIPTION
        Export site permissions, sharing or Everyone except external users activity,
        file sensitivity, or selected recipients from Reports > Data access governance.
        For Everyone/EEEU detail, first run the organization snapshot. The special
        SharePoint Advanced Management Administrator role is required. PowerShell
        export of detail requires Microsoft.Online.SharePoint.PowerShell 16.0.27215.12000+.
        A site admin can independently export Sharing and name the file <site-guid>.csv.
        Use server-relative Resource Path values including the inventoried site prefix.

        For operator site settings use TenantId,SiteId,ObservedAtUtc with one or more of
        SharingCapability,DefaultLinkType,RestrictedContentDiscovery,RestrictedAccessControl.
        Use SharePoint enum names, True/False, and ISO dates (timestamps require a zone).
        Activity and label exports accept Number of links created, Items shared with EEEU,
        or Files with sensitivity label. Optional WindowDays, Filters, Capped and RowLimit
        describe the export. Blank counts remain unknown.

        CSV files can use comma, semicolon or tab separators. UTF-8 and BOM-marked
        UTF-16 are supported. ZIP entries are read in memory and never extracted.
        The source number is the file's sorted position. SourceRow counts data records
        excluding the header. Reporting limits are separate from the local read budget.
        No tenant calls are made. Each rejected input produces a coverage record.
    .PARAMETER Path
        Local directory containing CSV and ZIP exports for this review.
    .PARAMETER TenantId
        Assessed tenant GUID.
    .PARAMETER Sites
        Same-run SharePoint inventory. Ambiguous, deleted and unknown sites are excluded.
    .EXAMPLE
        Import-SharePointReviewEvidence -Path ./reports -TenantId $tenantId -Sites $inventory
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][guid]$TenantId,
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Sites,
        [hashtable]$AccessContext
    )

    . (Join-Path $PSScriptRoot 'SharePointReviewGraph.ps1')
    . (Join-Path $PSScriptRoot 'SharePointAccessRecord.ps1')

    function Write-ReviewDiagnostic {
        param([string]$Status, [string]$Reason, [string]$NextStep)
        [pscustomobject]@{
            Kind = 'Coverage'; Source = $source; SourceRow = $ordinal; Status = $Status
            ReportType = $report; Reason = $Reason; NextStep = $NextStep
            Workload = if ($Status -eq 'Excluded') { 'OneDrive' } else { 'SharePoint' }
            Capped = $Status -eq 'Capped'
        }
    }
    function Get-SiteGuid {
        param([string]$Value)
        $parts = $Value.Split(',')
        $guid = [guid]::Empty
        if ($parts.Count -eq 3 -and $parts[0] -match '^[a-z0-9.-]+$' -and
            [guid]::TryParseExact($parts[2],'D',[ref]$guid) -and $guid -ne [guid]::Empty) { $Value = $parts[1] }
        # Concealed usage identifiers may otherwise parse as 32-digit GUIDs.
        if ([guid]::TryParseExact($Value,'D',[ref]$guid) -and $guid -ne [guid]::Empty) { $guid.ToString() }
    }
    function Get-SiteAddress {
        param([string]$Value)
        $uri = $Value -as [uri]
        if ($uri.IsAbsoluteUri -and $uri.Scheme -eq 'https' -and !$uri.UserInfo -and
            !$uri.Query -and !$uri.Fragment -and $uri.IsDefaultPort) {
            $uri.AbsoluteUri.TrimEnd('/')
        }
    }
    function Get-ReviewDigest {
        param([string]$Value)
        [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($Value)))
    }
    function ConvertTo-ReportDate {
        param([string]$Value)
        if (!$Value) { return }
        $date = [datetimeoffset]::MinValue
        if ($Value -notmatch '^\d{4}-\d\d-\d\d(?:[T ]\d\d:\d\d(?::\d\d(?:\.\d+)?)?(?:Z|[+-]\d\d:\d\d))?$' -or
            ![datetimeoffset]::TryParse($Value,[cultureinfo]::InvariantCulture,[Globalization.DateTimeStyles]::AssumeUniversal,[ref]$date) -or
            $date -gt [datetimeoffset]::UtcNow.AddDays(1)) { throw 'Invalid date' }
        $date.UtcDateTime.ToString('o')
    }

    $source = 'SharePoint import'
    $report = ''
    $ordinal = 0
    $byId = @{}
    $byUrl = @{}
    foreach ($site in $Sites) {
        $uid = Get-SiteGuid -Value $site.SiteId
        if (!$uid -or ($site.IdentityStatus -and $site.IdentityStatus -ne 'Verified') -or
            ($site.TenantId -and ($site.TenantId -as [guid]) -ne $TenantId) -or
            ($site.SiteCollectionId -and $site.SiteCollectionId -ne $uid) -or
            $site.IsDeleted -in 'True','Yes','1' -or $site.IsPersonalSite -in 'True','Yes','1' -or
            $site.Workload -eq 'OneDrive' -or $site.SiteType -match '^(SPSPERS|OneDrive)' -or
            $site.SiteUrl -match '-my\.sharepoint\.|/personal(/|$)') { continue }
        $byId[$uid] = if (!$byId.ContainsKey($uid)) { $site }
        $address = Get-SiteAddress -Value $site.SiteUrl
        if ($address) { $byUrl[$address] = if (!$byUrl.ContainsKey($address)) { $uid } }
    }
    if ($TenantId -eq [guid]::Empty -or !$byId.Count) {
        Write-ReviewDiagnostic -Status 'Unmatched' -Reason 'No verified tenant or SharePoint site identifiers.' -NextStep 'Collect the tenant and SharePoint inventory in the same assessment.'
        return
    }

    # Normalize documented spellings, including the historical FastTrack typo.
    $aliases = @{
        numberofusershavingaccess='UserCount'; guestuserpermissions='GuestPermissions'
        externalparticipantpermissions='ExternalPermissions'; externalparticipantpermissionst='ExternalPermissions'
        microsoftentragrouppermissioncount='GroupPermissions'; entragroupcount='GroupPermissions'
        itemswithuniquepermissionscount='UniqueItems'; peopleinyourorglinkcount='OrganizationLinks'
        anyonelinkcount='AnyoneLinks'; eeeupermissioncount='EeeuPermissions'; everyonepermissioncount='EveryonePermissions'
        files='FileCount'; sitetemplate='SiteType'; reportdate='GeneratedUtc'; reportgenerateddate='GeneratedUtc'
        numberoflinkscreated='LinksCreated'; linkscreatedcount='LinksCreated'; numberofsharinglinkscreated='LinksCreated'
        peopleintheorganizationlinkcount='OrganizationLinks'; peopleinyourorganizationlinkcount='OrganizationLinks'
        numberofitemssharedwitheeeu='ItemsSharedWithEeeu'; itemswitheeeusharing='ItemsSharedWithEeeu'
        numberoffileswithsensitivitylabel='LabelCount'; fileswithsensitivitylabel='LabelCount'
        numberoffileswithlabel='LabelCount'; fileswithlabel='LabelCount'; labeledfilecount='LabelCount'
        sensitivitylabel='LabelName'; filesensitivitylabel='LabelName'; microsoftentraobjectid='PrincipalId'
        itemswithdirectaccesscount='DirectItems'; itemswithindirectaccesscount='IndirectItems'; issiteshared='SiteShared'
        listid='LibraryId'; uniqueid='ItemId'; itemtype='ScopeType'; roledefinition='Role'; permission='Role'
        restrictcontentorgwidesearch='RestrictedContentDiscovery'; defaultsharelinkscope='DefaultLinkType'
        parentobjectid='ParentId'; parentgroupname='ParentName'; parentgrouptype='ParentType'
        linkid='GrantId'; defaultsharinglinktype='DefaultLinkType'
    }
    $countFields = @{
        Snapshot = @('UserCount','GuestPermissions','ExternalPermissions','GroupPermissions','FileCount',
            'UniqueItems','AnyoneLinks','OrganizationLinks','EeeuPermissions','EveryonePermissions')
        Activity = @('ActivityCount','WindowDays')
        Label = @('LabelCount')
        Principal = @('DirectItems','IndirectItems','FileCount')
        Grant = @('ListItemId')
    }
    $budget = @{ Rows = 25000; Bytes = 128MB; Entries = 128 }
    $seen = [Collections.Generic.HashSet[string]]::new()
    $retry = 'Check the original headers, column values and ISO report dates. Export a fresh CSV for this tenant.'
    $split = 'Split the export into smaller site batches and repeat the review.'

    function Read-ReviewTable {
        param([IO.Stream]$Stream,[long]$Length,[string]$BaseName)
        $ordinal = 0
        $report = ''
        if ($Length -gt 32MB -or $Length -gt $budget.Bytes -or $budget.Entries -le 0) {
            Write-ReviewDiagnostic -Status 'Capped' -Reason 'Exceeded the 32 MiB per CSV, 128 MiB total or 128 file budget.' -NextStep $split
            return
        }
        $budget.Bytes -= $Length
        $budget.Entries--
        # Bound decompression even if a ZIP entry lies about its original length.
        $bytes = [byte[]]::new($Length)
        $Stream.ReadExactly($bytes,0,$Length)
        if ($Stream.ReadByte() -ne -1) { throw 'Incorrect length' }
        $buffer = [IO.MemoryStream]::new($bytes,$false)
        $parser = [Microsoft.VisualBasic.FileIO.TextFieldParser]::new($buffer,[Text.UTF8Encoding]::new($false,$true),$true)
        try {
            $first = $parser.PeekChars(8192)
            if (!$first) {
                Write-ReviewDiagnostic -Status 'Empty' -Reason 'The report is empty.' -NextStep $retry
                return
            }
            $separator = if ($first.Contains(';')) { ';' } elseif ($first.Contains([char]9)) { [string][char]9 } else { ',' }
            $parser.SetDelimiters($separator)
            $headers = $parser.ReadFields()
            $index = @{}
            $window = $null
            for ($i = 0; $i -lt $headers.Count; $i++) {
                $name = $headers[$i].ToLowerInvariant() -replace '[\s_-]',''
                if ($name -match '^([a-z]+)\(?last([0-9]+)days\)?$') {
                    $name = $Matches[1]
                    $window = [int]$Matches[2]
                }
                if ($aliases[$name]) { $name = $aliases[$name] }
                if (!$name -or $index.ContainsKey($name)) { throw 'Missing or ambiguous column' }
                $index[$name] = $i
            }

            $formats = @()
            if ($index.ContainsKey('ResourcePath') -and $index.ContainsKey('Role') -and $index.ContainsKey('ScopeType') -and
                $index.ContainsKey('UserOrGroupType') -and $index.ContainsKey('UserName')) { $formats += 'Site sharing' }
            if ($index.ContainsKey('Recipient') -and $index.ContainsKey('ScopeId') -and $index.ContainsKey('Role') -and
                $index.ContainsKey('ScopeType') -and $index.ContainsKey('WebId')) { $formats += 'Everyone detail' }
            if ($index.ContainsKey('PrincipalId') -and $index.ContainsKey('SiteShared') -and $index.ContainsKey('DirectItems')) {
                $formats += if ($index.ContainsKey('IndirectItems')) { 'Selected user' } else { 'Selected group' }
            }
            if ($index.ContainsKey('UserCount') -and ($index.ContainsKey('AnyoneLinks') -or
                $index.ContainsKey('EeeuPermissions') -or $index.ContainsKey('EveryonePermissions'))) { $formats += 'Site permissions' }
            if ($index.ContainsKey('LabelCount')) { $formats += 'File sensitivity' }
            if ($index.ContainsKey('LinksCreated') -or $index.ContainsKey('AnyoneLinksCreated') -or
                $index.ContainsKey('PeopleInYourOrgLinksCreated') -or $index.ContainsKey('SpecificPeopleLinksCreated')) { $formats += 'Sharing links activity' }
            if ($index.ContainsKey('ItemsSharedWithEeeu') -or $index.ContainsKey('EeeuActivityCount') -or
                $index.ContainsKey('SiteGroupsSharedWithEeeu')) { $formats += 'EEEU activity' }
            if ($index.ContainsKey('TenantId') -and $index.ContainsKey('SiteId') -and $index.ContainsKey('ObservedAtUtc')) {
                if ($index.ContainsKey('AccessRecord')) { $formats += 'Access evidence' }
                elseif (@('SharingCapability','DefaultLinkType','RestrictedContentDiscovery','RestrictedAccessControl',
                    'SiteKind','RestrictedSharePointSearch','DlpScope','DlpMode','DefaultLinkPermission','MembersCanShare',
                    'DomainRestriction','LockState','ArchiveStatus','LinkExpiryDays','GuestExpiryDays').Where({$index.ContainsKey($_)}).Count) {
                    $formats += 'Site policy'
                }
            }
            if ($formats.Count -ne 1 -or ($formats[0] -ne 'Site sharing' -and
                !$index.ContainsKey('SiteId') -and !$index.ContainsKey('SiteUrl'))) {
                Write-ReviewDiagnostic -Status 'Rejected' -Reason 'Unsupported or ambiguous report headers. A site identifier and report-specific columns are required.' -NextStep $retry
                return
            }
            $report = $formats[0]
            $kind = switch ($report) {
                'Site permissions' { 'Snapshot' }
                'File sensitivity' { 'Label' }
                'Site policy' { 'Policy' }
                'Access evidence' { 'Access' }
                { $_ -in 'Selected user','Selected group' } { 'Principal' }
                'Sharing links activity' { 'Activity' }
                'EEEU activity' { 'Activity' }
                default { 'Grant' }
            }
            $counts = @('RowLimit') + @($countFields[$kind] | Where-Object { $_ })
            $textFields = @('SiteName','SiteType','SitePrivacy','SiteSensitivity','Filters')
            $identifiers = @()
            if ($kind -eq 'Label') { $textFields += 'LabelName' }
            if ($kind -eq 'Principal') { $identifiers += 'PrincipalId' }
            if ($report -eq 'Sharing links activity') { $textFields += @('LinkType','LinkScope') }
            if ($kind -eq 'Grant') {
                $textFields += @('ScopeType','ParentName','ParentType','LinkType','LinkScope','Role')
                $identifiers = @('WebId','LibraryId','ScopeId','GrantId','ParentId','ItemId','PrincipalId')
            }
            while (!$parser.EndOfData) {
                if ($budget.Rows -le 0) {
                    Write-ReviewDiagnostic -Status 'Capped' -Reason 'Import reached 25,000 data rows.' -NextStep $split
                    return
                }
                $budget.Rows--
                $ordinal++
                try {
                    $values = $parser.ReadFields()
                    if ($values.Count -ne $headers.Count) { throw 'Width' }
                    $raw = @{}
                    foreach ($name in $index.Keys) { $raw[$name] = $values[$index[$name]].Trim() }
                    if (($index.ContainsKey('TenantId') -and ($raw.TenantId -as [guid]) -ne $TenantId) -or
                        ($raw.Workload -and $raw.Workload -notmatch '^(SharePoint( Online)?|OneDrive)$')) {
                        Write-ReviewDiagnostic -Status 'Rejected' -Reason 'Tenant or workload does not match this run.' -NextStep $retry
                        continue
                    }
                    $resource = if ($report -eq 'Site sharing') { $raw.ResourcePath } else { $raw.ItemUrl }
                    if ($raw.Workload -eq 'OneDrive' -or $raw.SiteType -match '^(SPSPERS|OneDrive)' -or
                        "$($raw.SiteUrl) $resource" -match '(?i)-my\.sharepoint\.|/personal/') {
                        Write-ReviewDiagnostic -Status 'Excluded' -Reason 'OneDrive record excluded from SharePoint.' -NextStep 'Review the OneDrive workload separately.'
                        continue
                    }
                    $uid = Get-SiteGuid -Value $raw.SiteId
                    $url = Get-SiteAddress -Value $raw.SiteUrl
                    if ($report -eq 'Site sharing') {
                        $fileId = Get-SiteGuid -Value $BaseName
                        if (!$fileId -or ($raw.SiteId -and $uid -ne $fileId) -or !$resource) {
                            Write-ReviewDiagnostic -Status 'Rejected' -Reason 'Site sharing CSV needs a site GUID filename and a Resource Path.' -NextStep 'Name the CSV <site-guid>.csv using the inventory GUID.'
                            continue
                        }
                        $uid = $fileId
                    } elseif (!$raw.SiteId -and $url) { $uid = $byUrl[$url] }
                    if (!$uid -or !$byId[$uid]) {
                        Write-ReviewDiagnostic -Status 'Unmatched' -Reason 'Missing, ambiguous or unmatched SharePoint site.' -NextStep 'Verify the site ID against the current SharePoint inventory.'
                        continue
                    }
                    $known = $byId[$uid]
                    if (($raw.SiteUrl -and (!$url -or $byUrl[$url] -ne $uid)) -or
                        ($raw.SiteId -like '*,*' -and $known.SiteId -ne $raw.SiteId)) { throw 'URL mismatch' }
                    if ($resource) {
                        $base = (Get-SiteAddress -Value $known.SiteUrl) -as [uri]
                        if (!$base -or $resource -match '(^//|[\\?#]|(?:^|/)\.\.?(?:/|$)|%2e|%2f|%5c)') { throw 'Path' }
                        $item = [uri]::new($base,$resource)
                        $prefix = $base.AbsolutePath.TrimEnd('/') + '/'
                        if ($item.Scheme -ne 'https' -or $item.Authority -ne $base.Authority -or $item.UserInfo -or
                            !($item.AbsolutePath + '/').StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -or
                            ($prefix -eq '/' -and $item.AbsolutePath -match '^/(sites|teams|personal)/')) { throw 'Resource mismatch' }
                    }

                    $data = [ordered]@{
                        Kind = $kind; TenantId = $TenantId.ToString(); SiteId = $known.SiteId
                        Workload = 'SharePoint'; ReportType = $report; Source = $source; SourceRow = $ordinal
                        Status = 'Imported'; Capped = $false
                        ObservedAtUtc = ConvertTo-ReportDate -Value $raw.ObservedAtUtc
                        GeneratedUtc = ConvertTo-ReportDate -Value $raw.GeneratedUtc
                    }
                    $reason = switch ($report) {
                        'Site permissions' { 'Snapshot can lag 48 hours. Archived and NoAccess sites and hidden system grants can be absent. Rerun after 30 days.' }
                        'Everyone detail' { 'Snapshot excludes system files and groups and can lag 48 hours. Export limit is one million rows.' }
                        'Selected user' { 'Only the selected user was checked. Direct and indirect item counts can overlap.' }
                        'Selected group' { 'Only the selected group was checked. Its indirect count is unavailable.' }
                        'Site sharing' { 'Site sharing omits Anyone links, some unopened links and individual group members.' }
                        'File sensitivity' { 'Top sites only. Counts can lag 120 hours. Site totals do not identify shared files.' }
                        'Site policy' { 'Operator-supplied site settings. Verify against the current site policy.' }
                        default { 'New activity only. Ranked results can cover fewer than 28 days. Licensing and report filters can limit the export.' }
                    }
                    $stamp = if ($data.ObservedAtUtc) { $data.ObservedAtUtc } else { $data.GeneratedUtc }
                    if (!$stamp) { $reason += ' Report date unavailable.' }
                    elseif ([datetimeoffset]$stamp -lt [datetimeoffset]::UtcNow.AddDays(-30)) { $reason += ' Stale report, older than 30 days.' }
                    if ($data.ObservedAtUtc -and $data.GeneratedUtc -and $data.ObservedAtUtc -gt $data.GeneratedUtc) { throw 'Observation after report' }
                    if ($kind -eq 'Activity') {
                        $metrics = @('LinksCreated','AnyoneLinksCreated','PeopleInYourOrgLinksCreated','SpecificPeopleLinksCreated',
                            'ItemsSharedWithEeeu','EeeuActivityCount','SiteGroupsSharedWithEeeu').Where({ $index.ContainsKey($_) })
                        if ($metrics.Count -ne 1) { throw 'Ambiguous activity' }
                        $raw.ActivityCount = $raw[$metrics[0]]
                        if ($window -and $raw.WindowDays -and $window -ne $raw.WindowDays) { throw 'Conflicting windows' }
                        if ($window) { $raw.WindowDays = [string]$window }
                        if ($report -eq 'EEEU activity') {
                            $data.PrincipalType = 'EEEU'
                            $data.ScopeType = if ($index.ContainsKey('SiteGroupsSharedWithEeeu')) { 'Site groups' } else { 'Items' }
                        } else {
                            $data.LinkScope = switch ($metrics[0]) {
                                'AnyoneLinksCreated' { 'anonymous' }
                                'PeopleInYourOrgLinksCreated' { 'organization' }
                                'SpecificPeopleLinksCreated' { 'users' }
                                default { $null }
                            }
                        }
                    }
                    foreach ($field in $counts) {
                        $value = $raw[$field]
                        if (!$value) { continue }
                        if ($value -in 'Unknown','N/A','Not reported','-') {
                            $reason += " $field is $value."
                            continue
                        }
                        if ($value -notmatch '^[0-9]{1,15}$') { throw 'Count' }
                        $data[$field] = [long]$value
                    }
                    if ($null -ne $data.WindowDays -and $data.WindowDays -notin 1..28) { throw 'Invalid window' }
                    if ($kind -eq 'Label') { $data.RowLimit = 10000 }
                    elseif (!$data.RowLimit -and $report -notin 'Site sharing','Site policy','Access evidence') { $data.RowLimit = 1000000 }
                    if ($raw.Capped -and $raw.Capped -notin 'true','false','yes','no','1','0') { throw 'Invalid cap' }
                    if ($raw.Capped -in 'true','yes','1' -or ($data.RowLimit -and $ordinal -ge $data.RowLimit)) {
                        $data.Capped = $true
                        $data.Status = 'Capped'
                        $data.NextStep = $split
                        $reason += ' Source row limit reached.'
                    }
                    foreach ($field in $identifiers) {
                        if (!$raw[$field]) { continue }
                        $guid = $raw[$field] -as [guid]
                        if (!$guid) { throw 'Invalid ID' }
                        if ($guid -ne [guid]::Empty) { $data[$field] = $guid.ToString() }
                    }
                    foreach ($field in $textFields) {
                        $value = $raw[$field]
                        if (!$value) { continue }
                        if ($value.Length -gt 256 -or $value -match '^[=+@-]|[\x00-\x1f\\/]|://') { throw 'Invalid text' }
                        $data[$field] = $value
                    }
                    switch ($report) {
                        'Access evidence' {
                            ConvertTo-SharePointAccessRecord -Raw $raw -Data $data -AccessContext $AccessContext
                            $reason = $data.Reason
                        }
                        'Site policy' {
                            $policyStart = $data.Count
                            ConvertTo-SharePointSitePolicy -Raw $raw -Data $data
                            if (!$data.ObservedAtUtc) { throw 'Missing observation date' }
                            foreach ($field in 'RestrictedContentDiscovery','RestrictedAccessControl') {
                                if (!$raw[$field]) { continue }
                                if ($raw[$field] -notin 'true','false') { throw 'Boolean' }
                                $data[$field] = $raw[$field] -eq 'true'
                            }
                            if ($raw.SharingCapability) {
                                if ($raw.SharingCapability -notin 'Disabled','ExistingExternalUserSharingOnly','ExternalUserSharingOnly','ExternalUserAndGuestSharing') { throw 'Policy' }
                                $data.SharingCapability = $raw.SharingCapability
                            }
                            if ($raw.DefaultLinkType) {
                                if ($raw.DefaultLinkType -notin 'None','Direct','Internal','AnonymousAccess','SpecificPeople','Organization','Anyone','Uninitialized') { throw 'Default' }
                                $data.DefaultLinkType = $raw.DefaultLinkType
                            }
                            if ($data.Count -eq $policyStart) { throw 'Empty policy' }
                        }
                        'Everyone detail' {
                            if (!$data.WebId -or !$data.ScopeId -or !$data.Role -or !$data.ScopeType) { throw 'Missing grant' }
                            $data.PrincipalType = switch ($raw.Recipient) {
                                'Everyone' { 'Everyone' }
                                'Everyone except external users' { 'EEEU' }
                                'EEEU' { 'EEEU' }
                                default { throw 'Unrecognized recipient' }
                            }
                            if ($data.ParentId -or $data.ParentName -or $data.ParentType) { $data.Inheritance = 'Indirect' }
                            elseif ($index.ContainsKey('ParentName') -and $index.ContainsKey('ParentType')) { $data.Inheritance = 'Direct' }
                        }
                        { $_ -in 'Selected user','Selected group' } {
                            if (!$data.PrincipalId -or $raw.SiteShared -notin 'yes','no','true','false') { throw 'Selected recipient' }
                            $data.PrincipalType = if ($report -eq 'Selected user') { 'User' } else { 'Group' }
                            $data.SubjectKey = Get-ReviewSubjectKey $data.TenantId $data.SiteId $data.PrincipalType $data.PrincipalId
                            $data.SiteShared = $raw.SiteShared -in 'true','yes'
                        }
                        'Site sharing' {
                            if (!$data.ScopeType -or !$data.Role) { throw 'Missing grant' }
                            $data.ScopeId = Get-ReviewDigest -Value "$uid|$($item.AbsolutePath)"
                            if ($raw.AccessViaLinkID) { $data.GrantId = ([guid]$raw.AccessViaLinkID).ToString() }
                            $data.PrincipalType = if ($raw.UserName -match '^Sharing ?Link$') { 'Link' }
                                elseif ($raw.UserOrGroupType -in 'Guest','Member','Security group','SharePoint group','Microsoft 365 group') { $raw.UserOrGroupType }
                                else { 'Unresolved' }
                            if ($raw.UserEmail) { $data.PrincipalId = Get-ReviewDigest -Value "$TenantId|$($raw.UserEmail.ToLowerInvariant())" }
                            if (!$data.GrantId -and $data.PrincipalType -ne 'Link') { $data.Inheritance = 'Direct' }
                        }
                    }
                    if (!$data.LinkScope -and $data.LinkType) {
                        $data.LinkScope = switch ($data.LinkType) {
                            { $_ -in 'Anyone','Anonymous' } { 'anonymous' }
                            'Organization' { 'organization' }
                            'Specific people' { 'users' }
                            'Existing access' { 'existingAccess' }
                        }
                    }
                    $data.Reason = $reason
                    $key = Get-ReviewDigest -Value ($uid + [char]0 + $report + [char]0 + [string]::Join([char]0,$headers) + [char]0 + [string]::Join([char]0,$values))
                    if (!$seen.Add($key)) {
                        Write-ReviewDiagnostic -Status 'Duplicate' -Reason 'Duplicate source row.' -NextStep 'Keep one copy of this export.'
                        continue
                    }
                    [pscustomobject]$data
                } catch {
                    Write-ReviewDiagnostic -Status 'Rejected' -Reason 'Invalid report record, inconsistent site binding or unsupported value.' -NextStep $retry
                }
            }
            if (!$ordinal) { Write-ReviewDiagnostic -Status 'Empty' -Reason 'No data records returned. Coverage is unknown.' -NextStep $retry }
        } finally {
            $parser.Dispose()
            $buffer.Dispose()
        }
    }

    if ($Path -match '^[\\/]{2}|::|^[a-z]+://') {
        Write-ReviewDiagnostic -Status 'Rejected' -Reason 'The import path must be local.' -NextStep 'Copy reports to a private local folder first.'
        return
    }
    $folder = Get-Item -LiteralPath $Path -ErrorAction Stop
    if (!$folder.PSIsContainer -or $folder.FullName.StartsWith('\\') -or ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        Write-ReviewDiagnostic -Status 'Rejected' -Reason 'Select a local folder without redirection.' -NextStep $retry
        return
    }
    $files = @(Get-ChildItem -LiteralPath $folder.FullName -File -ErrorAction Stop |
        Where-Object { $_.Extension -in '.csv','.zip' } | Select-Object -First 129 | Sort-Object -Property Name)
    if (!$files.Count) { Write-ReviewDiagnostic -Status 'Empty' -Reason 'No CSV or ZIP reports found.' -NextStep $retry }
    if ($files.Count -gt 128) {
        Write-ReviewDiagnostic -Status 'Capped' -Reason 'Folder exceeds 128 reports.' -NextStep $split
        return
    }
    $number = 0
    foreach ($file in $files) {
        $number++
        $source = "CSV $number"
        if (!$budget.Rows) {
            Write-ReviewDiagnostic -Status 'Capped' -Reason 'Import reached 25,000 data rows.' -NextStep $split
            break
        }
        try {
            if (($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $file.Length -gt 128MB) { throw 'Unsafe input' }
            if ($file.Extension -eq '.csv') {
                $stream = $file.OpenRead()
                try { Read-ReviewTable -Stream $stream -Length $file.Length -BaseName $file.BaseName }
                finally { $stream.Dispose() }
                continue
            }
            $source = "ZIP $number"
            $zip = [IO.Compression.ZipFile]::OpenRead($file.FullName)
            try {
                if (!$zip.Entries.Count -or $zip.Entries.Count -gt $budget.Entries) { throw 'Archive size' }
                $entries = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                $size = 0L
                foreach ($entry in $zip.Entries) {
                    $size += $entry.Length
                    if ($entry.FullName -notmatch '^[^\\/:*\x00-\x1f]+\.csv$' -or !$entries.Add($entry.FullName) -or
                        $size -gt $budget.Bytes -or $entry.Length -gt 32MB) { throw 'Unsafe archive' }
                }
                $position = 0
                foreach ($entry in $zip.Entries) {
                    $position++
                    $source = "ZIP $number entry $position"
                    $stream = $entry.Open()
                    try {
                        Read-ReviewTable -Stream $stream -Length $entry.Length -BaseName ([IO.Path]::GetFileNameWithoutExtension($entry.Name))
                    } finally { $stream.Dispose() }
                }
            } finally { $zip.Dispose() }
        } catch {
            Write-ReviewDiagnostic -Status 'Rejected' -Reason 'Unreadable, malformed, oversized or unsafe input.' -NextStep 'Use a local CSV or a ZIP containing only top-level CSV files. Split large exports.'
        }
    }
}
