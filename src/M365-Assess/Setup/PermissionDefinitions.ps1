# Permission definitions for Grant-M365AssessConsent
# These data tables define the exact permissions required by Invoke-M365Assessment.

# ==============================================================================
# GRAPH API PERMISSIONS
# Source: $sectionScopeMap from all sections, deduplicated
# ==============================================================================

$script:RequiredGraphPermissions = @(
    # -- Tenant ----------------------------------------------------------------
    @{ Name = 'Organization.Read.All';                   Sections = 'Tenant, Licensing, Hybrid, Inventory, ValueOpportunity, Compromise'; Reason = 'Tenant details, verified domains, hybrid config and license names' }
    @{ Name = 'Domain.Read.All';                         Sections = 'Tenant, Identity, Hybrid'               ; Reason = 'All domains registered in the tenant' }
    @{ Name = 'Group.Read.All';                          Sections = 'Tenant, Inventory'                      ; Reason = 'All groups including Microsoft 365 and security groups' }
    @{ Name = 'AccessReview.Read.All'; Sections = 'Identity'; Reason = 'Access review definitions and schedules' }
    @{ Name = 'Agreement.Read.All'; Sections = 'Identity'; Reason = 'Terms of use agreements (Conditional Access terms of use)' }
    @{ Name = 'DelegatedAdminRelationship.Read.All'; Sections = 'Identity'; Reason = 'Partner GDAP relationships and the roles they grant' }
    @{ Name = 'BackupRestore-Configuration.Read.All'; Sections = 'Identity'; Reason = 'Microsoft 365 Backup service status and protection policies' }
    @{ Name = 'CopilotPackages.Read.All'; Sections = 'Identity'; Reason = 'Copilot agent catalog (custom, shared and third-party agents)' }
    # -- Identity --------------------------------------------------------------
    @{ Name = 'User.Read.All';                           Sections = 'Tenant, Identity, Licensing, Inventory, SOC2'; Reason = 'User profiles, sign-in activity, license assignments' }
    @{ Name = 'AuditLog.Read.All';                       Sections = 'Identity, Inventory, SOC2, Compromise'; Reason = 'Sign-in activity and directory audit events' }
    @{ Name = 'UserAuthenticationMethod.Read.All';       Sections = 'Identity'                               ; Reason = 'MFA and passwordless authentication methods per user' }
    @{ Name = 'RoleManagement.Read.Directory';           Sections = 'Identity, SOC2'; Reason = 'Entra directory role assignments and PIM eligibility' }
    @{ Name = 'Policy.Read.All';                         Sections = 'Tenant, Identity, SOC2'; Reason = 'Conditional Access, auth methods, per-user MFA state, token lifetime, password policies' }
    @{ Name = 'Application.Read.All';                    Sections = 'Identity'                               ; Reason = 'App registrations, service principals, OAuth permission grants' }
    @{ Name = 'Directory.Read.All';                      Sections = 'Identity, SOC2, Compromise'; Reason = 'Devices, admin units, role templates' }
    @{ Name = 'IdentityRiskyUser.Read.All';              Sections = 'Compromise'                             ; Reason = 'Users Entra ID Protection rates at risk or confirmed compromised' }
    @{ Name = 'IdentityRiskyServicePrincipal.Read.All';  Sections = 'Compromise'                             ; Reason = 'Service principals Entra ID Protection rates at risk' }
    @{ Name = 'IdentityRiskEvent.Read.All';              Sections = 'Compromise'                             ; Reason = 'Identity Protection risk detections (token theft, high-risk sign-ins)' }
    # -- Intune ----------------------------------------------------------------
    @{ Name = 'DeviceManagementManagedDevices.Read.All'; Sections = 'Intune'                                 ; Reason = 'Managed device inventory and compliance state' }
    @{ Name = 'DeviceManagementConfiguration.Read.All';  Sections = 'Intune, Security'                       ; Reason = 'Configuration profiles, compliance policies, Multi-Admin Approval policies' }
    @{ Name = 'DeviceManagementServiceConfig.Read.All'; Sections = 'Intune'                                 ; Reason = 'Device enrollment restrictions, automatic enrollment, and Autopilot deployment profiles' }
    @{ Name = 'DeviceManagementRBAC.Read.All';           Sections = 'Security'                               ; Reason = 'Intune RBAC role definitions and assignments (scope tag audit)' }
    @{ Name = 'DeviceManagementApps.Read.All';           Sections = 'Security'                               ; Reason = 'Intune audit events including device wipe/retire/delete actions' }
    # -- Security --------------------------------------------------------------
    @{ Name = 'SecurityEvents.Read.All';                 Sections = 'Security, SOC2'; Reason = 'Secure Score, improvement actions, security alerts' }
    @{ Name = 'SecurityAlert.Read.All';                  Sections = 'SOC2'                                   ; Reason = 'Defender alerts for SOC 2 security monitoring evidence' }
    # -- Collaboration ---------------------------------------------------------
    @{ Name = 'SharePointTenantSettings.Read.All';       Sections = 'Collaboration'                          ; Reason = 'SharePoint and OneDrive tenant-level settings' }
    @{ Name = 'TeamSettings.Read.All';                   Sections = 'Collaboration'                          ; Reason = 'Teams tenant-level settings and policies' }
    @{ Name = 'TeamworkAppSettings.Read.All';            Sections = 'Collaboration'                          ; Reason = 'Teams app permission and setup policies' }
    @{ Name = 'OrgSettings-Forms.Read.All';             Sections = 'Collaboration'                          ; Reason = 'Microsoft Forms tenant-level settings' }
    # -- Inventory -------------------------------------------------------------
    @{ Name = 'Team.ReadBasic.All';                      Sections = 'Inventory'                              ; Reason = 'Enumerate all Teams' }
    @{ Name = 'TeamMember.Read.All';                     Sections = 'Inventory'                              ; Reason = 'Teams membership details' }
    @{ Name = 'Channel.ReadBasic.All';                   Sections = 'Inventory'                              ; Reason = 'Teams channels' }
    @{ Name = 'Reports.Read.All';                        Sections = 'Inventory, SOC2'; Reason = 'Microsoft 365 usage reports' }
    @{ Name = 'Sites.Read.All';                          Sections = 'Inventory'                              ; Reason = 'SharePoint site enumeration and metadata' }
)

# ==============================================================================
# APPLICATION PERMISSIONS FOR EXCHANGE AND SECURITY & COMPLIANCE POWERSHELL
# These grants have the same name but different resource and app role IDs.
# Office 365 Exchange Online covers both PowerShell connections in commercial and GCC tenants.
# Only GCC High and DoD need the second grant, for Security & Compliance PowerShell (#1452).
# Use Get-RequiredServicePermission to read the list that applies to one cloud.
# https://learn.microsoft.com/powershell/exchange/app-only-auth-powershell-v2#step-2-assign-api-permissions-to-the-application
# ==============================================================================

$script:RequiredServicePermissions = @(
    @{
        Resource = 'Office 365 Exchange Online'
        AppId    = '00000002-0000-0ff1-ce00-000000000000'
        Name     = 'Exchange.ManageAsApp'
        RoleId   = 'dc50a0fb-09a3-484d-be87-e023b12c6440'
        Service  = 'ExchangeOnline'
        Sections = 'Email, Security, Inventory, Compromise'
        Reason   = 'Exchange Online PowerShell for mail, Defender policies and audit evidence.'
        GovernmentOnly = $false
    }
    @{
        Resource = 'Microsoft Exchange Online Protection'
        AppId    = '00000007-0000-0ff1-ce00-000000000000'
        Name     = 'Exchange.ManageAsApp'
        RoleId   = '455e5cd2-84e8-4751-8344-5672145dfa17'
        Service  = 'Purview'
        Sections = 'Security, SOC2'
        Reason   = 'Purview Security & Compliance PowerShell for DLP, labels and retention.'
        GovernmentOnly = $true
    }
)

function Get-RequiredServicePermission {
    <#
    .SYNOPSIS
        Returns the Exchange and Purview PowerShell grants that one cloud needs.
    .DESCRIPTION
        GCC High and DoD need one grant for each connection. In every other cloud the
        Office 365 Exchange Online grant serves both, so it also covers the sections
        that only use Purview.
    .PARAMETER Government
        The tenant is in GCC High or DoD.
    .PARAMETER SkipPurview
        The run does not connect to Purview.
    .EXAMPLE
        Get-RequiredServicePermission -Government
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter()]
        [switch]$Government,

        [Parameter()]
        [switch]$SkipPurview
    )

    $purview = $script:RequiredServicePermissions | Where-Object { $_.Service -eq 'Purview' }
    foreach ($grant in $script:RequiredServicePermissions) {
        if ($grant.GovernmentOnly) {
            if ($Government -and -not $SkipPurview) { $grant }
            continue
        }
        if ($Government -or $SkipPurview) { $grant; continue }
        $shared = $grant.Clone()
        $shared.Sections = (@($grant.Sections -split ', *') + @($purview.Sections -split ', *') | Select-Object -Unique) -join ', '
        $shared.Reason = 'Exchange Online PowerShell for mail, Defender policies and audit evidence, and Purview PowerShell for DLP, labels and retention.'
        $shared
    }
}

# ==============================================================================
# EXCHANGE ONLINE ROLE GROUPS
#
# Cloud-only EXO tenants do NOT have "View-Only Recipients" or
# "View-Only Configuration" -- those only exist in on-premises / hybrid Exchange.
# In Exchange Online, "View-Only Organization Management" covers the equivalent
# read-only access for mailboxes, recipients, transport rules, and connectors.
#
# "Security Reader" is intentionally excluded here -- it is ambiguous (exists in
# both EXO and Entra ID) and causes a "matches multiple entries" error. The
# Entra ID "Security Reader" directory role is assigned in the Compliance step
# below, which is the correct surface for Defender/security policy reads.
# ==============================================================================

$script:RequiredExoRoleGroups = @(
    @{
        RoleGroup = 'View-Only Organization Management'
        Sections  = 'Email, Security, Inventory, Compromise'
        Reason    = 'Read-only access to mailboxes, recipients, transport rules, connectors, and EOP/Defender policies. Replaces the on-prem-only "View-Only Recipients" and "View-Only Configuration" groups in cloud EXO.'
    }
    @{
        RoleGroup = 'Compliance Management'
        Sections  = 'Security, Compromise'
        Reason    = 'Write-capable compliance and audit access. Omitted with -LeastPrivilege.'
    }
)

# ==============================================================================
# PURVIEW / COMPLIANCE ENTRA DIRECTORY ROLES
#
# These are Entra ID built-in directory roles, NOT Security & Compliance
# PowerShell role groups. Setup assigns them through Graph unified RBAC.
#
# Role template GUIDs are stable across all tenants (built-in roles).
# ==============================================================================

$script:RequiredComplianceRoles = @(
    @{
        DisplayName  = 'Security Reader'
        TemplateId   = '5d6b6bb7-de71-4623-b4af-96380a352509'
        Sections     = 'Security, SOC2, Compromise'
        AlsoSatisfiedBy = @('194ae4cb-b126-40b2-bd5b-6091b380977d', '62e90394-69f5-4237-9190-012177145e10') # Security Admin, Global Admin
        Reason       = 'Read access to Microsoft Defender and security-related settings, alerts, and policies.'
    }
    @{
        DisplayName  = 'Global Reader'
        TemplateId   = 'f2ef992c-3afb-46b9-b7cf-a126ee74c451'
        Sections     = 'Email, Security, Collaboration, Inventory, SOC2, Compromise'
        AlsoSatisfiedBy = @('62e90394-69f5-4237-9190-012177145e10') # Global Admin
        Reason       = 'Broad read-only access across Microsoft 365 services including Purview, covering gaps not addressed by the above roles.'
    }
)

# Directory roles that can change tenant settings. The assessment only reads, so
# setup does not assign these. It warns when an app from an earlier setup holds one.
$script:WriteCapableDirectoryRoles = @(
    @{
        DisplayName  = 'Compliance Administrator'
        TemplateId   = '17315797-102d-40b4-93e0-432062caca18'
        Reason       = 'It can change DLP, retention and sensitivity label policies. Without it, COMPLIANCE-COMMS-001 (Communication Compliance) can report Unknown.'
    }
)

# Use the same active, tenant-wide assignments for setup and preflight.
# An eligible assignment or one scoped to an administrative unit is insufficient.
function Get-AssessmentTenantRoleId {
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string]$PrincipalId)

    $uri = "/v1.0/roleManagement/directory/roleAssignments?`$filter=principalId eq '$PrincipalId'&`$select=roleDefinitionId,directoryScopeId"
    while ($uri) {
        $page = Invoke-MgGraphRequest -Method GET -Uri $uri -ErrorAction Stop
        if ($null -eq $page -or $null -eq $page['value']) { throw 'No directory role assignment list returned.' }
        foreach ($assignment in $page['value']) {
            if ($assignment['directoryScopeId'] -eq '/') { [string]$assignment['roleDefinitionId'] }
        }
        $uri = $page['@odata.nextLink']
    }
}
