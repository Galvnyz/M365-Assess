<div align="center">

<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/brand/banner-dark.png">
    <img src="docs/brand/banner-light.png" width="100%" alt="M365 Assess — Read-only security checks for Microsoft 365">
  </picture>
</h1>

[![CI](https://github.com/Galvnyz/M365-Assess/actions/workflows/ci.yml/badge.svg)](https://github.com/Galvnyz/M365-Assess/actions/workflows/ci.yml)
[![PowerShell Gallery](https://img.shields.io/badge/version-2.15.0-blue?labelColor=16243a&color=2864ff)](https://www.powershellgallery.com/packages/M365-Assess)
[![PowerShell 7.6+](https://img.shields.io/badge/PowerShell-7.6%2B-2864ff?labelColor=16243a)](https://learn.microsoft.com/en-us/powershell/scripting/install/installing-powershell-on-windows)
[![MIT license](https://img.shields.io/badge/license-MIT-00796e?labelColor=16243a)](LICENSE)

**[Get started](#get-started)** &nbsp; · &nbsp; **[Sample report](docs/sample-report/_Example-Report.html)** &nbsp; · &nbsp; **[Documentation](docs/INDEX.md)** &nbsp; · &nbsp; **[Changelog](CHANGELOG.md)**

</div>

**M365 Assess** checks your Microsoft 365 tenant from PowerShell without changing its settings. Open the offline report to see what needs attention first, inspect the evidence behind a finding, and decide which fixes to tackle next.

<!-- registry-stats:summary:begin -->
**319 security checks** · **20 compliance frameworks** · [Explore coverage](docs/reference/COVERAGE.md)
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

The Gallery install includes the required Microsoft Graph modules. Some sections need additional modules, including `ExchangeOnlineManagement` for email checks. Install `ImportExcel` for the Excel compliance matrix. See the [setup guide](docs/user/QUICKSTART.md) for prerequisites and installation from source.

The default run covers the tenant, Entra ID, licensing, Exchange Online, Intune, security, collaboration, Power BI, Power Platform and hybrid identity. To focus on identity and email, replace the example tenant with your own.

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -Section Identity,Email
```

Use `-DryRun` to preview the selected collectors and permissions without connecting. See [available sections](docs/user/RUN.md#available-sections), [authentication options](docs/user/AUTHENTICATION.md) and [required permissions](docs/reference/PERMISSIONS.md).

## Explore the report

Download the [sample HTML report](docs/sample-report/_Example-Report.html) and open it locally in a browser. It uses example data and works offline.

<a href="docs/sample-report/_Example-Report.html">
  <img src="docs/images/cover-page.png" width="100%" alt="Contoso security posture report showing Microsoft Secure Score, critical findings and MFA coverage">
</a>

| When you want to… | Start here |
| --- | --- |
| Check whether collection finished | Review the collection status and run logs for skipped or failed collectors. |
| Decide what to fix first | Review **Executive briefing**, then open the **Remediation roadmap** for the order and estimated effort. |
| Verify a recommendation | Search **All findings** by name or check ID and expand a row to compare observed and recommended settings. |
| Prepare for an audit | Open **Frameworks** to review gaps against CIS, NIST, SOC 2 and other standards. The [compliance guide](docs/user/COMPLIANCE.md) explains coverage and the Excel matrix. |

<details>
<summary>Preview framework coverage and findings</summary>

![CIS Microsoft 365 coverage and the findings table with status, severity and domain filters](docs/images/compliance-overview.png)

</details>

Each run saves the HTML report, CSV evidence and logs in a timestamped folder. The report includes the assessment data, so you can read it without a server or a connection to the tenant.

> [!IMPORTANT]
> Treat your assessment files as confidential. Reports and exports can include user identifiers, mailbox details, role assignments and policy settings. Review [data handling](docs/reference/DATA-HANDLING.md) before sharing.

## Documentation

| Task | Guides |
| --- | --- |
| Plan a run | [Scope](docs/user/SCOPE.md) · [Quickstart](docs/user/QUICKSTART.md) · [GCC High](docs/user/GCC-HIGH-SETUP.md) |
| Run or automate an assessment | [Execution guide](docs/user/RUN.md) · [Authentication](docs/user/AUTHENTICATION.md) · [Permissions](docs/reference/PERMISSIONS.md) |
| Review results | [Report walkthrough](docs/user/REPORT-USER-GUIDE.md) · [Opt-in report preview](docs/user/REPORT-MIGRATION.md) · [Finding statuses](docs/user/UNDERSTANDING-RESULTS.md) · [Scoring](docs/user/SCORING.md) |
| Follow up | [First remediation](docs/user/FIRST-REMEDIATION.md) · [Assessor decisions](docs/user/ASSESSOR-DECISIONS.md) · [Evidence packages](docs/user/EVIDENCE-PACKAGE.md) |
| Get help | [Compatibility](docs/reference/COMPATIBILITY.md) · [Troubleshooting](docs/user/TROUBLESHOOTING.md) · [Full documentation](docs/INDEX.md) |

For command help, run `Get-Help Invoke-M365Assessment -Full` after installation.

## Contribute

[Report an issue](https://github.com/Galvnyz/M365-Assess/issues) or read the [contribution guide](CONTRIBUTING.md) to add a check, improve the report or update the docs. Please use the [security policy](SECURITY.md) to report vulnerabilities privately.

Released under the [MIT License](LICENSE).

---

<div align="center">
<sub>Built by <a href="https://github.com/Daren9m">Daren9m</a> and contributors &nbsp;·&nbsp; Developed with <a href="https://claude.ai/code">Claude Code</a> (Anthropic)</sub>
</div>
