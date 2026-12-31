# Multi-Framework Compliance

The HTML report includes a **Compliance Overview** section that maps all assessed security controls across 21 compliance frameworks simultaneously. No parameters needed; all framework data is always included.

**Assessment scope:** M365-Assess provides best-effort checks and framework mappings to support security insights, audit preparation, and alignment. Some requirements allow multiple implementations or require organizational and procedural evidence beyond the settings assessed here. A passing check does not establish that a framework requirement is fully satisfied, and a deviation from this baseline does not by itself establish noncompliance. Determine applicability within your system's scope and validate supporting evidence with the responsible assessor. Recorded attestations document reviewer judgments; they do not constitute certification.

## Supported Frameworks

| Framework | Id | Controls | Profiles / levels |
|-----------|----|----------|-------------------|
| CIS Microsoft 365 Foundations Benchmark v7.0.0 | `cis-m365-v7` | 160 | E3-L1, E3-L2, E5-L1, E5-L2 |
| NIST SP 800-53 Rev 5 | `nist-800-53` | 1,189 | Low, Moderate, High, Privacy |
| NIST Cybersecurity Framework 2.0 | `nist-csf` | 106 | — |
| ISO/IEC 27001:2022 Annex A (reference controls) | `iso-27001` | 93 | — |
| DISA STIG: Microsoft Entra ID | `stig` | 10 | — |
| ISO/IEC 27002:2022 | `iso-27002` | 93 | — |
| PCI DSS v4.0.1 | `pci-dss` | 63 | — |
| CMMC 2.0 | `cmmc` | 110 | L1, L2, L3 |
| HIPAA | `hipaa` | 59 | — |
| CISA Secure Cloud Business Applications (SCuBA) | `cisa-scuba` | 112 | — |
| SOC 2 Trust Services Criteria | `soc2` | 11 | — |
| ASD Essential Eight | `essential-eight` | 24 | ML1, ML2, ML3 |
| CIS Controls v8.1 | `cis-controls-v8` | 153 | IG1, IG2, IG3 |
| FedRAMP Rev 5 | `fedramp` | 325 | LI-SaaS, Low, Moderate, High |
| MITRE ATT&CK | `mitre-attack` | 201 | — |
| EU GDPR | `gdpr` | 99 | — |
| ISO/IEC 27017:2015 | `iso-27017` | 132 | — |
| NIST SP 800-171 Rev. 2 | `nist-800-171` | 110 | — |
| EU NIS2 | `nis2` | 30 | — |
| CIS Microsoft 365 Foundations Benchmark v6.0.1 | `cis-m365-v6` | 139 | E3-L1, E3-L2, E5-L1, E5-L2 |

The report and XLSX read these definitions from `controls/frameworks/*.json`, one file per framework. Use the id with `-HeadlineFramework` to choose the framework the Executive Briefing leads with.

**CIS profiles** show a compliance score (pass rate against benchmarked controls). Other frameworks show coverage mapping, indicating which of your assessed findings align to that framework's controls.

## Choose the frameworks that apply

Most organizations answer to a few frameworks. By default the report ranks open checks from all of them together, so a check that matters mainly for CMMC can stand next to one from the CIS benchmark. Name the frameworks that apply, and the plan covers only those:

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -ApplicableFramework 'cis-m365-v7', 'cisa-scuba'
```

| Place | What happens to an open check that maps only to other frameworks |
|---|---|
| **Briefing**, client summary and executive summary | Left out of the priorities. A line says how many there are |
| **Findings → Actions** | Left out of the roadmap. **Plan scope → Other frameworks** lists them |
| Roadmap CSV, findings PDF and the workbook's Remediation Roadmap | Listed last, as "Other frameworks" |
| **Findings** and **Compliance** | Stays where it is |
| Pass rates | Still counted, so you can compare the number with earlier runs |

Three kinds of checks always stay in the plan: critical ones, open Defender alerts, and checks that map to no framework.

Broad frameworks leave little out. SOC 2 and NIST 800-53 map to almost every check, while `cis-m365-v7` alone maps to about half of them. With `-ReportMode Legacy` only the workbook follows the choice.

## Compliance Overview Features

The report's Compliance Overview pane provides:

- **Framework selector** with checkbox controls to toggle which frameworks are visible (all on by default)
- **Coverage cards** showing pass rate for CIS profiles and mapped control coverage for other frameworks
- **Status filter** to filter findings by Pass, Fail, Warning, Review, or Info
- **Cross-reference matrix** table with every assessed finding and columns for each framework's mapped control IDs

### License-Aware Check Gating

When the assessment detects that a tenant lacks a specific service plan (e.g., `AAD_PREMIUM_P2` for Conditional Access authentication strengths), it skips checks that require that plan and marks them as `NotLicensed` in the report. This prevents false negatives for features the tenant cannot use. 25 checks are mapped to specific service plans in `controls/licensing-overlay.json`.

### Quick Scan Mode

The `-QuickScan` switch limits the assessment to Critical and High severity checks only, reducing execution time for rapid health checks. The report banner indicates when Quick Scan mode was used.

### Device Baselines

The Intune section compares your assigned policies with four CIS benchmarks, one recommendation at a time:

| Benchmark | Profiles | Recommendations |
| --- | --- | --- |
| CIS Microsoft Intune for Windows 11 v5.0.1 | Level 1, Level 2, BitLocker | 419 |
| CIS Microsoft Intune for Microsoft Defender Antivirus v1.0.1 | Level 1, Level 2 | 55 |
| CIS Microsoft Edge v5.0.1 | Level 1, Level 2 | 147 |
| CIS Microsoft Office Enterprise v2.0.0 | Level 1, Level 2 | 240 |

Each benchmark profile is one check, `INTUNE-BASELINE-001` to `INTUNE-BASELINE-009`. The score is the share of its recommendations that an assigned policy sets to a passing value. The **Device baselines** tab on the report's **Compliance** page lists every recommendation with its current value and the policy that sets it. The Excel matrix has the same data on the **Device Baselines** and **Baseline Detail** sheets.

| Result | Meaning |
| --- | --- |
| Pass | An assigned policy sets a passing value. |
| Fail | An assigned policy sets another value. |
| Warning | Assigned policies disagree, and at least one sets a passing value. |
| Review | No assigned policy sets it, or it needs a manual check. |

A setting that Intune does not configure is **Review** and not **Fail**, because Group Policy, a script or the Windows default can still apply. The exception is a requirement in a Windows compliance policy, which only Intune can set: without an assigned policy that has it, the result is **Fail**. The comparison reads settings catalog, endpoint security and Windows compliance policies. It does not read templates, administrative templates or custom OMA-URI profiles. Office settings can also come from Cloud Policy, which Microsoft provides no API to read. An assignment shows what you intend, not what each device received.

The rules hold the recommendation number, a short title, the Intune setting ID and the passing value. CIS benchmark text and build kits are not included. Get those from [CIS](https://www.cisecurity.org/cis-benchmarks).

### Application Security Cluster

24 `ENTRA-ENTAPP-*` checks audit enterprise application security including dangerous permissions, consent grants, credential hygiene, and app ownership.

### Value Opportunity Analysis

The `-Section ValueOpportunity` parameter adds the **Value Opportunity** page. Three collectors (`Get-LicenseUtilization`, `Get-FeatureAdoption`, `Get-FeatureReadiness`) say which licensed security and compliance features are in use, which are not, and what has to be set up first. They read what the other sections collected, so run them together. Two more (`Get-SubscriptionReport`, `Get-ServiceUsage`) add renewal dates and active users. `Get-FeatureSetting` runs with the Intune and Security sections and reads the settings of features that no check covers.

## CheckId System

Every security check has a unique identifier following the pattern `{COLLECTOR}-{AREA}-{NNN}`:

```
ENTRA-ADMIN-001      Entra ID admin role check #1
EXO-FORWARD-001      Exchange Online forwarding check #1
DEFENDER-SAFELINKS-001 Defender Safe Links check #1
```

Individual settings within a check get sub-numbered for traceability:

```
ENTRA-ADMIN-001.1    First setting assessed under ENTRA-ADMIN-001
ENTRA-ADMIN-001.2    Second setting assessed under ENTRA-ADMIN-001
```

<!-- registry-stats:checks:begin -->
The assessment suite runs **340 security checks** across **18 collector families** (Backup, CAEvaluator, Compliance, CompromiseHunt, CriticalExposure, Defender, DNS, EntApp, Entra, ExchangeOnline, Forms, Intune, PowerBI, PowerPlatform, PurviewRetention, SharePoint, StrykerReadiness, Teams), each mapped to one or more compliance frameworks. The registry holds 350; the other 10 are mapped but not built yet.
<!-- registry-stats:checks:end -->

## Control Registry

<!-- registry-stats:registry:begin -->
Framework mappings are defined in `controls/registry.json`, which contains **350 control entries** — the M365-scoped subset of the upstream CheckID registry plus **38 local extension checks**.
<!-- registry-stats:registry:end -->

CheckID upstream also carries Windows-endpoint `WIN-*` and Azure-subscription `AZ-*` checks; the sync workflow filters those out via `controls/sync-scope.json` because no collector in this module can emit them. Each entry specifies the check ID, description, and mappings to all applicable frameworks.

To view or edit mappings:

```powershell
# View a specific control
Get-Content .\controls\registry.json | ConvertFrom-Json | Where-Object { $_.checkId -eq 'ENTRA-ADMIN-001' }
```

Framework mappings are stored in two locations:

```
controls/
  registry.json              # Master registry -- contains all framework mappings inline
  sync-scope.json            # M365 collector allowlist applied by the CheckID sync
  frameworks/                # One definition per framework (21 files, auto-discovered)
    cis-m365-v7.json         # Label, control count, scoring method, profiles / levels
    nist-800-53-r5.json
    ...
```

The master `registry.json` contains all framework mappings embedded in each control entry. Each file in `frameworks/` tells the report how to present one framework: its label, total control count, scoring method, and profiles or levels such as CIS E3-L1 or CMMC L2.

## XLSX Compliance Matrix

In addition to the HTML report, the assessment exports an Excel workbook (`_Compliance-Matrix_<Tenant>.xlsx`). The main sheets:

1. **Compliance Matrix** - One row per finding with all framework mappings, color-coded status cells
2. **Summary** - Pass/fail counts and pass rate per framework
3. **Grouped by Profile** - Findings grouped by framework profile or level
4. **Remediation Roadmap** - Actionable findings in Now / Next / Later order
5. **Evidence Details** - Source, method and limitations behind each result
6. **Collection Status** - Which collectors ran, with item counts and errors

Further sheets appear when they apply: **Verification**, **Value Opportunity** (with that section, one row per licensed feature), **Drift** (with a baseline comparison), **Assessor Decisions** (with `-AssessmentDecisionsPath`) and **Compromise Indicators** (with `-Section Compromise`).

The XLSX export requires the [ImportExcel](https://github.com/dfinke/ImportExcel) module:

```powershell
Install-Module ImportExcel -Scope CurrentUser
```

If ImportExcel is not installed, the assessment runs normally but skips the XLSX export with a warning.
