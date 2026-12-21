BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Connect-RequiredService' {
    BeforeAll {
        # Stub external commands
        function Get-MgContext { }
        function Get-MgOrganization { }
        function Disconnect-ExchangeOnline { }
        function Update-ProgressStatus { }
        function Test-GraphPermissions { }

        # Load helpers first (provides Write-AssessmentLog, Get-RecommendedAction)
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/Connect-RequiredService.ps1"

        Mock Write-Host { }
        Mock Write-AssessmentLog { }
    }

    Context 'when a service is already connected' {
        BeforeAll {
            $connectedServices = [System.Collections.Generic.List[string]]::new()
            $connectedServices.Add('Graph')
            $failedServices = [System.Collections.Generic.List[string]]::new()
            $connectServicePath = 'fake-connect.ps1'
        }

        It 'should skip without displaying a connection message' {
            Connect-RequiredService -Services @('Graph') -SectionName 'Identity'
            # If it skipped, Write-Host should not be called (no "Connecting to..." message)
            Should -Invoke Write-Host -Times 0
        }
    }

    Context 'when Exchange evidence must survive the Purview transition' {
        BeforeEach {
            $connectedServices = [System.Collections.Generic.List[string]]::new()
            $connectedServices.Add('ExchangeOnline')
            $connectedServices.Add('Graph')
            $failedServices = [System.Collections.Generic.List[string]]::new()
            $issues = [System.Collections.Generic.List[object]]::new()
            $assessmentEvidence = @{}
            $projectRoot = "$PSScriptRoot/../../src/M365-Assess"
            $connectServicePath = Join-Path $TestDrive 'capture-connect.ps1'
            Set-Content -Path $connectServicePath -Value '# no-op'
            $M365Environment = 'commercial'
            $script:resolvedTenantId = 'fixture-tenant'
            function Get-ConnectionInformation {
                [PSCustomObject]@{State='Connected';IsEopSession=$false;ModuleName='ExchangeFixture';TenantID='fixture-tenant';ConnectionUri='https://outlook.office365.com'}
            }
            Mock Get-Command { { param($ErrorAction) [PSCustomObject]@{UnifiedAuditLogIngestionEnabled=$true} } } -ParameterFilter { $Name -eq 'Get-AdminAuditLogConfig' -and $Module -eq 'ExchangeFixture' }
            Mock Disconnect-ExchangeOnline {
                $assessmentEvidence.ExchangeAudit.Enabled | Should -BeTrue
            }
        }
        It 'captures evidence before disconnecting and still connects Purview' {
            Connect-RequiredService -Services @('Purview') -SectionName 'Security'
            $assessmentEvidence.ExchangeAudit.Enabled | Should -BeTrue
            $assessmentEvidence.ExchangeAudit.TenantId | Should -Be 'fixture-tenant'
            $connectedServices | Should -Contain 'Purview'
            Should -Invoke Disconnect-ExchangeOnline -Times 1 -Exactly
        }
        It 'records capture failure without blocking the Purview connection' {
            Mock Get-ConnectionInformation { throw 'Audit connection unavailable' }
            Mock Disconnect-ExchangeOnline { }
            Connect-RequiredService -Services @('Purview') -SectionName 'Security'
            $assessmentEvidence.ExchangeAudit.Error | Should -Match 'unavailable'
            $connectedServices | Should -Contain 'Purview'
        }
    }

    Context 'when Exchange or Purview is requested first' {
        BeforeEach {
            $connectedServices = [System.Collections.Generic.List[string]]::new()
            $failedServices = [System.Collections.Generic.List[string]]::new()
            $issues = [System.Collections.Generic.List[object]]::new()
            $connectServicePath = Join-Path $TestDrive 'ordered-connect.ps1'
            $M365Environment = 'commercial'
            $graphScopes = @('User.Read.All')
            $script:graphPermissionsChecked = $true
            $script:tenantLicensesResolved = $true
            $script:resolvedTenantDomain = 'contoso.onmicrosoft.com'
            $DisableWAM = $true
            $connectionOrder = [System.Collections.Generic.List[string]]::new()
            Set-Content $connectServicePath @'
param($Service, $Scopes, [switch]$DisableWAM)
$connectionOrder.Add($Service)
if ($Service -eq 'Graph') { $Scopes | Should -Contain 'Organization.Read.All' }
else { $DisableWAM | Should -BeTrue }
'@
        }
        It 'authenticates Graph first for <_>' -ForEach @('ExchangeOnline','Purview') {
            Connect-RequiredService -Services @($_) -SectionName Email
            ($connectionOrder -join ',') | Should -Be "Graph,$_"
        }
        It 'does not attempt EXO when Graph authentication fails' {
            Set-Content $connectServicePath 'param($Service) $connectionOrder.Add($Service); throw "Graph unavailable"'
            Connect-RequiredService -Services ExchangeOnline -SectionName Email
            ($connectionOrder -join ',') | Should -Be 'Graph'
            $failedServices | Should -Contain 'ExchangeOnline'
        }
    }

    Context 'when Exchange or Purview signs in interactively' {
        BeforeEach {
            $connectedServices = [System.Collections.Generic.List[string]]::new()
            $connectedServices.Add('Graph')
            $failedServices = [System.Collections.Generic.List[string]]::new()
            $issues = [System.Collections.Generic.List[object]]::new()
            $connectServicePath = Join-Path $TestDrive 'wam-connect.ps1'
            $M365Environment = 'commercial'
            $DisableWAM = $false
            $wamCalls = [System.Collections.Generic.List[string]]::new()
            Set-Content $connectServicePath @'
param($Service, [switch]$DisableWAM)
$wamCalls.Add("$Service|$([bool]$DisableWAM)")
'@
        }

        It 'skips the WAM broker on the first connect without -DisableWAM (MSAL #6228)' {
            Connect-RequiredService -Services ExchangeOnline -SectionName Email
            Connect-RequiredService -Services Purview -SectionName Security
            ($wamCalls -join ',') | Should -Be 'ExchangeOnline|True,Purview|True'
            $failedServices.Count | Should -Be 0
        }
    }

    Context 'when the tenant has no Teams service plan' {
        BeforeEach {
            $connectedServices = [System.Collections.Generic.List[string]]::new()
            $connectedServices.Add('Graph')
            $failedServices = [System.Collections.Generic.List[string]]::new()
            $issues = [System.Collections.Generic.List[object]]::new()
            $connectServicePath = Join-Path $TestDrive 'teams-connect.ps1'
            Set-Content -Path $connectServicePath -Value 'throw "connect attempted"'
            $M365Environment = 'commercial'
            Mock Get-Module { [PSCustomObject]@{ Name = 'MicrosoftTeams' } } -ParameterFilter { $Name -eq 'MicrosoftTeams' }
        }

        AfterEach { $script:tenantLicenses = $null }

        It 'skips the Teams sign-in when no Teams plan is active' {
            $plans = [System.Collections.Generic.HashSet[string]]::new([string[]]@('EXCHANGE_S_STANDARD', 'AAD_PREMIUM'))
            $script:tenantLicenses = @{ ActiveServicePlans = $plans }
            Connect-RequiredService -Services @('Teams') -SectionName 'Collaboration'
            Should -Invoke Write-Host -Times 0 -ParameterFilter { $Object -like '*Microsoft Teams*' }
            $failedServices | Should -Contain 'Teams'
        }

        It 'still signs in to Teams when a Teams plan is active' {
            $plans = [System.Collections.Generic.HashSet[string]]::new([string[]]@('EXCHANGE_S_STANDARD', 'TEAMS1'))
            $script:tenantLicenses = @{ ActiveServicePlans = $plans }
            Connect-RequiredService -Services @('Teams') -SectionName 'Collaboration'
            Should -Invoke Write-Host -ParameterFilter { $Object -like '*Microsoft Teams*' }
        }
    }

    Context 'when a service previously failed' {
        BeforeAll {
            $connectedServices = [System.Collections.Generic.List[string]]::new()
            $failedServices = [System.Collections.Generic.List[string]]::new()
            $failedServices.Add('ExchangeOnline')
            $connectServicePath = 'fake-connect.ps1'
        }

        It 'should skip without retrying' {
            Connect-RequiredService -Services @('ExchangeOnline') -SectionName 'Email'
            Should -Invoke Write-Host -Times 0
        }
    }

    Context 'when connecting a new service successfully' {
        BeforeAll {
            $connectedServices = [System.Collections.Generic.List[string]]::new()
            $failedServices = [System.Collections.Generic.List[string]]::new()
            $issues = [System.Collections.Generic.List[object]]::new()
            $connectServicePath = Join-Path $TestDrive 'mock-connect.ps1'
            Set-Content -Path $connectServicePath -Value '# no-op'
            $M365Environment = 'commercial'
            $graphScopes = @('User.Read.All')
            $script:graphPermissionsChecked = $false
            $Section = @('Identity')
            $sectionScopeMap = @{ 'Identity' = @('User.Read.All') }

            Mock Test-GraphPermissions { }
            Mock Get-MgOrganization {
                return [PSCustomObject]@{
                    Id              = 'test-id'
                    DisplayName     = 'Contoso'
                    VerifiedDomains = @(
                        [PSCustomObject]@{ Name = 'contoso.onmicrosoft.com'; IsInitial = $true }
                    )
                }
            }
        }

        It 'should add the service to connectedServices' {
            $serviceSignIns = [ordered]@{}
            Connect-RequiredService -Services @('Graph') -SectionName 'Identity'
            $connectedServices | Should -Contain 'Graph'
            $serviceSignIns['Graph'] | Should -Be 'Connected'
        }

        It 'should display friendly service name' {
            $connectedServices.Clear()
            $script:graphPermissionsChecked = $false
            Connect-RequiredService -Services @('Graph') -SectionName 'Identity'
            Should -Invoke Write-Host -ParameterFilter {
                $Object -like '*Microsoft Graph*'
            }
        }
    }

    Context 'when connection throws an error' {
        BeforeAll {
            $connectedServices = [System.Collections.Generic.List[string]]::new()
            $failedServices = [System.Collections.Generic.List[string]]::new()
            $issues = [System.Collections.Generic.List[object]]::new()
            $connectServicePath = Join-Path $TestDrive 'fail-connect.ps1'
            Set-Content -Path $connectServicePath -Value 'throw "Connection refused"'
            $M365Environment = 'commercial'
        }

        It 'should add the service to failedServices' {
            $serviceSignIns = [ordered]@{}
            Connect-RequiredService -Services @('ExchangeOnline') -SectionName 'Email'
            $failedServices | Should -Contain 'ExchangeOnline'
            # The report's Permissions tab shows the failed sign-in for the section.
            $serviceSignIns['ExchangeOnline'] | Should -Be 'Failed'
        }

        It 'should record an issue' {
            $issues.Count | Should -BeGreaterThan 0
            $issues[0].Severity | Should -Be 'ERROR'
        }
    }

    Context 'when EXO and Purview conflict' {
        BeforeAll {
            $connectedServices = [System.Collections.Generic.List[string]]::new()
            $connectedServices.Add('Purview')
            $failedServices = [System.Collections.Generic.List[string]]::new()
            $issues = [System.Collections.Generic.List[object]]::new()
            $connectServicePath = Join-Path $TestDrive 'mock-connect.ps1'
            Set-Content -Path $connectServicePath -Value '# no-op'
            $M365Environment = 'commercial'

            Mock Disconnect-ExchangeOnline { }
        }

        It 'should disconnect Purview before connecting ExchangeOnline' {
            Connect-RequiredService -Services @('ExchangeOnline') -SectionName 'Email'
            Should -Invoke Disconnect-ExchangeOnline -Times 1
        }

        It 'should remove Purview from connectedServices' {
            $connectedServices | Should -Not -Contain 'Purview'
        }
    }

    Context 'service display name mapping' {
        BeforeAll {
            $connectedServices = [System.Collections.Generic.List[string]]::new()
            $failedServices = [System.Collections.Generic.List[string]]::new()
            $issues = [System.Collections.Generic.List[object]]::new()
            $connectServicePath = Join-Path $TestDrive 'mock-connect.ps1'
            Set-Content -Path $connectServicePath -Value '# no-op'
            $M365Environment = 'commercial'
        }

        It 'should display "Exchange Online" for ExchangeOnline service' -ForEach @(
            @{ Service = 'ExchangeOnline'; Expected = 'Exchange Online' }
            @{ Service = 'Purview'; Expected = 'Purview' }
        ) {
            $connectedServices.Clear()
            $failedServices.Clear()
            Connect-RequiredService -Services @($Service) -SectionName 'Test'
            Should -Invoke Write-Host -ParameterFilter {
                $Object -like "*$Expected*"
            }
        }
    }
}

Describe 'Connect-RequiredService - output folder rename when -TenantId has no domain (#1070)' {
    BeforeAll {
        function Get-MgContext { }
        function Get-MgOrganization { }
        function Disconnect-ExchangeOnline { }
        function Update-ProgressStatus { }
        function Test-GraphPermissions { }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/Connect-RequiredService.ps1"

        Mock Write-Host { }
        Mock Write-AssessmentLog { }
        Mock Test-GraphPermissions { }
        Mock Get-MgOrganization {
            [PSCustomObject]@{
                Id              = 'test-id'
                DisplayName     = 'Contoso'
                VerifiedDomains = @([PSCustomObject]@{ Name = 'contoso.onmicrosoft.com'; IsInitial = $true })
            }
        }
    }

    BeforeEach {
        $connectedServices = [System.Collections.Generic.List[string]]::new()
        $failedServices = [System.Collections.Generic.List[string]]::new()
        $issues = [System.Collections.Generic.List[object]]::new()
        $connectServicePath = Join-Path $TestDrive 'noop-connect.ps1'
        Set-Content -Path $connectServicePath -Value '# no-op'
        $M365Environment = 'commercial'
        $graphScopes = @('User.Read.All')
        $Section = @('Identity')
        $sectionScopeMap = @{ 'Identity' = @('User.Read.All') }
        $projectRoot = Join-Path $TestDrive 'no-project-root'
        $script:graphPermissionsChecked = $true
        $script:tenantLicensesResolved = $true
        $script:resolvedTenantDomain = $null
        $script:domainPrefix = ''

        $OutputFolder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $timestamp = '20261214_120000'
        $assessmentFolder = Join-Path $OutputFolder "Assessment_$timestamp"
        $null = New-Item -Path $assessmentFolder -ItemType Directory -Force
        $script:assessmentFolder = $assessmentFolder
        $script:logFileName = '_Assessment-Log.txt'
        $script:logFilePath = Join-Path $assessmentFolder $script:logFileName
        Set-Content -Path $script:logFilePath -Value "  Domain:   `n"
    }

    It 'renames the folder and records the new path in script scope' {
        Connect-RequiredService -Services @('Graph') -SectionName 'Identity'
        $expected = Join-Path $OutputFolder "Assessment_${timestamp}_contoso"
        Test-Path -LiteralPath $expected | Should -BeTrue
        $script:assessmentFolder | Should -Be $expected
        $script:logFilePath | Should -Be (Join-Path $expected '_Assessment-Log_contoso.txt')
    }

    It 'leaves the caller-scope path stale, so the caller must re-read script scope' {
        # Documents the contract Invoke-M365Assessment relies on: the caller's local
        # $assessmentFolder is not updated by the function.
        $before = $assessmentFolder
        Connect-RequiredService -Services @('Graph') -SectionName 'Identity'
        $assessmentFolder | Should -Be $before
        Test-Path -LiteralPath $before | Should -BeFalse
    }
}

Describe 'Invoke-M365Assessment - re-reads the output folder after connecting (#1070)' {
    BeforeAll {
        $scriptPath = "$PSScriptRoot/../../src/M365-Assess/Invoke-M365Assessment.ps1"
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$null, [ref]$null)
        $connectCalls = @($ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.CommandAst] -and
            $node.GetCommandName() -eq 'Connect-RequiredService'
        }, $true))
    }

    It 'calls Connect-RequiredService at least once' {
        $connectCalls.Count | Should -BeGreaterThan 0
    }

    It 'seeds $script:assessmentFolder when the folder is created' {
        (Get-Content -Raw -Path $scriptPath) | Should -Match '(?m)^\s*\$script:assessmentFolder\s*=\s*\$assessmentFolder\s*$'
    }

    It 'follows every Connect-RequiredService call with $assessmentFolder = $script:assessmentFolder' {
        foreach ($call in $connectCalls) {
            $statement = $call.Parent
            $block = $statement.Parent
            $statements = @($block.Statements)
            $index = [array]::IndexOf($statements, $statement)
            $index | Should -BeGreaterOrEqual 0
            $next = $statements[$index + 1]
            "$next" | Should -Match '^\$assessmentFolder\s*=\s*\$script:assessmentFolder$' `
                -Because "line $($call.Extent.StartLineNumber) must re-read the folder path after a possible rename"
        }
    }
}
