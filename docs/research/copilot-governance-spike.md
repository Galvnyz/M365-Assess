# Microsoft 365 Copilot and agent governance: what can be read today

Decision note for spike #1099 (Coverage Completion milestone). Researched 2026-12-16
against Microsoft Learn and current community write-ups. No CheckID or framework
entry covers Copilot yet: CheckID 3.5.0 has no `COPILOT-*` or agent checks, and none
of the 19 framework files mention Copilot. CIS M365 v7 (#1096) may add some; revisit
when that mapping is done.

## Summary

Copilot governance is mostly **not** readable through stable, app-only APIs yet. Four
surfaces are worth building now, two need a design call, and the SharePoint
oversharing controls stay out of reach until the collector can use SharePoint Online
PowerShell (deferred in #255).

| Rank | Check | Source | Permission | Licence gate | Verdict |
|---|---|---|---|---|---|
| 1 | Copilot licensed (inventory and gate) | `GET /v1.0/subscribedSkus` | `Organization.Read.All` (already held) | none | Build |
| 2 | DLP policy covers the Microsoft 365 Copilot location, enforced | `Get-DlpCompliancePolicy` / `Get-DlpComplianceRule` (Purview session already used by SOC2 and Compliance collectors) | Purview roles already required | Copilot; E5 for label/SIT conditions | Build, confirm location property on a live tenant |
| 3 | Copilot tenant policy settings: web search, open-file access, harmful content protections | `GET /beta/copilot/admin/policySettings/{id}` | `CopilotPolicySettings.Read`, **delegated only** (app-only returns 403) | Copilot | Build, evidence gap on app-only runs |
| 4 | Agent inventory: third-party and custom agents published | `GET /v1.0/copilot/admin/catalog/packages` | `CopilotPackages.Read.All` (app-only works) | Agent 365 after GA | Build as Review |
| 5 | Allowed agent types and org-wide agent sharing | Tenant Configuration Management (TCM) snapshot of `microsoft.agent.allowedagenttypes` and `microsoft.agent.sharing` | `CopilotPolicySettings.Read` granted to the TCM service principal | Copilot | Design call: needs a snapshot job (POST) |
| 6 | Teams meeting Copilot requires a transcript | `GET /beta/teamwork/teamsMeetingPolicy` (already read) | none new | Copilot | Build if the property is present; confirm live |
| - | Restricted Content Discovery, Restricted SharePoint Search, Restricted Access Control | `Get-SPOSite`/`Get-SPOTenant` and the RCD report cmdlets only | SharePoint admin | Copilot plus SharePoint Advanced Management | Not buildable on Graph; revisit with #255 |
| - | Audit of Copilot interactions | Unified audit log (`CopilotInteraction` records are on by default) | none | none | Already covered by the audit-log checks |

## Findings by surface

### Licensing

`subscribedSkus` lists Copilot seats (`Microsoft_365_Copilot` and the Copilot Chat
add-ons). This is cheap and gives every other Copilot check its `NotLicensed` path,
the same way Entra ID P2 gates the PIM checks. Add the service plans to
`licensing-overlay.json`.

### Purview DLP for Copilot

The "Microsoft Copilot, Copilot Chat, and Copilot Cowork" DLP location is live in the
portal, and Microsoft now ships a default policy ("Default DLP policy - Protect
sensitive M365 Copilot interactions") that starts in **simulation mode** and only
alerts. A tenant that has only the default policy is not protected, so the useful
check is "at least one DLP policy on the Copilot location in enforce mode with a
block action". Microsoft Learn documents only the portal flow, not how the location
appears on `Get-DlpCompliancePolicy`, so the property has to be confirmed against a
live tenant before coding (likely an `Applications`-workload location entry).

### Copilot tenant policy settings

`/beta/copilot/admin/policySettings/{id}` exposes Office Cloud Policy Service
settings by known ID (no list method). Useful IDs: `microsoft.copilot.allowwebsearch`
(web grounding), `microsoft.copilot.blockaccesstoopenfiles`,
`microsoft.copilot.harmfulcontentprotections`, `microsoft.copilot.allowfileupload`.
Two limits shape the design:

- Application permission is rejected with 403, so certificate (app-only) runs must
  register an evidence gap, never Pass.
- A setting configured in a group-scoped policy returns 422; treat that as Review
  ("scoped per group, check the Microsoft 365 Apps admin center"), not as unset.
- `null` value means not configured, which is the default (web search on).

### Agents

The v1.0 catalog (`/copilot/admin/catalog/packages`) lists every agent in the tenant
and works app-only, but has no `$select` and needs an Agent 365 licence after GA.
It answers "how many third-party and custom agents are available", which is a
Review-style inventory, not a pass/fail control.

The pass/fail controls (which publisher types are allowed, who can share agents with
the whole organisation, who can use agents) are only exposed as TCM resources. Reading
them means creating a TCM snapshot job, which is a POST that creates an object in the
tenant, and consenting the TCM service principal. That conflicts with the collector
read-only contract, so it needs a decision before any build.

### SharePoint oversharing controls

Restricted Content Discovery is a per-site property (`RestrictContentOrgWideSearch`)
read through `Get-SPOSite` or the RCD report cmdlets, and Restricted SharePoint Search
is SharePoint Online PowerShell only. None of it is in Graph. The SharePoint collector
is Graph-only by decision (#255), so these stay out of scope. The existing sharing
checks (Anyone links, default link type, guest expiry) already cover the oversharing
controls Copilot grounding depends on, and the report narrative can say so.

## Follow-up issues

Filed in the Coverage Completion milestone:

- #1139 Copilot licence inventory and licence gate (rank 1, build first)
- #1140 DLP policy enforced on the Copilot location (rank 2)
- #1141 Copilot tenant policy settings (rank 3)
- #1142 Copilot agent inventory review (rank 4)
- #1143 Agent governance controls only readable through TCM (rank 5, design call)
- #1144 Teams meeting Copilot requires a transcript (rank 6)

## Sources

- [copilotPolicySetting get (beta)](https://learn.microsoft.com/microsoft-365/copilot/extensibility/api/admin-settings/copilotpolicysetting-get)
- [TCM Copilot resources](https://learn.microsoft.com/graph/utcm-copilot-resources)
- [TCM agent resources](https://learn.microsoft.com/graph/utcm-agent-resources)
- [The sad state of governance APIs for Copilot and Agent 365 (Vasil Michev, July 2026)](https://michev.info/blog/post/8089/the-sad-state-of-governance-apis-for-copilot-and-agent-365)
- [DLP Microsoft 365 Copilot location](https://learn.microsoft.com/purview/dlp-microsoft365-copilot-location-learn-about)
- [Default DLP policy for the Copilot location](https://learn.microsoft.com/purview/dlp-microsoft365-copilot-location-default-policy)
- [Restricted Content Discovery](https://learn.microsoft.com/sharepoint/restricted-content-discovery)
