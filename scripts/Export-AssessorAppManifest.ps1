<#
.SYNOPSIS
    Builds the requiredResourceAccess block for an assessor's multi-tenant app.
.DESCRIPTION
    An assessor who publishes one multi-tenant app can let customers grant every
    API permission through a single admin consent link, instead of running
    setup first. For that, the app's manifest must list the permissions in
    requiredResourceAccess. This script builds that block from the same
    permission list Grant-M365AssessConsent uses (PermissionDefinitions.ps1):
    the Microsoft Graph application permissions, the three Office 365 Exchange
    Online roles and Purview.ApplicationAccess.

    Permission IDs are looked up on the resource service principals in the
    tenant you are connected to. They are the same in every tenant, so any
    Graph session that can read service principals works (for example an
    existing M365-Assess app-only connection with Application.Read.All).
    The script only reads; it changes nothing.

    Paste the output into the app registration's Manifest, replacing the
    existing "requiredResourceAccess" value. Directory roles and Exchange role
    groups can't be granted through consent: customers still assign those with
    Grant-M365AssessConsent -MultiTenantApp.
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
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath = (Join-Path -Path (Get-Location) -ChildPath 'requiredResourceAccess.json')
)

$ErrorActionPreference = 'Stop'

. (Join-Path -Path $PSScriptRoot -ChildPath '../src/M365-Assess/Setup/PermissionDefinitions.ps1')

if (-not (Get-MgContext)) {
    throw 'Connect to Microsoft Graph first (any tenant), for example: Connect-MgGraph -Scopes Application.Read.All'
}

# Resource apps and the application roles the assessment needs on each.
$resources = @(
    [PSCustomObject]@{
        Name  = 'Microsoft Graph'
        AppId = '00000003-0000-0000-c000-000000000000'
        Roles = @($script:RequiredGraphPermissions | ForEach-Object { $_.Name })
    }
    [PSCustomObject]@{
        Name  = 'Office 365 Exchange Online'
        AppId = '00000002-0000-0ff1-ce00-000000000000'
        Roles = @('Exchange.ManageAsApp', 'Organization.Read.All', 'MailboxSettings.Read')
    }
    [PSCustomObject]@{
        Name  = 'Microsoft Purview'
        AppId = '73c2949e-da2d-457a-9607-fcc665198967'
        Roles = @('Purview.ApplicationAccess')
    }
)

$missing = [System.Collections.Generic.List[string]]::new()
$requiredResourceAccess = foreach ($resource in $resources) {
    $resourceSp = Get-MgServicePrincipal -Filter "appId eq '$($resource.AppId)'" | Select-Object -First 1
    if (-not $resourceSp) {
        $missing.Add("$($resource.Name) (service principal not found in this tenant)")
        continue
    }
    $access = foreach ($roleName in ($resource.Roles | Sort-Object -Unique)) {
        $appRole = $resourceSp.AppRoles | Where-Object { $_.Value -eq $roleName -and $_.AllowedMemberTypes -contains 'Application' } | Select-Object -First 1
        if (-not $appRole) {
            $missing.Add("$($resource.Name): $roleName")
            continue
        }
        [ordered]@{ id = [string]$appRole.Id; type = 'Role' }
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
