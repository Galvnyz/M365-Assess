<#
.SYNOPSIS
    Evaluates separation of duties for critical Entra ID admin roles.
.DESCRIPTION
    Checks that at least two people hold Global Administrator and that nobody holds
    both Global Administrator and Privileged Role Administrator. People are counted
    directly and through groups, the same way as ENTRA-ADMIN-001. Service principals
    and partner groups that hold either role are named separately (#1312).

    Requires an active Microsoft Graph connection with RoleManagement.Read.Directory
    and Directory.Read.All permissions.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned
    to the pipeline.
.EXAMPLE
    PS> .\Entra\Get-EntraSoDConfig.ps1

    Displays separation of duties evaluation results.
.EXAMPLE
    PS> .\Entra\Get-EntraSoDConfig.ps1 -OutputPath '.\entra-sod-config.csv'

    Exports the evaluation to CSV.
.NOTES
    Author:  Daren9m
    CMMC:    AC.L2-3.1.4 — Separation of Duties
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath
)
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')


$ErrorActionPreference = 'Stop'

$_scriptDir = if ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path } else { $PSScriptRoot }
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\SecurityConfigHelper.ps1')
. (Join-Path -Path $_scriptDir -ChildPath 'EntraHelpers.ps1')

$ctx = Initialize-SecurityConfig
$settings = $ctx.Settings


# ------------------------------------------------------------------
# Well-known role template IDs
# ------------------------------------------------------------------
$globalAdminRoleId = '62e90394-69f5-4237-9190-012177145e10'
$privRoleAdminRoleId = 'e8611ab8-c189-46e8-94e1-60213ab1f814'

# Who holds a role: people directly and through groups, then everything else by kind.
# ------------------------------------------------------------------
function Get-RoleHolder {
    param([string]$RoleId)
    $response = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri "/v1.0/roleManagement/directory/roleAssignments?`$filter=roleDefinitionId eq '$RoleId'&`$top=999&`$expand=principal" -ErrorAction Stop
    $principals = @(foreach ($assignment in @($response['value'] | Where-Object { $_ })) {
        $principal = if ($assignment['principal']) { $assignment['principal'] } else { @{} }
        $principal['id'] = [string]$assignment['principalId']
        if (-not $principal['displayName']) { $principal['displayName'] = if ($principal['userPrincipalName']) { $principal['userPrincipalName'] } else { $principal['id'] } }
        $principal
    })
    $partnerGroups = [System.Collections.Generic.List[object]]::new()
    $people = @(Expand-RoleMemberUsers -Members @($principals | Where-Object { $_['@odata.type'] -ne '#microsoft.graph.servicePrincipal' }) -ExternalGroup $partnerGroups)
    @{
        People     = $people
        Apps       = @($principals | Where-Object { $_['@odata.type'] -eq '#microsoft.graph.servicePrincipal' } | Sort-Object -Property { $_['id'] } -Unique)
        Partners   = @($partnerGroups)
        Principals = @($principals | ForEach-Object { $_['id'] }) + @($people | ForEach-Object { $_['id'] }) | Select-Object -Unique
        BreakGlass = @(Get-BreakGlassAccounts -Users $people).Count
    }
}

function Get-RoleHolderText {
    param([string]$Role, [hashtable]$Holder)
    $names = { param($items) $list = @($items | ForEach-Object { $_['displayName'] } | Sort-Object); if ($list.Count) { " ($($list -join ', '))" } }
    $parts = @("$($Holder.People.Count) people$(& $names $Holder.People)")
    if ($Holder.BreakGlass) { $parts[0] += ", $($Holder.BreakGlass) of them emergency access" }
    if ($Holder.Apps.Count) { $parts += "$($Holder.Apps.Count) service principal(s)$(& $names $Holder.Apps)" }
    if ($Holder.Partners.Count) { $parts += "$($Holder.Partners.Count) partner group(s)$(& $names $Holder.Partners), whose members are in another tenant" }
    "${Role}: $($parts -join '; ')"
}

# ------------------------------------------------------------------
# 1. Check Global Admin and Privileged Role Admin assignments
# ------------------------------------------------------------------
try {
    Write-Verbose 'Checking Global Administrator and Privileged Role Administrator holders...'
    $gaHolders = Get-RoleHolder -RoleId $globalAdminRoleId
    $praHolders = Get-RoleHolder -RoleId $privRoleAdminRoleId

    # Check separation: nobody, person or app, should hold both roles
    $overlap = @($gaHolders.Principals | Where-Object { $_ -in $praHolders.Principals })
    $overlapNames = @(@($gaHolders.People) + @($gaHolders.Apps) + @($gaHolders.Partners) | Where-Object { $_['id'] -in $overlap } | ForEach-Object { $_['displayName'] } | Select-Object -Unique)

    # Pass criteria: at least 2 people with Global Administrator and nobody holding both roles.
    # Having no Privileged Role Administrator does not break separation (#1240).
    $separated = ($gaHolders.People.Count -ge 2) -and ($overlap.Count -eq 0)

    $settingParams = @{
        Category         = 'Separation of Duties'
        Setting          = 'Critical Role Separation (Global Admin vs Privileged Role Admin)'
        CurrentValue     = "$(Get-RoleHolderText -Role 'Global Administrator' -Holder $gaHolders). $(Get-RoleHolderText -Role 'Privileged Role Administrator' -Holder $praHolders). Held by both: $(if ($overlapNames.Count) { $overlapNames -join ', ' } elseif ($overlap.Count) { $overlap.Count } else { 'nobody' })"
        RecommendedValue = 'At least 2 Global Admins, no user holding both roles'
        Status           = if ($separated) { 'Pass' } else { 'Fail' }
        CheckId          = 'ENTRA-SOD-001'
        Remediation      = 'Ensure Global Administrator and Privileged Role Administrator roles are assigned to separate accounts. Entra admin center > Identity > Roles & admins. Enable PIM approval workflows for role activation.'
        Evidence         = [PSCustomObject]@{
            GlobalAdministrators         = @($gaHolders.People | ForEach-Object { $_['displayName'] })
            PrivilegedRoleAdministrators = @($praHolders.People | ForEach-Object { $_['displayName'] })
            ServicePrincipals            = @(@($gaHolders.Apps) + @($praHolders.Apps) | ForEach-Object { $_['displayName'] } | Select-Object -Unique)
            PartnerGroups                = @(@($gaHolders.Partners) + @($praHolders.Partners) | ForEach-Object { $_['displayName'] } | Select-Object -Unique)
            HeldByBoth                   = $overlapNames
        }
        Limitations      = if ($gaHolders.BreakGlass) { "ENTRA-ADMIN-001 leaves the $($gaHolders.BreakGlass) emergency access account(s) out of its count." } else { '' }
    }
    Add-Setting @settingParams
}
catch {
    $gapParams = @{
        Source             = 'Global Administrator and Privileged Role Administrator assignments'
        Reason             = "$_"
        CheckId            = 'ENTRA-SOD-001'
        Category           = 'Separation of Duties'
        SettingName        = @{ 'ENTRA-SOD-001' = 'Critical Role Separation (Global Admin vs Privileged Role Admin)' }
        PermissionRequired = 'RoleManagement.Read.Directory and Directory.Read.All'
    }
    Register-EvidenceGap @gapParams
    if ($_.Exception.Message -notmatch '403|Forbidden|Authorization') {
        Write-Warning "Could not check separation of duties: $_"
    }
}

# ------------------------------------------------------------------
# Output results
# ------------------------------------------------------------------
Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'Entra SoD'
