# Audit: Review / Unknown / Skipped status emissions

Surfaced by issue #884. After PR #885 (#883 SPO-AUTH-001) discovered a check that ALWAYS returned `Review` due to a single-character property-name typo, the question became: **how many other checks return `Review` / `Unknown` / `Skipped` for reasons that look like "we couldn't measure" but are actually "the collector has a bug"?**

## Empirical scan

Snapshot taken 2026-04-30 from `src/M365-Assess/**/*.ps1`:

```powershell
Get-ChildItem -Path 'src/M365-Assess' -Recurse -Filter '*.ps1' |
    Select-String -Pattern "Status\s*=\s*'(Review|Unknown|Skipped)'"
```

| Status | Emissions | What it should mean |
|---|---|---|
| `Review` | 70 | Data was collected but a human needs to interpret the result. |
| `Skipped` | 31 | The check did not run (license-gated, permission-gated, or env-not-applicable). |
| `Unknown` | 1 | Data could not be collected; this is different from "Skipped". |
| **Total** | **98** | |

Per-collector breakdown:

| Collector | Review | Skipped | Unknown |
|---|---|---|---|
| `Entra/EntraUserGroupChecks.ps1` | 0 | 22 | 0 |
| `Entra/EntraPasswordAuthChecks.ps1` | 8 | 0 | 0 |
| `Entra/EntraAdminRoleChecks.ps1` | 5 | 0 | 1 |
| `Collaboration/Get-SharePointSecurityConfig.ps1` | 4 | 0 | 0 |
| `Exchange-Online/Get-DnsSecurityConfig.ps1` | 4 | 0 | 0 |
| `Exchange-Online/Get-ExoSecurityConfig.ps1` | 5 | 0 | 0 |
| `Collaboration/Get-TeamsSecurityConfig.ps1` | 2 | 0 | 0 |
| `Entra/Get-CASecurityConfig.ps1` | 3 | 0 | 0 |
| various Intune, Compliance, Defender collectors | ~30 | ~6 | 0 |

(Full per-site table available via `Get-ChildItem -Path 'src/M365-Assess' -Recurse -Filter '*.ps1' | Select-String -Pattern "Status\s*=\s*'(Review|Unknown|Skipped)'"`. Snapshot is intentionally not committed — it would rot quickly.)

## Triage classification

For each emission site, the question is one of three things:

| Class | Meaning | Action |
|---|---|---|
| **Genuine limitation** | The data truly isn't measurable via API (paper-trail process, manual attestation, license-gated and we correctly detected the gap). | Leave as-is. Surface clearly to user via CurrentValue. May feed into the attestation flow (#875). |
| **Collector bug** | API exposes the data but the collector queries the wrong field, the wrong endpoint, or doesn't handle the response correctly. | File as bug, fix in collector. |
| **Triage pending** | Need to investigate the specific check before classifying. | Schedule into ongoing v2.11.0 work. |

## Known examples

### Confirmed bugs (since fixed)

- **SPO-AUTH-001** (#883) — collector queried `legacyAuthProtocolsEnabled` when the v1.0 Graph property is `isLegacyAuthProtocolsEnabled`. Always returned Review with "Not available via API". Fixed in v2.10.1.
- **ENTRA-PIM-001** (#886) — collector queried only PIM-managed schedule instances, blind to direct GA assignments. Tenants without PIM onboarded passed incorrectly. Fixed via PR #890.

### Confirmed genuine limitations

- **`EntraUserGroupChecks.ps1` Skipped emissions (22 sites)** — most are conditional on Graph permissions or specific service-plan licensing. Skipped is the correct status for those scenarios.
- **EXO checks that depend on Connect-ExchangeOnline** — when EXO module isn't connected, checks Skip. Correct.
- **ENTRA-SSPR-001** (#878, fixed this PR) — the legacy "Self service password reset enabled" toggle (None / Selected / All) lives in the Entra admin center under Password reset > Properties and is **not exposed by Microsoft Graph** as of the 2026-04 audit. The previous collector read `authenticationMethodsRegistrationCampaign` (the MFA Registration Campaign — a different control) and labeled it as SSPR. Now correctly emits Review with a manual-verify instruction.
- **FORMS-CONFIG-001 Skipped emission** (#941, ceiling 28 -> 29) — the `/beta/admin/forms/settings` Graph endpoint that the Forms collector reads is beta-only (no v1.0 endpoint exists) and is not served in GCC High / sovereign clouds, where it returns BadRequest. The collector now emits Skipped naming the cloud, surfaced in the report's not-assessed group. Genuine limitation: there is no correct call to substitute on these tenants.
- **Teams client-config + meeting-policy Skipped emissions** (#940, ceiling 29 -> 31) — `/beta/teamwork/teamsClientConfiguration` (6 checks: TEAMS-EXTACCESS-001/002/003/004, TEAMS-CLIENT-001/002) and `/beta/teamwork/teamsMeetingPolicy` (9 checks: TEAMS-MEETING-001..009) are beta-only with no v1.0 equivalent (confirmed against Microsoft's Graph v1.0 Teams API reference) and 400 in sovereign clouds. The collector now emits Skipped for the 15 dependent checks via two data-driven loops (so +2 static emissions, not +15) instead of WARN-and-omit. Genuine limitation; the underlying data is only reachable via the MicrosoftTeams PS module (Get-CsTeamsClientConfiguration / Get-CsTeamsMeetingPolicy), a separate dependency out of scope here.
- **Teams app-only Skipped emission** (#1049, fits the existing ceiling of 31): under app-only (certificate) auth the Teams Graph APIs reject the token, and the collector used to return nothing, which the run recorded as "Complete, 0 items" so all 19 Teams checks vanished. It now emits every check in its catalogue as Skipped via one data-driven loop (+1 static emission) and warns with the `GraphCollectionIncomplete:` marker, so the collector is recorded as Partial. The no-Teams-licence exit emits the same catalogue as `NotLicensed` (not counted here) and leaves the collector Complete, since licensing was determined.
- **CA-MFA-ADMIN-001 All-Users-with-exclusions Review emission** (#1000, ceiling 69 -> 70) — the "MFA Required for Admin Roles" check now accepts an All-Users MFA policy as admin coverage (community request #1000). When such a policy carries `excludeUsers` / `excludeGroups`, group/user membership is not resolved here (that would need a per-group directory lookup), so the collector cannot prove the administrators are not carved out. Rather than guess Pass (a false negative if admins are excluded) or Fail (a false positive for a benign break-glass exclusion), it emits Review naming the policy and asking the operator to verify. Genuine limitation: confirming exclusion membership is out of scope for this collector; explicit admin-role-targeted coverage and clean All-Users coverage still resolve to Pass.

- **Conditional Access scope Review emissions** (#1424, ceiling 40 -> 41): `CA-SIGNIN-FREQ-001`, `CA-PHISHRES-001`, `CA-DEVICE-001` and `CA-DEVICE-002` used to Pass as soon as one policy had the right control, whatever it excluded. A policy that has the right control for the right audience, but excludes accounts or covers only some apps, now gives Review and names the exclusions, as `CA-MFA-ADMIN-001` does. Two shared helpers emit it: `Get-CaAdminRoleResult` replaces the site from #1000, and `Get-CaManagedDeviceResult` is the new one. Genuine limitation: only a person can tell a break-glass exclusion from a gap.

- **Sign-in frequency Review emission** (#1425, ceiling 41 -> 42): `CA-INTUNE-001` and `CA-SIGNIN-FREQ-002` used to Pass on any policy with a sign-in frequency, also one that acts only on risky sign-ins. Such a policy no longer counts. A policy that excludes accounts or covers only some users, apps or platforms gives Review, through the new helper `Get-CaFrequencyResult`. Genuine limitation: only a person can tell a break-glass exclusion from a gap.

- **SPO-ACCESS-001 Review emission** (#1450, fits the existing ceiling of 41): a Conditional Access policy that limits unmanaged devices, but only for some users or platforms, needs a person to say whether the rest is covered. The check used to Pass on any policy that included SharePoint. The MFA registration campaign result in `EntraPasswordAuthChecks.ps1` no longer emits Review, so the count stays the same.

- **ENTRA-ADMIN-004 incomplete-coverage Review emission** (#1073, fits the existing ceiling of 70): the check used to Pass ("All 0 admin(s) ...") when Global Administrators were missing from the MFA registration report, for example when the role is held through a role-assignable group. Group members are now expanded and each admin is looked up; when an admin has no registration record and no verified Fail or Warning applies, the check emits Review naming the admins that could not be evaluated. Genuine limitation: the registration report has no entry for some accounts, so their MFA state cannot be read from Graph.

- **ENTRA-BREAKGLASS-002 Review emission** (#1123, ceiling 90 -> 91): "Ensure emergency access account activity is monitored" is met by a Microsoft Sentinel or Azure Monitor alert rule on the sign-in logs, or a Defender XDR custom detection. None of these is readable through Microsoft Graph with the collector's scopes, so the check always emits Review, naming the emergency access accounts and their last sign-in so the reviewer knows which alert to look for. Genuine limitation. The other #1120-#1123 checks report a failed read through `Register-EvidenceGap` (Unknown, not counted here) and a missing Entra ID P2 licence as `NotLicensed`.

- **ENTRA-GROUP-007 and ENTRA-GROUP-008 Review emission** (#1150, ceiling 93 -> 94): CIS v7 5.1.3.2 and 5.1.3.3 (My Groups access and owner membership requests) have no Microsoft Graph read API. One loop emits both as Review with the portal path. Genuine limitation.
- **ENTRA-SSPR-004 to ENTRA-SSPR-007 Review emission** (#1151, ceiling 92 -> 93): CIS v7 5.2.4.2-5.2.4.5 (two reset methods, registration and re-confirmation, user and admin reset notifications) live in SSPR properties that have no Microsoft Graph read API, like 5.2.4.1. One loop emits all four as Review with the portal path. Genuine limitation.
- **SPO-SWAY-001 Review emission** (#1124, ceiling 91 -> 92): the Sway "share outside your organization" switch lives in the Microsoft 365 admin center org settings and has no Graph, SharePoint or Exchange API, so the check always emits Review with the admin-center path. Genuine limitation. The other #1124 checks compute their status (TEAMS-GUEST-001 and DEFENDER-CLOUDAPPS-001 emit Review only when the setting is on or licensed and needs a human look; DEFENDER-CLOUDAPPS-001 reports `NotLicensed` without the Cloud Apps plan and an evidence gap when licences can't be read).

### Converted from Review (December 2026)

- **ENTRA-DEVICE-006, ENTRA-ORGSETTING-003, ENTRA-ORGSETTING-004, TEAMS-APPS-002**: these used to always emit Review, but each had a read path. `ENTRA-DEVICE-006` reads `authorizationPolicy.defaultUserRolePermissions.allowedToReadBitlockerKeysForOwnedDevice`. `ENTRA-ORGSETTING-003` reads the `accountEnabled` value of service principal `c1f33bc0-bdb4-4248-ba9b-096807ddb43e`. `ENTRA-ORGSETTING-004` reads Exchange `BookingsEnabled` and `BookingsMailboxCreationEnabled`. `TEAMS-APPS-002` reads `Get-M365UnifiedTenantSettings` GlobalApp/PrivateApp, or the Global app permission policy on older modules. A failed read registers an evidence gap (Unknown). `ENTRA-ORGSETTING-002` duplicated `FORMS-CONFIG-004` and is excluded at sync. Review ceiling lowered from 97 to 92.

- **Review used as a "could not read" fallback (55 sites)**: Review should mean a human must judge collected data, but these sites emitted it when a permission, licence, cmdlet or property was missing. They now report the gap instead. Collectors on the shared `Add-Setting` call `Register-EvidenceGap` (Unknown with the source, reason and permission under Limitations): the 403 branches of the standalone Intune, Defender (SecureMon, Scan, VulnScan, CfgDetect) and Entra (TOU, SoD, PrivRemote, CA remote device) collectors; Forms on 403 (all six checks); SPO-AUTH-001 and SPO-OD-001 when the property is missing; ENTRA-ADMIN-002, ENTRA-AUTHMETHOD-003, ENTRA-PASSWORD-005, ENTRA-HYBRID-001, INTUNE-COMPLIANCE-001 when their source returns nothing; the PIM approval read; DNS when no accepted domains reached the collector and when `Get-DkimSigningConfig` is missing; EXO-EXTTAG-001 on a transient error; EXO-DIRECTSEND-001 and PURVIEW-RETENTION-001 when the cmdlet is missing. ENTRA-PIM-002/003 and the PIM approval checks report `NotLicensed` when the licence read shows no Entra ID P2, and an evidence gap when the read failed. DEFENDER-PRIORITY-001/002 now Fail when `Get-EOPProtectionPolicyRule` answered with no preset rules (no preset policy is on), and register a gap only when the cmdlet was unavailable. `Get-StrykerIncidentReadiness.ps1` has its own `Add-Setting`, so its 13 error branches emit a literal `Unknown` and the Multi-Admin Approval 404 emits `NotLicensed`. Review ceiling lowered from 92 to 37; Unknown ceiling raised from 26 to 39 for the Stryker sites. The SOC2 collectors use their own result format and are unchanged.

- **EXO-ADDINS-001, EXO-SHARING-001, ENTRA-GUEST-002, SPO-LOOP-002** (#1451): Exchange, Entra ID and SharePoint return a plain value for each, so nobody had to judge anything. `EXO-ADDINS-001` now fails when users can install add-ins. `EXO-SHARING-001` warns when everyone outside can see free and busy times and fails when they can see more. `ENTRA-GUEST-002` warns when all members can invite guests and fails when guests can too. `SPO-LOOP-002` is Not applicable while Loop is off. These sites choose the status in a `switch`, which the count below does not see.

### Triage pending (representative — not exhaustive)

- `EntraPasswordAuthChecks.ps1` — 9 Review emissions (was 8; ENTRA-PASSWORD-001 now emits Review instead of Fail when Graph returns no `passwordValidityPeriodInDays` for a verified domain, typically a federated one whose identity provider owns password policy, #1076. Fits the existing ceiling of 70).
- `Exchange-Online/Get-DnsSecurityConfig.ps1` — 4 Review emissions; verify whether they're genuinely manual-validation or if a Graph endpoint would resolve them.
- `Get-CASecurityConfig.ps1` — 3 Review emissions; 1 is by-design (CA-MFA-ADMIN-001 All-Users-exclusion, classified under genuine limitations above), 2 are triage-pending; given the CA admin-center reorg + #879 path rot, worth confirming the collector's data path.

## Lock-down regression

`tests/Behavior/Status-Emission-Audit.Tests.ps1` asserts the count of Review / Unknown / Skipped emissions stays at or below the current ceiling (42 / 43 / 34 as of 2026-12-28, including #1298, #1308, #1155, #1424 and #1450). The scan matches both `Status = 'X'` and the `-Status 'X'` parameter form, and leaves out the shared helpers that choose Unknown centrally from structured input (`Common/SecurityConfigHelper.ps1`, `Common/Get-CollectionCoverage.ps1`, `Orchestrator/Get-NotEvaluatedResult.ps1`). When a new per-site emission is added the test fails, forcing the contributor to:

1. Justify the new emission (genuine limitation? collector bug?)
2. Update this doc to add the new site to the audit catalogue
3. Bump the ceiling in the test

Without this guardrail, "I couldn't measure it, returning Review" silently accumulates in the codebase. The lock-down doesn't fix existing emissions — those are the ongoing audit work. It prevents the surface from growing unaudited.

## Workflow for individual audits

When a contributor (or a reader of customer reports) flags a specific Review/Unknown/Skipped emission:

1. **Reproduce**: identify the CheckId, the collector file/line, and the Graph endpoint being queried.
2. **Investigate**: does Graph (v1.0 or beta) expose the data? Run the query manually against a test tenant.
3. **Classify**:
   - If the property exists and the collector queries it incorrectly → **Collector bug**, file as bug issue, fix.
   - If the property exists but only with a different scope/license that we don't currently require → consider whether to add the scope/license guard, treat as Skipped.
   - If no Graph endpoint exists → **Genuine limitation**, document clearly.
4. **Update this doc**: add the audited check to the "Confirmed bugs" or "Confirmed genuine limitations" section.
5. **If the emission count drops** (a Review converted to Pass/Fail): update the lock-down ceiling in the regression test.

## Out of scope

Per-check exhaustive triage of all 97 emissions is multi-day content work. This PR delivers:
- The audit catalogue + classification framework (this doc)
- The lock-down Pester regression
- A handful of representative known-bug + known-limitation examples

Per-check triage of the remaining ~85 emissions is ongoing v2.11.0 (or follow-up milestone) work, filed as bug issues as they're triaged.

## Sources

- `src/M365-Assess/**/*.ps1` — empirical scan
- `docs/CHECK-STATUS-MODEL.md` — canonical status-value semantics (defines what each status MEANS)
- Issue #884 (this audit) + #875 (interactive attestation, downstream consumer of the "genuine limitation" subset)

### Assessment trust corrections (September 2026)

Security Defaults query failure and CA gap-query failure now emit Unknown instead
of Review (two additional literal Unknown sites). Presence of CA policies cannot
prove Security Defaults equivalence, so apparent full or absent coverage requires
Review. A complete empty policy list is distinct from an unavailable query.
UAL requires an identifiable Exchange connection and Boolean evidence; unavailable
UAL and failed Purview queries now retain Unknown findings rather than disappearing.
These are evidence limitations, not configuration passes. The existing static
emission counter only counts literal property assignments, not -Status arguments.

Five optional Purview command absence sites also change Review to Unknown: DLP,
labels, alert policies, auto-labeling, and communication compliance. Missing
commands are collection limitations, not manual compliance judgments.

### Compromise indicators coverage guard (November 2026)

One new literal Unknown site, in `Common/Get-CollectionCoverage.ps1`
(`Add-IndicatorSetting`). Unknown ceiling raised 8 to 9.

Classification: genuine limitation, by design. The six `IOC-*` checks ask "is
there anything bad in this set?", so a clean answer is only meaningful when the
whole set was read. `Add-IndicatorSetting` is the single place the status of an
indicator check is chosen: indicators found gives Fail or Warning, no indicators
with complete coverage gives Pass, and no indicators with incomplete coverage
(failed listing, refused audit query, mailboxes that could not be read) gives
Unknown with the reason in `Limitations`. Collectors never pick the status
themselves, so all six checks share this one emission site and a Pass cannot be
produced from partial data.

### Evidence-gap guard for failed fetches (December 2026, #1048)

No new literal Unknown site and no ceiling change. `Register-EvidenceGap` in
`Common/SecurityConfigHelper.ps1` lets a collector record, in the catch block of
a fetch, which CheckIds depend on the data that could not be read. The shared
`Add-Setting` then rewrites Pass, Fail, Warning and Review results for those
checks to Unknown, with the source and reason in `Limitations`, and
`Export-SecurityConfigReport` adds an Unknown row for any of them that emitted
nothing. A per-item lookup failure registers the gap for Pass only, so a
violation that was found stays a Fail.

Classification: genuine limitation, by design. The status is chosen in one
shared place from structured input, the same idea as `Add-IndicatorSetting`
above, so the ceiling keeps its purpose (stopping ad hoc "could not measure"
literals in collectors) without discouraging accurate Unknown results.

Adopted so far by `Entra/Get-CASecurityConfig.ps1` and
`Entra/Get-EntAppSecurityConfig.ps1`. `tests/Behavior/Denied-Access-Contract.Tests.ps1`
runs both with access denied and requires zero conclusive results, with positive
and independence controls so answering Unknown to everything also fails.

### Remaining failed-fetch false passes (December 2026, #1048)

Three more places reported Pass on data that was not read:

- `Exchange-Online/Get-ExoSecurityConfig.ps1`, EXO-SHAREDMBX-001: each shared
  mailbox's account was looked up with `-ErrorAction SilentlyContinue`, so a
  failed or empty lookup counted as disabled. Unread accounts now register an
  evidence gap for Pass (a found enabled account stays Fail), and every shared
  mailbox is read instead of the first 100.
- `Security/Get-StrykerIncidentReadiness.ps1`, ENTRA-STALEADMIN-001,
  ENTRA-SYNCADMIN-001, CA-EXCLUSION-001 and ENTRA-ROLEGROUP-001: role and member
  lookups swallowed errors, so the checks passed on whichever admins were
  readable. A failed sign-in lookup also listed those admins as "never signed
  in". This collector keeps its own `Add-Setting`, so it emits `-Status 'Unknown'`
  directly (six sites, written as `-Status`, which the ceiling regex does not
  match) when a lookup failed and nothing was found. Classification: genuine
  limitation.
- `Entra/EntraAdminRoleChecks.ps1`, ENTRA-ADMIN-004: an empty Global
  Administrator list or a failed registration lookup left no row. Both now
  register an evidence gap, so export adds an Unknown row.

### Not-evaluated backfill and ceiling rework (December 2026, #1049)

About 180 collector `catch` blocks log a warning and continue, so the check
that needed the failed call produced no row and vanished from the report and
every score. After each collector, the orchestrator now compares the registry
checks the collector can emit (read from its string literals by
`Get-CollectorCheckId`) with the rows it returned. If the collector wrote a
warning of its own (`Test-CollectorOwnWarning`, decided by the file that wrote
it, not its wording) or stopped with an error, or its service was not
connected, every missing check gets one Unknown row: "Not evaluated: collection
error", with the first problem in `Limitations`. A collector with Unknown rows
is Partial. Failed and Skipped collectors keep their status but their
not-evaluated rows reach the HTML, JSON and XLSX.

Classification: genuine limitation, chosen centrally. The ceiling test was
reworked in the same change: it had only matched `Status = 'X'`, so collectors
with their own `Add-Setting` (Critical Exposure, Compliance) were not counted at
all. The wider scan raised the measured counts to 87 / 36 / 26 without any new
per-site emission in this change; the central choosers are excluded so they
never count against the per-site ceilings.

`tests/Behavior/All-Collectors-Denied.Tests.ps1` runs every security-config
collector in `Orchestrator/AssessmentMaps.ps1` with all service calls denied and
requires no Pass and a row for every owned check after the backfill. At the time
of writing all 34 collectors meet it.

### Verdicts on weaker evidence than the check name implies (December 2026, #1050)

Three new per-site Review emissions (ceiling 87 → 90) and one Unknown (26 → 27):

- `Entra/Get-CASecurityConfig.ps1`, CA-MFA-ALL-001: an All-Users MFA policy
  that excludes users, groups, roles or guests, or targets selected apps, is
  Review with the gap named. Excluded users and groups cannot be resolved to
  membership, so "only emergency-access accounts" is not verified. Genuine
  limitation.
- `Entra/Get-CASecurityConfig.ps1`, CA-LEGACYAUTH-001: a legacy-auth block
  aimed at selected users, carrying exclusions, or missing one of the two
  legacy client types is Review. Same limitation.
- `Entra/EntraConditionalAccessChecks.ps1`, ENTRA-DEVICE-004: an unrecognised
  `registeringUsers` membership type is Review. Triage-pending until Graph adds
  a type.
- `Exchange-Online/Get-DnsSecurityConfig.ps1`, DNS-SPF/DKIM/DMARC/MX-001: when
  every accepted domain returned SERVFAIL, nothing was checked and the result
  used to be Pass "0/0". It is now Unknown, pointing at DNS-ZONE-001 (one
  emission in a shared helper). DKIM with only non-sending domains is
  NotApplicable. Genuine limitation.

Missing values are handled centrally: `Add-Setting -RequiredValue` turns a
verdict computed from a property the service did not return into Unknown, with
the property named in `Limitations`. It is not a per-site emission and does not
count against the ceiling.

### Copilot governance checks (December 2026, #1141, #1142, #1143)

Three new Review emissions (ceiling 94 → 97):

- `Entra/EntraCopilotChecks.ps1`, COPILOT-WEBSEARCH/OPENFILES/HARMFUL-001 (one
  shared default): a setting held in a group-scoped Copilot policy returns 422
  and cannot be read, and an unset open-files or harmful-content setting has no
  documented default. Both are Review. Genuine limitation of the beta API.
- `Entra/EntraCopilotChecks.ps1`, COPILOT-AGENTS-001: unblocked custom, shared
  or third-party agents are listed for review; ownership and approval are not
  visible to Graph. Review by design (an inventory, not a pass/fail control).
- `Entra/EntraCopilotChecks.ps1`, COPILOT-AGENTGOV-001: allowed agent types,
  org-wide sharing and agent access are only exposed through Tenant
  Configuration Management snapshots, which create an object in the tenant.
  Manual check (`hasAutomatedCheck: false`) until a direct read API exists.
### Power Platform collector (December 2026, #1095)

Two new per-site Review emissions (ceiling 97 → 99), both in
`PowerPlatform/Get-PowerPlatformSecurityConfig.ps1`:

- PP-CSP-001 (SCuBA MS.POWERPLATFORM.4.1): Content Security Policy is a
  per-environment Dataverse setting that the Power Platform admin API does not
  expose. Always Review with the admin center path. Genuine limitation;
  ScubaGear also leaves this policy manual.
- PP-ISOLATION-002 (SCuBA MS.POWERPLATFORM.3.2): the collector reads and lists
  the tenant isolation allowlist, but whether each allowed tenant is trusted is
  a judgement call. Review with the tenants and directions shown. Genuine
  limitation.

When app-only credentials are missing, or the app is not registered as a Power
Platform management app, the other checks are reported as Unknown through
`Register-EvidenceGap`, which does not count against the ceiling.

### Collection gaps from the v3.0.0 live runs (December 2026)

One new Review emission (ceiling 99 → 100) and one Unknown emission removed
(ceiling 27 → 26):

- `Entra/EntraUserGroupChecks.ps1`, ENTRA-LINKEDIN-001: Microsoft Graph has no
  read API for "LinkedIn account connections". The organization resource does
  not carry `linkedInConfiguration` and the Entra portal reads the toggle from
  an internal endpoint, so every live run reported Unknown ("not returned").
  The check is now Review with the portal path, and still reads the value if
  Graph ever returns it. Genuine limitation; CIS also audits it in the portal.
- `Security/Get-ComplianceSecurityConfig.ps1`, COMPLIANCE-COMMS-001: the
  collector looked for a `Get-CommunicationCompliancePolicy` cmdlet that does not
  exist, so the check was always Unknown ("Cmdlet not available"). It now reads
  `Get-SupervisoryReviewPolicyV2`; when Security & Compliance PowerShell does not
  expose that cmdlet (the account is not in a Communication Compliance role
  group), it registers an evidence gap naming the role group instead of the
  literal Unknown row. Collector bug, fixed.

### Teams settings read through Teams PowerShell (December 2026)

Review ceiling 100 → 99, Skipped ceiling 36 → 33.

- `Collaboration/Get-TeamsSecurityConfig.ps1`: 16 TEAMS-EXTACCESS, CLIENT, GUEST
  and MEETING checks called `/beta/teamwork/teamsClientConfiguration` and
  `/beta/teamwork/teamsMeetingPolicy`, which are not in the Graph API. Every
  tenant got a 400 and the checks were Skipped. They now read
  `Get-CsTenantFederationConfiguration`, `Get-CsTeamsClientConfiguration` and
  `Get-CsTeamsMeetingPolicy` from the MicrosoftTeams module, so the three Skipped
  fallbacks are gone. When the module or the connection is missing, each check
  registers an evidence gap naming the module instead.
- TEAMS-REPORTING-001 was a static Review. It now grades
  `AllowSecurityEndUserReporting` from `Get-CsTeamsMessagingPolicy`.

### SharePoint "Could not verify" rows (December 2026, #1245)

Review ceiling 37 → 38.

- `Collaboration/Get-SharePointSecurityConfig.ps1`: SPO-SESSION-001,
  SPO-SHARING-005, SPO-SHARING-006, SPO-B2B-001 and SPO-MALWARE-002 reported
  **Warning** with "Could not verify" when the setting wasn't returned or the
  call failed. A setting that wasn't read says nothing about the tenant, so each
  now registers an evidence gap (Unknown) first. No literal Unknown is added.
- SPO-SHARING-008 ("Allow only users in specific security groups to share
  externally") is not exposed by Microsoft Graph, so it can never be read here.
  It was a permanent Warning, which counted against the score on every tenant.
  It is now **Review** (a manual check), which is the one new literal Review.

### SharePoint targeting, expiry and site inventory (December 2026, milestone 65)

The audited ceilings increase from 38 to 39 for Review and from 39 to 41 for
Unknown. Skipped stays at 33.

- `Collaboration/Get-SharePointSecurityConfig.ps1` sets **Review** for
  SPO-ACCESS-001 when an enabled policy has an application filter or resource
  grouping whose SharePoint scope needs human confirmation. Missing policy
  data follows the evidence gap path separately.
- The same collector shares one **Unknown** assignment across SPO-SHARING-005
  and SPO-SHARING-006. A missing or invalid enable flag, or an enabled setting
  without a valid day count, leaves expiry unverified. The collector records
  the specific gap and points to `Get-SPOTenant` for verification.
- `Inventory/Get-SharePointInventory.ps1` initializes `OwnerStatus` to **Unknown**
  until usage data supplies a reported contact or indicates concealment. The
  scanner matches this inventory field by its suffix. It has no control score
  and provides no evidence that a site lacks an owner.

### Policy enforcement evidence (December 2026, #1298)

Two evidence limitations raise the audited Unknown ceiling from 41 to 43.
Review stays at 39 and Skipped at 33.

- `Security/Get-ComplianceSecurityConfig.ps1` reports **Unknown** for
  COPILOT-DLP-001 when a targeted policy's enforcement mode is unverified
  and no other enforcing policy proves blocking. A confirmed simulation
  still yields a warning. The enabled flag alone cannot establish enforcement.
- `Exchange-Online/Get-ExoSecurityConfig.ps1` reports **Unknown** for
  EXO-TRANSPORT-001 when a potential domain spam bypass has an unverified
  state or mode and no active bypass is confirmed. An enabled rule in
  Enforce mode fails the check. Disabled and audit-only rules are ignored.

### Comprehensive run (December 2026, #1308)

One new Skipped emission (ceiling 33 to 34): `Invoke-M365Assessment.ps1` records
the SharePoint review as Skipped in the collector summary when a
`-Comprehensive` run can't verify the connected tenant. Ordinary runs stop with
an error in that case.

Classification: genuine limitation. The row describes a collector that did not
run, not a check result, so no finding is scored from it. Review stays at 39 and
Unknown at 43.

### Device baselines (December 2026, #1155 and #1156)

One new Review emission (ceiling 39 to 40): `Common/IntuneBaseline.ps1` starts
each recommendation of a CIS device benchmark at **Review** and keeps it when no
assigned Intune policy sets the value, or when Intune cannot show it.

Classification: genuine limitation. The policies were read, but Group Policy, a
script or the Windows default can still set the value and Microsoft Graph shows
none of those. A policy that cannot be read is an evidence gap (Unknown), and
the whole benchmark then has no verdict.
