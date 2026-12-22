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
