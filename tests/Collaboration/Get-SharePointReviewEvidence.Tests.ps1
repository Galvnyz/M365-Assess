Describe 'Get-SharePointReviewEvidence' {
    BeforeAll {
        function Get-MgContext { }
        function Invoke-MgGraphRequest {
            [CmdletBinding()]
            param($Method, $Uri, $Body, $Headers)
        }
        . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-SharePointReviewEvidence.ps1"
    }

    BeforeEach {
        $script:tenant = '11111111-1111-1111-1111-111111111111'
        $script:site = 'example.sharepoint.com,22222222-2222-2222-2222-222222222222,33333333-3333-3333-3333-333333333333'
        $script:argsForReview = @{ SiteId = @($script:site); TenantId = $script:tenant; LibraryId = @('b!Other') }
        $script:calls = [System.Collections.Generic.List[string]]::new()
        $script:scenario = ''
        $script:page = '/v1.0/drives/b!Other/items/folder1/permissions'
        Mock Get-MgContext { @{ TenantId = $script:tenant; Environment = 'Global'; Account = 'reviewer@example.com' } }
        Mock Start-Sleep { }
        Mock Invoke-MgGraphRequest {
            $script:calls.Add("$Method $Uri")
            if ($Method -ne 'GET' -or $Body -or $Headers) { throw 'unexpected request' }
            $path = ($Uri -split '\?')[0] -replace '^https://graph.microsoft.com', ''
            switch -CaseSensitive ($path) {
                "/v1.0/sites/$script:site" {
                    return @{ id = $script:site; isPersonalSite = $script:scenario -eq 'personal' }
                }
                "/v1.0/sites/$script:site/drives" {
                    return @{value = @(@{id = 'b!Default'}, @{id = 'b!Other'}, @{id = 'b!Other'})}
                }
                '/v1.0/users/44444444-4444-4444-4444-444444444444' {
                    return @{id='44444444-4444-4444-4444-444444444444';userType='Guest';accountEnabled=$true}
                }
                '/v1.0/drives/b!Other/root' { return @{id = 'root1'} }
                '/v1.0/drives/b!Other/items/root1/permissions' {
                    if ($script:scenario -eq 'empty') { return @{value = @()} }
                    if ($script:scenario -eq 'user') {
                        return @{value=@(@{id='grant';roles=@('read');grantedToV2=@{
                            user=@{id='44444444-4444-4444-4444-444444444444'}
                        }})}
                    }
                    if ($script:scenario -eq 'site groups') {
                        return @{value=@(
                            @{id='both';roles=@('owner');grantedToV2=@{
                                sharePointGroup=@{id='b3BhcXVl_opaque';principalId='3';title='Site owners'}
                                siteGroup=@{id='3';displayName='Site owners';loginName='Site owners'}
                            }}
                            @{id='new';roles=@('read');grantedToV2=@{
                                sharePointGroup=@{id='b3RoZXI_opaque';principalId='4';title='Site visitors'}
                            }}
                        )}
                    }
                    if ($script:scenario -eq 'group') {
                        $id = '55555555-5555-5555-5555-555555555555'
                        $claim = "c:0o.c|federateddirectoryclaimprovider|$id"
                        return @{value=@(
                            @{id='all';roles=@('write');grantedToV2=@{group=@{id=$id};siteUser=@{id='6';loginName=$claim}}}
                            @{id='own';roles=@('owner');grantedToV2=@{group=@{id=$id};siteUser=@{id='7';loginName="${claim}_o"}}}
                        )}
                    }
                    return @{value = @(
                        @{id = 'private-permission'; roles = @('read')
                          grantedToV2 = @{siteGroup = @{id = 10; displayName = 'PrivateTitle'}}}
                    )}
                }
                '/v1.0/drives/b!Other/items/root1/children' {
                    if ($script:scenario -eq 'empty') { return @{value = @()} }
                    return @{value = @(
                        @{id = 'folder1'; folder = @{childCount = 900}; name = 'PrivateTitle'}
                        @{id = 'folder1'; folder = @{}}
                        @{id = 'doc1'; file = @{}; name = 'PrivateTitle'}
                        @{id = 'other'; folder = @{}; remoteItem = @{id = 'outside'}}
                    )}
                }
                '/v1.0/drives/b!Other/items/folder1/children' { return @{value = @()} }
                '/v1.0/drives/b!Other/items/doc1/permissions' {
                    return @{value = @(
                        @{id = 'private-link'; roles = @('write'); shareId = 'SecretToken'
                          link = @{scope = 'anonymous'; type = 'edit'; webUrl = 'https://private.invalid/?SecretToken'}
                          expirationDateTime = '2027-04-05T00:00:00Z'}
                    )}
                }
                $script:page {
                    if ($Uri -match 'skiptoken') {
                        if ($script:scenario -eq '403') { throw '403 SecretBody' }
                        if ($script:scenario -eq 'cancel') { throw [OperationCanceledException]::new('SecretBody') }
                        if ($script:scenario -eq '503') { throw '503 SecretBody' }
                        if ($script:scenario -eq 'retry' -and @($script:calls -match 'skiptoken').Count -eq 1) {
                            $ex = [Exception]::new('429 SecretBody')
                            $ex | Add-Member -NotePropertyName Response -NotePropertyValue @{
                                StatusCode = 429; Headers = @{RetryAfter = @{Delta = [timespan]::FromSeconds(3)}}
                            }
                            throw $ex
                        }
                        return @{value = @(
                            @{id = 'other-grant'; roles = @('write'); grantedToV2 = @{user = @{id = 'private-id'; email = 'canary@example.com'}}}
                        )}
                    }
                    $next = "https://graph.microsoft.com$script:page" + '?$skiptoken=SecretPage'
                    if ($script:scenario -eq 'off-host') { $next = $next.Replace('graph.microsoft.com', 'private.invalid') }
                    if ($script:scenario -eq 'off-scope') { $next = $next.Replace('folder1', 'other') }
                    if ($script:scenario -eq 'expand') { $next += '&%24expand=content' }
                    $grant = @{id = 'folder-grant'; roles = @('read'); inheritedFrom = @{id = 'root1'}
                               grantedToV2 = @{siteUser = @{loginName = "c:0-.f|rolemanager|spo-grid-all-users/$script:tenant"}}}
                    return @{value = @($grant, $grant); '@odata.nextLink' = $next}
                }
                default { throw 'unexpected request' }
            }
        }
    }

    It 'reads only explicitly selected library metadata, never site grants, content, other drives or remote items' {
        $rows = @(Get-SharePointReviewEvidence @argsForReview)
        $script:calls.Count | Should -BeGreaterThan 5
        @($script:calls -notmatch '^GET /v1.0/').Count | Should -Be 0
        @($script:calls -match '/(content|shares|getAllSites)|/sites/[^/]+/permissions|b!Default|/doc1/|/other/').Count | Should -Be 0
        @($rows | Where-Object Kind -EQ Grant).Count | Should -Be 3
        $root = $rows | Where-Object PrincipalType -EQ SharePointGroup
        $root.Inheritance | Should -Be 'Unknown'
        $root.SiteId | Should -Be $script:site
        $root.WebId | Should -Be ($script:site -split ',')[2]
        $root.LibraryId | Should -BeExactly 'b!Other'
        $folder = $rows | Where-Object PrincipalType -EQ EEEU
        $folder.Inheritance | Should -Be 'Inherited'
        $folder.ScopeType | Should -Be 'Folder'
        $folder.Role | Should -Be 'read'
        $folder.ScopeId | Should -Not -BeNullOrEmpty
        $lib = $rows | Where-Object { $_.Kind -eq 'Coverage' -and $_.ScopeType -eq 'Library' }
        $lib.Inspected | Should -Be 2
        $lib.Skipped | Should -Be 2
        ($rows | Where-Object ScopeType -EQ Site).Inspected | Should -Be 2
    }

    It 'classifies opt-in file links, discarding names, arbitrary identifiers, URLs, tokens and HTTP details' {
        $rows = @(Get-SharePointReviewEvidence @argsForReview -IncludeFiles -Verbose 4>&1 3>&1)
        $grant = $rows | Where-Object PrincipalType -EQ Link
        $grant.LinkScope | Should -Be 'anonymous'
        $grant.LinkType | Should -Be 'edit'
        $grant.ExpiresUtc | Should -Match '^2027-04-05'
        $grant.ScopeType | Should -Be 'File'
        ($rows | ConvertTo-Json -Depth 6) | Should -Not -Match 'private|Secret|canary|@example|https:|doc1|folder1'
    }

    It 'keeps the owners of a Microsoft 365 group apart from its members' {
        . "$PSScriptRoot/../../src/M365-Assess/Collaboration/SharePointReviewGraph.ps1"
        $script:scenario = 'group'
        $context = @{Subjects=@{};Sites=@{};Clock=[Diagnostics.Stopwatch]::StartNew();Budget=@{Requests=0;Items=0;Stop=''}}
        $rows = @(Get-SharePointReviewEvidence @argsForReview -AccessContext $context | Where-Object ScopeType -EQ Library | Where-Object Kind -EQ Grant)
        $rows.Count | Should -Be 2
        $rows.PrincipalType | Should -Be @('Group','Group')
        $all = $rows | Where-Object Role -EQ write
        $own = $rows | Where-Object Role -EQ owner
        $own.SubjectKey | Should -Not -Be $all.SubjectKey
        # A saved baseline identifies the grant by this value.
        $own.PrincipalId | Should -Be $all.PrincipalId
        $all.SubjectKey | Should -Be (Get-ReviewSubjectKey $script:tenant $script:site 'Group' '55555555-5555-5555-5555-555555555555')
        @($context.Subjects.Values | Where-Object Key -EQ $own.SubjectKey).Type | Should -Be 'GroupOwners'
        @($context.Subjects.Values | Where-Object Key -EQ $all.SubjectKey).Type | Should -Be 'Group'
    }

    It 'identifies a SharePoint group by its number in the site, as rosters do' {
        . "$PSScriptRoot/../../src/M365-Assess/Collaboration/SharePointReviewGraph.ps1"
        $script:scenario = 'site groups'
        $context = @{Subjects=@{};Sites=@{};Clock=[Diagnostics.Stopwatch]::StartNew();Budget=@{Requests=0;Items=0;Stop=''}}
        $rows = @(Get-SharePointReviewEvidence @argsForReview -AccessContext $context | Where-Object ScopeType -EQ Library | Where-Object Kind -EQ Grant)
        $rows.PrincipalType | Should -Be @('SharePointGroup','SharePointGroup')
        ($rows | Where-Object Role -EQ owner).SubjectKey | Should -Be (Get-ReviewSubjectKey $script:tenant $script:site 'SharePointGroup' '3')
        ($rows | Where-Object Role -EQ read).SubjectKey | Should -Be (Get-ReviewSubjectKey $script:tenant $script:site 'SharePointGroup' '4')
        @($context.Subjects.Values | Where-Object Id -In '3','4').Type | Should -Be @('SharePointGroup','SharePointGroup')
        ($rows | ConvertTo-Json) | Should -Not -Match 'opaque|Site owners|Site visitors'
    }

    It 'cannot report absence even for a successful empty permission response' {
        $script:scenario = 'empty'
        $rows = @(Get-SharePointReviewEvidence @argsForReview)
        $rows.Count | Should -Be 2
        $rows.Status | Should -Be @('CallerLimited', 'CallerLimited')
        $rows[0].NextStep | Should -Not -BeNullOrEmpty
    }

    It 'distinguishes a rejected <reason> from site identity failures' -ForEach @(
        @{reason='DriveListInvalid'}, @{reason='DriveIdInvalid'}
    ) {
        $script:scenario = $reason
        Mock Invoke-MgGraphRequest {
            if ($script:scenario -eq 'DriveListInvalid') { return @{value='private-response'} }
            return @{value=@(@{id='bad/private-response'})}
        } -ParameterFilter { $Uri.Split('?')[0] -eq "/v1.0/sites/$script:site/drives" }
        $rows = @(Get-SharePointReviewEvidence @argsForReview)
        $rows.Status | Should -Be Failed
        $rows.Reason | Should -Be $reason
        $rows.NextStep | Should -Match 'drive listing'
        ($rows | ConvertTo-Json -Depth 5) | Should -Not -Match 'private-response'
    }

    It 'validates tenant, composite IDs and opaque library selectors before contact' {
        { Get-SharePointReviewEvidence -TenantId $script:tenant -SiteId "$script:site/../other" } | Should -Throw
        { Get-SharePointReviewEvidence -TenantId $script:tenant -SiteId $script:site -LibraryId '../other' } | Should -Throw
        { Get-SharePointReviewEvidence -TenantId ([guid]::NewGuid()) -SiteId $script:site } | Should -Throw
        $script:calls.Count | Should -Be 0
    }

    It 'skips personal sites and libraries absent from the site' {
        $script:scenario = 'personal'
        $personal = @(Get-SharePointReviewEvidence @argsForReview)
        $personal[0].Status | Should -Be Skipped
        $script:scenario = ''
        $script:argsForReview.LibraryId = @('b!OTHER')
        $rows = @(Get-SharePointReviewEvidence @argsForReview)
        ($rows | Where-Object ScopeType -EQ Site).Skipped | Should -BeGreaterThan 0
        @($script:calls -match '/drives/').Count | Should -Be 0
    }

    It 'retains page one on <scenario>, refuses unsafe continuation and reports a partial review' -ForEach @(
        @{scenario = 'off-host'}, @{scenario = 'off-scope'}, @{scenario = 'expand'}, @{scenario = '403'}, @{scenario = '503'}, @{scenario = 'cancel'}
    ) {
        $script:scenario = $scenario
        $rows = @(Get-SharePointReviewEvidence @argsForReview -Verbose 4>&1 3>&1)
        @($rows | Where-Object PrincipalType -EQ EEEU).Count | Should -Be 1
        ($rows | Where-Object ScopeType -EQ Site).Failed | Should -BeGreaterThan 0
        @($script:calls -match 'private.invalid|/other/|expand').Count | Should -Be 0
        ($rows | ConvertTo-Json -Depth 5) | Should -Not -Match 'Secret|private'
    }

    It 'honors Retry-After while charging retries to the request budget' {
        $script:scenario = 'retry'
        $rows = @(Get-SharePointReviewEvidence @argsForReview)
        Should -Invoke Start-Sleep -Times 1 -Exactly -ParameterFilter { $Seconds -ge 3 }
        @($rows | Where-Object PrincipalType -EQ User).Count | Should -Be 1
        $script:calls.Clear()
        $capped = @(Get-SharePointReviewEvidence @argsForReview -MaxSeconds 1)
        ($capped | Where-Object ScopeType -EQ Site).Capped | Should -BeGreaterThan 0
        Should -Invoke Start-Sleep -Times 1 -Exactly
    }

    It 'allows independent account evidence after the item cap while keeping the total request limit' {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/Invoke-SharePointReview.ps1"
        $script:scenario = 'user'
        $summary = [Collections.Generic.List[pscustomobject]]::new()
        $settings = @{AssessmentFolder=$TestDrive;SummaryResults=$summary;MaxItems=1;ResolveAccess=$true}
        Invoke-SharePointReview @argsForReview @settings -WarningAction SilentlyContinue
        $rows = @(Import-Csv "$TestDrive/31b-SharePoint-Review.csv")
        $rows.Status | Should -Contain Capped
        $rows.Kind | Should -Contain Person
        ($rows | Where-Object Kind -EQ Person).PrincipalType | Should -Be Guest
        $summary[-1].Status | Should -Be Partial
        $script:calls.Clear()
        Invoke-SharePointReview @argsForReview @settings -MaxRequests 4 -WarningAction SilentlyContinue
        $script:calls.Count | Should -Be 4
        $script:calls -match '/users/' | Should -BeNullOrEmpty
    }

    It 'stops at the request limit and item limit' {
        $rows = @(Get-SharePointReviewEvidence @argsForReview -MaxRequests 3)
        $script:calls.Count | Should -Be 3
        ($rows | Where-Object ScopeType -EQ Site).Capped | Should -BeGreaterThan 0
        $rows = @(Get-SharePointReviewEvidence @argsForReview -MaxItems 1)
        ($rows | Where-Object ScopeType -EQ Site).Inspected | Should -Be 1
        ($rows | Where-Object ScopeType -EQ Site).Capped | Should -BeGreaterThan 0
    }

    It 'resumes an interrupted scope without duplicating reached grants or trusting cross-scope state' {
        $state = @{}
        $script:scenario = 'cancel'
        $first = @(Get-SharePointReviewEvidence @argsForReview -ResumeState $state)
        ($first | Where-Object ScopeType -EQ Site).Failed | Should -BeGreaterThan 0
        $script:scenario = ''
        $script:calls.Clear()
        $resumed = @(Get-SharePointReviewEvidence @argsForReview -ResumeState $state)
        @($resumed | Where-Object Kind -EQ Grant).Count | Should -Be 3
        @($script:calls -match '/root1/permissions').Count | Should -Be 0
        ($state | ConvertTo-Json -Depth 6) | Should -Not -Match 'Secret|private|@example|https:'
        { Get-SharePointReviewEvidence @argsForReview -IncludeFiles -ResumeState $state } | Should -Throw
    }

    It 'makes progress on wide folders when the same small item budget is reused' {
        $state = @{}
        for ($pass = 1; $pass -le 4; $pass++) {
            $rows = @(Get-SharePointReviewEvidence @argsForReview -MaxItems 1 -ResumeState $state)
        }
        $summary = $rows | Where-Object ScopeType -EQ Site
        $summary.Inspected | Should -Be 2
        $summary.Skipped | Should -Be 2
        $summary.Capped | Should -Be 0
        @($rows | Where-Object Kind -EQ Grant).Count | Should -Be 3
    }

    It 'binds a checkpoint to the Graph caller and rejects a tenant change' {
        $state = @{}
        $null = @(Get-SharePointReviewEvidence @argsForReview -ResumeState $state)
        $script:calls.Clear()
        Mock Get-MgContext { @{ TenantId = $script:tenant; Environment = 'Global'; Account = 'another@example.com' } }
        { Get-SharePointReviewEvidence @argsForReview -ResumeState $state } | Should -Throw
        $script:tenant = [guid]::NewGuid().ToString()
        $script:argsForReview.TenantId = $script:tenant
        { Get-SharePointReviewEvidence @argsForReview -ResumeState $state } | Should -Throw
        $script:calls.Count | Should -Be 0
    }

    Context 'items that only inherit' {
        BeforeEach {
            $script:argsForReview.SkipInherited = $true
            $script:argsForReview.IncludeFiles = $true
            $script:marked = $true
            $script:delta = 'ok'
            $script:reads = [System.Collections.Generic.List[string]]::new()
            Mock Invoke-MgGraphRequest {
                $script:reads.Add($Uri)
                if ($Headers.Prefer -ne 'hierarchicalsharing') { throw 'missing preference' }
                if ($script:delta -eq '403') { throw '403 SecretBody' }
                $next = 'https://graph.microsoft.com/v1.0/drives/b!Other/root/delta?$select=id,folder,file,remoteItem,shared,deleted&$top=1000&token=SecretPage'
                if ($script:delta -eq 'off-host') { $next = $next.Replace('graph.microsoft.com', 'private.invalid') }
                $mark = { param($Item) if ($script:marked) { $Item.shared = @{} }; $Item }
                if ($Uri -notmatch 'token=') {
                    return @{value = @((& $mark @{id = 'root1'; folder = @{}}), @{id = 'folder1'; folder = @{}}, @{id = 'plain'; file = @{}})
                             '@odata.nextLink' = $next}
                }
                return @{value = @((& $mark @{id = 'root1'; folder = @{}}), @{id = 'folder1'; folder = @{}}, (& $mark @{id = 'doc1'; file = @{}}), @{id = 'plain2'; file = @{}}
                        @{id = 'gone'; deleted = @{}}); '@odata.deltaLink' = 'https://private.invalid/SecretToken'}
            } -ParameterFilter { $Uri -like '*/root/delta*' }
        }

        It 'reads the library and marked items only, and counts the rest' {
            $rows = @(Get-SharePointReviewEvidence @argsForReview)
            $script:reads.Count | Should -Be 2
            @($script:calls -match '/permissions').Count | Should -Be 2
            $script:calls -match '/children|/folder1/' | Should -BeNullOrEmpty
            @($rows | Where-Object PrincipalType -EQ Link).Count | Should -Be 1
            $lib = $rows | Where-Object { $_.Kind -eq 'Coverage' -and $_.ScopeType -eq 'Library' }
            $lib.Inspected | Should -Be 2
            $lib.Skipped | Should -Be 3
            $lib.Status | Should -Be CallerLimited
            $rows.Where({ $_.Kind -eq 'Coverage' }).Reason | Should -Be @('InheritedItemsNotRead', 'InheritedItemsNotRead')
            $lib.NextStep | Should -Match 'SharePointSkipInherited'
            ($rows | ConvertTo-Json -Depth 6) | Should -Not -Match 'Secret|private'
        }

        It 'reads every item when <name>' -ForEach @(
            @{ name = 'Graph marks nothing'; marked = $false; delta = 'ok' }
            @{ name = 'the listing is refused'; marked = $true; delta = '403' }
            @{ name = 'the next page is on another host'; marked = $true; delta = 'off-host' }
        ) {
            $script:marked = $marked
            $script:delta = $delta
            $rows = @(Get-SharePointReviewEvidence @argsForReview)
            @($script:calls -match '/root1/permissions').Count | Should -Be 1
            @($script:calls -match '/folder1/permissions').Count | Should -BeGreaterThan 0
            $lib = $rows | Where-Object { $_.Kind -eq 'Coverage' -and $_.ScopeType -eq 'Library' }
            $lib.Inspected | Should -Be 3
            $lib.Skipped | Should -Be 1
            $lib.Failed | Should -Be 0
            $script:reads -match 'private.invalid' | Should -BeNullOrEmpty
        }

        It 'keeps marked items found before a limit' {
            $rows = @(Get-SharePointReviewEvidence @argsForReview -MaxItems 1)
            @($rows | Where-Object Kind -EQ Grant).Count | Should -Be 1
            ($rows | Where-Object ScopeType -EQ Site).Capped | Should -Be 1
        }

        It 'keeps the comparison scope of runs without the switch' {
            $with = @(Get-SharePointReviewEvidence @argsForReview)[-1].Filters
            $script:argsForReview.Remove('SkipInherited')
            $without = @(Get-SharePointReviewEvidence @argsForReview)[-1].Filters
            $with | Should -Not -Be $without
            $script:argsForReview.SkipInherited = $false
            @(Get-SharePointReviewEvidence @argsForReview)[-1].Filters | Should -Be $without
        }
    }

    It 'marks an entry as inherited when Graph names no parent' {
        Mock Invoke-MgGraphRequest {
            @{value = @(@{id = 'grant'; roles = @('read'); inheritedFrom = @{}; grantedToV2 = @{siteGroup = @{id = 10}}})}
        } -ParameterFilter { $Uri -like '*/folder1/permissions*' }
        $row = @(Get-SharePointReviewEvidence @argsForReview) | Where-Object { $_.Kind -eq 'Grant' -and $_.ScopeType -eq 'Folder' }
        $row.Inheritance | Should -Be 'Inherited'
        $row.ParentScopeId | Should -BeNullOrEmpty
    }

    Context 'URL selection' {
        BeforeEach {
            $script:url = 'https://example.sharepoint.com/teams/Project Atlas'
            $script:lookup = @{
                id = $script:site
                webUrl = $script:url
                isPersonalSite = $false
                sharepointIds = @{
                    tenantId = $script:tenant
                    siteId = $script:site.Split(',')[1]
                    webId = $script:site.Split(',')[2]
                }
            }
            Mock Invoke-MgGraphRequest {
                $script:calls.Add("$Method $Uri")
                if ($Uri -like '*/sites/Denied*') { throw '403 PrivateResponse' }
                $script:lookup
            } -ParameterFilter { $Uri -match '^/v1\.0/sites/example\.sharepoint\.com[:?]' }
        }

        It 'resolves a path once, reuses site metadata, and uses the same checkpoint as its Graph ID' {
            $state = @{}
            $urls = @($script:url, 'https://EXAMPLE.sharepoint.com:443/teams/Project%20Atlas/')
            $params = @{ TenantId = $script:tenant; SiteUrl = $urls; LibraryId = 'b!Other'; ResumeState = $state }
            $rows = @(Get-SharePointReviewEvidence @params)
            $script:calls[0] | Should -BeExactly 'GET /v1.0/sites/example.sharepoint.com:/teams/Project%20Atlas?$select=id,isPersonalSite,webUrl,sharepointIds'
            @($script:calls -like '*/v1.0/sites/*').Count | Should -Be 2
            @($rows | Where-Object Kind -EQ Grant).Count | Should -Be 3
            $script:calls.Clear()
            $again = @(Get-SharePointReviewEvidence @argsForReview -ResumeState $state)
            $again[0].Filters | Should -Be $rows[0].Filters
            @($script:calls -like '*/permissions*').Count | Should -Be 0
            ($state | ConvertTo-Json -Depth 8) | Should -Not -Match 'Project|Atlas|https:'
        }

        It 'binds root discovery to the supplied host and deduplicates mixed inputs' {
            $script:lookup.webUrl = 'https://example.sharepoint.com'
            $rows = @(Get-SharePointReviewEvidence @argsForReview -SiteUrl 'https://example.sharepoint.com/')
            $script:calls[0] | Should -BeExactly 'GET /v1.0/sites/example.sharepoint.com?$select=id,isPersonalSite,webUrl,sharepointIds'
            @($script:calls -like '*/v1.0/sites/*').Count | Should -Be 2
            @($rows | Where-Object ScopeType -EQ Site).Count | Should -Be 1
        }

        It 'counts URL resolution toward the shared request limit' {
            $rows = @(Get-SharePointReviewEvidence -TenantId $script:tenant -SiteUrl $script:url -MaxRequests 1)
            $script:calls.Count | Should -Be 1
            $rows.Status | Should -Be Capped
            $rows.Reason | Should -Be RequestLimit
        }

        It 'retains verified peers when one address is denied and omits supplied paths and response bodies' {
            $urls = @('https://example.sharepoint.com/sites/Denied', $script:url)
            $rows = @(Get-SharePointReviewEvidence -TenantId $script:tenant -SiteUrl $urls -LibraryId 'b!Other' -Verbose 4>&1 3>&1)
            @($rows | Where-Object Status -EQ Failed).Count | Should -Be 1
            @($rows | Where-Object Kind -EQ Grant).Count | Should -Be 3
            ($rows | ConvertTo-Json -Depth 6) | Should -Not -Match 'PrivateResponse|/sites/Denied|Project|Atlas|https:'
        }

        It 'accepts an omitted flag only with a safe URL and matching identities for <mode>' -ForEach @(
            @{mode='URL'}, @{mode='ID'}, @{mode='discovered ID'}
        ) {
            $script:lookup.Remove('isPersonalSite')
            $options = @{ TenantId = $script:tenant; LibraryId = 'b!Other' }
            if ($mode -eq 'URL') { $options.SiteUrl = $script:url }
            else {
                $options.SiteId = $script:site
                if ($mode -eq 'discovered ID') {
                    $options.ExpectedSiteUrls = @{ $script:site = 'https://EXAMPLE.sharepoint.com/teams/Project%20Atlas/' }
                }
                Mock Invoke-MgGraphRequest {
                    $script:calls.Add("$Method $Uri")
                    [pscustomobject]$script:lookup
                } -ParameterFilter { $Uri.Split('?')[0] -eq "/v1.0/sites/$script:site" }
            }
            $rows = @(Get-SharePointReviewEvidence @options)
            $script:calls[0] | Should -Match '\?\$select=id,isPersonalSite,webUrl,sharepointIds$'
            @($script:calls -like '*/v1.0/sites/*').Count | Should -Be 2
            ($rows | Where-Object ScopeType -EQ Site).Inspected | Should -Be 2
            @($rows | Where-Object Kind -EQ Grant).Count | Should -Be 3
            ($rows | ConvertTo-Json -Depth 5) | Should -Not -Match 'Project|Atlas|https:'
        }

        It 'refuses an unverified composite site before drive reads for <case>' -ForEach @(
            @{case='missing tenant'}, @{case='missing collection'}, @{case='missing web'},
            @{case='wrong tenant'}, @{case='wrong collection'}, @{case='wrong web'},
            @{case='no URL'}, @{case='personal path'}, @{case='personal host'}, @{case='wrong host'},
            @{case='empty collection'}, @{case='invalid ID'}, @{case='array'}, @{case='null flag'}, @{case='string flag'}
        ) {
            $script:lookup.Remove('isPersonalSite')
            $ids = $script:lookup.sharepointIds
            switch ($case) {
                'missing tenant' { $ids.Remove('tenantId') }
                'missing collection' { $ids.Remove('siteId') }
                'missing web' { $ids.Remove('webId') }
                'wrong tenant' { $ids.tenantId = $ids.siteId }
                'wrong collection' { $ids.siteId = $ids.webId }
                'wrong web' { $ids.webId = $ids.siteId }
                'array' { $ids.tenantId = @($script:tenant) }
                'no URL' { $script:lookup.Remove('webUrl') }
                'personal path' { $script:lookup.webUrl = 'https://example.sharepoint.com/%70ersonal/private' }
                'personal host' {
                    $script:lookup.webUrl = 'https://example-my.sharepoint.com'
                    $script:argsForReview.SiteId = $script:lookup.id = $script:site.Replace('example.', 'example-my.')
                }
                'wrong host' { $script:lookup.webUrl = 'https://other.sharepoint.com/teams/Project' }
                'empty collection' {
                    $script:argsForReview.SiteId = $script:lookup.id = $script:site.Replace($ids.siteId,[guid]::Empty.ToString())
                    $ids.siteId = [guid]::Empty.ToString()
                }
                'invalid ID' { $script:lookup.id = $script:site.Replace($ids.siteId,$ids.webId) }
                'null flag' { $script:lookup.isPersonalSite = $null }
                'string flag' { $script:lookup.isPersonalSite = 'false' }
            }
            Mock Invoke-MgGraphRequest {
                $script:calls.Add("$Method $Uri")
                $script:lookup
            } -ParameterFilter { $Uri -match '^/v1\.0/sites/[^/?]+\?' }
            $rows = @(Get-SharePointReviewEvidence @argsForReview)
            $rows.Status | Should -Be Failed
            $rows.Reason | Should -Match '^Site(IdMismatch|AddressMismatch|IdentityIncomplete|FlagInvalid)$'
            $script:calls.Count | Should -Be 1
            ($rows | ConvertTo-Json -Depth 5) | Should -Not -Match 'Project|Atlas|private|https:'
        }

        It 'stops before drive reads on an unverified <Case> result' -ForEach @(
            @{Case='collection'}, @{Case='tenant'}, @{Case='web'}, @{Case='path'},
            @{Case='host'}, @{Case='personal'}, @{Case='missing flag and IDs'}, @{Case='empty GUID'}
        ) {
            switch ($Case) {
                'collection' { $script:lookup.sharepointIds.siteId = $script:tenant }
                'tenant' { $script:lookup.sharepointIds.tenantId = $script:lookup.sharepointIds.siteId }
                'web' { $script:lookup.sharepointIds.webId = $script:tenant }
                'path' { $script:lookup.webUrl += '/Moved' }
                'host' { $script:lookup.id = $script:site.Replace('example','other') }
                'personal' { $script:lookup.isPersonalSite = $true }
                'missing flag and IDs' { $script:lookup.Remove('isPersonalSite'); $script:lookup.Remove('sharepointIds') }
                'empty GUID' { $script:lookup.id = $script:site.Replace($script:lookup.sharepointIds.webId,[guid]::Empty.ToString()) }
            }
            $rows = @(Get-SharePointReviewEvidence -TenantId $script:tenant -SiteUrl $script:url)
            $rows.Status | Should -Be Failed
            $script:calls.Count | Should -Be 1
        }

        It 'rejects unsafe or out-of-scope addresses and more than 25 combined inputs before any request' {
            $bad = @(
                'http://example.sharepoint.com','https://example.sharepoint.com.evil.org',
                'https://example.sharepoint.com@evil.org','https://example.sharepoint.com:444',
                'https://example-my.sharepoint.com','https://example-admin.sharepoint.com',
                'https://example.sharepoint.com/personal/name','https://example.sharepoint.com/sites/a?share=1',
                'https://example.sharepoint.com/sites/a#id','https://example.sharepoint.com/sites/%2e%2e/a',
                'https://example.sharepoint.com/sites/../a','https://example.sharepoint.com/sites/a%2fb',
                'https://example.sharepoint.com/sites/a%5cb','https://example.sharepoint.com/sites/%252e%252e',
                'https://example.sharepoint.com//sites/a','https://example.sharepoint.com/:w:/r/sites/a',
                'https://example.sharepoint.com/sites/a/SitePages/Home.aspx'
            )
            foreach ($url in $bad) {
                { Get-SharePointReviewEvidence -TenantId $script:tenant -SiteUrl @($script:url, $url) } | Should -Throw '*site URL*'
            }
            { Get-SharePointReviewEvidence @argsForReview -SiteUrl (@($script:url) * 25) } | Should -Throw '*25*'
            $script:calls.Count | Should -Be 0
        }
    }
}
