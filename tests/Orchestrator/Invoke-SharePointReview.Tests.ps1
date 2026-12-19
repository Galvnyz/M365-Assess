Describe 'Invoke-SharePointReview' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/Invoke-SharePointReview.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/SharePointReviewBaseline.ps1"
        function Get-MgContext { }
        function Get-MgOrganization { [CmdletBinding()]param($Property) }
        function Invoke-MgGraphRequest { [CmdletBinding()]param($Uri,$Method) }
        $tenant = '11111111-1111-1111-1111-111111111111'
        $collection = '22222222-2222-2222-2222-222222222222'
        $web = '33333333-3333-3333-3333-333333333333'
        $script:reviewSiteId = "example.sharepoint.com,$collection,$web"
        $firstScope = '44444444-4444-4444-4444-444444444444'
        $secondScope = '55555555-5555-5555-5555-555555555555'
        function Write-ReviewSource([string]$Date,[switch]$OneGrant) {
            $detail = @(
                'TenantId,SiteId,WebId,ScopeId,ItemType,Item Url,Role definition,Recipient,ParentGroupName,ParentGroupType,ReportDate'
                "$tenant,$collection,$web,$firstScope,Folder,/sites/team/secret-docs,Read,EEEU,,,$Date"
                if (-not $OneGrant) { "$tenant,$collection,$web,$secondScope,Folder,/sites/team/private,Edit,EEEU,,,$Date" }
            )
            $detail | Set-Content -LiteralPath (Join-Path $script:reviewSources 'secret-input.csv')
        }
    }

    BeforeEach {
        $work = (New-Item -Path (Join-Path $TestDrive ([guid]::NewGuid())) -ItemType Directory).FullName
        $script:reviewSources = (New-Item -Path (Join-Path $work 'imports') -ItemType Directory).FullName
        $output = (New-Item -Path (Join-Path $work 'assessment') -ItemType Directory).FullName
        $script:reviewBaselineFolder = (New-Item -Path (Join-Path $work 'baseline') -ItemType Directory).FullName
        $summary = [Collections.Generic.List[pscustomobject]]::new()
        $summary.Add([pscustomobject]@{FileName = '31-SharePoint-Inventory.csv'; Status = 'Complete'; Items = 1})
        [pscustomobject]@{ SiteId = $script:reviewSiteId; SiteUrl = 'https://example.sharepoint.com/sites/team' } |
            Export-Csv -LiteralPath (Join-Path $output '31-SharePoint-Inventory.csv')
        $script:reviewArgs = @{ TenantId = $tenant; AssessmentFolder = $output; SummaryResults = $summary }
        $script:reviewFile = Join-Path $output '31b-SharePoint-Review.csv'
        Write-ReviewSource -Date ([datetime]::UtcNow.AddDays(-4).ToString('o'))
        Mock Get-MgContext { @{ TenantId = $tenant; Environment = 'Global' } }
        Mock Invoke-MgGraphRequest { throw '403 denied secret-response' }
    }

    Context 'bind the requested tenant before any SharePoint collector runs' {
        BeforeEach {
            Mock Get-MgOrganization {
                [pscustomobject]@{ Id = $tenant; VerifiedDomains = @(
                    @{ Name = 'example.onmicrosoft.com' }, @{ Name = 'example.org' }
                )}
            }
        }

        It 'uses the current tenant or validates an exact GUID without a directory request' {
            Resolve-SharePointReviewTenant -TenantId '' | Should -Be $tenant
            Resolve-SharePointReviewTenant -TenantId $tenant | Should -Be $tenant
            { Resolve-SharePointReviewTenant -TenantId $collection } | Should -Throw '*different tenant*'
            Should -Invoke Get-MgOrganization -Exactly -Times 0
        }

        It 'requires an exact verified domain on the active organization' {
            Resolve-SharePointReviewTenant -TenantId 'EXAMPLE.org' | Should -Be $tenant
            { Resolve-SharePointReviewTenant -TenantId 'other.onmicrosoft.com' } | Should -Throw '*different tenant*'
            { Resolve-SharePointReviewTenant -TenantId '*.org' } | Should -Throw '*different tenant*'
            Mock Get-MgOrganization { @{ Id = $collection; VerifiedDomains = @(@{ Name = 'example.org' }) } }
            { Resolve-SharePointReviewTenant -TenantId 'example.org' } | Should -Throw '*different tenant*'
        }

        It 'fails safely when the domain or connection cannot be verified' {
            Mock Get-MgOrganization { throw 'secret service error' }
            { Resolve-SharePointReviewTenant -TenantId 'example.org' } | Should -Throw '*tenant GUID*'
            Mock Get-MgContext { @{ TenantId = 'not-a-guid' } }
            { Resolve-SharePointReviewTenant -TenantId $tenant } | Should -Throw '*Graph connection*'
        }
    }

    It 'stages only approved fields, preserves 31b metadata and compares against a real typed summary list' {
        Invoke-SharePointReview @reviewArgs -ReportPath $script:reviewSources
        $summary.Count | Should -Be 2
        $summary[1].Status | Should -Be Complete
        $summary[1].Items | Should -Be 2
        $summary[1].FileName | Should -Be '31b-SharePoint-Review.csv'
        $rows = @(Import-Csv -LiteralPath $reviewFile)
        $rows.Count | Should -Be 2
        $rows[0].Kind | Should -Be Grant
        $rows[0].PrincipalType | Should -Be EEEU
        $rows[0].ScopeId | Should -Be $firstScope
        $rows[0].PSObject.Properties.Name | Should -Contain ParentScopeId
        $rows[0].PSObject.Properties.Name | Should -Not -Contain CheckId
        (Get-Content -LiteralPath $reviewFile -Raw) | Should -Not -Match 'secret|private|https:|/sites/'
        Get-ChildItem -LiteralPath $output -Filter '*secret*' | Should -BeNullOrEmpty
        Save-SharePointReviewBaseline @reviewArgs -BaselineFolder $script:reviewBaselineFolder
        $summary.RemoveAt(1)
        Write-ReviewSource -Date ([datetime]::UtcNow.AddDays(-1).ToString('o')) -OneGrant
        Invoke-SharePointReview @reviewArgs -ReportPath $script:reviewSources
        $changes = @(Compare-SharePointReviewBaseline @reviewArgs -BaselineFolder $script:reviewBaselineFolder)
        $changes.Status | Should -Contain Persistent
        $changes.Status | Should -Contain Removed
        Should -Invoke Invoke-MgGraphRequest -Times 0 -Exactly
    }

    It 'retains imported rows when a selected site returns a forbidden response' {
        Invoke-SharePointReview @reviewArgs -ReportPath $script:reviewSources -SiteId $script:reviewSiteId -WarningAction SilentlyContinue
        $rows = @(Import-Csv -LiteralPath $reviewFile)
        @($rows | Where-Object Kind -EQ Grant).Count | Should -Be 2
        ($rows | Where-Object Kind -EQ Coverage).Status | Should -Be Failed
        $summary[1].Status | Should -Be Partial
        $summary[1].Items | Should -Be 3
        (Get-Content -LiteralPath $reviewFile -Raw) | Should -Not -Match 'secret-response'
        Should -Invoke Invoke-MgGraphRequest -Times 1 -Exactly -ParameterFilter { $Method -eq 'GET' }
    }

    It 'does not silently consume last run inventory when this run skipped inventory' {
        $summary.Clear()
        Invoke-SharePointReview @reviewArgs -ReportPath $script:reviewSources -WarningAction SilentlyContinue
        $summary[0].Status | Should -Be Partial
        $rows = @(Import-Csv -LiteralPath $reviewFile)
        $rows.Kind | Should -Not -Contain 'Grant'
        $rows.Status | Should -Contain 'Unmatched'
    }

    It 'exposes an actionable coverage gap for missing input or tenant identity without online fallback' {
        Invoke-SharePointReview @reviewArgs -ReportPath (Join-Path $script:reviewSources 'missing-secret') -WarningAction SilentlyContinue
        $summary[1].Status | Should -Be Partial
        $diagnostic = Import-Csv -LiteralPath $reviewFile
        $diagnostic.Kind | Should -Be Coverage
        $diagnostic.NextStep | Should -Not -BeNullOrEmpty
        (Get-Content -LiteralPath $reviewFile -Raw) | Should -Not -Match 'missing-secret'
        $reviewArgs.TenantId = ''
        Invoke-SharePointReview @reviewArgs -ReportPath $script:reviewSources -SiteId $script:reviewSiteId -WarningAction SilentlyContinue
        $summary[2].Status | Should -Be Partial
        (Import-Csv -LiteralPath $reviewFile).Source | Should -Be Tenant
        Should -Invoke Invoke-MgGraphRequest -Times 0 -Exactly
    }

    It 'reports a failed write with zero staged items when the assessment destination is missing' {
        $reviewArgs.AssessmentFolder = Join-Path $work 'missing-output'
        Invoke-SharePointReview @reviewArgs -ReportPath $script:reviewSources -WarningAction SilentlyContinue
        $summary[1].Status | Should -Be Failed
        $summary[1].Items | Should -Be 0
        $summary[1].Error | Should -Not -Match 'missing-output'
    }
}
