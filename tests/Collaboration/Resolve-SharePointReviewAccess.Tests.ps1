Describe 'SharePoint group and owner verification' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Resolve-SharePointReviewAccess.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Collaboration/SharePointReviewGraph.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Collaboration/Get-SharePointSiteReview.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/Invoke-SharePointReview.ps1"
        function Get-MgContext { }
        function Invoke-MgGraphRequest { [CmdletBinding()]param($Uri,$Method) }
        function Get-SPOSite { [CmdletBinding()]param($Identity) }
        function Get-SPOUser { [CmdletBinding()]param($Site,$Group,$Limit) }
        function Get-SPOSiteGroup { [CmdletBinding()]param($Site,$Limit) }
        $script:tenant = '11111111-1111-1111-1111-111111111111'
        $script:site = '22222222-2222-2222-2222-222222222222'
        $script:web = '33333333-3333-3333-3333-333333333333'
        $script:team = '44444444-4444-4444-4444-444444444444'
        $script:inner = '55555555-5555-5555-5555-555555555555'
        $script:person = '66666666-6666-6666-6666-666666666666'
        $script:composite = "example.sharepoint.com,$site,$web"
        $script:address = 'https://example.sharepoint.com/sites/review'
    }
    BeforeEach {
        $script:requests = [Collections.Generic.List[string]]::new()
        $script:scenario = ''
        $ctx = @{
            Subjects = @{ root = @{ SiteId = $site; Id = $team; Type = 'Group' } }
            Budget = @{ Requests = 0; Items = 0; Stop = '' }; Clock = [Diagnostics.Stopwatch]::StartNew()
            Sites = @{ $composite = @{ id = $composite; webUrl = $address; isPersonalSite = $false } }
            Admins = @{}; Primary = @{}
        }
        $row = @{ TenantId = $tenant; SiteId = $site; GroupId = $team; IdentityStatus = 'Verified' }
        $script:params = @{ AccessContext = $ctx; TenantId = $tenant; Sites = @($row) }
        Mock Get-MgContext { @{ TenantId = $script:tenant; Environment = 'Global' } }
        Mock Invoke-MgGraphRequest {
            if ($Method -ne 'GET') { throw 'Expected GET' }
            $script:requests.Add($Uri)
            $groupType = '#microsoft.graph.group'
            $account = @{ '@odata.type' = '#microsoft.graph.user'; id = $script:person; userType = 'Guest'; accountEnabled = $true }
            switch (($Uri -split '\?')[0]) {
                "/v1.0/groups/$script:team" { return @{ id = $script:team; groupTypes = @('Unified'); displayName = 'Team Alpha' } }
                "/v1.0/groups/$script:inner" { return @{
                    id = $script:inner; groupTypes = @('DynamicMembership')
                    visibility = if ($script:scenario -eq 'hidden') { 'HiddenMembership' } else { 'Private' }
                } }
                "/v1.0/groups/$script:team/sites/root" {
                    return @{ id = if ($script:scenario -eq 'wrong') { $script:inner } else { $script:composite } }
                }
                "/v1.0/groups/$script:team/owners" {
                    if ($script:scenario -eq 'empty') { return @{value = @()} }
                    if ($script:scenario -eq 'denied') { throw '403 secret-tenant-response' }
                    if ($script:scenario -eq 'disabled') { $account.accountEnabled = $false }
                    if ($script:scenario -eq 'limited') { $account.Remove('accountEnabled') }
                    $account.displayName = 'Account owner'
                    return @{value = @($account,$account)}
                }
                "/v1.0/groups/$script:team/members" {
                    if ($Uri -match 'skiptoken') {
                        if ($script:scenario -eq 'page') { throw '403 hidden-body' }
                        return @{value = @($account)}
                    }
                    return @{value = @(@{'@odata.type' = $groupType;id = $script:inner})
                        '@odata.nextLink' = "https://graph.microsoft.com/v1.0/groups/$script:team/members" + '?$skiptoken=private-token'}
                }
                "/v1.0/groups/$script:inner/members" { return @{ value = @(@{'@odata.type' = $groupType;id = $script:team},$account) } }
                '/v1.0/users/owner%40example.invalid' {
                    $account.userPrincipalName = 'owner@example.invalid'
                    return $account
                }
                default { throw '403 unknown request' }
            }
        }
    }

    It 'retains distinct nested edges and overlap without traversing a cycle twice' {
        $result = @(Resolve-SharePointReviewAccess @params)
        @($result | Where-Object Kind -EQ Member).Count | Should -Be 4
        $result.GroupKind | Should -Contain 'DynamicGroup'
        $owner = $result | Where-Object Kind -EQ Owner
        $owner.PrincipalLabel | Should -Be 'Account owner'
        @($result | Where-Object { $_.Kind -eq 'Member' -and $_.SubjectKey -eq $owner.SubjectKey }).Count | Should -Be 2
        ($result | Where-Object Kind -EQ OwnerRoster).ExpectedCount | Should -Be 1
        @($requests | Where-Object { $_ -match "/$inner/members" }).Count | Should -Be 1
        ($result | ConvertTo-Json) | Should -Not -Match "$person|private-token|secret-tenant-response"
        Should -Invoke Invoke-MgGraphRequest -Times 0 -Exactly -ParameterFilter { $Method -ne 'GET' }
    }

    It 'expands an owner grant of a group to its owners, never to every member' {
        $ctx.Subjects.owners = @{ SiteId = $site; Id = $team; Type = 'GroupOwners' }
        $key = Get-ReviewSubjectKey $tenant $site 'GroupOwners' $team
        $result = @(Resolve-SharePointReviewAccess @params)
        $roster = $result | Where-Object { $_.Kind -eq 'GroupRoster' -and $_.GroupKey -eq $key }
        $roster.RosterStatus | Should -Be Complete
        $roster.ExpectedCount | Should -Be 1
        $roster.GroupLabel | Should -Be 'Team Alpha owners'
        $people = @($result | Where-Object { $_.Kind -eq 'Member' -and $_.GroupKey -eq $key })
        $people.PrincipalType | Should -Be @('Guest')
        @($people.Filters) + $roster.Filters | Should -Be @('GroupOwners','GroupOwners')
        # The grant to all members still expands to the members and the nested group.
        $all = Get-ReviewSubjectKey $tenant $site 'Group' $team
        @($result | Where-Object { $_.Kind -eq 'Member' -and $_.GroupKey -eq $all }).Count | Should -Be 2
    }

    It 'reads the owner claim inside a SharePoint group as the group owners' {
        $claim = "c:0o.c|federateddirectoryclaimprovider|$team"
        $ctx.Subjects = @{ local = @{ SiteId=$site; Id='3'; Type='SharePointGroup'; Key='local'; Label='Site owners'; Members=@("${claim}_o") } }
        $result = @(Resolve-SharePointReviewAccess @params)
        $edge = $result | Where-Object { $_.Kind -eq 'Member' -and $_.GroupKey -eq 'local' }
        $edge.SubjectKey | Should -Be (Get-ReviewSubjectKey $tenant $site 'GroupOwners' $team)
        ($result | Where-Object { $_.Kind -eq 'GroupRoster' -and $_.GroupKey -eq 'local' }).RosterStatus | Should -Be Complete
        $requests -match "/$team/members" | Should -BeNullOrEmpty
    }

    It 'treats <Case> ownership evidence honestly' -ForEach @(
        @{Case='denied';State='Partial'},@{Case='empty';State='Complete'},@{Case='limited';State='Partial'}
        @{Case='wrong';State='Partial'},@{Case='disabled';State='Complete'}
    ) {
        $script:scenario = $Case
        $result = @(Resolve-SharePointReviewAccess @params)
        $roster = $result | Where-Object Kind -EQ OwnerRoster
        $roster.RosterStatus | Should -Be $State
        if ($Case -eq 'disabled') { ($result | Where-Object Kind -EQ Owner).AccountState | Should -Be Disabled }
        if ($Case -eq 'wrong') { $requests -match '/owners' | Should -BeNullOrEmpty }
        if ($Case -eq 'empty') { $roster.ExpectedCount | Should -Be 0 }
    }

    It 'keeps successful pages on failure and never forces hidden membership' {
        $script:scenario = 'page'
        $result = @(Resolve-SharePointReviewAccess @params)
        $result.RosterStatus | Should -Contain Denied
        $result.PrincipalType | Should -Contain Group
        $script:scenario = 'hidden'
        $requests.Clear()
        $result = @(Resolve-SharePointReviewAccess @params)
        $result.RosterStatus | Should -Contain Hidden
        $requests -match "/$inner/members" | Should -BeNullOrEmpty
    }

    It 'does not borrow parent Team owners or accept foreign or concealed inventory' {
        $row.SiteType = 'TEAMCHANNEL#1'
        $result = @(Resolve-SharePointReviewAccess @params)
        $result.Kind | Should -Not -Contain Owner
        $requests -match '/owners' | Should -BeNullOrEmpty
        $row.TenantId = $person
        $requests.Clear()
        (Resolve-SharePointReviewAccess @params).Kind | Should -Be Coverage
        $requests.Count | Should -Be 0
        $row.TenantId = $tenant
        $row.IdentityStatus = 'Concealed'
        (Resolve-SharePointReviewAccess @params).Kind | Should -Be Coverage
        $requests.Count | Should -Be 0
    }

    It 'honors existing request consumption, membership depth and the edge budget' {
        $result = @(Resolve-SharePointReviewAccess @params -MaxDepth 1)
        $result.RosterStatus | Should -Contain Capped
        $requests -match "/$inner/members" | Should -BeNullOrEmpty
        $result = @(Resolve-SharePointReviewAccess @params -MaxEdges 1)
        @($result | Where-Object Kind -EQ Member).Count | Should -Be 1
        $requests.Clear()
        $ctx.Budget.Requests = 9
        $result = @(Resolve-SharePointReviewAccess @params -MaxRequests 10)
        $requests.Count | Should -Be 1
        $result.Status | Should -Contain Capped
    }

    It 'reads policy and site groups when the personal-site flag is <mode>' -ForEach @(
        @{mode='false'}, @{mode='omitted'}
    ) {
        if ($mode -eq 'omitted') {
            $ctx.Sites[$composite].Remove('isPersonalSite')
            $ctx.Sites[$composite].sharepointIds = @{tenantId=$tenant;siteId=$site;webId=$web}
        }
        Mock Get-SPOSite { @{Url=$script:address; SiteId=$script:site; SharingCapability='Disabled'; GroupId=$script:team; Owner='owner@example.invalid'} }
        Mock Get-SPOUser { @{ LoginName='owner@example.invalid';IsSiteAdmin=$true } }
        Mock Get-SPOSiteGroup { @{ Title='Visitors'; Id=12 } }
        $ctx.Subjects.local = @{ SiteId = $composite; Id='12'; Type='SharePointGroup'; Key='local' }
        $rows = @(Get-SharePointSiteReview -AccessContext $ctx -TenantId $tenant -ResolveAccess)
        $rows.SharingCapability | Should -Contain 'Disabled'
        Should -Invoke Get-SPOSite -Exactly -Times 1 -ParameterFilter { $Identity -eq $script:address }
        $result = @(Resolve-SharePointReviewAccess @params -SiteId $composite -Policies $rows)
        $result.OwnerRole | Should -Contain 'PrimaryAdmin'
        $result.OwnerRole | Should -Contain 'SiteAdmin'
        $result.GroupKey | Should -Contain 'local'
        $ctx.Sites[$composite].webUrl = 'https://bad.invalid/sites/review?private=token'
        (Get-SharePointSiteReview -AccessContext $ctx -TenantId $tenant).Kind | Should -Be Coverage
        Should -Invoke Get-SPOSite -Exactly -Times 1
    }

    It 'binds dated access CSVs to this inventory and stores only projected values' {
        $dir = New-Item -ItemType Directory -Path "$TestDrive/sources"
        $stamp = [datetime]::UtcNow.AddDays(-1).ToString('o')
        @(
            'TenantId,SiteId,ObservedAtUtc,AccessRecord,PrincipalId,PrincipalType,PrincipalLabel,GroupId,GroupKind,OwnerRole,AccountState,Secret'
            "$tenant,$site,$stamp,Member,$person,Guest,Visitor,$team,Group,,Enabled,secret-canary"
            "$tenant,$site,$stamp,Member,$inner,Group,Detached,$team,Group,,,secret-canary"
            "$tenant,$site,$stamp,Owner,$person,Guest,=PRIVATE,,,GroupOwner,Enabled,secret-canary"
            "$tenant,$site,$stamp,Member,not-a-guid,Guest,Visitor,$team,Group,,Enabled,secret-canary"
            "$person,$site,$stamp,Member,$person,Guest,Visitor,$team,Group,,Enabled,secret-canary"
        ) | Set-Content -LiteralPath "$dir/members.csv"
        @('TenantId,SiteId,ObservedAtUtc,SiteKind,GroupId,DlpMode,RestrictedSharePointSearch',
          "$tenant,$site,$stamp,Group,$team,Simulation,OutOfScope") | Set-Content -LiteralPath "$dir/policy.csv"
        $summary = [Collections.Generic.List[pscustomobject]]::new()
        $summary.Add([pscustomobject]@{ FileName='31-SharePoint-Inventory.csv'; Status='Complete'; Items=1 })
        [pscustomobject]$row | Export-Csv "$TestDrive/31-SharePoint-Inventory.csv"
        $argsForReview = @{ReportPath=$dir.FullName;TenantId=$tenant;AssessmentFolder=$TestDrive;SummaryResults=$summary}
        Invoke-SharePointReview @argsForReview -WarningAction SilentlyContinue
        $rows = @(Import-Csv "$TestDrive/31b-SharePoint-Review.csv")
        $rows.Kind | Should -Contain 'Member'
        ($rows | Where-Object Kind -EQ Owner).SubjectKey | Should -Be ($rows | Where-Object { $_.Kind -eq 'Member' -and $_.PrincipalType -eq 'Guest' }).SubjectKey
        $rows.DlpMode | Should -Contain 'Simulation'
        @($rows | Where-Object Status -EQ Rejected).Count | Should -Be 2
        ($rows | ConvertTo-Json) | Should -Not -Match "$person|secret-canary|=PRIVATE"
        $rows.EvidenceVersion | Should -Contain '2'
        $requests.Count | Should -Be 0
        Invoke-SharePointReview @argsForReview -ResolveAccess -WarningAction SilentlyContinue
        (Import-Csv "$TestDrive/31b-SharePoint-Review.csv").OwnerRole | Should -Contain 'GroupOwner'
        $requests -match '/owners' | Should -Not -BeNullOrEmpty
        $requests -match '/members' | Should -BeNullOrEmpty
    }
}
