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
        function Get-ConnectionInformation { }
        function Test-GraphPermissions {
            param([string[]]$RequiredScopes, $SectionScopeMap, $ActiveSections, $OutputFolder, [switch]$SkipPurview, $IssueList)
        }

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
            Mock Get-Command { }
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
        It 'disconnects Exchange for a sign-in check without capturing audit evidence in preflight-only mode' {
            $PreflightOnly = $true
            Mock Disconnect-ExchangeOnline { }
            Mock Get-ConnectionInformation { @() }
            Connect-RequiredService -Services Purview -SectionName Security
            $assessmentEvidence.ContainsKey('ExchangeAudit') | Should -BeFalse
            $connectedServices | Should -Contain Purview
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

        It 'checks the scopes actually requested for an Email-only run and forwards SkipPurview' {
            $script:graphPermissionsChecked = $false
            $Section = @('Email')
            $graphScopes = $null
            $sectionScopeMap = @{}
            $SkipPurview = $true
            Mock Test-GraphPermissions { }
            Connect-RequiredService -Services ExchangeOnline -SectionName Email
            Should -Invoke Test-GraphPermissions -Times 1 -Exactly -ParameterFilter {
                $RequiredScopes.Count -eq 1 -and $RequiredScopes -contains 'Organization.Read.All' -and
                    $ActiveSections -contains 'Email' -and $SkipPurview
            }
            $failedServices.Count | Should -Be 0
        }

        It 'warns about a failed Graph permission check and keeps the working connection' {
            $script:graphPermissionsChecked = $false
            $Section = @('Email')
            $sectionScopeMap = @{}
            Mock Test-GraphPermissions { throw 'Lookup unavailable' }
            Connect-RequiredService -Services ExchangeOnline -SectionName Email
            Should -Invoke Write-Host -ParameterFilter { $Object -like '*permission checks*Lookup unavailable*' }
            Should -Invoke Write-AssessmentLog -ParameterFilter { $Level -eq 'WARN' -and $Message -like '*permission checks*Lookup unavailable*' }
            ($connectionOrder -join ',') | Should -Be 'Graph,ExchangeOnline'
            $failedServices.Count | Should -Be 0
            $issues[0].Description | Should -Be 'Permission checks could not finish'
        }
    }

    It 'ignores same-named commands from a stale module or an unrelated local function' {
        $access = [ordered]@{}
        $dir = Join-Path $TestDrive 'tmpEXO_fixture'
        $null = New-Item -ItemType Directory -Path $dir -Force
        $path = Join-Path $dir 'tmpEXO_fixture.psm1'
        Set-Content -LiteralPath $path -Value @"
function Get-Label { throw 'Not a collection run' }
function Get-LabelPolicy { throw 'Not a collection run' }
function Get-AutoSensitivityLabelPolicy { throw 'Not a collection run' }
function Get-ProtectionAlert { throw 'Not a collection run' }
function Get-SupervisoryReviewPolicyV2 { throw 'Not a collection run' }
function Get-RetentionCompliancePolicy { throw 'Not a collection run' }
"@
        $current = Import-Module -Name $path -Scope Local -PassThru
        $stale = New-Module -Name tmpEXO_old -ScriptBlock {
            function Get-DlpComplianceRule { throw 'Must never call a stale command.' }
        } | Import-Module -Scope Local -PassThru
        function Get-DlpCompliancePolicy { throw 'Must never call an unrelated function.' }
        try {
            $script:moduleDir = $current.ModuleBase
            Mock Get-ConnectionInformation {
                [pscustomobject]@{ State = 'Connected'; IsEopSession = $true; TenantID = 'tenant-fixture'; ModuleName = $script:moduleDir }
                [pscustomobject]@{ State = 'Disconnected'; IsEopSession = $true; ModuleName = 'tmpEXO_old' }
                [pscustomobject]@{ State = 'Connected'; IsEopSession = $false; ModuleName = 'tmpEXO_exchange' }
            }
            Write-WorkloadCommandWarning -Service Purview -ActiveSections Security,SOC2 -ExpectedTenantId 'tenant-fixture' -WorkloadAccess $access
            $access.Purview.missing | Should -Be @('Get-DlpCompliancePolicy', 'Get-DlpComplianceRule')
            $access.Purview.bySection.SOC2 | Should -Be @('Get-DlpCompliancePolicy')
            $access.Purview.bySection.Security | Should -Be @('Get-DlpCompliancePolicy', 'Get-DlpComplianceRule')
        }
        finally {
            Remove-Module -ModuleInfo $current, $stale -Force
        }
    }

    Context 'workload command preflight' {
        BeforeEach {
            $connectedServices = [System.Collections.Generic.List[string]]::new()
            $connectedServices.Add('Graph')
            $failedServices = [System.Collections.Generic.List[string]]::new()
            $issues = [System.Collections.Generic.List[object]]::new()
            $connectServicePath = Join-Path $TestDrive 'workload-connect.ps1'
            Set-Content -Path $connectServicePath -Value '# no-op'
            $M365Environment = 'commercial'
            $SkipPurview = $false
            $workloadAccess = [ordered]@{}
            $serviceSignIns = [ordered]@{}
            $script:resolvedTenantId = 'tenant-fixture'
            $script:visibleCommands = @()
            $script:connection = [pscustomobject]@{
                State = 'Connected'
                IsEopSession = $true
                TenantID = 'tenant-fixture'
                AppId = 'app-fixture'
                ConnectionUsedForInbuiltCmdlets = $true
                ModuleName = '/tmp/tmpEXO_fixture/tmpEXO_fixture.psm1'
                ModulePrefix = ''
            }
            Mock Get-ConnectionInformation { $script:connection }
            Mock Get-Module {
                $functions = @{}
                foreach ($name in $script:visibleCommands) { $functions[$name] = $true }
                [pscustomobject]@{
                    ModuleBase = '/tmp/tmpEXO_fixture'
                    Path = '/tmp/tmpEXO_fixture/tmpEXO_fixture.psm1'
                    ExportedFunctions = $functions
                    ExportedCmdlets = @{}
                }
            } -ParameterFilter { $Name -eq 'tmpEXO_fixture' }
            Mock Get-Module {
                [pscustomobject]@{ ExportedCmdlets = @{ 'Get-EXOMailbox' = $true } }
            } -ParameterFilter { $Name -eq 'ExchangeOnlineManagement' }
        }

        It 'names unavailable Purview commands even when the connection succeeded' {
            $Section = @('Security')
            Connect-RequiredService -Services Purview -SectionName Security
            Should -Invoke Write-Host -ParameterFilter {
                $Object -like '*Purview*Get-DlpCompliancePolicy*Get-DlpComplianceRule*Get-Label,*Get-LabelPolicy*Get-RetentionCompliancePolicy*DLP*'
            }
            Should -Invoke Write-AssessmentLog -Times 1 -Exactly -ParameterFilter {
                $Level -eq 'WARN' -and $Message -like '*Purview*Get-DlpCompliancePolicy*RBAC*licensing*Graph consent*'
            }
            $connectedServices | Should -Contain 'Purview'
            $failedServices.Count | Should -Be 0
            $serviceSignIns.Purview | Should -Be 'Connected'
            $workloadAccess.Purview.status | Should -Be 'Missing'
            $workloadAccess.Purview.sections | Should -Be @('Security')
            $workloadAccess.Purview.bySection.Security | Should -Contain 'Get-DlpComplianceRule'
            foreach ($command in 'Get-AutoSensitivityLabelPolicy','Get-ProtectionAlert','Get-SupervisoryReviewPolicyV2') {
                $workloadAccess.Purview.bySection.Security | Should -Contain $command
            }
            $workloadAccess.Purview.missing.Count | Should -Be 8
            $issues[0].ErrorMessage | Should -Match 'Get-DlpCompliancePolicy'
            $issues[0].Severity | Should -Be 'WARNING'
        }

        It 'checks only the Purview commands used by SOC2 when Security is unselected' {
            $Section = @('SOC2')
            $script:visibleCommands = @('Get-DlpCompliancePolicy', 'Get-LabelPolicy', 'Get-RetentionCompliancePolicy')
            Connect-RequiredService -Services Purview -SectionName SOC2
            Should -Invoke Get-Module -Times 1 -Exactly -ParameterFilter { $Name -eq 'tmpEXO_fixture' }
            $workloadAccess.Purview.status | Should -Be 'Available'
            $workloadAccess.Purview.bySection.SOC2.Count | Should -Be 0
            Should -Invoke Write-AssessmentLog -Times 0 -ParameterFilter { $Level -eq 'WARN' }
        }

        It 'does not request a Purview command check when Purview is skipped' {
            $Section = @('SOC2')
            $SkipPurview = $true
            Connect-RequiredService -Services Purview -SectionName SOC2
            Should -Invoke Get-Module -Times 0 -Exactly -ParameterFilter { $Name -eq 'tmpEXO_fixture' }
            $workloadAccess.Count | Should -Be 0
        }

        It 'checks Defender when Email connects first and warns once only for the affected section' {
            $Section = @('Email', 'Security')
            $script:connection.IsEopSession = $false
            $script:visibleCommands = @('Get-OrganizationConfig', 'Get-TransportRule', 'Get-AntiPhishPolicy', 'Get-SafeLinksPolicy')
            Connect-RequiredService -Services ExchangeOnline -SectionName Email
            Connect-RequiredService -Services ExchangeOnline -SectionName Security
            $workloadAccess.ExchangeOnline.status | Should -Be 'Missing'
            $workloadAccess.ExchangeOnline.bySection.Email.Count | Should -Be 0
            $workloadAccess.ExchangeOnline.bySection.Security | Should -Be @('Get-SafeAttachmentPolicy')
            $workloadAccess.ExchangeOnline.missing | Should -Be @('Get-SafeAttachmentPolicy')
            Should -Invoke Write-AssessmentLog -Times 1 -Exactly -ParameterFilter {
                $Level -eq 'WARN' -and $Message -like '*Exchange Online*Get-SafeAttachmentPolicy*Security (Defender)*' -and
                    $Message -notmatch 'Email|Get-TransportRule|Inventory|Compromise'
            }
            $failedServices.Count | Should -Be 0
        }

        It 'reports missing commands only for the selected Exchange section <area>' -ForEach @(
            @{ area = 'Email'; missing = 'Get-TransportRule'; unrelated = 'Defender|Inventory|Compromise' }
            @{ area = 'Inventory'; missing = 'Get-DistributionGroup'; unrelated = 'Defender|Email|Compromise' }
            @{ area = 'Compromise'; missing = 'Search-UnifiedAuditLog'; unrelated = 'Defender|Email|Inventory' }
        ) {
            $Section = @($area)
            $script:connection.IsEopSession = $false
            Connect-RequiredService -Services ExchangeOnline -SectionName $area
            Should -Invoke Write-AssessmentLog -ParameterFilter {
                $Level -eq 'WARN' -and $Message -match $missing -and $Message -match $area -and $Message -notmatch $unrelated
            }
        }

        It 'records unverified access without failing a successful sign-in for <reason>' -ForEach @(
            @{ reason = 'a tenant mismatch' }
            @{ reason = 'the wrong workload' }
            @{ reason = 'an unidentified tenant' }
            @{ reason = 'a different certificate application' }
            @{ reason = 'ambiguous sessions' }
            @{ reason = 'a spoofed module with the same name' }
            @{ reason = 'a missing session module' }
            @{ reason = 'a prefixed session' }
        ) {
            $Section = @('Security')
            switch ($reason) {
                'a tenant mismatch' { $script:connection.TenantID = 'different-tenant' }
                'the wrong workload' { $script:connection.IsEopSession = $false }
                'an unidentified tenant' { $script:resolvedTenantId = $null; Mock Get-MgContext { $null } }
                'a different certificate application' { $ClientId = 'different-app'; $CertificateThumbprint = 'test-thumb' }
                'ambiguous sessions' { Mock Get-ConnectionInformation { @($script:connection, $script:connection) } }
                'a spoofed module with the same name' { $script:connection.ModuleName = '/elsewhere/tmpEXO_fixture' }
                'a missing session module' { Mock Get-Module { @() } -ParameterFilter { $Name -eq 'tmpEXO_fixture' } }
                'a prefixed session' { $script:connection.ModulePrefix = 'Another' }
            }
            Connect-RequiredService -Services Purview -SectionName Security
            $serviceSignIns.Purview | Should -Be 'Connected'
            $workloadAccess.Purview.status | Should -Be 'Unverified'
            $workloadAccess.Purview.missing.Count | Should -Be 0
            $workloadAccess.Purview.bySection.Security.Count | Should -Be 0
            $issues[0].ErrorMessage | Should -Match 'could not be verified'
            $failedServices.Count | Should -Be 0
        }

        It 'does not count a proxy for an unavailable native Exchange cmdlet' {
            $Section = @('Email')
            $script:connection.IsEopSession = $false
            $script:visibleCommands = @('Get-EXOMailbox', 'Get-OrganizationConfig', 'Get-TransportRule')
            Mock Get-Module { [pscustomobject]@{ ExportedCmdlets = @{} } } -ParameterFilter { $Name -eq 'ExchangeOnlineManagement' }
            Connect-RequiredService -Services ExchangeOnline -SectionName Email
            $workloadAccess.ExchangeOnline.missing | Should -Be @('Get-EXOMailbox')
        }

        It 'uses the native Exchange cmdlet only when the session is designated for native commands' {
            $Section = @('Email')
            $script:connection.IsEopSession = $false
            $script:connection.ConnectionUsedForInbuiltCmdlets = $false
            $script:visibleCommands = @('Get-OrganizationConfig', 'Get-TransportRule')
            Connect-RequiredService -Services ExchangeOnline -SectionName Email
            $workloadAccess.ExchangeOnline.status | Should -Be 'Unverified'
            $workloadAccess.ExchangeOnline.missing.Count | Should -Be 0
        }

        It 'keeps the session usable when command discovery fails' {
            $Section = @('Security')
            Mock Get-ConnectionInformation { throw 'Discovery failed' }
            Connect-RequiredService -Services Purview -SectionName Security
            Should -Invoke Write-AssessmentLog -ParameterFilter { $Level -eq 'WARN' -and $Message -like '*could not be verified*Discovery failed*' }
            $connectedServices | Should -Contain 'Purview'
            $failedServices.Count | Should -Be 0
            $issues[0].ErrorMessage | Should -Match 'could not be verified.*Discovery failed'
            $issues[0].Severity | Should -Be 'WARNING'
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

    Context 'when an earlier run left Exchange sessions open' {
        BeforeEach {
            $connectedServices = [System.Collections.Generic.List[string]]::new()
            $connectedServices.Add('Graph')
            $failedServices = [System.Collections.Generic.List[string]]::new()
            $issues = [System.Collections.Generic.List[object]]::new()
            $connectServicePath = Join-Path $TestDrive 'leftover-connect.ps1'
            Set-Content -Path $connectServicePath -Value 'param($Service, [switch]$DisableWAM) $sequence.Add("connect")'
            $M365Environment = 'commercial'
            $sequence = [System.Collections.Generic.List[string]]::new()
            Mock Write-WorkloadCommandWarning { }
            Mock Get-Module { [PSCustomObject]@{ Name = 'ExchangeOnlineManagement' } } -ParameterFilter { $Name -eq 'ExchangeOnlineManagement' }
            Mock Get-ConnectionInformation { [PSCustomObject]@{ State = 'Connected'; IsEopSession = $false } }
            Mock Disconnect-ExchangeOnline { $sequence.Add('disconnect') }
        }

        It 'closes them before connecting <_>' -ForEach @('ExchangeOnline', 'Purview') {
            Connect-RequiredService -Services @($_) -SectionName 'Email'
            $sequence -join ',' | Should -Be 'disconnect,connect'
            $connectedServices | Should -Contain $_
        }

        It 'does not disconnect when no session is open' {
            Mock Get-ConnectionInformation { }
            Connect-RequiredService -Services @('ExchangeOnline') -SectionName 'Email'
            $sequence -join ',' | Should -Be 'connect'
        }

        It 'does not load the Exchange module to look for sessions' {
            Mock Get-Module { } -ParameterFilter { $Name -eq 'ExchangeOnlineManagement' }
            Connect-RequiredService -Services @('ExchangeOnline') -SectionName 'Email'
            Should -Invoke Get-ConnectionInformation -Times 0 -Exactly
            $sequence -join ',' | Should -Be 'connect'
        }

        It 'still connects when the earlier session cannot be closed' {
            Mock Disconnect-ExchangeOnline { throw 'Session is busy' }
            Connect-RequiredService -Services @('ExchangeOnline') -SectionName 'Email'
            $connectedServices | Should -Contain 'ExchangeOnline'
            Should -Invoke Write-AssessmentLog -ParameterFilter { $Level -eq 'WARN' -and $Message -like '*Session is busy*' }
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

    It 'keeps tenant and license resolution but skips collection work and renaming in preflight-only mode' {
        $Section = @('Email')
        $PreflightOnly = $true
        $script:tenantLicensesResolved = $false
        $projectRoot = Join-Path $TestDrive 'preflight'
        $null = New-Item -ItemType Directory -Path "$projectRoot/Common" -Force
        Set-Content -Path "$projectRoot/Common/Resolve-TenantLicenses.ps1" -Value 'function Resolve-TenantLicenses { @{ ActiveServicePlans = @("TEST") } }'
        function Initialize-CheckProgress { }
        function Start-ThreadJob { }
        Mock Initialize-CheckProgress { }
        Mock Start-ThreadJob { throw 'DNS jobs must not start' }
        Mock Update-ProgressStatus { }
        Mock Rename-Item { throw 'Preflight has a separate output folder' }
        $before = $script:assessmentFolder
        Connect-RequiredService -Services Graph -SectionName Email
        $script:resolvedTenantId | Should -Be 'test-id'
        $script:tenantLicenses.ActiveServicePlans | Should -Contain 'TEST'
        $script:assessmentFolder | Should -Be $before
        Should -Invoke Rename-Item -Times 0
        Should -Invoke Start-ThreadJob -Times 0
        Should -Invoke Update-ProgressStatus -Times 0
        Should -Invoke Initialize-CheckProgress -Times 0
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
