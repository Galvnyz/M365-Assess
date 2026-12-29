BeforeDiscovery {
    # Nothing needed at discovery time
}

BeforeAll {
    $script:scriptPath = "$PSScriptRoot/../src/M365-Assess/Invoke-M365Assessment.ps1"
    # Normalize to absolute path
    $script:scriptPath = [System.IO.Path]::GetFullPath($script:scriptPath)
    $script:ast = [System.Management.Automation.Language.Parser]::ParseFile(
        $script:scriptPath, [ref]$null, [ref]$null
    )
}

Describe 'Invoke-M365Assessment - syntax and structure' {
    It 'script file exists' {
        Test-Path -Path $script:scriptPath | Should -Be $true
    }

    It 'parses without syntax errors' {
        $errors = $null
        [System.Management.Automation.Language.Parser]::ParseFile(
            $script:scriptPath, [ref]$null, [ref]$errors
        ) | Out-Null
        $errors | Should -BeNullOrEmpty
    }

    It 'has comment-based help with .SYNOPSIS' {
        $scriptContent = Get-Content -Path $script:scriptPath -Raw
        $scriptContent | Should -Match '\.SYNOPSIS'
    }

    It 'has comment-based help with .DESCRIPTION' {
        $scriptContent = Get-Content -Path $script:scriptPath -Raw
        $scriptContent | Should -Match '\.DESCRIPTION'
    }

    It 'has a -DryRun switch parameter' {
        $paramBlock = $script:ast.FindAll(
            { param($node) $node -is [System.Management.Automation.Language.ParameterAst] },
            $true
        )
        $dryRunParam = $paramBlock | Where-Object { $_.Name.VariablePath.UserPath -eq 'DryRun' }
        $dryRunParam | Should -Not -BeNullOrEmpty
    }

    It 'has a -SkipConnection switch parameter' {
        $paramBlock = $script:ast.FindAll(
            { param($node) $node -is [System.Management.Automation.Language.ParameterAst] },
            $true
        )
        $param = $paramBlock | Where-Object { $_.Name.VariablePath.UserPath -eq 'SkipConnection' }
        $param | Should -Not -BeNullOrEmpty
    }

    It 'has a -HeadlineFramework parameter (#963)' {
        $paramBlock = $script:ast.FindAll(
            { param($node) $node -is [System.Management.Automation.Language.ParameterAst] },
            $true
        )
        $param = $paramBlock | Where-Object { $_.Name.VariablePath.UserPath -eq 'HeadlineFramework' }
        $param | Should -Not -BeNullOrEmpty
    }

    It 'has an -ApplicableFramework parameter that defaults to all frameworks (#1468)' {
        $paramBlock = $script:ast.FindAll(
            { param($node) $node -is [System.Management.Automation.Language.ParameterAst] },
            $true
        )
        $param = $paramBlock | Where-Object { $_.Name.VariablePath.UserPath -eq 'ApplicableFramework' }
        $param | Should -Not -BeNullOrEmpty
        $param.DefaultValue | Should -BeNullOrEmpty
        $param.StaticType | Should -Be ([string[]])
    }

    # The decisions file is checked right after the framework ids. A missing one stops the
    # run there, before it connects to anything.
    It 'accepts -<Name> alone (#963, #1468)' -ForEach @{ Name = 'HeadlineFramework' }, @{ Name = 'ApplicableFramework' } {
        $params = @{ $Name = 'cis-m365-v7', 'soc2'; AssessmentDecisionsPath = Join-Path $TestDrive 'missing.json' }
        { & $script:scriptPath @params } | Should -Throw -ExpectedMessage '*missing.json*'
    }

    It 'stops on an unknown -<Name> id and names it (#963, #1468)' -ForEach @{ Name = 'HeadlineFramework' }, @{ Name = 'ApplicableFramework' } {
        $params = @{ $Name = 'cis-m365-v7', 'no-such-framework'; AssessmentDecisionsPath = Join-Path $TestDrive 'missing.json' }
        { & $script:scriptPath @params } | Should -Throw -ExpectedMessage "Unknown -$Name id(s): no-such-framework. Valid ids: *cis-m365-v7*"
    }

    It 'has a -TenantId parameter' {
        $paramBlock = $script:ast.FindAll(
            { param($node) $node -is [System.Management.Automation.Language.ParameterAst] },
            $true
        )
        $param = $paramBlock | Where-Object { $_.Name.VariablePath.UserPath -eq 'TenantId' }
        $param | Should -Not -BeNullOrEmpty
    }

    It 'has a -Section parameter' {
        $paramBlock = $script:ast.FindAll(
            { param($node) $node -is [System.Management.Automation.Language.ParameterAst] },
            $true
        )
        $param = $paramBlock | Where-Object { $_.Name.VariablePath.UserPath -eq 'Section' }
        $param | Should -Not -BeNullOrEmpty
    }

    It 'has a -OutputFolder parameter' {
        $paramBlock = $script:ast.FindAll(
            { param($node) $node -is [System.Management.Automation.Language.ParameterAst] },
            $true
        )
        $param = $paramBlock | Where-Object { $_.Name.VariablePath.UserPath -eq 'OutputFolder' }
        $param | Should -Not -BeNullOrEmpty
    }

    It 'has a -NonInteractive switch parameter' {
        $paramBlock = $script:ast.FindAll(
            { param($node) $node -is [System.Management.Automation.Language.ParameterAst] },
            $true
        )
        $param = $paramBlock | Where-Object { $_.Name.VariablePath.UserPath -eq 'NonInteractive' }
        $param | Should -Not -BeNullOrEmpty
    }

    # Issue #809: -SaveBaseline is a switch (was [string]). PowerShell parameter
    # binding does not allow a single non-switch param to accept both `-X` (no value)
    # and `-X 'foo'` (string value). The two-param shape is the cleanest fix:
    #   -SaveBaseline                       -> auto label 'manual-<timestamp>'
    #   -SaveBaseline -BaselineLabel 'foo'  -> custom label 'foo'
    It '-SaveBaseline is declared as [switch]' {
        $paramBlock = $script:ast.FindAll(
            { param($node) $node -is [System.Management.Automation.Language.ParameterAst] },
            $true
        )
        $param = $paramBlock | Where-Object { $_.Name.VariablePath.UserPath -eq 'SaveBaseline' }
        $param | Should -Not -BeNullOrEmpty
        $typeAttr = $param.Attributes | Where-Object { $_ -is [System.Management.Automation.Language.TypeConstraintAst] }
        $typeAttr.TypeName.Name | Should -Be 'switch' -Because '-SaveBaseline must be a switch so it accepts the bare-flag form'
    }

    It '-BaselineLabel is declared as [string]' {
        $paramBlock = $script:ast.FindAll(
            { param($node) $node -is [System.Management.Automation.Language.ParameterAst] },
            $true
        )
        $param = $paramBlock | Where-Object { $_.Name.VariablePath.UserPath -eq 'BaselineLabel' }
        $param | Should -Not -BeNullOrEmpty -Because 'a separate -BaselineLabel param carries the optional custom label'
        $typeAttr = $param.Attributes | Where-Object { $_ -is [System.Management.Automation.Language.TypeConstraintAst] }
        $typeAttr.TypeName.Name | Should -Be 'string'
    }

    It 'requires PowerShell 7.6 in both the entry point and manifest' {
        $scriptContent = Get-Content -Path $script:scriptPath -Raw
        $scriptContent | Should -Match '#Requires -Version 7\.6'
        $manifest = Import-PowerShellDataFile -Path "$PSScriptRoot/../src/M365-Assess/M365-Assess.psd1"
        $manifest.PowerShellVersion | Should -Be '7.6'
    }
}

Describe 'Invoke-M365Assessment - parameter validation' {
    It 'DryRun is a switch type parameter' {
        $paramBlock = $script:ast.FindAll(
            { param($node) $node -is [System.Management.Automation.Language.ParameterAst] },
            $true
        )
        $dryRunParam = $paramBlock | Where-Object { $_.Name.VariablePath.UserPath -eq 'DryRun' }
        $dryRunParam | Should -Not -BeNullOrEmpty
        # Switch parameters have a [switch] type constraint or no type (defaults to object)
        $typeConstraints = $dryRunParam.Attributes | Where-Object { $_ -is [System.Management.Automation.Language.TypeConstraintAst] }
        if ($typeConstraints) {
            $typeNames = $typeConstraints | ForEach-Object { $_.TypeName.Name }
            $typeNames | Should -Contain 'switch'
        }
    }

    It 'NonInteractive is a switch type parameter' {
        $paramBlock = $script:ast.FindAll(
            { param($node) $node -is [System.Management.Automation.Language.ParameterAst] },
            $true
        )
        $param = $paramBlock | Where-Object { $_.Name.VariablePath.UserPath -eq 'NonInteractive' }
        $param | Should -Not -BeNullOrEmpty
        $typeConstraints = $param.Attributes | Where-Object { $_ -is [System.Management.Automation.Language.TypeConstraintAst] }
        if ($typeConstraints) {
            $typeNames = $typeConstraints | ForEach-Object { $_.TypeName.Name }
            $typeNames | Should -Contain 'switch'
        }
    }
}

Describe 'Invoke-M365Assessment - SharePoint progress' {
    It 'closes the checks bar without DNS and suppresses Graph progress throughout discovery and review' {
        # Use a separate progress stream so the real Write-Progress and common
        # parameter handling run through the collector and its nested Graph calls.
        $collect = {
            param($src, $outputRoot)
            $ErrorActionPreference = 'Stop'
            $ProgressPreference = 'Continue'
            Get-ChildItem -Path "$src/Orchestrator" -Filter '*.ps1' | ForEach-Object { . $_.FullName }
            . "$src/Invoke-M365Assessment.ps1"

            function Get-AssessmentMaps {
                $inventory = @{ Name = '31-SharePoint-Inventory'; Script = 'Inventory/Get-SharePointInventory.ps1'; Label = 'SharePoint Inventory' }
                @{ SectionServiceMap = @{ Collaboration = @() }; SectionScopeMap = @{ Collaboration = @() }
                   SectionModuleMap = @{}; CollectorMap = [ordered]@{ Collaboration = @(); Inventory = @($inventory) }; DnsCollector = @{} }
            }
            function Connect-RequiredService { throw 'Unexpected connection' }
            function Resolve-M365Environment { throw 'Unexpected discovery' }
            function Test-BlockedScripts { $true }
            function Assert-GraphConnection { $true }
            $tenant = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
            function Get-MgContext { @{ TenantId = $tenant; Environment = 'Global'; AuthType = 'AppOnly' } }
            function Invoke-MgGraphRequest {
                [CmdletBinding()]param($Method, $Uri, $OutputFilePath)
                Write-Progress -Activity 'WriteRequestProgressActivity' -Status 'Graph Request completed.'
                if ($OutputFilePath) { return }
                $id = 'example.sharepoint.com,bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb,cccccccc-cccc-cccc-cccc-cccccccccccc'
                if ($Uri -like '*/sites/getAllSites*') {
                    return @{ value = @(@{ id = $id; webUrl = 'https://example.sharepoint.com/sites/Test'; isPersonalSite = $false }) }
                }
                if ($Uri -like '*/drives*') { return @{ value = @() } }
                if ($Uri -like '*/sites/*') { return @{ id = $id; isPersonalSite = $false } }
                throw 'Unexpected read'
            }

            # Stop after collection, before report generation.
            function Resolve-TenantIdentity { throw 'Collection finished' }
            try {
                Invoke-M365Assessment -TenantId $tenant -M365Environment commercial -Section Collaboration -SharePointInspectAll -OutputFolder $outputRoot -SkipConnection -NonInteractive
            } catch { if ($_.Exception.Message -ne 'Collection finished') { throw } }
        }
        $ps = [powershell]::Create()
        try {
            $null = $ps.AddScript($collect).AddArgument((Split-Path $script:scriptPath)).AddArgument($TestDrive).Invoke()
            $events = @($ps.Streams.Progress)
            $events.Activity | Should -Not -Contain 'WriteRequestProgressActivity'
            $events[0].Activity | Should -Be 'M365 Security Assessment'
            $events[1].RecordType | Should -Be 'Completed'
            $events[1].Activity | Should -Be 'M365 Security Assessment'
            $events[2].Activity | Should -Be 'SharePoint review'
            $events[2].RecordType | Should -Be 'Processing'
            $events[-1].Activity | Should -Be 'SharePoint review'
            $events[-1].RecordType | Should -Be 'Completed'
            (Import-Csv "$TestDrive/Assessment_*/_SharePoint-Scan.csv").Status | Should -Be 'CallerLimited'
        } finally { $ps.Dispose() }
    }
}

Describe 'Invoke-M365Assessment - SharePoint site selection' {
    BeforeAll {
        . $script:scriptPath
        $script:spoPreviewParameters = @{
            TenantId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
            Section = 'Collaboration'
            SkipConnection = $true
            OutputFolder = $TestDrive
            DryRun = $true
        }
    }

    It 'previews automatic discovery and directory checks without a site address or a connection' {
        $preview = Invoke-M365Assessment @spoPreviewParameters -SharePointInspectSites 5 -SharePointResolveAccess -NonInteractive 6>&1 | Out-String
        $preview | Should -Match 'up to 5 discovered sites'
        $preview | Should -Match 'Directory review'
        $preview | Should -Match 'No connections made'
    }

    It 'previews all sites or a count over 25, with limits per automatic batch' {
        $preview = Invoke-M365Assessment @spoPreviewParameters -SharePointInspectAll -SharePointBatchSize 10 -NonInteractive 6>&1 | Out-String
        $preview | Should -Match 'all eligible discovered sites'
        $preview | Should -Match 'higher sharing risk first'
        $preview | Should -Match '10 sites per batch'
        $preview | Should -Match 'No connections made'
        $preview = Invoke-M365Assessment @spoPreviewParameters -SharePointInspectSites 100 6>&1 | Out-String
        $preview | Should -Match 'up to 100 discovered sites'
        $preview | Should -Match '25 sites per batch'
    }

    It 'previews a targeted URL without disclosing the supplied path' {
        $preview = Invoke-M365Assessment @spoPreviewParameters -SharePointSiteUrl 'https://example.sharepoint.com/sites/PrivateProject' 6>&1 | Out-String
        $preview | Should -Match '1 selected site'
        $preview | Should -Not -Match 'PrivateProject|example.sharepoint.com'
    }

    It 'rejects ambiguous and unattended interactive selections before starting a review' {
        $url = 'https://example.sharepoint.com/sites/Finance'
        { Invoke-M365Assessment @spoPreviewParameters -SharePointInspectSites 5 -SharePointSiteUrl $url } | Should -Throw '*one site selection*'
        { Invoke-M365Assessment @spoPreviewParameters -SharePointInspectSites 5 -SharePointSelectSites } | Should -Throw '*one site selection*'
        { Invoke-M365Assessment @spoPreviewParameters -SharePointSelectSites -NonInteractive } | Should -Throw '*interactive console*'
        { Invoke-M365Assessment @spoPreviewParameters -SharePointInspectSites 0 } | Should -Throw
        { Invoke-M365Assessment @spoPreviewParameters -SharePointInspectAll -SharePointBatchSize 26 } | Should -Throw
        { Invoke-M365Assessment @spoPreviewParameters -SharePointBatchSize 10 } | Should -Throw '*BatchSize*'
        { Invoke-M365Assessment @spoPreviewParameters -SharePointInspectAll -SharePointInspectSites 2 } | Should -Throw '*one site selection*'
        { Invoke-M365Assessment @spoPreviewParameters -SharePointInspectAll -SharePointSiteUrl $url } | Should -Throw '*one site selection*'
        { Invoke-M365Assessment @spoPreviewParameters -SharePointInspectAll -SharePointSelectSites } | Should -Throw '*one site selection*'
        { Invoke-M365Assessment @spoPreviewParameters -SharePointSiteUrl ($url + '?secret') } | Should -Throw '*HTTPS site URL*'
        { Invoke-M365Assessment @spoPreviewParameters -SharePointIncludeFiles } | Should -Throw '*Select sites*'
        { Invoke-M365Assessment @spoPreviewParameters -SharePointSkipInherited } | Should -Throw '*Select sites*'
    }
}

Describe 'Invoke-M365Assessment - quick scan SharePoint check' {
    BeforeAll {
        . $script:scriptPath
        $script:quick = @{
            TenantId       = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
            SkipConnection = $true
            OutputFolder   = $TestDrive
            DryRun         = $true
            NonInteractive = $true
            QuickScan      = $true
        }
    }

    It 'previews the short check without the warning about long scans' {
        $preview = Invoke-M365Assessment @quick 6>&1 | Out-String
        $preview | Should -Match 'Quick SharePoint check'
        $preview | Should -Match 'up to 10 discovered sites, up to 100 items, 200 requests or 20 seconds\. File metadata: False'
        $preview | Should -Not -Match 'can take hours'
    }

    It 'keeps the limits the caller chose' {
        $preview = Invoke-M365Assessment @quick -SharePointInspectSites 50 6>&1 | Out-String
        $preview | Should -Not -Match 'Quick SharePoint check'
        $preview | Should -Match 'up to 50 discovered sites'
        $preview | Should -Match '500 items, 1000 requests or 120 seconds'
    }

    It 'leaves the check out of gated runs and when it is turned off' {
        foreach ($extra in @{ FailOn = 'High' }, @{ SharePointReview = $false }) {
            Invoke-M365Assessment @quick @extra 6>&1 | Out-String | Should -Not -Match 'SharePoint review:|Quick SharePoint check'
        }
    }
}

Describe 'Invoke-M365Assessment - comprehensive run' {
    BeforeAll {
        . $script:scriptPath
        $script:comprehensive = @{
            TenantId       = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
            SkipConnection = $true
            OutputFolder   = $TestDrive
            DryRun         = $true
            NonInteractive = $true
            Comprehensive  = $true
        }
        $script:adInstalled = $true
        Mock Get-Module { if ($script:adInstalled) { [PSCustomObject]@{ Name = 'ActiveDirectory' } } } -ParameterFilter { $Name -eq 'ActiveDirectory' -and $ListAvailable }
    }

    It 'previews every section, the all-site review and every output without connecting' {
        $preview = Invoke-M365Assessment @comprehensive 6>&1 | Out-String
        $preview | Should -Match 'Mode:\s+Comprehensive'
        foreach ($name in 'Tenant', 'Inventory', 'Compromise', 'ActiveDirectory', 'SOC2', 'ValueOpportunity') {
            $preview | Should -Match "$name . \d+ collector"
        }
        $preview | Should -Match 'all eligible discovered sites'
        $preview | Should -Match 'File metadata: True'
        $preview | Should -Match 'Skip inherited items: True'
        $preview | Should -Match 'baseline and drift, trend, evidence package, OSCAL \(nist-800-53, fedramp, nist-800-171, cmmc\)'
        $preview | Should -Match 'Left out:\s+SharePoint site settings'
        $preview | Should -Match 'No connections made'
    }

    It 'leaves the Active Directory section out when its module is not installed (#1472)' {
        $script:adInstalled = $false
        try { $preview = Invoke-M365Assessment @comprehensive 6>&1 | Out-String }
        finally { $script:adInstalled = $true }
        $preview | Should -Not -Match 'ActiveDirectory . \d+ collector'
        $preview | Should -Match 'Left out:\s+Active Directory section \(needs the ActiveDirectory PowerShell module'
    }

    It 'lets the caller narrow the run' {
        $preview = Invoke-M365Assessment @comprehensive -SharePointInspectSites 50 -SharePointIncludeFiles:$false -SharePointSkipInherited:$false -EvidencePackage:$false 6>&1 | Out-String
        $preview | Should -Match 'up to 50 discovered sites'
        $preview | Should -Match 'File metadata: False'
        $preview | Should -Match 'Skip inherited items: False'
        $preview | Should -Not -Match 'evidence package'
        $preview = Invoke-M365Assessment @comprehensive -Section Identity 6>&1 | Out-String
        $preview | Should -Not -Match 'SharePoint review: '
        $preview | Should -Not -Match 'Compromise . \d+ collector'
    }

    It 'rejects a quick scan' {
        { Invoke-M365Assessment @comprehensive -QuickScan } | Should -Throw '*-Comprehensive or -QuickScan*'
    }

    It 'continues without the SharePoint review only in a comprehensive or quick run' {
        $skip = $script:ast.Find({
            param($node)
            $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $node.Left.Extent.Text -eq '$skipSharePointReview'
        }, $true)
        function Write-AssessmentLog { }
        Mock Write-Warning { }
        $summaryResults = [System.Collections.Generic.List[PSCustomObject]]::new()
        . ([scriptblock]::Create($skip.Extent.Text))

        $Comprehensive = $quickSharePoint = $false
        { & $skipSharePointReview 'wrong tenant' } | Should -Throw 'wrong tenant'

        $Comprehensive = $true
        & $skipSharePointReview 'wrong tenant'
        $summaryResults[0].Status | Should -Be 'Skipped'
        $summaryResults[0].Error | Should -Be 'wrong tenant'

        $guarded = @($script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.CatchClauseAst] -and
            $node.Extent.Text -match 'skipSharePointReview'
        }, $true))
        $guarded.Count | Should -Be 3
        foreach ($clause in $guarded) {
            $clause.Extent.Text | Should -Match '\$reviewEnabled = \$collectReviewEvidence = \$SharePointReview = \$false'
        }
    }
}

Describe 'Invoke-M365Assessment - assessor decisions file timing' {
    BeforeAll {
        $script:decisionCalls = @($script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.CommandAst] -and
            $node.GetCommandName() -eq 'Import-AssessmentDecisions'
        }, $true))
        $script:folderCreate = @($script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.CommandAst] -and
            $node.GetCommandName() -eq 'New-Item' -and $node.Extent.Text -match 'assessmentFolder'
        }, $true))[0]
    }

    It 'checks the decisions file before creating the output folder or connecting' {
        $early = @($script:decisionCalls | Where-Object { $_.Extent.Text -match '-SkipTenantCheck' })
        $early.Count | Should -Be 1
        $script:folderCreate | Should -Not -BeNullOrEmpty
        $early[0].Extent.StartOffset | Should -BeLessThan $script:folderCreate.Extent.StartOffset
    }

    It 'never lets the post-collection tenant check stop report generation' {
        # The orchestrator leaves this check to Save-RunDecision, which has its own tests.
        @($script:decisionCalls | Where-Object { $_.Extent.Text -match '-TenantId' }).Count | Should -Be 0
        $helpers = [System.Management.Automation.Language.Parser]::ParseFile(
            "$PSScriptRoot/../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1", [ref]$null, [ref]$null)
        $late = @($helpers.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.CommandAst] -and
            $node.GetCommandName() -eq 'Import-AssessmentDecisions' -and $node.Extent.Text -match '-TenantId'
        }, $true))
        $late.Count | Should -Be 1
        $parent = $late[0].Parent
        while ($parent -and $parent -isnot [System.Management.Automation.Language.TryStatementAst]) { $parent = $parent.Parent }
        $parent | Should -Not -BeNullOrEmpty -Because 'a tenant mismatch after a full run must skip decisions, not the HTML and XLSX'
    }
}
