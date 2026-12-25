BeforeDiscovery {
    # The second value breaks out of a quoted string if it is ever put into a script.
    $script:secretCases = @(
        @{ Case = 'a plain secret'; Secret = 'Fake~Secret.Value-123' }
        @{ Case = 'a secret with a single quote'; Secret = "Fake'Secret; Write-Output 'injected" }
    )
}

BeforeAll {
    $script:sourceRoot = "$PSScriptRoot/../../src/M365-Assess"
    . "$script:sourceRoot/Orchestrator/AssessmentHelpers.ps1"

    # Run the orchestrator's own child-process block, so the test covers what a
    # real run writes, starts and logs.
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile("$script:sourceRoot/Invoke-M365Assessment.ps1", [ref]$null, [ref]$parseErrors)
    if ($parseErrors) { throw ($parseErrors -join "`n") }
    $blocks = @($ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.IfStatementAst] -and
        $node.Clauses[0].Item1.Extent.Text -match '\$collector\.IsChildProcess'
    }, $true))
    if ($blocks.Count -ne 1) { throw "Expected one child-process block in the orchestrator, found $($blocks.Count)." }
    $script:childBlock = [scriptblock]::Create($blocks[0].Extent.Text)

    function script:Invoke-ChildBlock {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '', Justification = 'Read by the orchestrator block')]
        param(
            [Parameter(Mandatory)][string]$Folder,
            [string]$ClientId = '11111111-2222-3333-4444-555555555555',
            [SecureString]$ClientSecret,
            [string]$CertificateThumbprint,
            [string]$M365Environment = 'commercial',
            [switch]$FailSignIn
        )

        $null = New-Item -Path $Folder -ItemType Directory -Force
        $connectServicePath = Join-Path -Path $Folder -ChildPath 'Connect-Service.ps1'
        $scriptPath = Join-Path -Path $Folder -ChildPath 'Collector.ps1'
        $csvPath = Join-Path -Path $Folder -ChildPath 'out.csv'

        # Stands in for Common/Connect-Service.ps1 and records what the child can see.
        Set-Content -LiteralPath $connectServicePath -Value @'
param([string]$Service, [string]$TenantId, [string]$ClientId, [SecureString]$ClientSecret, [string]$CertificateThumbprint, [string]$M365Environment, [switch]$UseDeviceCode)
$caller = (Get-PSCallStack)[1].ScriptName
@{
    Service     = $Service
    ClientId    = $ClientId
    Thumbprint  = $CertificateThumbprint
    Cloud       = $M365Environment
    Secret      = if ($ClientSecret) { [System.Net.NetworkCredential]::new('', $ClientSecret).Password } else { '' }
    ScriptPath  = $caller
    ScriptText  = [System.IO.File]::ReadAllText($caller)
    CommandLine = [Environment]::CommandLine
    Environment = @(Get-ChildItem -Path Env: | ForEach-Object { "$($_.Name)=$($_.Value)" })
} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $PSScriptRoot 'record.json')
Write-Output "Signing in with $($PSBoundParameters | Out-String)"
if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'fail')) { throw 'AADSTS7000215: Invalid client secret provided.' }
'@
        Set-Content -LiteralPath $scriptPath -Value @'
param([string]$OutputPath, [string]$M365Environment)
[PSCustomObject]@{ Setting = 'S'; Status = 'Pass'; Cloud = $M365Environment } | Export-Csv -LiteralPath $OutputPath
'@
        if ($FailSignIn) { Set-Content -LiteralPath (Join-Path -Path $Folder -ChildPath 'fail') -Value '' }

        $messages = [System.Collections.Generic.List[string]]::new()
        function Write-AssessmentLog { param($Level, $Message, $Section, $Collector) $messages.Add([string]$Message) }
        function Show-CollectorResult { param($Label, $Status, $Items, $DurationSeconds, $ErrorMessage) $messages.Add([string]$ErrorMessage) }

        # Names the block expects from the orchestrator.
        $TenantId = 'contoso.onmicrosoft.com'
        $UseDeviceCode = $false
        $sectionName = 'PowerBI'
        $collectorStart = Get-Date
        $errorMessage = ''
        $summaryResults = [System.Collections.Generic.List[object]]::new()
        $issues = [System.Collections.Generic.List[object]]::new()
        $failure = ''
        $console = foreach ($collector in @{ Name = '22-PowerBI'; Label = 'Power BI'; IsChildProcess = $true }) {
            try { . $script:childBlock *>&1 }
            catch { $failure = $_.Exception.Message }
        }

        $recordPath = Join-Path -Path $Folder -ChildPath 'record.json'
        [PSCustomObject]@{
            Record  = if (Test-Path -LiteralPath $recordPath) { Get-Content -LiteralPath $recordPath -Raw | ConvertFrom-Json }
            Rows    = if (Test-Path -LiteralPath $csvPath) { @(Import-Csv -LiteralPath $csvPath) }
            Summary = $summaryResults
            Failure = $failure
            Visible = (@($messages) + @($console) + $failure + @($summaryResults | Out-String)) -join "`n"
        }
    }
}

Describe 'Power BI child process started by the orchestrator' {
    Context 'with <Case>' -ForEach $script:secretCases {
        BeforeAll {
            $script:run = Invoke-ChildBlock -Folder (Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid())) -ClientSecret (ConvertTo-SecureString -String $Secret -AsPlainText -Force)
        }

        It 'signs in with the secret and collects' {
            $script:run.Failure | Should -BeNullOrEmpty
            $script:run.Record.Secret | Should -BeExactly $Secret
            $script:run.Record.ClientId | Should -Be '11111111-2222-3333-4444-555555555555'
            $script:run.Summary.Status | Should -Be 'Complete'
        }

        It 'keeps the secret out of the temporary script' {
            $script:run.Record.ScriptText | Should -Not -BeNullOrEmpty
            $script:run.Record.ScriptText.Contains($Secret) | Should -BeFalse
        }

        It 'keeps the secret off the command line' {
            $script:run.Record.CommandLine | Should -Match 'm365assess_pbi_'
            $script:run.Record.CommandLine.Contains($Secret) | Should -BeFalse
        }

        It 'keeps the secret out of the log, the console and the summary' {
            $script:run.Visible | Should -Match 'child process'
            $script:run.Visible.Contains($Secret) | Should -BeFalse
            $script:run.Visible | Should -Not -Match 'Fake'
        }

        It 'clears the secret from the child environment before signing in, and never sets it in this process' {
            @($script:run.Record.Environment | Where-Object { $_.Contains($Secret) }) | Should -BeNullOrEmpty
            @(Get-ChildItem -Path Env: | Where-Object { $_.Value.Contains($Secret) }) | Should -BeNullOrEmpty
        }

        It 'deletes the temporary script' {
            $script:run.Record.ScriptPath | Should -Match 'm365assess_pbi_'
            Test-Path -LiteralPath $script:run.Record.ScriptPath | Should -BeFalse
        }
    }

    It 'reports a rejected sign-in without the secret' {
        $secret = 'Fake~Secret.Value-123'
        $run = Invoke-ChildBlock -Folder (Join-Path -Path $TestDrive -ChildPath 'rejected') -FailSignIn -ClientSecret (ConvertTo-SecureString -String $secret -AsPlainText -Force)
        $run.Failure | Should -Match 'AADSTS7000215'
        $run.Visible | Should -Match 'AADSTS7000215'
        $run.Visible.Contains($secret) | Should -BeFalse
    }

    It 'still signs in with a certificate and passes the cloud to sign-in and collector' {
        $run = Invoke-ChildBlock -Folder (Join-Path -Path $TestDrive -ChildPath 'certificate') -CertificateThumbprint 'ABCDEF0123456789' -M365Environment 'gcchigh'
        $run.Failure | Should -BeNullOrEmpty
        $run.Record.Thumbprint | Should -Be 'ABCDEF0123456789'
        $run.Record.Cloud | Should -Be 'gcchigh'
        $run.Rows[0].Cloud | Should -Be 'gcchigh'
    }

    It 'works when the output folder has a quote in its name' {
        $run = Invoke-ChildBlock -Folder (Join-Path -Path $TestDrive -ChildPath "O'Brien") -CertificateThumbprint 'ABCDEF0123456789'
        $run.Failure | Should -BeNullOrEmpty
        $run.Rows[0].Cloud | Should -Be 'commercial'
    }
}

Describe 'New-PowerBIChildLaunch' {
    BeforeAll {
        $script:baseParams = @{
            ConnectServicePath = 'C:\Module\Common\Connect-Service.ps1'
            CollectorPath      = 'C:\Module\PowerBI\Get-PowerBISecurityConfig.ps1'
            OutputCsvPath      = 'C:\Out\22-PowerBI-Security-Config.csv'
            IsWindowsPlatform  = $true
        }
    }

    It 'needs no environment without a client secret' {
        (New-PowerBIChildLaunch @script:baseParams -ClientId 'app' -CertificateThumbprint 'ABC').Environment.Count | Should -Be 0
        (New-PowerBIChildLaunch @script:baseParams).Environment.Count | Should -Be 0
    }

    It 'uses a certificate, not the secret, when both are given' {
        $launch = New-PowerBIChildLaunch @script:baseParams -ClientId 'app' -CertificateThumbprint 'ABC' -ClientSecret (ConvertTo-SecureString -String 'Fake' -AsPlainText -Force)
        $launch.Environment.Count | Should -Be 0
        $launch.ScriptText | Should -Match "CertificateThumbprint'\] = 'ABC'"
        $launch.ScriptText | Should -Not -Match 'ClientSecret'
    }

    It 'uses device code only when asked, or off Windows without a service principal' {
        $offWindows = $script:baseParams.Clone()
        $offWindows.IsWindowsPlatform = $false
        (New-PowerBIChildLaunch @offWindows).ScriptText | Should -Match 'UseDeviceCode'
        (New-PowerBIChildLaunch @offWindows -ClientId 'app' -CertificateThumbprint 'ABC').ScriptText | Should -Not -Match 'UseDeviceCode'
        (New-PowerBIChildLaunch @script:baseParams).ScriptText | Should -Not -Match 'UseDeviceCode'
        (New-PowerBIChildLaunch @script:baseParams -UseDeviceCode).ScriptText | Should -Match 'UseDeviceCode'
    }
}
