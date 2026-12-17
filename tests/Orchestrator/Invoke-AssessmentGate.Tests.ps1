Describe 'Get-AssessmentGateResult (#954)' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/Invoke-AssessmentGate.ps1"

        function New-GateFixture {
            param([object[]]$Findings, [string]$Name = 'run')
            $folder = Join-Path -Path $TestDrive -ChildPath $Name
            $null = New-Item -Path $folder -ItemType Directory -Force
            [ordered]@{ schemaVersion = '1.1'; findings = @($Findings) } |
                ConvertTo-Json -Depth 10 |
                Set-Content -Path (Join-Path -Path $folder -ChildPath '_Assessment_contoso.json') -Encoding UTF8
            # Other _Assessment-* files (provenance, OSCAL) must not be mistaken for the bridge.
            'Section,Collector,Status' | Set-Content -Path (Join-Path -Path $folder -ChildPath '_Assessment-Summary_contoso.csv')
            '{"findings":[]}' | Set-Content -Path (Join-Path -Path $folder -ChildPath '_Assessment-Provenance.json')
            return $folder
        }

        $script:findings = @(
            [pscustomobject]@{ checkId = 'ENTRA-ADMIN-MFA-001.1'; status = 'Fail'; severity = 'critical'; actionable = $true }
            [pscustomobject]@{ checkId = 'EXO-FORWARD-001.1'; status = 'Warning'; severity = 'high'; actionable = $true }
            [pscustomobject]@{ checkId = 'SPO-SHARING-001.1'; status = 'Fail'; severity = 'high'; actionable = $false }
            [pscustomobject]@{ checkId = 'TEAMS-EXT-001.1'; status = 'Fail'; severity = 'medium'; actionable = $true }
            [pscustomobject]@{ checkId = 'CA-REVIEW-001.1'; status = 'Review'; severity = 'critical'; actionable = $true }
            [pscustomobject]@{ checkId = 'ENTRA-PASS-001.1'; status = 'Pass'; severity = 'critical'; actionable = $false }
        )
        $script:folder = New-GateFixture -Findings $script:findings
    }

    Context 'severity threshold' {
        It 'fails with exit 2 on unwaived Critical findings' {
            $r = Get-AssessmentGateResult -AssessmentFolder $script:folder -FailOn 'Critical'
            $r.exitCode | Should -Be 2
            $r.outcome | Should -Be 'FindingsOverThreshold'
            @($r.blockingFindings.checkId) | Should -Be @('ENTRA-ADMIN-MFA-001.1')
        }

        It 'treats High as High or worse, and never counts Review rows' {
            $r = Get-AssessmentGateResult -AssessmentFolder $script:folder -FailOn 'High'
            @($r.blockingFindings.checkId) | Should -Be @('ENTRA-ADMIN-MFA-001.1', 'EXO-FORWARD-001.1')
            $r.blockingFindings[0].severity | Should -Be 'critical'
        }

        It 'does not block on findings waived by an assessor decision, and counts them' {
            $r = Get-AssessmentGateResult -AssessmentFolder $script:folder -FailOn 'High'
            $r.blockingFindings.checkId | Should -Not -Contain 'SPO-SHARING-001.1'
            $r.counts.waived | Should -Be 1
        }

        It 'uses the lowest severity named when several are given' {
            $r = Get-AssessmentGateResult -AssessmentFolder $script:folder -FailOn 'Critical', 'Medium'
            $r.severityThreshold | Should -Be 'medium'
            $r.counts.blocking | Should -Be 3
        }

        It 'passes with exit 0 when nothing reaches the threshold' {
            $clean = New-GateFixture -Name 'clean' -Findings @(
                [pscustomobject]@{ checkId = 'TEAMS-EXT-001.1'; status = 'Fail'; severity = 'low'; actionable = $true }
            )
            $r = Get-AssessmentGateResult -AssessmentFolder $clean -FailOn 'High'
            $r.exitCode | Should -Be 0
            $r.outcome | Should -Be 'Pass'
        }
    }

    Context 'regression gate' {
        BeforeAll {
            $script:drift = @(
                [pscustomobject]@{ CheckId = 'EXO-FORWARD-001.1'; Setting = 'External forwarding'; Section = 'Email'; ChangeType = 'Regressed'; PreviousStatus = 'Pass'; CurrentStatus = 'Warning' }
                [pscustomobject]@{ CheckId = 'SPO-SHARING-001.1'; Setting = 'Sharing'; Section = 'Collaboration'; ChangeType = 'Regressed'; PreviousStatus = 'Pass'; CurrentStatus = 'Fail' }
                [pscustomobject]@{ CheckId = 'TEAMS-EXT-001.1'; Setting = 'External access'; Section = 'Collaboration'; ChangeType = 'Improved'; PreviousStatus = 'Fail'; CurrentStatus = 'Pass' }
            )
        }

        It 'fails with exit 3 on unwaived Regressed rows only' {
            $r = Get-AssessmentGateResult -AssessmentFolder $script:folder -FailOn 'Regression' -DriftReport $script:drift -DriftEvaluated $true
            $r.exitCode | Should -Be 3
            @($r.regressions.checkId) | Should -Be @('EXO-FORWARD-001.1')
            $r.counts.regressedWaived | Should -Be 1
        }

        It 'passes a first run with no previous baseline and says why' {
            $r = Get-AssessmentGateResult -AssessmentFolder $script:folder -FailOn 'Regression' -DriftEvaluated $false
            $r.exitCode | Should -Be 0
            ($r.notes -join ' ') | Should -Match 'No previous baseline'
        }

        It 'reports findings (2) ahead of regressions (3) when both fail' {
            $r = Get-AssessmentGateResult -AssessmentFolder $script:folder -FailOn 'Critical', 'Regression' -DriftReport $script:drift -DriftEvaluated $true
            $r.exitCode | Should -Be 2
            $r.counts.regressed | Should -Be 1
        }
    }

    Context 'run failures' {
        It 'returns exit 1 when the run reported an error' {
            $r = Get-AssessmentGateResult -FailOn 'High' -RunError 'Graph connection failed'
            $r.exitCode | Should -Be 1
            $r.outcome | Should -Be 'RunFailure'
        }

        It 'returns exit 1 when no bridge JSON exists' {
            $empty = Join-Path -Path $TestDrive -ChildPath 'empty'
            $null = New-Item -Path $empty -ItemType Directory -Force
            $r = Get-AssessmentGateResult -AssessmentFolder $empty -FailOn 'High'
            $r.exitCode | Should -Be 1
        }

        It 'returns exit 1 when a collector failed and nothing else failed the gate' {
            $clean = New-GateFixture -Name 'clean2' -Findings @(
                [pscustomobject]@{ checkId = 'TEAMS-EXT-001.1'; status = 'Pass'; severity = 'high'; actionable = $false }
            )
            $summary = @([pscustomobject]@{ Section = 'Email'; Collector = 'EXO Security'; Status = 'Failed'; Error = 'timeout' })
            $r = Get-AssessmentGateResult -AssessmentFolder $clean -FailOn 'High' -SummaryResults $summary
            $r.exitCode | Should -Be 1
            $r.failedCollectors[0].collector | Should -Be 'EXO Security'
        }

        It 'returns exit 1 when a collector was skipped with an error (service not connected)' {
            $clean = New-GateFixture -Name 'clean4' -Findings @()
            $summary = @([pscustomobject]@{ Section = 'Email'; Collector = 'EXO Security'; Status = 'Skipped'; Error = 'ExchangeOnline not connected' })
            $r = Get-AssessmentGateResult -AssessmentFolder $clean -FailOn 'High' -SummaryResults $summary
            $r.exitCode | Should -Be 1
        }

        It 'ignores collectors skipped without an error (opt-out)' {
            $clean = New-GateFixture -Name 'clean3' -Findings @()
            $summary = @([pscustomobject]@{ Section = 'PowerBI'; Collector = 'Power BI'; Status = 'Skipped'; Error = '' })
            $r = Get-AssessmentGateResult -AssessmentFolder $clean -FailOn 'High' -SummaryResults $summary
            $r.exitCode | Should -Be 0
        }
    }

    Context 'Write-AssessmentGateResult' {
        It 'writes _Gate-Result.json that round-trips' {
            $r = Get-AssessmentGateResult -AssessmentFolder $script:folder -FailOn 'High'
            Write-AssessmentGateResult -GateResult $r -AssessmentFolder $script:folder 6>$null
            $json = Get-Content -Path (Join-Path -Path $script:folder -ChildPath '_Gate-Result.json') -Raw | ConvertFrom-Json
            $json.exitCode | Should -Be 2
            $json.counts.blocking | Should -Be 2
        }
    }
}

Describe 'Invoke-M365Assessment -FailOn wiring (#954)' {
    BeforeAll {
        $script:src = Get-Content -Path "$PSScriptRoot/../../src/M365-Assess/Invoke-M365Assessment.ps1" -Raw
        $script:ast = [System.Management.Automation.Language.Parser]::ParseInput($script:src, [ref]$null, [ref]$null)
        $script:fn = $script:ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-M365Assessment' }, $true)
    }

    It 'declares -FailOn with the documented values' {
        $p = $script:fn.Body.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'FailOn' }
        $p | Should -Not -BeNullOrEmpty
        $vs = $p.Attributes | Where-Object { $_.TypeName.Name -eq 'ValidateSet' }
        @($vs.PositionalArguments.Value) | Should -Be @('Critical', 'High', 'Medium', 'Low', 'Regression')
    }

    It 'wraps the run in try/finally so early returns and errors reach the gate' {
        $tries = $script:fn.Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.TryStatementAst] -and $n.Finally }, $false)
        @($tries | Where-Object { $_.Finally.Extent.Text -match 'exit \$gateResult\.exitCode' }).Count | Should -Be 1
    }

    It 'evaluates the gate before the artifacts are sealed' {
        $gateAt = $script:src.IndexOf('$gateResult = Get-AssessmentGateResult @gateParams')
        $sealAt = $script:src.IndexOf('Complete-AssessmentArtifacts @artifactParams')
        $gateAt | Should -BeGreaterThan 0
        $gateAt | Should -BeLessThan $sealAt
    }
}
