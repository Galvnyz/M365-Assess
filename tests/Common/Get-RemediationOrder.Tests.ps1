# Issue #1467: turning off per-user MFA before Conditional Access requires MFA removes the only MFA some accounts have.
BeforeAll {
    $script:common = "$PSScriptRoot/../../src/M365-Assess/Common"
    . "$common/Get-RemediationOrder.ps1"
    . "$common/Build-ReportData.ps1"
    . "$common/Export-M365Remediation.ps1"

    function New-Result {
        param([string]$CheckId, [string]$Setting, [string]$Status, [string]$Remediation = 'Do it.')
        [PSCustomObject]@{ CheckId = $CheckId; Setting = $Setting; Category = 'C'; Status = $Status; CurrentValue = 'x'; RecommendedValue = 'y'; Remediation = $Remediation; Section = 'Identity' }
    }
    function Get-Case {
        # The second fix comes first, as it does in a real run.
        param([string]$First = 'Fail', [string]$Second = 'Fail')
        @(
            New-Result 'ENTRA-PERUSER-001.1' 'Per-user MFA (Legacy)' $Second 'Turn it off.'
            if ($First) { New-Result 'CA-MFA-ALL-001.1' 'MFA Required for All Users' $First 'Require it.' }
        )
    }
}

Describe 'Get-RemediationOrder' {
    It 'holds the second fix while the first is <_>' -ForEach 'Fail', 'Warning', 'Review', 'Unknown', 'NotLicensed' {
        (Get-RemediationOrder -Row (Get-Case -First $_))['ENTRA-PERUSER-001'].CheckId | Should -Be 'CA-MFA-ALL-001'
    }

    It 'says nothing when the first is <_>' -ForEach 'Pass', 'Info', 'NotApplicable' {
        (Get-RemediationOrder -Row (Get-Case -First $_)).Count | Should -Be 0
    }

    It 'says nothing when the first check did not run' {
        (Get-RemediationOrder -Row (Get-Case -First '')).Count | Should -Be 0
        (Get-RemediationOrder -Row @()).Count | Should -Be 0
    }

    It 'has pairs of checks that exist, with a reason, and no check that waits for itself' {
        $controls = "$common/../controls"
        $ids = (Get-Content "$controls/registry.json" -Raw | ConvertFrom-Json).checks.checkId
        foreach ($pair in (Get-Content "$controls/remediation-order.json" -Raw | ConvertFrom-Json).pairs) {
            $ids | Should -Contain $pair.first
            $ids | Should -Contain $pair.second
            $pair.first | Should -Not -Be $pair.second
            $pair.reason | Should -Not -BeNullOrEmpty
        }
    }

    It 'never moves a fix to an earlier lane' {
        Get-OrderedLane -Lane 'now' -FirstLane 'soon' | Should -Be 'soon'
        Get-OrderedLane -Lane 'later' -FirstLane 'now' | Should -Be 'later'
        Get-OrderedLane -Lane '' -FirstLane 'now' | Should -Be ''
    }
}

Describe 'The order in what a run writes' {
    BeforeAll {
        function Get-ReportFinding {
            param([object[]]$Rows)
            $data = ((Build-ReportDataJson -AllFindings $Rows) -replace '^window\.REPORT_DATA = ', '' -replace ';$', '' | ConvertFrom-Json)
            $data.findings | Where-Object checkId -EQ 'ENTRA-PERUSER-001.1'
        }
    }

    It 'opens the fix in the report with the one that comes first' {
        $row = Get-ReportFinding (Get-Case)
        $row.remediation | Should -Match '^Do this second\. First fix CA-MFA-ALL-001 \(MFA Required for All Users\)\..*Then: Turn it off\.$'
        $row.fixFirst.checkId | Should -Be 'CA-MFA-ALL-001'
    }

    It 'leaves the fix alone once the first check passes, and on a check that passes itself' {
        foreach ($rows in @(, (Get-Case -First 'Pass')) + @(, (Get-Case -Second 'Pass'))) {
            $row = Get-ReportFinding $rows
            $row.remediation | Should -Be 'Turn it off.'
            $row.fixFirst | Should -BeNullOrEmpty
        }
    }

    It 'puts the fix after the first one in the remediation export' {
        $folder = Join-Path $TestDrive 'export'
        $null = New-Item -Path $folder -ItemType Directory
        Get-Case | Export-Csv -Path (Join-Path $folder '07b-Entra-Security-Config.csv')
        $backlog = Get-Content -Raw -LiteralPath (Export-M365Remediation -AssessmentFolder $folder -Format 'TechnicalBacklog')
        $backlog.IndexOf('CA-MFA-ALL-001') | Should -BeGreaterThan 0
        $backlog.IndexOf('ENTRA-PERUSER-001') | Should -BeGreaterThan $backlog.IndexOf('CA-MFA-ALL-001')
        (Import-Csv -LiteralPath (Export-M365Remediation -AssessmentFolder $folder -Format 'Jira') | Where-Object Summary -Like '*PERUSER*').Description | Should -Match 'Do this second'
    }
}

Describe 'The order in the workbook' -Skip:(-not (Get-Module -ListAvailable ImportExcel)) {
    It 'warns, and lists the fix after the first one in the roadmap' {
        $folder = Join-Path $TestDrive 'workbook'
        $null = New-Item -Path $folder -ItemType Directory
        Get-Case | Export-Csv -Path (Join-Path $folder 'entra.csv')
        [PSCustomObject]@{ Section = 'Identity'; Collector = 'Fixture'; FileName = 'entra.csv'; Status = 'Complete'; Items = 2; Error = '' } | Export-Csv -Path (Join-Path $folder '_Assessment-Summary.csv')
        $null = & "$common/Export-ComplianceMatrix.ps1" -AssessmentFolder $folder -TenantName fixture
        $rows = @(Import-Excel -Path (Join-Path $folder '_Compliance-Matrix_fixture.xlsx') -WorksheetName 'Remediation Roadmap')
        @($rows.CheckId) | Should -Be @('CA-MFA-ALL-001.1', 'ENTRA-PERUSER-001.1')
        $rows[1].Remediation | Should -Match '^Do this second'
    }
}
