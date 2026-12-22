<#
.SYNOPSIS
    Runs collectors in worker processes for app registration runs.
.DESCRIPTION
    An app registration signs in without a prompt, so the run can hold several
    sessions at once. Worker processes sign in with the same credentials, claim
    collectors from a shared queue and save what each collector returned. The
    orchestrator still walks the sections in order and does all scoring, logging
    and CSV output itself. When it reaches a collector it either uses the saved
    output, waits for the worker that has it, or claims it and runs it as in a
    sequential run. A worker that fails therefore costs time, never results.

    Workers are processes, not threads: Exchange Online and Purview share one
    module and replace each other's session, and the Microsoft modules ship
    conflicting identity assemblies.

      Get-ParallelCollectorPlan        Which collectors a worker may run.
      Get-ParallelWorkerCount          How many workers each service gets.
      Start-ParallelCollection         Creates the queue and starts the workers.
      Request-ParallelCollector        Claims one collector (one winner).
      Receive-ParallelCollectorOutput  Saved output, or nothing: run it here.
      New-ParallelReviewJob            The SharePoint review as a queue entry.
      Invoke-ParallelSharePointReview  Worker side: runs that review.
      Receive-ParallelSharePointReview Takes over the finished review.
      Stop-ParallelCollection          Stops workers and deletes the queue.
      ConvertTo-CollectorOutput        Worker side: a record that survives the
                                       trip between processes unchanged.
#>

# Collectors that took longest in live runs, longest first. Workers claim these
# before the rest so no long one is left to start at the end. Order affects
# only the run time.
# SOC 2 audit evidence is first because Microsoft's sign-in log can take minutes
# to answer.
$script:LongCollectors = @(
    '35-SOC2-Audit-Evidence', '30-Teams-Inventory', '50-Compromise-Mailbox-Config', '11d-Outside-Activity', '28-Mailbox-Inventory',
    '31-SharePoint-Inventory', '11c-Mailbox-Permissions', '29-Group-Inventory', '07b-Entra-Security-Config', '32-OneDrive-Inventory',
    '34-SOC2-Confidentiality-Controls', '19b-Compliance-Security-Config', '09-Mailbox-Summary', '19-DLP-Policies',
    '51-Compromise-Directory-Config', '04-Admin-Roles', '24-StrykerIncidentReadiness', '53-Compromise-AuditLog-Config'
)

function Get-ParallelCollectorPlan {
    <#
    .SYNOPSIS
        Lists the collectors a worker process may run, in the order to claim them.
    .DESCRIPTION
        A collector qualifies when Graph, Exchange Online or Purview is all it
        needs. These stay in the main session: collectors marked MainSessionOnly
        (they read whichever session happens to be open), the ones that need
        Teams or no service, the ones that get their own token, and the ones that
        read other collectors' results.
    .PARAMETER Section
        Sections in run order.
    .PARAMETER CollectorMap
        Section to collectors, from Get-AssessmentMaps.
    .PARAMETER SectionServiceMap
        Section to services, from Get-AssessmentMaps.
    .PARAMETER TenantLicenses
        Resolve-TenantLicenses result. Collectors for an unlicensed workload are
        left to the orchestrator, which reports them without running them.
    .PARAMETER FailedServices
        Services the main session could not reach.
    .PARAMETER SkipPurview
        Leave out Purview collectors.
    .EXAMPLE
        Get-ParallelCollectorPlan -Section $Section -CollectorMap $collectorMap -SectionServiceMap $sectionServiceMap
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$Section,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$CollectorMap,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$SectionServiceMap,

        [Parameter()]
        [AllowNull()]
        [object]$TenantLicenses,

        [Parameter()]
        [AllowEmptyCollection()]
        [string[]]$FailedServices = @(),

        [Parameter()]
        [switch]$SkipPurview
    )

    $jobs = foreach ($sectionName in $Section) {
        foreach ($collector in @($CollectorMap[$sectionName])) {
            if (-not $collector) { continue }
            if ($collector.MainSessionOnly -or $collector.IsChildProcess -or $collector.PassAuthContext -or $collector.PassProjectContext) { continue }

            $services = @(if ($collector.RequiredServices) { $collector.RequiredServices } else { $SectionServiceMap[$sectionName] })
            if ($collector.ParallelService) { $services = @($services + $collector.ParallelService | Select-Object -Unique) }
            if (-not $services.Count) { continue }
            if (@($services | Where-Object { $_ -notin 'Graph', 'ExchangeOnline', 'Purview' }).Count) { continue }
            if (@($services | Where-Object { $_ -in $FailedServices }).Count) { continue }
            # One session holds Exchange Online or Purview, never both.
            $workload = @($services | Where-Object { $_ -ne 'Graph' })
            if ($workload.Count -gt 1) { continue }
            $service = if ($workload.Count) { $workload[0] } else { 'Graph' }
            if ($SkipPurview -and $service -eq 'Purview') { continue }
            if (Get-UnlicensedWorkload -Collector $collector -TenantLicenses $TenantLicenses) { continue }

            $rank = [array]::IndexOf($script:LongCollectors, $collector.Name)
            [PSCustomObject]@{
                Name      = $collector.Name
                Section   = $sectionName
                Service   = $service
                Rank      = if ($rank -ge 0) { $rank } else { [int]::MaxValue }
                Collector = $collector
            }
        }
    }
    return @($jobs | Sort-Object -Property Rank -Stable)
}

function Get-ParallelWorkerCount {
    <#
    .SYNOPSIS
        Decides how many workers each service gets.
    .DESCRIPTION
        The main session works through the queue too, so Graph and Exchange Online
        get one worker fewer than they have collectors, up to the limit. Purview
        always gets a worker because the main session holds Exchange Online until
        late in the run. The limits keep well below the services' own concurrency
        limits. Fewer than four collectors are not worth the extra sign-ins.
    .PARAMETER Plan
        Output of Get-ParallelCollectorPlan.
    .EXAMPLE
        Get-ParallelWorkerCount -Plan $plan
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Plan
    )

    $count = [ordered]@{ Graph = 0; ExchangeOnline = 0; Purview = 0 }
    if ($Plan.Count -lt 4) { return $count }
    $graph = @($Plan | Where-Object { $_.Service -eq 'Graph' }).Count
    $exchange = @($Plan | Where-Object { $_.Service -eq 'ExchangeOnline' }).Count
    $count.Graph = [math]::Min(3, [math]::Max(0, $graph - 1))
    $count.ExchangeOnline = [math]::Min(2, [math]::Max(0, $exchange - 1))
    if (@($Plan | Where-Object { $_.Service -eq 'Purview' }).Count) { $count.Purview = 1 }
    return $count
}

function Request-ParallelCollector {
    <#
    .SYNOPSIS
        Claims a collector. Returns $true for exactly one caller.
    .PARAMETER QueuePath
        The run's queue folder.
    .PARAMETER Name
        Collector name.
    .PARAMETER Owner
        Who claims it: a worker number, or 'main'.
    .EXAMPLE
        Request-ParallelCollector -QueuePath $queue -Name '04-Admin-Roles' -Owner '2'
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$QueuePath,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Owner
    )

    # CreateNew is atomic on every platform. Moving a file into place is not: on
    # Linux two callers can both succeed.
    $claim = Join-Path -Path $QueuePath -ChildPath "$Name.claim"
    try {
        $stream = [System.IO.File]::Open($claim, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::Read)
    }
    catch [System.IO.IOException] { return $false }
    try { $stream.Write([System.Text.Encoding]::ASCII.GetBytes($Owner)) }
    finally { $stream.Dispose() }
    return $true
}

function ConvertTo-CollectorOutput {
    <#
    .SYNOPSIS
        Turns raw collector output into a record that can cross processes.
    .DESCRIPTION
        Serialized dates, numbers, enums and nested objects can come back
        formatted differently, which would change the CSV. Each value is
        therefore converted here to the text Export-Csv would write for it, and
        $null stays $null.
    .PARAMETER Output
        Everything the collector wrote to the output and warning streams.
    .PARAMETER SourceRoot
        The module's source folder, to tell this tool's warnings from others.
    .EXAMPLE
        ConvertTo-CollectorOutput -Output $raw -SourceRoot $projectRoot
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter()]
        [AllowNull()]
        [AllowEmptyCollection()]
        [object[]]$Output,

        [Parameter(Mandatory)]
        [string]$SourceRoot
    )

    $rows = [System.Collections.Generic.List[object]]::new()
    $warnings = [System.Collections.Generic.List[object]]::new()
    foreach ($item in $Output) {
        if ($null -eq $item) { continue }
        if ($item -is [System.Management.Automation.WarningRecord]) {
            $warnings.Add([PSCustomObject]@{
                Message = [string]$item.Message
                IsOwn   = Test-CollectorOwnWarning -Warning $item -SourceRoot $SourceRoot
            })
            continue
        }
        if ($item -is [string]) { $rows.Add($item); continue }
        $row = [ordered]@{}
        foreach ($property in $item.PSObject.Properties) {
            $value = $property.Value
            $row[$property.Name] = if ($null -eq $value) { $null }
                elseif ($value -is [string]) { [string]$value }
                elseif ($value -is [bool] -or $value -is [int] -or $value -is [long] -or $value -is [double]) { $value.ToString() }
                else { ([PSCustomObject]@{ Value = $value } | ConvertTo-Csv | ConvertFrom-Csv).Value }
        }
        $rows.Add([PSCustomObject]$row)
    }
    return @{ Rows = $rows.ToArray(); Warnings = $warnings.ToArray() }
}

function Get-CollectorParameterKey {
    <#
    .SYNOPSIS
        Text that is equal for equal collector parameters.
    .PARAMETER Parameter
        The parameters a collector is called with.
    .EXAMPLE
        Get-CollectorParameterKey -Parameter @{ Scope = 'Mailbox' }
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][AllowEmptyCollection()][hashtable]$Parameter)

    $sorted = [ordered]@{}
    foreach ($name in ($Parameter.Keys | Sort-Object)) { $sorted[$name] = $Parameter[$name] }
    return ($sorted | ConvertTo-Json -Depth 6 -Compress)
}

function Start-ParallelCollection {
    <#
    .SYNOPSIS
        Starts the worker processes for this run.
    .DESCRIPTION
        Credentials go to each worker through its standard input, never through a
        file or the command line. The queue folder holds collector output for the
        length of the run, so it is private to the current user and
        Stop-ParallelCollection deletes it.
    .PARAMETER Plan
        Output of Get-ParallelCollectorPlan, with a Parameters hashtable per job.
    .PARAMETER WorkerCount
        Output of Get-ParallelWorkerCount.
    .PARAMETER ProjectRoot
        The module's source folder.
    .PARAMETER Connection
        Connect-Service parameters without Service.
    .PARAMETER SectionModuleMap
        Section to Graph modules, from Get-AssessmentMaps.
    .EXAMPLE
        $parallel = Start-ParallelCollection -Plan $plan -WorkerCount $count -ProjectRoot $projectRoot -Connection $connection
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][object[]]$Plan,
        [Parameter(Mandatory)][System.Collections.IDictionary]$WorkerCount,
        [Parameter(Mandatory)][string]$ProjectRoot,
        [Parameter(Mandatory)][hashtable]$Connection,
        [Parameter()][System.Collections.IDictionary]$SectionModuleMap = @{}
    )

    $queue = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "m365assess_$([guid]::NewGuid().ToString('N'))"
    if ($IsWindows) { $null = [System.IO.Directory]::CreateDirectory($queue) }
    else { $null = [System.IO.Directory]::CreateDirectory($queue, [System.IO.UnixFileMode]'UserRead, UserWrite, UserExecute') }

    $state = @{
        QueuePath = $queue
        Jobs      = @{}
        Workers   = [System.Collections.Generic.List[object]]::new()
    }
    foreach ($job in $Plan) { $state.Jobs[$job.Name] = Get-CollectorParameterKey -Parameter $job.Parameters }

    # SecureString does not serialize the same way on every platform.
    $plainConnection = @{}
    foreach ($name in $Connection.Keys) {
        $value = $Connection[$name]
        $plainConnection[$name] = if ($value -is [securestring]) { @{ Secret = [System.Net.NetworkCredential]::new('', $value).Password } } else { $value }
    }

    $workerScript = Join-Path -Path $ProjectRoot -ChildPath 'Common/Invoke-CollectorWorker.ps1'
    $pwsh = Join-Path -Path $PSHOME -ChildPath $(if ($IsWindows) { 'pwsh.exe' } else { 'pwsh' })
    $number = 0
    try {
        foreach ($service in $WorkerCount.Keys) {
            $serviceJobs = @($Plan | Where-Object { $_.Service -eq $service } | ForEach-Object {
                @{
                    Name       = $_.Name
                    Script     = [string]$_.Collector.Script
                    Parameters = $_.Parameters
                    Modules    = @($SectionModuleMap[$_.Section] | Where-Object { $_ })
                    WaitFor    = @($_.WaitFor | Where-Object { $_ })
                }
            })
            for ($i = 0; $i -lt $WorkerCount[$service]; $i++) {
                $number++
                $payload = @{
                    Worker      = [string]$number
                    Service     = $service
                    ProjectRoot = $ProjectRoot
                    QueuePath   = $queue
                    ParentId    = $PID
                    Connection  = $plainConnection
                    Jobs        = $serviceJobs
                }
                $start = [System.Diagnostics.ProcessStartInfo]::new($pwsh)
                foreach ($argument in '-NoLogo', '-NoProfile', '-NonInteractive', '-File', $workerScript) { $start.ArgumentList.Add($argument) }
                $start.UseShellExecute = $false
                # PowerShell's location is not the process directory. Without this a relative
                # path, such as the default output folder, points somewhere else in a worker.
                $start.WorkingDirectory = (Get-Location -PSProvider FileSystem).ProviderPath
                $start.CreateNoWindow = $true
                $start.RedirectStandardInput = $true
                $start.RedirectStandardOutput = $true
                $start.RedirectStandardError = $true
                $process = [System.Diagnostics.Process]::Start($start)
                # Read both streams, or a full pipe would block the worker.
                $state.Workers.Add([PSCustomObject]@{
                    Number  = [string]$number
                    Service = $service
                    Process = $process
                    Output  = $process.StandardOutput.ReadToEndAsync()
                    Errors  = $process.StandardError.ReadToEndAsync()
                })
                $text = [System.Management.Automation.PSSerializer]::Serialize($payload, 8)
                $process.StandardInput.Write([Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($text)))
                $process.StandardInput.Close()
            }
        }
    }
    catch {
        $null = Stop-ParallelCollection -State $state
        throw
    }
    return $state
}

function Receive-ParallelCollectorOutput {
    <#
    .SYNOPSIS
        Returns a worker's output for a collector, or nothing when the caller
        should run the collector itself.
    .DESCRIPTION
        Nothing is returned when the collector was not queued, when no worker has
        started it (it is claimed for the caller), when its worker stopped before
        finishing, or when the worker was given other parameters than the ones
        the caller would use now.
    .PARAMETER State
        Output of Start-ParallelCollection.
    .PARAMETER Name
        Collector name.
    .PARAMETER Label
        Collector label for the progress bar.
    .PARAMETER Parameter
        The parameters the caller would run the collector with.
    .EXAMPLE
        $output = Receive-ParallelCollectorOutput -State $parallel -Name $collector.Name -Label $collector.Label -Parameter $collectorParams
    #>
    [CmdletBinding()]
    [OutputType([object])]
    param(
        [Parameter(Mandatory)][hashtable]$State,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Label,
        [Parameter(Mandatory)][AllowEmptyCollection()][hashtable]$Parameter
    )

    if (-not $State.Jobs.ContainsKey($Name)) { return }
    if ($State.Jobs[$Name] -cne (Get-CollectorParameterKey -Parameter $Parameter)) {
        $null = Request-ParallelCollector -QueuePath $State.QueuePath -Name $Name -Owner 'main'
        Write-AssessmentLog -Level INFO -Message "$Label runs in the main session because its options changed during the run" -Collector $Label
        return
    }
    if (Request-ParallelCollector -QueuePath $State.QueuePath -Name $Name -Owner 'main') { return }

    $resultPath = Join-Path -Path $State.QueuePath -ChildPath "$Name.result"
    # A claim is briefly empty between being created and being signed.
    $owner = ''
    for ($try = 0; $try -lt 20 -and -not $owner; $try++) {
        if ($try) { Start-Sleep -Milliseconds 100 }
        try { $owner = [System.IO.File]::ReadAllText((Join-Path -Path $State.QueuePath -ChildPath "$Name.claim")) }
        catch [System.IO.IOException] { Write-Debug "The claim for $Name is still being written." }
    }
    $worker = $State.Workers | Where-Object { $_.Number -eq $owner }
    $activity = 'Collecting in parallel'
    $shown = $false
    while (-not [System.IO.File]::Exists($resultPath)) {
        if (-not $worker -or $worker.Process.HasExited) {
            # The result can land between the two checks.
            if ([System.IO.File]::Exists($resultPath)) { break }
            if ($shown) { Write-Progress -Id 2 -Activity $activity -Completed }
            Write-AssessmentLog -Level WARN -Message "A parallel worker stopped before finishing $Label. Running it in the main session." -Collector $Label
            return
        }
        $done = [System.IO.Directory]::GetFiles($State.QueuePath, '*.result').Count
        $status = "Waiting for $Label ($done finished in parallel sessions)"
        $progressPath = Join-Path -Path $State.QueuePath -ChildPath "$Name.progress"
        if ([System.IO.File]::Exists($progressPath)) {
            try { $status = "$Label`: $([System.IO.File]::ReadAllText($progressPath))" }
            catch [System.IO.IOException] { Write-Debug 'The progress file is being replaced.' }
        }
        Write-Progress -Id 2 -Activity $activity -Status $status
        $shown = $true
        Start-Sleep -Milliseconds 200
    }
    if ($shown) { Write-Progress -Id 2 -Activity $activity -Completed }

    try { $result = [System.Management.Automation.PSSerializer]::Deserialize([System.IO.File]::ReadAllText($resultPath)) }
    catch {
        Write-AssessmentLog -Level WARN -Message "The parallel result for $Label could not be read. Running it in the main session." -Collector $Label -Detail $_.Exception.Message
        return
    }
    return $result
}

function New-ParallelReviewJob {
    <#
    .SYNOPSIS
        Queue entry for the SharePoint permissions review, or nothing when it has
        to run in the main session.
    .DESCRIPTION
        The review is the longest part of a comprehensive run and needs only the
        site inventory, so a worker can start it once that is collected. It stays
        in the main session when it needs the SharePoint admin session or the
        site picker, or when no worker collects the inventory it reads.
    .PARAMETER Plan
        Output of Get-ParallelCollectorPlan.
    .PARAMETER Parameter
        Invoke-SharePointReview parameters, without the folder and the summary.
    .EXAMPLE
        New-ParallelReviewJob -Plan $plan -Parameter $reviewArgs
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Plan,
        [Parameter(Mandatory)][hashtable]$Parameter
    )

    if ($Parameter.ReadSitePolicy -or $Parameter.SelectSites) { return }
    if ('31-SharePoint-Inventory' -notin $Plan.Name) { return }
    [PSCustomObject]@{
        Name       = '31b-SharePoint-Review'
        Section    = 'Inventory'
        Service    = 'SharePointReview'
        Collector  = @{ Script = 'Orchestrator/Invoke-SharePointReview.ps1' }
        Parameters = $Parameter
        # The OneDrive inventory draws on the same SharePoint limit. It is short,
        # so let it finish instead of competing with it.
        WaitFor    = @('31-SharePoint-Inventory', '32-OneDrive-Inventory' | Where-Object { $_ -in $Plan.Name })
    }
}

function Invoke-ParallelSharePointReview {
    <#
    .SYNOPSIS
        Runs the SharePoint review in a worker, as soon as its inventory is ready.
    .DESCRIPTION
        Works in a staging folder inside the assessment folder. The orchestrator
        moves the finished files into place, so a review that stops early leaves
        nothing behind that a second attempt would trip over. Claims nothing when
        the main session collected the inventory itself: the main session then
        runs the review too.
    .PARAMETER QueuePath
        The run's queue folder.
    .PARAMETER ProjectRoot
        The module's source folder.
    .PARAMETER Owner
        The worker number.
    .PARAMETER Job
        The queue entry from New-ParallelReviewJob.
    .PARAMETER IsRunning
        Returns $false once the assessment has been stopped.
    .EXAMPLE
        Invoke-ParallelSharePointReview -QueuePath $queuePath -ProjectRoot $projectRoot -Owner '7' -Job $job -IsRunning { $true }
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$QueuePath,
        [Parameter(Mandatory)][string]$ProjectRoot,
        [Parameter(Mandatory)][string]$Owner,
        [Parameter(Mandatory)][object]$Job,
        [Parameter(Mandatory)][scriptblock]$IsRunning
    )

    foreach ($name in $Job.WaitFor) {
        $claim = Join-Path -Path $QueuePath -ChildPath "$name.claim"
        while (-not [System.IO.File]::Exists((Join-Path -Path $QueuePath -ChildPath "$name.result"))) {
            if (-not (& $IsRunning)) { return }
            $claimedBy = ''
            try { if ([System.IO.File]::Exists($claim)) { $claimedBy = [System.IO.File]::ReadAllText($claim) } }
            catch [System.IO.IOException] { Write-Debug "The claim for $name is still being written." }
            if ($claimedBy -eq 'main') { break }
            Start-Sleep -Milliseconds 500
        }
    }
    $inventoryPath = Join-Path -Path $QueuePath -ChildPath '31-SharePoint-Inventory.result'
    if (-not [System.IO.File]::Exists($inventoryPath)) { return }
    if (-not (Request-ParallelCollector -QueuePath $QueuePath -Name $Job.Name -Owner $Owner)) { return }

    $inventory = [System.Management.Automation.PSSerializer]::Deserialize([System.IO.File]::ReadAllText($inventoryPath))
    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    $result = @{ Rows = @(); Messages = @(); Failure = $null }
    try {
        $arguments = @{}
        foreach ($name in $Job.Parameters.Keys) { if ($name -ne 'AssessmentFolder') { $arguments[$name] = $Job.Parameters[$name] } }
        $stage = Join-Path -Path $Job.Parameters.AssessmentFolder -ChildPath '.sharepoint-review'
        $null = New-Item -Path $stage -ItemType Directory -ErrorAction Stop

        $summary = [System.Collections.Generic.List[PSCustomObject]]::new()
        $rows = @($inventory.Rows)
        if (-not $inventory.Failure -and $rows.Count) {
            $items = Export-AssessmentCsv -Path (Join-Path -Path $stage -ChildPath '31-SharePoint-Inventory.csv') -Data $rows -Label 'SharePoint Inventory'
            $isPartial = @($inventory.Warnings | Where-Object { Test-CollectionWarning -Message $_.Message }).Count -gt 0
            $summary.Add([PSCustomObject]@{ FileName = '31-SharePoint-Inventory.csv'; Items = $items; Status = if ($isPartial) { 'Partial' } else { 'Complete' } })
        }

        . (Join-Path -Path $ProjectRoot -ChildPath 'Orchestrator/Invoke-SharePointReview.ps1')
        # A worker has no console. The main session shows this text instead.
        $global:ReviewProgressPath = Join-Path -Path $QueuePath -ChildPath "$($Job.Name).progress"
        $global:ReviewIsRunning = $IsRunning
        function global:Write-Progress {
            [CmdletBinding()]
            param([string]$Activity, [string]$Status, [int]$Id, [int]$PercentComplete, [switch]$Completed)
            if ($Id -ne 52 -or $Completed) { return }
            # Called before every site, so a stopped run does not keep reading the tenant.
            if (-not (& $global:ReviewIsRunning)) { throw [System.OperationCanceledException]::new("$Activity stopped at $PercentComplete percent.") }
            try { [System.IO.File]::WriteAllText($global:ReviewProgressPath, $Status) }
            catch [System.IO.IOException] { Write-Debug 'The progress file is being read.' }
        }
        $before = $summary.Count
        $output = Invoke-SharePointReview @arguments -AssessmentFolder $stage -SummaryResults $summary 3>&1 6>&1
        $result.Messages = @($output | ForEach-Object {
            if ($_ -is [System.Management.Automation.WarningRecord]) { @{ Kind = 'Warning'; Text = [string]$_.Message } }
            elseif ($_ -is [System.Management.Automation.InformationRecord]) { @{ Kind = 'Host'; Text = [string]$_ } }
        })
        $result.Rows = @($summary | Select-Object -Skip $before)
        Remove-Item -LiteralPath (Join-Path -Path $stage -ChildPath '31-SharePoint-Inventory.csv') -ErrorAction SilentlyContinue
    }
    catch { $result.Failure = @{ Message = [string]$_.Exception.Message; Detail = $_.Exception.ToString() } }
    finally {
        Remove-Item -Path 'Function:\Write-Progress' -ErrorAction SilentlyContinue
        if ($stage -and -not (& $IsRunning)) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
    }
    $result.Seconds = $timer.Elapsed.TotalSeconds

    $resultPath = Join-Path -Path $QueuePath -ChildPath "$($Job.Name).result"
    [System.IO.File]::WriteAllText("$resultPath.draft", [System.Management.Automation.PSSerializer]::Serialize($result, 6))
    [System.IO.File]::Move("$resultPath.draft", $resultPath)
}

function Receive-ParallelSharePointReview {
    <#
    .SYNOPSIS
        Takes over a worker's SharePoint review. Returns $true when it is done, or
        $false when the caller should run the review itself.
    .PARAMETER State
        Output of Start-ParallelCollection.
    .PARAMETER Parameter
        The parameters the caller would run the review with.
    .PARAMETER AssessmentFolder
        Where the review's files belong.
    .PARAMETER SummaryResults
        The run's collector summary. Gets the review's row.
    .EXAMPLE
        Receive-ParallelSharePointReview -State $parallel -Parameter $reviewArgs -AssessmentFolder $folder -SummaryResults $summary
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][hashtable]$State,
        [Parameter(Mandatory)][hashtable]$Parameter,
        [Parameter(Mandatory)][string]$AssessmentFolder,
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.List[PSCustomObject]]$SummaryResults
    )

    $stage = Join-Path -Path $AssessmentFolder -ChildPath '.sharepoint-review'
    try {
        $result = Receive-ParallelCollectorOutput -State $State -Name '31b-SharePoint-Review' -Label 'SharePoint review' -Parameter $Parameter
        if (-not $result) { return $false }
        if ($result.Failure -or -not @($result.Rows).Count) {
            Write-AssessmentLog -Level WARN -Message 'The parallel SharePoint review did not finish. Running it in the main session.' -Collector 'SharePoint review' -Detail $result.Failure.Detail
            return $false
        }
        foreach ($file in Get-ChildItem -LiteralPath $stage -File -Force -ErrorAction Stop) {
            Move-Item -LiteralPath $file.FullName -Destination $AssessmentFolder -ErrorAction Stop
        }
        foreach ($message in $result.Messages) {
            if ($message.Kind -eq 'Warning') { Write-Warning $message.Text }
            else {
                # The work is already done, so its progress lines only go to the log.
                Write-AssessmentLog -Level INFO -Message $message.Text -Section 'Collaboration' -Collector 'SharePoint review'
                if (-not $script:Milestones) { Write-Host $message.Text }
            }
        }
        foreach ($row in $result.Rows) { $SummaryResults.Add($row) }
        return $true
    }
    finally {
        if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Stop-ParallelCollection {
    <#
    .SYNOPSIS
        Ends the workers and deletes the queue folder.
    .DESCRIPTION
        Returns one message per worker that could not do its work. Safe to call
        more than once.
    .PARAMETER State
        Output of Start-ParallelCollection.
    .PARAMETER GraceSeconds
        How long idle workers get to close their sessions before being stopped.
    .EXAMPLE
        Stop-ParallelCollection -State $parallel
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][hashtable]$State,
        [Parameter()][int]$GraceSeconds = 0
    )

    $deadline = [datetime]::UtcNow.AddSeconds($GraceSeconds)
    foreach ($worker in $State.Workers) {
        $process = $worker.Process
        $left = [int][math]::Max(0, ($deadline - [datetime]::UtcNow).TotalMilliseconds)
        $stopped = $false
        if (-not $process.WaitForExit($left)) {
            $stopped = $true
            try { $process.Kill($true); $null = $process.WaitForExit(5000) }
            catch { Write-Verbose "Worker $($worker.Number) had already stopped: $($_.Exception.Message)" }
        }
        $failure = Join-Path -Path $State.QueuePath -ChildPath "worker-$($worker.Number).error"
        if ([System.IO.File]::Exists($failure)) {
            "Worker $($worker.Number) ($($worker.Service)): $([System.IO.File]::ReadAllText($failure))"
        }
        elseif (-not $stopped -and $process.ExitCode -ne 0) {
            $text = if ($worker.Errors.Wait(1000)) { $worker.Errors.Result.Trim() } else { '' }
            "Worker $($worker.Number) ($($worker.Service)) stopped with exit code $($process.ExitCode). $text".Trim()
        }
        $process.Dispose()
    }
    $State.Workers.Clear()
    if (Test-Path -LiteralPath $State.QueuePath) {
        Remove-Item -LiteralPath $State.QueuePath -Recurse -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $State.QueuePath) { "Collector output could not be deleted from $($State.QueuePath). Delete this folder." }
    }
}
