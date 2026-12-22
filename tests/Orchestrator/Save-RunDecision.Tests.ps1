BeforeAll {
    $module = "$PSScriptRoot/../../src/M365-Assess"
    . "$module/Orchestrator/AssessmentHelpers.ps1"
    . "$module/Orchestrator/Export-AssessmentBaseline.ps1"
    . "$module/Common/AssessmentDecisions.ps1"
    $script:tenant = '11111111-1111-1111-1111-111111111111'
    $script:identity = [PSCustomObject]@{ Guid = $script:tenant; Source = 'Graph' }

    function New-Run {
        param([string]$Name, [string]$Tenant = $script:tenant)
        $folder = (New-Item -Path (Join-Path $script:root $Name) -ItemType Directory -Force).FullName
        [PSCustomObject]@{ TenantId = $Tenant } | Export-Csv -LiteralPath (Join-Path $folder '01-Tenant-Info.csv') -NoTypeInformation
        [PSCustomObject]@{ CheckId = 'CA-TEST-001.1'; Setting = 'Protection'; Status = 'Fail'; CurrentValue = 'False' } |
            Export-Csv -LiteralPath (Join-Path $folder '10-Test-Config.csv') -NoTypeInformation
        return $folder
    }
    function New-DecisionFile {
        param([string]$Name, [string]$Reason, [string]$Tenant = $script:tenant)
        $path = Join-Path $script:root $Name
        @{ schemaVersion = '1.1'; tenantId = $Tenant; decisions = @(@{
            checkId = 'CA-TEST-001'; setting = 'Protection'; type = 'AcceptedRisk'; match = 'ExactValue'; observedValue = 'False'
            justification = $Reason; approvedBy = 'Assessor'; evidence = 'Change reference'
            approvedAt = '2026-01-01T00:00:00Z'; expiresAt = '2099-01-01T00:00:00Z' }) } |
            ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $path
        return $path
    }
    function Save-TestBaseline {
        param([string]$Folder, [string]$Label, [string]$SavedAt)
        $saved = Export-AssessmentBaseline -AssessmentFolder $Folder -OutputFolder $script:root -Label $Label -TenantId 'contoso.com' -TenantGuid $script:tenant
        $manifest = Join-Path $saved 'manifest.json'
        $content = Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json
        $content.SavedAt = $SavedAt
        $content | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $manifest
        return $saved
    }
    function Get-RunReason {
        param([string]$Folder)
        $path = Join-Path $Folder '_Assessment-Decisions.json'
        if (Test-Path -LiteralPath $path) { (Get-Content -LiteralPath $path -Raw | ConvertFrom-Json).decisions[0].justification }
    }
}

Describe 'Save-RunDecision (#1105)' {
    BeforeEach {
        $script:root = (New-Item -Path (Join-Path $TestDrive ([guid]::NewGuid())) -ItemType Directory).FullName
        Mock Write-AssessmentLog { }
        Mock Write-Host { }
    }

    It 'carries decisions into a second -AutoBaseline run without the path, and logs it' {
        $first = New-Run 'first'
        Save-RunDecision -AssessmentFolder $first -OutputFolder $root -TenantIdentity $identity -UseSaved -Path (New-DecisionFile 'decisions.json' 'Approved migration')
        Should -Invoke Write-AssessmentLog -Times 0
        $null = Save-TestBaseline -Folder $first -Label 'auto_1' -SavedAt '2026-06-01T00:00:00Z'

        $second = New-Run 'second'
        Save-RunDecision -AssessmentFolder $second -OutputFolder $root -TenantIdentity $identity -UseSaved
        Get-RunReason $second | Should -Be 'Approved migration'
        Should -Invoke Write-AssessmentLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'INFO' -and $Message -match "carried over from baseline 'auto_1' \(1 recorded\).*-SkipSavedDecisions" }
        Import-AssessmentFolderDecisions -AssessmentFolder $second | Should -Not -BeNullOrEmpty
    }

    It 'uses the newest saved file by its recorded date, skipping baselines without one' {
        foreach ($entry in @(@{ Name = 'new'; At = '2026-07-01T00:00:00Z' }, @{ Name = 'old'; At = '2026-05-01T00:00:00Z' })) {
            $run = New-Run $entry.Name
            Save-RunDecision -AssessmentFolder $run -OutputFolder $root -TenantIdentity $identity -Path (New-DecisionFile "$($entry.Name).json" $entry.Name)
            $null = Save-TestBaseline -Folder $run -Label "auto_$($entry.Name)" -SavedAt $entry.At
        }
        $null = Save-TestBaseline -Folder (New-Run 'without') -Label 'auto_without' -SavedAt '2026-08-01T00:00:00Z'
        $latest = New-Run 'latest'
        Save-RunDecision -AssessmentFolder $latest -OutputFolder $root -TenantIdentity $identity -UseSaved
        Get-RunReason $latest | Should -Be 'new'
    }

    It 'prefers the file the user names' {
        $first = New-Run 'first'
        Save-RunDecision -AssessmentFolder $first -OutputFolder $root -TenantIdentity $identity -Path (New-DecisionFile 'old.json' 'old')
        $null = Save-TestBaseline -Folder $first -Label 'auto_1' -SavedAt '2026-06-01T00:00:00Z'
        $second = New-Run 'second'
        Save-RunDecision -AssessmentFolder $second -OutputFolder $root -TenantIdentity $identity -UseSaved -Path (New-DecisionFile 'new.json' 'new')
        Get-RunReason $second | Should -Be 'new'
    }

    It 'leaves saved decisions out unless asked, and never uses another tenant' {
        $first = New-Run 'first'
        Save-RunDecision -AssessmentFolder $first -OutputFolder $root -TenantIdentity $identity -Path (New-DecisionFile 'decisions.json' 'Approved')
        $null = Save-TestBaseline -Folder $first -Label 'auto_1' -SavedAt '2026-06-01T00:00:00Z'

        $skipped = New-Run 'skipped'
        Save-RunDecision -AssessmentFolder $skipped -OutputFolder $root -TenantIdentity $identity
        Get-RunReason $skipped | Should -BeNullOrEmpty

        $other = New-Run 'other' -Tenant '22222222-2222-2222-2222-222222222222'
        Save-RunDecision -AssessmentFolder $other -OutputFolder $root -TenantIdentity $identity -UseSaved
        Get-RunReason $other | Should -BeNullOrEmpty
    }

    It 'does not trust a tenant GUID that did not come from Graph' {
        $first = New-Run 'first'
        Save-RunDecision -AssessmentFolder $first -OutputFolder $root -TenantIdentity $identity -Path (New-DecisionFile 'decisions.json' 'Approved')
        $null = Save-TestBaseline -Folder $first -Label 'auto_1' -SavedAt '2026-06-01T00:00:00Z'
        $second = New-Run 'second'
        Remove-Item -LiteralPath (Join-Path $second '01-Tenant-Info.csv')
        Save-RunDecision -AssessmentFolder $second -OutputFolder $root -TenantIdentity ([PSCustomObject]@{ Guid = $tenant; Source = 'Input' }) -UseSaved
        Get-RunReason $second | Should -BeNullOrEmpty
        Save-RunDecision -AssessmentFolder $second -OutputFolder $root -TenantIdentity $identity -UseSaved
        Get-RunReason $second | Should -Be 'Approved'
    }

    It 'warns and continues when a file belongs to another tenant or was edited by hand' {
        $run = New-Run 'run'
        Save-RunDecision -AssessmentFolder $run -OutputFolder $root -TenantIdentity $identity -Path (New-DecisionFile 'foreign.json' 'x' '22222222-2222-2222-2222-222222222222') -WarningVariable foreign -WarningAction SilentlyContinue
        $foreign | Should -Match 'foreign\.json.*were not applied: .*tenant GUID'

        Save-RunDecision -AssessmentFolder $run -OutputFolder $root -TenantIdentity $identity -Path (New-DecisionFile 'good.json' 'x')
        $saved = Save-TestBaseline -Folder $run -Label 'auto_1' -SavedAt '2026-06-01T00:00:00Z'
        Set-Content -LiteralPath (Join-Path $saved '_Assessment-Decisions.json') -Value '{ not json'
        $next = New-Run 'next'
        Save-RunDecision -AssessmentFolder $next -OutputFolder $root -TenantIdentity $identity -UseSaved -WarningVariable broken -WarningAction SilentlyContinue
        $broken | Should -Match 'were not applied'
        Get-RunReason $next | Should -BeNullOrEmpty
        Should -Invoke Write-AssessmentLog -Times 2 -ParameterFilter { $Level -eq 'WARN' }
    }
}

Describe 'Invoke-M365Assessment decision options (#1105)' {
    BeforeAll {
        $script:source = Get-Content -LiteralPath "$PSScriptRoot/../../src/M365-Assess/Invoke-M365Assessment.ps1" -Raw
    }
    It 'applies decisions before any baseline is saved' {
        $at = $source.IndexOf('Save-RunDecision -AssessmentFolder')
        $at | Should -BeGreaterThan 0
        $at | Should -BeLessThan $source.IndexOf('$savedBaselineDir = Export-AssessmentBaseline')
    }
    It 'honours -SkipSavedDecisions and passes the warning period to the report' {
        $source | Should -Match '-UseSaved:\(\$AutoBaseline -and -not \$SkipSavedDecisions\)'
        $source | Should -Match "\`$reportParams\['DecisionWarningDays'\] = \`$DecisionWarningDays"
    }
}
