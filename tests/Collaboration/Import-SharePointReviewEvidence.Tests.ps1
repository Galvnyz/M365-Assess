Describe 'Import-SharePointReviewEvidence' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Import-SharePointReviewEvidence.ps1"
        $tenant = '30229fe7-394b-4c98-9010-8c746f6db405'
        $id = '125ce043-d237-46f5-b7d3-e97701ee35e1'
        $web = 'ccb2b6e3-c6ba-4a0e-8630-516980945124'
        $script:scope = 'd99a9032-a65b-4ffa-8376-80dc27bfbb7d'
        $script:other = '346741a5-7f06-47d5-9b1f-9f2bf8b24625'
        $url = 'https://example.sharepoint.com/sites/team'
        $site = [pscustomobject]@{SiteId="example.sharepoint.com,$id,$web"; SiteUrl=$url}
        $when = '2025-08-10T12:00:00Z'
        $script:snapshot = 'Tenant ID,Site ID,Site URL,Number of users having access,Guest user permissions,External participant permissionst,Anyone link count,PeopleInYourOrg link count,EEEU permission count,Everyone permission count,Items with unique permissions count,Report date'
        $script:record = "$tenant,$id,$url,37,3,,0,2,6,4,991,$when"
        $script:detailed = 'TenantId,SiteId,WebId,ListId,ScopeId,UniqueId,ItemType,Item Url,Role definition,Recipient,ParentGroupName,ParentGroupType,ReportDate'
        $script:sharing = 'Resource Path,Item Type,Permission,User Name,User E-mail,User or Group Type,Link ID,Link Type,AccessViaLinkID'
        function Read-Review {
            @(Import-SharePointReviewEvidence -Path $dir -TenantId $tenant -Sites @($site))
        }
        function New-TestArchive {
            param([hashtable]$Entries)
            $zip = [IO.Compression.ZipFile]::Open((Join-Path $dir 'details.zip'),[IO.Compression.ZipArchiveMode]::Create)
            try {
                foreach ($name in $Entries.Keys) {
                    $writer = [IO.StreamWriter]::new($zip.CreateEntry($name).Open())
                    try { $writer.WriteLine($Entries[$name]) } finally { $writer.Dispose() }
                }
            } finally { $zip.Dispose() }
        }
    }
    BeforeEach {
        $script:dir = (New-Item -ItemType Directory -Path (Join-Path $TestDrive ([guid]::NewGuid()))).FullName
    }

    It 'reads the FastTrack header variant and keeps zeros, blanks, duplicates and tenant mismatches distinct' {
        @($snapshot,$record,$record,$record.Replace($tenant,$other),$record.Replace($id,$other)) | Set-Content "$dir/abc.csv" -Encoding utf8BOM
        $rows = @(Read-Review)
        $rows.Count | Should -Be 4
        $rows[0].Kind | Should -Be 'Snapshot'
        $rows[0].SiteId | Should -Be $site.SiteId
        $rows[0].UserCount | Should -Be 37
        $rows[0].GuestPermissions | Should -Be 3
        $rows[0].ExternalPermissions | Should -BeNullOrEmpty
        $rows[0].AnyoneLinks | Should -BeExactly 0
        $rows[0].OrganizationLinks | Should -Be 2
        $rows[0].EeeuPermissions | Should -Be 6
        $rows[0].EveryonePermissions | Should -Be 4
        $rows[0].UniqueItems | Should -Be 991
        $rows[0].SourceRow | Should -Be 1
        $rows[1].Status | Should -Be 'Duplicate'
        $rows[2].Status | Should -Be 'Rejected'
        $rows[3].Status | Should -Be 'Unmatched'
    }

    It 'keeps filtered and capped link activity separate from EEEU activity and file label counts' {
        @('Site URL;Number of links created (last 7 days);Link Type;Report Date;Capped;Filters',"$url;5;Anyone;$when;True;Private") | Set-Content "$dir/1.csv" -Encoding Unicode
        @('Site ID,Items shared with EEEU,Report Date,WindowDays',"$id,24,$when,28") | Set-Content "$dir/2.csv"
        @('Site ID,Files with sensitivity label,Label name,Report Date',"$id,3,Internal,$when") | Set-Content "$dir/3.csv"
        $rows = @(Read-Review)
        $rows[0].Kind | Should -Be 'Activity'
        $rows[0].WindowDays | Should -Be 7
        $rows[0].ActivityCount | Should -Be 5
        $rows[0].AnyoneLinks | Should -BeNullOrEmpty
        $rows[0].Capped | Should -BeTrue
        $rows[0].Reason | Should -Match 'older|stale'
        $rows[0].Filters | Should -Be 'Private'
        $rows[1].PrincipalType | Should -Be 'EEEU'
        $rows[1].ActivityCount | Should -Be 24
        $rows[2].Kind | Should -Be 'Label'
        $rows[2].LabelCount | Should -Be 3
        $rows[2].LabelName | Should -Be 'Internal'
    }

    It 'quarantines malformed rows, missing headers, untrusted dates, unsafe URLs and ambiguous joins' {
        @($snapshot,$record.Replace($when,'01/02/03'),$record.Replace('37,3','-8,3'),$record.Replace($url,'https://foreign.invalid/sites/team')) | Set-Content "$dir/a.csv"
        @('Site ID,Report Date',"$id,$when") | Set-Content "$dir/b.csv"
        @('Site ID,SiteId,UserCount,AnyoneLinks',"$id,$id,3,2") | Set-Content "$dir/c.csv"
        Set-Content "$dir/d.zip" -Value 'invalid archive'
        $rows = @(Read-Review)
        $rows.Count | Should -Be 6
        $rows.Kind | Select-Object -Unique | Should -Be 'Coverage'
        @($snapshot,$record) | Set-Content "$dir/a.csv"
        $ambiguous = @(Import-SharePointReviewEvidence -Path $dir -TenantId $tenant -Sites @($site,$site))
        $ambiguous.Kind | Should -Not -Contain 'Snapshot'
    }

    It 'preserves two roles and an indirect Visitors grant, excludes OneDrive and never exposes a path' {
        $content = @(
            $detailed
            "$tenant,$id,$web,,$scope,,Web,/sites/team,Read,Everyone except external users,Team Visitors,SharePointGroup,$when"
            "$tenant,$id,$web,$web,$scope,$other,File,/sites/team/private.docx,Read,Everyone,,,$when"
            "$tenant,$id,$web,$web,$scope,$other,File,/sites/team/private.docx,Edit,Everyone,,,$when"
            "$tenant,$other,$web,,$scope,,Web,/personal/private,Read,Everyone,,,$when"
        )
        New-TestArchive -Entries @{'sample.csv'=$content -join [Environment]::NewLine}
        $rows = @(Read-Review)
        $rows.Count | Should -Be 4
        $rows[0].PrincipalType | Should -Be 'EEEU'
        $rows[0].Inheritance | Should -Be 'Indirect'
        $rows[0].ParentName | Should -Be 'Team Visitors'
        $rows[1].Inheritance | Should -Be 'Direct'
        $rows[1].ScopeId | Should -Be $scope
        $rows[2].Role | Should -Be 'Edit'
        $rows[3].Status | Should -Be 'Excluded'
        ($rows | ConvertTo-Json) | Should -Not -Match 'private|/sites/|sample.csv'
    }

    It 'keeps user and group permissions scoped to selected principals without inventing group totals' {
        @('Site ID,Microsoft Entra object ID,Is site shared,Items with direct access count,Report Date',"$id,$other,No,2,$when") | Set-Content "$dir/a.csv"
        @('Site ID,Microsoft Entra object ID,Is site shared,Items with direct access count,Items with indirect access count,Report Date',"$id,$scope,Yes,1,7,$when") | Set-Content "$dir/b.csv"
        $rows = @(Read-Review)
        $rows[0].Kind | Should -Be 'Principal'
        $rows[0].PrincipalType | Should -Be 'Group'
        $rows[0].DirectItems | Should -Be 2
        $rows[0].IndirectItems | Should -BeNullOrEmpty
        $rows[1].PrincipalType | Should -Be 'User'
        $rows[1].IndirectItems | Should -Be 7
        $rows[1].PrincipalId | Should -Be $scope
    }

    It 'matches the site admin CSV to its GUID filename and resource prefix, retaining no paths or user names' {
        @($sharing,'/sites/team/private,File,Edit,A name,abc@example.test,Member,,,','/sites/team-other/private,File,Read,B name,,Guest,,,') | Set-Content "$dir/$id.csv"
        $rows = @(Read-Review)
        $rows[0].Kind | Should -Be 'Grant'
        $rows[0].Role | Should -Be 'Edit'
        $rows[0].ScopeId | Should -Not -BeNullOrEmpty
        $rows[0].Reason | Should -Match 'Anyone'
        $rows[1].Status | Should -Be 'Rejected'
        ($rows | ConvertTo-Json) | Should -Not -Match 'private|A name|abc@'
        Set-Content "$dir/$id.csv" -Value $sharing
        (Read-Review).Status | Should -Be 'Empty'
    }

    It 'rejects unsafe archive names without extracting any files' {
        New-TestArchive -Entries @{'../escaped.csv'=(@($snapshot,$record) -join [Environment]::NewLine)}
        (Read-Review).Status | Should -Be 'Rejected'
        Test-Path (Join-Path $TestDrive 'escaped.csv') | Should -BeFalse
    }

    It 'rejects a concealed-looking 32-hex identifier even when it parses as a GUID' {
        @($snapshot,$record.Replace($id,$id.Replace('-',''))) | Set-Content "$dir/a.csv"
        (Read-Review).Status | Should -Be 'Unmatched'
    }

    It 'rejects non-local input before resolving the path' {
        Mock Get-Item { throw 'unexpected lookup' }
        $row = Import-SharePointReviewEvidence -Path '\\invalid.example\share' -TenantId $tenant -Sites @($site)
        $row.Status | Should -Be 'Rejected'
        Should -Invoke -CommandName Get-Item -Times 0 -Exactly
    }

    It 'does not infer a group assignment from a report with no usable scope or recipient' {
        @($detailed,"$tenant,$id,$web,,$scope,,Web,/sites/team,Read,Unknown,,,$when") | Set-Content "$dir/a.csv"
        (Read-Review).Status | Should -Be 'Rejected'
    }

    It 'excludes conflicting or foreign inventory identities even when the CSV has a valid site GUID' {
        @($snapshot,$record) | Set-Content "$dir/a.csv"
        foreach ($invalid in @(
            @{SiteId=$id; SiteUrl=$url; IdentityStatus='Conflict'}
            @{SiteId=$id; SiteUrl=$url; TenantId=$other}
            @{SiteId=$id; SiteUrl=$url; SiteCollectionId=$other}
            @{SiteId=$id; SiteUrl=$url; IsPersonalSite=$true}
            @{SiteId=$id; SiteUrl=$url; IsDeleted=$true}
            @{SiteId=$id; SiteUrl=$url; IdentityStatus='Concealed'}
            @{SiteId=$id; SiteUrl=$url; IdentityStatus='Unknown'}
        )) {
            (Import-SharePointReviewEvidence -Path $dir -TenantId $tenant -Sites @($invalid)).Status | Should -Be 'Unmatched'
        }
    }

    It 'keeps counts and routes in their own schema, discarding untrusted unrelated columns' {
        @('Site ID,Links created,Report date,AnyoneLinks,Role,Link Scope',"$id,9,$when,800,Edit,anonymous") | Set-Content "$dir/a.csv"
        @('Site ID,Files with sensitivity label,Label name,Report date',"$id,5,=Confidential,$when") | Set-Content "$dir/b.csv"
        @('Site ID,Links created,Report date,WindowDays',"$id,2,$when,31") | Set-Content "$dir/c.csv"
        $rows = @(Read-Review)
        $rows[0].ActivityCount | Should -Be 9
        $rows[0].AnyoneLinks | Should -BeNullOrEmpty
        $rows[0].Role | Should -BeNullOrEmpty
        $rows[1].Status | Should -Be 'Rejected'
        $rows[2].Status | Should -Be 'Rejected'
    }

    It 'requires a tenant and explicit observation for operator policy evidence' {
        @('TenantId,SiteId,ObservedAtUtc,SharingCapability,DefaultLinkType,RestrictedContentDiscovery,RestrictedAccessControl',
          "$tenant,$id,$when,ExternalUserSharingOnly,Direct,True,False",
          "$other,$id,$when,Disabled,Direct,True,False") | Set-Content "$dir/policy.csv"
        $rows = @(Read-Review)
        $rows[0].Kind | Should -Be 'Policy'
        $rows[0].SharingCapability | Should -Be 'ExternalUserSharingOnly'
        $rows[0].RestrictedAccessControl | Should -BeFalse
        $rows[1].Status | Should -Be 'Rejected'
    }
}
