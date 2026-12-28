BeforeAll {
    . (Join-Path $PSScriptRoot '../../src/M365-Assess/Common/Get-RedactionRules.ps1')
    . (Join-Path $PSScriptRoot '../../src/M365-Assess/Common/Export-EvidencePackage.ps1')
}

Describe 'Export-EvidencePackage (D4 #788)' {

    BeforeEach {
        # Build a minimal fake assessment folder.
        $script:assessFolder = Join-Path -Path $TestDrive -ChildPath 'Assessment_test'
        New-Item -Path $script:assessFolder -ItemType Directory -Force | Out-Null

        # Summary CSV (the only file Export-EvidencePackage requires; everything else is best-effort)
        @(
            [PSCustomObject]@{ Collector = 'EXO'; FileName = 'exo-config.csv'; Items = 1; Status = 'Complete' }
        ) | Export-Csv -Path (Join-Path $script:assessFolder '_Assessment-Summary.csv') -Encoding UTF8

        # Per-collector CSV with structured evidence
        @(
            [PSCustomObject]@{
                CheckId            = 'EXO-AUTH-001.1'
                Setting            = 'Modern Authentication Enabled'
                Status             = 'Pass'
                Category           = 'Authentication'
                CurrentValue       = 'True'
                RecommendedValue   = 'True'
                Remediation        = ''
                ObservedValue      = 'True'
                ExpectedValue      = 'True'
                EvidenceSource     = 'Get-OrganizationConfig'
                EvidenceTimestamp  = ''
                CollectionMethod   = 'Direct'
                PermissionRequired = 'Exchange Online: View-Only Configuration'
                Confidence         = '1.0'
                Limitations        = ''
            }
        ) | Export-Csv -Path (Join-Path $script:assessFolder 'exo-config.csv') -Encoding UTF8

        # Stub HTML + XLSX so the package picks them up
        Set-Content -Path (Join-Path $script:assessFolder 'fake_Assessment-Report.html') -Value '<html><body>stub</body></html>'
        Set-Content -Path (Join-Path $script:assessFolder 'fake_Compliance-Matrix.xlsx')  -Value 'stub-bytes'
    }

    It 'writes a ZIP at the expected location' {
        $out = Join-Path $TestDrive 'package.zip'
        $result = Export-EvidencePackage -AssessmentFolder $script:assessFolder -OutputPath $out -TenantName 'test'
        $result | Should -Be $out
        Test-Path $out | Should -BeTrue
    }

    It 'writes next to a relative assessment folder, whatever the process folder is' {
        # Set-Location does not move the process folder that .NET resolves against.
        $processFolder = [Environment]::CurrentDirectory
        Push-Location -LiteralPath $TestDrive
        try {
            [Environment]::CurrentDirectory = [System.IO.Path]::GetTempPath()
            $null = New-Item -Path './Relative-Output' -ItemType Directory
            Copy-Item -LiteralPath $script:assessFolder -Destination './Relative-Output/Assessment_rel' -Recurse
            $result = Export-EvidencePackage -AssessmentFolder './Relative-Output/Assessment_rel' -TenantName 'rel'
        }
        finally {
            [Environment]::CurrentDirectory = $processFolder
            Pop-Location
        }
        [System.IO.Path]::IsPathRooted($result) | Should -BeTrue
        @(Get-ChildItem -LiteralPath (Join-Path $TestDrive 'Relative-Output') -Filter 'rel_EvidencePackage_*.zip').Count | Should -Be 1
    }

    It 'includes the seven documented files plus a manifest' {
        $out = Join-Path $TestDrive 'package.zip'
        Export-EvidencePackage -AssessmentFolder $script:assessFolder -OutputPath $out -TenantName 'test' | Out-Null

        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [System.IO.Compression.ZipFile]::OpenRead($out)
        try {
            $names = @($zip.Entries | ForEach-Object { $_.FullName })
        } finally { $zip.Dispose() }

        $names | Should -Contain 'manifest.json'
        $names | Should -Contain 'full-report.html'
        $names | Should -Contain 'compliance-matrix.xlsx'
        $names | Should -Contain 'findings.json'
        $names | Should -Contain 'permissions-summary.json'
        $names | Should -Contain 'run-metadata.json'
        $names | Should -Contain 'known-limitations.md'
        $names | Should -Contain 'README.md'
    }

    It 'manifest SHA-256 hashes match the file contents in the ZIP' {
        $out = Join-Path $TestDrive 'package.zip'
        Export-EvidencePackage -AssessmentFolder $script:assessFolder -OutputPath $out -TenantName 'test' | Out-Null

        $extract = Join-Path $TestDrive 'extract'
        if (Test-Path $extract) { Remove-Item -Recurse -Force $extract }
        New-Item -Path $extract -ItemType Directory -Force | Out-Null
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($out, $extract)

        $manifest = Get-Content (Join-Path $extract 'manifest.json') -Raw | ConvertFrom-Json
        foreach ($entry in $manifest.files) {
            $actual = (Get-FileHash -Path (Join-Path $extract $entry.path) -Algorithm SHA256).Hash.ToLower()
            $actual | Should -Be $entry.sha256
        }
    }

    It 'redaction strips UPNs from findings.json when -Redact is supplied' {
        # Add a finding with a UPN
        @(
            [PSCustomObject]@{
                CheckId            = 'TEST-001.1'
                Setting            = 'admin@contoso.com is global admin'
                Status             = 'Warning'
                Category           = 'Auth'
                CurrentValue       = 'admin@contoso.com'
                RecommendedValue   = 'least-privilege'
                Remediation        = ''
                ObservedValue      = ''
                ExpectedValue      = ''
                EvidenceSource     = ''
                EvidenceTimestamp  = ''
                CollectionMethod   = ''
                PermissionRequired = ''
                Confidence         = ''
                Limitations        = ''
            }
        ) | Export-Csv -Path (Join-Path $script:assessFolder 'admin-config.csv') -Encoding UTF8

        $out = Join-Path $TestDrive 'package-redacted.zip'
        Export-EvidencePackage -AssessmentFolder $script:assessFolder -OutputPath $out -TenantName 'test' -Redact -TenantDisplayName 'Contoso' | Out-Null

        $extract = Join-Path $TestDrive 'extract-redacted'
        if (Test-Path $extract) { Remove-Item -Recurse -Force $extract }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($out, $extract)

        $findings = Get-Content (Join-Path $extract 'findings.json') -Raw
        $findings | Should -Not -Match 'admin@contoso\.com'
        $findings | Should -Match '<user-[0-9a-f]{16}>'
    }

    It 'should leave out a redacted file when the second check still finds something (#1429)' {
        [PSCustomObject]@{ CheckId = 'TEST-002.1'; Setting = 'Any name'; Status = 'Fail'; CurrentValue = 'x' } |
            Export-Csv -Path (Join-Path $script:assessFolder '15c-Some-Collector.csv') -Encoding UTF8
        Mock Get-RedactionLeftover { 'an email address' } -ParameterFilter { $Text -match 'TEST-002' }
        $out = Join-Path $TestDrive 'package-leftover.zip'
        Export-EvidencePackage -AssessmentFolder $script:assessFolder -OutputPath $out -TenantName 'test' -Redact -WarningAction SilentlyContinue | Out-Null
        $extract = Join-Path $TestDrive 'extract-leftover'
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($out, $extract)
        Test-Path (Join-Path $extract 'findings.json') | Should -BeFalse
        $meta = Get-Content (Join-Path $extract 'run-metadata.json') -Raw | ConvertFrom-Json
        @($meta.redactionNotes) -join ' ' | Should -Match 'findings\.json was omitted: .* still found an email address'
        (Get-Content (Join-Path $extract 'manifest.json') -Raw | ConvertFrom-Json).files.path | Should -Not -Contain 'findings.json'
    }

    It 'should pack findings from a file without config in its name (#1430)' {
        [PSCustomObject]@{ CheckId = 'TEST-003.1'; Setting = 'Any name'; Status = 'Fail'; CurrentValue = 'x' } |
            Export-Csv -Path (Join-Path $script:assessFolder '25-Defender-Policies.csv') -Encoding UTF8
        $out = Join-Path $TestDrive 'package-names.zip'
        Export-EvidencePackage -AssessmentFolder $script:assessFolder -OutputPath $out -TenantName 'test' | Out-Null
        $extract = Join-Path $TestDrive 'extract-names'
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($out, $extract)
        Get-Content (Join-Path $extract 'findings.json') -Raw | Should -Match 'TEST-003'
    }

    It 'records redactionApplied=true in run-metadata.json when -Redact is supplied' {
        $out = Join-Path $TestDrive 'package-meta.zip'
        Export-EvidencePackage -AssessmentFolder $script:assessFolder -OutputPath $out -TenantName 'test' -Redact | Out-Null

        $extract = Join-Path $TestDrive 'extract-meta'
        if (Test-Path $extract) { Remove-Item -Recurse -Force $extract }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($out, $extract)

        $meta = Get-Content (Join-Path $extract 'run-metadata.json') -Raw | ConvertFrom-Json
        $meta.redactionApplied | Should -BeTrue
        $meta.tenantName       | Should -Be '<tenant>'
    }

    Context 'when -Redact is supplied and the report has a data island' {
        BeforeEach {
            $reportHtml = @'
<!DOCTYPE html>
<html><head><title>Contoso Assessment</title><style>a::before{content:"x"}</style></head>
<body><div id="root"></div>
<script>
window.REPORT_DATA = {"tenant":{"OrgDisplayName":"Contoso","TenantId":"11111111-2222-3333-4444-555555555555"},"findings":[{"checkId":"X-001.1","current":"line one\nadmin@contoso.com from 203.0.113.7","count":3,"flag":true,"none":null,"tags":["owner@contoso.com","plain"]}]};
</script>
<script id="report-overrides">window.REPORT_OVERRIDES = null;</script>
<script>var css="a::before";</script>
</body></html>
'@
            Set-Content -Path (Join-Path $script:assessFolder 'fake_Assessment-Report.html') -Value $reportHtml -Encoding UTF8

            $out = Join-Path $TestDrive 'package-html.zip'
            Export-EvidencePackage -AssessmentFolder $script:assessFolder -OutputPath $out -TenantName 'test' -Redact -TenantDisplayName 'Contoso' | Out-Null
            $script:extract = Join-Path $TestDrive 'extract-html'
            if (Test-Path $script:extract) { Remove-Item -Recurse -Force $script:extract }
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            [System.IO.Compression.ZipFile]::ExtractToDirectory($out, $script:extract)
            $script:html = Get-Content (Join-Path $script:extract 'full-report.html') -Raw
        }

        It 'should remove addresses, IPs, GUIDs and the tenant name from the report data' {
            $script:html | Should -Not -Match 'admin@contoso\.com'
            $script:html | Should -Not -Match 'owner@contoso\.com'
            $script:html | Should -Not -Match '203\.0\.113\.7'
            $script:html | Should -Not -Match '11111111-2222-3333-4444-555555555555'
            $script:html | Should -Not -Match 'Contoso'
        }

        It 'should leave the script bundle and styles untouched' {
            $script:html | Should -Match 'a::before\{content:"x"\}'
            $script:html | Should -Match 'var css="a::before";'
            $script:html | Should -Match 'window\.REPORT_OVERRIDES = null;'
        }

        It 'should keep the data island valid JSON with types and escapes intact' {
            $island = [regex]::Match($script:html, '(?s)window\.REPORT_DATA\s*=\s*(.*?);\s*</script>').Groups[1].Value
            $data = $island | ConvertFrom-Json
            $data.findings[0].count | Should -Be 3
            $data.findings[0].flag | Should -BeTrue
            $data.findings[0].none | Should -BeNullOrEmpty
            $data.findings[0].current | Should -Match "^line one`n<user-[0-9a-f]{16}> from <ip-[0-9a-f]{16}>$"
            $data.findings[0].tags[1] | Should -Be 'plain'
        }

        It 'should not write a raw less-than sign inside the data island' {
            $island = [regex]::Match($script:html, '(?s)window\.REPORT_DATA\s*=\s*(.*?);\s*</script>').Groups[1].Value
            $island | Should -Not -Match '<'
        }

        It 'should leave the XLSX matrix out and say so in the metadata' {
            Test-Path (Join-Path $script:extract 'compliance-matrix.xlsx') | Should -BeFalse
            $meta = Get-Content (Join-Path $script:extract 'run-metadata.json') -Raw | ConvertFrom-Json
            @($meta.redactionNotes) -join ' ' | Should -Match 'compliance-matrix\.xlsx was omitted'
        }

        It 'should list only files that are present in the manifest' {
            $manifest = Get-Content (Join-Path $script:extract 'manifest.json') -Raw | ConvertFrom-Json
            $manifest.files.path | Should -Not -Contain 'compliance-matrix.xlsx'
            $manifest.files.path | Should -Contain 'full-report.html'
        }
    }

    Context 'when -Redact is supplied and the report data cannot be located' {
        It 'should leave the report out instead of shipping it unredacted' {
            # The BeforeEach stub report has no REPORT_DATA island.
            $out = Join-Path $TestDrive 'package-nohtml.zip'
            Export-EvidencePackage -AssessmentFolder $script:assessFolder -OutputPath $out -TenantName 'test' -Redact -WarningAction SilentlyContinue | Out-Null
            $extract = Join-Path $TestDrive 'extract-nohtml'
            if (Test-Path $extract) { Remove-Item -Recurse -Force $extract }
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            [System.IO.Compression.ZipFile]::ExtractToDirectory($out, $extract)

            Test-Path (Join-Path $extract 'full-report.html') | Should -BeFalse
            $meta = Get-Content (Join-Path $extract 'run-metadata.json') -Raw | ConvertFrom-Json
            @($meta.redactionNotes) -join ' ' | Should -Match 'full-report\.html was omitted'
        }
    }

    Context 'when two redacted packages are built from the same data' {
        It 'should produce different tokens for the same address' {
            @(
                [PSCustomObject]@{ CheckId = 'T-1.1'; Setting = 's'; Status = 'Fail'; CurrentValue = 'admin@contoso.com' }
            ) | Export-Csv -Path (Join-Path $script:assessFolder 'salt-config.csv') -Encoding UTF8

            $tokens = foreach ($n in 1, 2) {
                $out = Join-Path $TestDrive "package-salt$n.zip"
                Export-EvidencePackage -AssessmentFolder $script:assessFolder -OutputPath $out -TenantName 'test' -Redact -WarningAction SilentlyContinue | Out-Null
                $extract = Join-Path $TestDrive "extract-salt$n"
                if (Test-Path $extract) { Remove-Item -Recurse -Force $extract }
                Add-Type -AssemblyName System.IO.Compression.FileSystem
                [System.IO.Compression.ZipFile]::ExtractToDirectory($out, $extract)
                [regex]::Match((Get-Content (Join-Path $extract 'findings.json') -Raw), '<user-[0-9a-f]{16}>').Value
            }
            $tokens[0] | Should -Not -BeNullOrEmpty
            $tokens[0] | Should -Not -Be $tokens[1]
        }
    }

    It 'should redact the organization name and domains recorded in the tenant CSV (#1197)' {
        @([PSCustomObject]@{
            OrgDisplayName  = 'Fabrikam Holdings'
            TenantId        = '11111111-2222-3333-4444-555555555555'
            VerifiedDomains = 'fabrikam.com; fabrikam.onmicrosoft.com'
            DefaultDomain   = 'fabrikam.com'
        }) | Export-Csv -Path (Join-Path $script:assessFolder '01-Tenant-Info.csv') -Encoding UTF8
        @([PSCustomObject]@{
            CheckId      = 'DNS-SPF-001.1'
            Setting      = 'SPF record for fabrikam.com'
            Status       = 'Fail'
            CurrentValue = 'Fabrikam Holdings guest jane_example.com#EXT#@fabrikam.onmicrosoft.com'
        }) | Export-Csv -Path (Join-Path $script:assessFolder 'dns-config.csv') -Encoding UTF8

        $out = Join-Path $TestDrive 'package-tenant-csv.zip'
        Export-EvidencePackage -AssessmentFolder $script:assessFolder -OutputPath $out -TenantName 'test' -Redact 3>$null | Out-Null
        $extract = Join-Path $TestDrive 'extract-tenant-csv'
        if (Test-Path $extract) { Remove-Item -Recurse -Force $extract }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($out, $extract)

        $findings = Get-Content (Join-Path $extract 'findings.json') -Raw
        $findings | Should -Not -Match 'fabrikam'
        $findings | Should -Not -Match 'EXT#'
        $findings | Should -Match '<domain-[0-9a-f]{16}>'
    }

    Context 'OSCAL and gate results (#1193)' {
        BeforeEach {
            $sample = Get-Content (Join-Path $PSScriptRoot '../../docs/reference/samples/oscal-assessment-results.sample.json') -Raw
            $sample = $sample.Replace('M365-Assess assessment results: contoso', 'M365-Assess assessment results: fabrikam-lab.example')
            $sample = $sample.Replace('Microsoft 365 tenant contoso', 'Microsoft 365 tenant fabrikam-lab.example')
            Set-Content -Path (Join-Path $script:assessFolder '_Assessment-OSCAL-nist-800-53.json') -Value $sample -Encoding UTF8
            $gate = '{"outcome":"RunFailure","exitCode":1,"failedCollectors":[{"error":"403 for admin@contoso.com in 11111111-2222-3333-4444-555555555555"}]}'
            Set-Content -Path (Join-Path $script:assessFolder '_Gate-Result.json') -Value $gate -Encoding UTF8
            $script:schemaPath = Join-Path $PSScriptRoot '../Fixtures/Oscal/oscal_assessment-results_schema-1.1.3.json'

            function script:Expand-TestPackage {
                param([string]$Zip)
                $dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
                Add-Type -AssemblyName System.IO.Compression.FileSystem
                [System.IO.Compression.ZipFile]::ExtractToDirectory($Zip, $dir)
                return $dir
            }
        }

        It 'should add the OSCAL results and gate verdict to the package and manifest' {
            $out = Join-Path $TestDrive 'package-oscal.zip'
            Export-EvidencePackage -AssessmentFolder $script:assessFolder -OutputPath $out -TenantName 'test' | Out-Null
            $dir = Expand-TestPackage -Zip $out

            Test-Path (Join-Path $dir 'oscal-assessment-results-nist-800-53.json') | Should -BeTrue
            Test-Path (Join-Path $dir 'gate-result.json') | Should -BeTrue
            $manifest = Get-Content (Join-Path $dir 'manifest.json') -Raw | ConvertFrom-Json
            $manifest.files.path | Should -Contain 'oscal-assessment-results-nist-800-53.json'
            $manifest.files.path | Should -Contain 'gate-result.json'
            $meta = Get-Content (Join-Path $dir 'run-metadata.json') -Raw | ConvertFrom-Json
            $meta.oscalResults | Should -Be @('oscal-assessment-results-nist-800-53.json')
            $meta.gateResultIncluded | Should -BeTrue
        }

        It 'should redact the OSCAL document and keep it valid OSCAL' {
            $out = Join-Path $TestDrive 'package-oscal-redacted.zip'
            Export-EvidencePackage -AssessmentFolder $script:assessFolder -OutputPath $out -TenantName 'test' -Redact | Out-Null
            $dir = Expand-TestPackage -Zip $out

            $oscal = Get-Content (Join-Path $dir 'oscal-assessment-results-nist-800-53.json') -Raw
            $oscal | Should -Not -Match 'fabrikam-lab'
            $oscal | Should -Match '<tenant>'
            Test-Json -Json $oscal -SchemaFile $script:schemaPath | Should -BeTrue

            $doc = $oscal | ConvertFrom-Json -Depth 50
            $result = $doc.'assessment-results'.results[0]
            $observationIds = @($result.observations.uuid)
            foreach ($ref in @($result.findings.'related-observations'.'observation-uuid')) {
                $observationIds | Should -Contain $ref
            }
            $doc.'assessment-results'.'import-ap'.href | Should -Be ('#' + $doc.'assessment-results'.'back-matter'.resources[0].uuid)
        }

        It 'should give the redacted OSCAL document different identifiers from the source' {
            $out = Join-Path $TestDrive 'package-oscal-ids.zip'
            Export-EvidencePackage -AssessmentFolder $script:assessFolder -OutputPath $out -TenantName 'test' -Redact | Out-Null
            $dir = Expand-TestPackage -Zip $out

            $source = Get-Content (Join-Path $script:assessFolder '_Assessment-OSCAL-nist-800-53.json') -Raw | ConvertFrom-Json -Depth 50
            $redacted = Get-Content (Join-Path $dir 'oscal-assessment-results-nist-800-53.json') -Raw | ConvertFrom-Json -Depth 50
            $redacted.'assessment-results'.uuid | Should -Not -Be $source.'assessment-results'.uuid
        }

        It 'should redact the gate verdict' {
            $out = Join-Path $TestDrive 'package-gate-redacted.zip'
            Export-EvidencePackage -AssessmentFolder $script:assessFolder -OutputPath $out -TenantName 'test' -Redact | Out-Null
            $dir = Expand-TestPackage -Zip $out

            $gate = Get-Content (Join-Path $dir 'gate-result.json') -Raw
            $gate | Should -Not -Match 'admin@contoso\.com'
            $gate | Should -Not -Match '11111111-2222'
            ($gate | ConvertFrom-Json).exitCode | Should -Be 1
        }

        It 'should leave them out when the report source is ambiguous' {
            Set-Content -Path (Join-Path $script:assessFolder 'second_Assessment-Report.html') -Value '<html><body>stub</body></html>'
            $out = Join-Path $TestDrive 'package-oscal-untrusted.zip'
            Export-EvidencePackage -AssessmentFolder $script:assessFolder -OutputPath $out -TenantName 'test' 3>$null | Out-Null
            $dir = Expand-TestPackage -Zip $out

            Test-Path (Join-Path $dir 'oscal-assessment-results-nist-800-53.json') | Should -BeFalse
            Test-Path (Join-Path $dir 'gate-result.json') | Should -BeFalse
            $meta = Get-Content (Join-Path $dir 'run-metadata.json') -Raw | ConvertFrom-Json
            $meta.redactionNotes -join ' ' | Should -Match 'OSCAL and gate results were omitted'
        }
    }

    Context 'OSCAL and gate results with a Full report' {
        BeforeEach {
            $island = '{"schemaVersion":"1.0","reportExtras":{"schemaVersion":"1.0","sources":[]}}'
            $html = "<html lang=`"en`" data-report-candidate><body><script>window.REPORT_DATA = $island;</script></body></html>"
            # TestDrive persists across tests in this block; start each one clean.
            Remove-Item -Path (Join-Path $script:assessFolder '_Assessment-Provenance.json') -Force -ErrorAction SilentlyContinue
            Remove-Item -Path (Join-Path $script:assessFolder 'fake_Assessment-Report.html') -Force
            Set-Content -Path (Join-Path $script:assessFolder 'fake_Assessment-Report.html') -Value $html -Encoding UTF8
            $sample = Get-Content (Join-Path $PSScriptRoot '../../docs/reference/samples/oscal-assessment-results.sample.json') -Raw
            Set-Content -Path (Join-Path $script:assessFolder '_Assessment-OSCAL-nist-800-53.json') -Value $sample -Encoding UTF8
            Set-Content -Path (Join-Path $script:assessFolder '_Gate-Result.json') -Value '{"outcome":"Passed","exitCode":0}' -Encoding UTF8

            function script:Write-TestProvenance {
                $artifacts = @(Get-ChildItem -LiteralPath $script:assessFolder -File | ForEach-Object {
                    [ordered]@{ name = $_.Name; bytes = $_.Length; sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
                })
                [ordered]@{ toolName = 'M365-Assess'; outputArtifacts = $artifacts } | ConvertTo-Json -Depth 4 |
                    Set-Content -Path (Join-Path $script:assessFolder '_Assessment-Provenance.json') -Encoding UTF8
            }
            function script:Get-TestPackageNames {
                param([string]$Zip)
                Add-Type -AssemblyName System.IO.Compression.FileSystem
                $archive = [System.IO.Compression.ZipFile]::OpenRead($Zip)
                try { return @($archive.Entries | ForEach-Object { $_.FullName }) } finally { $archive.Dispose() }
            }
        }

        It 'should include them when the run provenance records them with the report' {
            Write-TestProvenance
            $out = Join-Path $TestDrive 'package-full.zip'
            Export-EvidencePackage -AssessmentFolder $script:assessFolder -OutputPath $out -TenantName 'test' 3>$null | Out-Null

            $names = Get-TestPackageNames -Zip $out
            $names | Should -Contain 'oscal-assessment-results-nist-800-53.json'
            $names | Should -Contain 'gate-result.json'
        }

        It 'should leave out a file changed after the run' {
            Write-TestProvenance
            Add-Content -Path (Join-Path $script:assessFolder '_Assessment-OSCAL-nist-800-53.json') -Value ' '
            $out = Join-Path $TestDrive 'package-full-changed.zip'
            Export-EvidencePackage -AssessmentFolder $script:assessFolder -OutputPath $out -TenantName 'test' 3>$null | Out-Null

            $names = Get-TestPackageNames -Zip $out
            $names | Should -Not -Contain 'oscal-assessment-results-nist-800-53.json'
            $names | Should -Contain 'gate-result.json'
        }

        It 'should leave them out when there is no provenance' {
            $out = Join-Path $TestDrive 'package-full-noprov.zip'
            Export-EvidencePackage -AssessmentFolder $script:assessFolder -OutputPath $out -TenantName 'test' 3>$null | Out-Null

            $names = Get-TestPackageNames -Zip $out
            $names | Should -Not -Contain 'oscal-assessment-results-nist-800-53.json'
            $names | Should -Not -Contain 'gate-result.json'
        }
    }

    It 'rejects a non-existent assessment folder with a clear error' {
        { Export-EvidencePackage -AssessmentFolder 'C:\does\not\exist' -OutputPath (Join-Path $TestDrive 'x.zip') } |
            Should -Throw '*not found*'
    }
}
