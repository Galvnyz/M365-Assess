BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Get-SecureScoreReport' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"

        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        function Get-MgSecuritySecureScore { }
        function Get-MgSecuritySecureScoreControlProfile { }
        Mock Import-Module { }

        Mock Get-MgSecuritySecureScore {
            return @(
                [PSCustomObject]@{
                    CurrentScore             = 72
                    MaxScore                 = 100
                    CreatedDateTime          = (Get-Date).AddDays(-1)
                    AverageComparativeScores = @(
                        [PSCustomObject]@{ Basis = 'AllTenants'; AverageScore = 55 }
                    )
                    ControlScores            = @(
                        [PSCustomObject]@{
                            ControlName  = 'MFARegistrationV2'
                            Score        = 10
                            Description  = 'Register all users for MFA'
                            ControlCategory = 'Identity'
                        },
                        [PSCustomObject]@{
                            ControlName  = 'AdminMFAV2'
                            Score        = 10
                            Description  = 'Require MFA for admins'
                            ControlCategory = 'Identity'
                        }
                    )
                }
            )
        }

        Mock Get-MgSecuritySecureScoreControlProfile {
            return @(
                [PSCustomObject]@{
                    Id               = 'MFARegistrationV2'
                    MaxScore         = 10
                    ImplementationCost = 'Low'
                    UserImpact         = 'Low'
                    Rank               = 1
                    Threats            = @('AccountBreach')
                    RemediationImpact  = 'High'
                }
            )
        }

        $script:result = & "$PSScriptRoot/../../src/M365-Assess/Security/Get-SecureScoreReport.ps1"
    }

    It 'Should return Secure Score data' {
        $script:result | Should -Not -BeNullOrEmpty
    }

    It 'Should include current score percentage' {
        $script:result.CurrentScore | Should -Be 72
    }

    It 'Should include max score' {
        $script:result.MaxScore | Should -Be 100
    }

    It 'Should include percentage calculation' {
        $script:result.Percentage | Should -Be 72
    }

    It 'Should include average comparative score' {
        $script:result.AverageComparativeScore | Should -Be 55
    }
}

Describe 'Get-SecureScoreReport - AdditionalProperties fallback' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"

        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        function Get-MgSecuritySecureScore { }
        Mock Import-Module { }

        Mock Get-MgSecuritySecureScore {
            return @(
                [PSCustomObject]@{
                    CurrentScore             = 60
                    MaxScore                 = 100
                    CreatedDateTime          = (Get-Date).AddDays(-1)
                    AverageComparativeScores = @(
                        [PSCustomObject]@{
                            Basis              = $null
                            AverageScore       = $null
                            AdditionalProperties = @{
                                'basis'        = 'AllTenants'
                                'averageScore' = 48.2
                            }
                        }
                    )
                    ControlScores            = @()
                }
            )
        }

        $script:result = & "$PSScriptRoot/../../src/M365-Assess/Security/Get-SecureScoreReport.ps1"
    }

    It 'Should extract average from AdditionalProperties' {
        $script:result.AverageComparativeScore | Should -Be 48.2
    }
}

Describe 'Get-SecureScoreReport - MicrosoftScore split with pagination' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"

        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        function Get-MgSecuritySecureScore { }
        function Invoke-MgGraphRequest { }  # stub so Mock can intercept the REST call
        Mock Import-Module { }

        Mock Get-MgSecuritySecureScore {
            return @(
                [PSCustomObject]@{
                    CurrentScore             = 30
                    MaxScore                 = 100
                    CreatedDateTime          = (Get-Date).AddDays(-1)
                    AverageComparativeScores = @(
                        [PSCustomObject]@{ Basis = 'AllTenants'; AverageScore = 50 }
                    )
                    ControlScores = @(
                        [PSCustomObject]@{ ControlName = 'CustomerControl1'; Score = 20; AdditionalProperties = @{} }
                        [PSCustomObject]@{ ControlName = 'ProviderControl1'; Score = 5;  AdditionalProperties = @{} }
                        [PSCustomObject]@{ ControlName = 'ProviderControl2'; Score = 5;  AdditionalProperties = @{} }
                    )
                }
            )
        }

        # Page 1 returns ProviderControl1 and a nextLink; page 2 returns ProviderControl2
        $script:profilePage = 0
        Mock Invoke-MgGraphRequest {
            $script:profilePage++
            if ($script:profilePage -le 1) {
                return @{
                    'value'           = @(
                        @{ id = 'CustomerControl1'; actionType = 'Config' }
                        @{ id = 'ProviderControl1'; actionType = 'ProviderGenerated' }
                    )
                    '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/security/secureScoreControlProfiles?page=2'
                }
            }
            return @{
                'value'           = @( @{ id = 'ProviderControl2'; actionType = 'ProviderGenerated' } )
                '@odata.nextLink' = $null
            }
        }

        $script:result = & "$PSScriptRoot/../../src/M365-Assess/Security/Get-SecureScoreReport.ps1"
    }

    It 'includes ProviderGenerated controls from subsequent pages in MicrosoftScore' {
        # ProviderControl1 is on page 1, ProviderControl2 on page 2 (via nextLink).
        # If paging were not followed, MicrosoftScore would be 5 (page 1 only).
        $latest = @($script:result)[0]
        $latest.MicrosoftScore | Should -Be 10
    }

    It 'MicrosoftScore sums only ProviderGenerated earned points' {
        $latest = @($script:result)[0]
        $latest.MicrosoftScore | Should -Be 10
    }

    It 'CustomerScore sums only non-ProviderGenerated earned points' {
        $latest = @($script:result)[0]
        $latest.CustomerScore | Should -Be 20
    }

    It 'MicrosoftScore + CustomerScore equals CurrentScore' {
        $latest = @($script:result)[0]
        ([double]$latest.MicrosoftScore + [double]$latest.CustomerScore) | Should -Be 30
    }
}

# Issue #1456: the details are on the control profile, not on the score.
Describe 'Get-SecureScoreReport - improvement actions' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"

        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        function Get-MgSecuritySecureScore { }
        function Invoke-MgGraphRequest { }
        Mock Import-Module { }
        Mock Get-MgSecuritySecureScore {
            [PSCustomObject]@{
                CurrentScore = 8; MaxScore = 14; CreatedDateTime = (Get-Date); AverageComparativeScores = @()
                ControlScores = @(
                    [PSCustomObject]@{ ControlName = 'scid_1'; Score = 8; AdditionalProperties = @{ scoreInPercentage = 88.9; implementationStatus = '3/12 exposed devices' } }
                    [PSCustomObject]@{ ControlName = 'gone_1'; Score = 0; AdditionalProperties = @{} }
                )
            }
        }
        Mock Invoke-MgGraphRequest {
            @{ value = @(@{
                id = 'scid_1'; title = 'Turn on  <b>real-time</b> protection &amp; scanning'; controlCategory = 'Device'; maxScore = 9.0; userImpact = 'Low'
                implementationCost = 'Moderate'; threats = @('Data Exfiltration', 'Elevation of Privilege'); remediation = '<p>Open the policy.</p>'
                actionUrl = 'https://security.microsoft.com/x'; actionType = 'Config'
            }) }
        }
        $script:path = Join-Path $TestDrive 'actions.csv'
        $null = & "$PSScriptRoot/../../src/M365-Assess/Security/Get-SecureScoreReport.ps1" -OutputPath (Join-Path $TestDrive 'score.csv') -ImprovementActionsPath $script:path
        $script:rows = Import-Csv -LiteralPath $script:path
    }

    It 'fills in the title, category, maximum points and guidance from the profile' {
        $row = $script:rows[0]
        $row.ActionName | Should -Be 'scid_1'
        $row.Title | Should -Be 'Turn on real-time protection & scanning'
        $row.Category | Should -Be 'Device'
        [double]$row.MaxScore | Should -Be 9
        $row.UserImpact | Should -Be 'Low'
        $row.ImplementationCost | Should -Be 'Moderate'
        $row.Threats | Should -Be 'Data Exfiltration; Elevation of Privilege'
        $row.Remediation | Should -Be 'Open the policy.'
        $row.ActionUrl | Should -Be 'https://security.microsoft.com/x'
        $row.ImplementationStatus | Should -Be '3/12 exposed devices'
    }

    It 'leaves the maximum empty instead of 0 when there is no profile' {
        $script:rows[1].ActionName | Should -Be 'gone_1'
        $script:rows[1].Title | Should -BeNullOrEmpty
        $script:rows[1].MaxScore | Should -BeNullOrEmpty
    }
}

Describe 'Get-SecureScoreReport - No Data' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"

        function Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        function Get-MgSecuritySecureScore { }
        Mock Import-Module { }
        Mock Get-MgSecuritySecureScore { return @() }
    }

    It 'Should handle empty Secure Score gracefully' {
        $result = & "$PSScriptRoot/../../src/M365-Assess/Security/Get-SecureScoreReport.ps1" -WarningAction SilentlyContinue
        $result | Should -BeNullOrEmpty
    }
}

Describe 'Get-SecureScoreReport - access denied (#1247)' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"

        function Get-MgContext { return @{ TenantId = 'test-tenant-id'; Environment = 'USGov' } }
        function Get-MgSecuritySecureScore { }
        Mock Import-Module { }
        Mock Get-MgSecuritySecureScore { throw '199 - "Microsoft/SecureScore/403/0" Status: 403 (Forbidden)' }
    }

    It 'names the permission and the reader roles in the error' {
        # The script runs with ErrorActionPreference Stop, so Write-Error throws
        $err = $null
        try { & "$PSScriptRoot/../../src/M365-Assess/Security/Get-SecureScoreReport.ps1" } catch { $err = $_ }
        "$err" | Should -Match 'HTTP 403'
        "$err" | Should -Match 'SecurityEvents\.Read\.All'
        "$err" | Should -Match 'Security Reader'
    }
}
