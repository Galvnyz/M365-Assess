# M365-Assess Cmdlet Reference

> Module version: 2.0.0 | PowerShell 7.0+ required

## Table of Contents

### Core

- [Invoke-M365Assessment](#invoke-m365assessment) -- Main orchestrator

### Identity

- [Get-M365EntraSecurityConfig](#get-m365entrasecurityconfig) -- Entra ID settings
- [Get-M365CASecurityConfig](#get-m365casecurityconfig) -- Conditional Access policies
- [Get-M365EntAppSecurityConfig](#get-m365entappsecurityconfig) -- Enterprise app posture

### Email

- [Get-M365ExoSecurityConfig](#get-m365exosecurityconfig) -- Exchange Online settings
- [Get-M365DnsSecurityConfig](#get-m365dnssecurityconfig) -- SPF, DKIM, DMARC evaluation

### Security

- [Get-M365DefenderSecurityConfig](#get-m365defendersecurityconfig) -- Defender for Office 365
- [Get-M365ComplianceSecurityConfig](#get-m365compliancesecurityconfig) -- Purview/Compliance settings
- [Get-M365IntuneSecurityConfig](#get-m365intunesecurityconfig) -- Intune/Endpoint Manager

### Collaboration

- [Get-M365SharePointSecurityConfig](#get-m365sharepointsecurityconfig) -- SharePoint and OneDrive
- [Get-M365TeamsSecurityConfig](#get-m365teamssecurityconfig) -- Microsoft Teams
- [Get-M365FormsSecurityConfig](#get-m365formssecurityconfig) -- Microsoft Forms

### Power BI

- [Get-M365PowerBISecurityConfig](#get-m365powerbisecurityconfig) -- Power BI tenant settings

### Purview

- [Get-M365PurviewRetentionConfig](#get-m365purviewretentionconfig) -- Retention compliance policies

### Setup

- [Grant-M365AssessConsent](#grant-m365assessconsent) -- App registration provisioning
- [Grant-M365AssessPowerPlatformAccess](#grant-m365assesspowerplatformaccess) -- Power Platform management app registration
- [Grant-M365AssessFabricAccess](#grant-m365assessfabricaccess) -- Fabric read-only admin API access

### Value Opportunity

The three collectors run last, after every other section, and make no API calls apart from reading the subscriptions. `controls/sku-feature-map.json` (synced from CheckID) lists the features, the service plans that include them and the checks that show whether they are in use.

### Get-LicenseUtilization

Lists each feature with its license status and the products that include it.

**Description:**
For each entry of kind `feature` in `controls/sku-feature-map.json`, checks whether the tenant has a service plan that includes it. Entries of kind `setting` are left out, because they belong to a service that is always on. Only enabled subscriptions and those in their grace period count. If the licenses can't be read, every feature is `Unknown`.

**Required Permissions:** Microsoft Graph -- `Organization.Read.All` (to retrieve subscribed SKUs via `Resolve-TenantLicenses`).

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `TenantLicenses` | hashtable | Yes | Output of `Resolve-TenantLicenses`: `ActiveServicePlans`, `PlanSkus` and `Resolved`. |
| `FeatureMap` | object | Yes | Parsed `sku-feature-map.json`. |
| `ProductNames` | hashtable | No | Display name per SkuPartNumber. A product without one keeps its SkuPartNumber. |
| `OutputPath` | string | No | Path to export results as CSV. If not specified, results are returned to the pipeline. |

**Output:** One object per feature with `FeatureId`, `FeatureName`, `Category`, `LicenseStatus` (`Licensed`, `Not licensed` or `Unknown`), `Products`, `SourcePlans`, `LicenseName`, `EffortTier` and `LearnUrl`.

```powershell
.\ValueOpportunity\Get-LicenseUtilization.ps1 -ProjectRoot 'C:\M365-Assess' -AssessmentFolder '.\output'
```

---

### Get-FeatureAdoption

Says whether each licensed feature is in use.

**Description:**
Applies one rule per feature to the check results and files of the run. The rules are in `Common/Resolve-FeatureUse.ps1`. They look for direct evidence, such as an enabled policy, an enrolled device or an eligible role assignment, and never count how many checks pass. The evidence sentence holds no policy, user or group name.

**Required Permissions:** None -- reads the assessment folder only.

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `ProjectRoot` | string | Yes | Module root, which contains `controls`. |
| `AssessmentFolder` | string | Yes | Assessment folder with `40-License-Utilization.csv` and the other results. |
| `SignalFiles` | string[] | No | Collector files of this run. Without it, every CSV in the folder is read. |
| `EmptyFiles` | string[] | No | Files of collectors that completed and found nothing. They let a rule say "no enrolled device" instead of "not collected". |
| `PartialFiles` | string[] | No | Files whose collector reported a problem. A zero count from them proves nothing. |

**Output:** One object per feature with `FeatureId`, `FeatureName`, `Category`, `Result` (`In use`, `Partly set up`, `Not in use`, `Not verified` or `Not licensed`), `Evidence`, `EvidenceChecks` and `EvidenceSource`.

```powershell
.\ValueOpportunity\Get-FeatureAdoption.ps1 -ProjectRoot 'C:\M365-Assess' -AssessmentFolder '.\output'
```

---

### Get-FeatureReadiness

Checks what has to be set up first for features that are not in use.

**Description:**
A feature that is not in use is `Blocked` when a prerequisite in the feature map is not in use or not licensed, and `Ready` otherwise. A feature that is in use, even partly, is never blocked.

**Required Permissions:** None -- reads `41-Feature-Adoption.csv` only.

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `FeatureAdoption` | PSCustomObject[] | Yes | Output of `Get-FeatureAdoption`. |
| `FeatureMap` | object | Yes | Parsed `sku-feature-map.json`. |
| `OutputPath` | string | No | Path to export results as CSV. If not specified, results are returned to the pipeline. |

**Output:** One object per feature with `FeatureId`, `FeatureName`, `Category`, `ReadinessState` (`In use`, `Partly set up`, `Ready`, `Blocked`, `Not licensed` or `Not verified`), `Blockers`, `EffortTier` and `LearnUrl`.

```powershell
.\ValueOpportunity\Get-FeatureReadiness.ps1 -ProjectRoot 'C:\M365-Assess' -AssessmentFolder '.\output'
```

---

### Measure-ValueOpportunity

Joins the three results into the `valueOpportunity` object of the report data.

**Description:**
Called by `Build-ReportDataJson`. Returns nothing when a result is missing or was written by a version before the columns changed, so the report leaves the page out. There is no overall percentage.

**Required Permissions:** None.

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `LicenseUtilization` | object[] | Yes | Rows of `40-License-Utilization.csv`. |
| `FeatureAdoption` | object[] | Yes | Rows of `41-Feature-Adoption.csv`. |
| `FeatureReadiness` | object[] | Yes | Rows of `42-Feature-Readiness.csv`. |
| `FeatureMap` | object | Yes | Parsed `sku-feature-map.json`. |
| `Subscription` | object[] | No | Rows of `43-Subscriptions.csv`. They tell which features only a trial supplies. |

**Output:** Ordered dictionary with `licensesRead`, `features` and `notLicensed`. `schemas/report-data.schema.json` describes the fields.

---

### Get-SubscriptionReport

Lists the subscriptions of the tenant, each with its renewal or end date.

**Required Permissions:** `Organization.Read.All`

**Output:** One object per subscription with `License`, `SkuPartNumber`, `Status`, `IsTrial`, `Seats`, `CreatedDate` and `NextDate`. The owner and subscription IDs are not saved.

---

### Get-ServiceUsage

Counts licensed and active users per service and in Microsoft 365 Copilot. No user names.

**Required Permissions:** `Reports.Read.All`, and a role such as Reports Reader for a signed-in user. Global cloud only.

**Output:** One object per service with `Area`, `Service`, `LicensedUsers`, `ActiveUsers`, `PeriodDays`, `RefreshDate` and `DataStatus`.

---

### Get-FeatureSetting

Reads the settings that show whether paid features without a check are in use: Safe Documents, Privileged Access Management, Customer Key, Records Management, Audit (Premium), Remote Help and Endpoint Privilege Management.

**Required Permissions:** `-Service Graph` needs `DeviceManagementConfiguration.Read.All`. `-Service ExchangeOnline` and `-Service Purview` need a read-only role such as Global Reader.

**Output:** One object per setting with `FeatureId`, `Signal`, `State`, `Count`, `Total`, `DataStatus` and `Detail`. A read that fails gives `Not read` with the reason, not a zero. No policy, label or key names.

---

### Measure-LicenseSeat

Counts the paid seats that are worth a review, per product. `controls/license-seats.json` holds the rules: which products are free, which service plans include which, and after how many days an account is inactive.

**Required Permissions:** None -- reads `08-License-Summary.csv`, `27-User-Inventory.csv` and `43-Subscriptions.csv`.

---

## Core

### Invoke-M365Assessment

Runs a comprehensive read-only Microsoft 365 environment assessment.

**Description:**
Orchestrates all M365 assessment collector scripts to produce a folder of CSV reports covering identity, email, security, devices, collaboration, and hybrid sync. Each section runs independently -- failures in one section do not block others. All operations are strictly read-only (Get-* cmdlets only). Designed for IT consultants assessing SMB clients (10-500 users) with Microsoft-based cloud environments.

**Required Permissions:** Varies by section. The orchestrator connects to Microsoft Graph, Exchange Online, Purview, and Power BI as needed. Use `Grant-M365AssessConsent` to pre-provision all required permissions.

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `Section` | string[] | No | One or more sections to run. Valid: `Tenant`, `Identity`, `Licensing`, `Email`, `Intune`, `Security`, `Collaboration`, `PowerBI`, `Hybrid`, `Inventory`, `ActiveDirectory`, `SOC2`, `All`. Defaults to all standard sections. `Inventory`, `ActiveDirectory`, and `SOC2` are opt-in only. Use `All` to include opt-in sections. |
| `TenantId` | string | No | Tenant ID or domain (e.g., `contoso.onmicrosoft.com`). |
| `OutputFolder` | string | No | Root folder for assessment output. A timestamped subfolder is created automatically. Defaults to `.\M365-Assessment`. |
| `SkipConnection` | switch | No | Use pre-existing service connections instead of connecting automatically. |
| `ClientId` | string | No | Application (client) ID for app-only authentication. |
| `CertificateThumbprint` | string | No | Certificate thumbprint for app-only authentication. |
| `ClientSecret` | SecureString | No | Client secret for app-only auth. Less secure than certificate -- prefer `-CertificateThumbprint` for production. |
| `UserPrincipalName` | string | No | UPN (e.g., `admin@contoso.onmicrosoft.com`) for interactive auth to EXO/Purview. Bypasses WAM broker errors on some systems. |
| `UseDeviceCode` | switch | No | Use device code auth flow. Displays a code and URL for browser-based auth -- useful on multi-profile machines. Purview does not support device code and falls back. |
| `ManagedIdentity` | switch | No | Use Azure managed identity auth. Requires running on an Azure resource with managed identity. Purview and Power BI fall back with a warning. |
| `ConnectionProfile` | string | No | Path to a `.m365assess.json` credentials file saved by `Grant-M365AssessConsent`. Loads `ClientId`, `CertificateThumbprint`, and `TenantId` automatically. |
| `NonInteractive` | switch | No | Suppress all interactive prompts. Missing required modules log the fix command and exit. Missing optional modules skip the section with a warning. Use for CI/CD and headless environments. |
| `M365Environment` | string | No | Target cloud: `commercial`, `gcc`, `gcchigh`, `dod`. Auto-detected from tenant metadata when not specified. |
| `QuickScan` | switch | No | Run only Critical and High severity checks. Collectors with no qualifying checks are skipped. Report shows a "Quick Scan Mode" banner. |
| `Comprehensive` | switch | No | Turn on every section including Compromise, the all-site SharePoint review, `AutoBaseline`, `IncludeTrend`, `EvidencePackage` and every `OscalFramework`. Options passed explicitly win. Cannot be combined with `QuickScan`. |
| `CompactReport` | switch | No | Omit the Appendix (raw data tables) from the HTML report. Produces a smaller, exec-friendly output. |
| `WhiteLabel` | switch | No | Generate report without the M365 Assess GitHub link and Galvnyz attribution in the footer. Ideal for client delivery. |
| `LogoPath` | string | No | SVG, PNG or JPEG logo (up to 1 MB) embedded in the white label header in place of the company name. Requires `-WhiteLabel` and Full or Lightweight report mode. |
| `BrandColor` | string[] | No | One to four hex colors for a white label report. The first fills the header, is the accent and tints the neutrals. The others form a band under the header. Result colors do not change. Requires `-WhiteLabel` and Full or Lightweight report mode. |
| `SkipPurview` | switch | No | Skip the Purview (Security & Compliance) connection and DLP/retention collectors (saves ~46s of latency). |
| `DryRun` | switch | No | Show a dry-run preview of sections, services, Graph scopes, and check counts without connecting or collecting data. |
| `OpenReport` | switch | No | Open the HTML report in the default browser after generation. |
| `SaveBaseline` | switch | No | Save a policy baseline snapshot after the assessment completes. Auto-labels as `manual-<timestamp>`; combine with `-BaselineLabel` for a custom label. Stored under `<OutputFolder>/Baselines/`. |
| `BaselineLabel` | string | No | Optional custom label to use with `-SaveBaseline` (e.g. `PreChange`). Ignored without `-SaveBaseline`. |
| `CompareBaseline` | string | No | Compare results against a previously saved baseline and add a Drift sheet to the XLSX output. |
| `AutoBaseline` | switch | No | Automatically save a baseline named `auto-<timestamp>` after every successful run AND auto-compare to the previous auto baseline. Enables drift tracking without manual `-SaveBaseline` calls. |
| `AssessmentDecisionsPath` | string | No | JSON file with accepted risks and manual attestations. Checked against the schema before connecting and against the tenant GUID after collection. See [ASSESSOR-DECISIONS.md](../user/ASSESSOR-DECISIONS.md). |
| `SkipSavedDecisions` | switch | No | With `-AutoBaseline` and no `-AssessmentDecisionsPath`, do not carry over the decisions saved with this tenant's newest baseline. |
| `DecisionWarningDays` | int | No | Warn about, and mark in the report, decisions that expire within this many days (0 to 366, default 30). `0` turns the early warning off. |
| `ListBaselines` | switch | No | List all saved baselines for the tenant and exit without running an assessment. |
| `OscalFramework` | string[] | No | Also write OSCAL 1.1.3 assessment-results: `nist-800-53`, `fedramp`, `nist-800-171` and/or `cmmc`. Files are `_Assessment-OSCAL-<framework>.json`, written before sealing. See [OSCAL-EXPORT.md](../user/OSCAL-EXPORT.md). |
| `FailOn` | string[] | No | CI gate: `Critical`, `High`, `Medium`, `Low` and/or `Regression`. Fails on unwaived Fail/Warning findings at that severity or worse, or on Pass to Fail/Warning drift since the previous baseline. Writes `_Gate-Result.json`. Under `-NonInteractive` exits 0 pass, 1 run failure, 2 findings, 3 regression; interactively returns the gate result. See [CICD.md](../user/CICD.md). |
| `AlertWebhook` | uri | No | HTTPS webhook (Teams Workflows, Slack, or generic JSON) that receives the drift and gate summary. Turns on `-AutoBaseline` when no baseline option is given. |
| `AlertWebhookType` | string | No | `Auto` (default, from the URL host), `Teams`, `Slack` or `Generic`. |
| `AlertOn` | string | No | `Change` (default: only when something regressed or the gate failed) or `Always`. |

**Output:** Assessment folder containing CSV reports, an HTML report, optional XLSX compliance matrix, and optional PDF.

**Examples:**

```powershell
# Full assessment with interactive auth
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com'

# Identity and Email sections only
Invoke-M365Assessment -Section Identity,Email -TenantId 'contoso.onmicrosoft.com'

# Use pre-existing connections
Invoke-M365Assessment -SkipConnection

# Certificate-based app-only auth
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' `
    -ClientId '00000000-0000-0000-0000-000000000000' `
    -CertificateThumbprint 'ABC123'

# UPN-based auth (avoids WAM broker errors)
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' `
    -UserPrincipalName 'admin@contoso.onmicrosoft.com'

# Device code auth for multi-profile machines
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.us' -UseDeviceCode

# Quick scan -- Critical and High severity only
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -QuickScan

# Dry run -- preview what would happen without connecting
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -DryRun
```

---

## Identity

### Get-M365EntraSecurityConfig

Collects Entra ID security configuration settings for M365 assessment.

**Description:**
Queries Microsoft Graph for security-relevant Entra ID configuration settings including user consent policies, admin consent workflow, application registration policies, self-service password reset, password protection, and global admin counts. Returns a structured inventory of settings with current values and recommendations. Aligned with CIS Microsoft 365 Foundations Benchmark v6.0.1.

**Required Permissions:** Microsoft Graph -- `Policy.Read.All`, `User.Read.All`, `RoleManagement.Read.Directory`, `Directory.Read.All`. Requires `Microsoft.Graph.Identity.DirectoryManagement` and `Microsoft.Graph.Identity.SignIns` modules.

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `OutputPath` | string | No | Path to export results as CSV. If not specified, results are returned to the pipeline. |

**Output:** Array of security setting objects with Category, Setting, CurrentValue, RecommendedValue, Status, CheckId, and Remediation properties.

**Examples:**

```powershell
# Display Entra ID security settings
Get-M365EntraSecurityConfig

# Export to CSV
Get-M365EntraSecurityConfig -OutputPath '.\entra-security-config.csv'
```

---

### Get-M365CASecurityConfig

Evaluates Conditional Access policies against CIS Microsoft 365 Foundations Benchmark requirements.

**Description:**
Fetches all Conditional Access policies via Microsoft Graph and evaluates them against CIS 5.2.2.x requirements. Each check filters enabled policies for specific condition and grant/session control combinations. Detects Security Defaults and adjusts verdicts accordingly. Aligned with CIS Microsoft 365 Foundations Benchmark v6.0.1.

**Required Permissions:** Microsoft Graph -- `Policy.Read.All`.

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `OutputPath` | string | No | Path to export results as CSV. If not specified, results are returned to the pipeline. |

**Output:** Array of security setting objects with Category, Setting, CurrentValue, RecommendedValue, Status, CheckId, and Remediation properties.

**Examples:**

```powershell
# Display CA policy evaluation
Get-M365CASecurityConfig

# Export to CSV
Get-M365CASecurityConfig -OutputPath '.\ca-security-config.csv'
```

---

### Get-M365EntAppSecurityConfig

Evaluates enterprise application and service principal security posture in Entra ID.

**Description:**
Queries Microsoft Graph for service principals, their credentials, application role assignments, delegated permissions, and managed identity configurations. Identifies risky permission patterns including foreign apps with dangerous permissions, stale credentials, excessive permission counts, and managed identity over-provisioning.

**Required Permissions:** Microsoft Graph -- `Application.Read.All`, `Directory.Read.All`.

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `OutputPath` | string | No | Path to export results as CSV. If not specified, results are returned to the pipeline. |

**Output:** Array of security setting objects with Category, Setting, CurrentValue, RecommendedValue, Status, CheckId, and Remediation properties.

**Examples:**

```powershell
# Display enterprise app security posture
Get-M365EntAppSecurityConfig

# Export to CSV
Get-M365EntAppSecurityConfig -OutputPath '.\entapp-security-config.csv'
```

---

## Email

### Get-M365ExoSecurityConfig

Collects Exchange Online security configuration settings for M365 assessment.

**Description:**
Queries Exchange Online for security-relevant configuration settings including modern authentication, audit status, external sender identification, mail forwarding controls, OWA policies, and MailTips. Returns a structured inventory of settings with current values and CIS benchmark recommendations. Aligned with CIS Microsoft 365 Foundations Benchmark v6.0.1.

**Required Permissions:** Active Exchange Online connection (`Connect-ExchangeOnline`). The `View-Only Organization Management` role group provides sufficient access.

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `OutputPath` | string | No | Path to export results as CSV. If not specified, results are returned to the pipeline. |

**Output:** Array of security setting objects with Category, Setting, CurrentValue, RecommendedValue, Status, CheckId, and Remediation properties.

**Examples:**

```powershell
# Display Exchange Online security settings
Get-M365ExoSecurityConfig

# Export to CSV
Get-M365ExoSecurityConfig -OutputPath '.\exo-security-config.csv'
```

---

### Get-M365DnsSecurityConfig

Evaluates DNS authentication records (SPF, DKIM, DMARC) against CIS requirements.

**Description:**
Checks all authoritative accepted domains for proper SPF, DKIM, and DMARC configuration. Produces pass/fail verdicts for each protocol per domain. Uses a cross-platform DNS resolver (Resolve-DnsName on Windows, dig on macOS/Linux). Aligned with CIS Microsoft 365 Foundations Benchmark v6.0.1.

**Required Permissions:** Active Exchange Online connection for `Get-AcceptedDomain` and `Get-DkimSigningConfig`, unless pre-cached data is provided via parameters.

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `OutputPath` | string | No | Path to export results as CSV. If not specified, results are returned to the pipeline. |
| `AcceptedDomains` | object[] | No | Pre-cached accepted domain objects from the orchestrator. Skips the `Get-AcceptedDomain` call when provided. |
| `DkimConfigs` | object[] | No | Pre-cached DKIM signing configuration objects. Skips the `Get-DkimSigningConfig` call when provided. |

**Output:** Array of security setting objects with Category, Setting, CurrentValue, RecommendedValue, Status, CheckId, and Remediation properties.

**Examples:**

```powershell
# Evaluate DNS authentication for all accepted domains
Get-M365DnsSecurityConfig

# Export to CSV
Get-M365DnsSecurityConfig -OutputPath '.\dns-security-config.csv'
```

---

## Security

### Get-M365DefenderSecurityConfig

Collects Microsoft Defender for Office 365 security configuration settings for M365 assessment.

**Description:**
Queries Exchange Online Protection and Defender for Office 365 policies to evaluate security configuration including anti-phishing (impersonation protection, DMARC enforcement), anti-spam (threshold levels, bulk filtering), anti-malware (common attachment filter, ZAP), Safe Links, and Safe Attachments. Handles tenants without Defender for Office 365 licensing gracefully. Aligned with CIS Microsoft 365 Foundations Benchmark v6.0.1.

**Required Permissions:** Active Exchange Online connection (`Connect-ExchangeOnline`). Some checks require Defender for Office 365 Plan 1 or Plan 2 licensing.

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `OutputPath` | string | No | Path to export results as CSV. If not specified, results are returned to the pipeline. |

**Output:** Array of security setting objects with Category, Setting, CurrentValue, RecommendedValue, Status, CheckId, and Remediation properties.

**Examples:**

```powershell
# Display Defender security settings
Get-M365DefenderSecurityConfig

# Export to CSV
Get-M365DefenderSecurityConfig -OutputPath '.\defender-security-config.csv'
```

---

### Get-M365ComplianceSecurityConfig

Collects Microsoft Purview/Compliance security configuration settings for M365 assessment.

**Description:**
Queries Security & Compliance PowerShell for compliance-related security settings including unified audit log, DLP policies, and sensitivity labels. Returns a structured inventory of settings with current values and CIS benchmark recommendations. Aligned with CIS Microsoft 365 Foundations Benchmark v6.0.1.

**Required Permissions:** Active Security & Compliance (Purview) connection via `Connect-IPPSSession`.

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `OutputPath` | string | No | Path to export results as CSV. If not specified, results are returned to the pipeline. |

**Output:** Array of security setting objects with Category, Setting, CurrentValue, RecommendedValue, Status, CheckId, and Remediation properties.

**Examples:**

```powershell
# Display Purview/Compliance security settings
Get-M365ComplianceSecurityConfig

# Export to CSV
Get-M365ComplianceSecurityConfig -OutputPath '.\compliance-security-config.csv'
```

---

### Get-M365IntuneSecurityConfig

Evaluates Intune/Endpoint Manager security settings against CIS requirements.

**Description:**
Checks device compliance and enrollment configurations for proper security posture. Produces pass/fail verdicts for each control. Aligned with CIS Microsoft 365 Foundations Benchmark v6.0.1.

**Required Permissions:** Microsoft Graph -- `DeviceManagementConfiguration.Read.All` and `DeviceManagementServiceConfig.Read.All` (via `Microsoft.Graph.DeviceManagement` module).

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `OutputPath` | string | No | Path to export results as CSV. If not specified, results are returned to the pipeline. |

**Output:** Array of security setting objects with Category, Setting, CurrentValue, RecommendedValue, Status, CheckId, and Remediation properties.

**Examples:**

```powershell
# Display Intune security evaluation
Get-M365IntuneSecurityConfig

# Export to CSV
Get-M365IntuneSecurityConfig -OutputPath '.\intune-security-config.csv'
```

---

## Collaboration

### Get-M365SharePointSecurityConfig

Collects SharePoint Online and OneDrive security configuration settings for M365 assessment.

**Description:**
Queries Microsoft Graph and SharePoint admin settings for security-relevant configuration including external sharing levels, default link types, re-sharing controls, sync client restrictions, and legacy authentication. Aligned with CIS Microsoft 365 Foundations Benchmark v6.0.1.

**Required Permissions:** Microsoft Graph -- `SharePointTenantSettings.Read.All`.

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `OutputPath` | string | No | Path to export results as CSV. If not specified, results are returned to the pipeline. |

**Output:** Array of security setting objects with Category, Setting, CurrentValue, RecommendedValue, Status, CheckId, and Remediation properties.

**Examples:**

```powershell
# Display SharePoint and OneDrive security settings
Get-M365SharePointSecurityConfig

# Export to CSV
Get-M365SharePointSecurityConfig -OutputPath '.\spo-security-config.csv'
```

---

### Get-M365TeamsSecurityConfig

Collects Microsoft Teams security and meeting configuration settings.

**Description:**
Queries Microsoft Graph for Teams security-relevant settings including meeting policies, external access, messaging policies, and third-party app restrictions. Does not support app-only (certificate) authentication -- requires delegated (interactive) auth. Automatically detects tenants without Teams licensing and skips gracefully. Aligned with CIS Microsoft 365 Foundations Benchmark v6.0.1.

**Required Permissions:** Microsoft Graph -- `TeamSettings.Read.All`, `TeamworkAppSettings.Read.All`. Delegated auth only (app-only not supported by Teams Graph APIs).

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `OutputPath` | string | No | Path to export results as CSV. If not specified, results are returned to the pipeline. |

**Output:** Array of security setting objects with Category, Setting, CurrentValue, RecommendedValue, Status, CheckId, and Remediation properties.

**Examples:**

```powershell
# Display Teams security settings (delegated auth required)
Get-M365TeamsSecurityConfig
```

---

### Get-M365FormsSecurityConfig

Collects Microsoft Forms tenant security and configuration settings.

**Description:**
Queries Microsoft Graph for Microsoft Forms admin settings including external sharing controls, phishing protection, and respondent identity recording. Aligned with CIS Microsoft 365 Foundations Benchmark v6.0.1.

**Required Permissions:** Microsoft Graph -- `OrgSettings-Forms.Read.All`.

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `OutputPath` | string | No | Path to export results as CSV. If not specified, results are returned to the pipeline. |

**Output:** Array of security setting objects with Category, Setting, CurrentValue, RecommendedValue, Status, CheckId, and Remediation properties.

**Examples:**

```powershell
# Display Forms security settings
Get-M365FormsSecurityConfig

# Export to CSV
Get-M365FormsSecurityConfig -OutputPath '.\forms-security-config.csv'
```

---

## Power BI

### Get-M365PowerBISecurityConfig

Collects Power BI security and tenant configuration settings.

**Description:**
Queries Power BI tenant settings for security-relevant configuration including guest access, external sharing, publish to web, sensitivity labels, and service principal restrictions. Uses `Invoke-PowerBIRestMethod` to query the admin API. Aligned with CIS Microsoft 365 Foundations Benchmark v6.0.1.

**Required Permissions:** Requires the `MicrosoftPowerBIMgmt` PowerShell module and an active Power BI connection via `Connect-PowerBIServiceAccount`.

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `OutputPath` | string | No | Path to export results as CSV. If not specified, results are returned to the pipeline. |

**Output:** Array of security setting objects with Category, Setting, CurrentValue, RecommendedValue, Status, CheckId, and Remediation properties.

**Examples:**

```powershell
# Display Power BI security settings
Get-M365PowerBISecurityConfig

# Export to CSV
Get-M365PowerBISecurityConfig -OutputPath '.\powerbi-security-config.csv'
```

---

## Purview

### Get-M365PurviewRetentionConfig

Collects Microsoft Purview data lifecycle retention compliance policy configuration.

**Description:**
Queries the Security & Compliance Center for retention compliance policies and their associated rules. Reports on policy existence, workload coverage (Exchange, Teams, SharePoint/OneDrive), and enforcement mode -- essential for verifying that data lifecycle management requirements are met per regulatory and organizational standards. Aligned with CIS Microsoft 365 Foundations Benchmark v6.0.1 and NIST SP 800-53 AU-11 (Audit Record Retention).

**Required Permissions:** Active Security & Compliance (Purview) connection via `Connect-IPPSSession` or `Connect-Service -Service Purview`.

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `OutputPath` | string | No | Path to export results as CSV. If not specified, results are returned to the pipeline. |

**Output:** Array of security setting objects with Category, Setting, CurrentValue, RecommendedValue, Status, CheckId, and Remediation properties.

**Examples:**

```powershell
# Display Purview retention policy configuration
Get-M365PurviewRetentionConfig

# Export to CSV
Get-M365PurviewRetentionConfig -OutputPath '.\purview-retention-config.csv'
```

---

## Setup

### Grant-M365AssessConsent

Creates and configures an Entra ID app registration with all permissions required by M365-Assess.

**Description:**
Provisions a read-only service principal for `Invoke-M365Assessment` with:

- 22 Microsoft Graph API application permissions (all `.Read.All`)
- 2 read-only Entra ID directory roles (Security Reader, Global Reader)
- 2 Exchange Online RBAC role groups (View-Only Org Management, and Compliance Management unless `-LeastPrivilege` is used)

Supports creating a new app registration from scratch (`-CreateNew`) or configuring an existing one. Saves credentials to `.m365assess.json` for automatic detection by the assessment. Requires Global Administrator or Application Administrator rights.

**Required Permissions:** Global Administrator or Application Administrator in Entra ID. Exchange Administrator for RBAC role group assignment.

**Required Modules:**

- `Microsoft.Graph.Authentication`
- `Microsoft.Graph.Applications`
- `Microsoft.Graph.Identity.DirectoryManagement`
- `ExchangeOnlineManagement`

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `TenantId` | string | Yes | Tenant ID or domain (e.g., `contoso.onmicrosoft.com`). |
| `CreateNew` | switch | No | Creates a new app registration and self-signed certificate from scratch. Uses delegated auth for the bootstrap. Requires `-AdminUpn`. |
| `ClientId` | string | Yes (Existing) | Application (Client) ID of an existing app registration to configure. Required when not using `-CreateNew`. |
| `AppDisplayName` | string | No | Display name for the app registration. Default: `M365-Assess-Reader`. With `-CreateNew`, names the new app. Without, looks up an existing app by name. |
| `CertificateThumbprint` | string | No | Thumbprint of a certificate in `Cert:\CurrentUser\My` for app-only Graph auth. Must be uploaded to the app registration. Not required with `-CreateNew`. |
| `CertificateExpiryYears` | int | No | Years before the generated certificate expires. Default: 2. Only used with `-CreateNew`. Range: 1-10. |
| `AdminUpn` | string | No | UPN of an Exchange/Global Administrator for delegated sessions (app creation, compliance roles, EXO RBAC). Required with `-CreateNew` and for EXO/compliance steps. |
| `SkipGraph` | switch | No | Skip Microsoft Graph API permission assignment. |
| `SkipExchangeRbac` | switch | No | Skip Exchange Online role group assignment. |
| `SkipComplianceRoles` | switch | No | Skip Purview/Compliance Entra directory role assignment. |

**Output:** PSCustomObject with ClientId, CertificateThumbprint, and TenantId for use with `Invoke-M365Assessment`.

**Examples:**

```powershell
# Create a new app registration with all permissions
Grant-M365AssessConsent -TenantId 'contoso.onmicrosoft.com' `
    -AdminUpn 'admin@contoso.onmicrosoft.com' -CreateNew

# Configure an existing app registration
Grant-M365AssessConsent -TenantId 'contoso.onmicrosoft.com' `
    -ClientId '00000000-0000-0000-0000-000000000000' `
    -CertificateThumbprint 'ABC123DEF456' `
    -AdminUpn 'admin@contoso.onmicrosoft.com'

# Graph permissions only (no AdminUpn required)
Grant-M365AssessConsent -TenantId 'contoso.onmicrosoft.com' `
    -ClientId '00000000-0000-0000-0000-000000000000' `
    -CertificateThumbprint 'ABC123DEF456' `
    -SkipExchangeRbac -SkipComplianceRoles
```

---

### Grant-M365AssessPowerPlatformAccess

**Setup cmdlet (tenant-mutating).** Registers the assessment app as a Power Platform management app (`New-PowerAppManagementApp`), the one-time step the `PowerPlatform` section needs before the Power Platform admin API accepts the app. Prompts for confirmation (ConfirmImpact High). Signs in interactively with `Add-PowerAppsAccount`, so run it as a Power Platform administrator or Global Administrator, in a new PowerShell session.

**Requires:** `Microsoft.PowerApps.Administration.PowerShell` (installed for the current user with `-InstallModule`).

| Parameter | Type | Required | Description |
|---|---|---|---|
| `ClientId` | string | Yes | Application (client) ID of the assessment app |
| `M365Environment` | string | No | `commercial` (default), `gcc`, `gcchigh` or `dod` |
| `InstallModule` | switch | No | Install the Power Apps admin module if it is missing |
| `Force` | switch | No | Skip the confirmation prompt |

**Output:** PSCustomObject with ClientId, Environment, Status (`Registered`, `AlreadyRegistered`, `NotConfirmed`) and Detail. Re-running it on a registered app changes nothing.

```powershell
Grant-M365AssessPowerPlatformAccess -ClientId '00000000-0000-0000-0000-000000000000' -InstallModule
```

---

### Grant-M365AssessFabricAccess

**Setup cmdlet (tenant-mutating).** Puts the assessment app in a security group and adds the group to the Fabric tenant setting **Service principals can access read-only admin APIs**, the one-time step the `PowerBI` section needs before Fabric answers the app. Changes no other setting and keeps the other groups on this one. Prompts once for everything it changes (ConfirmImpact High), and `-WhatIf` shows the plan. Commercial cloud, Windows only.

**Requires:** `MicrosoftPowerBIMgmt` and `Microsoft.Graph.Authentication`. The account needs the Fabric Administrator role, and Groups Administrator or User Administrator for the group.

| Parameter | Type | Required | Description |
|---|---|---|---|
| `TenantId` | string | Yes | Tenant ID or primary domain; both sign-ins have to be in this tenant |
| `ClientId` | string | Yes, without `-Remove` | Application (client) ID of the assessment app |
| `GroupName` | string | No | Security group to use or create. Default `M365-Assess Fabric readers` |
| `GroupId` | string | No | Object ID of an existing security group to use instead |
| `Remove` | switch | No | Undo: take the group off the setting |
| `Force` | switch | No | Skip the confirmation prompt |

**Output:** PSCustomObject with Status (`Granted`, `AlreadyGranted`, `Removed`, `NotGranted`, `NotConfirmed`), GroupName, GroupId and Detail.

```powershell
Grant-M365AssessFabricAccess -TenantId 'contoso.onmicrosoft.com' -ClientId '00000000-0000-0000-0000-000000000000'
```

---

## Value Opportunity

### Get-LicenseUtilization

Cross-references tenant licenses against the feature map to determine which features are covered by the tenant's subscriptions.

**Description:**
For each feature defined in `controls/sku-feature-map.json`, checks whether the tenant holds any of the required service plans (from `Get-MgSubscribedSku`). Outputs per-feature license status with the source plan names that satisfy the requirement. Makes no additional API calls beyond the tenant license data passed in via `-TenantLicenses`. Called by the orchestrator as a data collector or dot-sourced by tests.

**Required Permissions:** Microsoft Graph -- `Organization.Read.All` (to retrieve subscribed SKUs via `Resolve-TenantLicenses`).

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `TenantLicenses` | hashtable | Yes | Tenant license data from `Resolve-TenantLicenses`. Must contain an `ActiveServicePlans` property (HashSet of service plan names). |
| `FeatureMap` | object | Yes | Parsed `sku-feature-map.json` object containing `features` and `categories` arrays. |
| `OutputPath` | string | No | Path to export results as CSV. If not specified, results are returned to the pipeline. |

**Output:** Array of PSCustomObjects with `FeatureId`, `FeatureName`, `Category`, `IsLicensed`, `SourcePlans`, `EffortTier`, and `LearnUrl` properties.

**Examples:**

```powershell
# Run as standalone script via orchestrator
.\ValueOpportunity\Get-LicenseUtilization.ps1 -ProjectRoot 'C:\M365-Assess' -AssessmentFolder '.\output'

# Call function directly after dot-sourcing
. .\Get-LicenseUtilization.ps1
$result = Get-LicenseUtilization -TenantLicenses $licenses -FeatureMap $featureMap
```

---

### Get-FeatureAdoption

Scores feature adoption by cross-referencing assessment signals accumulated during the run against each feature's mapped check IDs.

**Description:**
For each feature in `sku-feature-map.json`, determines adoption state by matching finalized collector rows from this assessment against the feature’s `detectionChecks`. Features without a license from `LicenseUtilization` are marked `NotLicensed` and skipped. Adoption uses Pass, Fail and Warning results. All required checks must pass for `Adopted`. Incomplete evidence with passing checks yields `Partial`. No scored checks yields `Unknown`. Optionally reads supplemental CSV signals from the assessment folder for depth metrics. Makes zero new API calls.

**Required Permissions:** None -- reads from in-memory signals and assessment output CSVs only.

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `AdoptionSignals` | hashtable | Yes | Signal dictionary keyed by `CheckId.SubId` with `Status` values. Read from the current run’s collector files after DNS completes. |
| `LicenseUtilization` | PSCustomObject[] | Yes | Output from `Get-LicenseUtilization`. Used to gate scoring to licensed features only. |
| `FeatureMap` | object | Yes | Parsed `sku-feature-map.json` object. |
| `AssessmentFolder` | string | Yes | Path to assessment output folder containing sibling CSVs for depth metric evaluation. |
| `OutputPath` | string | No | Path to export results as CSV. If not specified, results are returned to the pipeline. |

**Output:** Array of PSCustomObjects with `FeatureId`, `FeatureName`, `Category`, `AdoptionState`, `AdoptionScore`, `PassedChecks`, `TotalChecks`, and `DepthMetric` properties.

**Examples:**

```powershell
# Run as standalone script via orchestrator
.\ValueOpportunity\Get-FeatureAdoption.ps1 -ProjectRoot 'C:\M365-Assess' -AssessmentFolder '.\output'

# Call function directly after dot-sourcing
. .\Get-FeatureAdoption.ps1
$result = Get-FeatureAdoption -AdoptionSignals $signals -LicenseUtilization $licData -FeatureMap $featureMap -AssessmentFolder '.\output'
```

---

### Get-FeatureReadiness

Checks prerequisites for non-adopted licensed features and reports whether each feature is ready to enable.

**Description:**
For each feature in `sku-feature-map.json`, determines readiness state based on license status and prerequisite adoption. Features lacking a license are marked `NotLicensed`. Licensed features with unmet prerequisites (from the `prerequisites` field in the feature map) are marked `Blocked` with the list of missing prerequisites. Features with all prerequisites met are marked `Ready`. Makes zero API calls; reads entirely from the outputs of `Get-LicenseUtilization` and `Get-FeatureAdoption`.

**Required Permissions:** None -- reads from sibling collector outputs only.

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `LicenseUtilization` | PSCustomObject[] | Yes | Output from `Get-LicenseUtilization`. |
| `FeatureAdoption` | PSCustomObject[] | Yes | Output from `Get-FeatureAdoption`. Used to evaluate prerequisite adoption state. |
| `FeatureMap` | object | Yes | Parsed `sku-feature-map.json` object. |
| `OutputPath` | string | No | Path to export results as CSV. If not specified, results are returned to the pipeline. |

**Output:** Array of PSCustomObjects with `FeatureId`, `FeatureName`, `Category`, `ReadinessState`, `Blockers`, `EffortTier`, and `LearnUrl` properties.

**Examples:**

```powershell
# Run as standalone script via orchestrator
.\ValueOpportunity\Get-FeatureReadiness.ps1 -ProjectRoot 'C:\M365-Assess' -AssessmentFolder '.\output'

# Call function directly after dot-sourcing
. .\Get-FeatureReadiness.ps1
$result = Get-FeatureReadiness -LicenseUtilization $licData -FeatureAdoption $adoptionData -FeatureMap $featureMap
```

---

### Measure-ValueOpportunity

Merges license utilization, feature adoption, and readiness data into a unified adoption analysis.

**Description:**
Produces an overall adoption percentage across all licensed features, a per-category breakdown with adoption scores, a phased roadmap grouping non-adopted licensed features by effort tier (Quick Win, Medium, Strategic), a gap matrix by category, and a list of non-licensed features. All calculations are derived from the three Value Opportunity collector outputs -- no additional API calls are made. Called by the report renderer to populate the Value Opportunity HTML section.

**Required Permissions:** None -- derived analysis only.

**Parameters:**

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `LicenseUtilization` | PSCustomObject[] | Yes | Output from `Get-LicenseUtilization`. |
| `FeatureAdoption` | PSCustomObject[] | Yes | Output from `Get-FeatureAdoption`. |
| `FeatureReadiness` | PSCustomObject[] | Yes | Output from `Get-FeatureReadiness`. |
| `FeatureMap` | object | Yes | Parsed `sku-feature-map.json` object (for category names and effort tier resolution). |

**Output:** Hashtable with keys: `OverallAdoptionPct` (int), `LicensedFeatureCount` (int), `AdoptedFeatureCount` (int), `PartialFeatureCount` (int), `GapCount` (int), `CategoryBreakdown` (array), `Roadmap` (hashtable keyed by effort tier), `GapMatrix` (array), `NotLicensedFeatures` (array).

**Examples:**

```powershell
# Typically called from the report builder; can also be used interactively
. .\Measure-ValueOpportunity.ps1
$analysis = Measure-ValueOpportunity `
    -LicenseUtilization $licData `
    -FeatureAdoption $adoptionData `
    -FeatureReadiness $readinessData `
    -FeatureMap $featureMap

$analysis.OverallAdoptionPct   # Overall adoption percentage
$analysis.Roadmap.'Quick Win'  # Features ready to enable with low effort
```
