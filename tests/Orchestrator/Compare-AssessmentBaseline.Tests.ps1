BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Compare-AssessmentBaseline' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/Compare-AssessmentBaseline.ps1"

        # Shared: current assessment folder
        $script:currentFolder = Join-Path -Path $TestDrive -ChildPath 'Current'
        $null = New-Item -Path $script:currentFolder -ItemType Directory -Force

        # Shared: baseline folder
        $script:baselineFolder = Join-Path -Path $TestDrive -ChildPath 'Baseline'
        $null = New-Item -Path $script:baselineFolder -ItemType Directory -Force

        # Write baseline metadata (required; excluded from JSON comparison by name filter)
        @{ label = 'Q1-2026'; tenant = 'test'; timestamp = '2026-01-01T00:00:00Z' } |
            ConvertTo-Json | Set-Content -Path (Join-Path -Path $script:baselineFolder -ChildPath 'manifest.json') -Encoding UTF8
    }

    Context 'when baseline folder does not exist' {
        It 'should return an empty array and emit an error' {
            $ErrorActionPreference = 'Continue'
            $result = Compare-AssessmentBaseline `
                -AssessmentFolder $script:currentFolder `
                -BaselineFolder (Join-Path -Path $TestDrive -ChildPath 'NonExistent') `
                2>$null
            @($result).Count | Should -Be 0
        }
    }

    Context 'when a check regressed (Pass -> Fail)' {
        BeforeAll {
            # Baseline JSON
            @(
                [PSCustomObject]@{ CheckId = 'ENTRA-MFA-001'; Setting = 'MFA required'; Status = 'Pass'; CurrentValue = 'Enabled'; Category = 'Identity' }
            ) | ConvertTo-Json -Depth 5 |
                Set-Content -Path (Join-Path -Path $script:baselineFolder -ChildPath '10a-Entra-Security-Config.json') -Encoding UTF8

            # Current CSV
            @(
                [PSCustomObject]@{ CheckId = 'ENTRA-MFA-001'; Setting = 'MFA required'; Status = 'Fail'; CurrentValue = 'Disabled'; Category = 'Identity' }
            ) | Export-Csv -Path (Join-Path -Path $script:currentFolder -ChildPath '10a-Entra-Security-Config.csv') -Encoding UTF8
        }

        It 'should detect a Regressed change' {
            $result = @(Compare-AssessmentBaseline -AssessmentFolder $script:currentFolder -BaselineFolder $script:baselineFolder)
            $regressed = $result | Where-Object { $_.ChangeType -eq 'Regressed' -and $_.CheckId -eq 'ENTRA-MFA-001' }
            $regressed | Should -Not -BeNullOrEmpty
            $regressed.PreviousStatus | Should -Be 'Pass'
            $regressed.CurrentStatus  | Should -Be 'Fail'
        }
    }

    Context 'when a check improved (Fail -> Pass)' {
        BeforeAll {
            $baselineDir = Join-Path -Path $TestDrive -ChildPath 'BaselineImproved'
            $currentDir  = Join-Path -Path $TestDrive -ChildPath 'CurrentImproved'
            $null = New-Item -Path $baselineDir -ItemType Directory -Force
            $null = New-Item -Path $currentDir  -ItemType Directory -Force

            @{ label = 'test' } | ConvertTo-Json |
                Set-Content -Path (Join-Path -Path $baselineDir -ChildPath 'manifest.json') -Encoding UTF8

            @(
                [PSCustomObject]@{ CheckId = 'ENTRA-CA-001'; Setting = 'CA policy'; Status = 'Fail'; CurrentValue = 'Disabled'; Category = 'Access' }
            ) | ConvertTo-Json -Depth 5 |
                Set-Content -Path (Join-Path -Path $baselineDir -ChildPath '11a-CA-Security-Config.json') -Encoding UTF8

            @(
                [PSCustomObject]@{ CheckId = 'ENTRA-CA-001'; Setting = 'CA policy'; Status = 'Pass'; CurrentValue = 'Enabled'; Category = 'Access' }
            ) | Export-Csv -Path (Join-Path -Path $currentDir -ChildPath '11a-CA-Security-Config.csv') -Encoding UTF8

            $script:improvedResult = @(Compare-AssessmentBaseline -AssessmentFolder $currentDir -BaselineFolder $baselineDir)
        }

        It 'should detect an Improved change' {
            $improved = $script:improvedResult | Where-Object { $_.ChangeType -eq 'Improved' }
            $improved | Should -Not -BeNullOrEmpty
            $improved.PreviousStatus | Should -Be 'Fail'
            $improved.CurrentStatus  | Should -Be 'Pass'
        }
    }

    Context 'when a check is new (in current only)' {
        BeforeAll {
            $baselineDir = Join-Path -Path $TestDrive -ChildPath 'BaselineNew'
            $currentDir  = Join-Path -Path $TestDrive -ChildPath 'CurrentNew'
            $null = New-Item -Path $baselineDir -ItemType Directory -Force
            $null = New-Item -Path $currentDir  -ItemType Directory -Force

            @{ label = 'test' } | ConvertTo-Json |
                Set-Content -Path (Join-Path -Path $baselineDir -ChildPath 'manifest.json') -Encoding UTF8

            # Baseline has no matching check
            @(
                [PSCustomObject]@{ CheckId = 'ENTRA-OLD-001'; Setting = 'Old check'; Status = 'Pass'; CurrentValue = 'Yes'; Category = 'Identity' }
            ) | ConvertTo-Json -Depth 5 |
                Set-Content -Path (Join-Path -Path $baselineDir -ChildPath '10a-Entra-Security-Config.json') -Encoding UTF8

            @(
                [PSCustomObject]@{ CheckId = 'ENTRA-OLD-001'; Setting = 'Old check'; Status = 'Pass'; CurrentValue = 'Yes'; Category = 'Identity' }
                [PSCustomObject]@{ CheckId = 'ENTRA-NEW-001'; Setting = 'New check'; Status = 'Pass'; CurrentValue = 'Yes'; Category = 'Identity' }
            ) | Export-Csv -Path (Join-Path -Path $currentDir -ChildPath '10a-Entra-Security-Config.csv') -Encoding UTF8

            $script:newResult = @(Compare-AssessmentBaseline -AssessmentFolder $currentDir -BaselineFolder $baselineDir)
        }

        It 'should detect a New check' {
            $new = $script:newResult | Where-Object { $_.ChangeType -eq 'New' -and $_.CheckId -eq 'ENTRA-NEW-001' }
            $new | Should -Not -BeNullOrEmpty
            $new.PreviousStatus | Should -Be ''
            $new.CurrentStatus  | Should -Not -BeNullOrEmpty
        }
    }

    Context 'when a check is removed (in baseline only)' {
        BeforeAll {
            $baselineDir = Join-Path -Path $TestDrive -ChildPath 'BaselineRemoved'
            $currentDir  = Join-Path -Path $TestDrive -ChildPath 'CurrentRemoved'
            $null = New-Item -Path $baselineDir -ItemType Directory -Force
            $null = New-Item -Path $currentDir  -ItemType Directory -Force

            @{ label = 'test' } | ConvertTo-Json |
                Set-Content -Path (Join-Path -Path $baselineDir -ChildPath 'manifest.json') -Encoding UTF8

            @(
                [PSCustomObject]@{ CheckId = 'ENTRA-GONE-001'; Setting = 'Removed check'; Status = 'Pass'; CurrentValue = 'Yes'; Category = 'Identity' }
            ) | ConvertTo-Json -Depth 5 |
                Set-Content -Path (Join-Path -Path $baselineDir -ChildPath '10a-Entra-Security-Config.json') -Encoding UTF8

            # Current CSV has no checks (empty-ish — just headers — but no rows that would match)
            @(
                [PSCustomObject]@{ CheckId = 'ENTRA-MFA-001'; Setting = 'MFA'; Status = 'Pass'; CurrentValue = 'Yes'; Category = 'Identity' }
            ) | Export-Csv -Path (Join-Path -Path $currentDir -ChildPath '10a-Entra-Security-Config.csv') -Encoding UTF8

            $script:removedResult = @(Compare-AssessmentBaseline -AssessmentFolder $currentDir -BaselineFolder $baselineDir)
        }

        It 'should detect a Removed check' {
            $removed = $script:removedResult | Where-Object { $_.ChangeType -eq 'Removed' -and $_.CheckId -eq 'ENTRA-GONE-001' }
            $removed | Should -Not -BeNullOrEmpty
            $removed.CurrentStatus | Should -Be ''
        }
    }

    Context 'when a check value changed but status is unchanged' {
        BeforeAll {
            $baselineDir = Join-Path -Path $TestDrive -ChildPath 'BaselineModified'
            $currentDir  = Join-Path -Path $TestDrive -ChildPath 'CurrentModified'
            $null = New-Item -Path $baselineDir -ItemType Directory -Force
            $null = New-Item -Path $currentDir  -ItemType Directory -Force

            @{ label = 'test' } | ConvertTo-Json |
                Set-Content -Path (Join-Path -Path $baselineDir -ChildPath 'manifest.json') -Encoding UTF8

            @(
                [PSCustomObject]@{ CheckId = 'EXO-SPF-001'; Setting = 'SPF record'; Status = 'Pass'; CurrentValue = 'v=spf1 include:old.com ~all'; Category = 'Email' }
            ) | ConvertTo-Json -Depth 5 |
                Set-Content -Path (Join-Path -Path $baselineDir -ChildPath '15a-EXO-Security-Config.json') -Encoding UTF8

            @(
                [PSCustomObject]@{ CheckId = 'EXO-SPF-001'; Setting = 'SPF record'; Status = 'Pass'; CurrentValue = 'v=spf1 include:new.com ~all'; Category = 'Email' }
            ) | Export-Csv -Path (Join-Path -Path $currentDir -ChildPath '15a-EXO-Security-Config.csv') -Encoding UTF8

            $script:modifiedResult = @(Compare-AssessmentBaseline -AssessmentFolder $currentDir -BaselineFolder $baselineDir)
        }

        It 'should detect a Modified change' {
            $modified = $script:modifiedResult | Where-Object { $_.ChangeType -eq 'Modified' -and $_.CheckId -eq 'EXO-SPF-001' }
            $modified | Should -Not -BeNullOrEmpty
            $modified.PreviousValue | Should -BeLike '*old.com*'
            $modified.CurrentValue  | Should -BeLike '*new.com*'
        }
    }

    Context 'when a check is unchanged' {
        BeforeAll {
            $baselineDir = Join-Path -Path $TestDrive -ChildPath 'BaselineUnchanged'
            $currentDir  = Join-Path -Path $TestDrive -ChildPath 'CurrentUnchanged'
            $null = New-Item -Path $baselineDir -ItemType Directory -Force
            $null = New-Item -Path $currentDir  -ItemType Directory -Force

            @{ label = 'test' } | ConvertTo-Json |
                Set-Content -Path (Join-Path -Path $baselineDir -ChildPath 'manifest.json') -Encoding UTF8

            @(
                [PSCustomObject]@{ CheckId = 'ENTRA-PIM-001'; Setting = 'PIM'; Status = 'Pass'; CurrentValue = 'Enabled'; Category = 'Identity' }
            ) | ConvertTo-Json -Depth 5 |
                Set-Content -Path (Join-Path -Path $baselineDir -ChildPath '10a-Entra-Security-Config.json') -Encoding UTF8

            @(
                [PSCustomObject]@{ CheckId = 'ENTRA-PIM-001'; Setting = 'PIM'; Status = 'Pass'; CurrentValue = 'Enabled'; Category = 'Identity' }
            ) | Export-Csv -Path (Join-Path -Path $currentDir -ChildPath '10a-Entra-Security-Config.csv') -Encoding UTF8
        }

        It 'should return an empty result for identical checks' {
            $result = @(Compare-AssessmentBaseline -AssessmentFolder $currentDir -BaselineFolder $baselineDir)
            $result.Count | Should -Be 0
        }
    }

    Context 'when the section label is derived from the CSV filename' {
        BeforeAll {
            $baselineDir = Join-Path -Path $TestDrive -ChildPath 'BaselineSection'
            $currentDir  = Join-Path -Path $TestDrive -ChildPath 'CurrentSection'
            $null = New-Item -Path $baselineDir -ItemType Directory -Force
            $null = New-Item -Path $currentDir  -ItemType Directory -Force

            @{ label = 'test' } | ConvertTo-Json |
                Set-Content -Path (Join-Path -Path $baselineDir -ChildPath 'manifest.json') -Encoding UTF8

            @(
                [PSCustomObject]@{ CheckId = 'EXO-DKIM-001'; Setting = 'DKIM'; Status = 'Pass'; CurrentValue = 'Enabled'; Category = 'Email' }
            ) | ConvertTo-Json -Depth 5 |
                Set-Content -Path (Join-Path -Path $baselineDir -ChildPath '15b-Exchange-Online-Security-Config.json') -Encoding UTF8

            @(
                [PSCustomObject]@{ CheckId = 'EXO-DKIM-001'; Setting = 'DKIM'; Status = 'Fail'; CurrentValue = 'Disabled'; Category = 'Email' }
            ) | Export-Csv -Path (Join-Path -Path $currentDir -ChildPath '15b-Exchange-Online-Security-Config.csv') -Encoding UTF8
        }

        It 'should strip numeric prefix and Security-Config suffix from filename' {
            $result = @(Compare-AssessmentBaseline -AssessmentFolder $currentDir -BaselineFolder $baselineDir)
            $result[0].Section | Should -Be 'Exchange Online'
        }
    }

    Context 'pairing on base CheckId plus Setting (#1051)' {
        BeforeAll {
            function New-DriftRow {
                param([string]$CheckId, [string]$Setting, [string]$Status, [string]$Value = 'v')
                [PSCustomObject]@{ CheckId = $CheckId; Setting = $Setting; Status = $Status; CurrentValue = $Value; Category = 'CA' }
            }
            function Invoke-DriftCase {
                param([string]$Name, [object[]]$Previous, [object[]]$Current, [string]$BaselineVersion = '', [string]$CurrentVersion = '')
                $baselineDir = Join-Path -Path $TestDrive -ChildPath "B-$Name"
                $currentDir  = Join-Path -Path $TestDrive -ChildPath "C-$Name"
                $null = New-Item -Path $baselineDir -ItemType Directory -Force
                $null = New-Item -Path $currentDir  -ItemType Directory -Force
                @{ label = $Name; RegistryVersion = $BaselineVersion } | ConvertTo-Json |
                    Set-Content -Path (Join-Path $baselineDir 'manifest.json') -Encoding UTF8
                ConvertTo-Json -InputObject @($Previous) -Depth 5 |
                    Set-Content -Path (Join-Path $baselineDir '08-CA-Security-Config.json') -Encoding UTF8
                @($Current) | Export-Csv -Path (Join-Path $currentDir '08-CA-Security-Config.csv') -Encoding UTF8
                @(Compare-AssessmentBaseline -AssessmentFolder $currentDir -BaselineFolder $baselineDir -RegistryVersion $CurrentVersion)
            }
            $script:threePolicies = @(
                New-DriftRow 'CA-X-001.1' 'Policy A' 'Pass'
                New-DriftRow 'CA-X-001.2' 'Policy B' 'Fail'
                New-DriftRow 'CA-X-001.3' 'Policy C' 'Pass'
            )
        }

        It 'reports no drift when the same findings come back in a different order' {
            $reordered = @(
                New-DriftRow 'CA-X-001.1' 'Policy C' 'Pass'
                New-DriftRow 'CA-X-001.2' 'Policy A' 'Pass'
                New-DriftRow 'CA-X-001.3' 'Policy B' 'Fail'
            )
            $result = Invoke-DriftCase -Name 'reorder' -Previous $script:threePolicies -Current $reordered
            $result.Count | Should -Be 0
        }

        It 'reports exactly one removal when a policy is removed from the middle' {
            $current = @(
                New-DriftRow 'CA-X-001.1' 'Policy A' 'Pass'
                New-DriftRow 'CA-X-001.2' 'Policy C' 'Pass'
            )
            $result = Invoke-DriftCase -Name 'middle' -Previous $script:threePolicies -Current $current
            $result.Count | Should -Be 1
            $result[0].ChangeType | Should -Be 'Removed'
            $result[0].Setting | Should -Be 'Policy B'
        }

        It 'surfaces Pass to Unknown as loss of assurance' {
            $current = @(
                New-DriftRow 'CA-X-001.1' 'Policy A' 'Unknown'
                New-DriftRow 'CA-X-001.2' 'Policy B' 'Fail'
                New-DriftRow 'CA-X-001.3' 'Policy C' 'Pass'
            )
            $result = Invoke-DriftCase -Name 'unknown' -Previous $script:threePolicies -Current $current
            $result.Count | Should -Be 1
            $result[0].ChangeType | Should -Be 'AssuranceLost'
            $result[0].PreviousStatus | Should -Be 'Pass'
            $result[0].CurrentStatus | Should -Be 'Unknown'
        }

        It 'classifies Pass to <To> as loss of assurance' -ForEach @(
            @{ To = 'Skipped' }, @{ To = 'Review' }, @{ To = 'NotLicensed' }
        ) {
            $result = @(Get-AssessmentDrift -Previous @(New-DriftRow 'A-001.1' 'S' 'Pass') -Current @(New-DriftRow 'A-001.1' 'S' $To))
            $result[0].ChangeType | Should -Be 'AssuranceLost'
        }

        It 'pairs a single-row check whose Setting wording changed' {
            $result = @(Get-AssessmentDrift -Previous @(New-DriftRow 'EXO-A-001.1' 'Audit (sample of 50)' 'Pass') -Current @(New-DriftRow 'EXO-A-001.1' 'Audit (sample of 40)' 'Fail'))
            $result.Count | Should -Be 1
            $result[0].ChangeType | Should -Be 'Regressed'
        }

        It 'reports a check the current registry still defines as Removed, not SchemaRemoved, across versions' {
            $result = @(Get-AssessmentDrift -Previous @(New-DriftRow 'CA-A-001.1' 'S' 'Pass') -Current @() -CrossVersion -RegistryCheckIds 'CA-A-001')
            $result[0].ChangeType | Should -Be 'Removed'
        }

        It 'reports a check the registry dropped as SchemaRemoved across versions' {
            $result = @(Get-AssessmentDrift -Previous @(New-DriftRow 'CA-OLD-001.1' 'S' 'Pass') -Current @() -CrossVersion -RegistryCheckIds 'CA-A-001')
            $result[0].ChangeType | Should -Be 'SchemaRemoved'
        }

        It 'reports a check that the tool added as SchemaNew, with the same registry version' {
            $rows = @(New-DriftRow 'DEFENDER-ALERTS-001.1' 'Open Alerts' 'Fail')
            $added = @(Get-AssessmentDrift -Previous @() -Current $rows -PreviousVersion '3.4.0' -CurrentVersion '3.5.0')
            $added[0].ChangeType, $added[0].Note | Should -Be 'SchemaNew', 'Added in v3.5.0'
            $later = @(Get-AssessmentDrift -Previous @() -Current $rows -PreviousVersion '3.5.0' -CurrentVersion '3.6.0')
            $later[0].ChangeType | Should -Be 'New'
        }

        It 'reports a new Setting under a known check as New, not SchemaNew, across versions' {
            $result = @(Invoke-DriftCase -Name 'crossnew' -Previous @(New-DriftRow 'CA-X-001.1' 'Policy A' 'Pass') -Current @(
                New-DriftRow 'CA-X-001.1' 'Policy A' 'Pass'
                New-DriftRow 'CA-X-001.2' 'Policy D' 'Fail'
            ) -BaselineVersion '1.0' -CurrentVersion '2.0')
            $result.Count | Should -Be 1
            $result[0].ChangeType | Should -Be 'New'
        }
    }

    Context 'when a section ran on only one side (#1232)' {
        BeforeAll {
            $baselineDir = Join-Path -Path $TestDrive -ChildPath 'BaselineSections'
            $currentDir  = Join-Path -Path $TestDrive -ChildPath 'CurrentSections'
            $null = New-Item -Path $baselineDir -ItemType Directory -Force
            $null = New-Item -Path $currentDir  -ItemType Directory -Force

            @{ label = 'auto'; Sections = @('Identity', 'Compromise'); CheckCount = 3 } | ConvertTo-Json |
                Set-Content -Path (Join-Path -Path $baselineDir -ChildPath 'manifest.json') -Encoding UTF8
            @([PSCustomObject]@{ CheckId = 'ENTRA-MFA-001.1'; Setting = 'MFA'; Status = 'Pass'; CurrentValue = 'Yes'; Category = 'Identity' }) |
                ConvertTo-Json -Depth 5 | Set-Content -Path (Join-Path -Path $baselineDir -ChildPath '07b-Entra-Security-Config.json') -Encoding UTF8
            @(
                [PSCustomObject]@{ CheckId = 'IOC-INBOXRULE-001.1'; Setting = 'Inbox rules'; Status = 'Pass'; CurrentValue = 'None'; Category = 'Mailbox Indicators' }
                [PSCustomObject]@{ CheckId = 'IOC-INBOXRULE-002.1'; Setting = 'Hidden rules'; Status = 'Pass'; CurrentValue = 'None'; Category = 'Mailbox Indicators' }
            ) | ConvertTo-Json -Depth 5 | Set-Content -Path (Join-Path -Path $baselineDir -ChildPath '50-Compromise-Mailbox-Config.json') -Encoding UTF8

            @([PSCustomObject]@{ CheckId = 'ENTRA-MFA-001.1'; Setting = 'MFA'; Status = 'Pass'; CurrentValue = 'Yes'; Category = 'Identity' }) |
                Export-Csv -Path (Join-Path -Path $currentDir -ChildPath '07b-Entra-Security-Config.csv') -Encoding UTF8
            @([PSCustomObject]@{ CheckId = 'SPO-NEW-001.1'; Setting = 'Sharing'; Status = 'Fail'; CurrentValue = 'Anyone'; Category = 'SharePoint' }) |
                Export-Csv -Path (Join-Path -Path $currentDir -ChildPath '20b-SharePoint-Security-Config.csv') -Encoding UTF8

            $script:sectionContext = @{}
            $script:sectionResult = @(Compare-AssessmentBaseline -AssessmentFolder $currentDir -BaselineFolder $baselineDir `
                -Sections @('Identity', 'Collaboration') -ComparisonContext $script:sectionContext)
            $script:unscopedResult = @(Compare-AssessmentBaseline -AssessmentFolder $currentDir -BaselineFolder $baselineDir)
        }

        It 'counts the DNS checks to the Email section' {
            $before = Join-Path $TestDrive 'WithEmail'; $after = Join-Path $TestDrive 'WithoutEmail'
            $null = New-Item -Path $before, $after -ItemType Directory
            @{ label = 'auto'; Sections = @('Identity', 'Email') } | ConvertTo-Json | Set-Content -Path (Join-Path $before 'manifest.json')
            ConvertTo-Json -InputObject @(@{ CheckId = 'DNS-SPF-001.1'; Setting = 'SPF'; Status = 'Pass'; CurrentValue = '2/2'; Category = 'DNS' }) |
                Set-Content -Path (Join-Path $before '12b-DNS-Security-Config.json')
            $context = @{}
            @(Compare-AssessmentBaseline -AssessmentFolder $after -BaselineFolder $before -Sections 'Identity' -ComparisonContext $context).Count | Should -Be 0
            $context.sectionsNotCompared[0].section | Should -Be 'Email'
        }

        It 'does not list checks of a section missing from this run as Removed' {
            @($script:sectionResult | Where-Object { $_.CheckId -like 'IOC-*' }).Count | Should -Be 0
        }

        It 'does not list checks of a section missing from the baseline as New' {
            @($script:sectionResult | Where-Object { $_.CheckId -like 'SPO-*' }).Count | Should -Be 0
        }

        It 'notes each one-sided section once with its check count' {
            $notes = @($script:sectionContext.sectionsNotCompared)
            $notes.Count | Should -Be 2
            ($notes | Where-Object section -EQ 'Compromise').checks | Should -Be 2
            ($notes | Where-Object section -EQ 'Compromise').ranIn | Should -Be 'baseline'
            ($notes | Where-Object section -EQ 'Collaboration').ranIn | Should -Be 'current'
            $script:sectionContext.incomplete | Should -BeFalse
        }

        It 'still compares every file when the current sections are not given' {
            @($script:unscopedResult | Where-Object { $_.CheckId -like 'IOC-*' -and $_.ChangeType -eq 'Removed' }).Count | Should -Be 2
        }
    }

    Context 'when an assessor decision changes state with the same sidecar (#1102)' {
        BeforeAll {
            function New-DecisionCase {
                param([string]$Name, [string]$ExpiresAt, [string]$PreviousValue, [string]$CurrentValue, [string]$SavedAt = '2026-06-01T00:00:00Z')
                $baselineDir = Join-Path -Path $TestDrive -ChildPath "BaselineDecision-$Name"
                $currentDir  = Join-Path -Path $TestDrive -ChildPath "CurrentDecision-$Name"
                $null = New-Item -Path $baselineDir -ItemType Directory -Force
                $null = New-Item -Path $currentDir  -ItemType Directory -Force
                @{ label = 'before'; SavedAt = $SavedAt } | ConvertTo-Json |
                    Set-Content -Path (Join-Path -Path $baselineDir -ChildPath 'manifest.json') -Encoding UTF8
                @([PSCustomObject]@{ CheckId = 'ENTRA-SECDEFAULT-001.1'; Setting = 'Security Defaults Enabled'; Status = 'Fail'; CurrentValue = $PreviousValue; Category = 'Identity' }) |
                    ConvertTo-Json -Depth 5 | Set-Content -Path (Join-Path -Path $baselineDir -ChildPath '07b-Entra-Security-Config.json') -Encoding UTF8
                @([PSCustomObject]@{ CheckId = 'ENTRA-SECDEFAULT-001.1'; Setting = 'Security Defaults Enabled'; Status = 'Fail'; CurrentValue = $CurrentValue; Category = 'Identity' }) |
                    Export-Csv -Path (Join-Path -Path $currentDir -ChildPath '07b-Entra-Security-Config.csv') -Encoding UTF8
                $document = @{ schemaVersion = '1.0'; tenantId = '11111111-1111-1111-1111-111111111111'; decisions = @(@{
                            checkId = 'ENTRA-SECDEFAULT-001'; setting = 'Security Defaults Enabled'; type = 'AcceptedRisk'; observedValue = 'False'
                            approvedBy = 'Assessor'; approvedAt = '2026-01-01T00:00:00Z'; expiresAt = $ExpiresAt; justification = 'Migration'; evidence = 'Ref'
                        }) }
                foreach ($dir in $baselineDir, $currentDir) {
                    $document | ConvertTo-Json -Depth 8 | Set-Content -Path (Join-Path -Path $dir -ChildPath '_Assessment-Decisions.json') -Encoding UTF8
                }
                @(Compare-AssessmentBaseline -AssessmentFolder $currentDir -BaselineFolder $baselineDir)
            }
        }

        It 'reports a decision that expired since the baseline as Modified (Active to Expired)' {
            $changes = @(New-DecisionCase -Name 'expired' -ExpiresAt '2026-07-01T00:00:00Z' -PreviousValue 'False' -CurrentValue 'False')
            $changes.Count | Should -Be 1
            $changes[0].Category | Should -Be 'Assessor decision'
            $changes[0].ChangeType | Should -Be 'Modified'
            $changes[0].PreviousValue | Should -Be 'Decision state: Active'
            $changes[0].CurrentValue | Should -Be 'Decision state: Expired'
        }

        It 'reports an accepted risk the new observation no longer matches, next to the status drift' {
            $changes = @(New-DecisionCase -Name 'evidence' -ExpiresAt '2099-01-01T00:00:00Z' -PreviousValue 'False' -CurrentValue 'Partly')
            $decision = @($changes | Where-Object Category -EQ 'Assessor decision')
            $decision.Count | Should -Be 1
            $decision[0].CurrentValue | Should -Be 'Decision state: EvidenceChanged'
            @($changes | Where-Object { $_.Category -ne 'Assessor decision' -and $_.ChangeType -eq 'Modified' }).Count | Should -Be 1
        }

        It 'reports nothing when a release only renamed the check the decision is for (#1104)' {
            $dirs = foreach ($side in @{ Name = 'BaselineRename'; Id = 'ENTRA-SSPR-001' }, @{ Name = 'CurrentRename'; Id = 'ENTRA-SSPR-003' }) {
                $dir = Join-Path -Path $TestDrive -ChildPath $side.Name
                $null = New-Item -Path $dir -ItemType Directory -Force
                $setting = "Ensure 'Self service password reset enabled' is set to 'All'"
                $row = [PSCustomObject]@{ CheckId = "$($side.Id).1"; Setting = $setting; Status = 'Review'; CurrentValue = 'Verify'; Category = 'SSPR' }
                ConvertTo-Json -InputObject @($row) -Depth 5 | Set-Content -Path (Join-Path -Path $dir -ChildPath '07b-Entra-Security-Config.json') -Encoding UTF8
                $row | Export-Csv -Path (Join-Path -Path $dir -ChildPath '07b-Entra-Security-Config.csv') -Encoding UTF8
                @{ schemaVersion = '1.0'; tenantId = '11111111-1111-1111-1111-111111111111'; decisions = @(@{
                            checkId = $side.Id; setting = $setting; type = 'ManualAttestation'; observedValue = 'Verify'
                            approvedBy = 'Assessor'; approvedAt = '2026-01-01T00:00:00Z'; expiresAt = '2099-01-01T00:00:00Z'; justification = 'Seen'; evidence = 'Ref'
                        }) } | ConvertTo-Json -Depth 8 | Set-Content -Path (Join-Path -Path $dir -ChildPath '_Assessment-Decisions.json') -Encoding UTF8
                $dir
            }
            @{ label = 'before'; SavedAt = '2026-06-01T00:00:00Z' } | ConvertTo-Json | Set-Content -Path (Join-Path -Path $dirs[0] -ChildPath 'manifest.json') -Encoding UTF8
            $changes = @(Compare-AssessmentBaseline -AssessmentFolder $dirs[1] -BaselineFolder $dirs[0])
            @($changes | Where-Object Category -EQ 'Assessor decision').Count | Should -Be 0
        }

        It 'reports nothing when the decision stays active' {
            @(New-DecisionCase -Name 'steady' -ExpiresAt '2099-01-01T00:00:00Z' -PreviousValue 'False' -CurrentValue 'False').Count | Should -Be 0
        }
    }
}

Describe 'Changes that come from the tool or the calendar (#1459, #1460)' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/Compare-AssessmentBaseline.ps1"
        function New-Row {
            param([string]$CheckId, [string]$Status, [string]$Value = 'x', [string]$Setting = 'Setting')
            [PSCustomObject]@{ CheckId = $CheckId; Setting = $Setting; Status = $Status; CurrentValue = $Value; Category = 'C' }
        }
        $script:update = @{ PreviousVersion = '3.3.1'; CurrentVersion = '3.4.0' }
    }

    Context 'the check works differently since the baseline' {
        It 'does not count <From> to <To> as a change in the tenant' -ForEach @(
            @{ From = 'Pass'; To = 'Fail' }, @{ From = 'Fail'; To = 'Pass' }, @{ From = 'Pass'; To = 'Unknown' }, @{ From = 'Fail'; To = 'Warning' }
        ) {
            $drift = @(Get-AssessmentDrift -Previous (New-Row 'CA-PHISHRES-001.1' $From) -Current (New-Row 'CA-PHISHRES-001.1' $To) @update)
            $drift.Count | Should -Be 1
            $drift[0].ChangeType | Should -Be 'CheckChanged'
            $drift[0].Note | Should -Be 'Checked differently since v3.4.0'
        }

        It 'marks a row that came or went with the new rule' {
            $drift = @(Get-AssessmentDrift -Previous (New-Row 'ENTRA-HYBRID-002.1' 'Pass' -Setting 'Old') -Current (New-Row 'ENTRA-HYBRID-002.1' 'Pass' -Setting 'A'), (New-Row 'ENTRA-HYBRID-002.2' 'Fail' -Setting 'B') @update)
            @($drift.ChangeType | Select-Object -Unique) | Should -Be 'CheckChanged'
        }

        It 'still reports a regression in a check that did not change' {
            $drift = @(Get-AssessmentDrift -Previous (New-Row 'EXO-AUTH-001.1' 'Pass') -Current (New-Row 'EXO-AUTH-001.1' 'Fail') @update)
            $drift[0].ChangeType | Should -Be 'Regressed'
            $drift[0].Note | Should -BeNullOrEmpty
        }

        It 'reports the regression with <Name>' -ForEach @(
            @{ Name = 'the same version on both sides'; Versions = @{ PreviousVersion = '3.4.0'; CurrentVersion = '3.4.0' } }
            @{ Name = 'a baseline newer than the change'; Versions = @{ PreviousVersion = '3.4.0'; CurrentVersion = '3.5.0' } }
            @{ Name = 'a run older than the change'; Versions = @{ PreviousVersion = '3.3.0'; CurrentVersion = '3.3.1' } }
            @{ Name = 'a baseline without a version'; Versions = @{ PreviousVersion = ''; CurrentVersion = '3.4.0' } }
        ) {
            $drift = @(Get-AssessmentDrift -Previous (New-Row 'CA-PHISHRES-001.1' 'Pass') -Current (New-Row 'CA-PHISHRES-001.1' 'Fail') @Versions)
            $drift[0].ChangeType | Should -Be 'Regressed'
        }

        It 'reads the versions from the baseline and the run' {
            $baseline = Join-Path $TestDrive 'old'; $current = Join-Path $TestDrive 'new'
            $null = New-Item -Path $baseline, $current -ItemType Directory
            @{ SavedAt = '2026-12-01T00:00:00Z'; AssessmentVersion = '3.3.1' } | ConvertTo-Json | Set-Content -Path (Join-Path $baseline 'manifest.json')
            ConvertTo-Json -InputObject @(New-Row 'CA-PHISHRES-001.1' 'Pass') | Set-Content -Path (Join-Path $baseline '07c-CA.json')
            New-Row 'CA-PHISHRES-001.1' 'Fail' | Export-Csv -Path (Join-Path $current '07c-CA.csv')
            $context = @{}
            $drift = @(Compare-AssessmentBaseline -AssessmentFolder $current -BaselineFolder $baseline -AssessmentVersion '3.4.0' -ComparisonContext $context)
            $drift[0].ChangeType | Should -Be 'CheckChanged'
            $context.previousVersion | Should -Be '3.3.1'
            $context.currentVersion | Should -Be '3.4.0'
        }
    }

    Context 'only the calendar moved' {
        It 'gives no entry for <Name>' -ForEach @(
            @{ Name = 'a new day count'; Id = 'ENTRA-ADMIN-009.1'; Before = 'Ana (last sign-in 540 days ago)'; After = 'Ana (last sign-in 545 days ago)' }
            @{ Name = 'a new Secure Score'; Id = 'DEFENDER-SECUREMON-001.1'; Before = 'Score: 50/100 (50%), Last updated: 2026-12-01 (0 days ago)'; After = 'Score: 52/100 (52%), Last updated: 2026-12-06 (1 days ago)' }
            @{ Name = 'a new Secure Score date'; Id = 'DEFENDER-VULNSCAN-001.1'; Before = 'Secure Score date: 12/01/2026 00:00:00, MDE active: True'; After = 'Secure Score date: 12/06/2026 00:00:00, MDE active: True' }
            @{ Name = 'more audit records'; Id = 'IOC-AUDITOFF-001.1'; Before = 'No indicators (examined 12 of 12 audit records, the last 30 days)'; After = 'No indicators (examined 15 of 15 audit records, the last 30 days)' }
            @{ Name = 'the same names in another order'; Id = 'ENTRA-CLOUDADMIN-002.1'; Before = '3 GA with productivity license: Cid, Ana, Ben'; After = '3 GA with productivity license: Ana, Ben, Cid' }
            @{ Name = 'the same names with a note each'; Id = 'ENTRA-PERUSER-001.1'; Before = '2 account(s): a@x.com (enforced), b@x.com (enabled)'; After = '2 account(s): b@x.com (enabled), a@x.com (enforced)' }
            @{ Name = 'the same policies inside brackets'; Id = 'CA-REPORTONLY-001.1'; Before = 'Yes (2 policies: B; A)'; After = 'Yes (2 policies: A; B)' }
            @{ Name = 'a list before a second sentence'; Id = 'CA-EXCLUSION-001.1'; Before = '2 exclusion(s): B, A. Read by name.'; After = '2 exclusion(s): A, B. Read by name.' }
            @{ Name = 'the same groups in another order'; Id = 'DNS-SPF-001.1'; Before = '1/3 domains | fail: b.com, a.com | warning: d.com, c.com'; After = '1/3 domains | warning: c.com, d.com | fail: a.com, b.com' }
            @{ Name = 'a new Secure Score day'; Id = 'DEFENDER-CFGDETECT-001.1'; Before = 'The Secure Score of 2026-12-01 has no device checks'; After = 'The Secure Score of 2026-12-06 has no device checks' }
        ) {
            $context = @{}
            $drift = @(Get-AssessmentDrift -Previous (New-Row $Id 'Fail' $Before) -Current (New-Row $Id 'Fail' $After) -ComparisonContext $context)
            $drift.Count | Should -Be 0
            $context.matches[0].changeIndex | Should -BeNullOrEmpty
        }

        It 'still reports another account next to the day count' {
            $drift = @(Get-AssessmentDrift -Previous (New-Row 'ENTRA-ADMIN-009.1' 'Fail' 'Ana (540 days ago)') -Current (New-Row 'ENTRA-ADMIN-009.1' 'Fail' 'Ben (545 days ago)'))
            $drift[0].ChangeType | Should -Be 'Modified'
        }

        It 'reports <Name>' -ForEach @(
            @{ Name = 'a name that moved to another group'; Before = 'Admins: Ana, Ben; Readers: Cid, Dan'; After = 'Admins: Ana, Dan; Readers: Cid, Ben' }
            @{ Name = 'two settings that swapped values'; Before = 'Legacy: On, Modern: Off'; After = 'Legacy: Off, Modern: On' }
            @{ Name = 'mailboxes that could not be read'; Before = 'None (examined 95 of 95 mailboxes)'; After = 'None (examined 90 of 95 mailboxes)' }
        ) {
            $drift = @(Get-AssessmentDrift -Previous (New-Row 'ENTRA-ADMIN-001.1' 'Fail' $Before) -Current (New-Row 'ENTRA-ADMIN-001.1' 'Fail' $After))
            $drift[0].ChangeType | Should -Be 'Modified'
        }

        It 'does not call an event that left the log an improvement' {
            $drift = @(Get-AssessmentDrift -Previous (New-Row 'IOC-ROLEADD-001.1' 'Warning' '2 events') -Current (New-Row 'IOC-ROLEADD-001.1' 'Pass' 'None'))
            $drift[0].ChangeType | Should -Be 'LeftWindow'
            $drift[0].Note | Should -Be 'No longer in the log window'
        }

        It 'keeps Improved for a finding that someone can fix' {
            $drift = @(Get-AssessmentDrift -Previous (New-Row 'IOC-TRANSPORT-001.1' 'Warning') -Current (New-Row 'IOC-TRANSPORT-001.1' 'Pass'))
            $drift[0].ChangeType | Should -Be 'Improved'
        }
    }

    Context 'the names of a shortened list are sorted since the baseline (#1474)' {
        BeforeDiscovery {
            $lists = @(
                @{ Id = 'ENTRA-ENTAPP-013.1'; Text = '{0} app object(s) with expired credentials: {1}; and 177 more | 5 Microsoft first-party app(s) (credentials managed by Microsoft, not counted)' }
                @{ Id = 'ENTRA-ENTAPP-019.1'; Text = '{0} app(s) with Tier 0 permissions and no sign-in for 90 days: {1}; and 177 more' }
                @{ Id = 'EXO-SHAREDMBX-001.1'; Text = '{0}/200 enabled: {1} (+177 more)' }
                @{ Id = 'EXO-AUDIT-003.1'; Text = '{0}/200 disabled: {1} (and 177 more)' }
                @{ Id = 'EXO-HIDDEN-001.1'; Text = '{0} user mailboxes hidden from GAL: {1} (+177 more)' }
                @{ Id = 'COPILOT-AGENTS-001.1'; Text = 'Catalog: 3 microsoft, {0} custom. {0} unblocked non-Microsoft agent(s) to review: {1}; and 177 more' }
            )
        }

        It 'gives no entry for other names with the same count in <Id>' -ForEach $lists {
            $before = New-Row $Id 'Warning' ($Text -f 187, 'Zeta (app registration); Portal: old')
            $after = New-Row $Id 'Warning' ($Text -f 187, 'Alpha (enterprise app); Beta')
            @(Get-AssessmentDrift -Previous $before -Current $after @update).Count | Should -Be 0
            # Once both runs sort the names, another name is a real change.
            @(Get-AssessmentDrift -Previous $before -Current $after -PreviousVersion '3.4.0' -CurrentVersion '3.5.0').Count | Should -Be 1
        }

        It 'still shows another count in <Id>' -ForEach $lists {
            $drift = @(Get-AssessmentDrift -Previous (New-Row $Id 'Warning' ($Text -f 187, 'Zeta')) -Current (New-Row $Id 'Warning' ($Text -f 188, 'Alpha')) @update)
            $drift[0].ChangeType | Should -Be 'Modified'
        }

        It 'still shows another name in a list that is complete' {
            $drift = @(Get-AssessmentDrift -Previous (New-Row 'EXO-SHAREDMBX-001.1' 'Fail' '2/9 enabled: a@contoso.com, b@contoso.com') -Current (New-Row 'EXO-SHAREDMBX-001.1' 'Fail' '2/9 enabled: a@contoso.com, c@contoso.com') @update)
            $drift[0].ChangeType | Should -Be 'Modified'
        }
    }

    Context 'controls/comparison-rules.json' {
        BeforeAll {
            $controls = "$PSScriptRoot/../../src/M365-Assess/controls"
            $script:rules = Get-ComparisonRule
            $script:known = @((Get-Content "$controls/registry.json" -Raw | ConvertFrom-Json).checks.checkId) +
                @((Get-Content "$controls/setting-renames.json" -Raw | ConvertFrom-Json).renames.from.checkId)
        }

        It 'names only checks that exist, or that a rename moved' {
            @(@($rules.ChangedChecks.checkIds) + @($rules.NewChecks.checkIds) + @($rules.LogWindowChecks) + @($rules.SortedLists.patterns.checkId) | Where-Object { $_ -notin $known }) | Should -BeNullOrEmpty
        }

        It 'has the checks of #1443 for 3.4.0' {
            $ids = ($rules.ChangedChecks | Where-Object since -EQ '3.4.0').checkIds
            foreach ($id in 'ENTRA-ENTAPP-001', 'ENTRA-ENTAPP-018', 'INTUNE-COMPLIANCE-001', 'CA-MFA-ADMIN-001', 'CA-DEVICE-002', 'DNS-DMARC-001') { $ids | Should -Contain $id }
        }

        It 'has patterns that work' {
            foreach ($rule in @($rules.IgnoredText) + @($rules.SortedLists.patterns)) { { [regex]::new($rule.pattern) } | Should -Not -Throw }
        }
    }
}
