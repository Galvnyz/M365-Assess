<div align="center">

<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/brand/banner-dark.png">
    <img src="docs/brand/banner-light.png" width="100%" alt="M365 Assess — Read-only security checks for Microsoft 365">
  </picture>
</h1>

[![CI](https://github.com/Galvnyz/M365-Assess/actions/workflows/ci.yml/badge.svg)](https://github.com/Galvnyz/M365-Assess/actions/workflows/ci.yml)
[![PowerShell Gallery](https://img.shields.io/badge/version-3.1.0-blue?labelColor=16243a&color=2864ff)](https://www.powershellgallery.com/packages/M365-Assess)
[![PowerShell 7.6+](https://img.shields.io/badge/PowerShell-7.6%2B-2864ff?labelColor=16243a)](https://learn.microsoft.com/en-us/powershell/scripting/install/installing-powershell-on-windows)
[![MIT license](https://img.shields.io/badge/license-MIT-00796e?labelColor=16243a)](LICENSE)

**[Get started](#get-started)** &nbsp; · &nbsp; **[Interactive sample report](https://galvnyz.com/tools/m365-assess/sample)** &nbsp; · &nbsp; **[Documentation](https://github.com/Galvnyz/M365-Assess/wiki)** &nbsp; · &nbsp; **[Changelog](CHANGELOG.md)**

</div>

**M365 Assess** checks your Microsoft 365 tenant from PowerShell without changing its settings. Open the offline report to see what needs attention first, inspect the evidence behind a finding, and decide which fixes to tackle next.

<!-- registry-stats:summary:begin -->
**320 security checks** · **20 compliance frameworks** · [Explore coverage](https://github.com/Galvnyz/M365-Assess/wiki/Coverage)
<!-- registry-stats:summary:end -->

## Get started

Run these commands in **PowerShell 7.6 or later**. The wizard lets you choose a tenant, sections, sign-in method and output folder.

```powershell
Install-Module M365-Assess -Scope CurrentUser
Invoke-M365Assessment
```

<details>
<summary>Preview the PowerShell wizard</summary>

<img src="docs/images/console-progress.png" width="620" alt="PowerShell wizard showing the default sections and optional checks">

</details>

The Gallery install includes the required Microsoft Graph modules. Some sections need additional modules, including `ExchangeOnlineManagement` for email checks. Install `ImportExcel` for the Excel compliance matrix. See the [setup guide](https://github.com/Galvnyz/M365-Assess/wiki/Quickstart) for prerequisites and installation from source.

The default run covers the tenant, Entra ID, licensing, Exchange Online, Intune, security, collaboration, Power BI, Power Platform and hybrid identity. To focus on identity and email, replace the example tenant with your own.

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -Section Identity,Email
```

Use `-DryRun` to preview the selected collectors and permissions without connecting. Use `-PreflightOnly` with the same credentials and sections as your planned run to check access before collecting data. See [available sections](https://github.com/Galvnyz/M365-Assess/wiki/Running-an-Assessment#available-sections), [authentication options](https://github.com/Galvnyz/M365-Assess/wiki/Authentication) and [required permissions](https://github.com/Galvnyz/M365-Assess/wiki/Permissions).

## Explore the report

Open **[SharePoint](docs/user/SHAREPOINT-REVIEW.md)** to investigate broad permissions, review sharing controls and prepare site owner tasks. Add `-SharePointReview` to a Collaboration assessment for inventory only. Use `-SharePointInspectAll` to inspect all eligible discovered sites in batches, starting with sites that show signs of broad sharing. Use `-SharePointInspectSites 50` to limit the scan, `-SharePointSelectSites` to pick sites, or `-SharePointSiteUrl 'https://contoso.sharepoint.com/sites/Finance'` for a known site. Add `-SharePointResolveAccess` to check owners and nested groups or `-SharePointReportPath` for authorized exports.

The [interactive report](docs/user/REPORT-MIGRATION.md) defaults to **Full**. It embeds approved source records and available Excel and JSON exports. Choose `-ReportMode Lightweight` to keep these files separate. Both reports contain sensitive findings. Use `-ReportMode Legacy` for the previous interface.

<a href="https://galvnyz.com/tools/m365-assess/sample">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/report-briefing-dark.png">
    <img src="docs/images/report-briefing-light.png" width="100%" alt="Contoso Briefing showing pass rates, collected sections, the top priority and a ranked list of where to start">
  </picture>
</a>

Explore the [interactive sample report](https://galvnyz.com/tools/m365-assess/sample) in your browser. The screenshots and sample use fictional Contoso data.

| When you want to… | Start here |
| --- | --- |
| Check whether collection finished | Check **What was collected** on the **Briefing**, then open **Details** for skipped or failed collectors. |
| Decide what to fix first | Start with **Where to start** on the **Briefing**, then open **Actions** for the order and estimated effort. |
| Verify a recommendation | Search **Findings** by name or check ID and open a finding to compare current and recommended settings. |
| Prepare for an audit | Open **Compliance** to review gaps against CIS, NIST, SOC 2 and other standards. The [compliance guide](https://github.com/Galvnyz/M365-Assess/wiki/Compliance-Frameworks) explains coverage and the Excel matrix. |

<details>
<summary>Preview the action plan</summary>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/report-actions-dark.png">
  <img src="docs/images/report-actions-light.png" width="100%" alt="Remediation plan with open checks grouped into Now, Next and Later">
</picture>

</details>

<details>
<summary>Preview a finding</summary>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/report-finding-dark.png">
  <img src="docs/images/report-finding-light.png" width="100%" alt="Legacy authentication finding showing current and recommended settings, why it matters and recommended steps">
</picture>

</details>

<details>
<summary>Preview framework coverage</summary>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/report-compliance-dark.png">
  <img src="docs/images/report-compliance-light.png" width="100%" alt="CIS Microsoft 365 Foundations Benchmark coverage with the pass rate for each family">
</picture>

</details>

Each run saves the HTML report, CSV evidence and logs in a timestamped folder. The report includes the assessment data, so you can read it without a server or a connection to the tenant.

> [!IMPORTANT]
> Treat your assessment files as confidential. Reports and exports can include user identifiers, mailbox details, role assignments and policy settings. Review [data handling](https://github.com/Galvnyz/M365-Assess/wiki/Data-Handling) before sharing.

## Documentation

| Task | Guides |
| --- | --- |
| Plan a run | [Scope](https://github.com/Galvnyz/M365-Assess/wiki/Scope) · [Quickstart](https://github.com/Galvnyz/M365-Assess/wiki/Quickstart) · [GCC High](https://github.com/Galvnyz/M365-Assess/wiki/GCC-High-Setup) |
| Run or automate an assessment | [Execution guide](https://github.com/Galvnyz/M365-Assess/wiki/Running-an-Assessment) · [Authentication](https://github.com/Galvnyz/M365-Assess/wiki/Authentication) · [Permissions](https://github.com/Galvnyz/M365-Assess/wiki/Permissions) |
| Review results | [Legacy walkthrough](https://github.com/Galvnyz/M365-Assess/wiki/Report-Guide) · [Full and Lightweight reports](https://github.com/Galvnyz/M365-Assess/wiki/Report-Preview) · [Finding statuses](https://github.com/Galvnyz/M365-Assess/wiki/Understanding-Results) · [Scoring](https://github.com/Galvnyz/M365-Assess/wiki/Scoring) |
| Follow up | [First remediation](https://github.com/Galvnyz/M365-Assess/wiki/First-Remediation) · [Assessor decisions](https://github.com/Galvnyz/M365-Assess/wiki/Assessor-Decisions) · [Evidence packages](https://github.com/Galvnyz/M365-Assess/wiki/Evidence-Package) |
| Get help | [Compatibility](https://github.com/Galvnyz/M365-Assess/wiki/Module-Compatibility) · [Troubleshooting](https://github.com/Galvnyz/M365-Assess/wiki/Troubleshooting) · [Full documentation](https://github.com/Galvnyz/M365-Assess/wiki) |

For command help, run `Get-Help Invoke-M365Assessment -Full` after installation.

## Contribute

[Report an issue](https://github.com/Galvnyz/M365-Assess/issues) or read the [contribution guide](CONTRIBUTING.md) to add a check, improve the report or update the docs. Please use the [security policy](SECURITY.md) to report vulnerabilities privately.

Released under the [MIT License](LICENSE).

---

<div align="center">
<sub>Built by <a href="https://github.com/Daren9m">Daren9m</a> and contributors &nbsp;·&nbsp; Developed with <a href="https://claude.ai/code">Claude Code</a> (Anthropic)</sub>
</div>
