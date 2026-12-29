BeforeAll {
    $script:common = Resolve-Path "$PSScriptRoot/../../src/M365-Assess/Common"
    . "$common/Export-M365RedactedReport.ps1"
    . "$common/Get-ReportTemplate.ps1"

    function Read-CopyData {
        param([string]$Path)
        Get-ReportDataText -Html ([IO.File]::ReadAllText($Path)) | ConvertFrom-Json -AsHashtable -Depth 100 -DateKind String
    }
    function Write-Report {
        # A Full report around the given data, with the page the exporter uses.
        param([string]$Path, $Data)
        $json = $Data | ConvertTo-Json -Depth 60 -Compress -EscapeHandling EscapeHtml
        [IO.File]::WriteAllText($Path, (Get-ReportTemplate -Candidate -ReportTitle 'zqcanary title' -ReportDataJson "window.REPORT_DATA = $json;"))
    }
    function Add-Canary {
        # Puts a marker into every text value and adds an unknown field to every object.
        param($Node, [string[]]$Keep)
        if ($Node -is [Collections.IDictionary]) {
            foreach ($key in @($Node.Keys)) {
                if ($key -in $Keep) { continue }
                if ($Node[$key] -is [string]) { $script:canaries++; $Node[$key] = "zqcanary$canaries $($Node[$key])" }
                else { Add-Canary -Node $Node[$key] -Keep $Keep }
            }
            $script:canaries++
            $Node["zqcanary$canaries"] = "zqcanary$canaries"
        }
        elseif ($Node -is [Collections.IList]) {
            for ($i = 0; $i -lt $Node.Count; $i++) {
                if ($Node[$i] -is [string]) { $script:canaries++; $Node[$i] = "zqcanary$canaries $($Node[$i])" }
                else { Add-Canary -Node $Node[$i] -Keep $Keep }
            }
        }
    }

    # A report from the production exporter, with every kind of private value the checks can carry.
    $script:run = Join-Path $TestDrive 'Assessment_zqcanary'
    $null = New-Item -Path $run -ItemType Directory
    $tenantId = '7d1f0f52-6b0e-4c5b-9a57-3f4f0a6f2b11'
    [pscustomobject]@{ OrgDisplayName = 'Zqcanary Holdings'; TenantId = $tenantId; DefaultDomain = 'zqcanary.test' } | Export-Csv "$run/01-Tenant-Info.csv"
    [pscustomobject]@{ TotalUsers = 1234; Licensed = 1200; GuestUsers = 34 } | Export-Csv "$run/02-User-Summary.csv"
    $row = {
        param($Id, $Setting, $Status, $Value, $Remediation = 'Entra admin center > Protection > Authentication methods.', $Recommended = 'Enabled')
        [pscustomobject]@{ CheckId = $Id; Setting = $Setting; Category = 'Security Defaults'; CurrentValue = $Value; RecommendedValue = $Recommended
            Status = $Status; Remediation = $Remediation; Evidence = '{"accounts":["zqcanary.admin@zqcanary.test"]}'; ObservedValue = $Value; ExpectedValue = 'zqcanary'
            EvidenceSource = 'zqcanary source'; CollectionMethod = 'Direct'; EvidenceTimestamp = '2026-01-15T12:00:00Z'; PermissionRequired = 'zqcanary'
            Confidence = '1'; Limitations = 'zqcanary note' }
    }
    @(
        & $row 'ENTRA-SECDEFAULT-001.1' 'Security Defaults Enabled' 'Fail' 'False'
        & $row 'ENTRA-PASSWORD-001.1' 'Password Expiration: zqcanary.test' 'Pass' 'Never expires'
        & $row 'ENTRA-ADMIN-001.1' 'Global Administrator Count' 'Warning' '7 admins: Zqcanary Admin, guest_zqcanary.test#EXT#@zqcanary.test' "Remove Zqcanary Admin from the role"
        & $row 'ENTRA-GUEST-001.1' 'Guest User Access Restriction' 'Review' '203.0.113.77'
        & $row 'ENTRA-GROUP-001.1' 'Users Can Create Security Groups' 'Pass' '12' -Recommended 'zqcanary policy'
        & $row 'ZQCANARY-CUSTOM-001.1' 'zqcanary custom check' 'Unknown' ''
        & $row 'CA-MFA-ALL-001.1' 'MFA Required for All Users' 'Fail' 'No policy'
        & $row 'ENTRA-PERUSER-001.1' 'Per-user MFA (Legacy)' 'Fail' '1 account: zqcanary@zqcanary.test' 'Turn off MFA for zqcanary'
    ) | Export-Csv "$run/07b-Entra-Security-Config.csv"
    [pscustomobject]@{ DisplayName = 'zqcanary app'; Notes = 'zqcanary secret' } | Export-Csv "$run/06-App-Registrations.csv"
    @(
        [pscustomobject]@{ FeatureId = 'conditional-access'; LicenseStatus = 'Licensed'; Products = 'Microsoft 365 E5; zqcanary product' }
        [pscustomobject]@{ FeatureId = 'customer-lockbox'; LicenseStatus = 'Not licensed'; Products = '' }
    ) | Export-Csv "$run/40-License-Utilization.csv"
    @(
        [pscustomobject]@{ FeatureId = 'conditional-access'; Result = 'In use'; Evidence = '7 of 9 policies are on.'; EvidenceChecks = 'ENTRA-CA-003'; EvidenceSource = '05-Conditional-Access.csv' }
        [pscustomobject]@{ FeatureId = 'customer-lockbox'; Result = 'Not licensed'; Evidence = ''; EvidenceChecks = ''; EvidenceSource = '' }
    ) | Export-Csv "$run/41-Feature-Adoption.csv"
    @(
        [pscustomobject]@{ FeatureId = 'conditional-access'; ReadinessState = 'In use'; Blockers = '' }
        [pscustomobject]@{ FeatureId = 'customer-lockbox'; ReadinessState = 'Not licensed'; Blockers = 'Requires Office 365 E5' }
    ) | Export-Csv "$run/42-Feature-Readiness.csv"
    @(
        [pscustomobject]@{ Section = 'Tenant'; Collector = 'Tenant Information'; FileName = '01-Tenant-Info.csv'; Status = 'Complete'; Items = 1; Error = '' }
        [pscustomobject]@{ Section = 'Identity'; Collector = 'User Summary'; FileName = '02-User-Summary.csv'; Status = 'Complete'; Items = 1; Error = '' }
        [pscustomobject]@{ Section = 'Identity'; Collector = 'Entra Security Config'; FileName = '07b-Entra-Security-Config.csv'; Status = 'Complete'; Items = 8; Error = '' }
        [pscustomobject]@{ Section = 'Identity'; Collector = 'App Registrations'; FileName = '06-App-Registrations.csv'; Status = 'Partial'; Items = 1; Error = "Request for $tenantId failed" }
        [pscustomobject]@{ Section = 'ValueOpportunity'; Collector = 'License Utilization'; FileName = '40-License-Utilization.csv'; Status = 'Complete'; Items = 2; Error = '' }
        [pscustomobject]@{ Section = 'ValueOpportunity'; Collector = 'Feature Adoption'; FileName = '41-Feature-Adoption.csv'; Status = 'Complete'; Items = 2; Error = '' }
        [pscustomobject]@{ Section = 'ValueOpportunity'; Collector = 'Feature Readiness'; FileName = '42-Feature-Readiness.csv'; Status = 'Complete'; Items = 2; Error = '' }
    ) | Export-Csv "$run/_Assessment-Summary.csv"
    $null = & "$common/Export-AssessmentReport.ps1" -AssessmentFolder $run 3>$null
    $script:report = (Get-Item "$run/*Assessment-Report*.html").FullName
    $script:original = [IO.File]::ReadAllText($report)
    $script:before = Get-FileHash $report
    $script:result = Export-M365RedactedReport -AssessmentFolder $run -WarningVariable script:warned 3>$null
    $script:html = [IO.File]::ReadAllText($result.Path)
    $script:data = Read-CopyData $result.Path
}

Describe 'Export-M365RedactedReport' {
    It 'leaves the original report as it was and names the copy without the tenant' {
        (Get-FileHash $report).Hash | Should -Be $before.Hash
        Split-Path -Leaf $result.Path | Should -Match '^Redacted-Report(_\d{4}-\d\d-\d\d)?\.html$'
        @(Get-ChildItem $run -Force -Filter '.redacted-*').Count | Should -Be 0
        $warned | Should -Match 'Read the redacted copy before you share it'
    }

    It 'has nothing from the tenant anywhere in the file' {
        $original | Should -Match 'zqcanary'
        $html | Should -Not -Match 'zqcanary'
        $html | Should -Not -Match '7d1f0f52|203\.0\.113\.77|1234'
        foreach ($text in 'zqcanary', 'Zqcanary Holdings', 'zqcanary.test') {
            $bytes = [Text.Encoding]::UTF8.GetBytes($text)
            $html.Contains([Convert]::ToBase64String($bytes).TrimEnd('=').Substring(0, 8)) | Should -BeFalse
            $html.Contains([Convert]::ToHexString($bytes), 'OrdinalIgnoreCase') | Should -BeFalse
        }
        $html | Should -Match '<title>Redacted assessment</title>'
    }

    It 'keeps every result, its status and the guidance that ships with the module' {
        $data.findings.Count | Should -Be 8
        @($data.findings.status) | Should -Be @('Fail', 'Pass', 'Warning', 'Review', 'Pass', 'Unknown', 'Fail', 'Fail')
        $first = $data.findings[0]
        $first.setting | Should -Be 'Security Defaults Enabled'
        $first.current | Should -Be 'False'
        $first.frameworks.Count | Should -BeGreaterThan 3
        $first.rationale | Should -Not -BeNullOrEmpty
        $first.references[0].url | Should -Match '^https://learn\.microsoft\.com/'
        $data.domainStats['Entra ID'].total | Should -Be (Get-ReportDataText -Html $original | ConvertFrom-Json -AsHashtable).domainStats['Entra ID'].total
    }

    It 'names the fix that comes first (#1467)' {
        $data.findings[7].remediation | Should -Not -BeNullOrEmpty
        $data.findings[7].fixFirst.checkId | Should -Be 'CA-MFA-ALL-001'
        $data.findings[7].fixFirst.setting | Should -Be 'MFA Required for All Users'
        $data.findings[6].fixFirst | Should -BeNullOrEmpty
    }

    It 'replaces a name or step that is not standard text and says how many' {
        $data.findings[1].setting | Should -Not -Match 'Expiration:'
        $data.findings[1].setting | Should -Not -BeNullOrEmpty
        $data.findings[1].remediation | Should -Be 'Microsoft 365 admin center > Settings > Org settings > Security & privacy > Password expiration policy'
        $data.findings[2].current | Should -Be 'Withheld'
        $data.findings[2].remediation | Should -Not -Match 'Admin from the role'
        $data.findings[3].current | Should -Be 'Withheld'
        $data.findings[4].current | Should -Be '12'
        $data.findings[4].recommended | Should -Be 'Withheld'
        $data.findings[5].checkId | Should -BeNullOrEmpty
        $data.findings[5].setting | Should -Be 'Withheld'
        $data.redacted.names | Should -Be 2
        $data.redacted.values | Should -Be 4
        $result.WithheldNames | Should -Be 2
        $data.findings[0].evidence.Keys | Should -Be 'collectionMethod'
    }

    It 'keeps the use of licensed features, with Microsoft product names and nothing else from the tenant' {
        $value = $data['valueOpportunity']
        $value['licensesRead'] | Should -BeTrue
        $feature = $value['features'] | Where-Object { $_['id'] -eq 'conditional-access' }
        $feature['result'] | Should -Be 'In use'
        $feature['products'] | Should -Be 'Microsoft 365 E5'
        $feature['evidence'] | Should -Be 'Withheld'
        $feature['source'] | Should -BeNullOrEmpty
        $feature['checks'] | Should -Be 'ENTRA-CA-003'
        $value['notLicensed'][0]['licenseName'] | Should -Be 'Office 365 E5'
        $schema = "$common/../schemas/report-data.schema.json"
        Test-Json -Json (@{ valueOpportunity = $value } | ConvertTo-Json -Depth 20) -Schema (Get-Content $schema -Raw | ConvertFrom-Json -AsHashtable | ForEach-Object { $_.Remove('required'); $_ } | ConvertTo-Json -Depth 50) | Should -BeTrue
    }

    It 'keeps how many accounts, roles and devices changed, without naming any (#1461)' {
        $source = Get-ReportDataText -Html $original | ConvertFrom-Json -AsHashtable -Depth 100 -DateKind String
        $source.reportExtras.inventoryChanges = @{ omitted = 0
            areas = @(
                @{ key = 'adminRoles'; label = 'Admin roles'; compared = $true; reason = ''; before = 4; after = 6; added = 2; removed = 0; changed = 0 }
                @{ key = 'accounts'; label = 'Accounts'; compared = $false; reason = 'Not complete in this run'; before = 0; after = 0; added = 0; removed = 0; changed = 0 })
            changes = @(
                @{ area = 'adminRoles'; change = 'Added'; risk = 'High'; what = 'New holder of an admin role'; name = 'Zqcanary Admin'; id = 'zqcanary@zqcanary.test'; access = 'Global Administrator'; details = @(@{ field = 'Type'; before = ''; after = 'User' }) }
                @{ area = 'adminRoles'; change = 'Added'; risk = 'High'; what = 'New holder of an admin role'; name = 'B'; id = ''; access = 'Zqcanary custom role'; details = @() }
                @{ area = 'forwarding'; change = 'Added'; risk = 'High'; what = 'Mail is now forwarded to an outside address'; name = 'C'; id = ''; access = 'me@zqcanary.test'; details = @() }) }
        $path = Join-Path $TestDrive 'changes.html'
        Write-Report -Path $path -Data $source
        $copy = Export-M365RedactedReport -ReportPath $path -OutputPath (Join-Path $TestDrive 'changes-copy.html') 3>$null
        [IO.File]::ReadAllText($copy.Path) | Should -Not -Match 'zqcanary'
        $kept = (Read-CopyData $copy.Path).reportExtras.inventoryChanges
        @($kept.changes).Count | Should -Be 3
        $kept.changes[0].what | Should -Be 'New holder of an admin role'
        $kept.changes[0].access | Should -Be 'Global Administrator'
        $kept.changes[1].access | Should -BeNullOrEmpty
        @($kept.changes.name | Select-Object -Unique) | Should -Be 'Withheld'
        $kept.areas[0].added | Should -Be 2
        $kept.areas[1].reason | Should -Be 'Not complete in this run'
    }

    It 'says that a collector failed without its message' {
        $failed = $data.collection.collectors | Where-Object Collector -EQ 'App Registrations'
        $failed.Status | Should -Be 'Partial'
        $failed.Error | Should -Be 'Withheld'
    }

    It 'withholds marked text in every field of the report, and every unknown field' {
        $source = Get-ReportDataText -Html $original | ConvertFrom-Json -AsHashtable -Depth 100 -DateKind String
        # Fill what this run did not collect, so that the lists below have values to leak.
        $source.assessmentDecisions = @{ schemaVersion = '1.0'; decisions = @(@{ approvedBy = 'A'; justification = 'B' }) }
        $source.findings[0].decision = @{ type = 'AcceptedRisk'; state = 'Active'; approvedBy = 'A' }
        $source.findings[0].actionable = $false
        $source.trendData = @(@{ Label = 'A' }, @{ Label = 'B' })
        $source.tenantLogo = 'data:image/png;base64,AAAA'
        $source.reportLogo = 'data:image/png;base64,AAAA'
        $source.reportExtras.inventoryChanges = @{ omitted = 3
            areas = @(@{ key = 'accounts'; label = 'Accounts'; compared = $true; reason = ''; added = 1 })
            changes = @(@{ area = 'adminRoles'; change = 'Added'; risk = 'High'; what = 'A'; name = 'B'; id = 'C'; access = 'D'; details = @(@{ field = 'E'; before = 'F'; after = 'G' }) }) }
        $source.reportExtras.drift = @{ baseline = @{ Label = 'A' }; changes = @(@{ setting = 'A' }) }
        $source.permissions = @{ missing = @('A') }
        $source.mfaStats = @{ total = 5; none = 1; standard = 4; excluded = 1; excludedReasons = '1 emergency account' }
        $source.score = @(@{ Percentage = '60'; CurrentScore = '6'; MaxScore = '10'; Tenant = 'A' })
        $source.ca = @(@{ DisplayName = 'A' })
        $source.secureScoreItems = @(@{ id = 'scid_1'; area = 'Devices'; title = 'A'; url = 'https://security.microsoft.com/?tid=A' })
        $source.dns = @(@{ Domain = 'A' })
        $source.indicators = @(@{ checkId = 'IOC-ZQ-001.1'; status = 'Fail'; setting = 'A'; current = 'B' })
        $source.mailboxSummary = @{ Note = 'A' }
        $script:canaries = 0
        Add-Canary -Node $source -Keep 'schemaVersion', 'status', 'checkId'
        $canaries | Should -BeGreaterThan 300
        $path = Join-Path $TestDrive 'marked.html'
        Write-Report -Path $path -Data $source
        $copy = Export-M365RedactedReport -ReportPath $path -OutputPath (Join-Path $TestDrive 'marked-copy.html') 3>$null
        [IO.File]::ReadAllText($copy.Path) | Should -Not -Match 'zqcanary'
        $marked = Read-CopyData $copy.Path
        $marked.findings.Count | Should -Be 8
        $marked.findings[0].actionable | Should -BeTrue
        $marked.redacted.decisions | Should -Be 1
        $marked.mfaStats.total | Should -Be 5
        $marked.assessedAt | Should -BeNullOrEmpty
        $marked.Keys | Should -Not -Contain 'tenantLogo'
    }

    It 'works on a Lightweight report' {
        $null = & "$common/Export-AssessmentReport.ps1" -AssessmentFolder $run -ReportMode Lightweight -OutputPath "$TestDrive/light.html" 3>$null
        $copy = Export-M365RedactedReport -ReportPath "$TestDrive/light.html" -OutputPath "$TestDrive/light-copy.html" 3>$null
        $copy.Findings | Should -Be 8
        [IO.File]::ReadAllText($copy.Path) | Should -Not -Match 'zqcanary'
    }

    It 'never replaces a file' {
        { Export-M365RedactedReport -AssessmentFolder $run } | Should -Throw '*already exists*'
        { Export-M365RedactedReport -ReportPath $report -OutputPath $report } | Should -Throw '*already exists*'
        (Get-FileHash $report).Hash | Should -Be $before.Hash
    }

    It 'writes nothing with -WhatIf' {
        Export-M365RedactedReport -ReportPath $report -OutputPath "$TestDrive/whatif.html" -WhatIf | Should -BeNullOrEmpty
        Test-Path "$TestDrive/whatif.html" | Should -BeFalse
    }

    It 'refuses a saved copy, a Legacy report and a page with two data blocks' {
        $edited = $original.Replace('window.REPORT_OVERRIDES = null;', 'window.REPORT_OVERRIDES = {"hiddenFindings":["a"]};')
        [IO.File]::WriteAllText("$TestDrive/edited.html", $edited)
        { Export-M365RedactedReport -ReportPath "$TestDrive/edited.html" -OutputPath "$TestDrive/x.html" } | Should -Throw '*saved from the report*'
        [IO.File]::WriteAllText("$TestDrive/legacy.html", $original.Replace(' data-report-candidate', ''))
        { Export-M365RedactedReport -ReportPath "$TestDrive/legacy.html" -OutputPath "$TestDrive/x.html" } | Should -Throw '*not a report that can be redacted*'
        [IO.File]::WriteAllText("$TestDrive/two.html", $original + '<script>window.REPORT_DATA = {};</script>')
        { Export-M365RedactedReport -ReportPath "$TestDrive/two.html" -OutputPath "$TestDrive/x.html" } | Should -Throw
        Test-Path "$TestDrive/x.html" | Should -BeFalse
    }

    It 'leaves no file when the check fails or stops with an error' {
        Mock Test-RedactedReport { 'The copy has inventory records.' }
        { Export-M365RedactedReport -ReportPath $report -OutputPath "$TestDrive/failed.html" } | Should -Throw '*no file was written*'
        Mock Test-RedactedReport { Write-Error 'broken' }
        { Export-M365RedactedReport -ReportPath $report -OutputPath "$TestDrive/failed.html" } | Should -Throw
        Mock Test-RedactedReport { }
        { Export-M365RedactedReport -ReportPath $report -OutputPath "$TestDrive/failed.html" } | Should -Throw '*no file was written*'
        Test-Path "$TestDrive/failed.html" | Should -BeFalse
        @(Get-ChildItem $TestDrive -Force -Filter '.redacted-*').Count | Should -Be 0
    }
}

Describe 'Test-RedactedReport' {
    BeforeAll {
        $script:shipped = Get-ShippedText
        $script:source = Get-ReportDataText -Html $original | ConvertFrom-Json -AsHashtable -Depth 100 -DateKind String
        function Test-Changed {
            param([scriptblock]$Change)
            $changed = Get-ReportDataText -Html $html | ConvertFrom-Json -AsHashtable -Depth 100 -DateKind String
            & $Change $changed
            $json = $changed | ConvertTo-Json -Depth 60 -Compress -EscapeHandling EscapeHtml
            Test-RedactedReport -Html ($html.Replace((Get-ReportDataText -Html $html), $json)) -Shipped $shipped -Source $source
        }
    }

    It 'passes a correct copy' {
        Test-Changed { } | Should -BeExactly 'Passed'
    }

    It 'catches <Name>' -ForEach @(
        @{ Name = 'a leaked value'; Change = { param($d) $d.findings[0].current = 'Zqcanary Admin' } }
        @{ Name = 'a leaked list item'; Change = { param($d) $d.findings[0].frameworks += 'zqcanary' } }
        @{ Name = 'an unknown top-level field'; Change = { param($d) $d.assessmentDecisions = @{} } }
        @{ Name = 'an unknown nested field'; Change = { param($d) $d.findings[0]['zqcanary'] = 1 } }
        @{ Name = 'inventory records'; Change = { param($d) $d.dns = @(@{ status = 'Pass' }) } }
        @{ Name = 'an unknown check ID'; Change = { param($d) $d.findings[0].checkId = 'ZQCANARY-001.1' } }
        @{ Name = 'a missing result'; Change = { param($d) $d.findings = @($d.findings | Select-Object -Skip 1) } }
    ) {
        Test-Changed $Change | Should -Not -BeExactly 'Passed'
    }

    It 'catches a change outside the data' {
        Test-RedactedReport -Html $html.Replace('</body>', '<!-- zqcanary --></body>') -Shipped $shipped -Source $source | Should -Match 'page around the data'
        Test-RedactedReport -Html '<html></html>' -Shipped $shipped -Source $source | Should -Match 'no readable data'
    }
}
