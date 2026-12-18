# Exercise the real CSV and HTML payload paths with synthetic policies only.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', 'summary', Justification='Consumed by the dot-sourced Build-SectionHtml.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification='Stub Import-Module in the isolated fixture process so no Graph SDK is needed.')]
[CmdletBinding()]
param([Parameter(Mandatory)][string]$AssessmentFolder, [switch]$Html, [switch]$ImpactDemo)
$ErrorActionPreference = 'Stop'
$src = "$PSScriptRoot/../../src/M365-Assess"
. "$src/Orchestrator/AssessmentHelpers.ps1"
. "$src/Common/ReportSources.ps1"
. "$src/Common/Build-ReportData.ps1"
function New-TestPolicy {
    param([string]$Name, [string[]]$Controls, [string[]]$Clients = @('all'))
    @{
        id = "policy-$Name"
        displayName = $Name
        state = 'enabled'
        conditions = @{
            users = @{ includeUsers = @('All') }
            applications = @{ includeApplications = @('All') }
            clientAppTypes = $Clients
        }
        grantControls = @{ operator = 'AND'; builtInControls = $Controls }
        sessionControls = @{}
    }
}
$exception = '11111111-1111-1111-1111-111111111111'
$operatorId = '33333333-3333-3333-3333-333333333333'
$roleGroup = '44444444-4444-4444-4444-444444444444'
$adminId = '55555555-5555-5555-5555-555555555555'
$roleId = '62e90394-69f5-4237-9190-012177145e10'
$helpdeskId = '729827e3-9c14-49f7-bb1b-9608f156bbb8'
$helpdeskGroup = 'aaaaaaaa-1111-2222-3333-444444444444'
$legacy = New-TestPolicy -Name 'Block legacy authentication' -Controls block -Clients exchangeActiveSync,other
$legacy.conditions.users.excludeUsers = @($exception)
$backup = New-TestPolicy -Name 'Restricted accounts' -Controls block -Clients exchangeActiveSync
$backup.conditions.users.includeUsers = @($exception)
$modern = New-TestPolicy -Name 'Require MFA for staff' -Controls mfa -Clients browser,mobileAppsAndDesktopClients
$modern.conditions.users.excludeGroups = @('22222222-2222-2222-2222-222222222222')
$device = New-TestPolicy -Name 'Managed devices' -Controls compliantDevice -Clients mobileAppsAndDesktopClients
$device.sessionControls.signInFrequency = @{ isEnabled = $true; value = 8; type = 'hours' }
$risk = New-TestPolicy -Name 'Block high-risk browser sign-ins' -Controls block -Clients browser
$risk.conditions.signInRiskLevels = @('high')
$choice = New-TestPolicy -Name 'Partner portal' -Controls mfa,domainJoinedDevice -Clients browser
$choice.grantControls.operator = 'OR'
$choice.conditions.applications.includeApplications = @('Partner portal')
$choice.conditions.users = @{includeRoles = @($roleId)}
$pilot = New-TestPolicy -Name 'Pilot hardware keys' -Controls @() -Clients browser
$pilot.state = 'enabledForReportingButNotEnforced'
$pilot.grantControls.authenticationStrength = @{ id = '00000000-0000-0000-0000-000000000004'; displayName = 'Phishing-resistant MFA' }
$off = New-TestPolicy -Name 'Retired baseline' -Controls mfa
$off.state = 'disabled'
$off.conditions.users.excludeRoles = @($roleId)
$syntheticPolicies = @($legacy,$backup,$modern,$device,$risk,$choice,$pilot,$off)
if ($ImpactDemo) {
    # Show an all-client requirement alongside an explicit legacy block and
    # a group with both overlapping exclusions and alternative coverage.
    $supportId = '66666666-6666-6666-6666-666666666666'
    $partnerId = '77777777-7777-7777-7777-777777777777'
    $privileged = New-TestPolicy -Name 'Require MFA for administrators' -Controls mfa
    $privileged.conditions.users = @{includeRoles = @($roleId)}
    $modern.conditions.users.excludeUsers = @($exception)
    $continuity = New-TestPolicy -Name 'Secondary legacy block' -Controls block -Clients exchangeActiveSync,other
    $continuity.conditions.users.includeUsers = @($adminId)
    $syntheticPolicies += @($privileged,$continuity)
}
function Get-MgContext { @{ TenantId = 'test' } }
function Get-MgIdentityConditionalAccessPolicy { param([switch]$All) $syntheticPolicies }
function Import-Module { param($Name) }
function Invoke-GraphReadBatch {
    param($Requests)
    @{
        $exception = @{ status = 200; body = @{ userPrincipalName = 'recovery@example.test' } }
        $roleId = @{ status = 200; body = @{ displayName = 'Global Administrator' } }
        '22222222-2222-2222-2222-222222222222' = @{ status = 200; body = @{ displayName = 'Support rotation' } }
    }
}
function Invoke-MgGraphRequest {
    param($Method,$Uri,$Body)
    if ($Uri -like '*identitySecurityDefaultsEnforcementPolicy*') { return @{isEnabled = $false} }
    if ($Uri -like '*conditionalAccess/policies*') { return @{ value = $syntheticPolicies } }
    if ($Uri -like '/v1.0/users?*') {
        return @{value = @(
            @{ id = $operatorId; displayName = 'Alex Morgan'; userPrincipalName = 'alex@example.test'; userType = 'Member'; accountEnabled = $true }
            @{ id = $adminId; displayName = 'Morgan Patel'; userPrincipalName = 'morgan@example.test'; userType = 'Member'; accountEnabled = $true }
            @{ id = $exception; displayName = 'Recovery account'; userPrincipalName = 'recovery@example.test'; userType = 'Member'; accountEnabled = $false }
            if ($ImpactDemo) {
                @{ id = $supportId; displayName = 'Sam Lee'; userPrincipalName = 'sam@example.test'; userType = 'Member'; accountEnabled = $true }
                @{ id = $partnerId; displayName = 'Jo Ellis'; userPrincipalName = 'jo@partner.test'; userType = 'Guest'; accountEnabled = $true }
                @{ id = '88888888-8888-8888-8888-888888888888'; displayName = 'Anika Shah'; userPrincipalName = 'anika@partner.test'; userType = 'Guest'; accountEnabled = $true }
                @{ id = '99999999-9999-9999-9999-999999999999'; displayName = 'Former contractor'; userPrincipalName = 'former@partner.test'; userType = 'Guest'; accountEnabled = $false }
            }
        )}
    }
    if ($Uri -like '*roleAssignments?*expand*') {
        return @{value = @(
            @{ roleDefinitionId = $roleId; directoryScopeId = '/'; principalId = $roleGroup
                principal = @{ '@odata.type' = '#microsoft.graph.group'; displayName = 'Privileged operations' } }
            @{ roleDefinitionId = $roleId; directoryScopeId = '/'; principalId = $adminId }
            if ($ImpactDemo) {
                @{ roleDefinitionId = $helpdeskId; directoryScopeId = '/'; principalId = $helpdeskGroup
                    principal = @{ '@odata.type' = '#microsoft.graph.group'; displayName = 'Partner helpdesk' } }
            }
        )}
    }
    if ($Uri -like '*/roleDefinitions?*') {
        return @{value = @(
            @{id = $roleId; displayName = 'Global Administrator'}
            @{id = $helpdeskId; displayName = 'Helpdesk Administrator'}
        )}
    }
    if ($ImpactDemo -and $Uri -like "*/$helpdeskGroup/transitiveMembers*") {
        return @{value = @(@{id = $partnerId})}
    }
    if ($ImpactDemo -and $Uri -like '/v1.0/groups/22222222-*/transitiveMembers*') {
        return @{value = @(@{id = $operatorId},@{id = $supportId},@{id = $exception},@{id = $partnerId})}
    }
    if ($Uri -like '/v1.0/groups/*/transitiveMembers*') { return @{value = @(@{id = $operatorId})} }
    if ($Uri -like '*getByIds') { return @{ value = @($Body.ids | ForEach-Object { @{ id = $_ } }) } }
    return @{ value = @() }
}
function Update-CheckProgress { param($CheckId,$Setting,$Status) }
$summary = foreach ($entry in @(
    @{name = '05-Conditional-Access'; script = 'Get-ConditionalAccessReport'},
    @{name = '05b-CA-User-Assignments'; script = 'Get-CaUserAssignments'},
    @{name = '07c-CA-Security-Config'; script = 'Get-CASecurityConfig'}
)) {
    $file = $entry.name + '.csv'
    $rows = @(& "$src/Entra/$($entry.script).ps1")
    $null = Export-AssessmentCsv -Path "$AssessmentFolder/$file" -Data $rows -Label $entry.name
    [PSCustomObject]@{ FileName = $file; Collector = $entry.name; Section = 'Entra'; Status = 'Complete'; Items = $rows.Count }
}
$controlRegistry = @{}
foreach ($id in 'CA-LEGACYAUTH-001','CA-MFA-ALL-001','CA-MFA-ADMIN-001') {
    $controlRegistry[$id] = @{riskSeverity = 'Critical'; frameworks = @{}}
}
. "$src/Common/Build-SectionHtml.ps1" -IncludeReportExtras -SkipWorkbook
Add-PrivateReportRows -Stage $AssessmentFolder -Sources $sectionData['report-sources']
$sectionData.tenant = @([PSCustomObject]@{OrgDisplayName = 'Example · Synthetic policies'})
$params = @{
    SectionData = $sectionData
    AllFindings = $allCisFindings
    IncludeReportExtras = $true
    ReportRun = @{ includeReportSources = $true }
    ReportArtifacts = @()
    Collection = $collectionState
}
$assignment = Build-ReportDataJson @params
if ($Html) {
    . "$src/Common/Get-ReportTemplate.ps1"
    $demo = Get-ReportTemplate -ReportDataJson $assignment -Candidate -ReportTitle 'Conditional Access demo'
    $demo.Insert($demo.IndexOf('</head>'), '<script>if (!location.hash) location.hash = "conditional-access";</script>')
} else {
    $assignment.Substring('window.REPORT_DATA = '.Length).TrimEnd(';')
}
