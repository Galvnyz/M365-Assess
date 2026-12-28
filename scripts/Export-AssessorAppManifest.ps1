<#
.SYNOPSIS
    Builds the requiredResourceAccess block for an assessor's multi-tenant app.
.DESCRIPTION
    An assessor who publishes one multi-tenant app can let customers grant every
    API permission through a single admin consent link, instead of running
    setup first. For that, the app's manifest must list the permissions in
    requiredResourceAccess. This script builds that block from the same
    permission list Grant-M365AssessConsent uses (PermissionDefinitions.ps1).
    It includes Microsoft Graph application permissions and Exchange.ManageAsApp
    for the Exchange Online and Security & Compliance (Microsoft Purview)
    PowerShell connections. In GCC High and DoD each connection has its own grant.

    Use a Graph session with Application.Read.All in a tenant of the same cloud as
    the customers. It must expose every listed resource's service principal. The script reads their enabled application
    roles and checks the Exchange role IDs before writing the file. It does
    not change the tenant.

    Paste the output into the app registration's Manifest, replacing the
    existing "requiredResourceAccess" value. Directory roles and Exchange role
    groups can't be granted through consent: customers still assign those with
    Grant-M365AssessConsent -MultiTenantApp.
.PARAMETER M365Environment
    Cloud of the customers: commercial (default), gcc, gcchigh or dod.
.PARAMETER OutputPath
    File to write the JSON array to. Default: requiredResourceAccess.json in the
    current folder.
.EXAMPLE
    PS> Connect-MgGraph -TenantId 'contoso.onmicrosoft.com' -Scopes 'Application.Read.All'
    PS> ./scripts/Export-AssessorAppManifest.ps1 -OutputPath "$HOME/Documents/requiredResourceAccess.json"

    Writes the requiredResourceAccess array to paste into the assessor app's manifest.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateSet('commercial', 'gcc', 'gcchigh', 'dod')]
    [string]$M365Environment = 'commercial',

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath = (Join-Path -Path (Get-Location) -ChildPath 'requiredResourceAccess.json')
)

$ErrorActionPreference = 'Stop'

. (Join-Path -Path $PSScriptRoot -ChildPath '../src/M365-Assess/Setup/PermissionDefinitions.ps1')

if (-not (Get-MgContext)) {
    throw 'Connect to Microsoft Graph first (any tenant), for example: Connect-MgGraph -Scopes Application.Read.All'
}

# In GCC High and DoD, Exchange and Security & Compliance use the same role name on different resources.
$resources = @(
    [PSCustomObject]@{
        Name  = 'Microsoft Graph'
        AppId = '00000003-0000-0000-c000-000000000000'
        Roles = @($script:RequiredGraphPermissions | Sort-Object -Property { $_.Name } -Unique)
    }
    foreach ($permission in (Get-RequiredServicePermission -Government:($M365Environment -in 'gcchigh', 'dod'))) {
        [PSCustomObject]@{
            Name  = $permission.Resource
            AppId = $permission.AppId
            Roles = @($permission)
        }
    }
)

$missing = [System.Collections.Generic.List[string]]::new()
$requiredResourceAccess = foreach ($resource in $resources) {
    $resourceSp = Get-MgServicePrincipal -Filter "appId eq '$($resource.AppId)'" -Property AppId,AppRoles | Select-Object -First 1
    if (-not $resourceSp) {
        $missing.Add("$($resource.Name) ($($resource.AppId)) service principal not found in this tenant")
        continue
    }
    $access = foreach ($role in $resource.Roles) {
        $roleId = $role['RoleId']
        $matchesForRole = @($resourceSp.AppRoles | Where-Object {
            $_.Value -eq $role.Name -and $_.IsEnabled -and $_.AllowedMemberTypes -contains 'Application' -and
                $_.Id -and (-not $roleId -or $_.Id -eq $roleId)
        })
        if ($matchesForRole.Count -ne 1) {
            $expected = if ($roleId) { "$($role.Name) ($roleId)" } else { $role.Name }
            $missing.Add("$($resource.Name) expected one enabled application role for $expected, found $($matchesForRole.Count)")
            continue
        }
        [ordered]@{ id = [string]$matchesForRole[0].Id; type = 'Role' }
    }
    [ordered]@{
        resourceAppId  = $resource.AppId
        resourceAccess = @($access)
    }
}

if ($missing.Count -gt 0) {
    throw "Could not resolve: $($missing -join '; ')"
}

$json = ConvertTo-Json -InputObject @($requiredResourceAccess) -Depth 5
Set-Content -Path $OutputPath -Value $json -Encoding utf8

$counts = ($requiredResourceAccess | ForEach-Object { "$(@($_.resourceAccess).Count)" }) -join ' + '
Write-Host "Wrote requiredResourceAccess ($counts application permissions) to $OutputPath" -ForegroundColor Green
Write-Host 'Paste it into the app registration Manifest as the value of "requiredResourceAccess".' -ForegroundColor White
