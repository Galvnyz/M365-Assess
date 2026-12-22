BeforeAll {
    # Show-InteractiveWizard uses Read-Host extensively. We stub it as a global function
    # before dot-sourcing so that all internal calls are interceptable via Mock.

    . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
    . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/Show-InteractiveWizard.ps1"
}

Describe 'Show-InteractiveWizard function definition' {
    It 'should be defined as a function' {
        (Get-Command -Name 'Show-InteractiveWizard' -ErrorAction SilentlyContinue) | Should -Not -BeNullOrEmpty
    }

    It 'should accept -PreSelectedSections parameter' {
        $cmd = Get-Command -Name 'Show-InteractiveWizard'
        $cmd.Parameters.ContainsKey('PreSelectedSections') | Should -Be $true
    }

    It 'should accept -PreSelectedOutputFolder parameter' {
        $cmd = Get-Command -Name 'Show-InteractiveWizard'
        $cmd.Parameters.ContainsKey('PreSelectedOutputFolder') | Should -Be $true
    }
}

Describe 'Show-InteractiveWizard - non-interactive paths' {
    BeforeAll {
        # Show-InteractiveWizard reads $ProjectRoot from its calling scope to locate profile helpers.
        # Setting it as a global avoids a null-path error in Join-Path at line 185.
        $global:ProjectRoot = $env:TEMP
        # Suppress filesystem checks -- no profile helpers on disk during tests
        Mock Test-Path { return $false }
        Mock Clear-Host { }
    }

    AfterAll {
        Remove-Variable -Name ProjectRoot -Scope Global -ErrorAction SilentlyContinue
    }

    It 'describes the preselected <Mode> mode mode with the appropriate guidance' -ForEach @(
        @{ Mode = 'Full' }
        @{ Mode = 'Lightweight' }
        @{ Mode = 'Legacy' }
    ) {
        $script:modeAnswers = [Collections.Generic.Queue[string]]::new([string[]]@('contoso.onmicrosoft.com','4','',''))
        Mock Read-Host { $script:modeAnswers.Dequeue() }
        $settings = @{
            PreSelectedSections = @('Identity')
            PreSelectedOutputFolder = '.\Output'
            PreSelectedReportMode = $Mode
        }
        $output = @(Show-InteractiveWizard @settings 6>&1)
        $output[-1].ReportMode | Should -Be $Mode
        $display = $output -join "`n"
        $display | Should -Match "Report mode: $Mode"
        ($display -match 'Full embeds source records') | Should -Be ($Mode -eq 'Full')
        ($display -match 'Lightweight includes the same sensitive findings') | Should -Be ($Mode -eq 'Lightweight')
        if ($Mode -eq 'Legacy') { $display | Should -Not -Match 'Source files stay separate' }
    }

    Context 'Comprehensive run' {
        It 'selects every section and skips the report options with [C]' {
            $script:answers = [Collections.Generic.Queue[string]]::new([string[]]@('c','contoso.onmicrosoft.com','4',''))
            Mock Read-Host { $script:answers.Dequeue() }
            $output = @(Show-InteractiveWizard -PreSelectedOutputFolder '.\Output' 6>&1)
            $script:answers.Count | Should -Be 0
            $output[-1].Comprehensive | Should -BeTrue
            $output[-1].Section.Count | Should -Be 15
            $output[-1].ReportMode | Should -Be 'Full'
            $output -join "`n" | Should -Match 'Mode:\s+Comprehensive'
        }

        It 'skips the section and report steps when -Comprehensive is already set' {
            $script:answers = [Collections.Generic.Queue[string]]::new([string[]]@('contoso.onmicrosoft.com','4',''))
            Mock Read-Host { $script:answers.Dequeue() }
            $output = @(Show-InteractiveWizard -Comprehensive -PreSelectedOutputFolder '.\Output' -PreSelectedReportMode Lightweight 6>&1)
            $script:answers.Count | Should -Be 0
            $output[-1].Section.Count | Should -Be 15
            $output[-1].ReportMode | Should -Be 'Lightweight'
        }
    }

    Context 'Assessor decisions file' {
        BeforeAll {
            $script:decisions = Join-Path $TestDrive 'decisions.json'
            '{"schemaVersion":"1.1","tenantId":"11111111-1111-1111-1111-111111111111","decisions":[]}' | Set-Content -LiteralPath $script:decisions
        }
        BeforeEach { Mock Test-Path { $true } -ParameterFilter { $LiteralPath -eq $script:decisions } }

        It 'asks again after a bad path and returns the checked file' {
            $script:answers = [Collections.Generic.Queue[string]]::new([string[]]@('contoso.onmicrosoft.com','4','5','','missing.json',"`"$script:decisions`"",''))
            Mock Read-Host { $script:answers.Dequeue() }
            $output = @(Show-InteractiveWizard -PreSelectedSections Identity -PreSelectedOutputFolder '.\Output' 6>&1)
            $script:answers.Count | Should -Be 0
            $output -join "`n" | Should -Match 'file not found: missing\.json'
            $output[-1].AssessmentDecisionsPath | Should -Be $script:decisions
        }

        It 'continues without a file when the prompt is left blank' {
            $script:answers = [Collections.Generic.Queue[string]]::new([string[]]@('contoso.onmicrosoft.com','4','5','','',''))
            Mock Read-Host { $script:answers.Dequeue() }
            $output = @(Show-InteractiveWizard -PreSelectedSections Identity -PreSelectedOutputFolder '.\Output' 6>&1)
            $script:answers.Count | Should -Be 0
            $output[-1].Keys | Should -Not -Contain AssessmentDecisionsPath
        }
    }

    Context 'SharePoint site selection' {
        BeforeAll {
            $script:siteOne = 'contoso.sharepoint.com,11111111-1111-1111-1111-111111111111,22222222-2222-2222-2222-222222222222'
            $script:siteTwo = 'contoso.sharepoint.com,33333333-3333-3333-3333-333333333333,44444444-4444-4444-4444-444444444444'
            function Invoke-TestSiteWizard {
                param([string[]]$Responses)
                # Supply tenant, auth, report option and a blank import path, then answers and confirmation.
                $answers = @('contoso.onmicrosoft.com','4','4','','') + $Responses + @('')
                $script:siteAnswers = [Collections.Generic.Queue[string]]::new([string[]]$answers)
                Mock Read-Host { $script:siteAnswers.Dequeue() }
                $output = @(Show-InteractiveWizard -PreSelectedSections Collaboration -PreSelectedOutputFolder '.\Output' 6>&1)
                $script:siteAnswers.Count | Should -Be 0
                $script:siteDisplay = $output[0..($output.Count-2)] -join [Environment]::NewLine
                $output[-1]
            }
        }

        It 'keeps inventory only when the site prompt is blank' {
            $options = Invoke-TestSiteWizard -Responses '',''
            $options.SharePointReview | Should -BeTrue
            $options.Keys | Should -Not -Contain SharePointSelectSites
            $options.Keys | Should -Not -Contain SharePointInspectAll
            $options.Keys | Should -Not -Contain SharePointInspectSites
            $options.Keys | Should -Not -Contain SharePointSiteUrl
            $options.Keys | Should -Not -Contain SharePointSiteId
            $options.Keys | Should -Not -Contain SharePointReadSitePolicy
            $script:siteDisplay | Should -Not -Match 'Requires Sites.Read.All'
        }

        It 'allows picking discovered sites with optional owner and policy reads' {
            $options = Invoke-TestSiteWizard -Responses 'p','y','y'
            $options.SharePointSelectSites | Should -BeTrue
            $options.SharePointResolveAccess | Should -BeTrue
            $options.SharePointReadSitePolicy | Should -BeTrue
            $options.Keys | Should -Not -Contain SharePointInspectAll
            $options.Keys | Should -Not -Contain SharePointInspectSites
            $options.Keys | Should -Not -Contain SharePointSiteUrl
            $options.Keys | Should -Not -Contain SharePointSiteId
            $script:siteDisplay | Should -Match 'Pick sites after inventory'
        }

        It 'requires an explicit A to inspect all eligible sites with optional owner and policy checks' {
            $options = Invoke-TestSiteWizard -Responses ' a ','y','y'
            $options.SharePointInspectAll | Should -BeTrue
            $options.SharePointReview | Should -BeTrue
            $options.SharePointResolveAccess | Should -BeTrue
            $options.SharePointReadSitePolicy | Should -BeTrue
            $options.Keys | Should -Not -Contain SharePointInspectSites
            $options.Keys | Should -Not -Contain SharePointSelectSites
            $options.Keys | Should -Not -Contain SharePointSiteUrl
            $options.Keys | Should -Not -Contain SharePointSiteId
            $script:siteDisplay | Should -Match 'SharePoint: Inspect all eligible sites'
            $script:siteDisplay | Should -Match 'strongest signs of oversharing first'
            $script:siteDisplay | Should -Match 'one batch of up to 25 sites at a time'
            $script:siteDisplay | Should -Match 'Each batch has a default limit of 500 items, 1000 requests or 120 seconds'
            $script:siteDisplay | Should -Match 'more requests'
            $script:siteDisplay | Should -Match 'without reading file contents'
        }

        It 'accepts an automatic inspection count of <Count> without site identifiers' -ForEach @(
            @{ Count = 1 }, @{ Count = 5 }, @{ Count = 25 }, @{ Count = 26 }, @{ Count = 1000 }
        ) {
            $options = Invoke-TestSiteWizard -Responses "$Count",'n','n'
            $options.SharePointInspectSites | Should -BeOfType [int]
            $options.SharePointInspectSites | Should -Be $Count
            $options.Keys | Should -Not -Contain SharePointInspectAll
            $options.Keys | Should -Not -Contain SharePointSelectSites
            $options.Keys | Should -Not -Contain SharePointSiteUrl
            $options.Keys | Should -Not -Contain SharePointSiteId
            $script:siteDisplay | Should -Match "Inspect up to $Count eligible sites"
            $script:siteDisplay | Should -Match 'one batch of up to 25 sites at a time'
        }

        It 'preserves literal spaces, escaped spaces and composite IDs in the explicit selection' {
            $first = 'https://contoso.sharepoint.com/teams/Project Atlas/'
            $second = 'https://contoso.sharepoint.com/sites/Private%20Research'
            $options = Invoke-TestSiteWizard -Responses "$first   $script:siteOne  $second",'y','y'
            $options.SharePointSiteUrl | Should -Be @($first,$second)
            $options.SharePointSiteId | Should -Be @($script:siteOne)
            $options.SharePointResolveAccess | Should -BeTrue
            $options.SharePointReadSitePolicy | Should -BeTrue
            $options.Keys | Should -Not -Contain SharePointSelectSites
            $options.Keys | Should -Not -Contain SharePointInspectAll
            $options.Keys | Should -Not -Contain SharePointInspectSites
            $script:siteDisplay | Should -Match 'Selected sites \(3\)'
            $script:siteDisplay | Should -Not -Match 'Project Atlas|Private%20Research|11111111-1111'
        }

        It 'preserves existing space-separated composite IDs' {
            $options = Invoke-TestSiteWizard -Responses "$script:siteOne $script:siteTwo",'n','n'
            $options.SharePointSiteId | Should -Be @($script:siteOne,$script:siteTwo)
            $options.Keys | Should -Not -Contain SharePointSiteUrl
        }

        It 're-prompts for invalid or excessive input and uses only the corrected selection' {
            $tooMany = (@('https://contoso.sharepoint.com/sites/Finance') * 25 + $script:siteOne) -join ' '
            $site = 'https://contoso.sharepoint.com/'
            $options = Invoke-TestSiteWizard -Responses '0','-1','1.5','2147483648','http://contoso.sharepoint.com',$tooMany,$site,'n','y'
            $options.SharePointSiteUrl | Should -Be @($site)
            $options.SharePointReadSitePolicy | Should -BeTrue
            $options.Keys | Should -Not -Contain SharePointSiteId
            $options.Keys | Should -Not -Contain SharePointInspectAll
            $options.Keys | Should -Not -Contain SharePointInspectSites
            $script:siteDisplay | Should -Match 'Paste at most 25 site URLs or IDs'
        }
    }

    Context 'when user quits at confirmation step' {
        BeforeAll {
            # With PreSelectedSections and PreSelectedOutputFolder, we skip sections and output steps.
            # We still need to respond to: Tenant, Auth, Report Options, Confirm.
            $script:readHostCallCount = 0
            Mock Read-Host {
                $script:readHostCallCount++
                switch ($script:readHostCallCount) {
                    1 { return 'testtenant.onmicrosoft.com' }  # Tenant step
                    2 { return '1' }                           # Auth: Interactive
                    3 { return '' }                            # UPN: skip
                    4 { return '' }                            # Report options: accept defaults
                    5 { return 'Q' }                           # Confirm: quit
                    default { return '' }
                }
            }

            $script:result = Show-InteractiveWizard `
                -PreSelectedSections @('Identity', 'Email') `
                -PreSelectedOutputFolder '.\TestOutput'
        }

        It 'should return null when user quits' {
            $result | Should -BeNullOrEmpty
        }
    }

    Context 'when user confirms with valid mocked inputs' {
        BeforeAll {
            $script:readHostCallCount = 0
            Mock Read-Host {
                $script:readHostCallCount++
                switch ($script:readHostCallCount) {
                    1 { return 'contoso.onmicrosoft.com' }  # Tenant
                    2 { return '4' }                        # Auth: Skip (already connected)
                    3 { return '' }                         # Report options: accept
                    4 { return '' }                         # Confirm: begin
                    default { return '' }
                }
            }
            Mock Clear-Host { }
            Mock Test-Path { return $false }

            $script:result = Show-InteractiveWizard `
                -PreSelectedSections @('Identity', 'Security') `
                -PreSelectedOutputFolder '.\Output'
        }

        It 'should return a hashtable' {
            $result | Should -BeOfType [hashtable]
        }

        It 'should include Section key with selected sections' {
            $result.ContainsKey('Section') | Should -Be $true
        }

        It 'should have Identity in selected sections' {
            $result.Section | Should -Contain 'Identity'
        }

        It 'should include OutputFolder key' {
            $result.ContainsKey('OutputFolder') | Should -Be $true
        }

        It 'should set SkipConnection when auth method is Skip' {
            $result.ContainsKey('SkipConnection') | Should -Be $true
            $result.SkipConnection | Should -Be $true
        }
    }

    Context 'when Interactive auth is chosen with a UPN' {
        BeforeAll {
            $script:readHostCallCount = 0
            Mock Read-Host {
                $script:readHostCallCount++
                switch ($script:readHostCallCount) {
                    1 { return 'contoso.onmicrosoft.com' }       # Tenant
                    2 { return '1' }                             # Auth: Interactive
                    3 { return 'admin@contoso.onmicrosoft.com' } # UPN
                    4 { return '' }                              # Report options
                    5 { return '' }                              # Confirm
                    default { return '' }
                }
            }
            Mock Clear-Host { }
            Mock Test-Path { return $false }

            $script:result = Show-InteractiveWizard `
                -PreSelectedSections @('Email') `
                -PreSelectedOutputFolder '.\Out'
        }

        It 'should set UserPrincipalName in result' {
            $result.ContainsKey('UserPrincipalName') | Should -Be $true
            $result.UserPrincipalName | Should -Be 'admin@contoso.onmicrosoft.com'
        }
    }

    Context 'when DeviceCode auth is chosen' {
        BeforeAll {
            $script:readHostCallCount = 0
            Mock Read-Host {
                $script:readHostCallCount++
                switch ($script:readHostCallCount) {
                    1 { return 'contoso.onmicrosoft.com' }  # Tenant
                    2 { return '2' }                        # Auth: DeviceCode
                    3 { return '' }                         # Report options
                    4 { return '' }                         # Confirm
                    default { return '' }
                }
            }
            Mock Clear-Host { }
            Mock Test-Path { return $false }

            $script:result = Show-InteractiveWizard `
                -PreSelectedSections @('Identity') `
                -PreSelectedOutputFolder '.\Out'
        }

        It 'should set UseDeviceCode in result' {
            $result.ContainsKey('UseDeviceCode') | Should -Be $true
            $result.UseDeviceCode | Should -Be $true
        }
    }

    Context 'when TenantId is provided in tenant step' {
        BeforeAll {
            $script:readHostCallCount = 0
            Mock Read-Host {
                $script:readHostCallCount++
                switch ($script:readHostCallCount) {
                    1 { return 'mytenant.onmicrosoft.com' }  # Tenant
                    2 { return '4' }                         # Auth: Skip
                    3 { return '' }                          # Report options
                    4 { return '' }                          # Confirm
                    default { return '' }
                }
            }
            Mock Clear-Host { }
            Mock Test-Path { return $false }

            $script:result = Show-InteractiveWizard `
                -PreSelectedSections @('Identity') `
                -PreSelectedOutputFolder '.\Out'
        }

        It 'should set TenantId from user input' {
            $result.ContainsKey('TenantId') | Should -Be $true
            $result.TenantId | Should -Be 'mytenant.onmicrosoft.com'
        }
    }

    Context 'when CompactReport is toggled on' {
        BeforeAll {
            $script:readHostCallCount = 0
            Mock Read-Host {
                $script:readHostCallCount++
                switch ($script:readHostCallCount) {
                    1 { return 'contoso.onmicrosoft.com' }  # Tenant
                    2 { return '4' }                        # Auth: Skip
                    3 { return '1' }                        # Toggle option 1 (CompactReport on)
                    4 { return '' }                         # Accept report options
                    5 { return '' }                         # Confirm
                    default { return '' }
                }
            }
            Mock Clear-Host { }
            Mock Test-Path { return $false }

            $script:result = Show-InteractiveWizard `
                -PreSelectedSections @('Identity') `
                -PreSelectedOutputFolder '.\Out'
        }

        It 'should set CompactReport when toggled on' {
            $result.ContainsKey('CompactReport') | Should -Be $true
            $result.CompactReport | Should -Be $true
        }
    }
}
