# Module Compatibility Matrix

## Supported PowerShell Version

| Requirement | Version |
|-------------|---------|
| Minimum     | 7.6     |
| Recommended | 7.6+    |

## Required Modules

### Microsoft Graph SDK

| Module | Minimum | Tested | Notes |
|--------|---------|--------|-------|
| Microsoft.Graph.Authentication | 2.25.0 | 2.40.0 | Core auth module |
| Microsoft.Graph.Applications | 2.25.0 | | |
| Microsoft.Graph.DeviceManagement | 2.25.0 | | |
| Microsoft.Graph.Identity.DirectoryManagement | 2.25.0 | | Entra ID roles, policies |
| Microsoft.Graph.Identity.SignIns | 2.25.0 | | Auth methods, CA policies |
| Microsoft.Graph.Reports | 2.25.0 | | |
| Microsoft.Graph.Security | 2.25.0 | | |
| Microsoft.Graph.Users | 2.25.0 | | |

The module manifest requires these eight sub-modules, so `Install-Module M365-Assess` installs them. From source, install them yourself (see [Quickstart](../user/QUICKSTART.md)). The full `Microsoft.Graph` meta-module is not needed.

### Exchange Online Management

| Module | Minimum / tested baseline | Selection | Runtime |
|--------|---------------------------|-----------|---------|
| ExchangeOnlineManagement | 3.10.1 | Newest installed stable release >= 3.10.1 | PowerShell 7.6+ |

EXO 3.10.1 is the primary supported version. The old 3.7.x ceiling and downgrade
repair are removed. Newer stable releases are eligible, but are not automatically
claimed as tested. Microsoft specifies PowerShell 7.6+ for EXO 3.10.x in its
[release notes](https://www.powershellgallery.com/packages/ExchangeOnlineManagement/3.10.1).
PowerShell 7.6+ is the project-wide minimum, including Graph-only assessments.

The orchestrator authenticates Graph before importing EXO, including Exchange-only
and Purview-only selections. If Graph fails, dependent connections are skipped
with explicit errors. Start a fresh PowerShell session if an older EXO version
is loaded or EXO was loaded before Graph authentication. Other installed EXO
versions are preserved. `-SkipConnection` leaves connection setup to the caller,
who must establish the same supported order and versions.

Certificate authentication uses the tenant's initial onmicrosoft domain as
`Organization`, resolved through Graph if necessary. Interactive authentication
uses `UserPrincipalName` (or the connected Graph account), without `Organization`.
`Invoke-M365Assessment` always passes `-DisableWAM` to interactive EXO/Purview sign-in,
because Graph's broker runtime, loaded first, breaks EXO's in the same process
([MSAL.NET #6228](https://github.com/AzureAD/microsoft-authentication-library-for-dotnet/issues/6228)).
This explicit [Microsoft workaround](https://learn.microsoft.com/en-us/troubleshoot/exchange/administration/wam-integration-issues)
is not enabled by default and does not change Graph authentication.

### Live compatibility validation (2026-09-28)

Windows build 26200, PowerShell 7.6.6, Graph Authentication 2.40.0, one commercial
test tenant; each test starts in a fresh process.

| EXO 3.10.1 path | Result |
|----------------|--------|
| Graph-first certificate | Passed Graph, Exchange audit, Purview DLP reads and Exchange/Graph reconnects |
| Graph-first interactive, explicit DisableWAM | Passed the same reads and reconnects |
| Graph-first interactive, default WAM | RuntimeBroker failure on the tested host |
| EXO-first certificate | Missing MSAL WithLogging method with Graph Authentication 2.37.0 and 2.40.0 |

Import-only success is insufficient. These are representative connection and
collection probes, not every collector or platform. Linux, macOS, sovereign
clouds and managed identity are not live-validated by this matrix.

Reproduce with exact versions saved side-by-side into `./Modules`:

```powershell
pwsh -NoProfile -File ./scripts/Test-ExoGraphCompatibility.ps1 -ExoVersion 3.10.1 -GraphVersion 2.40.0 -Order GraphFirst -ModulePath ./Modules -Live -TenantId <initial-domain> -DisableWAM
```

For certificate authentication omit `-DisableWAM` and add `-ClientId` and
`-CertificateThumbprint`. `-DirectSdk` separates upstream SDK behavior from the
production connector and permits diagnostic EXO-first tests. `-OutputPath` saves
sanitized JSON; SDK console output can contain account information. Run interactive
tests in a terminal supporting authentication windows.

### Optional Modules

| Module | Required For | Notes |
|--------|-------------|-------|
| ActiveDirectory | AD section | Windows RSAT feature -- unavailable on non-domain machines |
| MicrosoftPowerBIMgmt | Power BI section | Required for CIS 9.x checks. `Install-Module MicrosoftPowerBIMgmt -Scope CurrentUser` |
| MicrosoftTeams | Collaboration section (Teams admin settings) | Reads external access, meeting, client and messaging policies. `Install-Module MicrosoftTeams -Scope CurrentUser`. Interactive sign-in on macOS and Linux uses device code |
| ImportExcel | XLSX compliance matrix | Without it the run skips the XLSX with a warning |
| Microsoft.PowerApps.Administration.PowerShell | `Grant-M365AssessPowerPlatformAccess` only | One-time Power Platform setup; `-InstallModule` installs it |
| PSScriptAnalyzer | Development/CI only | Not needed at runtime |
| Pester | Testing only | v5.0+ required |

When a run offers to install a missing module, it installs ExchangeOnlineManagement 3.10.1 and ImportExcel 7.8.10, which the tests use. For the others it takes the newest release with the same major version as the tested one: Microsoft Graph 2, MicrosoftPowerBIMgmt 1 and MicrosoftTeams 7. An unattended run never installs modules.

## Installation

```powershell
# M365-Assess, which installs the eight Graph sub-modules it needs
Install-Module M365-Assess -Scope CurrentUser

# Exchange Online (primary tested baseline)
Install-Module ExchangeOnlineManagement -RequiredVersion 3.10.1 -Scope CurrentUser

# Verify installation
Get-Module -ListAvailable Microsoft.Graph.Authentication, ExchangeOnlineManagement |
    Select-Object Name, Version
```

## Automatic Module Repair

The orchestrator's built-in module helper detects missing or incompatible modules at startup and offers to fix them interactively. In headless environments, use `-NonInteractive` to log issues with fix commands and exit cleanly instead of prompting. See [non-interactive runs](../user/RUN.md#non-interactive--noninteractive) for details.

## Known Incompatibilities

| Combination | Symptom | Fix |
|-------------|---------|-----|
| EXO 3.10.1 first + Graph Authentication 2.37.0 / 2.40.0 (certificate) | Missing MSAL `WithLogging` method | Graph-first passes; orchestrator enforces Graph-first |
| EXO 3.10.1 interactive WAM on tested Windows host | RuntimeBroker null reference | Use explicit `-DisableWAM`; see limitations above |
| PowerShell 5.1 | Module load failures | Use PowerShell 7.6+ |
| Graph SDK 1.x | Cmdlet name changes | Upgrade to Graph SDK 2.x |
