<#
.SYNOPSIS
    Compares Intune policies with a device baseline, one recommendation at a time.
.DESCRIPTION
    Pure functions, no Graph calls. A baseline is a rule catalog from CheckID
    (controls/baselines/<framework>.json): each rule names an Intune setting and
    the values that pass. The rules for reading a catalog are in CheckID's
    docs/BASELINE-CATALOGS.md.
#>

function Get-IntuneSettingValue {
    <#
    .SYNOPSIS
        Lists every setting in a settings catalog instance, nested ones included.
    .DESCRIPTION
        Graph returns a policy as a tree: a choice, list or group can hold child
        settings. Emits one object per setting with its lower-case definition ID,
        its values, and one list of child settings per value or group entry.
        Graph stores a chosen option as <definition ID>_<option>; Values holds
        the option alone.
    .PARAMETER Instance
        The settingInstance from configurationPolicies/{id}/settings.
    .EXAMPLE
        $policySettings.value.settingInstance | ForEach-Object { Get-IntuneSettingValue -Instance $_ }
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Instance
    )

    $id = ([string]$Instance['settingDefinitionId']).ToLowerInvariant()
    $values = [System.Collections.Generic.List[string]]::new()
    $entries = [System.Collections.Generic.List[object]]::new()
    $nested = [System.Collections.Generic.List[object]]::new()

    foreach ($key in 'choiceSettingValue', 'choiceSettingCollectionValue', 'simpleSettingValue',
        'simpleSettingCollectionValue', 'groupSettingValue', 'groupSettingCollectionValue') {
        foreach ($entry in @($Instance[$key])) {
            if ($null -eq $entry) { continue }
            if ($key -notlike 'group*') {
                $value = [string]$entry['value']
                if ($key -like 'choice*' -and $value.StartsWith("${id}_", [StringComparison]::OrdinalIgnoreCase)) {
                    $value = $value.Substring($id.Length + 1)
                }
                $values.Add($value)
            }
            $children = @(foreach ($child in @($entry['children'])) {
                if ($null -ne $child) { Get-IntuneSettingValue -Instance $child }
            })
            $entries.Add($children)
            $nested.AddRange([object[]]$children)
        }
    }

    [pscustomobject]@{ Id = $id; Values = $values.ToArray(); Entries = $entries.ToArray() }
    $nested
}

function Get-IntuneSettingIndex {
    <#
    .SYNOPSIS
        Indexes the settings of all policies by setting definition ID.
    .PARAMETER Policy
        Objects with Name, Assigned and Settings (the value array of
        configurationPolicies/{id}/settings).
    .EXAMPLE
        $index = Get-IntuneSettingIndex -Policy $policies
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Policy
    )

    $index = @{}
    foreach ($item in $Policy) {
        foreach ($setting in @($item.Settings)) {
            if ($null -eq $setting -or $null -eq $setting['settingInstance']) { continue }
            foreach ($value in Get-IntuneSettingValue -Instance $setting['settingInstance']) {
                if (-not $index.ContainsKey($value.Id)) { $index[$value.Id] = [System.Collections.Generic.List[object]]::new() }
                $index[$value.Id].Add([pscustomobject]@{ Policy = $item; Setting = $value })
            }
        }
    }
    return $index
}

function Test-BaselineValue {
    <#
    .SYNOPSIS
        Tells whether a configured setting passes the test of a baseline rule.
    .PARAMETER Test
        The test from the rule catalog. An operator that this version does not
        know throws, so a newer catalog never turns into a Pass.
    .PARAMETER Setting
        An object from Get-IntuneSettingValue.
    .EXAMPLE
        Test-BaselineValue -Test $rule.test -Setting $configured
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [object]$Test,

        [Parameter(Mandatory)]
        [object]$Setting
    )

    $values = @($Setting.Values)
    switch ($Test.op) {
        'in'    { return $values.Count -gt 0 -and @($values | Where-Object { $_ -notin $Test.values }).Count -eq 0 }
        'notIn' { return $values.Count -gt 0 -and @($values | Where-Object { $_ -in $Test.values }).Count -eq 0 }
        'equals' { return $values.Count -eq 1 -and $values[0] -eq [string]$Test.value }
        'range' {
            $number = 0L
            if ($values.Count -ne 1 -or -not [long]::TryParse($values[0], [ref]$number)) { return $false }
            return ($null -eq $Test.min -or $number -ge $Test.min) -and ($null -eq $Test.max -or $number -le $Test.max)
        }
        'jsonProperty' {
            try { $node = $values[0] | ConvertFrom-Json -AsHashtable -ErrorAction Stop } catch { return $false }
            foreach ($name in $Test.path) {
                if ($node -isnot [System.Collections.IDictionary]) { return $false }
                $node = $node[$name]
            }
            return $null -ne $node -and [string]$node -in $Test.values
        }
        'keyedIncludes' {
            foreach ($key in $Test.keys) {
                $matched = $false
                foreach ($entry in $Setting.Entries) {
                    $entryKey = @($entry | Where-Object { $_.Id -eq $Test.keySettingDefinitionId })
                    $entryValue = @($entry | Where-Object { $_.Id -eq $Test.valueSettingDefinitionId })
                    if (-not $entryKey -or -not $entryValue -or $entryKey[0].Values -notcontains $key) { continue }
                    $text = $entryValue[0].Values -join ','
                    $missing = @($Test.include | Where-Object { $text.IndexOf($_, [StringComparison]::OrdinalIgnoreCase) -lt 0 })
                    if ($missing.Count -eq 0) { $matched = $true }
                }
                if (-not $matched) { return $false }
            }
            return $true
        }
    }

    # List tests. Intune stores an empty user right as an empty CDATA marker.
    $values = @($values | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -notmatch '^\(?<!\[CDATA\[\s*\]\]>\)?$' })
    switch ($Test.op) {
        'notEmpty' { return @($values | Where-Object { $_ -notin @($Test.except) }).Count -gt 0 }
        { $_ -in 'includes', 'setEquals' } {
            foreach ($accepted in $Test.items) {
                if (-not @($values | Where-Object { $_ -in $accepted })) { return $false }
            }
            if ($Test.op -eq 'includes') { return $true }
            $known = @($Test.items | ForEach-Object { $_ })
            return @($values | Where-Object { $_ -notin $known }).Count -eq 0
        }
    }
    throw "The baseline rule uses the test '$($Test.op)', which this version cannot evaluate."
}

function Get-BaselineResult {
    <#
    .SYNOPSIS
        Scores one baseline recommendation against the Intune policies.
    .DESCRIPTION
        Pass: every assigned policy that sets it uses a passing value.
        Fail: every assigned policy that sets it uses another value.
        Warning: assigned policies disagree, so a device can get either value.
        Review: no assigned policy sets it, or Intune cannot show it. Group
        Policy, a script or the Windows default can still set it, and this tool
        cannot see those.

        Compliance settings differ: nothing but Intune can set them, so a
        requirement that no assigned policy has is a Fail.
    .PARAMETER Rule
        A rule from the catalog.
    .PARAMETER Index
        From Get-IntuneSettingIndex.
    .PARAMETER CompliancePolicy
        Windows compliance policies: objects with Name, Assigned and Properties.
    .PARAMETER UserScope
        The catalog accepts the user version of a device setting too.
    .PARAMETER OptionName
        Display names of options, keyed by lower-case option ID.
    .PARAMETER NotSetReason
        Explains the Review of a recommendation that no assigned policy sets.
    .EXAMPLE
        Get-BaselineResult -Rule $rule -Index $index -CompliancePolicy $compliance
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [object]$Rule,

        [Parameter(Mandatory)]
        [hashtable]$Index,

        [Parameter()]
        [AllowEmptyCollection()]
        [object[]]$CompliancePolicy = @(),

        [Parameter()]
        [bool]$UserScope,

        [Parameter()]
        [hashtable]$OptionName = @{},

        [Parameter()]
        [string]$NotSetReason = 'No assigned Intune policy sets this. Group Policy, a script, an older Intune profile type or the Windows default can still apply.'
    )

    $result = [ordered]@{ Status = 'Review'; CurrentValue = ''; Policies = ''; Reason = '' }
    if ($Rule.evaluation -eq 'manual') {
        $result.CurrentValue = 'Not visible in Intune policies'
        $result.Reason = [string]$Rule.manualReason
        return [pscustomobject]$result
    }

    if ($Rule.evaluation -eq 'compliancePolicy') {
        $assigned = @($CompliancePolicy | Where-Object { $_.Assigned })
        $passing = @($assigned | Where-Object { [string]$_.Properties[$Rule.compliancePolicyProperty] -eq [string]$Rule.test.value })
        $result.Status = if ($passing.Count -gt 0) { 'Pass' } else { 'Fail' }
        $result.CurrentValue = if ($passing.Count -gt 0) { 'Required' } else { 'Not required' }
        $result.Policies = ($passing.Name | Sort-Object -Unique) -join '; '
        $result.Reason = if ($passing.Count -gt 0) { '' }
            elseif ($assigned.Count -eq 0) { 'No Windows compliance policy is assigned.' }
            else { "None of the $($assigned.Count) assigned Windows compliance policies requires it." }
        return [pscustomobject]$result
    }

    if ($Rule.evaluation -ne 'settingsCatalog') { throw "The baseline rule uses the evaluation '$($Rule.evaluation)', which this version does not know." }

    $ids = @($Rule.settingDefinitionId) + @($Rule.alternateSettingDefinitionIds) | Where-Object { $_ }
    if ($UserScope) { $ids = @($ids) + @($ids | ForEach-Object { $_ -replace '^device_', 'user_' }) }
    $found = @($ids | ForEach-Object { $_.ToLowerInvariant() } | Select-Object -Unique | ForEach-Object { $Index[$_] } | Where-Object { $_ })
    $assigned = @($found | Where-Object { $_.Policy.Assigned })

    if ($assigned.Count -eq 0) {
        $result.CurrentValue = 'Not set in an assigned policy'
        $result.Reason = $NotSetReason
        if ($found.Count -gt 0) {
            $names = ($found.Policy.Name | Sort-Object -Unique) -join '; '
            $result.Reason = "A policy sets it but is not assigned to anyone: $names. $NotSetReason"
        }
        return [pscustomobject]$result
    }

    $checked = foreach ($item in $assigned) {
        $passes = Test-BaselineValue -Test $Rule.test -Setting $item.Setting
        if ($passes -and $Rule.childTest) {
            foreach ($child in @($item.Setting.Entries | ForEach-Object { $_ })) {
                if ($child.Values.Count -gt 0 -and -not (Test-BaselineValue -Test $Rule.childTest -Setting $child)) { $passes = $false }
            }
        }
        $shown = @($item.Setting.Values | ForEach-Object {
            $name = $OptionName["$($item.Setting.Id)_$_".ToLowerInvariant()]
            if ($name) { $name } elseif ($_ -match '^\(?<!\[CDATA\[\s*\]\]>\)?$') { 'No one' } else { $_ }
        }) -join ', '
        if (-not $shown) { $shown = 'Set, without a value' }
        [pscustomobject]@{ Passes = $passes; Shown = $shown; Policy = $item.Policy.Name }
    }
    $passed = @($checked | Where-Object Passes)
    $failed = @($checked | Where-Object { -not $_.Passes })
    $result.Status = if ($failed.Count -eq 0) { 'Pass' } elseif ($passed.Count -eq 0) { 'Fail' } else { 'Warning' }
    $result.CurrentValue = ($checked.Shown | Select-Object -Unique) -join ' | '
    $result.Policies = ($checked.Policy | Sort-Object -Unique) -join '; '
    if ($result.Status -eq 'Warning') {
        $result.Reason = "Assigned policies disagree. Not the recommended value in: $(($failed.Policy | Sort-Object -Unique) -join '; ')."
    }
    elseif ($result.Status -eq 'Fail') { $result.Reason = 'An assigned policy sets another value.' }
    return [pscustomobject]$result
}

function Get-BaselineSummary {
    <#
    .SYNOPSIS
        Rolls the recommendations of one benchmark profile up into one status.
    .DESCRIPTION
        Fail when a policy sets a wrong value, Warning when policies disagree,
        Review when a recommendation could not be confirmed in Intune, and Pass
        only when every recommendation passes.
    .PARAMETER Result
        The rows of one benchmark profile, with a Status each.
    .EXAMPLE
        Get-BaselineSummary -Result $rows
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [object[]]$Result
    )

    $count = @{ Pass = 0; Fail = 0; Warning = 0; Review = 0 }
    foreach ($row in $Result) { $count[$row.Status]++ }
    $parts = @("$($count.Pass) of $($Result.Count) recommendations set as recommended")
    if ($count.Fail) { $parts += "$($count.Fail) set to another value" }
    if ($count.Warning) { $parts += "$($count.Warning) with policies that disagree" }
    if ($count.Review) { $parts += "$($count.Review) not confirmed in Intune" }
    [pscustomobject]@{
        Status  = if ($count.Fail) { 'Fail' } elseif ($count.Warning) { 'Warning' } elseif ($count.Review) { 'Review' } else { 'Pass' }
        Text    = $parts -join ', '
        Percent = [math]::Floor(100 * $count.Pass / $Result.Count)
        Count   = $count
        Total   = $Result.Count
    }
}
