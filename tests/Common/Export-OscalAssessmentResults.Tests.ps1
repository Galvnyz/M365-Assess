Describe 'OSCAL assessment-results export (#960)' {
    BeforeAll {
        $script:src = Join-Path -Path $PSScriptRoot -ChildPath '../../src/M365-Assess'
        . (Join-Path -Path $script:src -ChildPath 'Common/Export-OscalAssessmentResults.ps1')
        $script:oscalSchema = Join-Path -Path $PSScriptRoot -ChildPath '../Fixtures/Oscal/oscal_assessment-results_schema-1.1.3.json'

        $script:registry = @{
            'ENTRA-MFA-001'   = @{ name = 'MFA for admins'; frameworks = @{ 'nist-800-53' = [pscustomobject]@{ controlId = 'IA-02;IA-2(1);IA-02(01)' }; fedramp = [pscustomobject]@{ controlId = 'IA-02(01)' } } }
            'EXO-FORWARD-001' = @{ name = 'External forwarding'; frameworks = @{ 'nist-800-53' = [pscustomobject]@{ controlId = 'AC-04;SC-07' } } }
            'SPO-SHARE-001'   = @{ name = 'Sharing'; frameworks = @{ 'nist-800-53' = [pscustomobject]@{ controlId = 'AC-04;AC-03' } } }
            'TEAMS-REVIEW-001' = @{ name = 'Needs review'; frameworks = @{ 'nist-800-53' = [pscustomobject]@{ controlId = 'CM-06' } } }
            'CIS-ONLY-001'    = @{ name = 'Unmapped'; frameworks = @{ 'cis-m365-v6' = [pscustomobject]@{ controlId = '1.1.1' } } }
            'IOC-FORWARD-001' = @{ name = 'Hunt'; frameworks = @{ 'nist-800-53' = [pscustomobject]@{ controlId = 'SI-04' } } }
        }
        $script:bridge = [pscustomobject]@{
            schemaVersion = '1.1'; assessedAt = '2026-12-17T06:00:00Z'; tenantId = '00000000-0000-0000-0000-000000000001'
            tenantName = 'contoso'; assessmentVersion = '2.15.0'
            findings = @(
                [pscustomobject]@{ checkId = 'ENTRA-MFA-001.1'; status = 'Pass'; severity = 'critical'; evidence = [pscustomobject]@{ ObservedValue = 'All admins'; ExpectedValue = 'All admins'; EvidenceTimestamp = '' }; currentValue = 'All admins'; remediation = '' }
                [pscustomobject]@{ checkId = 'EXO-FORWARD-001.1'; status = 'Fail'; severity = 'high'; evidence = $null; currentValue = 'Enabled'; remediation = 'Disable it.'
                    decision = [pscustomobject]@{ type = 'AcceptedRisk'; state = 'Active' } }
                [pscustomobject]@{ checkId = 'SPO-SHARE-001.1'; status = 'Pass'; severity = 'medium'; evidence = $null; currentValue = 'Existing'; remediation = '' }
                [pscustomobject]@{ checkId = 'TEAMS-REVIEW-001.1'; status = 'Review'; severity = 'low'; evidence = $null; currentValue = ''; remediation = '' }
                [pscustomobject]@{ checkId = 'CIS-ONLY-001.1'; status = 'Fail'; severity = 'low'; evidence = $null; currentValue = ''; remediation = '' }
                [pscustomobject]@{ checkId = 'IOC-FORWARD-001.1'; status = 'Fail'; severity = 'high'; evidence = $null; currentValue = ''; remediation = '' }
            )
        }
        $script:doc = ConvertTo-OscalAssessmentResults -Bridge $script:bridge -Registry $script:registry
        $script:ar = $script:doc['assessment-results']
        $script:result = $script:ar.results[0]
    }

    Context 'helpers' {
        It 'converts <In> to <Out>' -ForEach @(
            @{ In = 'AC-06(05)'; Out = 'ac-6.5' }
            @{ In = 'IA-2(1)'; Out = 'ia-2.1' }
            @{ In = 'SC-07'; Out = 'sc-7' }
            @{ In = ' CM-6 '; Out = 'cm-6' }
        ) {
            ConvertTo-OscalControlId -ControlId $In | Should -Be $Out
        }

        It 'converts <In> for <Framework> to <Out>' -ForEach @(
            @{ In = '3.1.1'; Framework = 'nist-800-171'; Out = 'sp800-171r2-3.1.1' }
            @{ In = '3.14.03'; Framework = 'nist-800-171'; Out = 'sp800-171r2-3.14.3' }
            @{ In = 'NFO - SA-9'; Framework = 'nist-800-171'; Out = $null }
            @{ In = 'AC.L2-3.1.1'; Framework = 'cmmc'; Out = 'ac.l2-3.1.1' }
            @{ In = 'AC.L1-B.1.I'; Framework = 'cmmc'; Out = $null }
            @{ In = 'RA.L3-3.11.1E'; Framework = 'cmmc'; Out = $null }
        ) {
            ConvertTo-OscalControlId -ControlId $In -Framework $Framework | Should -Be $Out
        }

        It 'returns nothing for ids that are not 800-53 controls' {
            ConvertTo-OscalControlId -ControlId 'NFO - SA-9' | Should -BeNullOrEmpty
            ConvertTo-OscalControlId -ControlId '3.1.1' | Should -BeNullOrEmpty
        }

        It 'produces RFC 4122 version 5 UUIDs (DNS namespace test vector)' {
            New-OscalUuid -Name 'www.example.com' -Namespace '6ba7b810-9dad-11d1-80b4-00c04fd430c8' | Should -Be '2ed6657d-e927-568b-95e1-2665a8aea6a2'
        }
    }

    Context 'document' {
        It 'validates against the NIST OSCAL 1.1.3 assessment-results schema' {
            $json = ConvertTo-Json -InputObject $script:doc -Depth 30
            Test-Json -Json $json -SchemaFile $script:oscalSchema | Should -BeTrue
        }

        It 'declares OSCAL 1.1.3 and points import-ap at a back-matter placeholder' {
            $script:ar.metadata['oscal-version'] | Should -Be '1.1.3'
            $href = $script:ar['import-ap'].href
            $href | Should -Match '^#'
            $script:ar['back-matter'].resources[0].uuid | Should -Be $href.Substring(1)
        }

        It 'uses a supplied assessment plan instead of the placeholder' {
            $d = ConvertTo-OscalAssessmentResults -Bridge $script:bridge -Registry $script:registry -AssessmentPlanHref 'https://example.org/ap.json'
            $d['assessment-results']['import-ap'].href | Should -Be 'https://example.org/ap.json'
            $d['assessment-results'].Contains('back-matter') | Should -BeFalse
        }

        It 'is deterministic for the same run' {
            $again = ConvertTo-OscalAssessmentResults -Bridge $script:bridge -Registry $script:registry
            $again['assessment-results'].uuid | Should -Be $script:ar.uuid
            @($again['assessment-results'].results[0].observations | ForEach-Object { $_.uuid }) | Should -Be @($script:result.observations | ForEach-Object { $_.uuid })
        }
    }

    Context 'observations' {
        It 'adds one observation per mapped check, skipping unmapped checks and compromise hunt results' {
            $ids = @($script:result.observations | ForEach-Object { ($_.props | Where-Object { $_.name -eq 'check-id' }).value })
            $ids | Should -Be @('ENTRA-MFA-001.1', 'EXO-FORWARD-001.1', 'SPO-SHARE-001.1', 'TEAMS-REVIEW-001.1')
            ($script:result.props | Where-Object { $_.name -eq 'unmapped-checks' }).value | Should -Be '1'
        }

        It 'types Fail/Warning as finding and the rest as control-objective' {
            $byTitle = @{}; foreach ($o in $script:result.observations) { $byTitle[$o.title] = $o }
            $byTitle['EXO-FORWARD-001.1 External forwarding'].types | Should -Be @('finding')
            $byTitle['ENTRA-MFA-001.1 MFA for admins'].types | Should -Be @('control-objective')
        }

        It 'carries evidence, deduplicated control ids, and the assessor decision' {
            $mfa = $script:result.observations | Where-Object { $_.title -like 'ENTRA-MFA-001.1*' }
            $mfa['relevant-evidence'][0].description | Should -Match 'Observed: All admins'
            @($mfa.props | Where-Object { $_.name -eq 'mapped-control' } | ForEach-Object { $_.value }) | Should -Be @('ia-2', 'ia-2.1')
            $fwd = $script:result.observations | Where-Object { $_.title -like 'EXO-FORWARD-001.1*' }
            ($fwd.props | Where-Object { $_.name -eq 'assessor-decision' }).value | Should -Be 'AcceptedRisk'
        }
    }

    Context 'findings' {
        BeforeAll {
            $script:byTarget = @{}
            foreach ($f in $script:result.findings) { $script:byTarget[$f.target['target-id']] = $f }
        }

        It 'marks a control not-satisfied when any mapped check failed' {
            $script:byTarget['ac-4_obj'].target.status.state | Should -Be 'not-satisfied'
            @($script:byTarget['ac-4_obj']['related-observations']).Count | Should -Be 2
        }

        It 'marks a control satisfied when every determinable check passed' {
            $script:byTarget['ia-2.1_obj'].target.status.state | Should -Be 'satisfied'
            $script:byTarget['ac-3_obj'].target.status.state | Should -Be 'satisfied'
        }

        It 'never decides a control from Review results alone' {
            $script:byTarget.ContainsKey('cm-6_obj') | Should -BeFalse
            @($script:result['reviewed-controls']['control-selections'][0]['include-controls'] | ForEach-Object { $_['control-id'] }) | Should -Contain 'cm-6'
        }

        It 'orders reviewed controls by family and number' {
            $ids = @($script:result['reviewed-controls']['control-selections'][0]['include-controls'] | ForEach-Object { $_['control-id'] })
            $ids | Should -Be @('ac-3', 'ac-4', 'cm-6', 'ia-2', 'ia-2.1', 'sc-7')
        }

        It 'uses the fedramp mapping when asked' {
            $d = ConvertTo-OscalAssessmentResults -Bridge $script:bridge -Registry $script:registry -Framework fedramp
            $r = $d['assessment-results'].results[0]
            @($r['reviewed-controls']['control-selections'][0]['include-controls'] | ForEach-Object { $_['control-id'] }) | Should -Be @('ia-2.1')
        }
    }

    Context 'NIST SP 800-171 Rev. 2 and CMMC Level 2 (#1190)' {
        BeforeAll {
            $script:catalogDir = Join-Path -Path $script:src -ChildPath 'controls/oscal'
            $script:catalogSchema = Join-Path -Path $PSScriptRoot -ChildPath '../Fixtures/Oscal/oscal_catalog_schema-1.1.3.json'
            $script:reg171 = @{
                'ENTRA-MFA-001'   = @{ name = 'MFA'; frameworks = @{ 'nist-800-171' = [pscustomobject]@{ controlId = '3.5.3;NFO - IA-2' }; cmmc = [pscustomobject]@{ controlId = 'IA.L2-3.5.3;IA.L1-B.1.V' } } }
                'EXO-FORWARD-001' = @{ name = 'Forwarding'; frameworks = @{ 'nist-800-171' = [pscustomobject]@{ controlId = '3.1.3;3.13.1' }; cmmc = [pscustomobject]@{ controlId = 'AC.L2-3.1.3;SC.L1-B.1.X;RA.L3-3.11.1E' } } }
            }
            $script:bridge171 = [pscustomobject]@{
                schemaVersion = '1.1'; assessedAt = '2026-12-17T06:00:00Z'; tenantId = '00000000-0000-0000-0000-000000000001'; tenantName = 'contoso'
                findings = @(
                    [pscustomobject]@{ checkId = 'ENTRA-MFA-001.1'; status = 'Pass'; severity = 'critical'; evidence = $null; currentValue = 'On'; remediation = '' }
                    [pscustomobject]@{ checkId = 'EXO-FORWARD-001.1'; status = 'Fail'; severity = 'high'; evidence = $null; currentValue = 'On'; remediation = '' }
                )
            }
        }

        It '<File> validates against the NIST OSCAL 1.1.3 catalog schema and has 110 controls' -ForEach @(
            @{ File = 'nist-800-171-r2_catalog.json' }
            @{ File = 'cmmc-l2_catalog.json' }
        ) {
            $path = Join-Path -Path $script:catalogDir -ChildPath $File
            Test-Json -Path $path -SchemaFile $script:catalogSchema | Should -BeTrue
            $cat = Get-Content -Path $path -Raw | ConvertFrom-Json -Depth 50
            @($cat.catalog.groups.controls).Count | Should -Be 110
        }

        It '<Framework> export validates and targets only objectives that exist in its catalog' -ForEach @(
            @{ Framework = 'nist-800-171'; File = 'nist-800-171-r2_catalog.json'; Expected = @('sp800-171r2-3.1.3', 'sp800-171r2-3.5.3', 'sp800-171r2-3.13.1') }
            @{ Framework = 'cmmc'; File = 'cmmc-l2_catalog.json'; Expected = @('ac.l2-3.1.3', 'ia.l2-3.5.3') }
        ) {
            $doc = ConvertTo-OscalAssessmentResults -Bridge $script:bridge171 -Registry $script:reg171 -Framework $Framework
            Test-Json -Json (ConvertTo-Json -InputObject $doc -Depth 30) -SchemaFile $script:oscalSchema | Should -BeTrue
            $r = $doc['assessment-results'].results[0]
            $ids = @($r['reviewed-controls']['control-selections'][0]['include-controls'] | ForEach-Object { $_['control-id'] })
            $ids | Should -Be $Expected
            $cat = Get-Content -Path (Join-Path -Path $script:catalogDir -ChildPath $File) -Raw | ConvertFrom-Json -Depth 50
            $objectives = @($cat.catalog.groups.controls.parts | Where-Object { $_.name -eq 'assessment-objective' } | ForEach-Object { $_.id })
            foreach ($f in $r.findings) { $objectives | Should -Contain $f.target['target-id'] }
        }

        It 'every registry 800-171 and CMMC Level 2 id has a control in the shipped catalogs' {
            $registry = Get-Content -Path (Join-Path -Path $script:src -ChildPath 'controls/registry.json') -Raw | ConvertFrom-Json
            $nist = @((Get-Content -Path (Join-Path $script:catalogDir 'nist-800-171-r2_catalog.json') -Raw | ConvertFrom-Json -Depth 50).catalog.groups.controls.id)
            $cmmc = @((Get-Content -Path (Join-Path $script:catalogDir 'cmmc-l2_catalog.json') -Raw | ConvertFrom-Json -Depth 50).catalog.groups.controls.id)
            $missing = foreach ($c in $registry.checks) {
                foreach ($id in @(([string]$c.frameworks.'nist-800-171'.controlId) -split ';')) {
                    $o = ConvertTo-OscalControlId -ControlId $id -Framework 'nist-800-171'
                    if ($o -and $o -notin $nist) { "$($c.checkId): $id" }
                }
                foreach ($id in @(([string]$c.frameworks.cmmc.controlId) -split ';')) {
                    $o = ConvertTo-OscalControlId -ControlId $id -Framework 'cmmc'
                    if ($o -and $o -notin $cmmc) { "$($c.checkId): $id" }
                }
            }
            @($missing) | Should -BeNullOrEmpty
        }
    }

    Context 'Export-M365AssessmentOscal' {
        It 'writes a valid file next to the bridge JSON and ignores other _Assessment files' {
            $folder = Join-Path -Path $TestDrive -ChildPath 'run'
            $null = New-Item -Path $folder -ItemType Directory -Force
            Copy-Item -Path (Join-Path $PSScriptRoot '../Fixtures/Report/legacy-bridge.json') -Destination (Join-Path $folder '_Assessment_contoso.json')
            '{}' | Set-Content -Path (Join-Path $folder '_Assessment-Provenance.json')
            $path = Export-M365AssessmentOscal -AssessmentFolder $folder -Framework 'nist-800-53'
            Split-Path -Path $path -Leaf | Should -Be '_Assessment-OSCAL-nist-800-53.json'
            Test-Json -Path $path -SchemaFile $script:oscalSchema | Should -BeTrue
        }

        It 'throws when the folder has no bridge JSON' {
            $empty = Join-Path -Path $TestDrive -ChildPath 'empty'
            $null = New-Item -Path $empty -ItemType Directory -Force
            { Export-M365AssessmentOscal -AssessmentFolder $empty } | Should -Throw '*No bridge JSON*'
        }
    }

    Context 'published sample' {
        It 'docs/reference/samples/oscal-assessment-results.sample.json validates' {
            $sample = Join-Path -Path $PSScriptRoot -ChildPath '../../docs/reference/samples/oscal-assessment-results.sample.json'
            Test-Json -Path $sample -SchemaFile $script:oscalSchema | Should -BeTrue
        }
    }
}

Describe 'Invoke-M365Assessment -OscalFramework wiring (#960)' {
    It 'exports OSCAL before the artifacts are sealed' {
        $src = Get-Content -Path "$PSScriptRoot/../../src/M365-Assess/Invoke-M365Assessment.ps1" -Raw
        $at = $src.IndexOf('Export-M365AssessmentOscal -AssessmentFolder $assessmentFolder')
        $at | Should -BeGreaterThan 0
        $at | Should -BeLessThan $src.IndexOf('Complete-AssessmentArtifacts @artifactParams')
    }
}
