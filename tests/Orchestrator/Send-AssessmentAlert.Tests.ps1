Describe 'Send-AssessmentAlert (#954 phase 3)' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/Send-AssessmentAlert.ps1"

        $script:drift = @(
            [pscustomobject]@{ CheckId = 'EXO-FORWARD-001.1'; Setting = 'External forwarding'; ChangeType = 'Regressed'; PreviousStatus = 'Pass'; CurrentStatus = 'Fail' }
            [pscustomobject]@{ CheckId = 'ENTRA-MFA-001.1'; Setting = 'MFA'; ChangeType = 'Regressed'; PreviousStatus = 'Pass'; CurrentStatus = 'Warning' }
            [pscustomobject]@{ CheckId = 'TEAMS-EXT-001.1'; Setting = 'External access'; ChangeType = 'Improved'; PreviousStatus = 'Fail'; CurrentStatus = 'Pass' }
            [pscustomobject]@{ CheckId = 'SPO-NEW-001.1'; Setting = 'New check'; ChangeType = 'New'; PreviousStatus = ''; CurrentStatus = 'Pass' }
        )
    }

    Context 'Get-AlertWebhookType' {
        It 'detects <Expected> from <Url>' -ForEach @(
            @{ Url = 'https://hooks.slack.com/services/T0/B0/x'; Expected = 'Slack' }
            @{ Url = 'https://prod-01.westus.logic.azure.com/workflows/abc/triggers/manual/paths/invoke'; Expected = 'Teams' }
            @{ Url = 'https://default0a.environment.api.powerplatform.com/powerautomate/automations/direct/workflows/abc'; Expected = 'Teams' }
            @{ Url = 'https://contoso.webhook.office.com/webhookb2/abc'; Expected = 'Teams' }
            @{ Url = 'https://example.org/hooks/m365'; Expected = 'Generic' }
        ) {
            Get-AlertWebhookType -Uri $Url | Should -Be $Expected
        }

        It 'honours an explicit type' {
            Get-AlertWebhookType -Uri 'https://example.org/x' -WebhookType Slack | Should -Be 'Slack'
        }
    }

    Context 'Get-AssessmentAlertSummary' {
        It 'counts regressions in the title and lists them' {
            $s = Get-AssessmentAlertSummary -TenantLabel 'Contoso' -DriftReport $script:drift -DriftEvaluated $true -BaselineLabel 'auto_2026-12-16'
            $s.Title | Should -Be 'M365 Assess: 2 regressed since last run'
            $s.Counts.Regressed | Should -Be 2
            $s.Counts.Improved | Should -Be 1
            $s.Facts['Changes'] | Should -Be '2 Regressed, 1 Improved, 1 New'
            $s.Regressed[0].Change | Should -Be 'Pass -> Fail'
        }

        It 'caps the listed regressions and reports the rest' {
            $many = 1..15 | ForEach-Object { [pscustomobject]@{ CheckId = "X-$_"; Setting = "S$_"; ChangeType = 'Regressed'; PreviousStatus = 'Pass'; CurrentStatus = 'Fail' } }
            $s = Get-AssessmentAlertSummary -DriftReport $many -DriftEvaluated $true
            @($s.Regressed).Count | Should -Be 10
            $s.MoreRegressed | Should -Be 5
        }

        It 'names a first run without a baseline' {
            $s = Get-AssessmentAlertSummary -DriftEvaluated $false
            $s.Title | Should -Match 'first monitored run'
        }

        It 'links the GitHub Actions run when one is detected' {
            $saved = @{ s = $env:GITHUB_SERVER_URL; r = $env:GITHUB_REPOSITORY; i = $env:GITHUB_RUN_ID }
            try {
                $env:GITHUB_SERVER_URL = 'https://github.com'; $env:GITHUB_REPOSITORY = 'org/repo'; $env:GITHUB_RUN_ID = '42'
                (Get-AssessmentAlertSummary -DriftEvaluated $true).RunUrl | Should -Be 'https://github.com/org/repo/actions/runs/42'
            }
            finally {
                $env:GITHUB_SERVER_URL = $saved.s; $env:GITHUB_REPOSITORY = $saved.r; $env:GITHUB_RUN_ID = $saved.i
            }
        }
    }

    Context 'ConvertTo-AlertPayload' {
        BeforeAll {
            $script:summary = Get-AssessmentAlertSummary -TenantLabel 'Contoso' -DriftReport $script:drift -DriftEvaluated $true
        }

        It 'renders a Teams message with an Adaptive Card attachment' {
            $p = ConvertTo-AlertPayload -Summary $script:summary -WebhookType Teams
            $p.type | Should -Be 'message'
            $p.attachments[0].contentType | Should -Be 'application/vnd.microsoft.card.adaptive'
            $p.attachments[0].content.type | Should -Be 'AdaptiveCard'
            $p.attachments[0].content.body[0].text | Should -Be 'M365 Assess: 2 regressed since last run'
            ($p | ConvertTo-Json -Depth 20) | Should -Match 'EXO-FORWARD-001.1'
        }

        It 'renders Slack blocks with a text fallback' {
            $p = ConvertTo-AlertPayload -Summary $script:summary -WebhookType Slack
            $p.text | Should -Be 'M365 Assess: 2 regressed since last run'
            $p.blocks[0].type | Should -Be 'header'
        }

        It 'renders a generic JSON summary' {
            $p = ConvertTo-AlertPayload -Summary $script:summary -WebhookType Generic
            $p.source | Should -Be 'M365-Assess'
            $p.counts.Regressed | Should -Be 2
        }
    }

    Context 'Send-AssessmentAlert' {
        It 'does not post under -AlertOn Change when nothing regressed and the gate passed' {
            Mock Invoke-RestMethod { }
            $quiet = @([pscustomobject]@{ CheckId = 'A'; Setting = 'a'; ChangeType = 'Improved'; PreviousStatus = 'Fail'; CurrentStatus = 'Pass' })
            $r = Send-AssessmentAlert -Uri 'https://hooks.slack.com/services/x' -DriftReport $quiet -DriftEvaluated $true
            $r | Should -Match '^not sent'
            Should -Invoke Invoke-RestMethod -Times 0 -Exactly
        }

        It 'posts JSON when something regressed' {
            Mock Invoke-RestMethod { }
            $r = Send-AssessmentAlert -Uri 'https://hooks.slack.com/services/x' -DriftReport $script:drift -DriftEvaluated $true
            $r | Should -Match '^sent \(Slack\)'
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'Post' -and $ContentType -like 'application/json*' }
        }

        It 'posts every run under -AlertOn Always' {
            Mock Invoke-RestMethod { }
            $null = Send-AssessmentAlert -Uri 'https://example.org/x' -AlertOn Always -DriftEvaluated $false
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly
        }

        It 'posts when the gate failed even without regressions' {
            Mock Invoke-RestMethod { }
            $gate = [pscustomobject]@{ exitCode = 2; outcome = 'FindingsOverThreshold'; failOn = @('High'); severityThreshold = 'high'; counts = [pscustomobject]@{ blocking = 4; waived = 0 } }
            $r = Send-AssessmentAlert -Uri 'https://example.org/x' -DriftEvaluated $true -GateResult $gate
            $r | Should -Match 'gate failed'
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly
        }

        It 'turns a failed post into a warning without the URL and does not throw' {
            Mock Invoke-RestMethod { throw 'connection refused to https://hooks.slack.com/services/SECRET' }
            $warnings = $null
            $r = Send-AssessmentAlert -Uri 'https://hooks.slack.com/services/SECRET' -DriftReport $script:drift -DriftEvaluated $true -WarningVariable warnings -WarningAction SilentlyContinue
            $r | Should -Match '^failed'
            ($warnings -join ' ') | Should -Not -Match 'SECRET'
        }
    }
}
