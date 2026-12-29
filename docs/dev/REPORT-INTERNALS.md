# Report internals

How the M365-Assess HTML report is built (frontend) and structured (data schema). This doc is for implementers — end users wanting to USE the report should read [`../user/REPORT-USER-GUIDE.md`](../user/REPORT-USER-GUIDE.md).

---

# Part 1 — Frontend build

How the M365-Assess HTML report's React app is sourced, built, and shipped.

---

## What ships in every report

The HTML report is **self-contained** — a single `.html` file that runs in any modern browser with no network dependencies. Every dependency is inlined at report-generation time.

| Asset | Source | License | Rendered at runtime? |
|---|---|---|---|
| React 18 (production build) | [react.production.min.js](https://unpkg.com/react@18.3.1/umd/react.production.min.js) | MIT | ✅ inlined |
| ReactDOM 18 (production build) | [react-dom.production.min.js](https://unpkg.com/react-dom@18.3.1/umd/react-dom.production.min.js) | MIT | ✅ inlined |
| `report-app.js` (compiled) | Babel-transpiled from `report-app.jsx` | MIT (own code) | ✅ inlined |
| `report-shell.css` + `report-themes.css` | Hand-authored | MIT (own code) | ✅ inlined |

Pinned versions live at `src/M365-Assess/assets/react.production.min.js` and `react-dom.production.min.js`. They're committed to the repo so the build is reproducible without npm at report-generation time.

---

## Build pipeline

```
report-app.jsx  ── babel ──>  report-app.js  ── inlined ──>  _Assessment-Report_<tenant>.html
                  (transpile)                 (Get-ReportTemplate.ps1)
```

Babel runs only at developer time:

```powershell
npm install        # installs @babel/cli + @babel/core + @babel/preset-react
npm run build      # transpiles JSX -> ES5-compatible JS
```

`report-app.js` is **committed** to the repo. CI's quality-gates job runs `npm run build` and `git diff` to verify the committed `.js` matches a fresh transpile of the `.jsx`. Any drift fails the PR with an explicit error pointing at the regen command.

### Why React via plain `<script>` and not bundled

`report-app.js` is concatenated into the HTML inside a plain `<script>` tag — no Webpack, no Rollup, no module bundler. Two reasons:

1. **No JSX at runtime.** Babel transpiles JSX → `React.createElement(...)` calls. The browser parser doesn't need a JSX runtime.
2. **Reproducible build minimum.** Adding a bundler would mean reproducible builds depend on bundler config, not just Babel + React versions. Keeping the runtime to "react production min + transpiled JSX" is the smallest defensible footprint.

The cost: every component must use `React.createElement` semantics. JSX edited into `report-app.jsx` survives Babel transpile; raw JSX accidentally pasted into `report-app.js` causes a SyntaxError that blanks the entire report. CI's `node --check` step catches this. See `.claude/rules/` for the project-internal contributor rule.

---

## Pinning + reproducibility

Production React/ReactDOM are committed at known SHA-pinned versions:

```bash
$ shasum -a 256 src/M365-Assess/assets/react.production.min.js
$ shasum -a 256 src/M365-Assess/assets/react-dom.production.min.js
```

Update procedure when bumping React:

1. Download the new pinned version from `unpkg.com/react@<version>/umd/react.production.min.js`
2. Verify the SHA against the [npm package's published shasum](https://www.npmjs.com/package/react)
3. Replace the file in `src/M365-Assess/assets/`
4. Update this doc's table with the new version
5. Test the report renders against `docs/sample-report/` per `.claude/rules/`'s "live test before merging" rule
6. Update `THIRD-PARTY-LICENSES.md`'s React entry if anything material changed

Babel deps (`devDependencies` in `package.json`) are pinned via `package-lock.json`. Update via `npm install <package>@<version> --save-dev` and commit the lock file change.

---

## Supply chain monitoring

CI runs `npm audit --audit-level=high` as an **advisory** step (non-blocking) on every PR that modifies `package.json` or `package-lock.json`. Findings surface in the workflow log; a HIGH-or-above advisory is a signal to investigate but does not auto-fail the build.

Why advisory rather than blocking: Babel devDependencies don't ship to end users. A vulnerability in `@babel/cli` is a developer-machine concern, not a runtime concern for the assessment report. Blocking PRs on advisories that don't affect runtime safety adds friction without commensurate security value.

For genuine runtime concerns (e.g., a CVE in React itself), the bump procedure above applies and the PR description should call out the security driver in CHANGELOG.

### Quarterly cadence

Per the lockfile-hygiene rule (folded in from #678):

- Quarterly: `npm install && npm audit`; review findings; commit any lockfile drift
- Annually: revisit whether Dependabot + manual audit suffices, or whether a dedicated `npm-audit` workflow that opens issues on advisories would add value

---

## License attribution

[`THIRD-PARTY-LICENSES.md`](../THIRD-PARTY-LICENSES.md) at the repo root lists every third-party license shipping in the HTML report or developer build chain. Maintained by hand today (the dep list is small); regenerate from `node_modules/` via `license-checker` if/when the surface grows:

```powershell
npm install -g license-checker
license-checker --production --json | ConvertFrom-Json | Format-Table
```

The licenses doc updates in lockstep with the React/ReactDOM/Babel pinning above. Per `RELEASE-PROCESS.md`, regenerate on every minor or major version bump that changes the dep tree.

---

## Files

| Path | Purpose |
|---|---|
| `src/M365-Assess/assets/react.production.min.js` | Pinned React 18 production build (committed) |
| `src/M365-Assess/assets/react-dom.production.min.js` | Pinned ReactDOM 18 production build (committed) |
| `src/M365-Assess/assets/report-app.jsx` | **Editable source** for the report's React app |
| `src/M365-Assess/assets/report-app.js` | Babel-transpiled output of `.jsx`; committed; CI verifies sync |
| `src/M365-Assess/assets/report-shell.css` | Base CSS (chip styles, layout, status badges) |
| `src/M365-Assess/assets/report-themes.css` | Theme overrides (Neon, Vibe, Console, HighContrast) |
| `src/M365-Assess/Common/Get-ReportTemplate.ps1` | PowerShell function that inlines all assets into the final HTML |
| `package.json` | Babel devDependencies + `npm run build` script |
| `package-lock.json` | Dependency lockfile; committed for reproducible builds |
| `THIRD-PARTY-LICENSES.md` | License attribution (MIT for React/ReactDOM/Babel) |

---

## Related

- See **Part 2 — Data schema** below in this document for the data shape the React app consumes
- [`TESTING.md`](TESTING.md) — local report swap-in test pattern
- [`RELEASE-PROCESS.md`](RELEASE-PROCESS.md) — when to regenerate THIRD-PARTY-LICENSES.md
- `.claude/rules/` (internal) — JSX→JS sync rule, live-test-before-merge rule

---

# Part 2 — Data schema

> **Schema version:** `window.REPORT_DATA.schemaVersion` is `1.4`, validated against `src/M365-Assess/schemas/report-data.schema.json`. See [Versioning](#versioning) for the change policy.

The HTML report is driven by a single inlined JavaScript blob: `window.REPORT_DATA = {...};`. It's produced by `Common/Build-ReportData.ps1` (function `Build-ReportDataJson`) and consumed by `assets/report-app.jsx`. This document is the contract between them and any downstream tooling that wants to ingest the report data — for example, the M365-Remediate import path, custom dashboards, or external compliance tooling.

The schema is **best-effort stable**. Additive changes (new keys, new finding fields) are non-breaking; removals or type changes require a major-version bump in `M365-Assess.psd1`'s `ModuleVersion`.

---

## Optional candidate metadata and selectors

Both renderers receive REPORT_DATA 1.4. Existing 1.0 to 1.3 reports remain readable. Version 1.2 adds `valueOpportunity`, which is absent when the Value Opportunity section did not run. Version 1.3 adds `secureScoreItems`, Microsoft's Secure Score items for on-premises Active Directory and devices, which is absent when there are none. Version 1.4 adds two optional fields to a finding: `setupStep`, the setup step that an unread check waits on (described in `reportExtras.setupSteps`), and `microsoft`, what Secure Score says about the same setting. It also adds `seats`, `subscriptions` and `usage` to `valueOpportunity`, and `trial` to a feature that only a trial supplies. For candidate generation, pass `-IncludeReportExtras` to both `Build-SectionHtml.ps1` and `Build-ReportDataJson`. For tests, `Build-SectionHtml.ps1 -SkipWorkbook` runs the same data assembly without rebuilding the workbook. The bridge and decision documents keep their existing schemas.

Validate `reportExtras` independently with the self-contained `properties.reportExtras` member of [report-data.schema.json](../../src/M365-Assess/schemas/report-data.schema.json). Its version is independent of the report and module versions. Unknown versions still leave the original report readable.

| Key in reportExtras 1.0 | Meaning and defaults |
|---|---|
| `run` | `compact` and `quickScan` contain the explicit switch values, including false. Absent flags are unspecified. Optional `collectedAtUtc` records when the original collection summary was written. SharePoint checks evidence against this UTC cutoff and falls back to `assessedAt` when it is unavailable. |
| `sources[]` | One entry per collector summary row. `sourceId` is local to this run. Includes leaf filename, collector, section, status, headers, row count, SHA-256 when available and availability (Available, Empty, Missing, Excluded, Blocked or Unreadable). Unknown counts are null. Zero-item summaries exclude adjacent files that may be stale. No CSV rows or absolute paths are embedded here. |
| `references[]` | `kind` selects findings or indicators. `index` is zero-based within that array. `sourceId` and one-based `ordinal` identify the original parsed CSV record, including any non-check records before it. Validate against the original `checkId` and exact `setting`. |

[ReportModel.create(data, options)](../../src/M365-Assess/assets/report/candidate/Model.jsx) returns an immutable snapshot in `data`, distinct `findings` and `indicators`, effective `open` work, `totals`, `collection`, `decisions`, `sources` and `warnings`. Use the same snapshot as input on edits. Pass `overrides` with hiddenFindings and roadmapOverrides keyed by instance ID or legacy check ID. Pass `decisions` as a sidecar document to replace the embedded document or null to clear it. `asOf` defaults to the current time. Recreate on expiry to recompute open work.

Each row retains its original fields in `raw`. The effective fields include `actionable`, `decision`, `effectiveLane` (now, soon or later), `hidden`, `instanceId` and `sourceRef`. Missing, stale or ambiguous links produce a null reference and deterministic fallback ID based on the original array occurrence. Use `get(instanceId)` or `byRecord(sourceId, ordinal)` within one run. Cross-run comparison requires the production comparator.

`byCheck` returns every matching instance including indicators. `byStatus`, `byDomain`, `byFramework` and `ReportModel.summarize(rows)` cover configuration observations only. Observed and readiness results expose numerator, denominator and rounded percent, with null percent when the denominator is zero. Hidden rows and decisions never alter scores. The model includes NotApplicable in unassessed and excludes it from unavailable.

## Top-level shape

```jsonc
{
  // Tenant identity (#733: DefaultDomain is authoritative for trend matching)
  "tenant": [
    {
      "OrgDisplayName":  "Contoso Ltd",
      "TenantId":        "11111111-2222-3333-4444-555555555555",
      "DefaultDomain":   "contoso.com",
      "CreatedDateTime": "2018-03-15",            // ISO yyyy-MM-dd; #692 normalises locale strings
      "tenantAgeYears":  6.5
    }
  ],

  // User counts (one row)
  "users": [
    {
      "TotalUsers":       2400,
      "Licensed":         2350,
      "GuestUsers":       12,
      "SyncedFromOnPrem": 2380,
      "DisabledUsers":    18,
      "NeverSignedIn":    34,
      "StaleMember":      9
    }
  ],

  // Microsoft Secure Score snapshot (zero rows if SecurityEvents.Read.All unavailable)
  "score": [
    {
      "Percentage":              68,
      "AverageComparativeScore": 52,
      "CurrentScore":            340,
      "MaxScore":                500,
      "CreatedDateTime":         "2026-04-25T00:00:00Z",
      "MicrosoftScore":          0,
      "CustomerScore":           340
    }
  ],

  // Per-MFA-strength counts (drives the MFA distribution KPI)
  "mfaStats": {
    "phishResistant": 0,
    "standard":       1820,
    "weak":           80,
    "none":           450,
    "total":          2350
  },

  "findings":      [ /* see below */ ],
  "domainStats":   { /* see below */ },
  "frameworks":    [ /* see below */ ],

  "licenses": [ { "License": "Microsoft 365 E5", "Assigned": 2350, "Total": 2400 } ],

  "dns": [
    {
      "Domain":      "contoso.com",
      "SPF":         "v=spf1 include:spf.protection.outlook.com -all",
      "DMARC":       "v=DMARC1; p=reject; ...",
      "DMARCPolicy": "reject",
      "DKIM":        "Configured",
      "DKIMStatus":  "OK"
    }
  ],

  "ca": [ { "DisplayName": "Block legacy auth", "State": "enabled" } ],

  "admin-roles": [ { "RoleName": "Global Administrator", "MemberDisplayName": "Alice Wong" } ],

  // Findings grouped by Section, with counts
  "summary": [ { "Section": "Identity", "Items": 64 } ],

  "whiteLabel":   false,                // -WhiteLabel switch on Invoke
  "tenantLogo":   "data:image/png;base64,...", // White label only, when _Tenant-Logo.png/.jpg exists
  "reportLogo":   "data:image/svg+xml;base64,...", // White label only, from -LogoPath; replaces name and tenantLogo
  "xlsxFileName": "_Compliance-Matrix_contoso.xlsx",

  // Optional sections (null when not collected or not in scope)
  "mailboxSummary":   { /* hashtable; null if no mailbox data */ },
  "mailflowStats":    { /* hashtable; null if no mail flow */ },
  "sharepointConfig": { "SharingLevel": "ExternalUserSharingOnly", "OneDriveSharingLevel": "..." },
  "adHybrid":         { /* AD/Hybrid panel data; null if section not run */ },
  "deviceStats":      { /* Intune device summary */ },

  // Trend chart (#642): list of saved baselines, ordered chronologically
  "trendData": [
    { "Label": "auto-...", "SavedAt": "2026-04-23T...", "Version": "2.6.0",
      "Pass": 90, "Warn": 41, "Fail": 64, "Review": 42, "Info": 9, "Skipped": 0, "Total": 246 }
  ],
  "trendOptIn": false,                  // gate: -IncludeTrend on Invoke

  // CMMC handoff posture (#594): EZ-CMMC out-of-scope / partial / coverable / inherent
  "cmmcHandoff":  { /* see Get-CmmcHandoff helper */ },
  "cmmcCoverage": { /* per-level coverage metrics */ },

  // Executive Briefing (#963): headline framework id(s) from -HeadlineFramework.
  // Empty array when the parameter was not supplied; the React app then
  // defaults to cis-m365-v6 (HEADLINE_FWS constant in report-app.jsx).
  "headlineFrameworks": ["cis-m365-v6"],
  // Framework choice (#1468): ids from -ApplicableFramework. Absent without a choice.
  // A finding that maps only to other frameworks then has "otherFrameworksOnly": true
  // (Common/Resolve-FrameworkScope.ps1). ReportModel puts it in model.elsewhere, not model.open.
  "applicableFrameworks": ["cis-m365-v7"],
  // Assessment run timestamp from the log's "Started:" line; shown on the
  // Briefing header. Empty string for data files generated by older versions.
  "assessedAt": "2026-06-12T14:02:11Z"
}
```

## Finding object

Every entry in `findings[]` follows this shape:

```jsonc
{
  "checkId":         "ENTRA-MFA-001.1",       // sub-numbered; base via .replace(/\.\d+$/, '')
  "status":          "Pass",                  // see CHECK-STATUS-MODEL.md for the 9 valid values
  "severity":        "high",                  // critical | high | medium | low | none | info
  "domain":          "Entra ID",              // human-readable; from Get-CheckDomain
  "section":         "Identity",              // matches AssessmentMaps.SectionScopeMap key
  "category":        "MFA",
  "setting":         "MFA required for all users",
  "current":         "Disabled",
  "recommended":     "Enabled via CA policy",
  "remediation":     "Configure CA policy ...",
  "effort":          "small",                 // small | medium | large
  "lane":            "now",                   // now | soon | later (drives Roadmap)
  "frameworks":      ["cis-controls-v8", "cmmc", "nist-800-53-r5"],
  "fwMeta": {
    "cmmc":   { "controlId": "IA.L2-3.5.3", "profiles": ["L2"] },
    "nist-800-53-r5": { "controlId": "IA-2", "profiles": [] }
  },
  "references":      [ /* learn-more links from registry */ ],
  "evidence":        { /* optional; D1 #785 -- see Evidence object below */ }
}
```

**Sub-numbering**: a single registry CheckId (`ENTRA-MFA-001`) emits multiple finding rows when the collector inspects the same control in multiple ways. The React app strips trailing `.\d+` to find registry metadata: `baseCheckId = checkId.replace(/\.\d+$/, '')`.

## Evidence object (optional, D1 #785)

When a collector populates any of the structured evidence fields on `Add-SecuritySetting`, `findings[].evidence` is a structured object. When no evidence field is populated, it is `null` (or omitted entirely from the JSON). Consumers should branch on the property's truthiness, not its type.

```jsonc
{
  "observedValue":      "false",                                    // machine-readable
  "expectedValue":      "true",
  "evidenceSource":     "Get-OrganizationConfig",                   // API/cmdlet/endpoint
  "evidenceTimestamp":  "2026-04-26T10:00:00Z",                     // UTC ISO-8601 (optional)
  "collectionMethod":   "Direct",                                   // Direct | Derived | Inferred
  "permissionRequired": "Exchange Online: View-Only Configuration", // scope or RBAC role
  "confidence":         1.0,                                        // 0.0-1.0
  "limitations":        "Org-level audit ≠ active UAL flow",        // free-text caveat
  "raw":                "{...}"                                     // legacy free-form blob (JSON string)
}
```

Empty fields are omitted (so a finding that only sets `EvidenceSource` and `PermissionRequired` produces an object with just those two keys). The `raw` subfield carries the legacy `Add-SecuritySetting -Evidence` blob from collectors that haven't migrated to the structured schema; new collectors should prefer the typed fields. See [`EVIDENCE-MODEL.md`](EVIDENCE-MODEL.md) for the field reference and migration cookbook.

## Status semantics

The `status` field is the canonical taxonomy; see [`CHECK-STATUS-MODEL.md`](../reference/CHECK-STATUS-MODEL.md) for the full decision tree and denominator rules. Valid values:

| Status | Counts toward Pass% denominator? |
|---|---|
| `Pass`, `Fail`, `Warning` | ✅ Yes |
| `Review`, `Info`, `Skipped`, `Unknown`, `NotApplicable`, `NotLicensed` | ❌ No |

Per #802, `Pass% = Pass / (Pass + Fail + Warning)` everywhere — KPI tiles, section bucket scores, framework totals, XLSX `Pass Rate %`. Any consumer of this data should follow the same rule.

## Domain stats

`domainStats` is a hashtable keyed by domain name, with one count for each of the
nine statuses plus a `total`. Used by the Domain Posture rollup. Example:

```jsonc
{
  "Entra ID": {
    "pass": 24, "warn": 3, "fail": 7, "review": 11, "info": 2,
    "skipped": 1, "unknown": 2, "notApplicable": 0, "notLicensed": 4,
    "total": 54
  }
}
```

The four unassessed counters are additive, optional fields in the 1.0 JSON schema.
The domain card groups them as **Not assessed** and shows their individual counts
in its tooltip. They never enter the score denominator. When older data lacks the
counters, the report derives the bucket from `total` minus the other five counts
and retains the generic explanation.

## Frameworks list

`frameworks` is an array of framework definitions used by the Framework Quilt component. Each entry:

```jsonc
{
  "id":   "cmmc",
  "full": "CMMC v2.0",
  "desc": "DoD supply chain cybersecurity standard...",
  "url":  "https://dodcio.defense.gov/CMMC/"
}
```

Falls back to a hardcoded list inside `report-app.jsx` when this array is empty.

## Versioning

Every machine-readable output carries a `schemaVersion` and has a published JSON
Schema in `src/M365-Assess/schemas/`:

| Output | Schema | Version |
|---|---|---|
| `window.REPORT_DATA` | `report-data.schema.json` | 1.2 |
| Bridge JSON `_Assessment_<tenant>.json` | `assessment-bridge.schema.json` | 1.1 |
| Assessor decisions sidecar | `assessment-decisions.schema.json` | 1.0 |

Policy (#960):
- **Any change to a schema file needs a `schemaVersion` bump.** `schemas/schema-versions.json`
  records a content hash per schema per version, and
  `tests/Consistency/Schema-Versioning.Tests.ps1` fails when a schema changes but its
  `schemaVersion` const does not. Bump the const and the producer, then add the new
  version's hash (printed by the failing test). Never edit a shipped version's hash.
- **Additive changes** (new optional keys) bump the minor part (`1.1` to `1.2`); older
  consumers ignore the new keys.
- **Breaking changes** (removed or renamed keys, type or meaning changes, new required
  keys) bump the major part (`1.x` to `2.0`), need a CHANGELOG entry, and ship in a
  major module release.
- The same test checks that each producer writes the version its schema declares.
- `schemaVersion` is independent of the module version.

## Embedding rules

The data is embedded as `<script>window.REPORT_DATA = {...};</script>` inline in the HTML. To prevent HTML injection from string values:

- All occurrences of `</script>` in JSON string values are replaced with `<\/script>`.
- The data is JSON-encoded with depth ≥ 5 (some nested hashtables go that deep).
- The blob ends with a trailing `;` for JS parser tolerance.

A consumer reading the HTML can extract the data with:

```javascript
const m = html.match(/window\.REPORT_DATA = (\{[\s\S]*?\n\});\s*\n<\/script>/);
const data = JSON.parse(m[1].replace(/<\\\/script>/g, '</script>'));
```

(The replace is the inverse of the escape Build-ReportData applies.)

## Related

- [`CHECK-STATUS-MODEL.md`](../reference/CHECK-STATUS-MODEL.md) — status taxonomy + denominator rules
- [`PERMISSIONS.md`](../reference/PERMISSIONS.md) — per-section permissions referenced by `findings[].section`
- `src/M365-Assess/Common/Build-ReportData.ps1` — the producer (function `Build-ReportDataJson`)
- `src/M365-Assess/assets/report-app.jsx` — the consumer (`const D = window.REPORT_DATA`)
- `tests/Common/Build-ReportData.Tests.ps1` — current contract tests


## Versioned report contracts and source units

`assets/report-sources.json` lists ordered JSX source units. Each component stays
intact and each unit is limited to 700 lines. `npm run build` concatenates these
units in the existing shared lexical scope and compiles one offline report-app.js.
There is no runtime module loader or network dependency. `npm test` mounts the
actual React bundle, tests scores and decisions, and validates a PowerShell fixture.

Runtime schemas live in `src/M365-Assess/schemas`: REPORT_DATA 1.1, bridge JSON 1.1
(additive evidence, decisions, actionable and collection fields), decisions 1.0.
Changes to required fields, types or meanings need an explicit schemaVersion
change and fixture updates. This is independent of the module release version.
Pester tests check zero/one/multiple arrays and generated HTML/XLSX/JSON. The
fixture HTML budget warns at 2.5 MB and fails at 3 MB. `npm run test:size` checks it
in CI on the generated file, together with a large synthetic tenant that warns at
7 MB and fails at 8 MB. That limit is higher because every check brings about 4 KB of
framework mappings and guidance: a Lightweight report of every check is already 3.5 MB.
