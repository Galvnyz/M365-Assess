# Replace the M365-Assess HTML report

[Report redesign milestone](https://github.com/Galvnyz/M365-Assess/milestone/63) · **Plan of 16 December 2026** · Reviewed against `392f5b4` and the approved six-view offline prototype, including the revised Evidence tab.

[Reader experience](#what-a-reader-gets) · [Architecture](#architecture-and-compatibility) · [Delivery sequence](#delivery-sequence) · [Verification](#how-to-prove-the-replacement-is-ready) · [Rollback](#release-and-recovery) · [First pull request](#first-pull-request)

Keep the opening screen short enough to answer three questions. What deserves attention first? How much of the assessment can I rely on? Where can I verify it? A reader should be able to follow any number to its underlying observations, inspect the original records and return to the same place.

**Recommendation.** Keep the PowerShell producers, vendored React, Babel and single-file delivery. Replace the presentation in a candidate build, one workflow at a time. Generate the existing and candidate reports from the same inputs until the [parity checklist](report-redesign-parity.md) passes. Ship one default report. Keep the previous renderer available for a short rollback window.

**First deliverable.** A reproducible side-by-side comparison using a synthetic assessment, with a field inventory and behavioral tests. The first interaction to review is a priority → finding → readable evidence → exact source row → Back. It exercises the parts most likely to lose information before the rest of the screens depend on them.

| Review point | What must be true | Cumulative effort |
|---|---|---|
| First working flow, P0–P3 | A reader can trace a priority to the underlying evidence and return. The existing report still ships. | 14–21 days |
| All six views, P4–P8 | Every source field and existing workflow has a destination. An analyst can explain each number and identify missing evidence. | 35–52 days |
| Default switch, P9–P11 | All 61 acceptance cases have evidence, private exports stay private and rollback has been rehearsed. | 47–70 days |

## What a reader gets

| View | Primary job | Detail available on demand |
|---|---|---|
| Briefing | Understand the top issue, collection gaps, immediate work and scope in one screen | Priorities, scoring formulas, framework headline, critical exposure, compromise indicators, pass rates and Secure Score |
| Actions | Decide who should do what next | Work groups, list and roadmap, individual observations, timing, owner, ticket, rationale, verification, exceptions and exports |
| Explore | Find any result, including passing and unassessed checks | Security areas, domains, customizable findings table and four-tab drawer with Finding, Evidence, Mappings and History |
| Compliance | Trace a standard or control to evidence | Frameworks, profiles, families, control IDs, coverage comparison, CMMC handoff and workbook |
| Changes | Determine what changed and where assurance was lost | Named comparison, trends when enabled, changed values, source and registry differences, per-check history |
| Assessment | Verify the scope and provenance of the run | Collection, tenant overview, source tables, permissions, decisions, run details and file manifest |

Global search, previous/next, keyboard navigation, personalization, editing, print and exports remain available across views. No online service, account, server, tenant connection or installed Node runtime is needed to read the HTML.

### Product decisions to carry into development

- **Progressive disclosure.** Briefing shows up to three evidence-backed priorities. Each headline names its scope, count and destination. If nothing qualifies, lead with collection gaps or a measured result. Urgent indicators and incomplete collection stay visible even if there is no remediation queue.
- **One visual system.** Use the reviewed typography, spacing and restrained status colors. Use the [blue dark palette](../design/report-redesign/README.md) for Dark and System dark. Keep light, system, high contrast, compact and comfortable density, text scaling, print and white-label behavior. Retire decorative palettes after preview testing. Continue accepting all current theme arguments through a documented mapping.
- **Three kinds of state.** Collected facts are immutable. Assessor decisions are scoped, time-bound records. Display choices and local planning edits are overlays. Users must be able to tell which affects a total and which survives a new run.
- **Retain every existing way to get the data.** Preserve the HTML, original CSVs, workbook, bridge JSON, decisions, evidence ZIP, provenance and remediation exports. Give the full private report the prototype's portable downloads and table explorer. Keep the default HTML's current data boundary for existing automation.
- **Limit the first release to reporting.** Leave collector verdicts, permission requirements, registry mappings, scoring rules and remediation execution unchanged. Track any errors found in these areas separately with reproducible fixtures. No automatic fixes, ticket submission or cloud synchronization.

## What the code review changes

| Finding in the repository or prototype | Consequence for implementation |
|---|---|
| The current [report producer](../../src/M365-Assess/Common/Build-ReportData.ps1) emits 30 top-level properties and 23 properties per finding. The [schema](../../src/M365-Assess/schemas/report-data.schema.json) validates a subset. | Add a comparison of every emitted field, nested value, type, array length and multiplicity. Passing schema validation alone cannot establish parity. |
| The prototype reads a finished HTML, CSVs, bridge, workbook, provenance and historical files. The real [exporter](../../src/M365-Assess/Common/Export-AssessmentReport.ps1) writes HTML before the bridge. [Artifact completion](../../src/M365-Assess/Common/Complete-AssessmentArtifacts.ps1) hashes the finished files later. | Stage optional attachments before assembling the final HTML. Keep the final manifest separate to avoid a circular self-hash. Verify packaging from a fresh folder and a standalone regeneration. |
| The prototype assumes one row per check ID, fixed filenames, a particular account story, three preferred tasks, incomplete collection and a fixed history length. It had no positive hunt or active decision example. | Port the interactions. Drive every sentence, choice and count from actual data. Cover absent and contradictory inputs before launch. No example paths, organization names, scripts or assessment data go into product assets. |
| The existing React UI has multi-select filters, column layout, edit/hide/restore, draggable lanes, multi-framework comparison and Finalize. Several have lighter equivalents in the mockup. | Give every workflow a destination and a passing test. Save working copy, Finalize and a summary for sharing have different purposes. |
| A stored trend array can exist when display is off. The baseline comparator also handles value-only changes, schema changes, row pairing and decision changes. | Respect `-IncludeTrend`. Reuse [Get-AssessmentDrift](../../src/M365-Assess/Orchestrator/Compare-AssessmentBaseline.ps1) and the production baseline resolver. Avoid deriving drift from the prototype's status-only history. |
| [Evidence packages](../../src/M365-Assess/Common/Export-EvidencePackage.ps1) use a redactor that recognizes `window.REPORT_DATA`. A second raw data block or an encoded workbook can bypass a text scrubber. | Retain the recognized assignment. Exclude private attachments, local edits and unsupported data before redaction. Test the whole packaged file, including hidden content. |

## Architecture and compatibility

### 1. Retain the existing production pipeline

`Invoke-M365Assessment.ps1` and standalone `Common/Export-AssessmentReport.ps1` must share the same builder. Keep [Build-SectionHtml.ps1](../../src/M365-Assess/Common/Build-SectionHtml.ps1) responsible for identifying source records, preserving collector scope and enriching the results. Separate its data assembly from its workbook side effect behind tested functions before changing artifact order. Continue including rows recorded by partial, failed and skipped collectors when the run provides them.

Keep `window.REPORT_DATA` 1.0, the bridge 1.1 and decisions 1.0 readable with existing consumers. Add optional, independently validated members under a proposed `reportExtras` object with its own version. Preserve all existing field names, nulls, types and shapes. Register additive fields in the schema and documentation. Do not repurpose the module version as the data version. A breaking contract would need a separate migration and major-release review.

| Proposed addition | Producer and boundary | If absent |
|---|---|---|
| `run` | Original assessment time, generation time, environment, version, selected sections, quick/compact flags and data availability from the orchestrator | Use recorded values only. Identify unavailable metadata and any generation-time fallback. |
| `sources` | Validated catalog of collector files, headers, row counts, parse errors, source IDs and finding-to-record references. Include full rows only in the private option. | Preserve all embedded finding values. Explain whether a source is missing, excluded, ambiguous or available locally. |
| `workGroups` and `checkGuides` | Versioned editorial metadata keyed to supported checks, fallback grouping and a separately attributed collection description | Fall back to domain, setting and recorded guidance. Leave unsupplied metadata absent. |
| `drift` and `history` | Comparator output, baseline identity, registry, matching basis, comparison scope and optional per-instance series | Preserve available aggregate trends. Never invent per-check values from aggregate counts. |
| `artifacts` | Explicit allowlist of available files, media type, size and hash. Optional byte payloads for private portable downloads. | Keep existing companion file paths and explain any unavailable export. |

Keep the current `window.REPORT_OVERRIDES` injection point and support `hiddenFindings`, `hiddenElements` and `roadmapOverrides`. Put optional planning state under a separately versioned member there. Test any persisted content with the same script-boundary protections as the original payload. Already generated reports are self-contained and keep working without migration. Never load and execute an arbitrary old HTML file to recover state.

### 2. Give every row an identity and every total a definition

Create a read-only adapter plus pure selectors shared by cards, list views, drawers, print and exports. Index once per report and paginate long tables. Treat external names and values as untrusted text. Keep the full source object available even for fields the adapter does not recognize.

| Concern | Required behavior |
|---|---|
| Instance identity | Assign a stable, run-local key from a logical source file ID and its original record ordinal. Carry this association through enrichment. Use a separate deterministic occurrence key for generated rows. Verify the source ID, setting and ordinal before linking. Never overwrite repeated IDs in a map. |
| Cross-run identity | Use production drift pairing for history and the existing decision scope for decisions. Row order, a sub-number or a display name alone cannot prove identity across runs. Flag ambiguous related records and show the alternatives. |
| Observation totals | Partition all nine statuses. Observed pass rate uses Pass ÷ (Pass + Fail + Warning). Readiness adds Review to that denominator. A zero denominator displays unavailable. Microsoft Secure Score, framework coverage, security areas, critical exposures and open work have independent labels and definitions. |
| Completeness | Use the producer's collection state, errors, requested scope and unavailable count. The latter counts Unknown, Skipped and NotLicensed. The unassessed breakdown also includes NotApplicable. Show the distinction wherever the totals appear. |
| Indicators | Preserve the separate hunt population, sampled events, counts and limits. Keep it outside scoring, priorities for configuration work and framework denominators. Preserve the bridge's separate behavior for these rows. |
| Open work | Derive from eligible Fail, Warning and Review rows and active matching decisions. Keep the producer's lane and use the effective lane for planning. Visibility filters and hidden content never change the measured population. |
| Mappings | Count each finding instance once in its framework total, even with multiple controls or profiles. Label exploded mapping rows separately. Use the original group definitions and profile rules. |

### 3. Keep the experience portable without silently expanding disclosure

Use a single renderer with a **proposed** `-IncludeReportSources` switch for the full private package. Document the switch in the CLI, interactive flow and standalone generator. This is the main product choice to validate in the pilot. Existing users may distribute the HTML without distributing every user record.

| Output | Contents and behavior |
|---|---|
| Standard report | All existing report fields, six views, exact source references, row counts, coverage, calculations, evidence already in the report and existing companion download links. The report works offline on its own. For additional records offer an explicit local file selection and the full-build option. Validate selected files against recorded source hashes and headers. |
| Full private report | Same design plus the assessment's approved CSV tables and original workbook and bridge downloads, available after moving the HTML alone. Mark private content prominently. Keep table-level filters, visible row counts, field inspection and export. Include per-check trend detail only when requested. |
| Working copy | Reopen the complete current report with its local assignments, tickets, notes, decisions, layout and changes. Include an unsaved-changes warning. Identify the original data timestamp. Downloaded original assets retain their original bytes. |
| Finalized report | Preserve existing hide/show and lane overrides and approved assessor state in a fresh file. Exclude draft-only notes and personal view preferences by default. Reopen, edit and finalize again. Explain that hiding content leaves the underlying report data in the file. |
| Executive brief | Generate fresh HTML from an allowlist of aggregate counts, scope, collection caveats and reviewed generic action labels. Include no embedded report payload, scripts, raw error text, tenant identifiers, user-supplied notes, filenames or tracking links. Print on one A4 or Letter page. |
| Redacted package | Derive a fresh redacted model, remove attachments and working state, sanitize title, filenames and text using the existing package rules. If safe HTML assembly cannot be verified, omit the HTML with a recorded reason as the package does today. Test that excluded artifacts cannot be recovered from encoded content. |

Build the private version in this order.

1. Resolve the run once. Use the summary and known artifact definitions for allowed inputs. Restrict paths to the selected folder. Exclude unrelated files, arbitrary logs, credentials and stale outputs. Handle quoted CSV, embedded newlines, BOM, leading metadata lines, Unicode, empty tables and duplicate headers explicitly.
2. Produce workbook and bridge through their existing exporters in isolated staging, from the same observation and decision snapshot. Validate schema, tenant, generated file identity and output status. A missing optional dependency or failed exporter produces an accurate availability message. Never substitute an old file with the same name.
3. Build and inline the payload once, with escaped text and attachment hashes. Verify the file, then publish it at the existing output path. Open it only after it is complete. Keep standalone `-OutputPath` behavior. Avoid selecting between two matching HTML files in package generation.
4. Let artifact completion hash the finished HTML and companions, write `_Assessment-Provenance.json` and produce the package. In the UI distinguish the embedded source manifest from the final, external provenance file. Support opening the original manifest when adjacent or selecting it for offline validation, checking run identity and relevant hashes. A report cannot embed the final hash of its own unchanged bytes.
5. If a user saves a working or finalized copy, label inherited hashes as belonging to the source run. Never present them as verification of the edited HTML. A standalone regeneration against a completed folder must label any now-stale provenance and preserve original inputs.

### 4. Build the interface with the existing tooling

Use [report-sources.json](../../src/M365-Assess/assets/report-sources.json) to register small JSX units under `assets/report/`. Extract shared selectors from `00-D.jsx`, `02-DomainRollup.jsx`, `06-PostureTiles.jsx` and `assessor-workflow.jsx` before replacing the UI. Reuse them in the legacy and candidate renderers only after the original behavior has independent tests. Treat `report-app.js` as generated. The top-level `report-app.jsx` is a pointer to the source list.

Use [Get-ReportTemplate.ps1](../../src/M365-Assess/Common/Get-ReportTemplate.ps1) for inlining both candidate and current builds during review. Select one entry point and stylesheet set at generation time. No duplicate runtime, external fonts, tracking or additional runtime dependencies. Store a synthetic design reference with desktop, narrow and print captures in the repository before starting visual work. Keep the reviewed private prototype outside Git.

At P0, compare this reference commit with the actual integration branch. Reconcile intervening branding, bundled icon, palette, module manifest and white-label changes before capturing expectations. Keep the accepted logo assets, conditional inclusion rules and packaging tests. Bring over the approved palette behavior deliberately. Regenerate the compiled bundle from its source after reconciliation.

Use a small hash router. Preserve legacy section links such as `#findings`, `#roadmap`, `#frameworks`, `#identity`, `#compromise-indicators` and `#appendix`. Support the approved `#check/<id>` and `#evidence/<id>` links for unique matches and an opaque instance route for duplicates. Store filters, scroll position, active tab, page and focus return in navigation state. Keep personal data, search strings and notes out of URLs. Restore focus to the invoking control when leaving the drawer.

## Delivery sequence

Each row is a reviewable change or a small series of pull requests. Estimates are planning ranges in engineer-days including tests and review fixes. The existing report stays the default through P10.

| Step | Depends on | Work and review evidence | Days |
|---|---|---|---|
| P0 · Freeze behavior | — | Capture the old renderer and an approved synthetic visual reference. Add field and behavior inventories, golden exports, fixture variants and a side-by-side test harness. Prove a dropped row, renamed field and broken click each fail. | 3–4 |
| P1 · Shared model | P0 | Separate data assembly, add the optional schema and row associations, normalize inputs once, implement reusable selectors and a source catalog. Compare all legacy fields, nine statuses and score populations on paired outputs. | 3–5 |
| P2 · Navigation and design | P1 | Add the candidate build, tokens, layout, command search, keyboard and focus handling, responsive tables, aliases and persistence. Prove a copied HTML opens offline and recovers from blocked storage. | 3–5 |
| P3 · Explore and Evidence | P2 | Complete all findings filters, columns, search, technical detail, evidence and row inspector. Connect one real priority card to the drawer using synthetic source records. Demonstrate permission comparison, admin MFA, an empty value, missing collection and a duplicated ID. Test Back and copy. | 5–7 |
| P4 · Assessment | P3 | Rebuild tenant summaries, collector diagnostics, permission deficits, source inventory, provenance and run detail. Link collector → file → row → finding in both directions. Verify every registered table and summary has a destination. | 4–6 |
| P5 · Briefing | P3–P4 | Replace sample narratives with qualified priorities, scores, contextual warnings, critical exposure and separate hunt results. Restore area and domain drill-downs. Run one complete, one partial, one empty and one indicators-only fixture. | 4–6 |
| P6 · Actions and decisions | P3, P5 | Implement grouping, list, roadmap, bulk changes, owner/ticket editing, ticket copy, hiding, reset, validation and decision round trips. Wire briefing actions and export the original roadmap format. | 5–7 |
| P7 · Compliance | P3 | Port definition-driven groupings, multiple frameworks and profiles, control lists, comparison, gaps, mappings, CMMC and workbook links. Verify populations for each supported framework and profile combination. | 4–6 |
| P8 · Changes | P1, P3 | Share comparator pairing, add history, explicit comparison and explanation of lost assurance. Reconcile with workbook drift, including prior-only rows and same-status value changes. Test trend off and empty history. | 4–6 |
| P9 · Delivery and privacy | P4, P6–P8 | Complete private attachments, working copy, Finalize, summary HTML, all CSVs, technical print, redacted packages, manifest checks and failure paths. Verify round trips in a clean browser profile. | 4–6 |
| P10 · Qualification | P5–P9 | Run the entire parity checklist, performance, accessibility and browser suites, private replay and synthetic upgrade exercises. Update docs, samples and CI. Resolve or explicitly scope every observed discrepancy. | 5–7 |
| P11 · Pilot and switch | P10 | Pilot both output modes, complete release checks, flip the default with a tested fallback, record the rollback drill and schedule legacy cleanup. | 3–5 |

**Working estimate — 47–70 engineer-days.** Assumes one engineer familiar with the repository, the existing build stack and a reporting-only change. Excludes waiting for live validation, post-release observation and separate assessment engine corrections. Re-estimate after P0 and P3. The main uncertainties are source-table size, decision compatibility and historical pairing. P7 and P8 can proceed independently once the P3 contract is stable.

### Acceptance reviews

- **After P3**, follow two priorities into Evidence. Compare grants, inspect a related record, return, switch to an unrelated result and reopen a copied deep link. The same source values must be reachable without expanding a wall of text.
- **After P8**, have an executive identify the first action and the main limitation, an administrator prepare a scoped ticket, and an auditor reconcile a control to its source and an earlier run. Record wrong turns, time to first useful answer and any unsupported conclusions.
- **After P10**, finish a report as a consultant. Open the working copy, check the exported decisions in a regenerated assessment, then open the executive brief in a clean profile with network disabled. Inspect the file contents as well as the visible page.

## How to prove the replacement is ready

**Make parity a build result.** For every fixture, keep three independent records. The original payload tells us what was emitted. The source CSVs, summary, workbook and bridge tell us what should reconcile. Browser tests tell us what a reader can actually reach. A test that compares two screens derived from the same new selector is insufficient.

1. **Contract comparison.** Freeze time, registry, inputs and decisions. Run both exporters in separate directories. Compare parsed legacy objects recursively, using a multiset where order is immaterial. Distinguish missing, null, empty, zero and false. Produce field paths, counts and row keys for mismatches. A new field needs a destination or documented retention path. No unexplained removals, coercions or changed results.
2. **Behavior comparison.** Drive the [parity checklist](report-redesign-parity.md) by stable IDs. Record fixture, automated test name, result and evidence per row. Fail if a required case is untested. Compare click-through populations, filtered exports and linked records, including after edits and refresh. Exercise compiled HTML under `file://`.
3. **Artifact comparison.** Parse workbooks by sheets, cells, formulas, links and formatting rules. Compare regenerated JSON semantically and CSVs by parsed records, preserving leading zeros and quoting. Require byte equality for original downloads. Verify each new manifest against its own outputs. Scan summaries, redacted archives and serialized copies for seeded private values, including encoded attachments.
4. **Exception handling.** Record the old behavior, proposed behavior, affected callers and approved outcome for each intentional difference. A legacy bug stays visible in that register until covered by a regression test. Do not turn a mismatch into a broad ignore rule.

### Automated checks

Extend the existing [JavaScript tests](../../tests/JavaScript), [Common Pester tests](../../tests/Common), [release fixture](../../tests/Release/Release-Validation.Tests.ps1) and [CI workflow](../../.github/workflows/ci.yml). Replace the release validator's dependency on `.domain-card` with positive assertions for the briefing, an actual finding, the data contract and a working route. Keep its tenant, count, trend and runtime-error checks.

Run the existing commands from the repository root in a clean implementation checkout.

```powershell
npm ci --ignore-scripts
npm run build
npm test
node --check src/M365-Assess/assets/report-app.js
git diff --exit-code -- src/M365-Assess/assets/report-app.js
pwsh -NoProfile -Command "Invoke-Pester -Path './tests' -Output Detailed"
pwsh -NoProfile -File ./scripts/Test-ReleaseValidation.ps1
Invoke-ScriptAnalyzer -Path ./src/M365-Assess -Settings ./PSScriptAnalyzerSettings.psd1 -Recurse
git diff --check
```

Add a browser suite as a development-only dependency. Run offline Chromium, Firefox and WebKit with real generated files. Check Edge on Windows during the pilot. Test blocked storage, denied clipboard access, keyboard-only workflows, mobile layout, 200% zoom, forced colors, reduced motion, screen-reader names, focus trapping and return, print and save/reopen. Include automated accessibility scans and manual inspection of critical paths. Assert zero unintended network requests, uncaught errors or blank screens. Only a deliberate external-link action may navigate online.

[Build rules](../../scripts/build-report.mjs) already cap each source unit at 1,000 lines, warn above 2.5 MB and fail above 3 MB for the combined JavaScript runtime. Track those independently of report size. Benchmark standard and full private HTML separately, recording bytes by data category, peak memory, generation, first useful view, filter, drawer and export timings.

**Proposed performance targets** on a fixed P0 runner over 20 warm and cold trials per scenario. With a representative fixture, aim for the first usable briefing within two seconds and the 95th percentile of search and drawer interactions within 200 ms. Also test a synthetic 10,000-finding, 100,000-source-row case with bounded DOM size and complete exports. Establish its limits in P0 and investigate regressions over 20% against the agreed baseline. Defer table rendering and binary decoding until requested. Never cap the underlying data silently.

## Release and recovery

1. **Candidate only.** Use separate staging directories and a generation-time choice of renderer. No second matching report in the assessment folder. Keep the existing renderer the default in release builds. Do not submit private screenshots, data or machine-specific links in repository docs or CI.
2. **Pilot.** Test the packaged module and standalone regeneration with clean inputs, old assessment folders, the private replay and a sanctioned live run. Record a checklist for each audience and a comparison report for every export. Publish the feature-to-view migration guide and synthetic sample. Update report internals, user guide, decision guide, parameter help, onboarding and release validator together.
3. **Switch.** Require every parity row to have a passing result or an explicit approved replacement with tests. Data loss, changed verdicts or scores, broken decisions, unintended disclosure, offline failures and inaccessible core tasks block the switch. Follow the [release process](../dev/RELEASE-PROCESS.md), [human live-tenant verification](../adr/0009-live-tenant-verification-hard-gate.md) and [trust checks](../dev/ASSESSMENT-TRUST-VALIDATION.md) before a release. Target a minor release if all public contracts stay additive.
4. **Rollback.** Keep a temporary legacy generation path for one stable release. Test both generators against the same copied assessment and sidecar before switching. On a blocker, restore the old default, regenerate into a separate output directory using the preserved source folder, verify companion files and hashes, and keep edited copies intact. New planning-only state remains available in the working copy. Previously distributed HTML cannot be updated in place.
5. **Retire.** After one stable release with no unresolved parity failures and a repeat of the release checks, remove obsolete UI code, unused palette rules and temporary selection logic. Retain legacy data readers, aliases, decision semantics, fixture snapshots and compatibility tests. Document any future removal of public arguments separately.

## First pull request

See the [regression suite and known gaps](../dev/REPORT-REGRESSION.md) for current coverage and the [synthetic reference screens](../design/report-redesign/README.md) for the intended presentation.

- [ ] Capture the exact report build inputs, current feature inventory and stable synthetic output from the reference commit.
- [ ] Add synthetic variants for repeated IDs, empty raw strings, nested evidence, partial collection, indicators, active decisions, multiple frameworks and baseline differences.
- [ ] Build a paired-output test runner and produce a diff with the checklist IDs, source field paths and counts. Keep private replay results local.
- [ ] Prove the test runner catches intentionally removed evidence, a duplicated finding, a wrong score denominator and a disconnected source link.
- [ ] Review the baseline and reference screens. No change to the report a user receives in this first pull request.

[Parity checklist and fixtures](report-redesign-parity.md) · [Report internals](../dev/REPORT-INTERNALS.md) · [Offline report decision](../adr/0008-self-contained-html-report.md) · [Documentation index](../INDEX.md)
