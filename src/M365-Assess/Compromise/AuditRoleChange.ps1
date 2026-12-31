# Role assignments in the directory audit log (IOC-ROLEADD-001, #1487).
# Dot-sourced by Get-CompromiseIndicators.ps1, which supplies the Get-Audit* helpers.
#
# One assignment through Privileged Identity Management (PIM) writes two useful events within
# seconds: a plain one by the application MS-PIM, and one by PIM that names the person who
# asked for it. They have different correlation IDs. An assignment outside PIM writes a plain
# event by that person and, a minute or so later, "Add member to role outside of PIM".
# Activating a role that someone is eligible for also writes a plain event by MS-PIM.

$roleActivity = @{
    Direct    = @('Add member to role', 'Add eligible member to role')
    Pim       = @(
        'Add member to role in PIM completed (permanent)'
        'Add member to role in PIM completed (timebound)'
        'Add eligible member to role in PIM completed (permanent)'
        'Add eligible member to role in PIM completed (timebound)'
    )
    Outside   = @('Add member to role outside of PIM (permanent)')
    Activated = @('Add member to role completed (PIM activation)')
}

function Get-AuditRoleChange {
    <#
    .SYNOPSIS
        Reads who got which role from a plain or a PIM audit event.
    .DESCRIPTION
        Returns $null for a PIM event about something other than a directory role: PIM uses the
        same activity names for groups and Azure resources. RoleNames is empty when the event
        does not name the role.
    .PARAMETER AuditEvent
        The directory audit event.
    .PARAMETER Kind
        Direct, Pim, Outside or Activated.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][object]$AuditEvent,
        [Parameter(Mandatory)][ValidateSet('Direct', 'Pim', 'Outside', 'Activated')][string]$Kind
    )

    $category = "$(Get-AuditValue -Item $AuditEvent -Name 'category')"
    if ($Kind -ne 'Direct' -and $category -and $category -ne 'RoleManagement') { return }

    $targets = @(Get-AuditValue -Item $AuditEvent -Name 'targetResources') | Where-Object { $null -ne $_ }
    $member = $targets | Where-Object { "$(Get-AuditValue -Item $_ -Name 'type')" -notin 'Role', 'Directory', 'Request', 'Other' } | Select-Object -First 1
    if ($Kind -eq 'Direct') {
        $names = @(Get-AuditModifiedValue -AuditEvent $AuditEvent -PropertyName 'Role.DisplayName')
        $templates = @(Get-AuditModifiedValue -AuditEvent $AuditEvent -PropertyName 'Role.TemplateId')
    }
    else {
        $names = @($targets | Where-Object { (Get-AuditValue -Item $_ -Name 'type') -eq 'Role' } | ForEach-Object { "$(Get-AuditValue -Item $_ -Name 'displayName')" })
        $templates = @(Get-AuditModifiedValue -AuditEvent $AuditEvent -PropertyName 'TemplateId')
    }
    # The plain events can still use the old name of a Global Administrator.
    $names = @($names | Where-Object { $_ } | ForEach-Object { if ($_ -eq 'Company Administrator') { 'Global Administrator' } else { $_ } } | Select-Object -Unique)
    $name = @('userPrincipalName', 'displayName', 'id' | ForEach-Object { "$(Get-AuditValue -Item $member -Name $_)" } | Where-Object { $_ }) | Select-Object -First 1

    [PSCustomObject]@{
        Event      = $AuditEvent
        Kind       = $Kind
        Activity   = "$(Get-AuditValue -Item $AuditEvent -Name 'activityDisplayName')"
        Eligible   = "$(Get-AuditValue -Item $AuditEvent -Name 'activityDisplayName')" -like 'Add eligible*'
        Time       = Get-AuditTime -AuditEvent $AuditEvent
        RoleNames  = $names
        # Both forms, because one side of a pair can lack the template ID.
        RoleKeys   = @($names) + @($templates) | Where-Object { $_ } | ForEach-Object { $_.ToLowerInvariant() }
        MemberName = "$name"
        MemberId   = "$(Get-AuditValue -Item $member -Name 'id')".ToLowerInvariant()
        ByPim      = (Get-AuditPrincipal -AuditEvent $AuditEvent).ActorApp -eq 'MS-PIM'
    }
}

function Select-AuditRoleChange {
    <#
    .SYNOPSIS
        Keeps one event per role assignment, and the one that names who asked for it.
    .DESCRIPTION
        Activations are dropped: the member already had the right to the role. Events are
        paired on member, role and time, because the plain event and the PIM event of one
        assignment share no ID.
    .PARAMETER AuditEvent
        Events with the activity names in $roleActivity.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param([Parameter(Mandatory)][AllowEmptyCollection()][object[]]$AuditEvent)

    $changes = @(foreach ($item in $AuditEvent) {
        $kind = 'Direct', 'Pim', 'Outside', 'Activated' | Where-Object { Test-AuditActivity -AuditEvent $item -Name $roleActivity[$_] } | Select-Object -First 1
        # PIM also logs assignments that failed or were refused.
        if (-not $kind -or ($kind -ne 'Direct' -and -not (Test-AuditSucceeded -AuditEvent $item))) { continue }
        Get-AuditRoleChange -AuditEvent $item -Kind $kind
    })
    $byMember = @{}
    foreach ($change in $changes) {
        if (-not $change.MemberId) { continue }
        if (-not $byMember.ContainsKey($change.MemberId)) { $byMember[$change.MemberId] = [System.Collections.Generic.List[object]]::new() }
        $byMember[$change.MemberId].Add($change)
    }
    foreach ($change in $changes) {
        if ($change.Kind -eq 'Activated') { continue }
        $betterKind = @(if ($change.Kind -eq 'Direct' -and $change.ByPim) { 'Pim', 'Activated' } elseif ($change.Kind -eq 'Outside') { 'Direct' } else { @() })
        $pair = if ($betterKind.Count -and $change.MemberId -and $change.Time) {
            $byMember[$change.MemberId] | Where-Object {
                $_.Kind -in $betterKind -and $_.Eligible -eq $change.Eligible -and $_.Time -and [math]::Abs(($_.Time - $change.Time).TotalMinutes) -le 10 -and
                @($_.RoleKeys | Where-Object { $_ -in $change.RoleKeys }).Count
            } | Select-Object -First 1
        }
        if (-not $pair) { $change }
    }
}

function Get-AuditRoleText {
    <#
    .SYNOPSIS
        Says in one line what a role assignment gives, and how it was made.
    .PARAMETER Change
        An object from Get-AuditRoleChange.
    .PARAMETER RoleName
        The names of the roles to mention.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][object]$Change, [Parameter(Mandatory)][string[]]$RoleName)

    $text = "$(if ($Change.Eligible) { 'Made eligible for' } else { 'Added to' }) privileged role: $($RoleName -join ', ')"
    if ($Change.Kind -eq 'Outside') { return "$text, permanently and outside PIM" }
    if ($Change.Kind -eq 'Direct') {
        if ($Change.ByPim) { $text += '. PIM wrote this, and the log does not show who asked for it' }
        return $text
    }
    if ($Change.Activity -like '*(permanent)') { return "$text, permanently, through PIM" }
    $end = @(Get-AuditValue -Item $Change.Event -Name 'additionalDetails') | Where-Object { $_ -and (Get-AuditValue -Item $_ -Name 'key') -eq 'ExpirationTime' } | Select-Object -First 1
    $endTime = ConvertTo-UtcDateTime -Value (Get-AuditValue -Item $end -Name 'value')
    "$text, $(if ($endTime) { "until $($endTime.ToString('yyyy-MM-dd'))" } else { 'for a limited time' }), through PIM"
}
