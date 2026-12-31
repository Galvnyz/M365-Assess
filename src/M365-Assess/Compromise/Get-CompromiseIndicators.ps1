<#
.SYNOPSIS
    Hunts a Microsoft 365 tenant for common indicators of compromise.
.DESCRIPTION
    Posture checks ask whether a tenant is configured safely. This collector
    asks a different question: are there artefacts that suggest an account or
    the tenant has already been compromised?

    Mailbox scope (Exchange Online; the message trace adds how much mail each
    outside address received):
      IOC-INBOXRULE-001  Inbox rules that forward or redirect mail to external domains
      IOC-INBOXRULE-002  Inbox rules that hide mail (delete or bury matching messages)
      IOC-FORWARD-001    Mailbox-level forwarding to an external address
      IOC-TRANSPORT-001  Transport rules that redirect or copy mail to external addresses

    Directory scope (Microsoft Graph directory audit log):
      IOC-CONSENT-001    Consent or permission grants for high-impact scopes
      IOC-SPCRED-001     Credentials added to applications or service principals
      IOC-ROLEADD-001    Members added to privileged directory roles
      IOC-APPOWNER-001   Owners added to applications or service principals
      IOC-FEDERATION-001 Domain authentication or federation settings changed
      IOC-CATAMPER-001   Conditional Access policies disabled, deleted or given new exclusions
      IOC-MFAMETHOD-001  Authentication methods registered by another principal or soon after an admin password reset
      IOC-PARTNER-001    Partner relationships or cross-tenant access and sync settings added or changed

    Identity Protection scope (Microsoft Graph, Entra ID P2):
      IOC-RISKYUSER-001  Users at risk or confirmed compromised
      IOC-RISKYSP-001    Service principals at risk or confirmed compromised
      IOC-RISKEVENT-001  High-risk and token-theft risk detections

    Audit log scope (Exchange Online unified audit log):
      IOC-AUDITOFF-001   Audit logging switched off or bypassed

    Every check reports through Add-IndicatorSetting, which only allows a
    clean result when the whole set was examined. A failed or partial query
    yields Unknown, never Pass. A clean result covers only what the check
    examines; it is not proof that the tenant is uncompromised.

    Requires: Exchange Online (View-Only Organization Management) for the mailbox scope;
    Graph AuditLog.Read.All and Directory.Read.All for the directory scope;
    Graph IdentityRiskyUser.Read.All, IdentityRiskyServicePrincipal.Read.All and
    IdentityRiskEvent.Read.All for the Identity Protection scope; Exchange Online
    View-Only Audit Logs (in the Compliance Management role group) for the audit log scope.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned to the pipeline.
.PARAMETER Scope
    Which part to run: Mailbox, Directory, IdentityRisk, AuditLog or All (default).
.PARAMETER LookbackDays
    How far back to read the directory audit log, risk detections and the
    unified audit log. Entra ID keeps directory audit logs for 7 days without a
    premium licence and 30 days with Entra ID P1 or P2, so the effective window
    for the directory scope is the smaller of this value and the retention period.
.EXAMPLE
    PS> .\Compromise\Get-CompromiseIndicators.ps1 -Scope Mailbox

    Checks every mailbox for external forwarding and suspicious inbox rules, and
    the organisation's transport rules for external redirects and copies.
.EXAMPLE
    PS> .\Compromise\Get-CompromiseIndicators.ps1 -Scope Directory -LookbackDays 14 -OutputPath '.\compromise.csv'

    Reviews 14 days of directory audit events and writes the findings to CSV.
.NOTES
    Author:  Daren9m
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath,

    [Parameter()]
    [ValidateSet('All', 'Mailbox', 'Directory', 'IdentityRisk', 'AuditLog')]
    [string]$Scope = 'All',

    [Parameter()]
    [ValidateRange(1, 90)]
    [int]$LookbackDays = 30
)

# Continue on errors: each check records its own coverage, so one failed
# query must not stop the others.
$ErrorActionPreference = 'Continue'

$_scriptDir = if ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path } else { $PSScriptRoot }
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\Invoke-SafeGraphRequest.ps1')
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\SecurityConfigHelper.ps1')
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\Get-CollectionCoverage.ps1')
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\PartnerAccess.ps1')
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\ExchangeActivity.ps1')
. (Join-Path -Path $_scriptDir -ChildPath 'AuditRoleChange.ps1')

$ctx = Initialize-SecurityConfig
$settings = $ctx.Settings

$maxStoredErrors = 20
$cleanResultNote = 'A clean result covers only what this check examines.'

# ------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------
function Get-ForwardDeliveryText {
    <#
    .SYNOPSIS
        Says whether Exchange delivered mail to the addresses a forward sends to.
    .DESCRIPTION
        Returns a sentence to add to an indicator, or '' when the message trace
        could not be read for one of the addresses.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$Address,

        [Parameter(Mandatory)]
        [object]$Trace
    )

    $wanted = @($Address | ForEach-Object { $_.ToLowerInvariant() } | Select-Object -Unique)
    $found = @($Trace.Rows | Where-Object { $_.Address -in $wanted })
    if ($found.Count -eq 0 -or @($found | Where-Object { -not $_.Complete }).Count -gt 0) { return '' }
    $delivered = ($found | Measure-Object -Property Delivered -Sum).Sum
    $blocked = ($found | Measure-Object -Property NotDelivered -Sum).Sum
    if ($delivered -gt 0) {
        $last = ($found | Measure-Object -Property LastDelivered -Maximum).Maximum
        return ". Exchange delivered $delivered message(s) there in the last 90 days, the latest on $($last.ToString('yyyy-MM-dd'))"
    }
    if ($blocked -gt 0) { return ". Exchange blocked or could not deliver all $blocked message(s) sent there in the last 90 days" }
    return '. No message was sent there in the last 90 days'
}

function Add-DeliveryDetail {
    <#
    .SYNOPSIS
        Adds to each indicator what Exchange delivered to its addresses.
    .DESCRIPTION
        One sentence for the reader, and the counts per address so that the report
        can add them up.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Traced,

        [Parameter(Mandatory)]
        [object]$Trace
    )

    foreach ($item in $Traced) {
        $item.Hit.Detail += Get-ForwardDeliveryText -Address $item.Address -Trace $Trace
        $wanted = @($item.Address | Where-Object { $_ } | ForEach-Object { $_.ToLowerInvariant() })
        $deliveries = @($Trace.Rows | Where-Object { $_.Address -in $wanted } | ForEach-Object {
                [PSCustomObject]@{
                    Address      = $_.Address
                    State        = if ($_.Complete) { 'Recorded' } else { 'Partial' }
                    Delivered    = $_.Delivered
                    NotDelivered = $_.NotDelivered
                    LastSeen     = if ($_.LastDelivered) { $_.LastDelivered.ToString('yyyy-MM-dd') } else { '' }
                    Days         = 90
                }
            })
        $item.Hit | Add-Member -NotePropertyMembers @{ Deliveries = $deliveries } -Force
    }
}

function Add-DestinationDetail {
    <#
    .SYNOPSIS
        Adds to each indicator what kind of place its mail goes to.
    .DESCRIPTION
        A personal mail service, a domain that also appears among the tenant's
        guests or connectors, a partner that administers the tenant, or none of
        these. The classification says who is likely to be on the other end. It
        does not change the indicator's status.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Traced,

        [Parameter()]
        [AllowNull()]
        [object]$Known
    )

    foreach ($item in $Traced) {
        $addresses = @($item.Address | Where-Object { $_ })
        if ($addresses.Count -eq 0) {
            # Keeps the report from reading a recipient's name as an address.
            $item.Hit | Add-Member -NotePropertyMembers ([ordered]@{ Destination = ''; Addresses = '' }) -Force
            continue
        }
        $groups = @{}
        foreach ($address in $addresses) {
            $type = Get-MailDestinationType -Address $address -KnownDomain $Known.Domains
            if (-not $groups.ContainsKey($type)) { $groups[$type] = [System.Collections.Generic.List[string]]::new() }
            $groups[$type].Add($address)
        }
        $name = { param($list) if ($groups.Count -gt 1) { ": $($list -join ', ')" } else { '' } }
        if ($groups['Personal mail']) { $item.Hit.Detail += ". Personal mail service$(& $name $groups['Personal mail'])" }
        if ($groups['Known domain']) {
            foreach ($relationship in @($groups['Known domain'] | Group-Object -Property { if ($Known.Partners) { $Known.Partners[($_ -split '@')[-1].ToLowerInvariant()] } })) {
                $list = @($relationship.Group)
                $shown = if ($groups.Count -gt 1 -or $list.Count -lt $groups['Known domain'].Count) { ": $($list -join ', ')" } else { '' }
                if ($relationship.Name) {
                    $item.Hit.Detail += ". Domain of a partner that administers this tenant through $($relationship.Name)$shown"
                    continue
                }
                $seen = @($list | ForEach-Object { $Known.Domains[($_ -split '@')[-1].ToLowerInvariant()] } | Select-Object -Unique) -join ', '
                $item.Hit.Detail += ". Domain also seen among $seen$shown"
            }
        }
        # "Not seen" is only true when every source was read.
        if ($groups['Other'] -and $Known -and $Known.Errors.Count -eq 0) {
            $where = if ($null -ne $Known.Partners) { 'guests, connectors or the partners that hold admin roles here' } else { 'guests or connectors' }
            $item.Hit.Detail += ". Domain not seen among $where$(& $name $groups['Other'])"
        }
        $destination = if ($groups['Personal mail']) { 'Personal mail' } elseif ($groups['Other']) { 'Other' } else { 'Known domain' }
        $item.Hit | Add-Member -NotePropertyMembers ([ordered]@{ Destination = $destination; Addresses = $addresses -join '; ' }) -Force
    }
}

function Get-AuditValue {
    <#
    .SYNOPSIS
        Reads a key from a Graph response item (hashtable or object).
    #>
    [CmdletBinding()]
    param(
        [Parameter()]
        [AllowNull()]
        [object]$Item,

        [Parameter(Mandatory)]
        [string]$Name
    )

    if ($null -eq $Item) { return $null }
    if ($Item -is [System.Collections.IDictionary]) { return $Item[$Name] }
    $property = $Item.PSObject.Properties[$Name]
    if ($property) { return $property.Value }
    return $null
}

function Get-AuditModifiedValue {
    <#
    .SYNOPSIS
        Returns the new values of modified properties on an audit event.
    .PARAMETER PropertyName
        When supplied, only properties with this display name are returned.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [object]$AuditEvent,

        [Parameter()]
        [string]$PropertyName
    )

    $values = foreach ($target in @(Get-AuditValue -Item $AuditEvent -Name 'targetResources')) {
        foreach ($modified in @(Get-AuditValue -Item $target -Name 'modifiedProperties')) {
            if ($null -eq $modified) { continue }
            if ($PropertyName -and (Get-AuditValue -Item $modified -Name 'displayName') -ne $PropertyName) { continue }
            $newValue = Get-AuditValue -Item $modified -Name 'newValue'
            if ($newValue) { "$newValue".Trim('"') }
        }
    }
    return @($values)
}

function Get-AuditAddedScope {
    <#
    .SYNOPSIS
        Returns the permissions an audit event added, matched against a pattern.
    .DESCRIPTION
        A grant's newValue holds every scope on the grant after the change, not
        only the new ones, and "Consent to application" writes the before and
        after state into one value ("[old] => [new]"). Scopes present before
        the change are subtracted, so a re-consent does not report scopes that
        were already granted.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [object]$AuditEvent,

        [Parameter(Mandatory)]
        [string]$Pattern
    )

    $before = [System.Collections.Generic.List[string]]::new()
    $after = [System.Collections.Generic.List[string]]::new()
    foreach ($target in @(Get-AuditValue -Item $AuditEvent -Name 'targetResources')) {
        foreach ($modified in @(Get-AuditValue -Item $target -Name 'modifiedProperties')) {
            if ($null -eq $modified) { continue }
            $newText = "$(Get-AuditValue -Item $modified -Name 'newValue')"
            $oldText = "$(Get-AuditValue -Item $modified -Name 'oldValue')"
            $arrow = $newText.IndexOf('=>')
            if ($arrow -ge 0) {
                $oldText = "$oldText $($newText.Substring(0, $arrow))"
                $newText = $newText.Substring($arrow + 2)
            }
            foreach ($match in [regex]::Matches($oldText, $Pattern)) { $before.Add($match.Value) }
            foreach ($match in [regex]::Matches($newText, $Pattern)) { $after.Add($match.Value) }
        }
    }
    return @($after | Select-Object -Unique | Where-Object { $_ -notin $before })
}

function ConvertTo-AuditIndicator {
    <#
    .SYNOPSIS
        Shapes a directory audit event into an indicator event row.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [object]$AuditEvent,

        [Parameter(Mandatory)]
        [string]$Detail,

        [Parameter()]
        [string]$TargetText
    )

    $initiatedBy = Get-AuditValue -Item $AuditEvent -Name 'initiatedBy'
    $user = Get-AuditValue -Item $initiatedBy -Name 'user'
    $app = Get-AuditValue -Item $initiatedBy -Name 'app'
    $actor = Get-AuditValue -Item $user -Name 'userPrincipalName'
    if (-not $actor) { $actor = Get-AuditValue -Item $app -Name 'displayName' }
    if (-not $actor) { $actor = 'unknown' }

    $targets = @(Get-AuditValue -Item $AuditEvent -Name 'targetResources') | Where-Object { $null -ne $_ }
    $targetNames = foreach ($target in $targets) {
        $name = Get-AuditValue -Item $target -Name 'userPrincipalName'
        if (-not $name) { $name = Get-AuditValue -Item $target -Name 'displayName' }
        if (-not $name) { $name = Get-AuditValue -Item $target -Name 'id' }
        if ($name) { "$name" }
    }

    [PSCustomObject][ordered]@{
        Time      = ConvertTo-IndicatorTime -Value (Get-AuditValue -Item $AuditEvent -Name 'activityDateTime')
        Actor     = "$actor"
        Target    = if ($TargetText) { $TargetText } else { (@($targetNames | Select-Object -Unique) -join ', ') }
        Detail    = $Detail
        IpAddress = "$(Get-AuditValue -Item $user -Name 'ipAddress')"
        Activity  = "$(Get-AuditValue -Item $AuditEvent -Name 'activityDisplayName')"
        Result    = "$(Get-AuditValue -Item $AuditEvent -Name 'result')"
    }
}

function Get-AuditGrantedApp {
    <#
    .SYNOPSIS
        Names the application that a consent or permission grant event is about.
    .DESCRIPTION
        "Consent to application" targets the application itself. The two grant
        events list the API first (for example Microsoft Graph) and the
        application only as an ID, so its name is read from the modified
        properties or looked up. Name is '' when it is not known.
    .PARAMETER Cache
        Hashtable that keeps the names already looked up.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [object]$AuditEvent,

        [Parameter()]
        [bool]$IsConsent,

        [Parameter(Mandatory)]
        [hashtable]$Cache
    )

    $targets = @(Get-AuditValue -Item $AuditEvent -Name 'targetResources' | Where-Object { $null -ne $_ })
    if ($IsConsent) {
        $first = $targets | Select-Object -First 1
        return [PSCustomObject]@{ Id = "$(Get-AuditValue -Item $first -Name 'id')"; Name = "$(Get-AuditValue -Item $first -Name 'displayName')" }
    }

    $guidPattern = '^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$'
    $readProperty = { param($property) "$(@(Get-AuditModifiedValue -AuditEvent $AuditEvent -PropertyName $property) | Where-Object { $_ } | Select-Object -First 1)".Trim() }
    $id = & $readProperty 'ServicePrincipal.ObjectID'
    # A display name is sometimes recorded as the list of service principal names, which starts with the app ID.
    $name = & $readProperty 'ServicePrincipal.DisplayName'
    if (($name -split ',')[0].Trim() -match $guidPattern) { $name = '' }
    $entry = if ($id) { $targets | Where-Object { "$(Get-AuditValue -Item $_ -Name 'id')" -eq $id } | Select-Object -First 1 }
    else { $targets | Select-Object -Skip 1 | Where-Object { "$(Get-AuditValue -Item $_ -Name 'type')" -in @('ServicePrincipal', '') } | Select-Object -First 1 }
    if (-not $id) { $id = "$(Get-AuditValue -Item $entry -Name 'id')" }
    if (-not $name) { $name = "$(Get-AuditValue -Item $entry -Name 'displayName')" }

    if (-not $name -and $id -match $guidPattern) {
        if (-not $Cache.ContainsKey($id)) {
            $Cache[$id] = ''
            try { $Cache[$id] = [string](Invoke-SafeGraphRequest -Method GET -Uri "/v1.0/servicePrincipals/$($id)?`$select=displayName" -ErrorAction Stop)['displayName'] }
            catch { Write-Verbose "Could not name service principal ${id}: $($_.Exception.Message)" }
        }
        $name = $Cache[$id]
        if (-not $name) { $name = "service principal $id" }
    }
    return [PSCustomObject]@{ Id = $id; Name = $name }
}

function Get-AuditOwnerChange {
    <#
    .SYNOPSIS
        Names the new owner and the owned object of an "Add owner to ..." event.
    .DESCRIPTION
        The owned application or service principal often has no display name
        on its target entry; Entra records it in the modified properties
        (Application.DisplayName / ServicePrincipal.DisplayName) instead, so
        those are read first. An owner can be a user or a service principal.
        SelfAdded is true when the initiating account is the new owner.
    .PARAMETER Kind
        'application' or 'service principal'.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [object]$AuditEvent,

        [Parameter(Mandatory)]
        [string]$Kind
    )

    # A service principal display name is sometimes recorded as its list of
    # service principal names ("<appId>,api://..."); show the app ID instead.
    $readable = {
        param($text)
        $text = "$text".Trim()
        if ($text -match '^([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\s*(,|$)') { return "app ID $($Matches[1])" }
        return $text
    }

    $prefix = if ($Kind -eq 'service principal') { 'ServicePrincipal' } else { 'Application' }
    $objectName = @(Get-AuditModifiedValue -AuditEvent $AuditEvent -PropertyName "$prefix.DisplayName") | Where-Object { $_ } | Select-Object -First 1
    $objectId = "$(@(Get-AuditModifiedValue -AuditEvent $AuditEvent -PropertyName "$prefix.ObjectID") | Where-Object { $_ } | Select-Object -First 1)".ToLowerInvariant()

    $owner = $null
    $others = [System.Collections.Generic.List[object]]::new()
    foreach ($target in @(Get-AuditValue -Item $AuditEvent -Name 'targetResources') | Where-Object { $null -ne $_ }) {
        $entry = [PSCustomObject]@{
            Type = "$(Get-AuditValue -Item $target -Name 'type')"
            Upn  = "$(Get-AuditValue -Item $target -Name 'userPrincipalName')"
            Name = "$(Get-AuditValue -Item $target -Name 'displayName')"
            Id   = "$(Get-AuditValue -Item $target -Name 'id')".ToLowerInvariant()
        }
        if (-not $owner -and ($entry.Upn -or $entry.Type -eq 'User')) { $owner = $entry } else { $others.Add($entry) }
    }
    if (-not $owner) {
        # Entra lists the new owner before the object it now owns.
        $owner = if ($objectId) { $others | Where-Object { $_.Id -and $_.Id -ne $objectId } | Select-Object -First 1 }
                 elseif ($others.Count -gt 1) { $others[0] }
        if ($owner) { [void]$others.Remove($owner) }
    }
    if (-not $objectName) {
        $object = if ($objectId) { $others | Where-Object { $_.Id -eq $objectId } | Select-Object -First 1 } else { $others | Select-Object -First 1 }
        if (-not $object) { $object = $others | Select-Object -First 1 }
        if ($object) { $objectName = if ($object.Name) { & $readable $object.Name } elseif ($objectId) { $objectId } else { $object.Id } }
        elseif ($objectId) { $objectName = $objectId }
    }

    $ownerName = ''
    if ($owner) {
        $ownerName = if ($owner.Upn) { $owner.Upn }
                     elseif ($owner.Name) { & $readable $owner.Name }
                     else { $owner.Id }
        if ($owner.Type -eq 'ServicePrincipal' -and $ownerName -notmatch '^app ID ') { $ownerName = "service principal '$ownerName'" }
        elseif ($owner.Type -eq 'ServicePrincipal') { $ownerName = "the service principal for $ownerName" }
    }

    $initiatedBy = Get-AuditValue -Item $AuditEvent -Name 'initiatedBy'
    $actorUser = Get-AuditValue -Item $initiatedBy -Name 'user'
    $actorApp = Get-AuditValue -Item $initiatedBy -Name 'app'
    $actorIds = @(
        "$(Get-AuditValue -Item $actorUser -Name 'id')"
        "$(Get-AuditValue -Item $actorApp -Name 'servicePrincipalId')"
    ) | Where-Object { $_ } | ForEach-Object { $_.ToLowerInvariant() }
    $actorUpn = "$(Get-AuditValue -Item $actorUser -Name 'userPrincipalName')"
    $actorAppName = "$(Get-AuditValue -Item $actorApp -Name 'displayName')"
    $selfAdded = [bool]($owner -and (
            ($owner.Id -and $owner.Id -in $actorIds) -or
            ($owner.Upn -and $actorUpn -and $owner.Upn -eq $actorUpn) -or
            ($owner.Type -eq 'ServicePrincipal' -and $owner.Name -and $actorAppName -and $owner.Name -eq $actorAppName)))

    [PSCustomObject]@{
        OwnerName  = $ownerName
        ObjectName = "$objectName"
        SelfAdded  = $selfAdded
    }
}

function Get-DirectoryAuditEvent {
    <#
    .SYNOPSIS
        Reads directory audit events for a list of activity names or categories.
    .DESCRIPTION
        One filtered query per activity name keeps each result set small enough
        to page completely. Low-volume categories (Policy, cross-tenant
        settings) can be read whole with -Category, so activity names whose
        casing varies between tenants are matched by the caller instead of by
        an exact server-side filter. Returns the events together with coverage,
        so the caller can tell "no events" from "query failed".
    .PARAMETER ActivityName
        Activity display names, one query each.
    .PARAMETER Category
        Audit categories, one query each, returning every event in the category.
    .PARAMETER Since
        ISO 8601 UTC start of the window.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter()]
        [string[]]$ActivityName = @(),

        [Parameter()]
        [string[]]$Category = @(),

        [Parameter(Mandatory)]
        [string]$Since
    )

    $queries = @(
        foreach ($name in $ActivityName) { [PSCustomObject]@{ Label = $name; Filter = "activityDisplayName eq '$name'" } }
        foreach ($categoryName in $Category) { [PSCustomObject]@{ Label = "category $categoryName"; Filter = "category eq '$categoryName'" } }
    )

    $events = [System.Collections.Generic.List[object]]::new()
    $errors = [System.Collections.Generic.List[string]]::new()
    $succeeded = 0
    foreach ($query in $queries) {
        $filter = "activityDateTime ge $Since and $($query.Filter)"
        $uri = '/v1.0/auditLogs/directoryAudits?$filter=' + [uri]::EscapeDataString($filter) + '&$top=500'
        try {
            # Warnings are left on the stream: the orchestrator uses them to
            # mark the collector Partial.
            $response = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri $uri -MaxPages 200 -ErrorAction Stop
            foreach ($item in @($response['value'])) {
                if ($null -ne $item) { $events.Add($item) }
            }
            $succeeded++
        }
        catch {
            $errors.Add("Audit query for '$($query.Label)' failed: $($_.Exception.Message)")
        }
    }

    [PSCustomObject]@{
        Events   = $events
        Coverage = New-CollectionCoverage -Scope 'audit queries' -Total $queries.Count -Examined $succeeded -Errors $errors
    }
}

function Test-AuditActivity {
    <#
    .SYNOPSIS
        Returns $true when an audit event's activity name is in a list.
    .DESCRIPTION
        Case-insensitive, and treats en and em dashes as hyphens, because the
        same activity is spelled differently across tenants and API versions.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [object]$AuditEvent,

        [Parameter(Mandatory)]
        [string[]]$Name
    )

    $normalise = { param($text) ("$text" -replace '[\u2013\u2014]', '-').Trim().ToLowerInvariant() }
    $activity = & $normalise (Get-AuditValue -Item $AuditEvent -Name 'activityDisplayName')
    foreach ($candidate in $Name) {
        if ($activity -eq (& $normalise $candidate)) { return $true }
    }
    return $false
}

function Test-AuditSucceeded {
    <#
    .SYNOPSIS
        Returns $false only for audit events recorded as failed.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [object]$AuditEvent
    )

    $result = "$(Get-AuditValue -Item $AuditEvent -Name 'result')"
    return (-not $result -or $result -eq 'success')
}

function Get-AuditTime {
    <#
    .SYNOPSIS
        Returns an audit event's activityDateTime as a UTC DateTime, or $null.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object]$AuditEvent
    )

    return ConvertTo-UtcDateTime -Value (Get-AuditValue -Item $AuditEvent -Name 'activityDateTime')
}

function ConvertTo-UtcDateTime {
    <#
    .SYNOPSIS
        Converts a service timestamp to a UTC DateTime, or $null.
    .DESCRIPTION
        Graph, Identity Protection and unified audit log timestamps are UTC.
        A DateTime without a kind (what ConvertFrom-Json gives for an ISO
        string with no zone) is treated as UTC rather than shifted as if it
        were local time.
    #>
    [CmdletBinding()]
    param(
        [Parameter()]
        [AllowNull()]
        [object]$Value
    )

    if ($null -eq $Value) { return $null }
    if ($Value -is [datetimeoffset]) { return $Value.UtcDateTime }
    if ($Value -is [datetime]) {
        if ($Value.Kind -eq [System.DateTimeKind]::Unspecified) { return [datetime]::SpecifyKind($Value, [System.DateTimeKind]::Utc) }
        return $Value.ToUniversalTime()
    }
    $text = "$Value".Trim()
    if (-not $text) { return $null }
    $parsed = [datetime]::MinValue
    $styles = [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal
    if ([datetime]::TryParse($text, [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$parsed)) { return $parsed }
    return $null
}

function ConvertTo-IndicatorTime {
    <#
    .SYNOPSIS
        Formats a service timestamp as ISO 8601 UTC (yyyy-MM-ddTHH:mm:ssZ).
    .DESCRIPTION
        Indicator times are shown to people in other time zones and read by
        the report, so they carry an explicit zone instead of the culture's
        date format. Returns '' when the value is empty or unreadable.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter()]
        [AllowNull()]
        [object]$Value
    )

    $utc = ConvertTo-UtcDateTime -Value $Value
    if ($null -eq $utc) { return '' }
    return $utc.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
}

function Get-AuditPrincipal {
    <#
    .SYNOPSIS
        Returns the initiating user and the first target of an audit event.
    .DESCRIPTION
        Names are lower-cased user principal names where present, otherwise
        object ids, so actor and target can be compared.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [object]$AuditEvent
    )

    $initiatedBy = Get-AuditValue -Item $AuditEvent -Name 'initiatedBy'
    $user = Get-AuditValue -Item $initiatedBy -Name 'user'
    $app = Get-AuditValue -Item $initiatedBy -Name 'app'
    $target = @(Get-AuditValue -Item $AuditEvent -Name 'targetResources') | Where-Object { $null -ne $_ } | Select-Object -First 1
    $principal = [PSCustomObject]@{
        ActorUpn   = "$(Get-AuditValue -Item $user -Name 'userPrincipalName')".ToLowerInvariant()
        ActorId    = "$(Get-AuditValue -Item $user -Name 'id')".ToLowerInvariant()
        ActorApp   = "$(Get-AuditValue -Item $app -Name 'displayName')"
        ActorAppId = "$(Get-AuditValue -Item $app -Name 'servicePrincipalId')".ToLowerInvariant()
        ActorKey   = ''
        ActorLabel = ''
        TargetUpn  = "$(Get-AuditValue -Item $target -Name 'userPrincipalName')".ToLowerInvariant()
        TargetId   = "$(Get-AuditValue -Item $target -Name 'id')".ToLowerInvariant()
    }
    # One comparable key and one readable name for whoever started the event:
    # a user, or an application when no user was involved.
    $principal.ActorKey = @($principal.ActorUpn, $principal.ActorId, $principal.ActorAppId, $principal.ActorApp.ToLowerInvariant()) |
        Where-Object { $_ } | Select-Object -First 1
    $principal.ActorLabel = if ($principal.ActorUpn) { $principal.ActorUpn }
    elseif ($principal.ActorId) { $principal.ActorId }
    elseif ($principal.ActorApp) { "the application '$($principal.ActorApp)'" }
    elseif ($principal.ActorAppId) { "the application $($principal.ActorAppId)" }
    else { 'an account the audit log does not name' }
    if ($null -eq $principal.ActorKey) { $principal.ActorKey = '' }
    return $principal
}

function ConvertFrom-AuditJson {
    <#
    .SYNOPSIS
        Parses a modified-property value that holds JSON, or returns $null.
    .DESCRIPTION
        Audit values are sometimes JSON text and sometimes JSON text wrapped in
        a JSON string, so a string result is parsed a second time.
    #>
    [CmdletBinding()]
    param(
        [Parameter()]
        [AllowNull()]
        [AllowEmptyString()]
        [string]$Text
    )

    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $value = $Text
    for ($attempt = 0; $attempt -lt 2; $attempt++) {
        try { $value = $value | ConvertFrom-Json -AsHashtable -Depth 32 -ErrorAction Stop }
        catch { return $null }
        if ($value -isnot [string]) { return $value }
    }
    return $null
}

function Get-ConditionalAccessChange {
    <#
    .SYNOPSIS
        Describes the tampering-relevant parts of a Conditional Access update.
    .DESCRIPTION
        Compares the policy before and after the change. Returns one line per
        finding: the policy was switched off or to report-only, or users,
        groups, roles, applications, locations or platforms were added to an
        exclude list. Returns an empty list when neither happened, and $null
        when the change could not be read from the event.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object]$AuditEvent
    )

    $before = $null
    $after = $null
    foreach ($target in @(Get-AuditValue -Item $AuditEvent -Name 'targetResources')) {
        foreach ($modified in @(Get-AuditValue -Item $target -Name 'modifiedProperties')) {
            if ($null -eq $modified) { continue }
            $candidate = ConvertFrom-AuditJson -Text "$(Get-AuditValue -Item $modified -Name 'newValue')"
            if ($candidate -is [System.Collections.IDictionary] -and ($candidate.Keys | Where-Object { $_ -match '^(conditions|state)$' })) {
                $after = $candidate
                $before = ConvertFrom-AuditJson -Text "$(Get-AuditValue -Item $modified -Name 'oldValue')"
                break
            }
        }
        if ($after) { break }
    }
    if ($null -eq $after) { return $null }

    $getState = {
        param($policy)
        if ($policy -isnot [System.Collections.IDictionary]) { return '' }
        $key = @($policy.Keys | Where-Object { $_ -match '^state$' }) | Select-Object -First 1
        if ($key) { "$($policy[$key])" } else { '' }
    }
    $getExclusions = {
        param($node, $path)
        $found = [System.Collections.Generic.List[string]]::new()
        if ($node -is [System.Collections.IDictionary]) {
            foreach ($key in $node.Keys) {
                $value = $node[$key]
                if ("$key" -match '^exclude') {
                    foreach ($item in @($value)) {
                        if ($null -ne $item -and "$item" -ne '') { $found.Add("${key}: $item") }
                    }
                }
                elseif ($value -is [System.Collections.IDictionary] -or $value -is [System.Collections.IList]) {
                    foreach ($entry in (& $getExclusions $value "$path/$key")) { $found.Add($entry) }
                }
            }
        }
        elseif ($node -is [System.Collections.IList]) {
            foreach ($item in $node) {
                foreach ($entry in (& $getExclusions $item $path)) { $found.Add($entry) }
            }
        }
        return $found.ToArray()
    }

    $changes = [System.Collections.Generic.List[string]]::new()
    $oldState = & $getState $before
    $newState = & $getState $after
    if ($oldState -eq 'enabled' -and $newState -eq 'disabled') { $changes.Add('policy turned off') }
    elseif ($oldState -eq 'enabled' -and $newState -eq 'enabledForReportingButNotEnforced') { $changes.Add('policy switched to report-only') }

    if ($before -is [System.Collections.IDictionary]) {
        $oldExclusions = @(& $getExclusions $before '')
        $added = @(& $getExclusions $after '' | Where-Object { $oldExclusions -notcontains $_ } | Select-Object -Unique)
        if ($added.Count -gt 0) {
            $shown = @($added | Select-Object -First 5) -join '; '
            if ($added.Count -gt 5) { $shown += " (+$($added.Count - 5) more)" }
            $changes.Add("exclusions added: $shown")
        }
    }
    return , $changes
}

# ==================================================================
# MAILBOX SCOPE
# ==================================================================
if ($Scope -in @('All', 'Mailbox')) {
    $setupErrors = [System.Collections.Generic.List[string]]::new()
    $acceptedDomains = @()
    $mailboxes = @()

    try {
        $acceptedDomains = @(
            Invoke-ExoWithRetry -ScriptBlock { Get-AcceptedDomain -ErrorAction Stop } |
                ForEach-Object { "$($_.DomainName)".ToLowerInvariant() } |
                Where-Object { $_ }
        )
        if ($acceptedDomains.Count -eq 0) { throw 'No accepted domains were returned.' }
    }
    catch {
        $setupErrors.Add("Could not read accepted domains, so external targets cannot be identified: $($_.Exception.Message)")
    }

    if ($setupErrors.Count -eq 0) {
        try {
            $mailboxes = @(Invoke-ExoWithRetry -ScriptBlock {
                    Get-EXOMailbox -ResultSize Unlimited -Properties ForwardingSmtpAddress, ForwardingAddress, DeliverToMailboxAndForward -ErrorAction Stop
                })
        }
        catch {
            $setupErrors.Add("Could not list mailboxes: $($_.Exception.Message)")
        }
    }

    $ruleExternalHits = [System.Collections.Generic.List[object]]::new()
    $ruleHideHits = [System.Collections.Generic.List[object]]::new()
    $forwardHits = [System.Collections.Generic.List[object]]::new()
    $tracedHits = [System.Collections.Generic.List[object]]::new()
    $ruleErrors = [System.Collections.Generic.List[string]]::new()
    $forwardErrors = [System.Collections.Generic.List[string]]::new()
    $rulesExamined = 0
    $forwardExamined = 0

    # Words attackers filter on to hide replies, alerts and payment threads.
    $hideKeywordPattern = 'invoice|payment|wire|bank|remit|payroll|password|phish|hack|spam|fraud|security|suspicious|compromis|helpdesk|mfa|verification|unusual sign'
    $buryFolderPattern = 'RSS|Conversation History'
    $hideFolderPattern = 'RSS|Conversation History|Junk|Deleted Items|Archive'

    $index = 0
    $ruleRecipientCache = @{}
    $mailboxTimer = [System.Diagnostics.Stopwatch]::StartNew()
    Write-Verbose "Reading inbox rules for $($mailboxes.Count) mailbox(es); Get-InboxRule runs once per mailbox."
    foreach ($mailbox in $mailboxes) {
        $index++
        $mailboxName = "$($mailbox.UserPrincipalName)"
        if (-not $mailboxName) { $mailboxName = "$($mailbox.PrimarySmtpAddress)" }
        if (-not $mailboxName) { $mailboxName = "$($mailbox.Identity)" }

        # Get-InboxRule has no bulk form, so this loop takes about two seconds
        # per mailbox. Report every mailbox with an estimate of the time left.
        $elapsed = $mailboxTimer.Elapsed.TotalSeconds
        $progress = @{
            Id              = 51
            Activity        = 'Compromise indicators: reading inbox rules (one mailbox at a time)'
            Status          = "$index of $($mailboxes.Count) mailboxes"
            PercentComplete = [math]::Floor((($index - 1) / [math]::Max(1, $mailboxes.Count)) * 100)
        }
        if ($index -gt 1) { $progress['SecondsRemaining'] = [int](($elapsed / ($index - 1)) * ($mailboxes.Count - $index + 1)) }
        Write-Progress @progress

        # ---- IOC-FORWARD-001: mailbox-level forwarding ----
        try {
            foreach ($forwardTarget in (Get-MailboxForwardTarget -Mailbox $mailbox)) {
                if (Test-ExternalAddress -Address $forwardTarget -AcceptedDomains $acceptedDomains) {
                    $keepsCopy = if ($mailbox.DeliverToMailboxAndForward) { 'keeps a copy' } else { 'no copy kept in the mailbox' }
                    $forwardHit = [PSCustomObject][ordered]@{
                        Time   = ''
                        Actor  = $mailboxName
                        Target = $forwardTarget
                        Detail = "Mailbox forwards all mail to an external address ($keepsCopy)"
                    }
                    $forwardHits.Add($forwardHit)
                    $tracedHits.Add(@{ Hit = $forwardHit; Address = @($forwardTarget) })
                }
            }
            $forwardExamined++
        }
        catch {
            if ($forwardErrors.Count -lt $maxStoredErrors) { $forwardErrors.Add("${mailboxName}: $($_.Exception.Message)") }
        }

        # ---- IOC-INBOXRULE-001 / 002: inbox rules ----
        try {
            $rules = @(Invoke-ExoWithRetry -ScriptBlock { Get-InboxRule -Mailbox $mailboxName -IncludeHidden -ErrorAction Stop })
        }
        catch {
            if ($ruleErrors.Count -lt $maxStoredErrors) { $ruleErrors.Add("${mailboxName}: $($_.Exception.Message)") }
            continue
        }
        $rulesExamined++

        foreach ($rule in $rules) {
            if ($null -eq $rule) { continue }
            $ruleName = "$($rule.Name)"
            $state = if ($rule.Enabled) { 'enabled' } else { 'disabled' }

            $ruleRecipients = @(foreach ($recipientText in @($rule.ForwardTo) + @($rule.ForwardAsAttachmentTo) + @($rule.RedirectTo)) {
                    try { Resolve-RuleRecipient -Recipient "$recipientText" -Cache $ruleRecipientCache }
                    catch {
                        if ($ruleErrors.Count -lt $maxStoredErrors) { $ruleErrors.Add("${mailboxName}: a recipient of rule '$ruleName' could not be looked up: $($_.Exception.Message)") }
                    }
                })
            $externalTargets = @($ruleRecipients | Where-Object { $_.Resolved -and (Test-ExternalAddress -Address $_.Address -AcceptedDomains $acceptedDomains) } | ForEach-Object { $_.Address } | Select-Object -Unique)
            $missingTargets = @($ruleRecipients | Where-Object { -not $_.Resolved } | ForEach-Object { "'$($_.Name)'" } | Select-Object -Unique)
            if ($externalTargets.Count + $missingTargets.Count -gt 0) {
                $sendsTo = @(
                    if ($externalTargets.Count) { "sends mail to external address(es): $($externalTargets -join ', ')" }
                    if ($missingTargets.Count) { "sends mail to a recipient that Exchange does not have in its directory: $($missingTargets -join ', ')" }
                ) -join '; '
                $ruleHit = [PSCustomObject][ordered]@{
                    Time   = ''
                    Actor  = $mailboxName
                    Target = $ruleName
                    Detail = "Rule ($state) $sendsTo"
                }
                $ruleExternalHits.Add($ruleHit)
                $tracedHits.Add(@{ Hit = $ruleHit; Address = $externalTargets })
            }

            $moveFolder = "$($rule.MoveToFolder)"
            # A soft delete moves the mail to the recoverable items, where the user does not see it either.
            $deletes = [bool]$rule.DeleteMessage -or [bool]$rule.SoftDeleteMessage
            $hidesMail = $deletes -or ($moveFolder -match $hideFolderPattern)
            if ($hidesMail) {
                $conditionText = @(
                    @($rule.SubjectContainsWords) + @($rule.BodyContainsWords) +
                    @($rule.SubjectOrBodyContainsWords) + @($rule.FromAddressContainsWords)
                ) -join ' '
                $reasons = [System.Collections.Generic.List[string]]::new()
                if ($conditionText -match $hideKeywordPattern) { $reasons.Add("matches on '$($Matches[0])'") }
                if ($ruleName -match '^[\W_]{1,3}$') { $reasons.Add('rule name is only punctuation') }
                if ($moveFolder -match $buryFolderPattern) { $reasons.Add("moves mail to '$moveFolder'") }
                if ($reasons.Count -gt 0) {
                    $action = if ($deletes) { 'deletes' } else { 'moves' }
                    $ruleHideHits.Add([PSCustomObject][ordered]@{
                            Time   = ''
                            Actor  = $mailboxName
                            Target = $ruleName
                            Detail = "Rule ($state) $action matching mail: $($reasons -join '; ')"
                        })
                }
            }
        }
    }
    if ($mailboxes.Count -gt 0) {
        Write-Progress -Id 51 -Activity 'Compromise indicators: reading inbox rules (one mailbox at a time)' -Completed
    }

    # Guests and connectors are listed once, and only when a forward needs them.
    $lookUpKnown = {
        param([object[]]$Item)
        if (@($Item | ForEach-Object { $_.Address } | Where-Object { $_ -and (Get-MailDestinationType -Address $_) -ne 'Personal mail' }).Count) { Get-KnownOutsideDomain }
    }
    $knownDomains = & $lookUpKnown $tracedHits
    Add-DestinationDetail -Traced $tracedHits.ToArray() -Known $knownDomains

    # A forward shows that mail could leave. The message trace shows whether it did.
    $trace = Get-RecipientTraceSummary -RecipientAddress @($tracedHits | ForEach-Object { $_.Address })
    Add-DeliveryDetail -Traced $tracedHits.ToArray() -Trace $trace
    $getTraceNote = {
        if ($tracedHits.Count -eq 0) { '' }
        elseif ($trace.Complete) { ' Message counts include mail that people sent to the same address by hand.' }
        else { " The message trace was not read in full, so delivery is not known for every address: $($trace.Errors -join ' | ')" }
    }
    $traceNote = & $getTraceNote

    $ruleCoverage = New-CollectionCoverage -Scope 'mailboxes' -Total $mailboxes.Count -Examined $rulesExamined -Errors (@($setupErrors) + @($ruleErrors))
    $forwardCoverage = New-CollectionCoverage -Scope 'mailboxes' -Total $mailboxes.Count -Examined $forwardExamined -Errors (@($setupErrors) + @($forwardErrors))
    $ruleLimitations = "Rules hidden by direct MAPI manipulation are not returned by Get-InboxRule. Rules have no creation date, so age cannot be shown. $cleanResultNote"

    $settingParams = @{
        CheckId            = 'IOC-INBOXRULE-001'
        Category           = 'Mailbox Indicators'
        Setting            = 'Inbox rules forwarding to external domains'
        Coverage           = $ruleCoverage
        Indicators         = $ruleExternalHits
        # A recipient that is not in the directory is worth a look, but it is not proof of an outside address.
        HitStatus          = if (@($ruleExternalHits | Where-Object { $_.Addresses }).Count) { 'Fail' } else { 'Warning' }
        Window             = 'current inbox rules'
        RecommendedValue   = 'No inbox rule forwards or redirects mail outside the organisation'
        Remediation        = 'Treat each rule as a possible account compromise until the mailbox owner confirms it. If unexpected: remove the rule (Remove-InboxRule), reset the password, revoke sessions (Revoke-MgUserSignInSession), review MFA methods and sign-in logs, and check what was sent to the external address.'
        EvidenceSource     = 'Get-InboxRule -IncludeHidden, Get-Recipient, Get-MessageTraceV2'
        PermissionRequired = 'Exchange Online: View-Only Organization Management'
        Limitations        = "A rule that sends to a group is not followed to the members of the group. $ruleLimitations$traceNote"
    }
    Add-IndicatorSetting @settingParams

    $settingParams = @{
        CheckId            = 'IOC-INBOXRULE-002'
        Category           = 'Mailbox Indicators'
        Setting            = 'Inbox rules that hide mail'
        Coverage           = $ruleCoverage
        Indicators         = $ruleHideHits
        HitStatus          = 'Warning'
        Window             = 'current inbox rules'
        RecommendedValue   = 'No inbox rule deletes or buries security, payment or reply mail'
        Remediation        = 'Ask the mailbox owner whether they created the rule. Rules that delete or bury mail about payments, passwords or security alerts are a common way to hide a takeover from the owner. If unexpected, remove the rule and investigate the account as compromised.'
        EvidenceSource     = 'Get-InboxRule -IncludeHidden'
        PermissionRequired = 'Exchange Online: View-Only Organization Management'
        Limitations        = "Pattern based: flags rules that delete or move mail and also match finance or security keywords, use a punctuation-only name, or target RSS or Conversation History folders. Legitimate clean-up rules can match. $ruleLimitations"
    }
    Add-IndicatorSetting @settingParams

    $settingParams = @{
        CheckId            = 'IOC-FORWARD-001'
        Category           = 'Mailbox Indicators'
        Setting            = 'Mailbox forwarding to external addresses'
        Coverage           = $forwardCoverage
        Indicators         = $forwardHits
        HitStatus          = 'Warning'
        Window             = 'current mailbox settings'
        RecommendedValue   = 'No mailbox forwards all mail outside the organisation'
        Remediation        = 'Confirm each forward with the mailbox owner and their manager. If unexpected, clear it (Set-Mailbox -ForwardingSmtpAddress $null -ForwardingAddress $null) and investigate the account as compromised.'
        EvidenceSource     = 'Get-EXOMailbox (ForwardingSmtpAddress, ForwardingAddress), Get-MessageTraceV2'
        PermissionRequired = 'Exchange Online: View-Only Organization Management'
        Limitations        = "Forwarding set up for a real business reason looks the same as forwarding set by an attacker. $cleanResultNote$traceNote"
    }
    Add-IndicatorSetting @settingParams

    # ---- IOC-TRANSPORT-001: transport rules sending mail outside ----
    # One organisation-wide rule can copy every mailbox's mail, so this is
    # read even though it is not per mailbox. It needs the accepted domains.
    $transportErrors = [System.Collections.Generic.List[string]]::new()
    foreach ($setupError in $setupErrors) {
        if ($setupError -match 'accepted domains') { $transportErrors.Add($setupError) }
    }
    $transportRules = @()
    $transportHits = [System.Collections.Generic.List[object]]::new()
    $transportExamined = 0
    if ($transportErrors.Count -eq 0) {
        try {
            $transportRules = @(Invoke-ExoWithRetry -ScriptBlock { Get-TransportRule -ResultSize Unlimited -ErrorAction Stop } | Where-Object { $null -ne $_ })
        }
        catch {
            $transportErrors.Add("Could not list transport rules: $($_.Exception.Message)")
        }
    }

    $tracedHits = [System.Collections.Generic.List[object]]::new()
    foreach ($rule in $transportRules) {
        $ruleName = "$($rule.Name)"
        $state = if ("$($rule.State)" -eq 'Disabled') { 'disabled' } else { 'enabled' }
        $found = [System.Collections.Generic.List[string]]::new()
        $foundAddresses = [System.Collections.Generic.List[string]]::new()
        foreach ($recipient in (Get-TransportRuleRecipient -Rule $rule)) {
            if (-not $recipient.Resolved) {
                $found.Add("$($recipient.Verb) '$($recipient.Recipient)' (recipient could not be resolved)")
            }
            elseif (Test-ExternalAddress -Address $recipient.Address -AcceptedDomains $acceptedDomains) {
                $found.Add("$($recipient.Verb) $($recipient.Address)")
                $foundAddresses.Add($recipient.Address)
            }
        }
        $transportExamined++
        if ($found.Count -gt 0) {
            $changed = if ($rule.WhenChanged -is [datetime]) { $rule.WhenChanged.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } else { "$($rule.WhenChanged)" }
            $transportHit = [PSCustomObject][ordered]@{
                Time   = $changed
                Actor  = 'organisation'
                Target = $ruleName
                Detail = "Transport rule ($state) $(@($found | Select-Object -Unique) -join '; ')"
            }
            $transportHits.Add($transportHit)
            $tracedHits.Add(@{ Hit = $transportHit; Address = $foundAddresses.ToArray() })
        }
    }
    if ($null -eq $knownDomains) { $knownDomains = & $lookUpKnown $tracedHits }
    Add-DestinationDetail -Traced $tracedHits.ToArray() -Known $knownDomains
    $trace = Get-RecipientTraceSummary -RecipientAddress @($tracedHits | ForEach-Object { $_.Address })
    Add-DeliveryDetail -Traced $tracedHits.ToArray() -Trace $trace
    $transportCoverage = New-CollectionCoverage -Scope 'transport rules' -Total $transportRules.Count -Examined $transportExamined -Errors $transportErrors

    $settingParams = @{
        CheckId            = 'IOC-TRANSPORT-001'
        Category           = 'Mailbox Indicators'
        Setting            = 'Transport rules sending mail to external addresses'
        Coverage           = $transportCoverage
        Indicators         = $transportHits
        HitStatus          = 'Warning'
        Window             = 'current transport rules'
        RecommendedValue   = 'No transport rule redirects or copies mail outside the organisation unless it is a documented archiving or journaling arrangement'
        Remediation        = 'Confirm each rule with the Exchange team. One transport rule can copy every mailbox to an attacker, so an unexpected rule means an admin account is likely compromised. If unexpected: disable the rule (Exchange admin center > Mail flow > Rules, or Disable-TransportRule), check the rule history in the audit log, and investigate the admin accounts that could have created it.'
        EvidenceSource     = 'Get-TransportRule, Get-MessageTraceV2'
        PermissionRequired = 'Exchange Online: View-Only Organization Management'
        Limitations        = "Third-party archiving and journaling services often use blind-copy rules and look the same as an attacker's rule. Time is when the rule was last changed, not created. Recipients that cannot be resolved are listed for review. $cleanResultNote$(& $getTraceNote)"
    }
    Add-IndicatorSetting @settingParams
}

# ==================================================================
# DIRECTORY SCOPE
# ==================================================================
if ($Scope -in @('All', 'Directory')) {
    $since = (Get-Date).ToUniversalTime().AddDays(-$LookbackDays).ToString('yyyy-MM-ddTHH:mm:ssZ')

    # Entra keeps directory audit logs 7 days without a premium licence and
    # 30 days with P1/P2. Say which window was really visible.
    $retentionDays = $null
    try {
        $skus = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/subscribedSkus?$select=capabilityStatus,servicePlans' -ErrorAction Stop 3>$null
        $hasPremium = $false
        foreach ($sku in @($skus['value'])) {
            if ((Get-AuditValue -Item $sku -Name 'capabilityStatus') -ne 'Enabled') { continue }
            foreach ($plan in @(Get-AuditValue -Item $sku -Name 'servicePlans')) {
                if ((Get-AuditValue -Item $plan -Name 'servicePlanName') -in @('AAD_PREMIUM', 'AAD_PREMIUM_P2')) { $hasPremium = $true }
            }
        }
        $retentionDays = if ($hasPremium) { 30 } else { 7 }
    }
    catch {
        Write-Verbose "Could not determine audit log retention: $($_.Exception.Message)"
    }

    if ($null -eq $retentionDays) {
        $effectiveDays = $LookbackDays
        $retentionNote = "Audit log retention could not be determined (7 days without Entra ID P1/P2, 30 days with). Events older than the retention period are not visible, so the real window may be shorter than $LookbackDays days."
    }
    elseif ($retentionDays -lt $LookbackDays) {
        $effectiveDays = $retentionDays
        $retentionNote = "Requested $LookbackDays days, but this tenant keeps directory audit logs for $retentionDays days, so only the last $retentionDays days were visible."
    }
    else {
        $effectiveDays = $LookbackDays
        $retentionNote = "This tenant keeps directory audit logs for $retentionDays days."
    }
    $auditWindow = "the last $effectiveDays days"
    $enDash = [char]0x2013

    # ---- IOC-CONSENT-001 ----
    # AllSites.* are SharePoint's own names for what Graph calls Sites.*.All (#1497).
    $highImpactScope = '\b(?:Mail\.ReadWrite|Mail\.Read|Mail\.Send|MailboxSettings\.ReadWrite|full_access_as_app|EWS\.AccessAsUser\.All|IMAP\.AccessAsUser\.All|Files\.ReadWrite\.All|Files\.Read\.All|Sites\.FullControl\.All|Sites\.Manage\.All|AllSites\.(?:FullControl|Manage|Write|Read)|Sites\.ReadWrite\.All|Sites\.Read\.All|Directory\.ReadWrite\.All|RoleManagement\.ReadWrite\.Directory|Application\.ReadWrite\.All|AppRoleAssignment\.ReadWrite\.All|User\.ReadWrite\.All|Group\.ReadWrite\.All|Policy\.ReadWrite\.ConditionalAccess|Contacts\.Read(?:Write)?|Notes\.Read(?:Write)?)\b'
    $consentAudit = Get-DirectoryAuditEvent -Since $since -ActivityName @(
        'Consent to application'
        'Add delegated permission grant'
        'Add app role assignment to service principal'
    )
    # One consent writes two or three events (the consent and the grant or
    # app role assignment behind it). Each is reduced to the high-impact scopes
    # it added, then folded into the consent by the same account within two
    # minutes, so one approval is one row.
    $consentWindowMinutes = 2
    $consentRecords = [System.Collections.Generic.List[object]]::new()
    $orderedConsentEvents = @($consentAudit.Events | Sort-Object -Property @{ Expression = { if (Test-AuditActivity -AuditEvent $_ -Name 'Consent to application') { 0 } else { 1 } } })
    foreach ($auditEvent in $orderedConsentEvents) {
        if (-not (Test-AuditSucceeded -AuditEvent $auditEvent)) { continue }
        $added = @(Get-AuditAddedScope -AuditEvent $auditEvent -Pattern $highImpactScope)
        $principal = Get-AuditPrincipal -AuditEvent $auditEvent
        $when = Get-AuditTime -AuditEvent $auditEvent
        $isConsent = Test-AuditActivity -AuditEvent $auditEvent -Name 'Consent to application'
        $parent = $null
        if (-not $isConsent -and $when) {
            $parent = $consentRecords | Where-Object {
                $_.IsConsent -and $_.ActorKey -eq $principal.ActorKey -and $_.Time -and
                [math]::Abs(($_.Time - $when).TotalMinutes) -le $consentWindowMinutes
            } | Select-Object -First 1
        }
        if ($parent) {
            foreach ($grantedScope in $added) { if ($grantedScope -notin $parent.Scopes) { $parent.Scopes.Add($grantedScope) } }
            continue
        }
        $record = [PSCustomObject]@{
            Event     = $auditEvent
            IsConsent = $isConsent
            ActorKey  = $principal.ActorKey
            Time      = $when
            Scopes    = [System.Collections.Generic.List[string]]::new()
        }
        foreach ($grantedScope in $added) { if ($grantedScope -notin $record.Scopes) { $record.Scopes.Add($grantedScope) } }
        $consentRecords.Add($record)
    }
    # Some tools add the same grant again every day. That is one decision, so the
    # same app, account and permissions are one row with a count (#1448).
    $appNames = @{}
    $consentGroups = [ordered]@{}
    foreach ($record in $consentRecords) {
        if ($record.Scopes.Count -eq 0) { continue }
        $app = Get-AuditGrantedApp -AuditEvent $record.Event -IsConsent $record.IsConsent -Cache $appNames
        $groupKey = "$(if ($app.Id) { $app.Id } else { $app.Name })|$($record.ActorKey)|$(@($record.Scopes | Sort-Object) -join ' ')"
        if (-not $consentGroups.Contains($groupKey)) { $consentGroups[$groupKey] = [PSCustomObject]@{ App = $app.Name; Records = [System.Collections.Generic.List[object]]::new() } }
        $consentGroups[$groupKey].Records.Add($record)
    }
    $consentHits = foreach ($group in @($consentGroups.Values | Sort-Object -Stable -Property { @($_.Records.Time | Sort-Object)[-1] })) {
        $ordered = @($group.Records | Sort-Object -Property Time)
        $latest = $ordered[-1]
        $detail = "High-impact permission(s) granted: $($latest.Scopes -join ', ')"
        if ($ordered.Count -gt 1) {
            $dated = @($ordered | Where-Object { $_.Time })
            $detail += ". Granted $($ordered.Count) times"
            if ($dated.Count) { $detail += ", first on $($dated[0].Time.ToString('yyyy-MM-dd')) and last on $($dated[-1].Time.ToString('yyyy-MM-dd'))" }
        }
        ConvertTo-AuditIndicator -AuditEvent $latest.Event -Detail $detail -TargetText $group.App
    }
    $settingParams = @{
        CheckId            = 'IOC-CONSENT-001'
        Category           = 'Directory Indicators'
        Setting            = 'Consent grants for high-impact permissions'
        Coverage           = $consentAudit.Coverage
        Indicators         = @($consentHits)
        HitStatus          = 'Warning'
        Window             = $auditWindow
        RecommendedValue   = 'Every grant of mail, file or directory-write permissions is expected and approved'
        Remediation        = 'For each grant, confirm who approved the application and why. If unexpected: remove the grant and the service principal in Entra admin center > Entra ID > Enterprise apps, revoke the sessions of the consenting user, and review what the application accessed.'
        EvidenceSource     = 'Graph /auditLogs/directoryAudits'
        PermissionRequired = 'AuditLog.Read.All, Directory.Read.All'
        Limitations        = "$retentionNote Only permissions added by each event are listed: a re-consent that adds nothing high-impact is not flagged, and the consent and the grant it writes are shown as one row. The same permissions granted again to the same application by the same account are one row with a count, dated by the last grant. Grants made before the window are not shown; the Enterprise App checks in the Identity section review standing permissions. $cleanResultNote"
    }
    Add-IndicatorSetting @settingParams

    # ---- IOC-SPCRED-001 ----
    $credentialAudit = Get-DirectoryAuditEvent -Since $since -ActivityName @(
        'Add service principal credentials'
        "Update application $enDash Certificates and secrets management"
    )
    $credentialHits = foreach ($auditEvent in $credentialAudit.Events) {
        ConvertTo-AuditIndicator -AuditEvent $auditEvent -Detail 'Secret or certificate added'
    }
    $settingParams = @{
        CheckId            = 'IOC-SPCRED-001'
        Category           = 'Directory Indicators'
        Setting            = 'Credentials added to applications and service principals'
        Coverage           = $credentialAudit.Coverage
        Indicators         = @($credentialHits)
        HitStatus          = 'Warning'
        Window             = $auditWindow
        RecommendedValue   = 'Every new application secret or certificate matches a planned change'
        Remediation        = 'Match each addition to a known rotation or deployment. An attacker who adds their own secret to an existing application keeps access after the user password is reset. If unexpected: remove the credential, review the application permissions and its sign-in activity, and investigate the actor account.'
        EvidenceSource     = 'Graph /auditLogs/directoryAudits'
        PermissionRequired = 'AuditLog.Read.All, Directory.Read.All'
        Limitations        = "$retentionNote Routine rotations appear here too; each event needs a human decision. $cleanResultNote"
    }
    Add-IndicatorSetting @settingParams

    # ---- IOC-ROLEADD-001 ----
    $privilegedRolePattern = '^(Global Administrator|Company Administrator|Privileged Role Administrator|Privileged Authentication Administrator|Security Administrator|Exchange Administrator|SharePoint Administrator|User Administrator|Application Administrator|Cloud Application Administrator|Conditional Access Administrator|Authentication Administrator|Authentication Policy Administrator|Hybrid Identity Administrator|Intune Administrator|Helpdesk Administrator|Password Administrator|Partner Tier2 Support|Directory Synchronization Accounts)$'
    $roleAudit = Get-DirectoryAuditEvent -Since $since -ActivityName @($roleActivity.Direct + $roleActivity.Pim + $roleActivity.Outside + $roleActivity.Activated)
    $roleHits = foreach ($change in (Select-AuditRoleChange -AuditEvent @($roleAudit.Events))) {
        $target = @{}
        if ($change.MemberName) { $target.TargetText = $change.MemberName }
        if ($change.RoleNames.Count -eq 0) {
            # Role not identifiable: surface it instead of assuming it is harmless.
            ConvertTo-AuditIndicator -AuditEvent $change.Event @target -Detail 'Member added to a role that could not be identified from the audit event'
            continue
        }
        $privileged = @($change.RoleNames | Where-Object { $_ -match $privilegedRolePattern })
        if ($privileged.Count -gt 0) {
            ConvertTo-AuditIndicator -AuditEvent $change.Event @target -Detail (Get-AuditRoleText -Change $change -RoleName $privileged)
        }
    }
    $settingParams = @{
        CheckId            = 'IOC-ROLEADD-001'
        Category           = 'Directory Indicators'
        Setting            = 'Members added to privileged roles'
        Coverage           = $roleAudit.Coverage
        Indicators         = @($roleHits)
        HitStatus          = 'Warning'
        Window             = $auditWindow
        RecommendedValue   = 'Every privileged role assignment matches an approved request'
        Remediation        = 'Confirm each assignment with the person who approved it. If unexpected: remove the role assignment, reset the credentials of both the actor and the new member, revoke their sessions, and review everything either account did since the assignment.'
        EvidenceSource     = 'Graph /auditLogs/directoryAudits'
        PermissionRequired = 'AuditLog.Read.All, Directory.Read.All'
        Limitations        = "$retentionNote Covers direct assignments and assignments through PIM, active and eligible, to a fixed list of high-privilege roles. One assignment is one row. Role activations through PIM and custom roles are not listed. $cleanResultNote"
    }
    Add-IndicatorSetting @settingParams

    # ---- IOC-APPOWNER-001 (#1112) ----
    # An application owner can add credentials at any time, so a new owner is a
    # quieter route to the persistence IOC-SPCRED-001 looks for. Creating an app
    # registration makes the creator its owner; those events are expected and
    # are left out when the same account (user or application) created the
    # application or service principal just before.
    $creationActivity = @('Add application', 'Add service principal')
    $ownerAudit = Get-DirectoryAuditEvent -Since $since -ActivityName (@(
            'Add owner to application'
            'Add owner to service principal'
        ) + $creationActivity)
    $appCreated = @{}
    foreach ($auditEvent in $ownerAudit.Events) {
        if (-not (Test-AuditActivity -AuditEvent $auditEvent -Name $creationActivity)) { continue }
        $principal = Get-AuditPrincipal -AuditEvent $auditEvent
        $createdAt = Get-AuditTime -AuditEvent $auditEvent
        if ($principal.TargetId -and $principal.ActorKey -and $createdAt) {
            $appCreated["$($principal.TargetId)|$($principal.ActorKey)"] = $createdAt
        }
    }
    $ownerHits = foreach ($auditEvent in $ownerAudit.Events) {
        if (Test-AuditActivity -AuditEvent $auditEvent -Name $creationActivity) { continue }
        if (-not (Test-AuditSucceeded -AuditEvent $auditEvent)) { continue }

        $targets = @(Get-AuditValue -Item $auditEvent -Name 'targetResources') | Where-Object { $null -ne $_ }
        $objectIds = [System.Collections.Generic.List[string]]::new()
        foreach ($target in $targets) {
            $type = "$(Get-AuditValue -Item $target -Name 'type')"
            $upn = "$(Get-AuditValue -Item $target -Name 'userPrincipalName')"
            $id = "$(Get-AuditValue -Item $target -Name 'id')".ToLowerInvariant()
            if (-not ($upn -or $type -eq 'User') -and $id) { $objectIds.Add($id) }
        }

        # Skip the owner entry written when an account registers its own app.
        $principal = Get-AuditPrincipal -AuditEvent $auditEvent
        $ownerTime = Get-AuditTime -AuditEvent $auditEvent
        $isCreatorOwner = $false
        foreach ($objectId in $objectIds) {
            $createdAt = $appCreated["$objectId|$($principal.ActorKey)"]
            if ($createdAt -and $ownerTime -and [math]::Abs(($ownerTime - $createdAt).TotalMinutes) -le 5) { $isCreatorOwner = $true }
        }
        if ($isCreatorOwner) { continue }

        $kind = if (Test-AuditActivity -AuditEvent $auditEvent -Name 'Add owner to service principal') { 'service principal' } else { 'application' }
        $owner = Get-AuditOwnerChange -AuditEvent $auditEvent -Kind $kind
        $objectText = if ($owner.ObjectName) { " '$($owner.ObjectName)'" } else { '' }
        $detail = if ($owner.SelfAdded) { "Added themselves as owner of $kind$objectText" }
                  elseif ($owner.OwnerName) { "Added $($owner.OwnerName) as owner of $kind$objectText" }
                  else { "Added an owner that the audit record does not name to $kind$objectText" }
        $targetText = if ($owner.ObjectName) { "$kind '$($owner.ObjectName)'" } else { $kind }
        ConvertTo-AuditIndicator -AuditEvent $auditEvent -Detail $detail -TargetText $targetText
    }
    $settingParams = @{
        CheckId            = 'IOC-APPOWNER-001'
        Category           = 'Directory Indicators'
        Setting            = 'Owners added to applications and service principals'
        Coverage           = $ownerAudit.Coverage
        Indicators         = @($ownerHits)
        HitStatus          = 'Warning'
        Window             = $auditWindow
        RecommendedValue   = 'Every new application or service principal owner matches an approved change'
        Remediation        = 'Confirm each new owner with the application team. An owner can add a secret or certificate to the application at any time and sign in as it, which keeps access after the user password is reset. If unexpected: remove the owner (Entra admin center > Entra ID > App registrations, or Entra ID > Enterprise apps > select the app > Owners), check the application for credentials added since (IOC-SPCRED-001), and investigate the actor account.'
        EvidenceSource     = 'Graph /auditLogs/directoryAudits'
        PermissionRequired = 'AuditLog.Read.All, Directory.Read.All'
        Limitations        = "$retentionNote Owners added by an account or application within five minutes of that same account creating the application or service principal are treated as the normal creator entry and not listed. Standing owners added before the window are not shown. $cleanResultNote"
    }
    Add-IndicatorSetting @settingParams

    # ------------------------------------------------------------------
    # Tampering indicators (#1057). Activity names and categories are kept
    # in this one table; names come from the Entra audit activity reference.
    # ------------------------------------------------------------------
    $tamperActivity = @{
        Federation        = @('Set domain authentication', 'Set federation settings on domain')
        ConditionalAccess = @('Update conditional access policy', 'Delete conditional access policy', 'Update security defaults')
        MethodByOther     = @('Admin registered security info', 'Admin updated security info', 'Create Temporary Access Pass method for user')
        MethodBySelf      = @('User registered security info')
        AdminReset        = @('Reset user password')
        Partner           = @('Add partner to company')
        PartnerCategory   = @('CrossTenantAccessSettings', 'CrossTenantIdentitySyncSettings')
    }

    # ---- IOC-FEDERATION-001 ----
    $federationAudit = Get-DirectoryAuditEvent -Since $since -ActivityName $tamperActivity.Federation
    $federationHits = foreach ($auditEvent in $federationAudit.Events) {
        if (-not (Test-AuditSucceeded -AuditEvent $auditEvent)) { continue }
        $changed = @(@(
            foreach ($target in @(Get-AuditValue -Item $auditEvent -Name 'targetResources')) {
                foreach ($modified in @(Get-AuditValue -Item $target -Name 'modifiedProperties')) {
                    $propertyName = Get-AuditValue -Item $modified -Name 'displayName'
                    if ($propertyName) { "$propertyName" }
                }
            }
        ) | Select-Object -Unique)
        $detail = if ((Get-AuditValue -Item $auditEvent -Name 'activityDisplayName') -match 'federation settings') { 'Federation settings changed on domain' } else { 'Domain authentication changed' }
        if ($changed.Count -gt 0) { $detail += " ($($changed -join ', '))" }
        ConvertTo-AuditIndicator -AuditEvent $auditEvent -Detail $detail
    }
    $settingParams = @{
        CheckId            = 'IOC-FEDERATION-001'
        Category           = 'Directory Indicators'
        Setting            = 'Domain federation or authentication changes'
        Coverage           = $federationAudit.Coverage
        Indicators         = @($federationHits)
        HitStatus          = 'Warning'
        Window             = $auditWindow
        RecommendedValue   = 'Every change to how a domain authenticates matches a planned change'
        Remediation        = 'Confirm each change with the identity team. An attacker who federates a domain to an identity provider they control can sign in as any user of that domain, bypassing passwords and MFA. If unexpected: set the domain back to managed or restore the original federation settings (issuer, signing certificate, sign-in URLs), then review every sign-in for the domain since the change.'
        EvidenceSource     = 'Graph /auditLogs/directoryAudits'
        PermissionRequired = 'AuditLog.Read.All, Directory.Read.All'
        Limitations        = "$retentionNote Automatic AD FS token-signing certificate renewals also appear here. External identity providers for guest users (SAML/WS-Fed B2B federation) are not covered. $cleanResultNote"
    }
    Add-IndicatorSetting @settingParams

    # ---- IOC-CATAMPER-001 ----
    # The Policy category is small, so it is read whole and matched here:
    # Conditional Access activity names differ in letter case across tenants.
    $caAudit = Get-DirectoryAuditEvent -Since $since -Category 'Policy'
    $caHits = foreach ($auditEvent in $caAudit.Events) {
        if (-not (Test-AuditActivity -AuditEvent $auditEvent -Name $tamperActivity.ConditionalAccess)) { continue }
        if (-not (Test-AuditSucceeded -AuditEvent $auditEvent)) { continue }
        $activity = "$(Get-AuditValue -Item $auditEvent -Name 'activityDisplayName')"
        if ($activity -match '(?i)^delete') {
            ConvertTo-AuditIndicator -AuditEvent $auditEvent -Detail 'Conditional Access policy deleted'
            continue
        }
        if ($activity -match '(?i)security defaults') {
            $newValue = @(Get-AuditModifiedValue -AuditEvent $auditEvent) -join ', '
            $detail = 'Security defaults setting changed'
            if ($newValue) { $detail += " (new value: $newValue)" }
            ConvertTo-AuditIndicator -AuditEvent $auditEvent -Detail $detail
            continue
        }
        $changes = Get-ConditionalAccessChange -AuditEvent $auditEvent
        if ($null -eq $changes) {
            # Change not readable: surface it instead of assuming it is harmless.
            ConvertTo-AuditIndicator -AuditEvent $auditEvent -Detail 'Conditional Access policy updated; the change could not be read from the audit event'
        }
        elseif ($changes.Count -gt 0) {
            ConvertTo-AuditIndicator -AuditEvent $auditEvent -Detail "Conditional Access policy weakened: $($changes -join '; ')"
        }
    }
    $settingParams = @{
        CheckId            = 'IOC-CATAMPER-001'
        Category           = 'Directory Indicators'
        Setting            = 'Conditional Access policies weakened'
        Coverage           = $caAudit.Coverage
        Indicators         = @($caHits)
        HitStatus          = 'Warning'
        Window             = $auditWindow
        RecommendedValue   = 'Every Conditional Access policy that was turned off, deleted or given new exclusions matches an approved change'
        Remediation        = 'Confirm each change with the person who made it. Attackers turn off or exclude themselves from MFA and device policies to keep access. If unexpected: restore the policy (Entra admin center > Entra ID > Conditional Access > Policies, or the policy backup), remove the added exclusions, and investigate the actor account and every excluded account as compromised.'
        EvidenceSource     = 'Graph /auditLogs/directoryAudits (category Policy)'
        PermissionRequired = 'AuditLog.Read.All, Directory.Read.All'
        Limitations        = "$retentionNote Flags policies deleted, turned off or set to report-only, new exclude entries (users, groups, roles, applications, locations, platforms) and security defaults changes. Exclusions are shown as object ids. Changes to included users or grant controls are not flagged. $cleanResultNote"
    }
    Add-IndicatorSetting @settingParams

    # ---- IOC-MFAMETHOD-001 ----
    $methodAudit = Get-DirectoryAuditEvent -Since $since -ActivityName (@($tamperActivity.MethodByOther) + @($tamperActivity.MethodBySelf) + @($tamperActivity.AdminReset))
    $resetsByTarget = @{}
    foreach ($auditEvent in $methodAudit.Events) {
        if (-not (Test-AuditActivity -AuditEvent $auditEvent -Name $tamperActivity.AdminReset)) { continue }
        if (-not (Test-AuditSucceeded -AuditEvent $auditEvent)) { continue }
        $who = Get-AuditPrincipal -AuditEvent $auditEvent
        $when = Get-AuditTime -AuditEvent $auditEvent
        if ($null -eq $when) { continue }
        # Self-service password reset (#1230): Entra logs the user's own SSPR as a
        # 'Reset user password' started by the 'Microsoft password reset service'
        # application, with no user as initiator. That is the user, not another
        # account, so it does not count as an admin reset.
        if (-not $who.ActorUpn -and -not $who.ActorId -and $who.ActorApp -eq 'Microsoft password reset service') { continue }
        foreach ($key in @($who.TargetUpn, $who.TargetId) | Where-Object { $_ }) {
            # A user resetting their own password is not an admin reset.
            if ($key -in @($who.ActorUpn, $who.ActorId)) { continue }
            if (-not $resetsByTarget.ContainsKey($key)) { $resetsByTarget[$key] = [System.Collections.Generic.List[object]]::new() }
            $resetsByTarget[$key].Add([PSCustomObject]@{ Time = $when; Actor = $who.ActorLabel })
        }
    }
    # The same activity name also covers a method that was taken away, which gives
    # nobody a new way to sign in (#1448).
    $methodRemoved = '^\s*(admin|user)?\s*(cleared|deleted|removed)\b'
    $resetWindowHours = 24
    $afterResetGroups = [ordered]@{}
    $methodHits = foreach ($auditEvent in $methodAudit.Events) {
        if (Test-AuditActivity -AuditEvent $auditEvent -Name $tamperActivity.AdminReset) { continue }
        if (-not (Test-AuditSucceeded -AuditEvent $auditEvent)) { continue }
        $who = Get-AuditPrincipal -AuditEvent $auditEvent
        $method = "$(Get-AuditValue -Item $auditEvent -Name 'resultReason')"
        if ($method -match $methodRemoved) { continue }
        $methodText = if ($method) { " ($method)" } else { '' }
        if (Test-AuditActivity -AuditEvent $auditEvent -Name $tamperActivity.MethodByOther) {
            ConvertTo-AuditIndicator -AuditEvent $auditEvent -Detail "Authentication method registered or changed by an administrator$methodText"
            continue
        }
        $actorKnown = [bool]($who.ActorUpn -or $who.ActorId)
        $sameUser = ($who.ActorUpn -and $who.ActorUpn -eq $who.TargetUpn) -or ($who.ActorId -and $who.ActorId -eq $who.TargetId)
        if ($actorKnown -and ($who.TargetUpn -or $who.TargetId) -and -not $sameUser) {
            ConvertTo-AuditIndicator -AuditEvent $auditEvent -Detail "Authentication method registered for this user by another account$methodText"
            continue
        }
        $when = Get-AuditTime -AuditEvent $auditEvent
        if ($null -eq $when) { continue }
        $priorReset = foreach ($key in @($who.TargetUpn, $who.TargetId) | Where-Object { $_ }) {
            if ($resetsByTarget.ContainsKey($key)) {
                $resetsByTarget[$key] | Where-Object { $_.Time -le $when -and ($when - $_.Time).TotalHours -le $resetWindowHours }
            }
        }
        $priorReset = @($priorReset) | Sort-Object -Property Time -Descending | Select-Object -First 1
        if ($priorReset) {
            # One sign-up writes a generic event plus one per method, so the
            # events after one reset are grouped into a single row below.
            $groupKey = "$(@($who.TargetUpn, $who.TargetId) | Where-Object { $_ } | Select-Object -First 1)|$($priorReset.Time.Ticks)"
            if (-not $afterResetGroups.Contains($groupKey)) {
                $afterResetGroups[$groupKey] = [PSCustomObject]@{ IsResetGroup = $true; Reset = $priorReset; Events = [System.Collections.Generic.List[object]]::new() }
                # Placeholder that keeps the row where the sign-up started.
                $afterResetGroups[$groupKey]
            }
            $afterResetGroups[$groupKey].Events.Add([PSCustomObject]@{ Event = $auditEvent; Time = $when; Method = $method })
        }
    }
    $methodHits = @(foreach ($group in @($methodHits)) {
            if (-not $group.PSObject.Properties['IsResetGroup']) { $group; continue }
            $events = @($group.Events | Sort-Object -Property Time)
            $first = $events[0]
            $hours = [math]::Round(($first.Time - $group.Reset.Time).TotalHours, 1)
            $generic = 'User registered security info'
            $methods = @($events | ForEach-Object { $_.Method } | Where-Object { $_ } | Select-Object -Unique)
            $specific = @($methods | Where-Object { $_ -ne $generic })
            if ($specific.Count -gt 0) { $methods = $specific }
            $methodText = if ($methods.Count -gt 0) { " ($($methods -join '; '))" } else { '' }
            $countText = if ($events.Count -gt 1) { "$($events.Count) security info events" } else { 'Security info registered' }
            $indicator = ConvertTo-AuditIndicator -AuditEvent $first.Event -Detail "$countText $hours hour(s) after $($group.Reset.Actor) reset the password$methodText"
            $addresses = @($events | ForEach-Object { "$(Get-AuditValue -Item (Get-AuditValue -Item (Get-AuditValue -Item $_.Event -Name 'initiatedBy') -Name 'user') -Name 'ipAddress')" } | Where-Object { $_ } | Select-Object -Unique)
            if ($addresses.Count -gt 0) { $indicator.IpAddress = $addresses -join ', ' }
            $indicator
        })
    $settingParams = @{
        CheckId            = 'IOC-MFAMETHOD-001'
        Category           = 'Directory Indicators'
        Setting            = 'Authentication methods registered by another account or after an admin reset'
        Coverage           = $methodAudit.Coverage
        Indicators         = @($methodHits)
        HitStatus          = 'Warning'
        Window             = $auditWindow
        RecommendedValue   = 'Every method registered by an administrator, or soon after an administrator reset the password, was requested by the user'
        Remediation        = 'Confirm with the user, by a channel other than email or the new method, that they asked for the reset or registration. Help-desk social engineering (a caller asks for a password reset, then registers their own authenticator) is a common takeover route. If unexpected: delete the method, reset the password, revoke sessions (Revoke-MgUserSignInSession) and review the sign-ins that used it.'
        EvidenceSource     = 'Graph /auditLogs/directoryAudits'
        PermissionRequired = 'AuditLog.Read.All, Directory.Read.All'
        Limitations        = "$retentionNote Flags methods and Temporary Access Passes created by an administrator, methods registered for a user by a different account, and methods a user registered within $resetWindowHours hours after another account or an application reset their password (the user's own self-service reset does not count); the events of one sign-up are shown as one row. Methods and app passwords that were removed are not listed. A reset outside the window is not linked. $cleanResultNote"
    }
    Add-IndicatorSetting @settingParams

    # ---- IOC-PARTNER-001 ----
    $partnerAudit = Get-DirectoryAuditEvent -Since $since -ActivityName $tamperActivity.Partner -Category $tamperActivity.PartnerCategory
    $partnerHits = foreach ($auditEvent in $partnerAudit.Events) {
        if (-not (Test-AuditSucceeded -AuditEvent $auditEvent)) { continue }
        $activity = "$(Get-AuditValue -Item $auditEvent -Name 'activityDisplayName')"
        $category = "$(Get-AuditValue -Item $auditEvent -Name 'category')"
        if (Test-AuditActivity -AuditEvent $auditEvent -Name $tamperActivity.Partner) {
            ConvertTo-AuditIndicator -AuditEvent $auditEvent -Detail 'Delegated admin partner added to the tenant'
        }
        elseif ($category -eq 'CrossTenantIdentitySyncSettings' -and $activity -match '(?i)^(create|update)') {
            ConvertTo-AuditIndicator -AuditEvent $auditEvent -Detail "Cross-tenant sync setting changed, which can let another tenant provision users here: $activity"
        }
        elseif ($category -eq 'CrossTenantAccessSettings' -and $activity -match '(?i)^(add|update|reset)') {
            ConvertTo-AuditIndicator -AuditEvent $auditEvent -Detail "Cross-tenant access setting changed: $activity"
        }
    }
    $settingParams = @{
        CheckId            = 'IOC-PARTNER-001'
        Category           = 'Directory Indicators'
        Setting            = 'Partner and cross-tenant access changes'
        Coverage           = $partnerAudit.Coverage
        Indicators         = @($partnerHits)
        HitStatus          = 'Warning'
        Window             = $auditWindow
        RecommendedValue   = 'Every new partner relationship and cross-tenant access or sync change matches an approved change'
        Remediation        = 'Confirm each change with the person who approved it. An attacker with admin rights can add a partner or a trusted tenant to keep access that survives password resets, or enable cross-tenant sync to plant accounts. If unexpected: remove the partner relationship (Microsoft 365 admin center > Settings > Partner relationships) or the cross-tenant setting (Entra admin center > Entra ID > External Identities > Cross-tenant access settings), then review what the partner or tenant accessed.'
        EvidenceSource     = 'Graph /auditLogs/directoryAudits'
        PermissionRequired = 'AuditLog.Read.All, Directory.Read.All'
        Limitations        = "$retentionNote Covers delegated admin (DAP) partner additions and cross-tenant access and identity sync settings. Granular delegated admin (GDAP) relationships are approved through Partner Center and are not confirmed to appear in this log; review standing partner access under Settings > Partner relationships. $cleanResultNote"
    }
    Add-IndicatorSetting @settingParams
}

# ==================================================================
# IDENTITY PROTECTION SCOPE (#1056)
# ==================================================================
if ($Scope -in @('All', 'IdentityRisk')) {
    function Get-IdentityRiskItem {
        <#
        .SYNOPSIS
            Reads one Identity Protection collection completely, with coverage.
        .DESCRIPTION
            A hunt must read every page or say it could not: a failed or capped
            read yields incomplete coverage, so the check reports Unknown.
        #>
        [CmdletBinding()]
        [OutputType([PSCustomObject])]
        param(
            [Parameter(Mandatory)]
            [string]$Path,

            [Parameter(Mandatory)]
            [string]$Filter,

            [Parameter(Mandatory)]
            [string]$Label
        )

        $items = [System.Collections.Generic.List[object]]::new()
        $errors = [System.Collections.Generic.List[string]]::new()
        $examined = 0
        $uri = $Path + '?$filter=' + [uri]::EscapeDataString($Filter)
        try {
            $response = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri $uri -MaxPages 200 -ErrorAction Stop
            foreach ($item in @($response['value'])) {
                if ($null -ne $item) { $items.Add($item) }
            }
            $examined = 1
        }
        catch {
            $errors.Add("Query for $Label failed: $($_.Exception.Message)")
        }
        [PSCustomObject]@{
            Items    = $items
            Coverage = New-CollectionCoverage -Scope 'Identity Protection queries' -Total 1 -Examined $examined -Errors $errors
        }
    }

    $riskSince = (Get-Date).ToUniversalTime().AddDays(-$LookbackDays).ToString('yyyy-MM-ddTHH:mm:ssZ')
    $riskCategory = 'Identity Protection Indicators'
    $riskPortal = 'Entra admin center > ID Protection'

    # Entra ID P2 is needed for full risky user and risk detection data. When
    # the licence cannot be read, the checks still run; a refusal then shows as
    # Unknown rather than being guessed as NotLicensed.
    $hasP2 = $null
    try {
        $skus = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/subscribedSkus?$select=capabilityStatus,servicePlans' -ErrorAction Stop 3>$null
        $hasP2 = $false
        foreach ($sku in @($skus['value'])) {
            if ((Get-AuditValue -Item $sku -Name 'capabilityStatus') -ne 'Enabled') { continue }
            foreach ($plan in @(Get-AuditValue -Item $sku -Name 'servicePlans')) {
                if ((Get-AuditValue -Item $plan -Name 'servicePlanName') -eq 'AAD_PREMIUM_P2') { $hasP2 = $true }
            }
        }
    }
    catch {
        Write-Verbose "Could not read licences for Identity Protection: $($_.Exception.Message)"
    }

    $riskyStateFilter = "riskState eq 'atRisk' or riskState eq 'confirmedCompromised'"

    # ---- IOC-RISKYUSER-001 ----
    $riskyUserParams = @{
        CheckId            = 'IOC-RISKYUSER-001'
        Category           = $riskCategory
        Setting            = 'Users at risk or confirmed compromised'
        RecommendedValue   = 'No user is confirmed compromised or at medium or high risk'
        PermissionRequired = 'IdentityRiskyUser.Read.All'
    }
    if ($hasP2 -eq $false) {
        $settingParams = $riskyUserParams + @{
            CurrentValue = 'Not evaluated: the tenant has no Entra ID P2 licence'
            Status       = 'NotLicensed'
            Remediation  = 'Risky user data needs Entra ID P2 (included in Microsoft 365 E5). Without it, review risky sign-ins in the Entra admin center reports that your licence includes.'
        }
        Add-Setting @settingParams
    }
    else {
        $riskyUsers = Get-IdentityRiskItem -Path '/v1.0/identityProtection/riskyUsers' -Filter $riskyStateFilter -Label 'risky users'
        $confirmed = $false
        $riskyUserHits = foreach ($user in $riskyUsers.Items) {
            $state = "$(Get-AuditValue -Item $user -Name 'riskState')"
            $level = "$(Get-AuditValue -Item $user -Name 'riskLevel')"
            if ($state -ne 'confirmedCompromised' -and $level -notin @('high', 'medium')) { continue }
            if ($state -eq 'confirmedCompromised') { $confirmed = $true }
            $name = "$(Get-AuditValue -Item $user -Name 'userPrincipalName')"
            if (-not $name) { $name = "$(Get-AuditValue -Item $user -Name 'id')" }
            $detail = "Risk state $state, level $level"
            $riskDetail = "$(Get-AuditValue -Item $user -Name 'riskDetail')"
            if ($riskDetail -and $riskDetail -ne 'none') { $detail += " ($riskDetail)" }
            [PSCustomObject][ordered]@{
                Time   = ConvertTo-IndicatorTime -Value (Get-AuditValue -Item $user -Name 'riskLastUpdatedDateTime')
                Actor  = 'Entra ID Protection'
                Target = $name
                Detail = $detail
            }
        }
        $settingParams = $riskyUserParams + @{
            Coverage       = $riskyUsers.Coverage
            Indicators     = @($riskyUserHits)
            HitStatus      = if ($confirmed) { 'Fail' } else { 'Warning' }
            Window         = 'current risk state'
            Remediation    = "Investigate each user in $riskPortal > Risky users. For a real compromise: reset the password, revoke sessions, review MFA methods and inbox rules, then confirm compromise so Microsoft learns from it. Dismiss the risk only after the investigation shows it was benign."
            EvidenceSource = 'Graph /identityProtection/riskyUsers'
            Limitations    = "Lists users currently at medium or high risk and users confirmed compromised; low-risk users and users whose risk was already remediated or dismissed are not listed. $cleanResultNote"
        }
        Add-IndicatorSetting @settingParams
    }

    # ---- IOC-RISKYSP-001 ----
    # Workload Identities Premium gives full detail; tenants without it still get
    # the detections with less detail, so this check is never NotLicensed.
    $riskySps = Get-IdentityRiskItem -Path '/v1.0/identityProtection/riskyServicePrincipals' -Filter $riskyStateFilter -Label 'risky service principals'
    $spConfirmed = $false
    $riskySpHits = foreach ($servicePrincipal in $riskySps.Items) {
        $state = "$(Get-AuditValue -Item $servicePrincipal -Name 'riskState')"
        $level = "$(Get-AuditValue -Item $servicePrincipal -Name 'riskLevel')"
        # Same threshold as IOC-RISKYUSER-001: low risk is left to the portal.
        if ($state -ne 'confirmedCompromised' -and $level -notin @('high', 'medium')) { continue }
        if ($state -eq 'confirmedCompromised') { $spConfirmed = $true }
        $name = "$(Get-AuditValue -Item $servicePrincipal -Name 'displayName')"
        $appId = "$(Get-AuditValue -Item $servicePrincipal -Name 'appId')"
        if (-not $name) { $name = $appId }
        $detail = "Risk state $state, level $level"
        if ($appId) { $detail += ", app ID $appId" }
        [PSCustomObject][ordered]@{
            Time   = ConvertTo-IndicatorTime -Value (Get-AuditValue -Item $servicePrincipal -Name 'riskLastUpdatedDateTime')
            Actor  = 'Entra ID Protection'
            Target = $name
            Detail = $detail
        }
    }
    $settingParams = @{
        CheckId            = 'IOC-RISKYSP-001'
        Category           = $riskCategory
        Setting            = 'Service principals at risk or confirmed compromised'
        Coverage           = $riskySps.Coverage
        Indicators         = @($riskySpHits)
        HitStatus          = if ($spConfirmed) { 'Fail' } else { 'Warning' }
        Window             = 'current risk state'
        RecommendedValue   = 'No service principal is confirmed compromised or at medium or high risk'
        Remediation        = "Investigate each service principal in $riskPortal > Risky workload identities. For a real compromise: remove credentials you did not add, rotate the rest, review the permissions and sign-in logs of the application, and disable it if it is not needed."
        EvidenceSource     = 'Graph /identityProtection/riskyServicePrincipals'
        PermissionRequired = 'IdentityRiskyServicePrincipal.Read.All'
        Limitations        = "Lists service principals currently at medium or high risk and those confirmed compromised; low-risk service principals are not listed. Full detail on risky service principals needs Workload Identities Premium; without it detections can arrive with limited detail. Risk that was remediated or dismissed is not listed. $cleanResultNote"
    }
    Add-IndicatorSetting @settingParams

    # ---- IOC-RISKEVENT-001 ----
    $riskEventParams = @{
        CheckId            = 'IOC-RISKEVENT-001'
        Category           = $riskCategory
        Setting            = 'High-risk and token-theft risk detections'
        RecommendedValue   = 'Every high-risk or token-theft detection has been investigated'
        PermissionRequired = 'IdentityRiskEvent.Read.All'
    }
    if ($hasP2 -eq $false) {
        $settingParams = $riskEventParams + @{
            CurrentValue = 'Not evaluated: the tenant has no Entra ID P2 licence'
            Status       = 'NotLicensed'
            Remediation  = 'Risk detections need Entra ID P2 (included in Microsoft 365 E5). Without it, review risky sign-ins in the Entra admin center reports that your licence includes.'
        }
        Add-Setting @settingParams
    }
    else {
        # Token theft and adversary-in-the-middle are reported at any risk level.
        $tokenTheftTypes = @('anomalousToken', 'tokenIssuerAnomaly', 'attackerinTheMiddle')
        $detections = Get-IdentityRiskItem -Path '/v1.0/identityProtection/riskDetections' -Filter "detectedDateTime ge $riskSince" -Label 'risk detections'
        $detectionHits = foreach ($detection in $detections.Items) {
            $type = "$(Get-AuditValue -Item $detection -Name 'riskEventType')"
            $level = "$(Get-AuditValue -Item $detection -Name 'riskLevel')"
            $state = "$(Get-AuditValue -Item $detection -Name 'riskState')"
            if ($state -eq 'dismissed') { continue }
            if ($level -ne 'high' -and $type -notin $tokenTheftTypes) { continue }
            $location = Get-AuditValue -Item $detection -Name 'location'
            $place = @("$(Get-AuditValue -Item $location -Name 'city')", "$(Get-AuditValue -Item $location -Name 'countryOrRegion')") | Where-Object { $_ }
            $detail = "$type, level $level, state $state"
            if ($place) { $detail += ", from $($place -join ', ')" }
            $name = "$(Get-AuditValue -Item $detection -Name 'userPrincipalName')"
            if (-not $name) { $name = "$(Get-AuditValue -Item $detection -Name 'userId')" }
            [PSCustomObject][ordered]@{
                Time      = ConvertTo-IndicatorTime -Value (Get-AuditValue -Item $detection -Name 'detectedDateTime')
                Actor     = 'Entra ID Protection'
                Target    = $name
                Detail    = $detail
                IpAddress = "$(Get-AuditValue -Item $detection -Name 'ipAddress')"
            }
        }
        $settingParams = $riskEventParams + @{
            Coverage       = $detections.Coverage
            Indicators     = @($detectionHits)
            HitStatus      = 'Warning'
            Window         = "the last $LookbackDays days"
            Remediation    = "Investigate each detection in $riskPortal > Risk detections. A token-theft or adversary-in-the-middle detection means a session token may be in an attacker's hands: revoke the user's sessions, reset the password, and review what the account did from the flagged IP address."
            EvidenceSource = 'Graph /identityProtection/riskDetections'
            Limitations    = "Lists high-risk detections and token-theft or adversary-in-the-middle detections at any level; dismissed detections are left out. Entra keeps risk detections for 90 days. $cleanResultNote"
        }
        Add-IndicatorSetting @settingParams
    }
}

# ==================================================================
# AUDIT LOG SCOPE (#1110)
# ==================================================================
if ($Scope -in @('All', 'AuditLog')) {
    $auditEnd = (Get-Date).ToUniversalTime()
    $auditStart = $auditEnd.AddDays(-$LookbackDays)
    $auditSearch = @{
        StartDate  = $auditStart
        EndDate    = $auditEnd
        RecordType = 'ExchangeAdmin'
        Operations = @('Set-AdminAuditLogConfig', 'Set-OrganizationConfig', 'Set-Mailbox', 'Set-MailboxAuditBypassAssociation')
        MaxSeconds = 600
    }
    $auditLog = Get-AuditLogRecord @auditSearch
    $ualErrors = [System.Collections.Generic.List[string]]::new([string[]]@($auditLog.Errors))
    if ($ualErrors -match '^(Stopped after|One search returns)') {
        $ualErrors.Add('Run again with a shorter -CompromiseLookbackDays.')
    }

    $getParameter = {
        param($data, $name)
        foreach ($parameter in @($data.Parameters)) {
            if ($null -ne $parameter -and "$($parameter.Name)" -eq $name) { return "$($parameter.Value)" }
        }
        return $null
    }
    $isFalse = { param($value) "$value" -match '^\$?(false|0)$' }
    $isTrue = { param($value) "$value" -match '^\$?(true|1)$' }

    $auditOffHits = [System.Collections.Generic.List[object]]::new()
    $parsed = 0
    $parseErrors = 0
    foreach ($record in $auditLog.Records) {
        try { $data = "$($record.AuditData)" | ConvertFrom-Json -ErrorAction Stop }
        catch { $parseErrors++; continue }
        $parsed++
        if ("$($data.ResultStatus)" -eq 'False') { continue }

        $operation = "$($data.Operation)"
        $identity = & $getParameter $data 'Identity'
        if (-not $identity) { $identity = "$($data.ObjectId)" }
        $detail = $null
        switch ($operation) {
            'Set-AdminAuditLogConfig' {
                if (& $isFalse (& $getParameter $data 'UnifiedAuditLogIngestionEnabled')) { $detail = 'Unified audit log ingestion switched off'; $identity = 'organisation' }
            }
            'Set-OrganizationConfig' {
                if (& $isTrue (& $getParameter $data 'AuditDisabled')) { $detail = 'Mailbox auditing switched off for the organisation'; $identity = 'organisation' }
            }
            'Set-Mailbox' {
                if (& $isFalse (& $getParameter $data 'AuditEnabled')) { $detail = 'Mailbox auditing switched off for this mailbox' }
            }
            'Set-MailboxAuditBypassAssociation' {
                if (& $isTrue (& $getParameter $data 'AuditBypassEnabled')) { $detail = 'Mailbox audit bypass enabled, so this account''s mailbox actions are not logged' }
            }
        }
        if ($detail) {
            $auditOffHits.Add([PSCustomObject][ordered]@{
                    Time      = ConvertTo-IndicatorTime -Value $data.CreationTime
                    Actor     = "$($data.UserId)"
                    Target    = "$identity"
                    Detail    = $detail
                    IpAddress = "$($data.ClientIP)"
                })
        }
    }
    if ($parseErrors -gt 0) { $ualErrors.Add("$parseErrors audit record(s) could not be read.") }
    $ualCoverage = New-CollectionCoverage -Scope 'audit records' -Total $auditLog.Records.Count -Examined $parsed -Errors $ualErrors

    $settingParams = @{
        CheckId            = 'IOC-AUDITOFF-001'
        Category           = 'Audit Log Indicators'
        Setting            = 'Audit logging switched off or bypassed'
        Coverage           = $ualCoverage
        Indicators         = $auditOffHits
        HitStatus          = 'Fail'
        Window             = "the last $LookbackDays days"
        RecommendedValue   = 'Audit logging stays on for the organisation and every mailbox'
        Remediation        = 'Turning audit logging off is a common way to hide what happens next. Confirm each change with the person who made it. If unexpected: turn auditing back on (Set-AdminAuditLogConfig -UnifiedAuditLogIngestionEnabled $true, Set-OrganizationConfig -AuditDisabled $false, Set-Mailbox -AuditEnabled $true, Set-MailboxAuditBypassAssociation -AuditBypassEnabled $false), reset the actor account, and treat the time since the change as unaudited.'
        EvidenceSource     = 'Search-UnifiedAuditLog (ExchangeAdmin)'
        PermissionRequired = 'Exchange Online: View-Only Audit Logs (Compliance Management role group)'
        Limitations        = "Once unified audit ingestion is switched off, later events are not recorded, so this search cannot see them; the record of switching it off may be the last one. The current settings are checked by EXO-AUDIT-001 and EXO-AUDIT-002. $cleanResultNote"
    }
    Add-IndicatorSetting @settingParams
}

# ------------------------------------------------------------------
# Output
# ------------------------------------------------------------------
Export-SecurityConfigReport -Settings @($settings) -OutputPath $OutputPath -ServiceLabel 'Compromise Indicators'
