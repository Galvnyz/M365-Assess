Describe 'Get-SharePointInventory' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        $script:inventoryPath = "$PSScriptRoot/../../src/M365-Assess/Inventory/Get-SharePointInventory.ps1"
        function Get-MgContext { return $spoMock.Context }
        function Invoke-MgGraphRequest {
            param($Method, $Uri, $OutputFilePath)
            $spoMock.Calls.Add($Uri)
            if ($Uri -match '/sites\?.*\bsearch=') { $spoMock.SearchMethods.Add($Method) }
            if ($Uri -match '/reports/') {
                if ($spoMock.NoUsage) { throw '403 denied' }
                $spoMock.Report | Export-Csv -LiteralPath $OutputFilePath
                return
            }
            if ($Uri -match '/drive\?') {
                if ($spoMock.NoDrive) { throw '403 denied' }
                return @{ quota = @{ used = 500MB; total = 25TB }; owner = @{ user = @{ displayName = 'Drive owner' } } }
            }
            if ($Uri -match 'skiptoken') {
                if ($spoMock.NoNext) { throw '403 denied' }
                return $spoMock.NextPage
            }
            if ($spoMock.NoSites) { throw '403 denied' }
            return $spoMock.Page
        }
    }

    BeforeEach {
        $id = '11111111-1111-1111-1111-111111111111'
        $web = '22222222-2222-2222-2222-222222222222'
        $script:spoMock = @{
            Context = @{ AuthType = 'AppOnly'; Environment = 'Global'; TenantId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' }
            Calls = [System.Collections.Generic.List[string]]::new()
            SearchMethods = [System.Collections.Generic.List[string]]::new()
            Page = @{ value = @(
                @{
                    id = "contoso.sharepoint.com,$id,$web"; displayName = 'Project'
                    webUrl = 'https://contoso.sharepoint.com/sites/project'
                    createdDateTime = '2026-10-02T00:00:00Z'; lastModifiedDateTime = '2026-10-03T00:00:00Z'
                    isPersonalSite = $false
                }
                @{ id = 'personal'; isPersonalSite = $true; webUrl = 'https://contoso-my.sharepoint.com/personal/test' }
            ) }
            Report = @([PSCustomObject]@{
                'Site Id' = $id; 'Site URL' = 'https://contoso.sharepoint.com/sites/old-name'
                'Report Refresh Date' = '2026-10-20'; 'Last Activity Date' = '2026-10-10'; 'Report Period' = '180'
                'Owner Display Name' = 'Reported owner'; 'Owner Principal Name' = 'owner@example.com'
                'Storage Used (Byte)' = '1048576'; 'Storage Allocated (Byte)' = '5242880'
                'File Count' = '90'; 'Active File Count' = '3'; 'Page View Count' = '9'
                'Root Web Template' = 'SITEPAGEPUBLISHING'; 'Is Deleted' = 'False'
                'Site Sensitivity Label Id' = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
            })
        }
    }

    It 'joins current site metadata and dated usage by collection ID after a rename' {
        $rows = @(& $inventoryPath)
        $rows.Count | Should -Be 1
        $row = $rows[0]
        $row.SiteCollectionId | Should -Be $id
        $row.WebId | Should -Be $web
        $row.SiteId | Should -Be "contoso.sharepoint.com,$id,$web"
        $row.TenantId | Should -Be $spoMock.Context.TenantId
        $row.SiteName | Should -Be 'Project'
        $row.SiteUrl | Should -Be 'https://contoso.sharepoint.com/sites/project'
        $row.SiteType | Should -Be 'SITEPAGEPUBLISHING'
        $row.SiteSensitivity | Should -Be 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
        $row.LastActivityDate | Should -Be '2026-10-10'
        $row.LastModifiedDateTime | Should -Be '2026-10-03T00:00:00Z'
        $row.CreatedDateTime | Should -Be '2026-10-02T00:00:00Z'
        $row.ReportRefreshDate | Should -Be '2026-10-20'
        $row.ObservedAtUtc | Should -Match 'Z$'
        $row.ActivityWindowDays | Should -Be 180
        $row.OwnerSource | Should -Match 'Usage'
        $row.OwnerStatus | Should -Be 'Reported'
        $row.OwnerDisplayName | Should -Be 'Reported owner'
        $row.OwnerPrincipalName | Should -Be 'owner@example.com'
        $row.IsDeleted | Should -BeFalse
        $row.StorageUsedMB | Should -Be 1
        $row.StorageAllocatedMB | Should -Be 5
        $row.FileCount | Should -Be 90
        $row.ActiveFileCount | Should -Be 3
        $row.PageViewCount | Should -Be 9
        $row.InventoryStatus | Should -Be 'Complete'
        $spoMock.Calls.Count | Should -Be 2
    }

    It 'retains optional sharing events only for a valid report and never invents missing values' {
        $record = $spoMock.Report[0]
        $record | Add-Member -NotePropertyMembers @{
            'Anonymous Link Count' = '14'
            'Company Link Count' = '0'
            'Secure Link For Guest Count' = '-1'
            'External Sharing' = 'Anyone'
        }
        $row = & $inventoryPath
        $row.AnonymousLinkCount | Should -Be 14
        $row.CompanyLinkCount | Should -Be 0
        $row.GuestLinkCount | Should -BeNullOrEmpty
        $row.ExternalSharing | Should -Be 'Anyone'
        $record.'Report Period' = '30'
        $row = & $inventoryPath -WarningAction SilentlyContinue
        $row.AnonymousLinkCount | Should -BeNullOrEmpty
        $row.ExternalSharing | Should -BeNullOrEmpty
    }

    It 'uses only a configurable usage window with delegated auth and exports the same schema' {
        $spoMock.Context.AuthType = 'Delegated'
        $spoMock.Report[0].'Report Period' = '90'
        $outFile = Join-Path -Path $TestDrive -ChildPath 'inventory.csv'
        & $inventoryPath -ActivityWindowDays 90 -OutputPath $outFile | Out-Null
        $spoMock.Calls.Count | Should -Be 1
        $spoMock.Calls[0] | Should -Match "getSharePointSiteUsageDetail\(period='D90'\)"
        $row = Import-Csv -LiteralPath $outFile
        $row.InventoryStatus | Should -Be 'UsageOnly'
        $row.ActivityWindowDays | Should -Be 90
        $row.SiteId | Should -Be $id
        $row.PSObject.Properties.Name | Should -Contain 'GroupId'
        $row.PSObject.Properties.Name | Should -Contain 'SitePrivacy'
    }

    Context 'opt-in discovery for targeted inspection' {
        It 'uses delegated site search only when the usage report is <Case>' -ForEach @(
            @{ Case = 'concealed' }
            @{ Case = 'missing the URL' }
            @{ Case = 'missing a usable ID' }
            @{ Case = 'empty' }
            @{ Case = 'denied' }
            @{ Case = 'unsupported in this cloud' }
        ) {
            $spoMock.Context.AuthType = 'Delegated'
            switch ($Case) {
                'concealed' {
                    $spoMock.Report[0].'Site Id' = 'A' * 32
                    $spoMock.Report[0].'Site URL' = 'B' * 32
                }
                'missing the URL' { $spoMock.Report[0].'Site URL' = '' }
                'missing a usable ID' {
                    $spoMock.Report[0].'Site Id' = 'C' * 32
                    $spoMock.Report[0].'Site URL' = $spoMock.Page.value[0].webUrl
                }
                'empty' { $spoMock.Report = @() }
                'denied' { $spoMock.NoUsage = $true }
                'unsupported in this cloud' {
                    $spoMock.Context.Environment = 'USGov'
                    $spoMock.Page.value[0].id = "contoso.sharepoint.us,$id,$web"
                    $spoMock.Page.value[0].webUrl = 'https://contoso.sharepoint.us/sites/project'
                }
            }

            $rows = @(& $inventoryPath -DiscoverSites -WarningAction SilentlyContinue)
            $verified = @($rows | Where-Object IdentityStatus -EQ 'Verified')
            $verified.Count | Should -Be 1
            $row = $verified[0]
            $row.InventorySource | Should -Be 'Search'
            $row.InventoryStatus | Should -Be 'Partial'
            $row.SiteId | Should -Be $spoMock.Page.value[0].id
            $row.SiteUrl | Should -Be $spoMock.Page.value[0].webUrl
            $row.SiteCollectionId | Should -Be $id
            $row.WebId | Should -Be $web
            $row.TenantId | Should -Be $spoMock.Context.TenantId
            # A masked report must never provide owner, activity or quota evidence.
            $row.OwnerPrincipalName | Should -BeNullOrEmpty
            $row.LastActivityDate | Should -BeNullOrEmpty
            $row.StorageUsedMB | Should -BeNullOrEmpty
            $spoMock.SearchMethods.ToArray() | Should -Be @('GET')
            @($spoMock.Calls -match '/v1\.0/sites\?.*\bsearch=(?:\*|%2A)(&|$)').Count | Should -Be 1
            @($spoMock.Calls -match '/getAllSites|/drives?\b').Count | Should -Be 0
            if ($Case -eq 'unsupported in this cloud') {
                @($spoMock.Calls -match '/reports/').Count | Should -Be 0
            }
        }

        It 'skips search for <Case>' -ForEach @(
            @{ Case = 'an ordinary delegated run with concealed usage'; Auth = 'Delegated'; Discover = $false; Masked = $true }
            @{ Case = 'usable delegated inventory'; Auth = 'Delegated'; Discover = $true; Masked = $false }
            @{ Case = 'application inventory with concealed usage'; Auth = 'AppOnly'; Discover = $true; Masked = $true }
        ) {
            $spoMock.Context.AuthType = $Auth
            if ($Masked) { $spoMock.Report[0].'Site URL' = '' }
            $rows = @(& $inventoryPath -DiscoverSites:$Discover -WarningAction SilentlyContinue)
            $rows.Count | Should -Be 1
            $spoMock.SearchMethods.Count | Should -Be 0
            if ($Auth -eq 'AppOnly') {
                $rows[0].SiteId | Should -Be $spoMock.Page.value[0].id
                @($spoMock.Calls -match '/getAllSites').Count | Should -Be 1
            } else {
                $spoMock.Calls.Count | Should -Be 1
                $rows[0].InventorySource | Should -Be 'Usage'
            }
        }

        It 'excludes personal and cross-tenant results even with well-formed composite IDs' {
            $spoMock.Context.AuthType = 'Delegated'
            $spoMock.Report = @()
            $personal = $spoMock.Page.value[0].Clone()
            $personal.id = "contoso.sharepoint.com,33333333-3333-3333-3333-333333333333,$web"
            $personal.webUrl = 'https://contoso.sharepoint.com/sites/private'
            $personal.isPersonalSite = $true
            $foreign = $spoMock.Page.value[0].Clone()
            $foreign.id = "contoso.sharepoint.com,44444444-4444-4444-4444-444444444444,$web"
            $foreign.webUrl = 'https://contoso.sharepoint.com/sites/foreign'
            $foreign.sharepointIds = @{ tenantId = 'ffffffff-ffff-ffff-ffff-ffffffffffff' }
            $spoMock.Page.value += @($personal, $foreign)
            $rows = @(& $inventoryPath -DiscoverSites -WarningAction SilentlyContinue)
            $rows.Count | Should -Be 1
            $rows[0].SiteId | Should -Be $spoMock.Page.value[0].id
        }
    }

    It 'retains valid pages on an error, never calls a foreign origin and logs no private URLs (<Case>)' -ForEach @(
        @{ Case='denied'; Next='https://graph.microsoft.com/v1.0/sites/oneDrive.getAllSites?$skiptoken=secret'; Requests=3 }
        @{ Case='other host'; Next='https://example.org/v1.0/sites/getAllSites?$skiptoken=secret'; Requests=2 }
        @{ Case='wrong resource'; Next='https://graph.microsoft.com/v1.0/users?$skiptoken=secret'; Requests=2 }
        @{ Case='cycle'; Next='https://graph.microsoft.com/v1.0/sites/getAllSites?$skiptoken=secret'; Requests=3 }
    ) {
        $spoMock.Page.'@odata.nextLink' = $Next
        $spoMock.NoNext = $Case -eq 'denied'
        $spoMock.NextPage = @{ value = @(); '@odata.nextLink' = $Next }
        $logs = @(& $inventoryPath -Verbose 3>&1 4>&1)
        $rows = @($logs | Where-Object { $_.SiteId })
        $rows.Count | Should -Be 1
        $rows[0].InventoryStatus | Should -Be 'Partial'
        $spoMock.Calls.Count | Should -Be $Requests
        $messages = ($logs | Where-Object { $_ -is [System.Management.Automation.InformationalRecord] }) -join ' '
        $messages | Should -Not -Match 'contoso|secret|example\.org'
        $messages | Should -Match 'GraphCollectionIncomplete'
    }

    It 'preserves different channels with the same name and deduplicates across pages' {
        $spoMock.Page.'@odata.nextLink' = 'https://graph.microsoft.com/v1.0/sites/oneDrive.getAllSites?$skiptoken=next'
        $other = $spoMock.Page.value[0].Clone()
        $other.id = "contoso-apc.sharepoint.com,33333333-3333-3333-3333-333333333333,$web"
        $other.webUrl = 'https://contoso-apc.sharepoint.com/sites/channel'
        $spoMock.NextPage = @{ value = @($other, $spoMock.Page.value[0]) }
        $spoMock.Report[0].'Root Web Template' = 'TEAMCHANNEL#0'
        $extra = $spoMock.Report[0].PSObject.Copy()
        $extra.'Site Id' = '33333333-3333-3333-3333-333333333333'
        $extra.'Site URL' = $other.webUrl
        $extra.'Root Web Template' = 'TEAMCHANNEL#1'
        $spoMock.Report += $extra
        $rows = @(& $inventoryPath)
        $rows.Count | Should -Be 2
        $rows.SiteType | Should -Contain 'TEAMCHANNEL#0'
        $rows.SiteType | Should -Contain 'TEAMCHANNEL#1'
        $rows.SiteName | Should -Be @('Project','Project')
        $rows.InventoryStatus | Should -Be @('Complete','Complete')
    }

    It 'keeps unavailable activity and ownership unknown when <Case>' -ForEach @(
        @{ Case='drive metadata available'; Block=$false; Skip=$false; Calls=3 }
        @{ Case='drive unreadable'; Block=$true; Skip=$false; Calls=3 }
        @{ Case='drive lookup skipped'; Block=$false; Skip=$true; Calls=2 }
    ) {
        $spoMock.NoUsage = $true
        $spoMock.NoDrive = $Block
        $row = & $inventoryPath -SkipDriveLookup:$Skip -WarningAction SilentlyContinue
        $row.InventoryStatus | Should -Be 'Partial'
        $row.OwnerStatus | Should -Be 'Unknown'
        $row.OwnerDisplayName | Should -BeNullOrEmpty
        $row.LastActivityDate | Should -BeNullOrEmpty
        $row.LastModifiedDateTime | Should -Not -BeNullOrEmpty
        $spoMock.Calls.Count | Should -Be $Calls
        if ($Skip -or $Block) { $row.StorageUsedMB | Should -BeNullOrEmpty }
        else { $row.StorageUsedMB | Should -Be 500 }
    }

    It 'identifies concealed report rows without joining hashed values or suggesting privacy changes' {
        $spoMock.Context.AuthType = 'Delegated'
        $spoMock.Report[0].'Site Id' = 'A' * 32
        $spoMock.Report[0].'Site URL' = ''
        $spoMock.Report[0].'Owner Display Name' = 'B' * 32
        $spoMock.Report[0].'Owner Principal Name' = 'C' * 32
        $row = & $inventoryPath -WarningAction SilentlyContinue -WarningVariable notes
        $row.IdentityStatus | Should -Be 'Concealed'
        $row.OwnerStatus | Should -Be 'Concealed'
        $row.OwnerDisplayName | Should -BeNullOrEmpty
        $row.SiteCollectionId | Should -BeNullOrEmpty
        "$notes" | Should -Not -Match 'disable|privacy setting'
    }

    It 'records that report names are concealed for <Auth> without keeping a hashed value' -ForEach @(
        @{ Auth = 'AppOnly'; Source = 'Sites' }
        @{ Auth = 'Delegated'; Source = 'Usage' }
    ) {
        # The shape Microsoft returns while the report privacy setting is on.
        $spoMock.Context.AuthType = $Auth
        $spoMock.Report[0].'Site Id' = '00000000-0000-0000-0000-000000000000'
        $spoMock.Report[0].'Site URL' = ''
        $spoMock.Report[0].'Owner Display Name' = 'B' * 32
        $spoMock.Report[0].'Owner Principal Name' = ''
        $row = & $inventoryPath -SkipDriveLookup -WarningAction SilentlyContinue
        $row.UsageNameStatus | Should -Be 'Concealed'
        $row.ConcealedUsageRows | Should -Be 1
        $row.InventorySource | Should -Be $Source
        $row.OwnerDisplayName | Should -BeNullOrEmpty
    }

    It 'joins usage to a listed site by collection ID when only the URL is blank' {
        $spoMock.Report[0].'Site URL' = ''
        $row = & $inventoryPath -SkipDriveLookup
        $row.UsageNameStatus | Should -Be 'Visible'
        $row.ConcealedUsageRows | Should -Be 0
        $row.InventorySource | Should -Be 'SitesAndUsage'
        $row.InventoryStatus | Should -Be 'Complete'
        $row.SiteUrl | Should -Be 'https://contoso.sharepoint.com/sites/project'
        $row.OwnerDisplayName | Should -Be 'Reported owner'
        $row.LastActivityDate | Should -Be '2026-10-10'
    }

    It 'does not report concealed names when <Case>' -ForEach @(
        @{ Case = 'usage is unavailable'; Expected = 'Unknown' }
        @{ Case = 'one owner is hashed among readable sites'; Expected = 'Visible' }
    ) {
        if ($Expected -eq 'Unknown') { $spoMock.NoUsage = $true }
        else {
            $hashed = $spoMock.Report[0].PSObject.Copy()
            $hashed.'Site Id' = ''
            $hashed.'Site URL' = ''
            $hashed.'Owner Display Name' = 'B' * 32
            $spoMock.Report += $hashed
        }
        $row = & $inventoryPath -SkipDriveLookup -WarningAction SilentlyContinue
        $row.UsageNameStatus | Should -Be $Expected
    }

    It 'retains usage with a site enumeration failure and excludes personal reports' {
        $spoMock.NoSites = $true
        $personal = $spoMock.Report[0].PSObject.Copy()
        $personal.'Root Web Template' = 'SPSPERS#10'
        $personal.'Site Id' = '44444444-4444-4444-4444-444444444444'
        $spoMock.Report += $personal
        $spoMock.Report[0].'Is Deleted' = 'True'
        $rows = @(& $inventoryPath -WarningAction SilentlyContinue)
        $rows.Count | Should -Be 1
        $rows[0].IsDeleted | Should -BeTrue
        $rows[0].InventoryStatus | Should -Be 'Partial'
    }

    It 'flags conflicting identifiers instead of merging by URL' {
        $spoMock.Report[0].'Site Id' = '44444444-4444-4444-4444-444444444444'
        $spoMock.Report[0].'Site URL' = $spoMock.Page.value[0].webUrl
        $rows = @(& $inventoryPath -WarningAction SilentlyContinue -SkipDriveLookup)
        $rows.Count | Should -Be 2
        $rows.IdentityStatus | Should -Be @('Conflict','Conflict')
        $rows.InventoryStatus | Should -Be @('Partial','Partial')
    }

    It 'keeps a recent site without reported activity distinct from inactivity' {
        $spoMock.Report[0].'Last Activity Date' = ''
        $row = & $inventoryPath
        $row.LastActivityDate | Should -BeNullOrEmpty
        $row.ActivitySource | Should -Match 'Usage'
        $row.CreatedDateTime | Should -Not -BeNullOrEmpty
    }

    It 'distinguishes an unsupported delegated usage API from missing consent in <cloud>' -ForEach @(
        @{cloud='USGov'}, @{cloud='USGovDoD'}, @{cloud='China'}
    ) {
        $spoMock.Context.Environment = $cloud
        $spoMock.Context.AuthType = 'Delegated'
        { & $inventoryPath } | Should -Throw '*unavailable in this Graph cloud*'
        $spoMock.Calls.Count | Should -Be 0
    }

    It 'stops at the requested page bound even for a valid sovereign continuation' {
        $spoMock.Context.Environment = 'USGov'
        $spoMock.Page.'@odata.nextLink' = 'https://graph.microsoft.us/v1.0/sites/getAllSites?$skiptoken=next'
        $row = & $inventoryPath -MaxPages 1 -WarningAction SilentlyContinue
        $row.InventoryStatus | Should -Be 'Partial'
        $spoMock.Calls.Count | Should -Be 2
        $spoMock.NextPage = @{ value = @() }
        $row = & $inventoryPath -MaxPages 2
        $row.InventoryStatus | Should -Be 'Complete'
        $spoMock.Calls.Count | Should -Be 5
        $row.ActivitySource | Should -Be 'UnsupportedCloud'
        @($spoMock.Calls -match '/reports/').Count | Should -Be 0
    }

    It 'invalidates activity for <Case> without losing the site' -ForEach @(
        @{ Case='wrong window'; Period='7'; Refresh='2026-10-20'; Last='2026-10-10' }
        @{ Case='bad refresh'; Period='180'; Refresh='yesterday'; Last='2026-10-10' }
        @{ Case='malformed date'; Period='180'; Refresh='2026-10-20'; Last='2026-14-10' }
        @{ Case='future date'; Period='180'; Refresh='2026-10-20'; Last='2026-10-25' }
    ) {
        $spoMock.Report[0].'Report Period' = $Period
        $spoMock.Report[0].'Report Refresh Date' = $Refresh
        $spoMock.Report[0].'Last Activity Date' = $Last
        $row = & $inventoryPath -WarningAction SilentlyContinue
        $row.InventoryStatus | Should -Be 'Partial'
        $row.LastActivityDate | Should -BeNullOrEmpty
        $row.ActivitySource | Should -Be 'Unknown'
        $row.SiteName | Should -Be 'Project'
    }

    It 'does not associate usage with a conflicting SharePoint ID or another tenant' {
        $spoMock.Page.value[0].sharepointIds = @{ siteId = '66666666-6666-6666-6666-666666666666' }
        $row = & $inventoryPath -WarningAction SilentlyContinue
        $row.IdentityStatus | Should -Be 'Conflict'
        $row.OwnerStatus | Should -Be 'Unknown'
        $row.LastActivityDate | Should -BeNullOrEmpty
        $spoMock.Page.value[0].sharepointIds = @{ tenantId = 'ffffffff-ffff-ffff-ffff-ffffffffffff' }
        $row = & $inventoryPath -WarningAction SilentlyContinue
        $row.InventoryStatus | Should -Be 'Partial'
        $row.InventorySource | Should -Be 'Usage'
    }

    It 'retains one record per collection when a usage export is concealed' {
        $spoMock.Report[0].'Site URL' = ''
        $spoMock.Report[0].'Site Id' = 'A' * 32
        $rows = @(& $inventoryPath -SkipDriveLookup -WarningAction SilentlyContinue)
        $rows.Count | Should -Be 1
        $rows[0].InventoryStatus | Should -Be 'Partial'
        $rows[0].OwnerStatus | Should -Be 'Unknown'
        $rows[0].LastActivityDate | Should -BeNullOrEmpty
        $rows[0].ConcealedUsageRows | Should -Be 1
    }

    Context 'why the inventory is partial (#1300)' {
        BeforeAll {
            function Get-PartialReason {
                param([hashtable]$Parameter = @{})
                @(& $inventoryPath @Parameter 3>&1 | Where-Object { $_ -is [System.Management.Automation.WarningRecord] } | ForEach-Object Message)
            }
        }

        It 'names one cause and one action when <Case>' -ForEach @(
            @{ Case = 'usage names are hidden'; Reason = 'hides names in usage reports, so 1 usage record'; Action = 'clear "Conceal user, group, and site names in all reports", then run the assessment again\.$' }
            @{ Case = 'one usage record has no address'; Reason = '1 usage record\(s\) have no site address'; Action = '^Run the assessment again after' }
            @{ Case = 'a site is only in the usage report'; Reason = '1 site\(s\) are in the usage report but not in the site list'; Action = 'admin center' }
            @{ Case = 'the report period is wrong'; Reason = '1 usage record\(s\) have a missing or unexpected report date'; Action = '^Run the assessment again after' }
            @{ Case = 'a drive cannot be read'; Reason = 'Storage could not be read for 1 site'; Action = 'Sites\.Read\.All' }
            @{ Case = 'IDs conflict'; Reason = '1 inventory record\(s\) have conflicting'; Action = '^Compare the records marked Conflict' }
            @{ Case = 'a listed site has no usable ID'; Reason = '1 site\(s\) were returned without a usable ID'; Action = '^Run the assessment again' }
            @{ Case = 'a record names another tenant'; Reason = '1 record\(s\) name another tenant'; Action = 'right tenant' }
        ) {
            $record = $spoMock.Report[0]
            $other = $record.PSObject.Copy()
            switch ($Case) {
                'usage names are hidden' {
                    $record.'Site Id' = '00000000-0000-0000-0000-000000000000'
                    $record.'Site URL' = ''
                    $record.'Owner Display Name' = 'B' * 32
                    $record.'Owner Principal Name' = ''
                }
                'one usage record has no address' { $other.'Site Id' = ''; $other.'Site URL' = ''; $spoMock.Report += $other }
                'a site is only in the usage report' {
                    $other.'Site Id' = '44444444-4444-4444-4444-444444444444'
                    $other.'Site URL' = 'https://contoso.sharepoint.com/sites/other'
                    $spoMock.Report += $other
                }
                'the report period is wrong' { $record.'Report Period' = '7' }
                'a drive cannot be read' {
                    $record.'Storage Used (Byte)' = ''
                    $record.'Storage Allocated (Byte)' = ''
                    $spoMock.NoDrive = $true
                }
                'IDs conflict' { $spoMock.Page.value[0].sharepointIds = @{ siteId = '66666666-6666-6666-6666-666666666666' } }
                'a listed site has no usable ID' { $spoMock.Page.value += @{ id = 'unusable'; webUrl = 'https://contoso.sharepoint.com/sites/x' } }
                'a record names another tenant' {
                    $other | Add-Member -NotePropertyName 'Tenant Id' -NotePropertyValue 'ffffffff-ffff-ffff-ffff-ffffffffffff'
                    $record | Add-Member -NotePropertyName 'Tenant Id' -NotePropertyValue $spoMock.Context.TenantId
                    $spoMock.Report += $other
                }
            }
            $notes = @(Get-PartialReason -Parameter @{ SkipDriveLookup = $Case -notmatch 'drive' })
            $notes.Count | Should -Be 1
            $notes[0] | Should -Match "^GraphCollectionIncomplete: .*$Reason"
            $notes[0] | Should -Not -Match 'contoso|ffffffff|BBBB'
            $issue = New-CollectionIssue -Message $notes[0] -Section Inventory -Collector 'SharePoint Inventory'
            $issue.Description | Should -Be $notes[0] -Because 'the message must fit in the issues log'
            $issue.Action | Should -Match $Action
        }

        It 'gives each cause its own message' {
            $spoMock.Report[0].'Report Period' = '7'
            $spoMock.Page.value += @{ id = 'unusable'; webUrl = 'https://contoso.sharepoint.com/sites/x' }
            $notes = @(Get-PartialReason -Parameter @{ SkipDriveLookup = $true })
            $notes.Count | Should -Be 2
            @($notes -match 'usable ID').Count | Should -Be 1
            @($notes -match 'report date').Count | Should -Be 1
        }

        It 'does not list usage-only sites as a second cause when the site list failed' {
            $spoMock.NoSites = $true
            $notes = @(Get-PartialReason -Parameter @{ SkipDriveLookup = $true })
            @($notes -match 'site list stopped early').Count | Should -Be 1
            @($notes -match 'not in the site list').Count | Should -Be 0
        }

        It 'explains a delegated site search without naming the tenant privacy setting' {
            $spoMock.Context.AuthType = 'Delegated'
            $spoMock.Report[0].'Site Id' = 'A' * 32
            $spoMock.Report[0].'Site URL' = ''
            $notes = @(Get-PartialReason -Parameter @{ DiscoverSites = $true })
            $notes.Count | Should -Be 1
            $notes[0] | Should -Match 'came from a search'
            $notes[0] | Should -Not -Match 'Conceal'
        }

        It 'writes no warning for a complete inventory' {
            @(Get-PartialReason).Count | Should -Be 0
        }
    }

    It 'does not call Graph without a connection' {
        $spoMock.Context = $null
        { & $inventoryPath } | Should -Throw '*Not connected to Microsoft Graph*'
        $spoMock.Calls.Count | Should -Be 0
    }

    It 'returns no rows when both sources are empty' {
        $spoMock.Page.value = @()
        $spoMock.Report = @()
        @(& $inventoryPath -WarningAction SilentlyContinue).Count | Should -Be 0
    }
}
