# Issue #1049: checks that were not evaluated because a collector failed must
# reach the HTML report, the bridge JSON and the XLSX matrix, and all three must
# agree on how many there are.

Describe 'Not-evaluated checks across generated artifacts' {
    BeforeAll {
        $common = "$PSScriptRoot/../../src/M365-Assess/Common"
        $folder = Join-Path $TestDrive 'not-evaluated'
        $null = New-Item -ItemType Directory -Path $folder
        [PSCustomObject]@{TenantId='11111111-1111-1111-1111-111111111111';OrgDisplayName='Fixture';DefaultDomain='example.test'} |
            Export-Csv "$folder/01-Tenant-Info.csv"
        @(
            [PSCustomObject]@{Section='Identity';Collector='Entra Security Config';FileName='07b-Entra-Security-Config.csv';Status='Partial';Items=2;Error='Could not read groups'},
            [PSCustomObject]@{Section='Email';Collector='EXO Security Config';FileName='11b-EXO-Security-Config.csv';Status='Failed';Items=2;Error='Exchange Online not connected'}
        ) | Export-Csv "$folder/_Assessment-Summary.csv"

        $notEvaluated = @{ CurrentValue = 'Not evaluated: collection error'; RecommendedValue = ''; Status = 'Unknown'; Remediation = 'Resolve the collection problem.'; Limitations = 'Not evaluated: fixture problem' }
        @(
            [PSCustomObject]@{CheckId='ENTRA-SECDEFAULT-001.1';Setting='Security Defaults Enabled';Category='Identity';Status='Fail';CurrentValue='False';RecommendedValue='True';Remediation='Enable';Limitations=''}
            [PSCustomObject](@{CheckId='ENTRA-GROUP-001.1';Setting='Group creation';Category='Groups'} + $notEvaluated)
        ) | Export-Csv "$folder/07b-Entra-Security-Config.csv"
        @(
            [PSCustomObject](@{CheckId='EXO-AUTH-001.1';Setting='Modern authentication';Category='Authentication'} + $notEvaluated)
            [PSCustomObject](@{CheckId='EXO-AUDIT-001.1';Setting='Organization auditing';Category='Audit'} + $notEvaluated)
        ) | Export-Csv "$folder/11b-EXO-Security-Config.csv"

        $null = & "$common/Export-AssessmentReport.ps1" -AssessmentFolder $folder
        $script:bridge = Get-Content "$folder/_Assessment.json" -Raw | ConvertFrom-Json
        $script:html = Get-Content "$folder/_Assessment-Report.html" -Raw
        $script:folder = $folder
    }

    It 'includes rows from a failed collector in the bridge JSON' {
        @($script:bridge.findings | Where-Object { $_.status -eq 'Unknown' }).Count | Should -Be 3
        @($script:bridge.findings | Where-Object { $_.checkId -like 'EXO-*' }).Count | Should -Be 2
    }

    It 'embeds the same not-evaluated rows in the HTML report' {
        $json = [regex]::Match($script:html, 'window\.REPORT_DATA = (\{.*?\});\s*</script>', 'Singleline').Groups[1].Value
        $data = $json | ConvertFrom-Json
        @($data.findings | Where-Object { $_.status -eq 'Unknown' }).Count | Should -Be 3
        $script:html | Should -Match 'Not evaluated: collection error'
    }

    It 'lists the same not-evaluated rows in the XLSX matrix' -Skip:(-not (Get-Module -ListAvailable ImportExcel)) {
        $path = @(Get-ChildItem -Path $script:folder -Filter '_Compliance-Matrix_*.xlsx')[0].FullName
        $matrix = @(Import-Excel -Path $path -WorksheetName 'Compliance Matrix' -StartRow 2)
        @($matrix | Where-Object { $_.Status -eq 'Not collected' }).Count | Should -Be 3
        @($matrix | Where-Object { $_.Status -eq 'Unknown' }).Count | Should -Be 0
    }
}
