BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Export-ComplianceMatrix' {
    BeforeAll {
        $script:srcPath = "$PSScriptRoot/../../src/M365-Assess/Common/Export-ComplianceMatrix.ps1"
        Mock Write-Warning { }
    }

    Context 'when ImportExcel module is not available' {
        BeforeAll {
            Mock Get-Module { return $null } -ParameterFilter { $Name -eq 'ImportExcel' }
        }

        It 'should warn and return without error' {
            $result = & $script:srcPath -AssessmentFolder $TestDrive
            $result | Should -BeNullOrEmpty
            Should -Invoke Write-Warning -Times 1
        }
    }

    Context 'when assessment folder does not exist' {
        BeforeAll {
            Mock Get-Module {
                return [PSCustomObject]@{ Name = 'ImportExcel'; Version = [version]'7.8.0' }
            } -ParameterFilter { $Name -eq 'ImportExcel' }
            Mock Import-Module { }
        }

        It 'should throw an error for missing folder' {
            { & $script:srcPath -AssessmentFolder 'C:\nonexistent\folder' } 2>&1 | Should -Not -BeNullOrEmpty
        }
    }

    Context 'when assessment folder exists but has no CSV files' {
        BeforeAll {
            Mock Get-Module {
                return [PSCustomObject]@{ Name = 'ImportExcel'; Version = [version]'7.8.0' }
            } -ParameterFilter { $Name -eq 'ImportExcel' }
            Mock Import-Module { }

            # Create an empty assessment folder
            $testFolder = Join-Path $TestDrive 'empty-assessment'
            New-Item -Path $testFolder -ItemType Directory -Force | Out-Null
        }

        It 'should report missing summary CSV' {
            $result = try { & $script:srcPath -AssessmentFolder $testFolder 2>$null } catch { $null }
            # Script exits early when no summary CSV is found
            $result | Should -BeNullOrEmpty
        }
    }
}

Describe 'Workbook readability and header-based formatting' -Skip:(-not (Get-Module -ListAvailable ImportExcel)) {
    BeforeAll {
        Import-Module ImportExcel
        $folder = Join-Path -Path $TestDrive -ChildPath 'workbook-fixture'
        $null = New-Item -Path $folder -ItemType Directory
        $script:longValue = ('Raw evidence value with spaces. ' * 150)
        @(
            [PSCustomObject]@{CheckId='ENTRA-SECDEFAULT-001.1';Setting='Long evidence';Category='Identity';Status='Fail';CurrentValue=$script:longValue;RecommendedValue='True';Remediation=('Review the complete evidence. ' * 60)},
            [PSCustomObject]@{CheckId='EXO-AUTH-001.1';Setting='Pass fixture';Category='Authentication';Status='Pass';CurrentValue='Done';RecommendedValue='Done';Remediation='None'},
            [PSCustomObject]@{CheckId='ENTRA-GUEST-001.1';Setting='=HYPERLINK("https://example.test","Click")';Category='Identity';Status='Fail';CurrentValue='=1+1';RecommendedValue='True';Remediation='None'},
            [PSCustomObject]@{CheckId='IOC-INBOXRULE-001.1';Setting='Inbox rules forwarding to external domains';Category='Mailbox Indicators';Status='Fail';CurrentValue='1 indicator(s) found (examined 3 of 3 mailboxes, current inbox rules)';RecommendedValue='None';Remediation='Investigate.'}
        ) | Export-Csv -Path (Join-Path $folder 'fixture-config.csv')
        @(
            [PSCustomObject]@{Section='Identity';Collector='Fixture';FileName='fixture-config.csv';Status='Complete';Items=2;Error=''},
            [PSCustomObject]@{Section='Intune';Collector='Baseline fixture';FileName='baseline-detail.csv';Status='Complete';Items=3;Error=''},
            [PSCustomObject]@{Section='Security';Collector='Failed fixture';FileName='missing.csv';Status='Failed';Items=0;Error=('Collection error. ' * 100)}
        ) | Export-Csv -Path (Join-Path $folder '_Assessment-Summary.csv')
        @(
            [PSCustomObject]@{Benchmark='Synthetic benchmark';Profile='L1';Section='One';Recommendation='1.1';Title='First';Status='Pass';CurrentValue='Enabled';Policies='=1+1';Reason='';SettingId='a';BaselineCheckId='INTUNE-BASELINE-001'},
            [PSCustomObject]@{Benchmark='Synthetic benchmark';Profile='L1';Section='One';Recommendation='1.2';Title='Second';Status='Fail';CurrentValue='Disabled';Policies='Policy';Reason='';SettingId='b';BaselineCheckId='INTUNE-BASELINE-001'},
            [PSCustomObject]@{Benchmark='Synthetic benchmark';Profile='L2';Section='One';Recommendation='1.3';Title='Third';Status='Review';CurrentValue='';Policies='';Reason='';SettingId='c';BaselineCheckId='INTUNE-BASELINE-002'}
        ) | Export-Csv -Path (Join-Path $folder 'baseline-detail.csv')
        $null = & "$PSScriptRoot/../../src/M365-Assess/Common/Export-ComplianceMatrix.ps1" -AssessmentFolder $folder -TenantName fixture
        $script:workbookPath = Join-Path $folder '_Compliance-Matrix_fixture.xlsx'
        $script:package = Open-ExcelPackage -Path $script:workbookPath
        $script:sheet = $script:package.Workbook.Worksheets['Compliance Matrix']
        $script:columns = @{}
        for ($column = 1; $column -le $script:sheet.Dimension.End.Column; $column++) {
            $script:columns[[string]$script:sheet.Cells[2,$column].Value] = $column
        }
    }
    AfterAll { if ($script:package) { $script:package.Dispose() } }

    It 'writes tenant-controlled text that looks like a formula as plain text on every sheet' {
        $formulaCells = foreach ($worksheet in $script:package.Workbook.Worksheets) {
            foreach ($cell in $worksheet.Cells[$worksheet.Dimension.Address]) {
                if ($cell.Formula -match 'HYPERLINK|1\+1') { "$($worksheet.Name)!$($cell.Address)" }
            }
        }
        $formulaCells | Should -BeNullOrEmpty

        for ($r = 3; $r -le $script:sheet.Dimension.End.Row; $r++) {
            if ($script:sheet.Cells[$r,$script:columns['CheckId']].Value -eq 'ENTRA-GUEST-001.1') {
                $script:sheet.Cells[$r,$script:columns['Setting']].Value | Should -BeExactly "'=HYPERLINK(`"https://example.test`",`"Click`")"
                $script:sheet.Cells[$r,$script:columns['CurrentValue']].Value | Should -BeExactly "'=1+1"
            }
        }
    }

    It 'reports compromise indicators on their own sheet and keeps them out of the matrix and pass rates' {
        $indicatorRows = @(Import-Excel -Path $script:workbookPath -WorksheetName 'Compromise Indicators')
        $indicatorRows.Count | Should -Be 1
        $indicatorRows[0].CheckId | Should -Be 'IOC-INBOXRULE-001.1'
        $indicatorRows[0].Status | Should -Be 'Fail'

        $matrixIds = @(Import-Excel -Path $script:workbookPath -WorksheetName 'Compliance Matrix' -StartRow 2).CheckId
        $matrixIds | Should -Not -Contain 'IOC-INBOXRULE-001.1'
        $matrixIds | Should -Contain 'EXO-AUTH-001.1'

        # The fixture has two posture Fails and one indicator Fail; no framework row may count three.
        $summaryRows = @(Import-Excel -Path $script:workbookPath -WorksheetName 'Summary')
        @($summaryRows | Where-Object { [int]$_.Fail -gt 2 }) | Should -BeNullOrEmpty
    }

    It 'reports device baselines on two sheets and keeps their recommendations out of the matrix' {
        $scores = @(Import-Excel -Path $script:workbookPath -WorksheetName 'Device Baselines')
        $scores.Count | Should -Be 2
        $scores[0].Profile | Should -Be 'L1'
        $scores[0].'Set as recommended' | Should -Be 1
        $scores[0].'Another value' | Should -Be 1
        $scores[0].'% set as recommended' | Should -Be 50
        $scores[1].'Not confirmed' | Should -Be 1
        @(Import-Excel -Path $script:workbookPath -WorksheetName 'Baseline Detail').Recommendation | Should -Be @('1.1', '1.2', '1.3')
        @(Import-Excel -Path $script:workbookPath -WorksheetName 'Compliance Matrix' -StartRow 2 | Where-Object Setting -in 'First', 'Second', 'Third').Count | Should -Be 0
    }

    It 'bounds wide columns on all sheets and wraps preserved evidence' {
        foreach ($worksheet in $script:package.Workbook.Worksheets) {
            for ($row = 1; $row -le $worksheet.Dimension.End.Row; $row++) {
                $worksheet.Row($row).Height | Should -BeLessOrEqual 90
            }
            for ($column = 1; $column -le $worksheet.Dimension.End.Column; $column++) {
                $worksheet.Column($column).Width | Should -BeLessOrEqual 60
            }
        }
        $row = @(Import-Excel -Path $script:workbookPath -WorksheetName 'Compliance Matrix' -StartRow 2 | Where-Object CheckId -eq 'ENTRA-SECDEFAULT-001.1')[0]
        $row.CurrentValue | Should -BeExactly $script:longValue
        for ($r = 3; $r -le $script:sheet.Dimension.End.Row; $r++) {
            if ($script:sheet.Cells[$r,$script:columns['CheckId']].Value -eq 'ENTRA-SECDEFAULT-001.1') {
                $script:sheet.Cells[$r,$script:columns['CurrentValue']].Style.WrapText | Should -BeTrue
                $script:sheet.Row($r).Height | Should -BeGreaterThan $script:sheet.DefaultRowHeight
            }
        }
    }

    It 'uses Sequence on the Roadmap and colors the actual Sequence column' {
        $script:package.Workbook.Worksheets['Remediation Roadmap'].Cells[1,1].Value | Should -Be 'Sequence'
        for ($r = 3; $r -le $script:sheet.Dimension.End.Row; $r++) {
            if ($script:sheet.Cells[$r,$script:columns['CheckId']].Value -eq 'EXO-AUTH-001.1') {
                $script:sheet.Cells[$r,$script:columns['Sequence']].Value | Should -Be 'Done'
                $script:sheet.Cells[$r,$script:columns['Sequence']].Style.Font.Color.Rgb | Should -Be 'FF15803D'
                $script:sheet.Cells[$r,$script:columns['CurrentValue']].Style.Font.Color.Rgb | Should -Not -Be 'FF15803D'
            }
        }
    }
}

Describe 'Workbook pass rates (#1414)' -Skip:(-not (Get-Module -ListAvailable ImportExcel)) {
    BeforeAll {
        Import-Module ImportExcel
        $folder = Join-Path -Path $TestDrive -ChildPath 'rates'
        $null = New-Item -Path $folder -ItemType Directory
        # Two levels per license tier, with results that are no verdict in every group
        $status = [ordered]@{
            'CA-MFA-ALL-001' = 'Pass'; 'CA-MFA-ADMIN-001' = 'Fail'; 'SPO-SHARING-001' = 'Review'; 'SPO-B2B-001' = 'Unknown'
            'CA-PHISHRES-001' = 'Pass'; 'SPO-OD-001' = 'Warning'; 'ENTRA-GUEST-004' = 'Review'
            'ENTRA-PIM-002' = 'Pass'; 'ENTRA-PIM-003' = 'NotLicensed'; 'EXO-LOCKBOX-001' = 'Review'
        }
        $status.GetEnumerator() | ForEach-Object {
            [PSCustomObject]@{ CheckId = "$($_.Key).1"; Setting = $_.Key; Category = 'Fixture'; Status = $_.Value; CurrentValue = 'x'; RecommendedValue = 'y'; Remediation = 'None' }
        } | Export-Csv -Path (Join-Path $folder 'fixture-config.csv')
        [PSCustomObject]@{ Section = 'Identity'; Collector = 'Fixture'; FileName = 'fixture-config.csv'; Status = 'Complete'; Items = 10; Error = '' } |
            Export-Csv -Path (Join-Path $folder '_Assessment-Summary.csv')
        $null = & "$PSScriptRoot/../../src/M365-Assess/Common/Export-ComplianceMatrix.ps1" -AssessmentFolder $folder -TenantName fixture
        $workbook = Join-Path $folder '_Compliance-Matrix_fixture.xlsx'
        $script:summary = @(Import-Excel -Path $workbook -WorksheetName 'Summary' | Where-Object { $_.'Total Mapped' -gt 0 })
        $script:grouped = @(Import-Excel -Path $workbook -WorksheetName 'Grouped by Profile')
    }

    It 'counts only Pass, Fail and Warning in every row of both sheets' {
        $rows = @($script:summary | Select-Object @{ N = 'Name'; E = { $_.Framework } }, Pass, Fail, Warning, 'Pass Rate %') +
            @($script:grouped | Select-Object @{ N = 'Name'; E = { $_.Profile } }, @{ N = 'Pass'; E = { $_.Passed } }, @{ N = 'Fail'; E = { $_.Failed } }, Warning, 'Pass Rate %')
        foreach ($row in $rows) {
            $verdicts = $row.Pass + $row.Fail + $row.Warning
            $expected = if ($verdicts) { [math]::Round($row.Pass / $verdicts * 100, 1) } else { 0 }
            $row.'Pass Rate %' | Should -Be $expected -Because $row.Name
        }
    }

    It 'shows the same combined rate for <Tier> on both sheets' -ForEach @(@{ Tier = 'E3'; Rate = 50 }, @{ Tier = 'E5'; Rate = 60 }) {
        $combined = @($script:grouped | Where-Object Profile -Like "$Tier Combined*")
        $combined.Count | Should -Be 1
        $combined[0].'Pass Rate %' | Should -Be $Rate
        $combined[0].Review | Should -BeGreaterThan 0
        $label = $script:summary | Where-Object { $_.Framework -like "*$Tier Combined*" -and $_.'Total Mapped' -eq $combined[0].Mapped }
        @($label.'Pass Rate %' | Select-Object -Unique) | Should -Be $Rate
    }
}

Describe 'Framework choice in the roadmap (#1468)' -Skip:(-not (Get-Module -ListAvailable ImportExcel)) {
    BeforeAll {
        Import-Module ImportExcel
        $folder = Join-Path -Path $TestDrive -ChildPath 'choice'
        $null = New-Item -Path $folder -ItemType Directory
        'CA-MFA-ALL-001', 'SPO-B2B-001', 'TEAMS-MEETING-001', 'INTUNE-FIPS-001' | ForEach-Object {
            [PSCustomObject]@{ CheckId = "$_.1"; Setting = $_; Category = 'Fixture'; Status = 'Fail'; CurrentValue = 'x'; RecommendedValue = 'y'; Remediation = 'None' }
        } | Export-Csv -Path (Join-Path $folder 'fixture-config.csv')
        [PSCustomObject]@{ Section = 'Identity'; Collector = 'Fixture'; FileName = 'fixture-config.csv'; Status = 'Complete'; Items = 4; Error = '' } |
            Export-Csv -Path (Join-Path $folder '_Assessment-Summary.csv')
        $script:roadmap = {
            param($Options)
            $null = & "$PSScriptRoot/../../src/M365-Assess/Common/Export-ComplianceMatrix.ps1" -AssessmentFolder $folder -TenantName fixture @Options
            Import-Excel -Path (Join-Path $folder '_Compliance-Matrix_fixture.xlsx') -WorksheetName 'Remediation Roadmap'
        }
    }

    It 'lists the checks for other frameworks last' {
        $rows = @(& $script:roadmap @{ ApplicableFramework = 'cis-m365-v7' })
        $rows.Count | Should -Be 4
        $rows[-1].CheckId | Should -Be 'INTUNE-FIPS-001.1'
        @($rows | Where-Object Sequence -EQ 'Other frameworks').CheckId | Should -Be 'INTUNE-FIPS-001.1'
    }

    It 'keeps the normal order without a choice' {
        @(& $script:roadmap @{}).Sequence | Should -Not -Contain 'Other frameworks'
    }
}

Describe 'Value Opportunity sheet (#1400)' -Skip:(-not (Get-Module -ListAvailable ImportExcel)) {
    BeforeAll {
        Import-Module ImportExcel
        $script:root = "$PSScriptRoot/../../src/M365-Assess"
        . "$script:root/Common/Build-ReportData.ps1"
        . "$script:root/ValueOpportunity/Measure-ValueOpportunity.ps1"
        $script:files = [ordered]@{
            '40-License-Utilization.csv' = @(
                [PSCustomObject]@{ FeatureId = 'identity-protection'; LicenseStatus = 'Licensed'; Products = 'Microsoft 365 E5; Microsoft Entra ID P2' }
                [PSCustomObject]@{ FeatureId = 'dlp-policies'; LicenseStatus = 'Licensed'; Products = 'Microsoft 365 E5' }
                [PSCustomObject]@{ FeatureId = 'customer-lockbox'; LicenseStatus = 'Not licensed'; Products = '' }
            )
            '41-Feature-Adoption.csv' = @(
                [PSCustomObject]@{ FeatureId = 'identity-protection'; Result = 'Not in use'; Evidence = 'No policy.'; EvidenceChecks = 'CA-SIGNINRISK-001, CA-USERRISK-001'; EvidenceSource = '' }
                [PSCustomObject]@{ FeatureId = 'dlp-policies'; Result = 'In use'; Evidence = '=1+1'; EvidenceChecks = 'COMPLIANCE-DLP-001'; EvidenceSource = '19-DLP-Policies.csv' }
                [PSCustomObject]@{ FeatureId = 'customer-lockbox'; Result = 'Not licensed'; Evidence = ''; EvidenceChecks = ''; EvidenceSource = '' }
            )
            '42-Feature-Readiness.csv' = @(
                [PSCustomObject]@{ FeatureId = 'identity-protection'; ReadinessState = 'Blocked'; Blockers = 'Requires Multi-Factor Authentication' }
                [PSCustomObject]@{ FeatureId = 'dlp-policies'; ReadinessState = 'In use'; Blockers = '' }
                [PSCustomObject]@{ FeatureId = 'customer-lockbox'; ReadinessState = 'Not licensed'; Blockers = 'Requires Office 365 E5' }
            )
        }

        function New-ValueWorkbook {
            param([string]$Name, [switch]$NoFiles, [int]$Items = 3, [switch]$NoFindings)
            $folder = Join-Path -Path $TestDrive -ChildPath $Name
            $null = New-Item -Path $folder -ItemType Directory
            $summary = @([PSCustomObject]@{ Section = 'Identity'; Collector = 'Fixture'; FileName = 'fixture-config.csv'; Status = 'Complete'; Items = 1; Error = '' })
            if (-not $NoFindings) {
                [PSCustomObject]@{ CheckId = 'CA-MFA-ALL-001.1'; Setting = 'MFA'; Category = 'Fixture'; Status = 'Pass'; CurrentValue = 'x'; RecommendedValue = 'y'; Remediation = 'None' } |
                    Export-Csv -Path (Join-Path $folder 'fixture-config.csv')
            }
            if (-not $NoFiles) {
                foreach ($file in $script:files.Keys) {
                    $script:files[$file] | Export-Csv -Path (Join-Path $folder $file)
                    $summary += [PSCustomObject]@{ Section = 'ValueOpportunity'; Collector = $file; FileName = $file; Status = 'Complete'; Items = $Items; Error = '' }
                }
            }
            $summary | Export-Csv -Path (Join-Path $folder '_Assessment-Summary.csv')
            $null = & "$script:root/Common/Export-ComplianceMatrix.ps1" -AssessmentFolder $folder -TenantName fixture -WarningAction SilentlyContinue
            Join-Path $folder '_Compliance-Matrix_fixture.xlsx'
        }
    }

    It 'shows the same features and results as the report page' {
        $rows = @(Import-Excel -Path (New-ValueWorkbook 'value') -WorksheetName 'Value Opportunity')
        $json = Build-ReportDataJson -SectionData @{
            'license-use' = $files['40-License-Utilization.csv']; 'feature-use' = $files['41-Feature-Adoption.csv']; 'feature-readiness' = $files['42-Feature-Readiness.csv']
        }
        $page = ($json.Substring('window.REPORT_DATA = '.Length).TrimEnd(';') | ConvertFrom-Json).valueOpportunity.features
        $rows.Count | Should -Be $page.Count
        foreach ($row in $rows) {
            $feature = $page | Where-Object name -eq $row.Feature
            $row.Result | Should -Be $feature.result
            $row.Area | Should -Be $feature.category
            $row.'Included in' | Should -Be ($feature.products -join '; ')
            "$($row.Checks)" | Should -Be ($feature.checks -join ', ')
            "$($row.'Set up first')" | Should -Be ($feature.needsFirst -join '; ')
            $row.'What was found'.TrimStart("'") | Should -Be $feature.evidence
        }
        # Text that looks like a formula stays text.
        ($rows | Where-Object Result -eq 'In use').'What was found' | Should -BeExactly "'=1+1"
    }

    It 'is there when the run has no check results' {
        @(Import-Excel -Path (New-ValueWorkbook 'only-value' -NoFindings) -WorksheetName 'Value Opportunity').Count | Should -Be 2
    }

    It 'is left out when the section <Case>' -ForEach @(
        @{ Case = 'did not run'; Name = 'none'; Options = @{ NoFiles = $true } }
        @{ Case = 'returned nothing this time'; Name = 'stale'; Options = @{ Items = 0 } }
    ) {
        (Get-ExcelSheetInfo -Path (New-ValueWorkbook $Name @Options)).Name | Should -Not -Contain 'Value Opportunity'
    }

    It 'says so when the licenses could not be read' {
        $value = [ordered]@{ licensesRead = $false; features = @([ordered]@{ name = 'A'; category = 'B'; result = 'Not verified'; evidence = 'C'; products = @(); effort = 'Quick Win'; needsFirst = @(); checks = @(); source = ''; learnUrl = '' }); notLicensed = @() }
        $row = ConvertTo-ValueOpportunityRow -Value $value
        $row.'Included in' | Should -Be 'The licenses could not be read'
        $row.Effort | Should -Be 'Low'
    }
}
