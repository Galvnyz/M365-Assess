BeforeAll {
    $script:src = (Resolve-Path "$PSScriptRoot/../../src/M365-Assess").ProviderPath
    . "$script:src/Common/Resolve-SetupStep.ps1"
    $script:steps = Get-SetupStep

    function Get-Row {
        param([string]$Reason, [string]$CheckId = 'ENTRA-ADMIN-001.1', [string]$Status = 'Unknown', [string]$Current = 'Not evaluated: collection error')
        [PSCustomObject]@{ CheckId = $CheckId; Setting = "Setting of $CheckId"; Status = $Status; CurrentValue = $Current; Limitations = $Reason }
    }
}

Describe 'Resolve-SetupStep' {
    It 'Puts "<Reason>" under <Expected>' -ForEach @(
        @{ Expected = 'power-platform-app'; CheckId = 'PP-DLP-001.1'; Reason = 'Evidence unavailable: DLP policies (The Power Platform admin API refused the service principal (HTTP 403). Register the app once as a Power Platform management app).' }
        @{ Expected = 'app-sign-in'; CheckId = 'PP-DLP-001.1'; Reason = 'Evidence unavailable: Power Platform (Power Platform checks need app-only auth: run with -ClientId).' }
        @{ Expected = 'fabric-read-access'; CheckId = 'POWERBI-GUEST-001.1'; Reason = 'Evidence unavailable: Fabric tenant settings (Access denied reading Fabric tenant settings. Delegated: the account needs the Fabric administrator role. (403 Forbidden)).' }
        @{ Expected = 'teams-module'; CheckId = 'TEAMS-MEETING-001.1'; Reason = 'Get-CsTeamsMeetingPolicy is not available: the MicrosoftTeams PowerShell module is not installed or was not connected for this run.' }
        @{ Expected = 'personal-sign-in'; CheckId = 'TEAMS-APPS-001.1'; Reason = 'The Teams Graph APIs (/teamwork, /teamwork/teamsAppSettings) reject app-only (certificate) tokens. Run with delegated (interactive) sign-in to assess these checks.' }
        @{ Expected = 'personal-sign-in'; CheckId = 'COPILOT-WEB-001.1'; Reason = 'The Copilot policy settings API accepts only delegated sign-in; this run used an app-only (certificate or secret) connection.' }
        @{ Expected = 'app-sign-in'; CheckId = 'BACKUP-ENABLED-001.1'; Reason = 'Microsoft 365 Backup status can only be read with app-only (certificate) authentication; interactive sign-ins are refused.' }
        @{ Expected = 'exchange-purview-access'; Reason = 'Not evaluated: Get-ExoSecurityConfig reported a problem and this check produced no result. First problem: ExchangeOnline not connected' }
        @{ Expected = 'exchange-purview-access'; Reason = 'First problem: ExchangeOnline, Purview not connected' }
        @{ Expected = 'exchange-purview-access'; Reason = 'Get-DlpCompliancePolicy is not available: Purview is connected, but the signed-in identity has no role that includes it' }
        @{ Expected = 'exchange-purview-access'; Reason = 'Not connected to Security & Compliance PowerShell, so Get-Label did not run' }
        @{ Expected = 'exchange-purview-access'; Reason = 'Get-DkimSigningConfig is not available; connect Exchange Online PowerShell' }
        @{ Expected = 'read-permissions'; Reason = 'Evidence unavailable: Named locations (Response status code does not indicate success: Forbidden (403)).' }
        @{ Expected = 'read-permissions'; Reason = 'Evidence unavailable: Defender alerts (HTTP 403 Forbidden, GET https://graph.microsoft.com/v1.0/security/alerts_v2).' }
        @{ Expected = 'read-permissions'; Reason = 'Insufficient privileges to complete the operation.' }
        @{ Expected = 'run-again'; Reason = 'Response status code does not indicate success: TooManyRequests (429).' }
        @{ Expected = 'run-again'; Reason = 'The operation has timed out.' }
    ) {
        (Resolve-SetupStep -Row (Get-Row -Reason $Reason -CheckId ($CheckId ?? 'ENTRA-ADMIN-001.1')) -Step $script:steps).id | Should -Be $Expected
    }

    It 'Names no step when <Because>' -ForEach @(
        @{ Because = 'the tenant lacks a license'; Reason = 'Forbidden (403): the tenant needs a premium license' }
        @{ Because = 'the permission is there'; Reason = 'HTTP 403, code UnknownError: this is not a permission gap' }
        @{ Because = 'a value was not returned'; Reason = 'secureByDefault was not returned' }
        @{ Because = 'no reason was recorded'; Reason = '' }
    ) {
        Resolve-SetupStep -Row (Get-Row -Reason $Reason) -Step $script:steps | Should -BeNullOrEmpty
    }

    It 'Leaves a result with a verdict alone' {
        foreach ($status in 'Pass', 'Fail', 'Warning', 'Review', 'Skipped', 'NotLicensed') {
            Resolve-SetupStep -Row (Get-Row -Reason 'Forbidden (403)' -Status $status) -Step $script:steps | Should -BeNullOrEmpty
        }
    }
}

Describe 'controls/setup-steps.json' {
    It 'Has everything a reader needs for each step' {
        $script:steps.Count | Should -BeGreaterThan 5
        ($script:steps.id | Sort-Object -Unique).Count | Should -Be $script:steps.Count
        foreach ($step in $script:steps) {
            foreach ($field in 'id', 'match', 'title', 'action', 'command', 'role') { $step.$field | Should -Not -BeNullOrEmpty -Because "$($step.id) needs $field" }
            { [regex]::new($step.match) } | Should -Not -Throw
        }
    }

    It 'Names only commands that this module or PowerShell has' {
        $own = (Import-PowerShellDataFile "$script:src/M365-Assess.psd1").FunctionsToExport
        foreach ($step in $script:steps) {
            $name = ($step.command -split ' ')[0]
            ($name -in $own -or $name -eq 'Install-Module') | Should -BeTrue -Because "$($step.id) runs $name"
        }
    }

    It 'Still matches the wording that the collectors record: <Text>' -ForEach @(
        @{ File = 'PowerPlatform/Get-PowerPlatformSecurityConfig.ps1'; Text = 'refused the service principal' }
        @{ File = 'PowerPlatform/Get-PowerPlatformSecurityConfig.ps1'; Text = 'need app-only auth' }
        @{ File = 'PowerBI/Get-PowerBISecurityConfig.ps1'; Text = 'Access denied reading Fabric tenant settings' }
        @{ File = 'Collaboration/Get-TeamsSecurityConfig.ps1'; Text = 'MicrosoftTeams PowerShell module is not installed' }
        @{ File = 'Collaboration/Get-TeamsSecurityConfig.ps1'; Text = 'reject app-only' }
        @{ File = 'Entra/EntraCopilotChecks.ps1'; Text = 'accepts only delegated sign-in' }
        @{ File = 'Entra/EntraBackupChecks.ps1'; Text = 'can only be read with app-only' }
        @{ File = 'Common/PurviewPolicy.ps1'; Text = 'signed-in identity has no role that includes it' }
        @{ File = 'Common/PurviewPolicy.ps1'; Text = 'Not connected to Security & Compliance' }
    ) {
        "$script:src/$File" | Should -FileContentMatch ([regex]::Escape($Text))
        @($script:steps | Where-Object { $Text -match $_.match }).Count | Should -BeGreaterThan 0
    }
}

Describe 'Waiting checks in the report and at the end of a run' {
    BeforeAll {
        . "$script:src/Common/Build-ReportData.ps1"
        . "$script:src/Orchestrator/AssessmentHelpers.ps1"
        $denied = 'Access denied reading Fabric tenant settings. (403 Forbidden)'
        $script:rows = @(
            Get-Row -CheckId 'POWERBI-GUEST-001.1' -Reason $denied
            Get-Row -CheckId 'POWERBI-AUTH-001.1' -Reason $denied
            Get-Row -CheckId 'ENTRA-ADMIN-001.1' -Reason '' -Status 'Pass'
            Get-Row -CheckId 'CA-MFA-ALL-001.1' -Reason 'Forbidden (403)'
            Get-Row -CheckId 'IOC-RULES-001.1' -Reason 'Forbidden (403)'
        )
        $script:rows[0..2] | Export-Csv (Join-Path $TestDrive '22-One.csv')
        $script:rows[3..4] | Export-Csv (Join-Path $TestDrive '23-Two.csv')
        $script:rows | Export-Csv (Join-Path $TestDrive '_Copy.csv')
        [PSCustomObject]@{ Name = 'x'; Status = 'Unknown' } | Export-Csv (Join-Path $TestDrive '24-List.csv')
    }

    It 'Counts the checks per step, largest group first' {
        $groups = @(Get-WaitingCheckGroup -AssessmentFolder $TestDrive)
        $groups.Id | Should -Be 'fabric-read-access', 'read-permissions'
        $groups.Checks | Should -Be 2, 1
        $groups[0].Role | Should -Match 'Fabric Administrator'
    }

    It 'Writes the steps into the report data and changes no status' {
        $findings = @($script:rows[0..3] | Select-Object *, @{ n = 'Section'; e = { 'x' } }, @{ n = 'Category'; e = { 'x' } }, @{ n = 'Remediation'; e = { '' } }, @{ n = 'RecommendedValue'; e = { '' } })
        $json = Build-ReportDataJson -AllFindings $findings -RegistryData @{} -IncludeReportExtras
        $data = ($json -replace '^window\.REPORT_DATA\s*=\s*' -replace ';\s*$') | ConvertFrom-Json
        @($data.findings | ForEach-Object { "$($_.setupStep)" }) | Should -Be 'fabric-read-access', 'fabric-read-access', '', 'read-permissions'
        $data.findings.status | Should -Be 'Unknown', 'Unknown', 'Pass', 'Unknown'
        $data.reportExtras.setupSteps.id | Should -Be 'fabric-read-access', 'read-permissions'
        $data.reportExtras.setupSteps[0].command | Should -Match '^Grant-M365AssessFabricAccess'
        $data.reportExtras.setupSteps[0].PSObject.Properties.Name | Should -Not -Contain 'match'
    }

    It 'Names the steps in the summary' {
        $summary = @([PSCustomObject]@{ Status = 'Partial'; Error = '' })
        $shown = (Show-AssessmentSummary -SummaryResults $summary -Duration ([timespan]::FromSeconds(3)) -SectionCount 1 -Waiting (Get-WaitingCheckGroup -AssessmentFolder $TestDrive) 6>&1) -join "`n"
        $shown | Should -Match '3 checks wait on 2 steps'
        $shown | Should -Match 'Let the app read the Fabric tenant settings \(2\)'
        $shown | Should -Match 'Who can do it: Fabric Administrator'
        $none = (Show-AssessmentSummary -SummaryResults $summary -Duration ([timespan]::FromSeconds(3)) -SectionCount 1 6>&1) -join "`n"
        $none | Should -Not -Match 'wait'
    }
}
