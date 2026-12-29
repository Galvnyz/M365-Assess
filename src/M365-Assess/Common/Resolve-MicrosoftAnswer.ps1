<#
.SYNOPSIS
    Puts Microsoft's own answer next to the result of the same check (#1458).
.DESCRIPTION
    Microsoft Secure Score measures many of the settings that the checks here look at.
    When the two disagree, one of them is wrong or measures something else, which is a
    cheap way to find a false result. controls/microsoft-answers.json says which item
    belongs to which check, and explains the differences that are no fault.

    It adds Microsoft's answer to a result and never changes the status.

      Get-MicrosoftAnswerMap      The items and the checks they belong to.
      ConvertTo-MicrosoftAnswer   One row of 17-Improvement-Actions.csv as an answer.
      Resolve-MicrosoftAnswer     The answer for each result that has one.

    Another source, such as the Entra recommendations (#1212), needs only its own
    ConvertTo function that returns the same fields.
#>

function Get-MicrosoftAnswerMap {
    <#
    .SYNOPSIS
        Reads which Microsoft item belongs to which check.
    .EXAMPLE
        Get-MicrosoftAnswerMap | Where-Object secureScore -eq 'AdminMFAV2'
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param([string]$Path = (Join-Path -Path $PSScriptRoot -ChildPath '../controls/microsoft-answers.json'))
    try { @((Get-Content -LiteralPath $Path -Raw -ErrorAction Stop | ConvertFrom-Json).items) }
    catch { Write-Warning "The list of Microsoft items could not be read, so the report does not compare results with Secure Score: $_" }
}

function ConvertTo-MicrosoftAnswer {
    <#
    .SYNOPSIS
        Turns one Secure Score item into an answer: done, partly, open or unknown.
    .DESCRIPTION
        Returns nothing for a row without a title or maximum. Files from before 3.4.0 have
        neither, and points alone do not say whether an item is done.
    .EXAMPLE
        Import-Csv 17-Improvement-Actions.csv | ConvertTo-MicrosoftAnswer
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory, ValueFromPipeline)][PSCustomObject]$InputObject)
    process {
        if (-not $InputObject.PSObject.Properties['Title'] -or -not $InputObject.Title) { return }
        $points = $maximum = 0.0
        $culture = [cultureinfo]::InvariantCulture
        if (-not [double]::TryParse([string]$InputObject.CurrentScore, 'Float', $culture, [ref]$points)) { return }
        if (-not [double]::TryParse([string]$InputObject.MaxScore, 'Float', $culture, [ref]$maximum) -or $maximum -le 0) { return }
        $status = [string]$InputObject.ImplementationStatus
        [PSCustomObject]@{
            id        = [string]$InputObject.ActionName
            title     = [string]$InputObject.Title
            # Floating point noise: 4.999999 of 5 is full.
            answer    = if ($status -match 'not measured') { 'unknown' }
                        elseif ($points -ge $maximum - 0.005) { 'done' }
                        elseif ($points -gt 0) { 'partly' }
                        else { 'open' }
            points    = [math]::Round($points, 2)
            maxPoints = [math]::Round($maximum, 2)
            status    = if ($status -eq 'N/A') { '' } else { $status }
            url       = [string]$InputObject.ActionUrl
        }
    }
}

function Resolve-MicrosoftAnswer {
    <#
    .SYNOPSIS
        Finds Microsoft's answer for each result and says whether the two agree.
    .DESCRIPTION
        Returns one entry per result that has an item, with the position of the result in
        -Row. 'agreement' is one of:

          same      Both see the setting as in order, or both see a gap.
          differs   One of them is wrong or measures something else.
          known     They differ for a reason that the map explains.
          none      Nothing to compare, for example because the check needs a review.

        An item can belong to several results. Microsoft's open item then only differs when
        all of them pass: one failed result is enough to explain it.
    .EXAMPLE
        Resolve-MicrosoftAnswer -Row $findings -Answer $answers -Map (Get-MicrosoftAnswerMap)
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        # Report rows with checkId, setting, status and current.
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Row,
        [Parameter(Mandatory)][AllowEmptyCollection()][AllowNull()][object[]]$Answer,
        [Parameter(Mandatory)][AllowEmptyCollection()][AllowNull()][object[]]$Map
    )
    $byCheck = @{}
    for ($i = 0; $i -lt $Row.Count; $i++) {
        $base = "$($Row[$i].checkId)" -replace '\.\d+$', ''
        if (-not $byCheck.ContainsKey($base)) { $byCheck[$base] = [System.Collections.Generic.List[int]]::new() }
        $byCheck[$base].Add($i)
    }
    $byItem = @{}
    foreach ($item in $Answer) { if ($item) { $byItem[$item.id] = $item } }

    foreach ($entry in $Map) {
        if (-not $entry -or -not $byItem.ContainsKey($entry.secureScore)) { continue }
        $found = $byItem[$entry.secureScore]
        $rows = @(foreach ($check in $entry.checks) {
            if (-not $byCheck.ContainsKey($check.checkId)) { continue }
            $pattern = if ($check.PSObject.Properties['setting']) { ConvertTo-MicrosoftSettingPattern -Setting $check.setting } else { '' }
            foreach ($i in $byCheck[$check.checkId]) { if ($Row[$i].setting -match $pattern) { $i } }
        })
        $states = @(foreach ($i in $rows) { $Row[$i].status })
        # A result that was not decided could explain Microsoft's open item.
        $allPass = $states -contains 'Pass' -and -not @($states | Where-Object { $_ -notin 'Pass', 'Info', 'NotApplicable' }).Count
        # Nearly full points are a few accounts, which a check may leave out on purpose.
        $nearlyDone = $found.points -ge 0.95 * $found.maxPoints

        foreach ($i in $rows) {
            $own = $Row[$i].status
            $agreement = switch ($found.answer) {
                'done' { if ($own -in 'Fail', 'Warning') { 'differs' } elseif ($own -eq 'Pass') { 'same' } else { 'none' } }
                { $_ -in 'partly', 'open' } {
                    if ($own -in 'Fail', 'Warning') { 'same' }
                    elseif ($own -eq 'Pass' -and $allPass -and -not $nearlyDone) { 'differs' }
                    else { 'none' }
                }
                default { 'none' }
            }
            $reason = ''
            if ($agreement -eq 'differs' -and $entry.PSObject.Properties['known']) {
                $side = if ($found.answer -eq 'done') { 'done' } else { 'open' }
                foreach ($known in $entry.known) {
                    if ($known.microsoft -ne $side) { continue }
                    if ($known.PSObject.Properties['if']) {
                        $condition = $known.if
                        if (-not $byCheck.ContainsKey($condition.checkId)) { continue }
                        if (-not @($byCheck[$condition.checkId] | Where-Object { "$($Row[$_].current)" -like $condition.current }).Count) { continue }
                    }
                    $agreement = 'known'
                    $reason = $known.reason
                    break
                }
            }
            [PSCustomObject]@{
                Index  = $i
                Answer = [ordered]@{
                    source    = 'Secure Score'
                    item      = $found.id
                    title     = $found.title
                    answer    = $found.answer
                    points    = $found.points
                    maxPoints = $found.maxPoints
                    status    = $found.status
                    agreement = $agreement
                    reason    = $reason
                    url       = $found.url
                }
            }
        }
    }
}

function ConvertTo-MicrosoftSettingPattern {
    # A policy name can hold [ and ], which -like would read as a set, so only * is special.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Setting)
    '^' + ([regex]::Escape($Setting) -replace '\\\*', '.*') + '$'
}
