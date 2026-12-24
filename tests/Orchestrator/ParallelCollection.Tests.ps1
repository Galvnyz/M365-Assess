BeforeAll {
    $script:src = [System.IO.Path]::GetFullPath("$PSScriptRoot/../../src/M365-Assess")
    . "$script:src/Orchestrator/AssessmentMaps.ps1"
    . "$script:src/Orchestrator/Get-NotEvaluatedResult.ps1"
    . "$script:src/Orchestrator/ParallelCollection.ps1"
    function Write-AssessmentLog { param($Level, $Message, $Section, $Collector, $Detail) }
    $script:maps = Get-AssessmentMaps
    $script:allSections = @($script:maps.CollectorMap.Keys)

    function Get-TestPlan {
        param([string[]]$Section = $script:allSections, [hashtable]$More = @{})
        Get-ParallelCollectorPlan -Section $Section -CollectorMap $script:maps.CollectorMap -SectionServiceMap $script:maps.SectionServiceMap @More
    }
}

Describe 'Get-ParallelCollectorPlan' {
    It 'sends every collector to the one service it needs' {
        $plan = @(Get-TestPlan)
        ($plan | Where-Object Name -eq '01-Tenant-Info').Service | Should -Be 'Graph'
        ($plan | Where-Object Name -eq '09-Mailbox-Summary').Service | Should -Be 'ExchangeOnline'
        ($plan | Where-Object Name -eq '29-Group-Inventory').Service | Should -Be 'ExchangeOnline'
        # Needs only Graph, but reads more with an Exchange session.
        ($plan | Where-Object Name -eq '35-SOC2-Audit-Evidence').Service | Should -Be 'ExchangeOnline'
        ($plan | Where-Object Name -eq '34-SOC2-Confidentiality-Controls').Service | Should -Be 'Purview'
        @($plan.Name | Group-Object | Where-Object Count -gt 1) | Should -BeNullOrEmpty
    }

    It 'keeps <_> in the main session' -ForEach @(
        '21b-Teams-Security-Config', '22-PowerBI-Security-Config', '22b-PowerPlatform-Security-Config', '26-AD-Security'
        '33-SOC2-Security-Controls', '41-Feature-Adoption'
    ) {
        @(Get-TestPlan).Name | Should -Not -Contain $_
    }

    It 'orders the long collectors first and names only collectors that exist' {
        @(Get-TestPlan)[0].Name | Should -Be '35-SOC2-Audit-Evidence'
        $known = @($script:maps.CollectorMap.Values | ForEach-Object { $_ } | ForEach-Object { $_.Name })
        $script:LongCollectors | Where-Object { $_ -notin $known } | Should -BeNullOrEmpty
    }

    It 'leaves out skipped, unreachable and unlicensed work' {
        @(Get-TestPlan -More @{ SkipPurview = $true }).Service | Should -Not -Contain 'Purview'
        @(Get-TestPlan -More @{ FailedServices = @('ExchangeOnline') }).Service | Should -Not -Contain 'ExchangeOnline'
        $licenses = @{ ActiveServicePlans = [System.Collections.Generic.HashSet[string]]::new([string[]]@('EXCHANGE_S_STANDARD')) }
        @(Get-TestPlan -More @{ TenantLicenses = $licenses }).Section | Should -Not -Contain 'Intune'
    }
}

Describe 'Get-ParallelWorkerCount' {
    It 'caps the sessions on a full run' {
        $count = Get-ParallelWorkerCount -Plan @(Get-TestPlan)
        @($count.Values) | Should -Be @(3, 2, 1)
    }

    It 'starts none for a run with too little to share' {
        $count = Get-ParallelWorkerCount -Plan @(Get-TestPlan -Section 'Tenant', 'Licensing')
        ($count.Values | Measure-Object -Sum).Sum | Should -Be 0
    }
}

Describe 'ConvertTo-CollectorOutput' {
    It 'writes the same CSV after crossing a process boundary' {
        $rows = @(
            [PSCustomObject]@{ Text = "a,`"b`"`nc"; Empty = ''; None = $null; Flag = $true; Number = 1.5; Date = [datetime]'2026-01-02T03:04:05'
                List = @(1, 2); Nested = [PSCustomObject]@{ x = 1; y = 'z' }; Kind = [System.DayOfWeek]::Friday; Table = @{ a = 1 } }
            [PSCustomObject]@{ Text = 'second'; Empty = ' '; None = 'now set'; Flag = $false; Number = 2; Date = $null
                List = @(); Nested = $null; Kind = $null; Table = $null }
        )
        $record = ConvertTo-CollectorOutput -Output $rows -SourceRoot $script:src
        $text = [System.Management.Automation.PSSerializer]::Serialize($record, 6)
        $back = [System.Management.Automation.PSSerializer]::Deserialize($text)
        (@($back.Rows) | ConvertTo-Csv) -join "`n" | Should -BeExactly (($rows | ConvertTo-Csv) -join "`n")
    }
}

Describe 'Request-ParallelCollector' {
    It 'lets exactly one caller win' {
        $file = "$script:src/Orchestrator/ParallelCollection.ps1"
        $queue = "$TestDrive"
        $won = 1..8 | ForEach-Object -ThrottleLimit 8 -Parallel {
            . $using:file
            foreach ($n in 1..40) { if (Request-ParallelCollector -QueuePath $using:queue -Name "job$n" -Owner "$_") { "job$n" } }
        }
        @($won).Count | Should -Be 40
        @($won | Sort-Object -Unique).Count | Should -Be 40
    }
}

Describe 'Parallel collection with real worker processes' {
    BeforeAll {
        # The real worker and queue, with stand-in collectors and sign-in.
        $script:root = Join-Path $TestDrive 'root'
        $null = New-Item -ItemType Directory -Path "$script:root/Fake"
        Copy-Item -Path "$script:src/Orchestrator", "$script:src/Common", "$script:src/Setup", "$script:src/controls" -Destination $script:root -Recurse
        Set-Content -Path "$script:root/Common/Connect-Service.ps1" -Value @'
param($Service, $TenantId, $ClientId, $M365Environment, $CertificateThumbprint, [securestring]$ClientSecret)
if ($TenantId -eq 'broken') { throw 'sign-in refused' }
$global:FakeSecret = [System.Net.NetworkCredential]::new('', $ClientSecret).Password
function global:Disconnect-ExchangeOnline { [CmdletBinding(SupportsShouldProcess)]param() }
'@
        Set-Content -Path "$script:root/Fake/Get-Good.ps1" -Value @'
param([string]$Tag)
. "$PSScriptRoot/../Common/SecurityConfigHelper.ps1"
$ctx = Initialize-SecurityConfig
Add-Setting -Category 'C' -Setting 'S' -CurrentValue "$Tag|$global:FakeSecret|$PID" -RecommendedValue 'R' -Status 'Pass' -CheckId 'CA-MFA-ALL-001'
Write-Warning 'Could not read one thing'
Start-Sleep -Milliseconds 300
Export-SecurityConfigReport -Settings $ctx.Settings -ServiceLabel 'x'
'@
        Set-Content -Path "$script:root/Fake/Get-Bad.ps1" -Value "Write-Warning 'lost with the error'; throw '403 Forbidden'"
        Set-Content -Path "$script:root/Fake/Get-Crash.ps1" -Value '[Environment]::Exit(7)'

        function Start-Test {
            param([object[]]$Job, [int]$Workers = 1, [string]$Tenant = 'ok')
            $plan = foreach ($j in $Job) {
                [PSCustomObject]@{ Name = $j.Name; Section = 'Fake'; Service = 'Graph'; Collector = @{ Script = "Fake/$($j.Script)" }; Parameters = $j.Parameters }
            }
            $connection = @{ TenantId = $Tenant; ClientId = 'app'; M365Environment = 'commercial'; ClientSecret = (ConvertTo-SecureString 'p@ss' -AsPlainText -Force) }
            Start-ParallelCollection -Plan @($plan) -WorkerCount ([ordered]@{ Graph = $Workers }) -ProjectRoot $script:root -Connection $connection
        }
        function Wait-Claim {
            param($State, $Name)
            $until = (Get-Date).AddSeconds(60)
            while (-not (Test-Path "$($State.QueuePath)/$Name.claim") -and (Get-Date) -lt $until) {
                if (-not @($State.Workers | Where-Object { -not $_.Process.HasExited })) { throw "No worker is left to claim $Name. $(Get-Content "$($State.QueuePath)/worker-*.error")" }
                Start-Sleep -Milliseconds 50 }
        }
    }

    It 'returns rows, warnings, checks and errors from another process, then cleans up' {
        $state = Start-Test -Workers 2 -Job @(
            @{ Name = 'good'; Script = 'Get-Good.ps1'; Parameters = @{ Tag = 'hello' } }
            @{ Name = 'bad'; Script = 'Get-Bad.ps1'; Parameters = @{} }
        )
        try {
            'good', 'bad' | ForEach-Object { Wait-Claim $state $_ }
            $good = Receive-ParallelCollectorOutput -State $state -Name 'good' -Label 'Good' -Parameter @{ Tag = 'hello' }
            $tag, $secret, $processId = $good.Rows[0].CurrentValue -split '\|'
            $tag | Should -Be 'hello'
            $secret | Should -Be 'p@ss'
            $processId | Should -Not -Be $PID
            $good.Rows[0].CheckId | Should -Be 'CA-MFA-ALL-001.1'
            $good.Checks[0].CheckId | Should -Be 'CA-MFA-ALL-001.1'
            $good.Warnings[0].Message | Should -Be 'Could not read one thing'
            $good.Warnings[0].IsOwn | Should -BeTrue
            $good.Seconds | Should -BeGreaterThan 0.2

            $bad = Receive-ParallelCollectorOutput -State $state -Name 'bad' -Label 'Bad' -Parameter @{}
            $bad.Failure.Message | Should -Be '403 Forbidden'
        }
        finally { $messages = Stop-ParallelCollection -State $state -GraceSeconds 20 }
        $messages | Should -BeNullOrEmpty
        Test-Path $state.QueuePath | Should -BeFalse
    }

    It 'gives a worker the client secret through standard input only' {
        Set-Content -Path "$script:root/Fake/Get-Seen.ps1" -Value '[PSCustomObject]@{ CommandLine = [Environment]::CommandLine; Variables = (Get-ChildItem Env: | Out-String -Width 4096) }'
        $state = Start-Test -Job @(@{ Name = 'seen'; Script = 'Get-Seen.ps1'; Parameters = @{} })
        try {
            Wait-Claim $state 'seen'
            $seen = (Receive-ParallelCollectorOutput -State $state -Name 'seen' -Label 'Seen' -Parameter @{}).Rows[0]
            $seen.CommandLine | Should -Match 'Invoke-CollectorWorker'
            $seen.CommandLine | Should -Not -Match 'p@ss'
            $seen.Variables | Should -Not -Match 'p@ss'
            $files = @(Get-ChildItem -LiteralPath $state.QueuePath -File)
            $files.Count | Should -BeGreaterThan 0
            $files | Get-Content -Raw | Should -Not -Match 'p@ss'
        }
        finally { $null = Stop-ParallelCollection -State $state -GraceSeconds 20 }
    }

    It 'does not hand the client secret to a cmdlet, because module logging records arguments' {
        Get-Content -LiteralPath "$script:src/Common/Invoke-CollectorWorker.ps1" -Raw | Should -Not -Match 'ConvertTo-SecureString'
    }

    It 'gives work back to the caller when the worker dies or never signs in' {
        Mock Write-AssessmentLog { }
        $state = Start-Test -Job @(@{ Name = 'crash'; Script = 'Get-Crash.ps1'; Parameters = @{} })
        try {
            Wait-Claim $state 'crash'
            Receive-ParallelCollectorOutput -State $state -Name 'crash' -Label 'Crash' -Parameter @{} | Should -BeNullOrEmpty
            Should -Invoke Write-AssessmentLog -ParameterFilter { $Message -match 'stopped before finishing' }
        }
        finally { $messages = Stop-ParallelCollection -State $state -GraceSeconds 20 }
        $messages | Should -Match 'exit code 7'

        $state = Start-Test -Tenant 'broken' -Job @(@{ Name = 'good'; Script = 'Get-Good.ps1'; Parameters = @{} })
        $null = $state.Workers[0].Process.WaitForExit(60000)
        Receive-ParallelCollectorOutput -State $state -Name 'good' -Label 'Good' -Parameter @{} | Should -BeNullOrEmpty
        Stop-ParallelCollection -State $state -GraceSeconds 20 | Should -Match 'sign-in refused'
    }

    It 'resolves relative paths from the folder the run was started in' {
        Set-Content -Path "$script:root/Fake/Get-Relative.ps1" -Value @'
param([string]$OutputFolder)
[PSCustomObject]@{ Cmdlet = Get-Content -Path "$OutputFolder/marker.txt"; DotNet = [System.IO.File]::ReadAllText("$OutputFolder/marker.txt").Trim() }
'@
        $null = New-Item -ItemType Directory -Path "$TestDrive/started/out" -Force
        Set-Content -Path "$TestDrive/started/out/marker.txt" -Value 'found'
        Push-Location -Path "$TestDrive/started"
        try { $state = Start-Test -Job @(@{ Name = 'relative'; Script = 'Get-Relative.ps1'; Parameters = @{ OutputFolder = './out' } }) }
        finally { Pop-Location }
        try {
            Wait-Claim $state 'relative'
            $output = Receive-ParallelCollectorOutput -State $state -Name 'relative' -Label 'Relative' -Parameter @{ OutputFolder = './out' }
            $output.Failure | Should -BeNullOrEmpty
            $output.Rows[0].Cmdlet | Should -Be 'found'
            $output.Rows[0].DotNet | Should -Be 'found'
        }
        finally { $null = Stop-ParallelCollection -State $state -GraceSeconds 20 }
    }

    It 'runs a collector in the main session when its options changed' {
        $state = Start-Test -Job @(@{ Name = 'good'; Script = 'Get-Good.ps1'; Parameters = @{ Tag = 'planned' } })
        try {
            Wait-Claim $state 'good'
            Receive-ParallelCollectorOutput -State $state -Name 'good' -Label 'Good' -Parameter @{ Tag = 'now' } | Should -BeNullOrEmpty
        }
        finally { $null = Stop-ParallelCollection -State $state }
    }

    It 'keeps credentials off the command line and out of the queue folder' {
        $state = Start-Test -Job @(@{ Name = 'good'; Script = 'Get-Good.ps1'; Parameters = @{} })
        try {
            $state.Workers[0].Process.StartInfo.ArgumentList -join ' ' | Should -Not -Match 'p@ss'
            Get-ChildItem $state.QueuePath -File | Where-Object { $_.Name -notmatch '^(good)\.' } | Should -BeNullOrEmpty
        }
        finally { $null = Stop-ParallelCollection -State $state }
    }
}
