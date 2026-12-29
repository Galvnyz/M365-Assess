<#
.SYNOPSIS
    Decides whether a licensed feature is in use, from data this run already collected.
.DESCRIPTION
    Dot-sourced by Get-FeatureAdoption.ps1. Makes no API calls. It is in Common because
    a check ID in a collector's own folder counts as a check that the collector emits
    (Get-CollectorCheckId), and these rules only read them. Each rule returns one of
    four results with the sentence, checks and source file that decided it:

        In use          the feature is turned on
        Partly set up   it covers part of the tenant, or only runs in simulation
        Not in use      a complete read shows it is not turned on
        Not verified    nothing collected in this run answers the question

    This is not a hardening score. How well a feature is configured stays on Findings.
    The sentences never repeat a policy, user or group name, so they can stay in a
    redacted report.
#>

function New-FeatureUse {
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Returns an object and changes nothing.')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('In use', 'Partly set up', 'Not in use', 'Not verified')]
        [string]$Result,

        [Parameter(Mandatory)]
        [string]$Evidence,

        [string[]]$CheckId = @(),

        [string]$Source = ''
    )
    [PSCustomObject]@{
        Result         = $Result
        Evidence       = $Evidence
        EvidenceChecks = $CheckId -join ', '
        EvidenceSource = $Source
    }
}

function Get-FeatureCheckRow {
    # Rows of one check in this run. Collectors sub-number them (CA-MFA-ALL-001.1).
    [CmdletBinding()]
    [OutputType([object[]])]
    param([Parameter(Mandatory)][hashtable]$Checks, [Parameter(Mandatory)][string]$CheckId)
    @($Checks[$CheckId] | Where-Object { $_ })
}

function Get-FeatureFirstRow {
    # The row of a check that a collector records once
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][hashtable]$Checks, [Parameter(Mandatory)][string]$CheckId)
    Get-FeatureCheckRow -Checks $Checks -CheckId $CheckId | Select-Object -First 1
}

function Get-FeatureTable {
    <#
        Rows of a collected file. Read is $false when the run has no such file, so
        "none" and "not collected" stay apart. Complete is $false when the collector
        reported a problem: then a count is a minimum, and zero proves nothing.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][hashtable]$Tables, [Parameter(Mandatory)][string]$FileName)
    $table = $Tables[$FileName]
    [PSCustomObject]@{
        FileName = $FileName
        Read     = $null -ne $table
        Complete = $null -ne $table -and $table.Complete
        Rows     = @(if ($null -ne $table) { $table.Rows | Where-Object { $_ } })
    }
}

function Get-PresenceCheckUse {
    # Default rule: the status of the feature's presence checks.
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]$Feature,
        [Parameter(Mandatory)][hashtable]$Checks,
        # Sentence per status (Pass, Warning, Fail), for a feature with one check
        [hashtable]$Text = @{}
    )
    $ids = @($Feature.presenceChecks | Where-Object { $_ })
    $rows = @(foreach ($id in $ids) { Get-FeatureCheckRow -Checks $Checks -CheckId $id })
    $known = @($rows | Where-Object { $_.Status -in 'Pass', 'Fail', 'Warning' })
    if (-not $known.Count) {
        $evidence = if ($Feature.presenceNote) { $Feature.presenceNote }
            elseif ($rows.Count) { 'The check that shows this could not decide it in this run.' }
            else { 'The check that shows this was not part of this run.' }
        return New-FeatureUse -Result 'Not verified' -Evidence $evidence -CheckId $ids
    }
    $passed = @($known | Where-Object Status -eq 'Pass').Count
    $missing = @($ids | Where-Object { -not (Get-FeatureCheckRow -Checks $Checks -CheckId $_) }).Count + $rows.Count - $known.Count
    $status = if ($passed -eq $known.Count -and -not $missing) { 'Pass' }
        elseif ($passed -or $known.Status -contains 'Warning') { 'Warning' }
        elseif ($missing) { 'Unknown' }
        else { 'Fail' }
    $evidence = if ($Text[$status]) { $Text[$status] } else { "$passed of $($rows.Count) checks that show this pass." }
    $result = @{ Pass = 'In use'; Warning = 'Partly set up'; Fail = 'Not in use'; Unknown = 'Not verified' }[$status]
    New-FeatureUse -Result $result -Evidence $evidence -CheckId $ids
}

function Get-ConditionalAccessUse {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][hashtable]$Checks, [Parameter(Mandatory)][hashtable]$Tables)
    $id = 'ENTRA-CA-003'
    $table = Get-FeatureTable -Tables $Tables -FileName '05-Conditional-Access.csv'
    if ($table.Read) {
        $on = @($table.Rows | Where-Object State -eq 'enabled').Count
        $reportOnly = @($table.Rows | Where-Object State -eq 'enabledForReportingButNotEnforced').Count
        $found = @{ CheckId = $id; Source = $table.FileName }
        if ($on) { return New-FeatureUse -Result 'In use' -Evidence "$on of $($table.Rows.Count) policies are on." @found }
        if ($reportOnly) { return New-FeatureUse -Result 'Partly set up' -Evidence "No policy is on. $reportOnly run in report-only mode." @found }
        if ($table.Complete) {
            $evidence = if ($table.Rows.Count) { "All $($table.Rows.Count) policies are off." } else { 'The tenant has no policy.' }
            return New-FeatureUse -Result 'Not in use' -Evidence $evidence @found
        }
    }
    $row = Get-FeatureFirstRow -Checks $Checks -CheckId $id
    if ($row.Status -eq 'Pass') { return New-FeatureUse -Result 'In use' -Evidence 'At least one policy is on.' -CheckId $id }
    if ($row.Status -in 'Warning', 'Fail') {
        # Zero policies on. The total says whether some are off or in report-only mode.
        $total = Get-FeatureFirstRow -Checks $Checks -CheckId 'ENTRA-CA-002'
        if ($total.CurrentValue -match '^[1-9]') {
            return New-FeatureUse -Result 'Partly set up' -Evidence 'Policies exist, but none is on.' -CheckId $id, 'ENTRA-CA-002'
        }
        return New-FeatureUse -Result 'Not in use' -Evidence 'No policy is on.' -CheckId $id
    }
    New-FeatureUse -Result 'Not verified' -Evidence 'Conditional Access policies were not collected.' -CheckId $id
}

function Get-MfaUse {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][hashtable]$Checks, [Parameter(Mandatory)][hashtable]$Tables)
    $all = Get-FeatureFirstRow -Checks $Checks -CheckId 'CA-MFA-ALL-001'
    $admins = Get-FeatureFirstRow -Checks $Checks -CheckId 'CA-MFA-ADMIN-001'
    $defaults = Get-FeatureFirstRow -Checks $Checks -CheckId 'ENTRA-SECDEFAULT-001'

    if ($all.Status -eq 'Pass') {
        return New-FeatureUse -Result 'In use' -Evidence 'A Conditional Access policy requires MFA for all users and apps.' -CheckId 'CA-MFA-ALL-001'
    }
    if ($defaults.Status -eq 'Pass' -or ($all.Status -eq 'Info' -and $all.CurrentValue -match 'Security Defaults')) {
        return New-FeatureUse -Result 'In use' -Evidence 'Security defaults require MFA.' -CheckId 'ENTRA-SECDEFAULT-001'
    }
    if ($all.Status -in 'Review', 'Warning') {
        return New-FeatureUse -Result 'Partly set up' -Evidence 'Conditional Access requires MFA for some users, apps or sign-ins, not for all of them.' -CheckId 'CA-MFA-ALL-001'
    }
    if ($all.Status -ne 'Fail') {
        return New-FeatureUse -Result 'Not verified' -Evidence 'The policies that require MFA were not collected.' -CheckId 'CA-MFA-ALL-001'
    }
    if ($admins.Status -in 'Pass', 'Review') {
        return New-FeatureUse -Result 'Partly set up' -Evidence 'Conditional Access requires MFA for administrators, not for all users.' -CheckId 'CA-MFA-ALL-001', 'CA-MFA-ADMIN-001'
    }

    # Both checks look for policies that reach all users or administrators. A policy for
    # chosen users, groups or risky sign-ins fails them, and still asks for MFA.
    $policies = Get-FeatureTable -Tables $Tables -FileName '05-Conditional-Access.csv'
    $asking = @(foreach ($policy in $policies.Rows) {
        if ($policy.State -ne 'enabled' -or -not $policy.PolicyDetails) { continue }
        $detail = $policy.PolicyDetails | ConvertFrom-Json -ErrorAction Ignore
        if ($detail.controls -contains 'mfa' -or $detail.strength) { $policy }
    }).Count
    if ($asking) {
        $counted = if ($asking -eq 1) { '1 policy asks' } else { "$asking policies ask" }
        return New-FeatureUse -Result 'Partly set up' -Evidence "$counted for MFA, but not every user and sign-in is covered." -CheckId 'CA-MFA-ALL-001', 'CA-MFA-ADMIN-001' -Source $policies.FileName
    }
    # Without the full list of policies, the checks only rule out the wide ones.
    $none = if ($policies.Complete) { 'no policy requires MFA' } else { 'no policy requires MFA for all users' }

    # Registered methods show whether people use MFA anyway, for example through
    # per-user MFA or another identity provider.
    $table = Get-FeatureTable -Tables $Tables -FileName '03-MFA-Report.csv'
    $accounts = @($table.Rows | Where-Object { $_.MfaScope -ne 'Excluded' -and $_.IsMfaRegistered -in 'True', 'False' })
    $registered = @($accounts | Where-Object IsMfaRegistered -eq 'True').Count
    $found = @{ CheckId = 'CA-MFA-ALL-001'; Source = $table.FileName }
    if ($registered) {
        return New-FeatureUse -Result 'Partly set up' -Evidence "$registered of $($accounts.Count) accounts have registered an MFA method, but $none." @found
    }
    if ($accounts.Count -and $table.Complete -and $policies.Complete) {
        return New-FeatureUse -Result 'Not in use' -Evidence "No policy requires MFA, and none of $($accounts.Count) accounts has registered a method." @found
    }
    $missing = if ($accounts.Count -and $table.Complete) { 'The other policies were' } else { 'MFA registration was' }
    New-FeatureUse -Result 'Not verified' -Evidence "$($none.Substring(0, 1).ToUpper())$($none.Substring(1)). $missing not collected, so some people could still use it." -CheckId 'CA-MFA-ALL-001'
}

function Get-PimUse {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][hashtable]$Checks, [Parameter(Mandatory)][hashtable]$Tables)
    $id = 'ENTRA-PIM-001'
    $row = Get-FeatureFirstRow -Checks $Checks -CheckId $id
    $table = Get-FeatureTable -Tables $Tables -FileName '04-Admin-Roles.csv'
    # Older runs have no AssignmentType column, so they cannot show eligibility.
    $assignments = @($table.Rows | Where-Object { $_.AssignmentType })
    $eligible = @($assignments | Where-Object AssignmentType -eq 'Eligible').Count
    $found = @{ CheckId = $id; Source = $table.FileName }
    if ($eligible) {
        $counted = if ($eligible -eq 1) { '1 role assignment is eligible' } else { "$eligible role assignments are eligible" }
        if ($row.Status -eq 'Fail') {
            return New-FeatureUse -Result 'Partly set up' -Evidence "$counted, but Global Administrators still hold the role permanently." @found
        }
        return New-FeatureUse -Result 'In use' -Evidence "$counted." @found
    }
    if ($row.Status -eq 'Pass' -and $row.CurrentValue -match 'PIM-eligible') {
        return New-FeatureUse -Result 'In use' -Evidence 'No Global Administrator holds the role permanently.' -CheckId $id
    }
    if ($assignments.Count -and $table.Complete) {
        return New-FeatureUse -Result 'Not in use' -Evidence "None of $($assignments.Count) role assignments is eligible. All are active." @found
    }
    New-FeatureUse -Result 'Not verified' -Evidence 'Eligible role assignments were not collected.' -CheckId $id
}

function Get-IdentityProtectionUse {
    # Risk policies are Conditional Access policies. Microsoft retired the separate ones
    # in ID Protection on 1 October 2026.
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][hashtable]$Checks, [Parameter(Mandatory)][hashtable]$Tables)
    $ids = 'CA-SIGNINRISK-001', 'CA-USERRISK-001'
    $names = @{ 'CA-SIGNINRISK-001' = 'Sign-in risk'; 'CA-USERRISK-001' = 'User risk' }
    $conditions = @{ 'CA-SIGNINRISK-001' = 'signInRisk'; 'CA-USERRISK-001' = 'userRisk' }
    # The checks count policies that are on. One in report-only mode shows in the file only.
    $reportOnly = @(foreach ($policy in (Get-FeatureTable -Tables $Tables -FileName '05-Conditional-Access.csv').Rows) {
        if ($policy.State -ne 'enabledForReportingButNotEnforced' -or -not $policy.PolicyDetails) { continue }
        $detail = $policy.PolicyDetails | ConvertFrom-Json -ErrorAction Ignore
        foreach ($id in $ids) { if (@($detail.($conditions[$id]) | Where-Object { $_ }).Count) { $id } }
    })
    $parts = [System.Collections.Generic.List[string]]::new()
    $states = foreach ($id in $ids) {
        $row = Get-FeatureFirstRow -Checks $Checks -CheckId $id
        $state = switch ($row.Status) {
            'Pass'    { 'covers everyone' }
            'Warning' { 'covers part of the tenant' }
            'Fail'    { if ($reportOnly -contains $id) { 'has a policy in report-only mode' } else { 'has no policy' } }
            default   { 'was not verified' }
        }
        $parts.Add("$($names[$id]) $state.")
        $state
    }
    $result = if (@($states -eq 'covers everyone').Count -eq $ids.Count) { 'In use' }
        elseif ($states | Where-Object { $_ -in 'covers everyone', 'covers part of the tenant', 'has a policy in report-only mode' }) { 'Partly set up' }
        elseif ($states -contains 'was not verified') { 'Not verified' }
        else { 'Not in use' }
    New-FeatureUse -Result $result -Evidence ($parts -join ' ') -CheckId $ids
}

function Get-RecentDeviceCount {
    # Devices that synced in the last 30 days, which is Intune's own default before it
    # calls a silent device noncompliant. $null when a date is missing or unreadable.
    [CmdletBinding()]
    [OutputType([int])]
    param([Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Device)
    $oldest = (Get-Date).AddDays(-30)
    $recent = 0
    foreach ($item in $Device) {
        $synced = [datetime]::MinValue
        # The file has the date format of the computer that ran the assessment.
        $read = [datetime]::TryParse($item.LastSyncDateTime, [cultureinfo]::CurrentCulture, 'None', [ref]$synced) -or
            [datetime]::TryParse($item.LastSyncDateTime, [cultureinfo]::InvariantCulture, 'None', [ref]$synced)
        if (-not $read) { return $null }
        if ($synced -ge $oldest) { $recent++ }
    }
    $recent
}

function Get-DefenderDeviceCount {
    # Secure Score names devices as "3/120 exposed device(s)" on each scid_* item. The
    # largest total is the fewest devices that report to Defender for Endpoint.
    [CmdletBinding()]
    [OutputType([int])]
    param([Parameter(Mandatory)][PSCustomObject]$Table)
    $totals = foreach ($row in $Table.Rows) {
        if ($row.ActionName -like 'scid_*' -and $row.ImplementationStatus -match '/(\d+) exposed device') { [int]$Matches[1] }
    }
    [int]($totals | Measure-Object -Maximum).Maximum
}

function Get-IntuneUse {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][hashtable]$Tables)
    $devices = Get-FeatureTable -Tables $Tables -FileName '13-Device-Summary.csv'
    $policies = Get-FeatureTable -Tables $Tables -FileName '14-Compliance-Policies.csv'
    $deviceText = if ($devices.Rows.Count -eq 1) { '1 device is enrolled' } else { "$($devices.Rows.Count) devices are enrolled" }
    $policyText = if ($policies.Rows.Count -eq 1) { '1 compliance policy exists' } else { "$($policies.Rows.Count) compliance policies exist" }
    if ($devices.Rows.Count) {
        $recent = Get-RecentDeviceCount -Device $devices.Rows
        if ($recent -eq 0) {
            return New-FeatureUse -Result 'Partly set up' -Evidence "$deviceText, but none synced in the last 30 days." -Source $devices.FileName
        }
        if ($null -ne $recent -and $recent -lt $devices.Rows.Count) {
            $deviceText = "$recent of $($devices.Rows.Count) enrolled devices synced in the last 30 days"
        }
        # Devices that report to Defender for Endpoint and that Intune does not manage
        $seen = Get-DefenderDeviceCount -Table (Get-FeatureTable -Tables $Tables -FileName '17-Improvement-Actions.csv')
        $more = if ($devices.Complete -and $seen -gt $devices.Rows.Count) {
            " Defender for Endpoint sees at least $seen devices, more than Intune manages."
        }
        # Policies that most devices fail are not doing their job yet
        $failing = @($devices.Rows | Where-Object ComplianceState -eq 'noncompliant').Count
        if ($failing * 2 -gt $devices.Rows.Count) {
            $failText = if ($devices.Rows.Count -eq 1) { '1 device is enrolled, and it is not compliant' }
                elseif ($failing -eq $devices.Rows.Count) { "$deviceText, but none of them is compliant" }
                else { "$deviceText, but $failing of $($devices.Rows.Count) are not compliant" }
            return New-FeatureUse -Result 'Partly set up' -Evidence "$failText.$more" -Source $devices.FileName
        }
        if ($policies.Rows.Count) { return New-FeatureUse -Result 'In use' -Evidence "$deviceText and $policyText.$more" -Source $devices.FileName }
        if ($policies.Complete) { return New-FeatureUse -Result 'Partly set up' -Evidence "$deviceText, but there is no compliance policy.$more" -Source $devices.FileName }
        return New-FeatureUse -Result 'In use' -Evidence "$deviceText. Compliance policies were not collected.$more" -Source $devices.FileName
    }
    if (-not $devices.Complete) { return New-FeatureUse -Result 'Not verified' -Evidence 'Enrolled devices were not collected.' }
    if ($policies.Rows.Count) { return New-FeatureUse -Result 'Partly set up' -Evidence "$policyText, but no device is enrolled." -Source $policies.FileName }
    New-FeatureUse -Result 'Not in use' -Evidence 'No device is enrolled.' -Source $devices.FileName
}

function Get-DefenderPolicyReach {
    # Who a policy covers, from the label its rows carry, such as
    # "Policy A; applies to 1 user(s), 6 domain(s)" (Get-DefenderPolicyLabel).
    # A recipient has to match every kind of condition, so one user and six domains
    # cover that user at most.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Label)
    if ($Label -like '*; assignment not verified') { return 'Unknown' }
    $scope = if ($Label -match '; applies to (?<scope>[^;]+)$') { $Matches.scope } else { '' }
    if ($scope -like '*user(s)*') { return 'Users' }
    if ($scope -like '*group(s)*') { return 'Groups' }
    'Wide'
}

function Get-DefenderPolicyUse {
    # Safe Links and Safe Attachments: one row per setting, named "Setting (policy)".
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][hashtable]$Checks, [Parameter(Mandatory)][string]$CheckId)
    $rows = @(Get-FeatureCheckRow -Checks $Checks -CheckId $CheckId)
    $preset = ''
    $custom = @{}
    $builtIn = $false
    $unassigned = $false
    foreach ($row in $rows) {
        if ($row.CurrentValue -match '^Managed by (?<tier>\w+) preset') { $preset = $Matches.tier; continue }
        if ($row.CurrentValue -like 'Not applied:*') { $unassigned = $true; continue }
        if ($row.Setting -notmatch '^(?<setting>[^(]+) \((?<policy>.+)\)$') { continue }
        $setting, $policy = $Matches.setting, $Matches.policy
        # Microsoft turns this policy on for every tenant with the license
        if ($policy -match '^Built-?In Protection') { $builtIn = $true; continue }
        if (-not $custom.ContainsKey($policy)) { $custom[$policy] = $true }
        if ($setting -eq 'Policy Enabled' -and $row.CurrentValue -eq 'False') { $custom[$policy] = $false }
    }
    $reach = @($custom.Keys | Where-Object { $custom[$_] } | ForEach-Object { Get-DefenderPolicyReach -Label $_ })
    $found = @{ CheckId = $CheckId }
    if ($preset) { return New-FeatureUse -Result 'In use' -Evidence "The $preset preset security policy is on. Who it covers was not checked." @found }
    if ($reach -contains 'Wide') { return New-FeatureUse -Result 'In use' -Evidence 'A custom policy applies to whole domains.' @found }
    if ($reach -contains 'Groups') { return New-FeatureUse -Result 'In use' -Evidence 'A custom policy applies to chosen groups. Who is in them was not checked.' @found }
    if ($reach -contains 'Users') {
        $rest = if ($builtIn) { " Everyone else has only Microsoft's built-in protection." } else { '' }
        return New-FeatureUse -Result 'Partly set up' -Evidence "A custom policy applies, but only to users chosen by name.$rest" @found
    }
    if ($reach -contains 'Unknown') { return New-FeatureUse -Result 'Not verified' -Evidence 'A custom policy exists, but who it applies to could not be read.' @found }
    if ($builtIn) { return New-FeatureUse -Result 'Partly set up' -Evidence "Only Microsoft's built-in protection applies. No preset or custom policy is on." @found }
    if ($unassigned -or $custom.Count) { return New-FeatureUse -Result 'Not in use' -Evidence 'Policies exist, but none is on for any recipient.' @found }
    if ($rows | Where-Object CurrentValue -eq 'None configured') { return New-FeatureUse -Result 'Not in use' -Evidence 'The tenant has no policy.' @found }
    New-FeatureUse -Result 'Not verified' -Evidence 'The policies were not collected.' @found
}

function Get-AntiPhishingUse {
    # Every tenant has a default anti-phishing policy. The licensed part is
    # impersonation protection, so only those three settings count.
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][hashtable]$Checks)
    $id = 'DEFENDER-ANTIPHISH-001'
    $policies = @{}
    foreach ($row in Get-FeatureCheckRow -Checks $Checks -CheckId $id) {
        if ($row.CurrentValue -match '^Managed by (?<tier>\w+) preset') {
            return New-FeatureUse -Result 'In use' -Evidence "The $($Matches.tier) preset security policy is on. Who it covers was not checked." -CheckId $id
        }
        if ($row.Setting -notmatch '^(Mailbox Intelligence|Targeted User|Targeted Domain) Protection \((?<policy>.+)\)$') { continue }
        $policy = $Matches.policy
        if (-not $policies.ContainsKey($policy)) { $policies[$policy] = 0 }
        if ($row.CurrentValue -eq 'True') { $policies[$policy]++ }
    }
    if (-not $policies.Count) { return New-FeatureUse -Result 'Not verified' -Evidence 'Impersonation protection settings were not collected.' -CheckId $id }
    $most = ($policies.Values | Measure-Object -Maximum).Maximum
    if ($most -eq 3) {
        $text = 'A policy protects users, domains and mailboxes against impersonation'
        $reach = @($policies.Keys | Where-Object { $policies[$_] -eq 3 } | ForEach-Object { Get-DefenderPolicyReach -Label $_ })
        if ($reach -contains 'Wide') { return New-FeatureUse -Result 'In use' -Evidence "$text." -CheckId $id }
        if ($reach -contains 'Groups') { return New-FeatureUse -Result 'In use' -Evidence "$text. It applies to chosen groups, and who is in them was not checked." -CheckId $id }
        if ($reach -contains 'Users') { return New-FeatureUse -Result 'Partly set up' -Evidence "$text, but only for users chosen by name." -CheckId $id }
        return New-FeatureUse -Result 'Not verified' -Evidence "$text, but who it applies to could not be read." -CheckId $id
    }
    if ($most) { return New-FeatureUse -Result 'Partly set up' -Evidence "Impersonation protection is partly on: $most of 3 settings." -CheckId $id }
    New-FeatureUse -Result 'Not in use' -Evidence 'Impersonation protection is off in every policy.' -CheckId $id
}

function Get-DefenderEndpointUse {
    # Secure Score lists device recommendations (scid_*) only for devices that report to
    # Defender for Endpoint. None can also mean that the tenant does not share them with
    # Secure Score, so none is not proof that the feature is unused.
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][hashtable]$Tables)
    $table = Get-FeatureTable -Tables $Tables -FileName '17-Improvement-Actions.csv'
    $rows = @($table.Rows | Where-Object ActionName -like 'scid_*')
    if ($rows.Count) {
        $devices = Get-DefenderDeviceCount -Table $table
        $evidence = if ($devices -eq 1) { '1 device reports to Defender for Endpoint.' }
            elseif ($devices) { "At least $devices devices report to Defender for Endpoint." }
            else { 'Secure Score has recommendations for onboarded devices.' }
        return New-FeatureUse -Result 'In use' -Evidence $evidence -Source $table.FileName
    }
    $evidence = if ($table.Rows.Count) { 'Secure Score lists no onboarded device. Check Assets > Devices in the Defender portal.' }
        else { 'Secure Score was not collected. Check Assets > Devices in the Defender portal.' }
    New-FeatureUse -Result 'Not verified' -Evidence $evidence
}

function Get-PurviewPolicyUse {
    # DLP and retention: the check's value is a count such as "0 of 1 enforcing, 1 in simulation".
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][hashtable]$Checks, [Parameter(Mandatory)][string]$CheckId, [Parameter(Mandatory)][string]$Name)
    $row = Get-FeatureFirstRow -Checks $Checks -CheckId $CheckId
    $summary = if ($row.CurrentValue -match '^\d+ of \d+ enforcing') { "$Name policies: $($row.CurrentValue)." } else { '' }
    $found = @{ CheckId = $CheckId }
    switch ($row.Status) {
        'Pass' { return New-FeatureUse -Result 'In use' -Evidence $(if ($summary) { $summary } else { "At least one $Name policy is enforced." }) @found }
        'Fail' {
            if ($row.CurrentValue -match '\d+ in simulation') { return New-FeatureUse -Result 'Partly set up' -Evidence $summary @found }
            return New-FeatureUse -Result 'Not in use' -Evidence $(if ($summary) { $summary } else { "The tenant has no $Name policy." }) @found
        }
    }
    New-FeatureUse -Result 'Not verified' -Evidence $(if ($row -and $summary) { $summary } else { "$Name policies were not collected." }) @found
}

function Get-FeatureUse {
    <#
    .SYNOPSIS
        Result and evidence for one feature of sku-feature-map.json.
    .PARAMETER Checks
        Check rows of this run, keyed by base check ID.
    .PARAMETER Tables
        Collected files of this run, keyed by file name. Each has Rows and Complete.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$FeatureId,
        [Parameter(Mandatory)]$Feature,
        [Parameter(Mandatory)][hashtable]$Checks,
        [Parameter(Mandatory)][hashtable]$Tables
    )
    switch ($FeatureId) {
        'conditional-access'             { return Get-ConditionalAccessUse -Checks $Checks -Tables $Tables }
        'mfa-enforcement'                { return Get-MfaUse -Checks $Checks -Tables $Tables }
        'privileged-identity-management' { return Get-PimUse -Checks $Checks -Tables $Tables }
        'identity-protection'            { return Get-IdentityProtectionUse -Checks $Checks -Tables $Tables }
        'device-management'              { return Get-IntuneUse -Tables $Tables }
        'defender-safe-attachments'      { return Get-DefenderPolicyUse -Checks $Checks -CheckId 'DEFENDER-SAFEATTACH-001' }
        'defender-safe-links'            { return Get-DefenderPolicyUse -Checks $Checks -CheckId 'DEFENDER-SAFELINKS-001' }
        'defender-antiphishing'          { return Get-AntiPhishingUse -Checks $Checks }
        'defender-endpoint'              { return Get-DefenderEndpointUse -Tables $Tables }
        'dlp-policies'                   { return Get-PurviewPolicyUse -Checks $Checks -CheckId 'COMPLIANCE-DLP-001' -Name 'DLP' }
        'data-retention'                 { return Get-PurviewPolicyUse -Checks $Checks -CheckId 'PURVIEW-RETENTION-001' -Name 'Retention' }
        'defender-cloud-apps' {
            $use = Get-PresenceCheckUse -Feature $Feature -Checks $Checks
            if ($use.Result -ne 'Not verified') { return $use }
            # Secure Score says whether the service is on, not whether anything uses it.
            $table = Get-FeatureTable -Tables $Tables -FileName '17-Improvement-Actions.csv'
            $service = ($table.Rows | Where-Object ActionName -eq 'mcas_mda_enabled' | Select-Object -First 1).ImplementationStatus
            if ($service -match '\bis:\s*false\b') {
                return New-FeatureUse -Result 'Not in use' -Evidence 'Secure Score shows that the service is off.' -CheckId 'DEFENDER-CLOUDAPPS-001' -Source $table.FileName
            }
            $where = 'Check Settings > Cloud apps > App connectors in the Defender portal.'
            if ($service -match '\bis:\s*true\b') {
                return New-FeatureUse -Result 'Not verified' -Evidence "The service is on, but Microsoft Graph does not show whether apps are connected. $where" -CheckId 'DEFENDER-CLOUDAPPS-001' -Source $table.FileName
            }
            $use.Evidence = "Microsoft Graph does not show whether apps are connected. $where"
            return $use
        }
        'customer-lockbox' {
            # The check gives Review instead of Fail when it did not find the license itself
            $row = Get-FeatureFirstRow -Checks $Checks -CheckId 'EXO-LOCKBOX-001'
            if ($row.CurrentValue -eq 'True') { return New-FeatureUse -Result 'In use' -Evidence 'Customer Lockbox is on.' -CheckId 'EXO-LOCKBOX-001' }
            if ($row.CurrentValue -eq 'False') { return New-FeatureUse -Result 'Not in use' -Evidence 'Customer Lockbox is off.' -CheckId 'EXO-LOCKBOX-001' }
            return New-FeatureUse -Result 'Not verified' -Evidence 'The Customer Lockbox setting was not collected.' -CheckId 'EXO-LOCKBOX-001'
        }
        'defender-priority-accounts' {
            $use = Get-PresenceCheckUse -Feature $Feature -Checks $Checks -Text @{
                Pass = 'The Strict preset security policy is on.'
                Fail = 'The Strict preset security policy is off or not set up. Whether accounts are tagged as priority was not collected.'
            }
            # The preset is half of this feature. Without the tags, a missing preset does not show that it is unused.
            if ($use.Result -eq 'Not in use') { $use.Result = 'Not verified' }
            return $use
        }
        'sensitivity-labels' {
            return Get-PresenceCheckUse -Feature $Feature -Checks $Checks -Text @{
                Pass = 'Sensitivity labels are published to users.'
                Fail = 'No policy publishes sensitivity labels.'
            }
        }
    }
    Get-PresenceCheckUse -Feature $Feature -Checks $Checks
}
