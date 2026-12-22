# Conditional Access overlap (#1315): does another enabled policy already apply
# the same or a stronger control to a person who is excluded from one policy?
#
# Every comparison errs toward "not covered": anything this file does not
# understand is treated as a difference, so a real gap is never explained away.

function Test-CaValueSetCovered {
    # True when $Outer matches everything $Inner matches. An empty or missing
    # condition matches everything; so does the wildcard ('All' / 'all').
    [CmdletBinding()]
    [OutputType([bool])]
    param([AllowNull()][object[]]$Outer, [AllowNull()][object[]]$Inner)
    $outerSet = @($Outer | Where-Object { $_ })
    $innerSet = @($Inner | Where-Object { $_ })
    if ($outerSet.Count -eq 0 -or $outerSet -contains 'All') { return $true }
    if ($innerSet.Count -eq 0 -or $innerSet -contains 'All') { return $false }
    return @($innerSet | Where-Object { $_ -notin $outerSet }).Count -eq 0
}

function Test-CaExclusionSetCovered {
    # True when everything $Outer leaves out is also left out by $Inner.
    [CmdletBinding()]
    [OutputType([bool])]
    param([AllowNull()][object[]]$Outer, [AllowNull()][object[]]$Inner)
    $innerSet = @($Inner | Where-Object { $_ })
    return @($Outer | Where-Object { $_ -and $_ -notin $innerSet }).Count -eq 0
}

function Test-CaConditionCovered {
    <#
    .SYNOPSIS
        Tells whether one policy's conditions match every sign-in another's match.
    .DESCRIPTION
        Compares everything except the users: apps, user actions, client apps,
        platforms, locations, risk levels, device filter and authentication flows.
    .PARAMETER Outer
        The policy that should be at least as wide.
    .PARAMETER Inner
        The policy whose scope must be covered.
    .EXAMPLE
        Test-CaConditionCovered -Outer $blockAll -Inner $blockOnePolicy
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][object]$Outer, [Parameter(Mandatory)][object]$Inner)
    $outerConditions = $Outer.conditions
    $innerConditions = $Inner.conditions
    $outerApps = $outerConditions.applications
    $innerApps = $innerConditions.applications

    # A policy targets apps, user actions or authentication contexts. Only the
    # same kind of target can cover it.
    foreach ($target in 'includeUserActions', 'includeAuthenticationContextClassReferences') {
        $outerTarget = @($outerApps.$target | Where-Object { $_ })
        $innerTarget = @($innerApps.$target | Where-Object { $_ })
        if ($outerTarget.Count -ne $innerTarget.Count) { return $false }
        if (@($innerTarget | Where-Object { $_ -notin $outerTarget }).Count -gt 0) { return $false }
    }
    $innerAppIds = @($innerApps.includeApplications | Where-Object { $_ })
    $outerAppIds = @($outerApps.includeApplications | Where-Object { $_ })
    if ($innerAppIds.Count -gt 0 -and ($outerAppIds.Count -eq 0 -or $outerAppIds -contains 'None')) { return $false }
    if (-not (Test-CaValueSetCovered -Outer $outerAppIds -Inner $innerAppIds)) { return $false }
    if (-not (Test-CaExclusionSetCovered -Outer $outerApps.excludeApplications -Inner $innerApps.excludeApplications)) { return $false }

    if (-not (Test-CaValueSetCovered -Outer $outerConditions.clientAppTypes -Inner $innerConditions.clientAppTypes)) { return $false }
    foreach ($risk in 'userRiskLevels', 'signInRiskLevels', 'servicePrincipalRiskLevels') {
        if (-not (Test-CaValueSetCovered -Outer $outerConditions.$risk -Inner $innerConditions.$risk)) { return $false }
    }
    # Flags values: Graph returns a list or one comma-separated string.
    $outerInsider = @("$($outerConditions.insiderRiskLevels)" -split '[, ]+' | Where-Object { $_ })
    $innerInsider = @("$($innerConditions.insiderRiskLevels)" -split '[, ]+' | Where-Object { $_ })
    if (-not (Test-CaValueSetCovered -Outer $outerInsider -Inner $innerInsider)) { return $false }
    $outerFlows = @("$($outerConditions.authenticationFlows.transferMethods)" -split '[, ]+' | Where-Object { $_ -and $_ -ne 'none' })
    $innerFlows = @("$($innerConditions.authenticationFlows.transferMethods)" -split '[, ]+' | Where-Object { $_ -and $_ -ne 'none' })
    if (-not (Test-CaValueSetCovered -Outer $outerFlows -Inner $innerFlows)) { return $false }

    foreach ($pair in @(@('platforms', 'includePlatforms', 'excludePlatforms'), @('locations', 'includeLocations', 'excludeLocations'))) {
        $outerPart = $outerConditions.($pair[0])
        $innerPart = $innerConditions.($pair[0])
        if (-not (Test-CaValueSetCovered -Outer $outerPart.($pair[1]) -Inner $innerPart.($pair[1]))) { return $false }
        if (-not (Test-CaExclusionSetCovered -Outer $outerPart.($pair[2]) -Inner $innerPart.($pair[2]))) { return $false }
    }

    # Filters and workload conditions are compared as a whole.
    foreach ($part in @(@($outerApps.applicationFilter, $innerApps.applicationFilter),
            @($outerConditions.devices.deviceFilter, $innerConditions.devices.deviceFilter),
            @($outerConditions.clientApplications, $innerConditions.clientApplications))) {
        if (-not $part[0]) { continue }
        if (-not $part[1]) { return $false }
        if (($part[0] | ConvertTo-Json -Depth 6 -Compress) -ne ($part[1] | ConvertTo-Json -Depth 6 -Compress)) { return $false }
    }
    return $true
}

function Test-CaControlCovered {
    <#
    .SYNOPSIS
        Tells whether one policy's control is at least as strict as another's.
    .PARAMETER Outer
        The policy that should be at least as strict.
    .PARAMETER Inner
        The policy whose control must be met.
    .EXAMPLE
        Test-CaControlCovered -Outer $block -Inner $requireMfa
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][object]$Outer, [Parameter(Mandatory)][object]$Inner)

    $outerControls = @($Outer.grantControls.builtInControls | Where-Object { $_ })
    if ($outerControls -contains 'block') { return $true }
    $innerControls = @($Inner.grantControls.builtInControls | Where-Object { $_ })
    if ($innerControls -contains 'block') { return $false }

    # Session controls (sign-in frequency and similar) must match exactly.
    if ($Inner.sessionControls) {
        if (-not $Outer.sessionControls) { return $false }
        if (($Inner.sessionControls | ConvertTo-Json -Depth 8 -Compress) -ne ($Outer.sessionControls | ConvertTo-Json -Depth 8 -Compress)) { return $false }
    }
    if (-not $Inner.grantControls) { return $true }
    if (-not $Outer.grantControls) { return $false }

    # One comparable list per policy. The built-in strengths all require MFA.
    $describe = {
        param($grant)
        foreach ($control in @($grant.builtInControls)) { if ($control) { [string]$control } }
        foreach ($id in @($grant.termsOfUse)) { if ($id) { "terms:$id" } }
        foreach ($id in @($grant.customAuthenticationFactors)) { if ($id) { "custom:$id" } }
        if ($grant.authenticationStrength) { "strength:$($grant.authenticationStrength.id)" }
    }
    $innerList = @(& $describe $Inner.grantControls)
    $outerList = @(& $describe $Outer.grantControls)
    if ($innerList.Count -eq 0 -or $outerList.Count -eq 0) { return $false }
    $mfaStrengths = 2..4 | ForEach-Object { 'strength:00000000-0000-0000-0000-{0:d12}' -f $_ }
    $satisfies = {
        param([string]$given, [string]$wanted)
        $given -eq $wanted -or ($wanted -eq 'mfa' -and $given -in $mfaStrengths)
    }
    $innerAll = $Inner.grantControls.operator -eq 'AND' -or $innerList.Count -eq 1
    $outerAll = $Outer.grantControls.operator -eq 'AND' -or $outerList.Count -eq 1

    # What each way through the outer policy guarantees must meet the inner one.
    $paths = [System.Collections.Generic.List[string[]]]::new()
    if ($outerAll) { $paths.Add($outerList) } else { foreach ($choice in $outerList) { $paths.Add(@($choice)) } }
    foreach ($path in $paths) {
        $met = @($innerList | Where-Object { $wanted = $_; @($path | Where-Object { & $satisfies $_ $wanted }).Count -gt 0 })
        if ($innerAll -and $met.Count -ne $innerList.Count) { return $false }
        if (-not $innerAll -and $met.Count -eq 0) { return $false }
    }
    return $true
}

function Find-CaCoveringPolicy {
    <#
    .SYNOPSIS
        Finds an enabled policy that covers someone excluded from another policy.
    .PARAMETER Policy
        The policy the person is excluded from.
    .PARAMETER AllPolicies
        Conditional Access policies as Graph returns them.
    .PARAMETER UserId
        Object ID of the excluded person.
    .PARAMETER RoleTemplateId
        Directory roles the person holds.
    .PARAMETER GroupId
        Groups the person belongs to. Leave out when they could not be read: a
        policy that depends on a group then does not count as cover.
    .OUTPUTS
        The covering policy, or nothing.
    .EXAMPLE
        Find-CaCoveringPolicy -Policy $p -AllPolicies $all -UserId $id -RoleTemplateId $roles
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Policy,
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$AllPolicies,
        [Parameter(Mandatory)][string]$UserId,
        [Parameter()][AllowEmptyCollection()][string[]]$RoleTemplateId = @(),
        [Parameter()][AllowNull()][AllowEmptyCollection()][string[]]$GroupId = $null
    )
    foreach ($candidate in $AllPolicies) {
        if (-not $candidate -or $candidate.state -ne 'enabled' -or $candidate.id -eq $Policy.id) { continue }
        $users = $candidate.conditions.users
        if (-not $users) { continue }
        $includedGroups = @($users.includeGroups | Where-Object { $_ })
        $excludedGroups = @($users.excludeGroups | Where-Object { $_ })
        $included = @($users.includeUsers) -contains 'All' -or @($users.includeUsers) -contains $UserId -or
            @($users.includeRoles | Where-Object { $_ -in $RoleTemplateId }).Count -gt 0 -or
            ($null -ne $GroupId -and @($includedGroups | Where-Object { $_ -in $GroupId }).Count -gt 0)
        if (-not $included) { continue }
        if (@($users.excludeUsers) -contains $UserId) { continue }
        if (@($users.excludeRoles | Where-Object { $_ -in $RoleTemplateId }).Count -gt 0) { continue }
        # Whether an administrator is a guest is not known here.
        if ($users.excludeGuestsOrExternalUsers -or @($users.excludeUsers) -contains 'GuestsOrExternalUsers') { continue }
        if ($excludedGroups.Count -gt 0 -and ($null -eq $GroupId -or @($excludedGroups | Where-Object { $_ -in $GroupId }).Count -gt 0)) { continue }
        if (-not (Test-CaConditionCovered -Outer $candidate -Inner $Policy)) { continue }
        if (-not (Test-CaControlCovered -Outer $candidate -Inner $Policy)) { continue }
        return $candidate
    }
}
