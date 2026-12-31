# Execution Guide

Complete reference for running M365 Assess assessments. For first-time setup, see [QUICKSTART.md](QUICKSTART.md).

## Execution Modes

### Interactive Wizard (default)

Run with no parameters to launch a step-by-step wizard that walks through section selection, tenant ID, authentication method, report options, and output folder.

```powershell
Invoke-M365Assessment
```

The wizard skips any step you already provided on the command line. For example, passing `-Section Identity,Email` skips the section selection step but still prompts for tenant and auth.

### CLI Parameters

Provide all options on the command line for a single-command assessment:

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -Section Identity,Email
```

### Check access before collecting data

Use `-DryRun` to preview the plan offline. Use `-PreflightOnly` in a fresh PowerShell session to sign in with the same identity, cloud and sections you intend to assess.

```powershell
$access = Invoke-M365Assessment -ConnectionProfile 'Contoso' -Section Email,Security -PreflightOnly
$access | Select-Object Status, AffectedSections, ManualReview, PermissionsPath
$access.Services | Format-Table name, status, commands
```

| Status | Next step |
|---|---|
| `Verified` | The selected access checks passed. Run the assessment to confirm the collectors can read the data. |
| `NeedsAttention` | Review `AffectedSections` and `Issues`. Check failed lookups before requesting additional access. |
| `ManualReview` | Verify the listed Power BI, Power Platform or local Active Directory prerequisites separately. |

Always check `ManualReview` for additional sections. `-SkipPurview` excludes Purview from the check. Managed identity cannot sign in to Purview during preflight. Use a certificate to include it.

Preflight writes a log, `_PermissionDeficits.json` and any issues to a separate `Preflight_*` folder. It does not run collectors, install modules, change permissions, generate a report or update baselines. Missing required modules stop the command with setup instructions. Run it separately from `-DryRun`, `-SkipConnection`, baseline options, gates and webhooks.

### Non-Interactive (-NonInteractive)

Suppresses all interactive prompts. Required modules must be pre-installed. Use this for CI/CD pipelines, scheduled tasks, and headless environments.

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -NonInteractive `
    -ClientId '00000000-...' -CertificateThumbprint 'ABC123'
```

**Behavior:** Required module issues log the fix command and exit with an error. Nothing is installed during the run: when an optional module is missing, the checks that need it are left out with a warning. Also triggered automatically when `[Environment]::UserInteractive` is false.

## Common Parameter Combinations

### Quick Scan -- Specific Sections

```powershell
Invoke-M365Assessment -Section Identity,Email -TenantId 'contoso.onmicrosoft.com'
```

### Full CIS Audit -- All Standard Sections

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com'
```

Runs Tenant, Identity, Licensing, Email, Intune, Security, Collaboration, PowerBI, PowerPlatform, and Hybrid by default.

### All Sections Including Opt-In

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -Section All

# All never includes the Compromise hunt; name it to add it
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -Section All,Compromise
```

`All` expands to every standard section plus Inventory, ActiveDirectory, SOC2 and ValueOpportunity.

### Comprehensive -- Everything in One Run

```powershell
# Preview what it covers
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -Comprehensive -DryRun

# Collect everything and write every output
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -Comprehensive
```

In the wizard, enter **C** at the section step. One switch turns on:

| Area | What `-Comprehensive` adds |
|------|----------------------------|
| Sections | Every section, including `Compromise`, which `-Section All` leaves out |
| SharePoint | Permissions on every eligible site (`-SharePointInspectAll`), including files (`-SharePointIncludeFiles`) but not items that only inherit (`-SharePointSkipInherited`), plus owners and nested groups (`-SharePointResolveAccess`). Site settings are added when the SharePoint Online Management Shell is already loaded and connected |
| Outputs | `-AutoBaseline`, `-IncludeTrend`, `-EvidencePackage` and all four `-OscalFramework` exports |

Anything the run can't reach is recorded as a gap and the rest continues. The Active Directory section needs the `ActiveDirectory` PowerShell module (RSAT). Without it, the run leaves the section out and says so at the start, so a pipeline with `-FailOn` doesn't fail on it. When you name the section yourself with `-Section ActiveDirectory`, a missing module still counts as a failed collector.

Options you pass yourself win, so you can narrow the run:

```powershell
# Only the 50 highest-priority sites, folders but not files
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -Comprehensive `
    -SharePointInspectSites 50 -SharePointIncludeFiles:$false

# Read every folder and file, also those that only inherit (much slower)
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -Comprehensive `
    -SharePointSkipInherited:$false
```

It reads every mailbox and site, so a large tenant can take hours. Interactive sign-in also asks for the extra read permissions that the added sections need. The report, evidence package and SharePoint files contain names and permissions: keep them private, or add `-Redact` for a pseudonymised evidence package.

These stay off because they need your input or change where results go: `-FailOn`, `-AlertWebhook`, `-AssessmentDecisionsPath`, `-SharePointReportPath`, `-Redact`, `-WhiteLabel` and `-OpenReport`. `-Comprehensive` cannot be combined with `-QuickScan`.

### Non-Interactive with Certificate Auth

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' `
    -ClientId '00000000-0000-0000-0000-000000000000' `
    -CertificateThumbprint 'ABC123DEF456' `
    -NonInteractive
```

### Non-Interactive with Client Secret

```powershell
$secret = ConvertTo-SecureString 'your-secret' -AsPlainText -Force
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' `
    -ClientId '00000000-0000-0000-0000-000000000000' `
    -ClientSecret $secret `
    -NonInteractive
```

### Managed Identity (Azure VM / Functions)

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -ManagedIdentity -NonInteractive
```

### Device Code Flow (headless or multi-profile browsers)

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -UseDeviceCode
```

Displays a code and URL you can open in any browser profile.

### Custom Output Directory

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -OutputFolder 'C:\Reports' -OpenReport
```

### White-Label Client Report

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -WhiteLabel
```

Removes the M365 Assess GitHub link and Galvnyz attribution, and puts the assessed company's name and Entra branding logo in the report header. Ideal for client delivery.

### Report content

Full is the default. It embeds approved CSV records and available workbook and bridge exports. Keep the HTML and saved copies private. To leave these files separate, choose **Lightweight report** in the wizard or run the following command. Lightweight still includes sensitive findings.

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -ReportMode Lightweight
```

### Compact Report

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -CompactReport
```

Opens the report in Findings instead of the Briefing. With `-ReportMode Legacy`, it produces a lean, findings-focused report instead: the executive briefing, critical exposure, compromise indicators, findings and roadmap, without the overview, posture, scoring, trend, framework, domain and appendix sections, and with a note at the top saying so. `-QuickScan` turns it on unless you pass `-CompactReport:$false`.

### Quick Scan

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -QuickScan
```

Focuses on Critical and High severity checks. It also checks folder permissions on the 10 SharePoint sites with the strongest signs of oversharing. Each site gets at most 100 items, 200 requests or about 20 seconds, so the check adds up to about 3.5 minutes plus the time to list your sites. A site that reaches a limit is marked as capped. Files, owners and nested groups are not checked: use `-Comprehensive` for those.

The check needs `Sites.Read.All` and `Reports.Read.All`, so interactive sign-in may ask for them. Results appear under **SharePoint** in the report and don't affect the score. If the tenant can't be verified, the check is skipped and the rest of the run continues.

Any `-SharePoint...` option you pass replaces this check, and `-SharePointReview:$false` turns it off. Runs with `-FailOn` leave it out, so a missing permission can't fail an existing pipeline.

### Skip Purview to Save Time

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -SkipPurview
```

Skips the Purview (Security & Compliance) connection, saving approximately 46 seconds.

### Baseline and Drift Tracking

```powershell
# Save an auto-labelled baseline after an assessment (label = manual-<timestamp>)
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -SaveBaseline

# Save with a custom label
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -SaveBaseline -BaselineLabel 'PreChange'

# Compare against a previous baseline (adds Drift sheet to XLSX)
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -CompareBaseline 'PreChange'

# Auto-save a baseline after every run, and carry over its accepted risks
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -AutoBaseline

# List saved baselines for a tenant
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -ListBaselines
```

**Changes** and the **Drift** sheet leave out differences that say nothing about the tenant, or say what they are:

- **Checked differently since vX.Y.Z**: the baseline comes from an older version of M365 Assess, and the check works differently now. It does not count as Regressed or Improved.
- **No longer in the log window**: a check that searches a log no longer finds an event, because the event is older than the period it searches. That does not mean anyone dealt with it.
- A day count such as "540 days ago" that only moved on gives no entry.

**Changes** also lists the accounts, admin roles, apps, mailbox access, forwarding, connectors, partner organizations and devices that were added, changed or removed, most important first. This needs a full read in both runs: when a list is incomplete in one of them, the page names it and compares nothing, because a missing account could just be unread. Values that move every day, such as the last sign-in or the mailbox size, are not compared.

To run on a schedule and fail a pipeline on findings or regressions, see
[CI/CD and continuous compliance](CICD.md) (`-FailOn`, `-AlertWebhook`, pipeline templates).

### Pre-Existing Connections

```powershell
# Connect manually first
Connect-MgGraph -Scopes 'User.Read.All','Directory.Read.All'
Connect-ExchangeOnline

# Then run with -SkipConnection
Invoke-M365Assessment -SkipConnection
```

## Expected Runtimes

Approximate runtimes for a typical SMB tenant (10--500 users). Actual times vary by tenant size and network latency.

| Section | Approximate Runtime |
|---------|-------------------|
| Tenant | ~10 seconds |
| Identity | ~30 seconds |
| Licensing | ~5 seconds |
| Email | ~2 minutes, most of it reading [outside activity](#outside-activity) from the audit log |
| Intune | ~15 seconds |
| Security | ~60 seconds |
| Collaboration | ~20 seconds |
| PowerBI | ~30 seconds |
| PowerPlatform | ~10 seconds |
| Hybrid | ~10 seconds |
| Inventory | ~30 seconds (opt-in) |
| ActiveDirectory | ~15 seconds (opt-in) |
| SOC2 | ~20 seconds (opt-in) |
| ValueOpportunity | ~20 seconds (opt-in) |
| Compromise | Depends on mailbox count: one inbox-rule query per mailbox (opt-in, never part of `All`) |

**Total for default sections:** 5--8 minutes for a full scan (including service connections and report generation).

### Parallel collection

Runs that sign in with an app registration (`-CertificateThumbprint`, `-CertificatePath` or `-ClientSecret`) collect from Graph, Exchange Online and Purview at the same time. They open up to six extra sessions with the same credentials: three for Graph, two for Exchange Online and one for Purview. Interactive, device code, managed identity and `-Certificate` object runs collect one item at a time.

Results are the same as a sequential run, except that SOC 2 audit evidence can also include sharing and DLP events, which need an Exchange session. The console shows milestones: each section as the run reaches it, with the time elapsed. The log lists every collector. If an extra session fails, the main session does its work.

A SharePoint review with automatic site selection or explicit sites starts in one more session as soon as the site inventory is collected, and runs alongside everything else. With `-SharePointReadSitePolicy` or the site picker, it runs after the other collectors.

Each extra session is a separate PowerShell process. While the run lasts, their results are held in a private folder in your temp directory, which is deleted at the end. Add `-Sequential` if the computer is short on memory or the tenant is being throttled.

**Tips to reduce runtime:**
- Sign in with an app registration to collect in parallel
- Use `-SkipPurview` to skip the Purview connection (~46 seconds saved)
- Use `-Section` to run only the sections you need
- Use `-QuickScan` to run only Critical and High severity checks and leave out [outside activity](#outside-activity)

## Output Files

All output lands in a timestamped subfolder under the output directory:

```
M365-Assessment/Assessment_YYYYMMDD_HHMMSS_<tenant>/
```

| File | Description |
|------|-------------|
| `*.csv` | Per-collector raw data (one CSV per collector, numbered by section) |
| `_Assessment-Report_<tenant>.html` | Self-contained HTML report -- opens in any browser |
| `_Compliance-Matrix_<tenant>.xlsx` | Framework compliance matrix with dynamic columns (requires ImportExcel module) |
| `_Assessment-Log_<tenant>.txt` | Timestamped execution log with connection details and timing |
| `_Assessment-Issues_<tenant>.log` | Issue report with recommendations for failed or warning checks |
| `_Assessment-Summary_<tenant>.csv` | Status of every collector (Success, Warning, Skipped, Failed) |
| `_Gate-Result.json` | CI gate verdict (with `-FailOn`; see [CI/CD](CICD.md)) |
| `_Assessment-OSCAL-<framework>.json` | OSCAL assessment results (with `-OscalFramework`; see [OSCAL export](OSCAL-EXPORT.md)) |

## Environment Support

M365 Assess supports four Microsoft 365 cloud environments:

| Environment | Flag | Notes |
|-------------|------|-------|
| **Commercial** | `-M365Environment commercial` | Default. Auto-detected when not specified. |
| **GCC** | `-M365Environment gcc` | US Government Community Cloud |
| **GCC High** | `-M365Environment gcchigh` | Sovereign cloud endpoints |
| **DoD** | `-M365Environment dod` | Sovereign cloud endpoints |

The environment is **auto-detected** from tenant metadata when `-M365Environment` is not explicitly specified. Specify the flag only when auto-detection fails or you want to override.

```powershell
# GCC High tenant
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.us' -M365Environment gcchigh
```

## Authentication Methods

| Method | Parameters | Best For |
|--------|-----------|----------|
| Interactive (browser) | `-TenantId` | Ad-hoc assessments |
| Device code | `-TenantId -UseDeviceCode` | Multi-profile browsers, remote sessions |
| UPN hint | `-TenantId -UserPrincipalName admin@contoso.com` | Bypassing WAM broker errors |
| Certificate | `-TenantId -ClientId -CertificateThumbprint` | Production automation |
| Client secret | `-TenantId -ClientId -ClientSecret` | Testing (less secure than cert) |
| Managed identity | `-TenantId -ManagedIdentity` | Azure VMs, Functions, Automation |
| Pre-existing | `-SkipConnection` | Manual connection management |

See [AUTHENTICATION.md](AUTHENTICATION.md) for App Registration setup and detailed auth examples.

## Report Customization Flags

| Flag | Effect |
|------|--------|
| `-WhiteLabel` | Remove M365 Assess attribution from the report footer |
| `-LogoPath` | Show your own logo file in the white label header |
| `-BrandColor` | Match a white label report to a company's brand colors |
| `-ReportMode` | `Full` (default) embeds available source records and companions. `Lightweight` keeps sources separate. `Legacy` restores the previous renderer. [Compare modes](REPORT-MIGRATION.md) |
| `-CompactReport` | Open the report in Findings. With `-ReportMode Legacy`, leave out the overview, posture, scoring, framework, domain and appendix sections. |
| `-SkipPurview` | Skip the Purview connection and DLP/retention collectors (~46s saved) |
| `-OpenReport` | Open the HTML report in the default browser after generation |

## Troubleshooting

**Assessment exits immediately with module errors**
In non-interactive mode, missing required modules cause an immediate exit. Check `_Assessment-Log_<tenant>.txt` for the exact `Install-Module` commands to run.

**PowerBI section is skipped**
Install the optional module: `Install-Module MicrosoftPowerBIMgmt -Scope CurrentUser`

**Purview section adds ~46 seconds**
The Purview (Security & Compliance) connection is slow. Use `-SkipPurview` if DLP/retention assessment is not needed.

**Browser does not open for authentication**
Use `-UseDeviceCode` for device code flow, or `-UserPrincipalName admin@contoso.com` to bypass WAM broker issues.

**Execution policy blocks scripts (ZIP download)**
```powershell
Get-ChildItem -Path .\M365-Assess\src -Recurse -Filter *.ps1 | Unblock-File
```

## Available Sections

| Section | Collectors | What It Covers |
|---------|-----------|----------------|
| **Tenant** | Tenant Info | Organization profile, verified domains, security defaults |
| **Identity** | User Summary, MFA Report, SMTP Sign-Ins, Admin Roles, Conditional Access, App Registrations, Password Policy, Entra Security Config | User accounts, MFA status, RBAC, CA policies, app registrations, consent settings, password protection |
| **Licensing** | License Summary | SKU allocation and assignment counts |
| **Email** | Mailbox Summary, Mail Flow, Email Security, EXO Security Config, Outside Activity, DNS Authentication | Mailbox types, transport rules, anti-spam/phishing, modern auth, Exchange Web Services, mailboxes that may use SMTP AUTH, audit settings, external sender tagging, SPF/DKIM/DMARC, and mail and files that reached people outside (see [Outside activity](#outside-activity)) |
| **Intune** | Device Summary, Compliance Policies, Compliance Settings, Config Profiles, Intune Security Config, Mobile Encryption, Port Storage, App Control, FIPS, Device Inventory, Auto Discovery, Removable Media, Device Baselines | Managed devices, compliance state, the compliance settings that devices fail, configuration profiles, CMMC L2 security controls, and assigned policies compared with the CIS Windows 11, Defender Antivirus, Edge and Office benchmarks. Includes an Intune Overview dashboard with device metrics and category coverage grid. |
| **Security** | Secure Score, Improvement Actions, Defender Policies, Defender Security Config, DLP Policies, Critical Exposure | Microsoft Secure Score, Defender for Office 365, anti-phishing/spam/malware, Safe Links/Attachments, data loss prevention, critical exposure checks (stale admins, CA exclusions, break-glass, device wipe audit) |
| **Collaboration** | SharePoint & OneDrive, SharePoint Security Config, Teams Access, Teams Security Config, Forms Security Config | Sharing settings, external sharing controls, sync restrictions, Teams meeting policies, third-party app restrictions, Forms phishing/data sharing settings |
| **Hybrid** | Hybrid Sync | Microsoft Entra Connect sync status and domain configuration |
| **PowerBI** | Power BI Security Config | 12 Power BI tenant setting checks (CIS 9.1.x): guest access, external sharing, publish to web, sensitivity labels, service principal restrictions. Requires MicrosoftPowerBIMgmt module. |
| **PowerPlatform** | Power Platform Security Config | Nine CISA SCuBA Power Platform policies: environment creation, DLP coverage, tenant isolation, Power Pages. App-only auth plus a one-time management app registration; see [AUTHENTICATION.md](AUTHENTICATION.md#power-platform-one-time-setup). |
| **Inventory** *(opt-in)* | User, Mailbox, Group, Teams, SharePoint, OneDrive Inventory | Per-object inventory: user accounts with sign-in activity, mailboxes, distribution lists, M365 groups, Teams, SharePoint sites, OneDrive accounts. Browse it in the report's **Inventory** page |
| **ActiveDirectory** *(opt-in)* | AD Domain & Forest, AD DC Health, AD Replication, AD Security | Domain/forest topology, DC health via dcdiag, replication partners and lag, password policies, privileged group membership. Includes a hybrid sync dashboard panel in the report home view. Requires RSAT or domain controller access. |
| **SOC2** *(opt-in)* | Security Controls, Confidentiality Controls, Audit Evidence, Readiness Checklist | SOC 2 Trust Services Criteria assessment: security and confidentiality controls, 30-day audit log evidence collection, organizational readiness checklist for non-automatable criteria (CC1-CC5, CC8-CC9) |
| **ValueOpportunity** *(opt-in)* | License Utilization, Feature Adoption, Feature Readiness, Subscriptions, Service Usage | Says which licensed features are in use, partly set up, not in use or not verified, for the **Value Opportunity** page. Adds paid seats to review, renewal dates and active users. Reads what the other sections collected, so run it together with them. |
| **Compromise** *(opt-in)* | Compromise Indicators (Mailbox), Compromise Indicators (Directory), Compromise Indicators (Identity Protection), Compromise Indicators (Audit Log) | Hunts for signs of compromise: inbox, mailbox and transport rules sending mail out, high-impact consent grants, new application credentials and owners, privileged role additions, federation, Conditional Access, MFA and partner tampering, Identity Protection risk, and audit logging switched off. Not part of the posture score and never included by `All`. See [COMPROMISE-HUNT.md](COMPROMISE-HUNT.md). |

### Outside activity

Settings show how data could leave a tenant. The Email section also reads what Microsoft 365 recorded as leaving, and writes it to `11d-Outside-Activity.csv`:

| Activity | Period | Source |
|----------|--------|--------|
| Mail that Exchange delivered to, or blocked for, each outside address that a mailbox forward or mail flow rule sends to | 90 days | Message trace |
| Forwarding to an outside address that was set, when, and by which account | 180 days | Audit log |
| Files that guests and anonymous link users opened or downloaded | 30 days | Audit log |
| Files and sites shared with guests or with anyone | 30 days | Audit log |
| eDiscovery exports that were started | 180 days | Audit log |

The report lists the activity under **Inventory → Outside activity** and brings what needs a decision into the Briefing. Nothing here is scored, because the same activity can be normal work.

- **Zero is only shown for a period that was read in full.** Otherwise the activity is marked partly read or not collected, with the reason.
- **Access needed:** Exchange Online with `View-Only Organization Management`, and View-Only Audit Logs (in the `Compliance Management` role group) for the audit log. App registrations set up with `-LeastPrivilege` leave that group out, so they get only the message trace.
- **Older inbox rules are not in this list.** The Email section knows an inbox rule only when the audit log shows it being set. Add `-Section Compromise` to read every current inbox rule, one mailbox at a time, with the mail delivered to each outside address.
- **Message counts cover the address, not the forward.** Mail that someone sent to the same address by hand is included.
- **Not covered:** files copied after a normal download, how much an app read, and guests who only viewed a file in the browser. Alerts in Microsoft Defender are the right tool for unusual downloads, because one run cannot tell what is normal for a person.

`-QuickScan` leaves this report out. In a busy tenant the audit log can take several minutes, so each search has a time limit and says what it covered.

## Parameters

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `-Section` | string[] | Tenant, Identity, Licensing, Email, Intune, Security, Collaboration, PowerBI, PowerPlatform, Hybrid | Sections to assess. Add `Inventory`, `ActiveDirectory`, `SOC2`, `ValueOpportunity` opt-in sections. Use `All` to run every section except `Compromise`, which must be named explicitly. |
| `-CompromiseLookbackDays` | int | 30 | Days of directory audit history the `Compromise` section reviews (1-90). The effective window is limited by Entra audit log retention (7 days, or 30 with Entra ID P1/P2). |
| `-TenantId` | string | *(wizard prompt)* | Tenant ID or `*.onmicrosoft.com` domain |
| `-OutputFolder` | string | `.\M365-Assessment` | Base output directory |
| `-SkipConnection` | switch | | Skip service connections (use pre-existing) |
| `-ClientId` | string | | App Registration client ID for certificate auth |
| `-CertificateThumbprint` | string | | Certificate thumbprint for app-only auth (Windows certificate store) |
| `-CertificatePath` | string | | Path to a `.pfx` file for app-only auth; use on Linux and macOS, where there is no certificate store |
| `-CertificatePassword` | SecureString | | Password for the `-CertificatePath` file |
| `-Certificate` | X509Certificate2 | | A certificate object for app-only auth |
| `-ClientSecret` | SecureString | | App Registration client secret for app-only auth |
| `-UserPrincipalName` | string | | UPN for interactive auth (avoids WAM broker issues) |
| `-UseDeviceCode` | switch | | Use device code flow for headless environments |
| `-DisableWAM` | switch | | Kept for compatibility. Exchange Online and Purview interactive sign-in now always skips the Windows broker |
| `-ManagedIdentity` | switch | | Use Azure managed identity auth (VMs, App Service, Functions) |
| `-ConnectionProfile` | string | | Name of a saved connection profile (per-user app-data; legacy `.m365assess.json` at module root still readable) |
| `-NonInteractive` | switch | | Skip all interactive prompts; log errors and exit on required module issues, skip sections for optional ones |
| `-M365Environment` | string | `commercial` | Cloud environment: `commercial`, `gcc`, `gcchigh`, `dod` |
| `-QuickScan` | switch | | Run only Critical and High severity checks for faster CI/CD or daily monitoring, plus a short check of the 10 riskiest SharePoint sites. See [Quick Scan](#quick-scan) |
| `-Comprehensive` | switch | | Turn on every section, the all-site SharePoint review and every output. Options you pass yourself win. See [Comprehensive](#comprehensive----everything-in-one-run) |
| `-Sequential` | switch | | Collect one item at a time. Turns off [parallel collection](#parallel-collection) for app registration runs |
| `-CompactReport` | switch | | Start the report in Findings; with `-ReportMode Legacy`, a findings-focused report without the overview sections. Set automatically by `-QuickScan` |
| `-ReportTheme` | string | `System` | Theme the report opens with: `System` (follows the viewer's light or dark setting), `Neon`, `Console`, `Light`, `HighContrast`. Viewers can switch in the report |
| `-ReportDensity` | string | `Compact` | Default table density: `Compact` or `Comfort` |
| `-HeadlineFramework` | string[] | newest CIS M365 | Framework id(s) for the Executive Briefing headline, such as `cis-m365-v7` or `cmmc` (ids are the file names in `controls/frameworks/`) |
| `-ApplicableFramework` | string[] | all | Framework id(s) that apply to the organization. Open checks for other frameworks only leave the Briefing and the roadmap. See [Choose the frameworks that apply](COMPLIANCE.md#choose-the-frameworks-that-apply) |
| `-LogoPath` | string | | SVG, PNG or JPEG logo for the white label header, shown instead of the company name. Requires `-WhiteLabel` |
| `-BrandColor` | string[] | | One to four quoted hex colors for a white label report. The first fills the header and colors links, and the others form a band under it. Requires `-WhiteLabel` |
| `-WhiteLabel` | switch | | Hide M365 Assess GitHub link and Galvnyz attribution from the report footer |
| `-SkipPurview` | switch | | Skip Purview/DLP collector and connection (saves ~46s) |
| `-DryRun` | switch | | Preview sections, services, scopes, and check counts without connecting |
| `-PreflightOnly` | switch | | [Check access](#check-access-before-collecting-data) with live sign-ins before running collectors |
| `-OpenReport` | switch | | Auto-open the HTML report in the default browser after generation |
| `-SaveBaseline` | switch | | Save a policy baseline snapshot for future drift comparison. Auto-labels as `manual-<timestamp>`; combine with `-BaselineLabel` for a custom label |
| `-BaselineLabel` | string | | Optional custom label to use with `-SaveBaseline` (e.g. `'sprint-end'`). Ignored without `-SaveBaseline` |
| `-CompareBaseline` | string | | Compare the current run against a previously saved baseline and show drift in the XLSX |
| `-AutoBaseline` | switch | | Automatically save and compare against the most recent baseline for this tenant |
| `-ListBaselines` | switch | | List all saved baselines for the current tenant and exit |
| `-IncludeTrend` | switch | | Show the posture trend section when two or more baselines exist |
| `-FailOn` | string[] | | CI gate: `Critical`, `High`, `Medium`, `Low`, `Regression`, `Unknown`. See [CI/CD](CICD.md) |
| `-AlertWebhook`, `-AlertWebhookType`, `-AlertOn` | | | Post the drift and gate summary to Teams, Slack or any JSON endpoint. See [CI/CD](CICD.md) |
| `-AssessmentDecisionsPath` | string | | Accepted risks and attestations file. With `-AutoBaseline`, later runs carry it over. See [Assessor decisions](ASSESSOR-DECISIONS.md) |
| `-SkipSavedDecisions` | switch | | With `-AutoBaseline`, do not carry over the decisions saved with an earlier baseline |
| `-DecisionWarningDays` | int | `30` | Warn about, and mark in the report, decisions that expire within this many days (0 to 366). `0` turns the early warning off |
| `-OscalFramework` | string[] | | Also write OSCAL assessment results: `nist-800-53`, `fedramp`. See [OSCAL export](OSCAL-EXPORT.md) |
| `-EvidencePackage`, `-Redact` | switch | | Build a sealed evidence package, optionally pseudonymised. See [Evidence package](EVIDENCE-PACKAGE.md) |
| `-ReportMode` | string | `Full` | `Full`, `Lightweight` or `Legacy`. See [Report customization flags](#report-customization-flags) |

When no connection parameters are provided (`-TenantId`, `-SkipConnection`, `-ClientId`, or `-ManagedIdentity`), an interactive wizard prompts for tenant, auth method, and output folder. If `-Section` or `-OutputFolder` are provided on the command line, those wizard steps are skipped automatically.

## Connection Profiles

Connection profiles let you save tenant and auth settings once and reuse them across runs. Profiles are stored per-user under `%APPDATA%\M365-Assess\profiles.json` (Windows) or `~/.config/M365-Assess/profiles.json` (Linux/macOS). Profiles created on older versions at the module-root `.m365assess.json` continue to load; they're migrated to the new location on the next save. For GCC/GCC High/DoD tenants, pass `-M365Environment gcc` (or `gcchigh`, `dod`) when creating the profile.

### Create a profile

```powershell
# Interactive (browser sign-in)
New-M365ConnectionProfile -ProfileName 'Contoso' -TenantId 'contoso.onmicrosoft.com' -AuthMethod Interactive

# Device code (headless / remote sessions)
New-M365ConnectionProfile -ProfileName 'ContosoDevice' -TenantId 'contoso.onmicrosoft.com' -AuthMethod DeviceCode

# Certificate / app-only (CI/CD, unattended)
New-M365ConnectionProfile -ProfileName 'ContosoCert' -TenantId 'contoso.onmicrosoft.com' -AuthMethod Certificate -ClientId 'xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx' -CertificateThumbprint 'ABCDEF1234567890...' -AppName 'M365-Assess App Reg'
```

### Use and manage profiles

```powershell
# Run using a saved profile
Invoke-M365Assessment -ConnectionProfile 'Contoso'

# QuickScan using a cert-auth profile -- no interactive prompts
Invoke-M365Assessment -ConnectionProfile 'ContosoCert' -QuickScan -NonInteractive

# List, view, update (upsert), and remove profiles
Get-M365ConnectionProfile
Get-M365ConnectionProfile -ProfileName 'Contoso'
Set-M365ConnectionProfile -ProfileName 'Contoso' -TenantId 'contoso.onmicrosoft.com' -AuthMethod DeviceCode
Remove-M365ConnectionProfile -ProfileName 'OldTenant'
Remove-M365ConnectionProfile -All
```

## Module Management

The orchestrator detects missing or incompatible PowerShell modules **before** connecting to any service. Detection is section-aware: only modules needed by the selected sections are checked.

| Module | Condition | Severity | Action |
|--------|-----------|----------|--------|
| Microsoft.Graph.Authentication | Not installed | Required | Install latest |
| ExchangeOnlineManagement | Missing or below 3.10.1 | Required | Install tested baseline 3.10.1 side-by-side |
| PowerShell | Below 7.6 with Exchange/Purview selected | Required | Start PowerShell 7.6+ |
| MicrosoftPowerBIMgmt | Not installed | Recommended | Install or skip PowerBI section |
| MicrosoftTeams | Not installed, Collaboration selected | Recommended | Install, or the Teams admin settings show as not collected |

The module helper installs EXO 3.10.1 when needed and preserves other versions.
It no longer downgrades EXO or copies bundled identity DLLs. The connector selects
the newest installed stable EXO version at or above 3.10.1 and authenticates Graph
first. If module repair fails or is declined, unresolved requirements stop the run.
Interactive EXO/Purview sign-in always skips Microsoft's WAM broker, which fails
after Graph has signed in within the same process. Start a fresh session when changing EXO versions.

In non-interactive mode, required module issues are logged with the exact install command and the script exits; optional module issues drop the dependent section and continue. On Windows, files extracted from a ZIP are tagged with an NTFS Zone.Identifier that blocks execution under `RemoteSigned`; the orchestrator prompts to `Unblock-File` (interactive) or logs the command and exits (non-interactive).

## Individual Scripts

Collectors and report generation can run standalone from a source checkout:

```powershell
# Connect to the required service, then run a single collector
& ./src/M365-Assess/Common/Connect-Service.ps1 -Service Graph -Scopes 'User.Read.All','AuditLog.Read.All'
& ./src/M365-Assess/Entra/Get-InactiveUsers.ps1 -DaysInactive 90
```

| Script | Purpose |
|--------|---------|
| `src/M365-Assess/Entra/Get-MfaReport.ps1` | MFA enrollment and capability report |
| `src/M365-Assess/Entra/Get-InactiveUsers.ps1` | Users inactive for 90+ days |
| `src/M365-Assess/Exchange-Online/Get-MailFlowReport.ps1` | Mail flow rules and connectors |
| `src/M365-Assess/Exchange-Online/Get-OutsideActivityReport.ps1` | Mail and files that reached people outside, and when forwards were set |
| `src/M365-Assess/Common/Export-AssessmentReport.ps1` | Regenerate HTML report from existing CSVs |
| `src/M365-Assess/Common/Export-ComplianceMatrix.ps1` | Generate XLSX compliance matrix |

## See Also

- [QUICKSTART.md](QUICKSTART.md) -- First assessment on a fresh machine
- [AUTHENTICATION.md](AUTHENTICATION.md) -- Auth methods and App Registration setup
- [REPORT-USER-GUIDE.md](REPORT-USER-GUIDE.md) -- Report features, interactive walkthrough, and customization
- [COMPLIANCE.md](COMPLIANCE.md) -- Framework mappings and XLSX export
- [COMPATIBILITY.md](../reference/COMPATIBILITY.md) -- Module versions and known incompatibilities
