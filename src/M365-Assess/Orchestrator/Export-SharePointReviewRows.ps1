function Export-SharePointReviewRows {
    <#
    .SYNOPSIS
        Streams normalized SharePoint evidence to the report and private overflow files.
    .DESCRIPTION
        Only the primary CSV is registered with the report. Reserve space for a
        final coverage record so its status and row count always describe that CSV.
        An automatic scan also names each site whose grants went to a private file.
    .EXAMPLE
        $rows | Export-SharePointReviewRows -Path $path -Columns $columns -Started $started -ProgressState $state
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline)][object]$InputObject,
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string[]]$Columns,
        [Parameter(Mandatory)][datetime]$Started,
        [Parameter(Mandatory)][hashtable]$ProgressState,
        [switch]$Automatic,
        [ValidateRange(1,25000)][int]$RowLimit = 25000,
        [ValidateRange(4096,33554432)][int]$ByteLimit = 32MB
    )
    begin {
        $primary = $extra = $formatter = $null
        $parts = 0
        $absolute = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
        $file = [IO.FileInfo]::new($absolute)
        $folder = $file.Directory
        if (!$folder.Exists -or $file.LinkTarget -or [IO.Directory]::Exists($absolute)) {
            throw 'Review output requires an existing, unlinked assessment directory and a regular file.'
        }
        for ($parent = $folder; $parent; $parent = $parent.Parent) {
            if ($parent.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Linked review output directory.' }
        }
        if ($Automatic -and (Get-ChildItem -LiteralPath $folder.FullName -Filter '_SharePoint-Review-*.csv' -Force -ErrorAction Stop |
            Select-Object -First 1)) {
            throw 'Use a new assessment folder to avoid mixing existing private SharePoint files across runs.'
        }
        $stage = Join-Path -Path $folder.FullName -ChildPath ('.spo-' + [guid]::NewGuid().ToString('N'))
        $encoding = [Text.UTF8Encoding]::new($false)
        $newLineBytes = $encoding.GetByteCount([Environment]::NewLine)
        # Room for the closing record and, in a scan, one short notice per site.
        $reserved = [Math]::Min($(if ($Automatic) { 2MB } else { 8192 }), [int]($ByteLimit / 4))
        $outside = [ordered]@{}
        $stamp = $Started.ToUniversalTime().ToString('o')
        $projection = foreach ($name in $Columns) {
            switch ($name) {
                'EvidenceVersion' { @{ Name = $name; Expression = { '2' } } }
                'IngestedUtc' { @{ Name = $name; Expression = { $stamp } } }
                default { $name }
            }
        }
        # Project and quote each input exactly once. Use the encoded byte count
        # of the actual CSV record, including quoted line breaks, before writing.
        $formatter = { Select-Object -Property $projection | ConvertTo-Csv }.GetSteppablePipeline()
        $formatter.Begin($true)
        $header = $formatter.Process([pscustomobject]@{})[0]
        $headerBytes = $encoding.GetByteCount($header) + $newLineBytes
        $primaryBytes = $headerBytes
        $primary = [IO.StreamWriter]::new([IO.File]::Open("$stage.1", 'CreateNew', 'Write', 'None'), $encoding)
        $parts = 1
    }
    process {
        if ($ProgressState.Truncated -and !$Automatic) { return }
        $line = $formatter.Process($InputObject)[0]
        $bytes = $encoding.GetByteCount($line) + $newLineBytes
        if ($InputObject.Status -in 'Failed','Partial','Capped','Rejected','Unmatched','Skipped','Empty') {
            $ProgressState.Partial = $true
        }
        if (!$ProgressState.Truncated -and $ProgressState.Count -lt $RowLimit -and
            ($primaryBytes + $bytes) -lt ($ByteLimit - $reserved)) {
            if (!$ProgressState.Count) { $primary.WriteLine($header) }
            $primary.WriteLine($line)
            $primaryBytes += $bytes
            $ProgressState.Count++
            return
        }
        $ProgressState.Partial = $true
        $ProgressState.Truncated = $true
        if (!$Automatic) { return }
        if (($headerBytes + $bytes) -ge $ByteLimit) { throw 'An individual SharePoint record exceeds the private file limit.' }
        if (!$extra -or $extraRows -ge $RowLimit -or ($extraBytes + $bytes) -ge $ByteLimit) {
            if ($extra) { $extra.Dispose() }
            $number = $parts + 1
            $extra = [IO.StreamWriter]::new([IO.File]::Open("$stage.$number", 'CreateNew', 'Write', 'None'), $encoding)
            $parts = $number
            $extra.WriteLine($header)
            $extraBytes = $headerBytes
            $extraRows = 0
        }
        $extra.WriteLine($line)
        $extraBytes += $bytes
        $extraRows++
        $ProgressState.Overflow++
        if ($InputObject.Kind -eq 'Grant' -and $InputObject.SiteId) {
            $site = [string]$InputObject.SiteId
            if (!$outside.Contains($site)) {
                $outside[$site] = @{
                    TenantId = $InputObject.TenantId; Observed = $InputObject.ObservedAtUtc
                    Count = 0; First = $parts; Last = $parts
                }
            }
            $outside[$site].Count++
            $outside[$site].Last = $parts
        }
    }
    end {
        if ($ProgressState.Truncated -or ($Automatic -and $ProgressState.Summary)) {
            $note = [pscustomobject]@{
                Kind = 'Coverage'; Source = 'Report limit'; Status = 'Failed'
                Reason = 'Review reached the report row or byte limit.'
                NextStep = 'Split the review by site and repeat.'
            }
            if ($Automatic) {
                $note.Source = 'Site scan'
                $note.Status = if ($ProgressState.Partial) { 'Partial' } else { 'Complete' }
                $note.Reason = $ProgressState.Summary
                $note.NextStep = ''
                if ($ProgressState.Overflow) {
                    $note.Reason = ("$($note.Reason) $($ProgressState.Overflow) additional records are outside the report and baseline.").Trim()
                    $note.NextStep = 'Review the private files in this assessment folder beginning with _SharePoint-Review-000002.csv.'
                }
            }
            $line = $formatter.Process($note)[0]
            $noteBytes = $encoding.GetByteCount($line) + $newLineBytes
            if (($primaryBytes + $noteBytes) -ge $ByteLimit) {
                throw 'The SharePoint coverage record exceeds the reserved report space.'
            }
            if (!$ProgressState.Count) { $primary.WriteLine($header) }
            # Without these the report shows a site that was read as never examined.
            foreach ($site in $outside.Keys) {
                $entry = $outside[$site]
                $names = @($entry.First, $entry.Last) | Select-Object -Unique | ForEach-Object { '_SharePoint-Review-{0:D6}.csv' -f $_ }
                # A composite Graph ID holds the host, the site collection and the web.
                $label = if (($pieces = $site -split ',').Count -eq 3) { $pieces[1] } else { $site }
                $siteLine = $formatter.Process([pscustomobject]@{
                    Kind = 'Coverage'; TenantId = $entry.TenantId; SiteId = $site; Source = 'Report limit'; Status = 'Partial'
                    ObservedAtUtc = $entry.Observed
                    Reason = "$($entry.Count) permission records for this site did not fit in the report."
                    NextStep = "Filter $($names -join ' to ') in the assessment folder by site ID $label, or review this site on its own."
                })[0]
                $siteBytes = $encoding.GetByteCount($siteLine) + $newLineBytes
                if (($primaryBytes + $siteBytes + $noteBytes) -ge $ByteLimit) { break }
                $primary.WriteLine($siteLine)
                $primaryBytes += $siteBytes
                $ProgressState.Count++
            }
            $primary.WriteLine($line)
            $ProgressState.Count++
        }
        $null = $formatter.End()
        $primary.Dispose()
        if ($extra) { $extra.Dispose() }
        # Publish the registered table last. Never overwrite a private part
        # from an earlier run or open a pre-existing link for writing.
        for ($i = 2; $i -le $parts; $i++) {
            $target = Join-Path -Path $folder.FullName -ChildPath ('_SharePoint-Review-{0:D6}.csv' -f $i)
            [IO.File]::Move("$stage.$i", $target)
        }
        [IO.File]::Move("$stage.1", $absolute, $true)
        $parts = 0
    }
    clean {
        if ($formatter) { $formatter.Dispose() }
        if ($primary) { $primary.Dispose() }
        if ($extra) { $extra.Dispose() }
        for ($i = 1; $i -le $parts; $i++) { [IO.File]::Delete("$stage.$i") }
    }
}
