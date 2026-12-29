BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Collection completion summary' {
    BeforeAll { . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1" }
    It 'retains request failures in the issue report regardless of HTTP status' -ForEach @(400,403,404,500) {
        $issue = New-CollectionIssue -Message "GraphCollectionIncomplete: GET /fixture; HTTP=$_" -Section Identity -Collector Fixture
        $issue.Severity | Should -Be 'WARNING'
        $issue.ErrorMessage | Should -Match "HTTP=$_"
        $issue.Collector | Should -Be 'Fixture'
    }
    It 'Creates an issue when a collector could not retrieve its data' {
        (New-CollectionIssue -Message 'Failed to retrieve Microsoft 365 groups: fixture' -Section Inventory -Collector Groups).Severity | Should -Be 'WARNING'
    }

    It 'does not convert informational license absence into a collection failure' {
        New-CollectionIssue -Message 'No Teams licenses detected in this tenant.' -Section Collaboration -Collector Teams | Should -BeNullOrEmpty
    }
    It 'does not count partial evidence as a completed collector' {
        Mock Write-Host { }
        $summary = @(
            [PSCustomObject]@{Status='Complete';Error=''},
            [PSCustomObject]@{Status='Partial';Error='GraphCollectionIncomplete'},
            [PSCustomObject]@{Status='Complete';Error='Legacy collection warning'}
        )
        Show-AssessmentSummary -SummaryResults $summary -Duration ([timespan]::FromSeconds(3)) -SectionCount 1 -Version 'test'
        Should -Invoke Write-Host -Times 1 -ParameterFilter { $Object -like '*Complete: 1*Partial: 2*' }
        Should -Invoke Write-Host -Times 1 -ParameterFilter { $Object -like '*incomplete collection*' }
    }
    It 'counts not-licensed collectors as complete and lists them on one line (#1246)' {
        Mock Write-Host { }
        $summary = @(
            [PSCustomObject]@{Status='Complete';Error=''},
            [PSCustomObject]@{Status='Complete';Error=''}
        )
        Show-AssessmentSummary -SummaryResults $summary -Duration ([timespan]::FromSeconds(3)) -SectionCount 1 -Version 'test' -NotLicensed @('Device Summary', 'Wi-Fi EAP')
        Should -Invoke Write-Host -Times 1 -ParameterFilter { $Object -like '*Complete: 2' }
        Should -Invoke Write-Host -Times 1 -ParameterFilter { $Object -like '*Not licensed (2): Device Summary, Wi-Fi EAP*' }
        Should -Invoke Write-Host -Times 1 -ParameterFilter { $Object -like '*Assessment Complete*' }
    }
}

Describe 'Format-ElapsedTime' {
    BeforeAll { . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1" }
    It 'shows <Seconds> seconds as <Expected>' -ForEach @(
        @{ Seconds = 3; Expected = '00:03' }
        @{ Seconds = 1069.9; Expected = '17:49' }
        @{ Seconds = 4669; Expected = '01:17:49' }
        @{ Seconds = 3692; Expected = '01:01:32' }
        @{ Seconds = 3600; Expected = '01:00:00' }
        @{ Seconds = 90061; Expected = '25:01:01' }
    ) {
        Format-ElapsedTime -Duration ([timespan]::FromSeconds($Seconds)) | Should -Be $Expected
    }
}

Describe 'Assert-GraphConnection' {
    BeforeAll {
        # Stub Get-MgContext before loading the script
        function Get-MgContext { }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
    }

    Context 'when connected to Graph' {
        BeforeAll {
            Mock Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        }

        It 'should return true' {
            Assert-GraphConnection | Should -Be $true
        }
    }

    Context 'when Get-MgContext returns null' {
        BeforeAll {
            Mock Get-MgContext { return $null }
        }

        It 'should return false' {
            $ErrorActionPreference = 'Continue'
            Assert-GraphConnection 2>$null | Should -Be $false
        }
    }

    Context 'when Get-MgContext throws' {
        BeforeAll {
            Mock Get-MgContext { throw 'Not connected' }
        }

        It 'should return false' {
            $ErrorActionPreference = 'Continue'
            Assert-GraphConnection 2>$null | Should -Be $false
        }
    }
}

Describe 'Test-GraphTokenValid' {
    BeforeAll {
        function global:Get-MgContext { }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
    }

    It 'returns true when context has TenantId' {
        Mock Get-MgContext { return [PSCustomObject]@{ TenantId = 'test-tenant-id' } }
        Test-GraphTokenValid | Should -Be $true
    }
    It 'returns false when context is null' {
        Mock Get-MgContext { return $null }
        Test-GraphTokenValid | Should -Be $false
    }
    It 'returns false when Get-MgContext throws' {
        Mock Get-MgContext { throw 'SDK error' }
        Test-GraphTokenValid | Should -Be $false
    }
    It 'returns false when TenantId is null' {
        Mock Get-MgContext { return [PSCustomObject]@{ TenantId = $null } }
        Test-GraphTokenValid | Should -Be $false
    }

    AfterAll { Remove-Item Function:\Get-MgContext -ErrorAction SilentlyContinue }
}

Describe 'Export-AssessmentCsv' {
    BeforeAll {
        function Get-MgContext { }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
    }

    Context 'when data is not empty' {
        BeforeAll {
            $testPath = Join-Path $TestDrive 'test-export.csv'
            $testData = @(
                [PSCustomObject]@{ Name = 'Item1'; Value = 'A' }
                [PSCustomObject]@{ Name = 'Item2'; Value = 'B' }
            )
        }

        It 'should return the count of exported items' {
            $count = Export-AssessmentCsv -Path $testPath -Data $testData -Label 'Test'
            $count | Should -Be 2
        }

        It 'should create a CSV file' {
            Export-AssessmentCsv -Path $testPath -Data $testData -Label 'Test'
            Test-Path $testPath | Should -BeTrue
        }

        It 'writes a header and rows without type metadata or warnings' {
            Export-AssessmentCsv -Path $testPath -Data $testData -Label 'Test' -WarningAction Stop
            Get-Content -LiteralPath $testPath -TotalCount 1 | Should -Be '"Name","Value"'
            $csv = Import-Csv -Path $testPath
            $csv.Count | Should -Be 2
            $csv[0].Name | Should -Be 'Item1'
        }
    }

    Context 'when data is empty' {
        It 'should return 0' {
            $testPath = Join-Path $TestDrive 'empty-export.csv'
            $count = Export-AssessmentCsv -Path $testPath -Data @() -Label 'Empty'
            $count | Should -Be 0
        }

        It 'should not create a file' {
            $testPath = Join-Path $TestDrive 'no-file.csv'
            Export-AssessmentCsv -Path $testPath -Data @() -Label 'Empty'
            Test-Path $testPath | Should -BeFalse
        }
    }
}

Describe 'Write-AssessmentLog' {
    BeforeAll {
        function Get-MgContext { }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
    }

    Context 'when log file path is set' {
        BeforeAll {
            $script:logFilePath = Join-Path $TestDrive 'test-log.txt'
            Set-Content -Path $script:logFilePath -Value '' -Encoding UTF8
        }

        It 'should write a timestamped line' {
            Write-AssessmentLog -Level INFO -Message 'Test message'
            $content = Get-Content -Path $script:logFilePath
            $content | Should -Not -BeNullOrEmpty
            $content[-1] | Should -Match '\[\d{4}-\d{2}-\d{2}.*\] \[INFO\] Test message'
        }

        It 'should include section and collector when provided' {
            Write-AssessmentLog -Level WARN -Message 'Warn msg' -Section 'Identity' -Collector 'MFA'
            $content = Get-Content -Path $script:logFilePath
            $content[-1] | Should -Match '\[WARN\] \[Identity\] \[MFA\] Warn msg'
        }

        It 'should indent detail lines' {
            Write-AssessmentLog -Level ERROR -Message 'Error' -Detail "Line1`nLine2"
            $content = Get-Content -Path $script:logFilePath
            ($content | Where-Object { $_ -match '^\s{4}Line1' }) | Should -Not -BeNullOrEmpty
            ($content | Where-Object { $_ -match '^\s{4}Line2' }) | Should -Not -BeNullOrEmpty
        }
    }

    Context 'when log file path is not set' {
        BeforeAll {
            $script:logFilePath = $null
        }

        It 'should not throw' {
            { Write-AssessmentLog -Level INFO -Message 'No file' } | Should -Not -Throw
        }
    }
}

Describe 'Get-RecommendedAction' {
    BeforeAll {
        function Get-MgContext { }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
    }

    It 'uses the fix a collector states instead of guessing from the wording (#1300)' {
        Get-RecommendedAction -ErrorMessage 'GraphCollectionIncomplete: The list was not found. To fix: grant Example.Read, then run again.' |
            Should -Be 'Grant Example.Read, then run again.'
        Get-RecommendedAction -ErrorMessage '403 Forbidden. To fix: open an unknown page' | Should -Match 'Grant the required'
    }

    It 'points an unsupported application role at the tenant readers, even when wrapped in a 403' {
        $action = Get-RecommendedAction -ErrorMessage "403: The role assigned to application test-app isn't supported in this scenario."
        $action | Should -Match 'Global Reader and Security Reader'
    }

    It 'distinguishes a missing DLP command from an uninstalled module' {
        $action = Get-RecommendedAction -ErrorMessage "The term 'Get-DlpCompliancePolicy' is not recognized"
        $action | Should -Match 'Purview roles'
        $action | Should -Match 'Microsoft Exchange Online Protection'
    }

    It 'should match WAM broker errors' {
        $result = Get-RecommendedAction -ErrorMessage 'WAM broker failed to authenticate'
        $result | Should -Match 'WAM broker'
    }

    It 'should give portal.azure.us redirect-uri guidance for the GCC High Power BI WAM error (#943)' {
        # The live GCC High Power BI failure carries both "WAM Error" and the
        # redirect-uri text. The redirect-uri pattern must win over the generic
        # WAM pattern and point the user at the sovereign portal.
        $msg = 'Error Acquiring Token: WAM Error ... IncorrectConfiguration ... Invalid redirect uri - ensure you have configured the following url in the application registration in Azure Portal: ms-appx-web://microsoft.aad.brokerplugin/23d8f6bd'
        $result = Get-RecommendedAction -ErrorMessage $msg
        $result | Should -Match 'portal\.azure\.us'
        $result | Should -Match 'redirect'
    }

    It 'should match 401 Unauthorized errors' {
        $result = Get-RecommendedAction -ErrorMessage '401 Unauthorized: insufficient scope'
        $result | Should -Match 'Re-authenticate'
    }

    It 'should match 403 Forbidden errors' {
        $result = Get-RecommendedAction -ErrorMessage '403 Forbidden: Insufficient privileges'
        $result | Should -Match 'permissions'
    }

    It 'should match not installed errors' {
        $result = Get-RecommendedAction -ErrorMessage 'The term Get-Something is not recognized'
        $result | Should -Match 'module is installed'
    }

    It 'does not blame a missing module when Graph answers 404 (#1290)' -ForEach @(
        'GraphCollectionIncomplete: GET /v1.0/groups/{id}/transitiveMembers; page=1; HTTP=404; code=Request_ResourceNotFound.'
        'Could not read groups: GET /v1.0/groups/{id} returned HTTP 404 Not Found (Request_ResourceNotFound)'
        'Response status code does not indicate success: NotFound (Not Found).'
    ) {
        $action = Get-RecommendedAction -ErrorMessage $_
        $action | Should -Match 'did not find this item'
        $action | Should -Not -Match 'module|retry'
    }

    It 'should match timeout errors' {
        $result = Get-RecommendedAction -ErrorMessage 'The operation has timed out'
        $result | Should -Match 'timeout'
    }

    It 'should return default action for unknown errors' {
        $result = Get-RecommendedAction -ErrorMessage 'Some random error'
        $result | Should -Match 'Review the error details'
    }
}

Describe 'Format-CollectionError (#1290)' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        $script:rawError = @(
            'Could not check admins: GET https://graph.microsoft.com/v1.0/groups/33333333-3333-3333-3333-333333333333/transitiveMembers?$select=id'
            'HTTP/2.0 404 Not Found'
            'Cache-Control: no-cache'
            'request-id: 40140340-4444-4444-4444-444444444444'
            'x-ms-ags-diagnostic: {"ServerInfo":{"DataCenter":"Example"}}'
            ''
            '{"error":{"code":"Request_ResourceNotFound","message":"Resource ''33333333-3333-3333-3333-333333333333'' does not exist.","innerError":{"date":"2026-01-01"}}}'
        ) -join "`r`n"
    }

    It 'turns a raw Graph response into one line without headers or object IDs' {
        Format-CollectionError -Message $script:rawError | Should -Be ('Could not check admins: GET /v1.0/groups/{id}/transitiveMembers returned HTTP 404 Not Found ' +
            "(Request_ResourceNotFound): Resource '{id}' does not exist.")
    }

    It 'keeps the headers out of the issue and advises on the 404, not on digits in a request ID' {
        $issue = New-CollectionIssue -Message $script:rawError -Section Identity -Collector Fixture
        "$($issue.Description)$($issue.ErrorMessage)" | Should -Not -Match 'request-id|DataCenter|\n'
        $issue.Action | Should -Match 'did not find this item'
    }

    It 'joins the lines of other messages and leaves a one-line message alone' {
        Format-CollectionError -Message "First line`r`n  second line" | Should -Be 'First line second line'
        Format-CollectionError -Message 'GraphCollectionIncomplete: GET /x; HTTP=500' | Should -Be 'GraphCollectionIncomplete: GET /x; HTTP=500'
        Format-CollectionError -Message '' | Should -Be ''
    }
}

Describe 'Export-IssueReport' {
    BeforeAll {
        function Get-MgContext { }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
    }

    Context 'when issues are provided' {
        BeforeAll {
            $testPath = Join-Path $TestDrive 'issues.log'
            $issues = @(
                [PSCustomObject]@{
                    Severity     = 'ERROR'
                    Section      = 'Identity'
                    Collector    = 'MFA Report'
                    Description  = 'Graph connection failed'
                    ErrorMessage = '403 Forbidden'
                    Action       = 'Grant permissions'
                }
                [PSCustomObject]@{
                    Severity     = 'WARNING'
                    Section      = 'Email'
                    Collector    = 'Mail Flow'
                    Description  = 'Partial data'
                    ErrorMessage = 'Timeout'
                    Action       = 'Retry'
                }
            )
            Export-IssueReport -Path $testPath -Issues $issues -TenantName 'contoso' -Version '1.2.0'
        }

        It 'should create the issue report file' {
            Test-Path $testPath | Should -BeTrue
        }

        It 'should contain issue details' {
            $content = Get-Content -Path $testPath -Raw
            $content | Should -Match 'Issue 1 / 2'
            $content | Should -Match 'Graph connection failed'
        }

        It 'should include version and tenant' {
            $content = Get-Content -Path $testPath -Raw
            $content | Should -Match 'v1\.2\.0'
            $content | Should -Match 'contoso'
        }

        It 'should have correct summary counts' {
            $content = Get-Content -Path $testPath -Raw
            $content | Should -Match '1 errors, 1 warnings, 0 info'
        }
    }

    Context 'when no issues' {
        BeforeAll {
            $testPath = Join-Path $TestDrive 'no-issues.log'
            Export-IssueReport -Path $testPath -Issues @()
        }

        It 'should create a file with zero counts' {
            $content = Get-Content -Path $testPath -Raw
            $content | Should -Match '0 errors, 0 warnings, 0 info'
        }
    }
}

Describe 'Show-CollectorResult' {
    BeforeAll {
        function Get-MgContext { }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        Mock Write-Host { }
    }

    It 'should call Write-Host for Complete status' {
        Show-CollectorResult -Label 'MFA Report' -Status 'Complete' -Items 5 -DurationSeconds 2.3
        Should -Invoke Write-Host -Times 1 -Exactly
    }

    It 'should call Write-Host for Skipped status' {
        Show-CollectorResult -Label 'Device Summary' -Status 'Skipped' -Items 0 -DurationSeconds 0 -ErrorMessage 'Not licensed'
        Should -Invoke Write-Host -Times 1 -Exactly
    }

    It 'should call Write-Host for Failed status' {
        Show-CollectorResult -Label 'Secure Score' -Status 'Failed' -Items 0 -DurationSeconds 0 -ErrorMessage '403 Forbidden'
        Should -Invoke Write-Host -Times 1 -Exactly
    }
    It 'marks a Complete collector whose workload is not licensed (#1246)' {
        Show-CollectorResult -Label 'Device Summary' -Status 'Complete' -Items 3 -DurationSeconds 0 -ErrorMessage 'Not licensed: no active Intune service plan in this tenant'
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { "$Object" -match '\(not licensed\)' }
    }
}

Describe 'Show-AssessmentHeader' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        Mock Write-Host { }
    }

    It 'shows a compact product name without a version in the wizard' {
        Show-AssessmentHeader
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq 'M365 Assess' }
    }

    It 'shows the run version and keeps the assessment paths visible' {
        Show-AssessmentHeader -TenantName 'Contoso' -Version '1.2.3' -OutputPath './report' -LogPath './run.log'
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -match 'M365 Assess\s+v1\.2\.3' }
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like '*Target*Contoso' }
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like '*Output*./report' }
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like '*Log*./run.log' }
    }
}

Describe 'Show-SectionHeader' {
    BeforeAll {
        function Get-MgContext { }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        Mock Write-Host { }
    }

    It 'should call Write-Host with section name' {
        Show-SectionHeader -Name 'Identity'
        Should -Invoke Write-Host -Times 1 -Exactly
    }
}

Describe 'Get-RegistryVersion' {
    BeforeAll { . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1" }

    It 'returns the data version of the shipped registry' {
        $root = "$PSScriptRoot/../../src/M365-Assess"
        $expected = (Get-Content "$root/controls/registry.json" -Raw | ConvertFrom-Json).dataVersion
        $expected | Should -Not -BeNullOrEmpty
        Get-RegistryVersion -ProjectRoot $root | Should -Be $expected
    }

    It 'returns <Expected> for <Name>' -ForEach @(
        @{ Name = 'a registry without a data version'; Json = '{"schemaVersion":"3.9.0"}'; Expected = '3.9.0' }
        @{ Name = 'a registry without any version'; Json = '{"checks":[]}'; Expected = '' }
        @{ Name = 'an unreadable registry'; Json = '{'; Expected = '' }
        @{ Name = 'no registry'; Json = $null; Expected = '' }
    ) {
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory -Path "$root/controls" | Out-Null
        if ($Json) { Set-Content -Path "$root/controls/registry.json" -Value $Json }
        Get-RegistryVersion -ProjectRoot $root | Should -BeExactly $Expected
    }
}

Describe 'Resolve-AssessmentSection' {
    BeforeAll { . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1" }

    It 'leaves a list without All unchanged' {
        $result = @(Resolve-AssessmentSection -Section @('Tenant','Compromise'))
        $result.Count | Should -Be 2
        $result[0] | Should -Be 'Tenant'
        $result[1] | Should -Be 'Compromise'
    }
    It 'expands All to the standard and opt-in sections without Compromise' {
        $result = @(Resolve-AssessmentSection -Section 'All')
        $result | Should -Contain 'Tenant'
        $result | Should -Contain 'ValueOpportunity'
        $result | Should -Not -Contain 'Compromise'
        $result | Should -Not -Contain 'All'
        $result.Count | Should -Be 14
    }
    It 'keeps Compromise when it is named alongside All' {
        $result = @(Resolve-AssessmentSection -Section @('All','Compromise'))
        $result | Should -Contain 'Compromise'
        $result | Should -Not -Contain 'All'
        $result.Count | Should -Be 15
    }
    It 'does not duplicate a section that All already covers' {
        $result = @(Resolve-AssessmentSection -Section @('Identity','All'))
        @($result | Where-Object { $_ -eq 'Identity' }).Count | Should -Be 1
    }
}

Describe 'Get-ComprehensiveOption' {
    BeforeAll { . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1" }

    It 'turns on every section, the full SharePoint review and every output' {
        $plan = Get-ComprehensiveOption -BoundParameters @{} -SitePolicyAvailable -ActiveDirectoryAvailable
        $plan.Settings.Section.Count | Should -Be 15
        $plan.Settings.Section | Should -Contain 'Compromise'
        foreach ($name in 'SharePointReview', 'SharePointInspectAll', 'SharePointResolveAccess', 'SharePointIncludeFiles',
            'SharePointSkipInherited', 'SharePointReadSitePolicy', 'AutoBaseline', 'IncludeTrend', 'EvidencePackage') {
            $plan.Settings[$name] | Should -BeTrue -Because $name
        }
        $plan.Settings.OscalFramework.Count | Should -Be 4
        $plan.LeftOut.Count | Should -Be 0
    }

    It 'covers every section and OSCAL framework the command accepts' {
        $path = "$PSScriptRoot/../../src/M365-Assess/Invoke-M365Assessment.ps1"
        . $path
        $parameters = (Get-Command -Name Invoke-M365Assessment).Parameters
        $plan = Get-ComprehensiveOption -BoundParameters @{} -ActiveDirectoryAvailable
        foreach ($name in 'Section', 'OscalFramework') {
            $valid = ($parameters[$name].Attributes | Where-Object { $_ -is [ValidateSet] }).ValidValues
            @($valid | Where-Object { $_ -ne 'All' -and $_ -notin $plan.Settings[$name] }) | Should -BeNullOrEmpty -Because $name
        }
        foreach ($name in $plan.Settings.Keys) { $parameters.Keys | Should -Contain $name }
    }

    It 'never overrides an option the caller set, including a switch set to false' {
        $bound = @{ EvidencePackage = [switch]$false; SharePointIncludeFiles = [switch]$false; SharePointSkipInherited = [switch]$false; OscalFramework = @('cmmc') }
        $plan = Get-ComprehensiveOption -BoundParameters $bound
        foreach ($name in $bound.Keys) { $plan.Settings.Keys | Should -Not -Contain $name }
        $plan.Settings.SharePointInspectAll | Should -BeTrue
    }

    It 'keeps the site selection made with <Name>' -ForEach @(
        @{ Name = 'SharePointInspectSites'; Value = 50 }
        @{ Name = 'SharePointSiteUrl'; Value = @('https://contoso.sharepoint.com/sites/Finance') }
    ) {
        $plan = Get-ComprehensiveOption -BoundParameters @{ $Name = $Value }
        $plan.Settings.Keys | Should -Not -Contain 'SharePointInspectAll'
        $plan.Settings.SharePointIncludeFiles | Should -BeTrue
    }

    It 'leaves out the SharePoint review and says why when <Case>' -ForEach @(
        @{ Case = 'the report is Legacy'; Options = @{ BoundParameters = @{}; ReportMode = 'Legacy' } }
        @{ Case = 'no section supports it'; Options = @{ BoundParameters = @{ Section = 'Identity' }; Section = 'Identity' } }
        @{ Case = 'it is turned off'; Options = @{ BoundParameters = @{ SharePointReview = [switch]$false } } }
    ) {
        $plan = Get-ComprehensiveOption @Options
        @($plan.Settings.Keys -like 'SharePoint*').Count | Should -Be 0
        ($plan.LeftOut -join '; ') | Should -Match 'SharePoint review'
        $plan.Settings.AutoBaseline | Should -BeTrue
    }

    It 'leaves out Active Directory and says why when the module is missing (#1472)' {
        $plan = Get-ComprehensiveOption -BoundParameters @{}
        $plan.Settings.Section | Should -Not -Contain 'ActiveDirectory'
        $plan.Settings.Section.Count | Should -Be 14
        $plan.LeftOut | Where-Object { $_ -match '^Active Directory section \(needs the ActiveDirectory' } | Should -Not -BeNullOrEmpty
    }

    It 'keeps Active Directory when the caller asks for it, with or without the module (#1472)' {
        $plan = Get-ComprehensiveOption -BoundParameters @{ Section = 'ActiveDirectory' } -Section 'ActiveDirectory'
        $plan.Settings.Keys | Should -Not -Contain 'Section'
        ($plan.LeftOut -join '; ') | Should -Not -Match 'Active Directory section'
    }

    It 'drops file and policy reads when the site scan is turned off' {
        $plan = Get-ComprehensiveOption -BoundParameters @{ SharePointInspectAll = [switch]$false } -SitePolicyAvailable
        $plan.Settings.Keys | Should -Not -Contain 'SharePointIncludeFiles'
        $plan.Settings.Keys | Should -Not -Contain 'SharePointSkipInherited'
        $plan.Settings.Keys | Should -Not -Contain 'SharePointReadSitePolicy'
        $plan.Settings.SharePointReview | Should -BeTrue
    }
}

Describe 'Get-QuickSharePointOption' {
    BeforeAll { . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1" }

    It 'caps the pass at 10 sites with a small budget for each one' {
        $options = Get-QuickSharePointOption -BoundParameters @{ QuickScan = [switch]$true } -Section 'Collaboration'
        $options.SharePointInspectSites | Should -Be 10
        $options.SharePointBatchSize | Should -Be 1
        $options.SharePointMaxSeconds | Should -BeLessOrEqual 20
        $options.Keys | Should -Not -Contain 'SharePointIncludeFiles'
        $options.Keys | Should -Not -Contain 'SharePointSkipInherited'
        $options.Keys | Should -Not -Contain 'SharePointResolveAccess'
    }

    It 'adds nothing when <Case>' -ForEach @(
        @{ Case = 'the run is a gate'; Options = @{ BoundParameters = @{ FailOn = 'High' }; Section = 'Collaboration' } }
        @{ Case = 'the caller chose sites'; Options = @{ BoundParameters = @{ SharePointInspectSites = 50 }; Section = 'Collaboration' } }
        @{ Case = 'the review is turned off'; Options = @{ BoundParameters = @{ SharePointReview = [switch]$false }; Section = 'Collaboration' } }
        @{ Case = 'no section supports it'; Options = @{ BoundParameters = @{}; Section = 'Identity' } }
        @{ Case = 'the report is Legacy'; Options = @{ BoundParameters = @{}; Section = 'Collaboration'; ReportMode = 'Legacy' } }
    ) {
        (Get-QuickSharePointOption @Options).Count | Should -Be 0
    }
}

Describe 'Partial collector issues (#1239)' {
    BeforeAll { . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1" }

    It 'folds a GraphCollectionIncomplete issue into the collector warning that follows it' {
        $issues = @(
            New-CollectionIssue -Message 'GraphCollectionIncomplete: GET /v1.0/fixture; page=1; HTTP=502; code=unavailable.' -Section Identity -Collector Fixture
            New-CollectionIssue -Message 'Could not read the fixture catalog: Bad Gateway' -Section Identity -Collector Fixture
        )
        $merged = @(Merge-CollectionIssue -Issue $issues)
        $merged.Count | Should -Be 1
        $merged[0].Description | Should -Be 'Could not read the fixture catalog: Bad Gateway'
        $merged[0].ErrorMessage | Should -Match 'HTTP=502'
    }

    It 'keeps two separate collector warnings as two issues' {
        $issues = @(
            New-CollectionIssue -Message 'Could not read source A' -Section Identity -Collector Fixture
            New-CollectionIssue -Message 'Could not read source B' -Section Identity -Collector Fixture
        )
        @(Merge-CollectionIssue -Issue $issues).Count | Should -Be 2
    }

    It 'keeps a lone GraphCollectionIncomplete issue' {
        $issues = @(New-CollectionIssue -Message 'GraphCollectionIncomplete: GET /x; HTTP=500' -Section Identity -Collector Fixture)
        @(Merge-CollectionIssue -Issue $issues).Count | Should -Be 1
    }

    It 'adds an issue for a Partial collector whose warning was not recognised' {
        $rows = @([PSCustomObject]@{ CheckId = 'PP-DLP-001.1'; Status = 'Unknown'; Limitations = 'Evidence unavailable: admin API' })
        $issue = Get-PartialCollectorIssue -Status Partial -Results $rows -Message 'Power Platform checks need app-only auth' -Section PowerPlatform -Collector 'Power Platform Security Config'
        $issue.Collector | Should -Be 'Power Platform Security Config'
        $issue.Description | Should -Be 'Power Platform checks need app-only auth'
        $issue.ErrorMessage | Should -Be 'Not evaluated: PP-DLP-001'
    }

    It 'falls back to the Unknown row Limitations when there is no warning (child process)' {
        $rows = @([PSCustomObject]@{ CheckId = 'POWERBI-GUEST-001.1'; Status = 'Unknown'; Limitations = 'Evidence unavailable: Fabric tenant settings' })
        (Get-PartialCollectorIssue -Status Partial -Results $rows -Section PowerBI -Collector 'Power BI Security Config').Description |
            Should -Be 'Evidence unavailable: Fabric tenant settings'
    }

    It 'adds nothing when the collector already has an issue or is Complete' {
        $rows = @([PSCustomObject]@{ CheckId = 'X-001.1'; Status = 'Unknown' })
        Get-PartialCollectorIssue -Status Partial -Results $rows -HasIssue -Section S -Collector C | Should -BeNullOrEmpty
        Get-PartialCollectorIssue -Status Complete -Results $rows -Section S -Collector C | Should -BeNullOrEmpty
    }
}

Describe 'Milestones in a parallel run' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        function Get-RunText {
            Show-SectionHeader -Name 'Identity' 6>&1
            Show-CollectorResult -Label 'Admin Roles' -Status 'Complete' -Items 3 -DurationSeconds 1 6>&1
            Show-Milestone -Text 'Building the report' 6>&1
        }
    }
    AfterEach { $script:Milestones = $null }

    It 'shows sections and time, not every collector' {
        $script:Milestones = @{ Start = (Get-Date).AddSeconds(-125); Position = 1; Total = 9 }
        $text = @(Get-RunText | ForEach-Object { "$_" })
        $text.Count | Should -Be 2
        $text[0] | Should -Match '2:0\d  Section 2 of 9: Identity'
        $text[1] | Should -Match 'Building the report'
    }

    It 'keeps the detailed output in other runs' {
        $script:Milestones = $null
        $text = (Get-RunText | Out-String)
        $text | Should -Match 'Admin Roles'
        $text | Should -Not -Match 'Building the report'
    }
}
