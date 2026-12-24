<#
.SYNOPSIS
    Worker process for parallel collection. Started by Start-ParallelCollection.
.DESCRIPTION
    Reads its instructions from standard input, signs in to Graph and to the
    service its collectors need, then claims and runs collectors until none are
    left. Each result is written to the queue folder. Collectors run exactly as
    the orchestrator runs them. See Orchestrator/ParallelCollection.ps1.
.EXAMPLE
    PS> $payload | pwsh -NoProfile -File .\Common\Invoke-CollectorWorker.ps1

    Runs one worker. The payload is built by Start-ParallelCollection.
#>
[CmdletBinding()]
param()

# Collectors inherit this from the orchestrator.
$ErrorActionPreference = 'Stop'
$global:ProgressPreference = 'SilentlyContinue'

$text = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([Console]::In.ReadToEnd()))
$work = [System.Management.Automation.PSSerializer]::Deserialize($text)
$projectRoot = $work.ProjectRoot
$queuePath = $work.QueuePath

try {
    foreach ($file in Get-ChildItem -Path (Join-Path -Path $projectRoot -ChildPath 'Orchestrator') -Filter '*.ps1') { . $file.FullName }
    . (Join-Path -Path $projectRoot -ChildPath 'Common/SecurityConfigHelper.ps1')
    . (Join-Path -Path $projectRoot -ChildPath 'Common/Resolve-DnsRecord.ps1')
    . (Join-Path -Path $projectRoot -ChildPath 'Common/Import-ControlRegistry.ps1')

    # Collectors read remediation text from the registry.
    $global:M365AssessRegistry = Import-ControlRegistry -ControlsPath (Join-Path -Path $projectRoot -ChildPath 'controls')

    # Add-Setting reports each check here. The orchestrator replays them, so the
    # console shows every check in the usual order.
    $global:CollectorCheckProgress = [System.Collections.Generic.List[object]]::new()
    function global:Update-CheckProgress {
        param([string]$CheckId, [string]$Setting, [string]$Status)
        $global:CollectorCheckProgress.Add([PSCustomObject]@{ CheckId = $CheckId; Setting = $Setting; Status = $Status })
    }

    $connection = @{}
    foreach ($name in $work.Connection.Keys) {
        $value = $work.Connection[$name]
        $connection[$name] = if ($value -is [System.Collections.IDictionary]) { [System.Net.NetworkCredential]::new('', $value.Secret).SecurePassword } else { $value }
    }
    $connectService = Join-Path -Path $projectRoot -ChildPath 'Common/Connect-Service.ps1'
    $null = & $connectService -Service Graph @connection 3>&1
    if ($work.Service -notin 'Graph', 'SharePointReview') { $null = & $connectService -Service $work.Service @connection 3>&1 }
}
catch {
    [System.IO.File]::WriteAllText((Join-Path -Path $queuePath -ChildPath "worker-$($work.Worker).error"), "could not start: $($_.Exception.Message)")
    exit 1
}

function Test-AssessmentRunning { [bool](Get-Process -Id $work.ParentId -ErrorAction SilentlyContinue) }

foreach ($job in $work.Jobs) {
    if ($work.Service -eq 'SharePointReview') {
        Invoke-ParallelSharePointReview -QueuePath $queuePath -ProjectRoot $projectRoot -Owner $work.Worker -Job $job -IsRunning { Test-AssessmentRunning }
        continue
    }
    # The run was stopped: do not keep reading the tenant.
    if (-not (Test-AssessmentRunning)) { break }
    if (-not (Request-ParallelCollector -QueuePath $queuePath -Name $job.Name -Owner $work.Worker)) { continue }

    $global:CollectorCheckProgress.Clear()
    foreach ($module in $job.Modules) { Import-Module -Name $module -ErrorAction SilentlyContinue }
    $collectorParams = @{}
    foreach ($name in $job.Parameters.Keys) { $collectorParams[$name] = $job.Parameters[$name] }
    $scriptPath = Join-Path -Path $projectRoot -ChildPath $job.Script

    $result = @{ Rows = @(); Warnings = @(); Failure = $null }
    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $raw = & $scriptPath @collectorParams 3>&1 2>$null
        $timer.Stop()
        $result = ConvertTo-CollectorOutput -Output @($raw) -SourceRoot $projectRoot
    }
    catch {
        $timer.Stop()
        $result.Failure = @{ Message = [string]$_.Exception.Message; Detail = $_.Exception.ToString() }
    }
    $result.Seconds = $timer.Elapsed.TotalSeconds
    $result.Checks = $global:CollectorCheckProgress.ToArray()

    # Move into place so a result is never read half written.
    $resultPath = Join-Path -Path $queuePath -ChildPath "$($job.Name).result"
    [System.IO.File]::WriteAllText("$resultPath.draft", [System.Management.Automation.PSSerializer]::Serialize($result, 6))
    [System.IO.File]::Move("$resultPath.draft", $resultPath)
}

if ($work.Service -notin 'Graph', 'SharePointReview') { Disconnect-ExchangeOnline -Confirm:$false -ErrorAction SilentlyContinue 3>$null | Out-Null }
# Normally the run deletes the queue folder. If it was killed, nobody else will.
if (-not (Test-AssessmentRunning)) { Remove-Item -LiteralPath $queuePath -Recurse -Force -ErrorAction SilentlyContinue }
exit 0
