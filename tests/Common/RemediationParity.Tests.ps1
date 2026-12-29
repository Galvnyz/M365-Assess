# O10. Exercise the independent CLI against identical collector inputs, including
# a candidate working copy with decisions and UI-only overrides. No issues are sent.
BeforeAll {
    . "$PSScriptRoot/../../src/M365-Assess/Common/Export-M365Remediation.ps1"
    $fixture = "$PSScriptRoot/../JavaScript/parity/New-ReportFixture.ps1"
    $legacy = Join-Path $TestDrive 'legacy'
    $candidate = Join-Path $TestDrive 'candidate'
    & $fixture -OutputDirectory $legacy
    & $fixture -OutputDirectory $candidate -Candidate

    # The public arithmetic fixture combines configuration and indicator rows.
    # Keep only the configuration rows. The file has no 'config' in its name:
    # the export finds results by their columns (#1430).
    $inputRows = @(Import-Csv -LiteralPath "$legacy/checks.csv" | Where-Object CheckId -NotLike 'IOC-*')
    $expected = @($inputRows | Where-Object Status -In @('Fail','Warning','Review'))
    $inputRows | Export-Csv -LiteralPath "$legacy/checks.csv"
    Copy-Item -LiteralPath "$legacy/checks.csv" -Destination "$candidate/checks.csv"
    $script:originalHash = (Get-FileHash -LiteralPath "$candidate/checks.csv").Hash
    $workingCopy = Get-Content -LiteralPath "$candidate/report.html" -Raw
    $edits = @{
        hiddenFindings = @($expected[0].CheckId)
        roadmapOverrides = @{ 'ENTRA-ADMIN-004.1' = 'later' }
        notes = 'UI_ONLY_SENTINEL'
    } | ConvertTo-Json -Depth 4 -Compress
    $workingCopy.Replace('window.REPORT_OVERRIDES = null;', "window.REPORT_OVERRIDES = $edits;") |
        Set-Content -LiteralPath "$candidate/report.html"
    $formats = @('GitHub','Jira','ExecutiveSummary','TechnicalBacklog')
    foreach ($folder in $legacy, $candidate) {
        Export-M365Remediation -AssessmentFolder $folder -TenantName 'Sample' -Format $formats | Out-Null
    }
    $script:exportRoot = "$candidate/Remediation"
}

Describe 'O10 independent remediation export parity' {
    It 'uses the same IDs, filenames and content with both renderers and keeps planning data local' {
        (Get-Content "$candidate/report.html" -Raw) | Should -Match 'UI_ONLY_SENTINEL'
        (Get-FileHash -LiteralPath "$candidate/checks.csv").Hash | Should -BeExactly $script:originalHash
        $files = @(
            'github/ENTRA-ADMIN-004.1.md', 'github/ENTRA-ENTAPP-010.1.md', 'github/CA-FIXTURE-001.1.md'
            'github/create-issues.sh', 'jira-import.csv', 'executive-summary.md', 'technical-backlog.md'
        )
        @(Get-ChildItem -LiteralPath $script:exportRoot -File -Recurse).Count | Should -Be $files.Count
        foreach ($file in $files) {
            $before = Get-Content -LiteralPath "$legacy/Remediation/$file" -Raw
            $after = Get-Content -LiteralPath "$script:exportRoot/$file" -Raw
            # A run crossing midnight may differ only in the generated date.
            $date = '(?m)^Generated: \d{4}-\d{2}-\d{2}'
            ($after -replace $date, '') | Should -BeExactly ($before -replace $date, '')
            $after | Should -Not -Match 'UI_ONLY_SENTINEL|IOC-FIXTURE|CA-FIXTURE-002'
        }
    }

    It 'preserves collector order, sequence, labels and evidence in Jira and GitHub' {
        $issues = @(Import-Csv -LiteralPath "$script:exportRoot/jira-import.csv")
        $issues.Count | Should -Be 3
        for ($i = 0; $i -lt $issues.Count; $i++) {
            $row = $expected[$i]
            $issue = $issues[$i]
            $issue.Summary | Should -BeExactly "[$($row.CheckId)] $($row.Setting)"
            $issue.'Issue Type' | Should -BeExactly 'Task'
            $issue.Components | Should -BeExactly $row.Category
            $issue.Priority | Should -BeExactly @('Highest','Highest','Medium')[$i]
            $sequence = @('now','now','later')[$i]
            $issue.Labels | Should -Match "sequence-$sequence"
            $body = Get-Content -LiteralPath "$script:exportRoot/github/$($row.CheckId).md" -Raw
            $body | Should -Match "\*\*Sequence:\*\* $sequence"
            foreach ($value in $row.Status, $row.CurrentValue, $row.RecommendedValue, $row.Remediation) {
                $issue.Description.Contains($value) | Should -BeTrue
                $body.Contains($value) | Should -BeTrue
            }
        }
    }

    It 'keeps actionable totals and stable backlog ordering despite local moves and acceptance' {
        $summary = Get-Content -LiteralPath "$script:exportRoot/executive-summary.md" -Raw
        $summary | Should -Match '\| Fail \| 1 \|'
        $summary | Should -Match '\| Warning \| 1 \|'
        $summary | Should -Match '\| Review \(manual validation\) \| 1 \|'
        $summary | Should -Match '\| Now \| 2 \|'
        $summary | Should -Match '\| Later \| 1 \|'
        $summary | Should -Match 'ENTRA-ADMIN-004\.1'
        $backlog = @(Get-Content -LiteralPath "$script:exportRoot/technical-backlog.md" | Where-Object { $_ -match '^\| (now|soon|later) \|' })
        $backlog.Count | Should -Be 3
        $backlog[0] | Should -BeExactly '| now | ENTRA-ADMIN-004.1 | Admin MFA Method Strength | Fail | Critical | large | Access |'
        $backlog[1] | Should -BeExactly '| now | ENTRA-ENTAPP-010.1 | Internal app grants | Warning | Critical | large | Access |'
        $backlog[2] | Should -BeExactly '| later | CA-FIXTURE-001.1 | Review access | Review | medium | medium | Access |'
    }
}
