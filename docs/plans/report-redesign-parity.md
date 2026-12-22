# Report replacement parity checklist

[Implementation sequence and rollout](2026-12-16-report-redesign.md) · [User guide](../user/REPORT-USER-GUIDE.md) · [Evidence model](../dev/EVIDENCE-MODEL.md) · [Decision contract](../user/ASSESSOR-DECISIONS.md)

**Status — planning baseline.** See the [current automated checks](../dev/REPORT-REGRESSION.md) for partial coverage. Full verification on the replacement remains open. The approved prototype is a reference for interactions. Tests must run on the actual PowerShell-produced HTML. A visible label, a saved JSON field or a passing screenshot alone cannot close a case.

| Review area | Cases | Starting point in the existing code |
|---|---|---|
| [Contracts and navigation](#data-navigation-and-preferences) | D01–D04, N01–N05 | `Build-ReportData.ps1`, `Get-ReportTemplate.ps1`, `00-D.jsx`, `05-Appendix.jsx` |
| [Briefing](#briefing-and-posture) | B01–B07 | `00-D.jsx`, `01-Briefing.jsx`, `06-PostureTiles.jsx` |
| [Explore and Evidence](#explore-findings-and-evidence) | X01–X05, E01–E05 | `03-FilterBar.jsx`, `04-EvidenceBlock.jsx` |
| [Assessment](#assessment-and-source-inventory) | S01–S07 | `Build-SectionHtml.ps1`, `01-Briefing.jsx`, `05-Appendix.jsx`, `assessor-workflow.jsx` |
| [Actions](#actions-editing-and-decisions) | A01–A07 | `Get-RemediationLane.ps1`, `AssessmentDecisions.ps1`, `04-EvidenceBlock.jsx`, `assessor-workflow.jsx` |
| [Compliance and Changes](#compliance-and-changes) | C01–C05, H01–H04 | `02-DomainRollup.jsx`, `Get-BaselineTrend.ps1`, `Compare-AssessmentBaseline.ps1` |
| [Output and recovery](#delivery-interoperability-and-release) | O01–O12 | `Export-AssessmentReport.ps1`, `Complete-AssessmentArtifacts.ps1`, `Export-EvidencePackage.ps1` |

Use each ID in test names and the release report. Record the fixture, commit, build mode, actual result, test or manual evidence and any discrepancy. Make CI fail for a missing ID, an unmatched expected field or an unapproved change. The phase column identifies the first implementation owner. Re-run all cases at P10 and after the switch.

## Fixture library

Build from [the public sample](../sample-report) and purpose-built synthetic rows. Keep original private runs, working files, screenshots, baselines and exports outside Git and hosted CI.

| ID | Input and counterexample |
|---|---|
| F1 | Identical standard and full-report inputs. Include every status, severity, lane, domain summary, framework family, a long reference list, a high-severity noncritical exposure and a critical finding outside the exposure set. |
| F2 | Zero, one and many records for every array. Include no tenant section, a missing optional source, no eligible checks, only informational rows, an old export without optional counters, and a one-item permissions deficit. |
| F3 | Complete, incomplete and unspecified runs. Include a collector marked Complete with an error, partial results, skipped and failed collectors with retained rows, an empty CSV, missing file and failed workbook dependency. |
| F4 | Synthetic internal app grants and MFA cases below. Also include whitespace, zero, false, literal quotes, nested records, invalid JSON, duplicate display names, unmatched accounts, two findings sharing an ID and a long multiline observation. |
| F5 | No hunt, completed clean hunt, detected events, truncated events, unknown checks, hunt-only run and a mixed run. Include multiple and double-encoded event payloads. |
| F6 | Tenant-bound decisions, same setting on multiple rows, changed observations, expired and future dates, wrong tenant, ineligible and duplicate decisions. Include a finalized file with old hide keys and lane overrides. |
| F7 | Every installed framework plus a synthetic new definition, no mappings, many-to-many links, missing control IDs, overlapping profiles, sparse group definitions, CMMC, SCF objectives and ATT&CK parent/sub-techniques. |
| F8 | No history, one snapshot, several snapshots with display off/on, explicit baseline, AutoBaseline, legacy domain and GUID folders, wrong tenant, reordered and renamed rows, registry changes, value-only changes and changed decisions. |
| F9 | Whitelabel, all theme/density values, compact, quick scan with both compact behaviors, selected sections, custom headline and output path, current and older folder regeneration, denied storage and clipboard. |
| F10 | Seeded personal data in all exportable surfaces, unusual filenames, text resembling HTML end tags, quotes, leading formula characters, tabs, Unicode, multiline cells, very long evidence and sensitive attachments. No real secrets. |
| F11 | Large synthetic report. Include at least 10,000 observations, 100,000 source rows, repeated IDs, large mapping sets, long names and multiple snapshots. Measure cold start, search, memory, drawer, export and print. |
| F12 | Local-only comparison with the reviewed run. Pin inputs and hashes separately. Use its counts as replay assertions for that input alone. Verify both standard and full packages. |

### Independent arithmetic fixture

Use two Pass, one Fail, one Warning, one Review, one Info and one each of Skipped, Unknown, NotApplicable and NotLicensed. Expected totals are ten observations, four scored, four unassessed, three unavailable and three open before decisions. The observed pass rate is 2/4 or 50%. Readiness is 2/5 or 40%. A valid accepted risk on the failure leaves two open. A valid manual attestation on the review leaves one open. Neither score moves. Expire both and expect three open. Add two indicator rows and a second control mapping for one check. Observation counts and both scores must stay fixed.

## Coverage of the current data model

The following lists cover the properties emitted by [Build-ReportData.ps1](../../src/M365-Assess/Common/Build-ReportData.ps1) at the reference commit. Traverse every nested object, including future fields. Reject an unexplained difference in a legacy path even when the schema permits it.

| Top-level fields | Destination and test cases |
|---|---|
| `schemaVersion`, `assessedAt`, `summary`, `collection` | Scope, section inventory, timing and collector detail. D01, B01, S01 |
| `tenant`, `users`, `mfaStats`, `licenses`, `ca`, `admin-roles` | Tenant overview and referenced records. S02, S03, E04 |
| `score`, `domainStats`, `headlineFrameworks` | Briefing, score explanation, domains and framework selector. B02–B05 |
| `findings`, `indicators`, `assessmentDecisions` | Explore, hunt results, Actions and decision review. X01, B07, A04–A06 |
| `frameworks`, `cmmcHandoff`, `cmmcCoverage`, `xlsxFileName` | Compliance, workbook, assignments and verification. C01–C05, O03 |
| `dns`, `mailboxSummary`, `mailflowStats`, `sharepointConfig`, `adHybrid`, `deviceStats` | Tenant and domain detail including partial-service variants. S03, S04 |
| `permissions`, `trendData`, `trendOptIn`, `whiteLabel` | Access requirements, Changes and distribution settings. S05, H01, N04 |

| Finding and indicator fields | Required use |
|---|---|
| `checkId`, `section`, `category`, `domain`, `setting` | Original identity, grouping, search, display, copy and exact source link. D02, X01–X04 |
| `status`, `severity`, `criticalExposure`, `effort`, `lane` | Preserve the original status, severity and priority separately from the effective plan. B02, B06, A01 |
| `current`, `recommended`, `remediation`, `impact`, `rationale`, `intentDesign`, `intentRationale`, `references` | Readable finding narrative, intentional-design caveat, full guidance, safe references and copy. X04, X05 |
| `frameworks`, `fwMeta` | Every source ID, control ID and profile, including multiple values and unrecognized frameworks. C01–C04 |
| `evidence` | Preserve observedValue, expectedValue, evidenceSource, evidenceTimestamp, collectionMethod, permissionRequired, confidence, limitations, raw and any extra keys. E01–E05 |
| `actionable`, `decision` | Keep the producer's values. Recalculate effective work against the active decision document and current clock. A04–A06 |

## Acceptance cases

### Data, navigation and preferences

| ID | Phase | Capability → destination | Passing check | Fixtures |
|---|---|---|---|---|
| D01 | P0 | Emitted data → candidate model | Deep-compare all legacy fields, captured arrays and unknown nested keys. Zero, one and many keep their types. A removed field fails the test. | F1, F2, F12 |
| D02 | P1 | Collector rows → report instances | Each occurrence has one identity. Repeated IDs retain all rows. Link a sorted result to its original CSV record ordinal and back. Ambiguous matches remain unresolved. | F3, F4 |
| D03 | P1 | Status and score selectors → all summaries | Run the arithmetic fixture. Compare status, domain, mapped totals, counts and actual drill-down ID sets against the source, before and after local changes. | F1, F2, F5, F6 |
| D04 | P1 | Input compatibility → partial views | Missing optional properties and unexpected categories show a scoped explanation and preserve the rest of the report. No empty app, fabricated success or lost original object. | F2, F3 |
| N01 | P2 | Sidebar, shortcuts and anchors → six views | Follow legacy anchors, global search, slash shortcut, next/previous matches and copied check/evidence links. Escape, Back and Forward restore focus and filters. Avoid intercepting typing. | F1, F4, F9 |
| N02 | P2 | Section toggles and preferences → controls | Collapse and expand detail. Change mode, density and text size. Retain per-tenant filter, sort, column order and width preferences. Validate old keys. Fall back gracefully with blocked or malformed storage. | F1, F9 |
| N03 | P2 | Theme aliases → one visual system | Accept Neon and Console as dark, Light as light and HighContrast as high contrast. Verify the [blue tint](../design/report-redesign/README.md) in Dark and System dark without changing Light or print. Preserve Compact and Comfort. Validate stored theme keys, initial paint, system mode, override precedence and reset. | F9 |
| N04 | P2 | CLI flags → starting state | Verify normal branding and embedded icon offline. Check their absence in white-label HTML, print and saved copies. Cover custom headlines and paths, OpenReport, QuickScan scope and compact findings-first navigation. Honor explicit compact opt-out. Test both orchestrated and standalone generation. | F9 |
| N05 | P10 | Offline, accessible layout → all views | Open a moved file offline. Complete search, copy fallback, drill-down, lane move, decision and export using the keyboard. Check 320px through desktop, 200% zoom, dark, contrast, motion and screen-reader status labels. | F1, F9, F11 |

### Briefing and posture

| ID | Phase | Capability → destination | Passing check | Fixtures |
|---|---|---|---|---|
| B01 | P5 | Opening verdict → Briefing | Correct organization, available run time, coverage and priority. Show an incomplete run before recommending actions. Test a complete tenant with no admin MFA issue and an empty scope. No sample narrative appears. | F1–F3 |
| B02 | P5 | Score cards → scoring explanation | Security Risk, Compliance Readiness, Quick Wins, Requires Licensing and Manual Validation lead to the correct populations. Expose numerator, denominator, exclusions, null score and caveat. | F1, F2, F6 |
| B03 | P5 | Headline and priority actions → scoped results | Respect ordered headline IDs, CIS fallback and switcher. List three justified work groups, or up to five when more than three are critical. Counts reconcile to the selected lane. Changing a lane updates immediate work while measured scores stay fixed. | F1, F6, F7 |
| B04 | P5 | Secure Score → score detail | Preserve current/max, percentage, Microsoft/customer components, peer comparator, timestamp, sparkline and available dates. Distinguish observed zeros, missing series and baseline history. | F1, F2 |
| B05 | P5 | Security tiles and domain cards → Explore | Retain the existing seven areas for admins, sign-in, apps, email, external access, devices and audit. Verify supporting metrics, severity, completeness, individual unassessed reasons and exact click-through sets. Treat areas as overlapping lenses. | F1–F3 |
| B06 | P5 | Critical exposure → dedicated list | Match the curated exposure flag independently of the severity filter. Keep evaluated, passing and unassessed exposure rows and their supporting evidence reachable. | F1, F3 |
| B07 | P5 | Signs of compromise → separate investigation view | Distinguish absent, clean within scope, detected and inconclusive. Display event samples, limits, counts, chronology when available and full-source path. Confirm zero impact on posture, framework and roadmap totals. | F5 |

### Explore, findings and evidence

| ID | Phase | Capability → destination | Passing check | Fixtures |
|---|---|---|---|---|
| X01 | P3 | All findings → Findings, security areas and domains | Search ID, name, values, category, standard and source. Highlight and cycle matches. Combine status, sequence, severity, framework, profile, domain, area and effort filters. Show filtered/total and reset. | F1, F4, F7 |
| X02 | P3 | Findings table → configurable table | Preserve Status, Finding, Domain, Control #, CheckID, Sequence, Severity and Frameworks. Toggle visibility, resize, reorder, sort and reset. Test pagination and all filtered rows across pages. | F1, F11 |
| X03 | P3 | Expanded row → four-tab drawer | Select from search, area, plan, mapping or change. Previous/next follows the originating result set. Restore scroll and keyboard focus on return. Preserve the full ID on narrow screens and in copy. | F1, F4 |
| X04 | P3 | State strip and narrative → Finding | Preserve sequence, effort, supported affected counts, owner, ticket, severity, intent-by-design warning, risk, rationale, current, expected and all guidance. Do not infer an affected count from a leading date or version. | F1, F4 |
| X05 | P3 | Technical guidance → copy and references | Preserve breadcrumb and code formatting, safe external Learn links, full settings, IDs, linked controls, copy summary and plain-text ticket. Accept intentional HTTPS navigation only. Provide a selectable-text fallback. | F4, F9, F10 |
| E01 | P3 | Recorded evidence → Evidence | Show populated structured fields, including zero confidence and false. Use current/expected fallbacks when appropriate. Hide absent metadata. Keep actual limitations visible. Distinguish unavailable data from an observed empty value. | F2–F4 |
| E02 | P3 | Raw evidence → expandable detail | Show only meaningful recorded raw content. Decode known transport encoding, keep plain text intact and escape it safely. Preserve exact originals in source view and copy. A serialized empty string never appears as a block of quotes. | F4, F5, F10 |
| E03 | P3 | Repeated app grants → Compare and By app | Use the grant fixture below. Compare shared and exclusive rights with short labels and exact permission tokens. Switch to both full app lists. Confirm copy and technical print contain all grants. | F4, F12 |
| E04 | P3 | Admin MFA → related evidence | Use the MFA fixture below. Preserve the original observation and expected value. Open each linked role and registration row. Back preserves the expanded section. Distinguish check design and recorded source/method. | F4, F12 |
| E05 | P3 | Long lists and irregular records → readable detail | Render structured arrays or verified lists one item per row. If a declared total, delimiter, duplicate or shape is ambiguous, retain the complete original with wrapping. Never deduplicate evidence by display name alone. | F4, F10 |

**Grant example.** For `ENTRA-ENTAPP-010.1`, synthesize two apps with eight and four grants. Four are common. Expect 12 assignments, eight unique permissions and four specific to the first app. Verify all emitted pairs as a multiset, plus one app, three apps, no overlap, shared names, repeated rights, malformed counts and long tokens at phone width. Prefer typed assignments with stable IDs. Use parsing only for recognized legacy formats that reconcile exactly.

**MFA example.** For `ENTRA-ADMIN-004.1`, synthesize five distinct Global Administrators, three without registered MFA, one with standard MFA and one with a phishing-resistant method. The related table can show all five. The original three-account observation stays unchanged. Prefer unique object identifiers, then a unique normalized principal name inside the same tenant and run. Do not link a display-name-only guess. Check descriptions from `EntraAdminRoleChecks.ps1` and `Get-EntAppSecurityConfig.ps1` belong under “How this check works” with their source revision. Never invent a per-run endpoint, timestamp, permission or confidence value.

### Assessment and source inventory

| ID | Phase | Capability → destination | Passing check | Fixtures |
|---|---|---|---|---|
| S01 | P4 | Scope and diagnostics → Collection | State, section, collector, error, item count and affected rows reconcile with the run summary. Incomplete collectors appear first. Failed or skipped collectors can retain observations. An unknown state stays unknown. | F2, F3 |
| S02 | P4 | Tenant and user KPIs → Tenant overview | Reconcile organization, primary domain, creation time, Security Defaults, licensed, guest, disabled, stale, never signed in and synced counts. Preserve supplied MFA/SSPR rates, strength distribution, administrator counts and eligibility definitions. | F1, F2, F4 |
| S03 | P4 | Tenant appendix → inventories | Trace license SKU/assigned/total, Conditional Access state, privileged role assignments, domains, SPF, DKIM, DMARC and enforcement to original fields. Retain row-level context when present. | F1–F4 |
| S04 | P4 | Workload panels → domain and tenant detail | Preserve mailbox counts, mail flow and connectors, SharePoint/OneDrive configuration, Intune categories, device compliance, hybrid sync, AD security and Entra-only fallback. Missing sections never render as healthy zeroes. | F1–F3 |
| S05 | P4 | Access diagnostics → Permissions | Preserve authentication mode, sections, required, granted, missing, deficit breakdown and recorded collection time. Verify a one-element list, a denied section and no permissions file. | F2, F3 |
| S06 | P4 | CSV appendix → Source tables | Reconcile the entire approved table catalog, row counts, original headers and parsed cell strings. Search, choose columns, filter, sort, inspect, copy, export and return. Verify count across pages and unavailable/private states. | F3, F4, F10–F12 |
| S07 | P9 | Manifest → Run details | Distinguish tool and registry versions, environment, collection and generation times, duration, available files and hashes. Validate the final manifest externally. Detect stale, missing and mismatched sources. | F3, F9, F12 |

### Actions, editing and decisions

| ID | Phase | Capability → destination | Passing check | Fixtures |
|---|---|---|---|---|
| A01 | P6 | Priorities → list and roadmap | Each actionable instance has one primary group and one effective lane. Unmapped checks have a fallback. Explain priority, suggested team, effort, next step and verification. Keep Fix, Evaluate and Verify distinct. | F1, F6 |
| A02 | P6 | Existing lane moves → plan editing | Support drag, keyboard and menu moves between Now, Next and Later. Move a filtered group's selected rows only. Show the affected count before applying a batch edit. Preserve original lane and reset. | F1, F6, F11 |
| A03 | P6 | Ownership and ticket → finding and group | Assign owners, ticket references and notes, edit and clear them. Copy a task or group with IDs and verification guidance. Reopen the working copy. No tenant write or remote ticket creation occurs. | F1, F6, F10 |
| A04 | P6 | Assessor workflow → record a decision | Validate tenant, base check ID, exact setting, approval, justification, evidence, observed value and dates. ManualAttestation applies only to Review. AcceptedRisk applies only to a matching Fail or Warning observation. | F6 |
| A05 | P6 | Existing decisions → active and inactive review | Read, replace, remove and export decisions. Exercise Active, Expired, Future, Ambiguous, Ineligible, EvidenceChanged and orphaned scopes. Only active decisions affect open work. Re-evaluate on reopen and expiry. | F6 |
| A06 | P6 | Decision sidecar → regeneration | Export `_Assessment-Decisions.json`, validate it and regenerate HTML, bridge and workbook via `-AssessmentDecisionsPath`. Reject duplicate or wrong-tenant scope. Reconcile decision state, changed evidence and raw results with PowerShell. | F6 |
| A07 | P6 | Edit mode → hide, restore and reset | Show edit state and hidden counts. Hide cards, sections, individual and bulk findings. Restore one or all. Migrate existing override keys. Keep edits independent from accepted risk, scoring, and explicit scope caveats. | F6, F9 |

### Compliance and Changes

| ID | Phase | Capability → destination | Passing check | Fixtures |
|---|---|---|---|---|
| C01 | P7 | Framework catalog → selector and comparison | Discover every definition dynamically. Manage visible frameworks, select all, compare multiple standards, remove one, and reset. Keep source label, description, URL, coverage chart, numerator and denominator. | F7, F12 |
| C02 | P7 | Profiles and families → controls | Retain CIS licensing/level combinations, CMMC levels, NIST/FedRAMP baselines, control lookup and prefix-based groupings. Test multi-select, ungrouped fallbacks and unknown IDs. | F7 |
| C03 | P7 | Gaps and controls → mapped results | Link each family, control, status and gap to its exact finding set. Reconcile distinct findings, mapping rows and profile totals separately. Export all qualifying mappings. Preserve the selected scope on return. | F7, F12 |
| C04 | P7 | Finding references → Mappings | Keep each control ID and profile, narrow to related checks and cross-reference other frameworks. Preserve ATT&CK parent display and broad-mapping counts with full raw mappings available. | F7 |
| C05 | P7 | CMMC and verification → handoff | Retain coverage by level, practices, guidance, limitations, available handoff metadata and SCF verification links or worksheet. Avoid representing mappings as evidence of certification. | F7 |
| H01 | P8 | Longitudinal chart → Changes | Honor explicit opt-in. With fewer than two snapshots give an explanation. Preserve aggregate totals, status mix, timestamps and versions. Never merge tenants or derive a per-finding trace from aggregates. | F8, F12 |
| H02 | P8 | Explicit and automatic baseline → comparison | Support named and automatic comparisons independently from trend display. Preserve baseline label/date, same-status value changes, prior-only rows, registry changes and decision changes. Keep an explicit zero-change state. | F8 |
| H03 | P8 | Drift types → filters, drawer, export | Reconcile Regressed, AssuranceLost, Improved, Modified, New, Removed, SchemaNew and SchemaRemoved with `Get-AssessmentDrift` and workbook output. Keep old/new values and missing or ambiguous identity visible. | F8 |
| H04 | P8 | Per-instance history → History tab | Verify sub-number reorder, unique rename fallback and repeated-key pairing. Label occurrence-based matches and incomplete evidence. Distinguish unchanged, no match and no baseline. Export the same visible comparison scope. | F4, F8 |

### Delivery, interoperability and release

| ID | Phase | Capability → destination | Passing check | Fixtures |
|---|---|---|---|---|
| O01 | P9 | Export menu → filtered and complete CSV | Exercise all findings, active plan, mappings, Changes and source tables. Export all matching pages with scope, stable ordering, safe spreadsheet cells, correct quoting and Unicode. Compare parsed content, including source strings starting with zero. | F1, F10, F11 |
| O02 | P9 | Existing roadmap → compatible download | Keep `Assessment-Roadmap.csv` with the original columns and lane labels. Compare assignment, sequencing, references, control, learning link, remediation and values. Make the richer plan CSV a separate choice. | F1, F6 |
| O03 | P9 | Workbook → original or regenerated Excel | Compare Compliance Matrix, Summary, Grouped by Profile, Verification, Remediation Roadmap, Drift, Evidence Details, Assessor Decisions, Collection Status and Compromise Indicators where applicable. Test conditions, cells, styles, formulas and indicator-only output. | F1, F3, F5–F8 |
| O04 | P9 | Bridge → downstream consumers | Preserve 1.1 schema, tenant resolution, evidence, sensitive-field masking, decisions and domain summaries. Bridge findings retain indicator rows while posture totals exclude them. Preserve the original downloaded bytes despite local edits. | F2, F5, F6, F10 |
| O05 | P9 | Working copy and Finalize → reopen | Save with all edits, reopen in a clean profile and finalize twice. Verify hidden items, lane overrides, decisions and planned state against the chosen file type. Test text that resembles script markup. Confirm original files remain unchanged. | F6, F9, F10 |
| O06 | P9 | Executive distribution → HTML and print | Inspect the entire summary file for seeded identifiers, notes, scripts, hidden payloads, URIs and metadata. Verify coverage warnings, counts and one readable page on Letter and A4. | F2, F3, F5, F10 |
| O07 | P9 | Existing print → full and filtered technical reports | Print an entire report with section context, findings, evidence, mappings, appendix and roadmap or only the selected results. Reconcile row counts beyond page one, repeat headers, wrap IDs and restore the original screen after printing. | F1, F4, F11 |
| O08 | P9 | Private packaging → moved HTML and original files | Move the full report away from its folder, open offline, inspect every approved table and compare original downloads byte for byte. Reject stale attachments, unknown paths and wrong-tenant manifests. Preserve folder exports on optional-component failure. | F3, F10, F12 |
| O09 | P9 | Evidence ZIP → standard and redacted | Verify each package manifest. Inspect HTML title, payload, overrides, tables, attachments, reports and filenames. Remove private payloads before applying redaction. On unsupported content, verify omission and reason. Never include an unredacted workbook in a redacted package. | F6, F10 |
| O10 | P10 | Existing CLI consumers → independent exports | Re-run `Export-M365Remediation` for GitHub, Jira, ExecutiveSummary and TechnicalBacklog with public fixture inputs. Compare stable IDs, field population and ordering. Verify no side effects from UI planning state. | F1, F6 |
| O11 | P10 | Reliability → browser and release suite | Verify generated bundle sync, source-unit limit and both runtime thresholds, offline opening, file size, measured interaction timings and full-data export under load. Run in packaged module and checkout. | F9, F11 |
| O12 | P11 | Switch and recovery → release record | Re-generate with the old renderer from a preserved copy, verify the old output and decisions, then repeat the candidate comparison. Complete the human live validation and document pilot and rollback outcomes before release. | F1, F6, F12 and authorized live run |

## Test ownership and completion

| Source of truth | Extend first |
|---|---|
| PowerShell producer, state, embedding and artifacts | `tests/Common/Build-ReportData*.Tests.ps1`, `Build-SectionHtml.Tests.ps1`, `Export-AssessmentReport*.Tests.ps1`, `AssessmentTrust*.Tests.ps1`, `Complete-AssessmentArtifacts.Tests.ps1`, `Get-ReportTemplate.Tests.ps1`, `Export-EvidencePackage.Tests.ps1` |
| Scoring, drift and history | `tests/Behavior/Report-Math.Tests.ps1`, `tests/Behavior/Baseline-Drift.Tests.ps1`, `tests/Common/Get-BaselineTrend.Tests.ps1`, `tests/Orchestrator/Compare-AssessmentBaseline.Tests.ps1` |
| Priority rules, workbook and remediation | `tests/Common/Get-RemediationLane.Tests.ps1`, `tests/Common/Export-ComplianceMatrix.Tests.ps1`, `tests/Common/Export-M365Remediation.Tests.ps1` |
| Shared selectors and mounted React | `tests/JavaScript/report.test.mjs`, `report-embedding.test.mjs`, `posture-tiles.test.mjs`, `framework-groups.test.mjs` plus paired-output and browser suites |
| Module and release outputs | `scripts/Test-ReleaseValidation.ps1`, `scripts/validate-release-report.mjs`, `tests/Release/Release-Validation.Tests.ps1` and packaged-module checks |

The release record should show each case ID, passing evidence and the applicable fixture variants. Keep failures open with actual and expected values. A deliberate visual change may replace a former interaction if the user can still complete the task and the replacement has a passing test. A missing result, changed meaning or undisclosed private data cannot be closed as a cosmetic difference.

[Back to the implementation plan](2026-12-16-report-redesign.md) · [Documentation index](../INDEX.md)
