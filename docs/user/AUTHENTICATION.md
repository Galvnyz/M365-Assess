# Authentication

M365 Assess supports multiple authentication methods for connecting to Microsoft 365 services.

> **Recommended for unattended assessments:** certificate-based authentication. Client secret authentication is supported only where the underlying Microsoft module supports it (Microsoft Graph, Power BI). Exchange Online and Purview reject client-secret auth by design — use `-CertificateThumbprint` for non-interactive runs against those services.

## Cmdlet categories — read before connecting

M365 Assess exports two distinct kinds of cmdlets. **They behave fundamentally differently against your tenant** — read this section before choosing what to run.

### Assessment cmdlets — read-only

These cmdlets only call `Get-*` Graph endpoints and read-only EXO/Purview operations. They never mutate tenant configuration, never create or modify objects, never grant permissions. CI gates this guarantee per `scripts/Test-CollectorReadOnly.ps1`.

- `Invoke-M365Assessment` — main entry point; runs collectors, generates reports
- `Compare-M365Baseline` — drift comparison against a saved baseline
- `Get-M365CASecurityConfig`, `Get-M365EntraSecurityConfig`, `Get-M365ExoSecurityConfig` and the other individual collector commands are deprecated and remain available in v3.0.0. Use `Invoke-M365Assessment -Section` for new scripts.
- `Export-M365AssessmentOscal` — writes OSCAL assessment results from a finished assessment folder
- `Get-M365ConnectionProfile` — read a saved connection profile

### Setup cmdlets — tenant-mutating

These cmdlets modify your tenant or local configuration. They use `[CmdletBinding(SupportsShouldProcess, ConfirmImpact='High')]` and prompt for confirmation by default. Pass `-Force` to bypass the prompt in scripted scenarios where confirmation is consented out of band.

- `Grant-M365AssessPowerPlatformAccess` — registers the assessment app as a Power Platform management app so the PowerPlatform section can read the admin API. Run once per tenant by a Power Platform administrator.
- `Grant-M365AssessConsent` creates or updates the enterprise application, grants API access and assigns Entra and Exchange roles. Use a Global Administrator for the full workflow. Application Administrator alone cannot [grant Microsoft Graph application permissions](https://learn.microsoft.com/graph/api/serviceprincipal-post-approleassignments?view=graph-rest-1.0) or [assign Entra directory roles](https://learn.microsoft.com/graph/api/rbacapplication-post-roleassignments?view=graph-rest-1.0).
- `New-M365ConnectionProfile`, `Set-M365ConnectionProfile`, `Remove-M365ConnectionProfile` — manage local connection profiles (writes / mutates `.m365assess.json` in user app-data, no tenant changes)

The two categories are visibly separated in the manifest's `FunctionsToExport` and discoverable via `Get-Command -Module M365-Assess`. If you're ever unsure: assessment cmdlets start with `Invoke-`, `Compare-`, or `Get-`; setup cmdlets start with `Grant-`, `New-`, `Set-`, or `Remove-`.

## Interactive (Default)

A browser window opens for each service (Graph, Exchange Online, etc.). Best for one-time or ad-hoc assessments.

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com'
```

## Interactive with UPN

Specifying `-UserPrincipalName` avoids WAM (Web Account Manager) broker errors that can occur on some Windows systems, particularly when multiple accounts are signed in.

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' `
    -UserPrincipalName 'admin@contoso.onmicrosoft.com'
```

## Device Code Flow

For environments where a browser cannot open (headless servers, remote SSH sessions), use device code flow. You'll be given a URL and code to enter on any device with a browser.

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -UseDeviceCode
```

## Certificate-Based (App-Only)

For unattended or scheduled runs using an Entra ID App Registration with certificate credentials. Requires pre-configured API permissions.

### Quick Start (Auto-Create)

If you don't have an App Registration yet, the setup script creates everything from scratch -- app registration, self-signed certificate, and all permissions in one command:

```powershell
Grant-M365AssessConsent -TenantId 'contoso.onmicrosoft.com' `
    -AdminUpn 'admin@contoso.onmicrosoft.com' `
    -CreateNew -LeastPrivilege
```

This creates an app named "M365-Assess-Reader" (change it with `-AppDisplayName`) with a 2-year certificate (`-CertificateExpiryYears`) and grants the reader access described below. The script prints the `ClientId` and `CertificateThumbprint` to use with the assessment.

### Running the Assessment

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' `
    -ClientId '00000000-0000-0000-0000-000000000000' `
    -CertificateThumbprint 'ABC123DEF456'
```

### Customer-Run Setup for an Outside Assessor

When a consultant or MSP assesses someone else's tenant, the customer's administrator runs setup once and the assessor keeps the private key. Only the public key goes to the customer. Because the app's permissions don't depend on anyone staying signed in or elevated, scheduled runs keep working until the customer removes the app.

**1. Assessor: create a certificate and send the public key.** On the machine that will run the assessments:

```powershell
$cert = New-SelfSignedCertificate -Subject 'CN=M365-Assess-Customer' -CertStoreLocation 'Cert:\CurrentUser\My' -KeySpec Signature -KeyLength 2048 -KeyExportPolicy NonExportable -NotAfter (Get-Date).AddYears(1)
Export-Certificate -Cert $cert -FilePath '.\assessor.cer' -Type CERT
$cert.Thumbprint
```

Send `assessor.cer` to the customer. It holds only the public key, so it is safe to send by email.

**2. Customer: run setup as a Global Administrator.**

```powershell
Install-Module M365-Assess, ExchangeOnlineManagement -Scope CurrentUser
Grant-M365AssessConsent -TenantId 'contoso.onmicrosoft.com' -AdminUpn 'admin@contoso.onmicrosoft.com' -CreateNew -CertificatePath '.\assessor.cer' -AssessorName 'Example Security' -LeastPrivilege
```

This creates the app **Example Security - M365 Security Assessment**, with the assessor's name and the removal steps in its Notes field, and assigns the read permissions. At the end it prints the **Tenant ID** and **Client ID** for the customer to send back, plus the removal steps. No connection profile is saved on the customer's machine. The example uses `-LeastPrivilege` to omit the write-capable Exchange role group Compliance Management. Without that group the app cannot search the audit log, so [Outside activity](RUN.md#outside-activity) shows only mail. Communication Compliance (`COMPLIANCE-COMMS-001`) can report Unknown with or without the switch. If the Power Platform section is in scope, the customer also runs `Grant-M365AssessPowerPlatformAccess -ClientId '<Client ID>'` (see [Power Platform](#power-platform-one-time-setup)).

**3. Assessor: save a profile and run.**

```powershell
New-M365ConnectionProfile -ProfileName 'Customer-AppReg' -TenantId '<Tenant ID>' -AuthMethod Certificate -ClientId '<Client ID>' -CertificateThumbprint '<thumbprint>'
Invoke-M365Assessment -ConnectionProfile 'Customer-AppReg' -AutoBaseline
```

**Removing access.** The customer deletes the app at any time, under Entra admin center > Entra ID > App registrations > the app > Delete. That ends access at once, because its permissions, roles and certificate go with it. Permanently deleting it from **Deleted applications** skips the 30-day recycle bin. Setup also registers the app as an Exchange Online service principal so it can join Exchange role groups. That entry can't sign in on its own once the app is gone, and `Remove-ServicePrincipal -Identity <object ID>` in Exchange Online PowerShell clears it. Before deleting, the customer can see every sign-in the app made under Entra admin center > Sign-in logs > Service principal sign-ins.

### Customer-Run Setup for an Assessor's Multi-Tenant App

An assessor can also publish one multi-tenant app registration in their own tenant and keep its certificate there. Then nothing at all is sent to the customer except the app's Client ID. The customer's Global Administrator adds the app to their tenant and grants the read permissions:

```powershell
Grant-M365AssessConsent -TenantId 'contoso.onmicrosoft.com' -ClientId '<assessor Client ID>' -MultiTenantApp -AdminUpn 'admin@contoso.onmicrosoft.com' -AssessorName 'Example Security' -LeastPrivilege
```

`-MultiTenantApp` creates the app's enterprise application (service principal) in the customer tenant if it isn't there yet, then assigns the same API permissions, directory roles and Exchange role groups as the in-tenant setup. `-LeastPrivilege` works the same way. Setup prints the customer's Tenant ID and the removal steps. The assessor runs `Invoke-M365Assessment -TenantId '<customer Tenant ID>' -ClientId '<assessor Client ID>' -CertificateThumbprint '<thumbprint>'` with the certificate that is registered on their own app.

**Assessor's app registration.** In the assessor's tenant, create the app with **Supported account types** set to *Accounts in any organizational directory (multitenant)*, and upload the certificate's public key under **Certificates & secrets**. Branding (logo, homepage, terms of service and privacy URLs) and [publisher verification](https://learn.microsoft.com/entra/identity-platform/publisher-verification-overview) are what the customer sees on the enterprise application.

**Optional: one-click consent for the API permissions.** Declare the permissions on the app once, and a customer's Global Administrator can review and grant all of them on one Microsoft consent screen before running anything. Connected to Graph in any tenant with `Application.Read.All`, run `./scripts/Export-AssessorAppManifest.ps1` and paste its output into the app's **Manifest** as the value of `requiredResourceAccess`. Add a **Web** redirect URI (for example your company website) under **Authentication**, so the consent screen has somewhere to return to. The customer then opens:

```text
https://login.microsoftonline.com/organizations/adminconsent?client_id=<assessor Client ID>&redirect_uri=<that redirect URI>
```

**A consent link only completes the API step.** The customer still runs the `-MultiTenantApp` command above to assign the roles and fill any gaps. When upgrading the assessor app, regenerate the manifest before sending new consent links.

**Removing access.** The customer deletes the enterprise application, under Entra admin center > Entra ID > Enterprise apps > the app > Properties > Delete. That removes its permissions and roles in their tenant and ends its access. The assessor's app registration is not affected.

### Required API Permissions

> The full per-section permissions matrix lives at [`PERMISSIONS.md`](../reference/PERMISSIONS.md). It is generated from `AssessmentMaps.ps1` + `PermissionDefinitions.ps1` and CI fails any PR that modifies those sources without regenerating the doc.


For app-only assessments, grant the [Graph application permissions](../reference/PERMISSIONS.md) and [Microsoft's PowerShell permission](https://learn.microsoft.com/powershell/exchange/app-only-auth-powershell-v2). In GCC High and DoD the same permission name appears on two resources, and each needs its own consent.

| Cloud | Resource | Application permission | Used for |
|---|---|---|---|
| Commercial and GCC | Office 365 Exchange Online | `Exchange.ManageAsApp` | Exchange and Defender policies, Purview DLP, labels and retention |
| GCC High and DoD | Office 365 Exchange Online | `Exchange.ManageAsApp` | Exchange and Defender policies |
| GCC High and DoD | Microsoft Exchange Online Protection | `Exchange.ManageAsApp` | Purview DLP, labels and retention |

An app set up with an earlier version can also hold the second grant in a commercial or GCC tenant. It is not used there, and you can remove it.

**Repair an existing app.** Have the customer administrator run the updated helper using the existing client ID. Add `-MultiTenantApp` if the registration belongs to the assessor. The administrator does not need the app certificate. Add `-WhatIf` for an offline preview of the requested grants.

```powershell
$result = Grant-M365AssessConsent -TenantId '<customer tenant ID>' `
    -ClientId '<existing client ID>' -AdminUpn '<customer admin UPN>' -LeastPrivilege
$result | Select-Object ConfigurationStatus, TotalFailed, SkippedSteps
```

Use the customer tenant GUID to let setup check the Graph sign-in against that tenant. The Exchange step checks that the session matches the signed-in Graph tenant before changing membership. It requires an ExchangeOnlineManagement version that supports `Disconnect-ExchangeOnline -ModulePrefix`.

The reader setup assigns **Global Reader** and **Security Reader** to the enterprise application at tenant scope and adds it to **View-Only Organization Management** in Exchange. Omitting `-LeastPrivilege` also requests the write-capable Exchange role group **Compliance Management**, which the audit log searches need. Reruns preserve previous access, including any older grants that setup no longer requests. Setup no longer assigns **Compliance Administrator**. If the app still holds it from an earlier run, setup warns, shows it as `StillAssigned` in `ComplianceRoles`, and says where to remove it. Without that role, `COMPLIANCE-COMMS-001` (Communication Compliance) can report Unknown. Assign the role yourself in Entra ID if you need that check.

**Check the outcome before handoff.** `Configured` means the requested grants were present or added. `Failed` lists grants that could not be resolved or assigned. `Partial` means a step or grant was skipped. Review `GraphPermissions`, `ServicePermissions`, `ComplianceRoles` and `ExoRoleGroups` for details. `-SkipGraph` skips both Exchange grants too. `-SkipComplianceRoles` also skips the two readers.

**Verify access after grants propagate.** Start a fresh PowerShell session as the assessor. Use the same app and certificate you will use for collection.

```powershell
$access = Invoke-M365Assessment -TenantId '<customer tenant ID>' -ClientId '<existing client ID>' `
    -CertificateThumbprint '<thumbprint>' -Section Email,Security -PreflightOnly
$access | Select-Object Status, AffectedSections, PermissionsPath
```

[Preflight](RUN.md#check-access-before-collecting-data) lists gaps by section. A full run also shows them in the report's Permissions tab. **Missing** identifies a grant absent from the checked permissions. **Unverified** means the app could not confirm access. Check the lookup error before adding permissions. Preflight checks the standard reader roles. Custom RBAC can provide access through other roles.

Preflight checks representative Exchange, Defender and Purview commands in the active session. A successful sign-in alone cannot establish access to the data. If a command is missing despite successful consent, review the session's role assignments and feature licensing. The assessment continues so other checks can return results.

## Client Secret Authentication

Client secret authentication is supported for **Microsoft Graph** and **Power BI** only. Exchange Online and Purview require certificate-based authentication for app-only access.

```powershell
# Create a SecureString from your client secret
$secret = ConvertTo-SecureString 'your-client-secret' -AsPlainText -Force

# Or prompt interactively (recommended - secret never visible in terminal)
$secret = Read-Host -AsSecureString -Prompt 'Client Secret'

Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' `
    -ClientId '00000000-0000-0000-0000-000000000000' `
    -ClientSecret $secret `
    -Section Tenant,Identity,Licensing
```

> **Note:** Client secret authentication only covers Graph-based sections (Tenant, Identity, Licensing, Intune, Security, Collaboration, Hybrid, Inventory, SOC2). Email and Purview sections require certificate-based auth. Power BI supports client secret via service principal.

## Power Platform (One-Time Setup)

The **PowerPlatform** section reads the Power Platform admin API to evaluate the nine
CISA SCuBA Power Platform policies (environment creation, DLP coverage, tenant
isolation, Power Pages creation, Share with everyone). It needs two things:

1. **App-only credentials.** Run the assessment with `-ClientId` plus
   `-CertificateThumbprint` or `-ClientSecret`. The collector gets its own token for the
   Power Platform admin API with those credentials; no extra Graph permission is needed.
2. **A one-time management app registration.** The Power Platform admin API accepts a
   service principal only after a Power Platform administrator registers it. This is a
   tenant change, so the assessment never does it for you. Run the setup cmdlet once, in
   a new PowerShell session, signed in as a Power Platform administrator:

   ```powershell
   Grant-M365AssessPowerPlatformAccess -ClientId '<ClientId>' -InstallModule
   ```

   It installs `Microsoft.PowerApps.Administration.PowerShell` if needed, signs in with
   `Add-PowerAppsAccount`, skips the change if the app is already registered, and
   otherwise runs `New-PowerAppManagementApp` and verifies it. Use `-M365Environment`
   for GCC, GCC High or DoD. To do it by hand instead:

   ```powershell
   Install-Module -Name Microsoft.PowerApps.Administration.PowerShell -Scope CurrentUser
   Add-PowerAppsAccount
   New-PowerAppManagementApp -ApplicationId '<ClientId>'
   ```

Without app-only credentials, or before the registration, the Power Platform checks
appear as **Not collected** (`Unknown` in CSV and JSON) with this guidance in the finding, never as Pass.
Content Security Policy (MS.POWERPLATFORM.4.1) has no API and is always a manual review.
Skip the section with `-Section` if you don't use Power Platform.

## Power BI and Fabric (One-Time Setup)

The **PowerBI** section reads the Fabric tenant settings. How it gets access depends on who
signs in:

- **You sign in yourself.** The account needs the Fabric Administrator role.
- **An app signs in** (`-ClientId`). Fabric refuses an app until a Fabric administrator turns
  on **Service principals can access read-only admin APIs** for a security group that holds
  it. The assessment never changes that for you. Run the setup cmdlet once, on Windows:

  ```powershell
  # Shows what would change
  Grant-M365AssessFabricAccess -TenantId 'contoso.onmicrosoft.com' -ClientId '<ClientId>' -WhatIf

  Grant-M365AssessFabricAccess -TenantId 'contoso.onmicrosoft.com' -ClientId '<ClientId>'
  ```

  It opens two sign-ins, one for Power BI and one for Microsoft Graph. Then it creates the
  security group **M365-Assess Fabric readers** (or uses the one you name with `-GroupName`
  or `-GroupId`), adds the app and puts the group on the setting. It changes only this one
  setting, and groups that are on it keep their access. If the setting is on for the whole
  organization, nothing has to change and it says so. Fabric can take 15 minutes to answer
  the app.

  To undo it:

  ```powershell
  Grant-M365AssessFabricAccess -TenantId 'contoso.onmicrosoft.com' -Remove
  ```

  That takes the group off the setting. When no other group is left, it turns the setting
  off, because an empty list means the whole organization.

The app must not hold application permissions on **Power BI Service**: Fabric refuses the
read-only admin APIs to such an app
([Microsoft Learn](https://learn.microsoft.com/fabric/admin/enable-service-principal-admin-apis)).
The cmdlet warns about it. To do the setup by hand, add the app to a security group and add
the group under Fabric portal > Tenant settings > Admin API settings.

Before the setup, the Power BI checks appear as **Not collected** (`Unknown` in CSV and JSON).
The section and the cmdlet work in the commercial cloud. The host of the Fabric admin API in
GCC, GCC High and DoD is not confirmed yet.

## Managed Identity

For workloads running on Azure (VMs, App Service, Azure Functions, Azure Automation), use managed identity to authenticate without credentials. The Azure resource must have a system- or user-assigned managed identity with appropriate permissions.

```powershell
Invoke-M365Assessment -ManagedIdentity
```

Graph and Exchange Online support managed identity. When you specify a tenant GUID or domain, the tool verifies it against the Graph session. Purview requires a separate sign-in. Preflight and non-interactive runs report that limitation and avoid a browser prompt for Purview. Use a certificate to include it. Power BI also requires a different authentication method.

## Non-Interactive / Headless Mode

For CI/CD pipelines, scheduled tasks, or any environment without an interactive console, add `-NonInteractive` to suppress module installation prompts and script-unblock dialogs. This is independent of the authentication method — combine it with certificate auth, managed identity, or device code flow.

```powershell
# Scheduled task with certificate auth — no prompts
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' `
    -ClientId '00000000-0000-0000-0000-000000000000' `
    -CertificateThumbprint 'ABC123DEF456' `
    -NonInteractive

# Azure VM with managed identity — no prompts
Invoke-M365Assessment -ManagedIdentity -NonInteractive -Section Tenant,Identity,Email
```

If required modules are missing, the script logs the exact install commands and exits with an error instead of hanging on a prompt. Optional module issues (e.g., MicrosoftPowerBIMgmt) cause the affected section to be skipped with a warning.

> **Tip:** `-NonInteractive` is also activated automatically when `[Environment]::UserInteractive` is `$false`, such as in non-interactive service accounts or container environments.

## Pre-Existing Connections

If you have already connected to the required services (e.g., via `Connect-MgGraph` and `Connect-ExchangeOnline`), skip the connection step entirely:

```powershell
Invoke-M365Assessment -SkipConnection
```

This is useful when:
- You need custom scopes or connection parameters
- You are running multiple assessments in the same session
- Your environment requires a specific authentication flow not covered above

## Cloud Environments

> Per-section support varies by sovereign cloud (mostly affecting Defender + Intune in DoD). See [`SOVEREIGN-CLOUDS.md`](../reference/SOVEREIGN-CLOUDS.md) for the full Tested/Expected/Partial/Unsupported matrix.


Use `-M365Environment` for government or sovereign cloud tenants:

```powershell
# GCC High
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.us' -M365Environment gcchigh

# DoD
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.mil' -M365Environment dod
```

| Value | Environment |
|-------|------------|
| `commercial` | Microsoft 365 Commercial (default) |
| `gcc` | Government Community Cloud |
| `gcchigh` | GCC High |
| `dod` | Department of Defense |

## Capability Matrix

Not all sections work with all authentication methods. This matrix shows what works where.

### Auth Method Support

| Section | Interactive | Device Code | App-Only (Cert) | Client Secret | Managed Identity | Notes |
|---------|:-----------:|:-----------:|:----------------:|:-------------:|:----------------:|-------|
| Tenant | Yes | Yes | Yes | Yes | Yes | |
| Identity | Yes | Yes | Yes | Yes | Yes | |
| Licensing | Yes | Yes | Yes | Yes | Yes | |
| Email | Yes | Yes | Yes | No | Yes | The standard setup uses Global Reader and Exchange role group membership. Client secrets are unsupported for EXO. |
| Intune | Yes | Yes | Yes | Yes | Yes | Falls back to Review on 403 |
| Security | Yes | Yes | Yes | Partial | Yes | Use interactive sign-in or a certificate for Purview |
| Collaboration | Yes | Yes | **Partial** | No | Yes | Teams admin settings are read with the MicrosoftTeams module (a second sign-in on interactive runs; app-only needs Global Reader or Teams Administrator). Under app-only, the two checks that use Graph `/teamwork` (TEAMS-APPS-001, TEAMS-INFO-001) show as not collected. Teams PowerShell does not accept a client secret |
| PowerBI | Yes | No | Yes | Yes | No | Requires MicrosoftPowerBIMgmt module |
| PowerPlatform | Not evaluated | Not evaluated | Yes | Yes | Not evaluated | App-only only, after the one-time management app registration (see above) |
| Hybrid | Yes | Yes | Yes | Yes | Yes | |
| Inventory | Yes | Yes | Yes | Yes | Yes | |
| ActiveDirectory | Yes | Yes | N/A | N/A | N/A | Runs locally via RSAT -- no cloud auth needed |
| SOC2 | Yes | Yes | Yes | Partial | Yes | Purview collectors: no device code, managed identity, or client secret |

### License Requirements

| Section/Collector | Minimum License | Behavior Without License |
|-------------------|----------------|------------------------|
| All default sections | E3 | Full functionality |
| Teams Security Config | E3 + Teams | Reports every Teams check as Not Licensed if no Teams licenses are detected |
| Defender Security Config | E3 + Defender P1 | Gracefully skips checks when Defender cmdlets unavailable |
| PIM checks (Entra) | E5 or Entra P2 | Falls back to Review status with manual verification steps |
| Intune Security Config | E3 + Intune | Falls back to Review on permission errors |
| DLP Policies | E3 + Purview | Skippable with `-SkipPurview` to avoid the Purview connection |

### Platform Requirements

| Requirement | Sections Affected |
|-------------|-------------------|
| **RSAT or domain controller** | ActiveDirectory only |
| **PowerShell 7.6+** | All sections (Windows, macOS, Linux) |

### Service Connections

Each section connects to one or more M365 services. If a service connection fails, only its dependent collectors are skipped -- not the entire assessment.

| Service | Sections | Auth Methods |
|---------|----------|-------------|
| Microsoft Graph | Tenant, Identity, Licensing, Intune, Security, Collaboration, Hybrid, Inventory, SOC2 | Interactive, device code, certificate, client secret (SecureString), managed identity |
| Exchange Online | Email, Security, Inventory | Interactive, device code, certificate, managed identity. **Client secret not supported.** |
| Purview | Security (DLP, compliance and retention), SOC2 | Interactive, certificate. **No device code, managed identity, or client secret.** |
| Power BI | PowerBI | Interactive, certificate, client secret (SecureString). **No device code or managed identity.** |
| Power Platform admin API | PowerPlatform | Certificate, client secret (SecureString), with a management app registration. **No interactive, device code or managed identity.** |
