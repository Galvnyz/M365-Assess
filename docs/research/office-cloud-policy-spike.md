# Can Office Cloud Policy settings be read programmatically?

Decision note for spike #1157 (Coverage Completion milestone). Researched 2026-12-16
against Microsoft Learn. Context: CIS Microsoft Office Enterprise v2.0.0 settings can be
deployed through Intune or through the Cloud Policy service (config.office.com). #1156
reads Intune; this note answers whether Cloud Policy can be read too.

## Answer

**No, not for Office security settings.** There is no documented Graph or PowerShell
API that lists Cloud Policy configurations or their settings.

| Route | What it reads | Auth | Usable for CIS Office checks |
|---|---|---|---|
| Microsoft 365 Apps admin center | Policy configurations, scope, priority | Interactive portal | Manual only. **Export** on a configuration downloads a CSV |
| `GET /beta/copilot/admin/policySettings/{id}` | Five Copilot setting IDs at tenant level (`copilotchatpinning`, `blockaccesstoopenfiles`, `imagegeneration`, `allowwebsearch`, `allowinadmincenters`); any other ID returns 404 | `CopilotPolicySettings.Read`, delegated only | No. No macro, VBA, Trust Center or Protected View settings |
| Tenant Configuration Management (beta) | Copilot and agent resources only | Snapshot job (creates an object in the tenant) | No, and it conflicts with the read-only collector contract |
| Intune `deviceManagement/configurationPolicies` | Office settings deployed through the Settings Catalog | `DeviceManagementConfiguration.Read.All` (held) | Yes, covered by #1156 |
| Unified audit log | Changes to Cloud Policy configurations | Audit log read | Shows that a policy changed, not its current values |

Other facts that shape the design:

- Cloud Policy applies to **user objects** through Entra groups (nested up to three
  levels), with a priority order when groups conflict. A per-tenant answer would need
  group membership as well as the settings.
- Cloud Policy **takes precedence over Group Policy** on Windows. A setting that Intune
  configures can still be overridden by Cloud Policy for a user, so an Intune Pass is
  only a Pass for devices whose users have no conflicting Cloud Policy.
- Sovereign clouds have their own admin centers (GCC High `config.office365.us`, DoD
  `config.apps.mil`). 21Vianet is not supported.

## Recommendation

**Review with explanation.** In #1156, an Office recommendation that no assigned Intune
policy configures reports **Review**, with this reason: "Not configured in Intune. If
Office is managed through Cloud Policy (config.office.com), Microsoft provides no API to
read it. Confirm the setting in the Microsoft 365 Apps admin center." The report's
Office sub-section states the same limitation once at the top.

Two later options, not in scope now:

1. **Import the portal CSV export** as evidence (an optional parameter pointing at the
   exported files), mapped by policy name to CIS recommendations. Accurate, but manual
   and the CSV format is undocumented.
2. **Revisit each quarter** for a Cloud Policy read API. Microsoft's moves for Copilot
   (the `policySettings` beta) suggest one may come, starting with Copilot settings.

Related finding for #1141: `microsoft.copilot.harmfulcontentprotections`, listed in the
Copilot spike, is not in the supported ID list, so that read currently returns 404.

## Sources

- [Overview of Cloud Policy service for Microsoft 365](https://learn.microsoft.com/deployoffice/admincenter/overview-cloud-policy)
- [copilotPolicySetting resource type (beta)](https://learn.microsoft.com/microsoft-365/copilot/extensibility/api/admin-settings/resources/copilotpolicysetting)
- [Unified tenant configuration management API overview](https://learn.microsoft.com/graph/api/resources/unified-tenant-configuration-management-api-overview)
