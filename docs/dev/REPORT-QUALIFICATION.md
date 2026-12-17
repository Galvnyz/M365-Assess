# Report redesign qualification

**Status — 61 cases tracked. Final qualification is open.** The candidate is opt-in. The current renderer remains the default. This record authorizes neither a switch nor a release.

Use the [parity checklist](../plans/report-redesign-parity.md) for the exact acceptance criteria, counterexamples and fixture definitions. Use the [migration guide](../user/REPORT-MIGRATION.md) to locate the user workflows. The [rollout plan](../plans/2026-12-16-report-redesign.md) defines the P10 qualification and P11 pilot gates.

## How to read the evidence

- **Local** means a related synthetic check passed in one of the isolated revisions below. This can cover only part of a case, including only the legacy side of a comparison.
- **Mapped** identifies relevant test code inspected during integration. This includes work in progress. It makes no claim about execution on a combined build.
- **Manual** identifies a workflow that needs a person to exercise it. The cited controls or neighboring tests help set it up.

Every row still needs a result on the same integrated revision and its packaged module. Record the IDs of the exact actions and assertions run. Retain the evidence for any failed run and its retest. An approved replacement requires a recorded decision and a test. A label, test name, screenshot or count alone is insufficient.

### Observed locally on synthetic inputs

| Revision | Scope of checks | Result |
|---|---|---|
| `5853ca0` · P2 | JS suite, Pester Get-ReportTemplate, Export-AssessmentReport and ReportModel. Standalone QuickScan with Light, Comfort, a headline framework and an explicit compact opt-out with white label. | 43 JS and 69 Pester tests passed. Chromium opened the moved file offline. Checked route access, search and the drawer at desktop and narrow widths. |
| `a08da69` · P5 | JS suite, local Chromium navigation through Briefing scores, indicators, areas and critical exposures. | 47 JS tests passed. Inspected layouts at 1280, 390 and 320 CSS pixels. |
| `28d2207` · P6 | JS suite, local Chromium assignment, ticket, lane drag, risk acceptance, downloaded decisions and PowerShell regeneration with `-AssessmentDecisionsPath`. | 51 JS tests passed. The original failure remained in HTML and bridge with an active decision and no open action. Checked the workbook decision sheet and desktop and narrow Actions views. |

Counts overlap across revisions. The local checks do not cover a private tenant, a signed-off browser matrix or the packaged pilot. Use [baseline instructions and known gaps](REPORT-REGRESSION.md) when interpreting reference-only assertions.

### Integrated checks

- The combined development build passed 733 targeted PowerShell checks and six offline release checks. The release fixture exercises fresh collection, a changed baseline, workbook output, HTML, bridge reconciliation and final hashes. Its offline run does not exercise live tenant authorization.
- The strict browser suite exercised the moved standalone candidate in Chromium, Firefox and WebKit with storage and network access blocked. It checked all six top-level views at 320, 390, 640 and 1280 CSS pixels, desktop axe results, blue dark mode, keyboard navigation, manual copy fallback, grant grouping and reopening edited files. See [browser coverage](REPORT-BROWSER-TESTS.md) and [scale measurements](REPORT-SCALE.md) for the methods and limits.
- A local replay on separate, preserved input copies compared both candidate modes with the default output and repeated default generation. Existing report fields matched. Original downloads from the private HTML matched their generated companion files byte for byte. The aggregate brief occupied one page on both Letter and A4 in Chromium. The inputs and outputs stay outside the repository. This run covers part of F12 and O12.
- `tests/JavaScript/report-qualification.test.mjs` enforces one row per planned case with its phase, fixtures and verification notes. The test cannot grant human approval. The table below records individual checks and remaining work. Repeat the checks on the proposed release package before sign-off.

### Test locators

- Lowercase names such as `briefing` refer to `tests/JavaScript/report-briefing.test.mjs`. The exception is `tests/JavaScript/posture-tiles.test.mjs`. Delivery assertions are in `tests/JavaScript/report-delivery.test.mjs`.
- PowerShell names such as `ReportSources` refer to `tests/Common/ReportSources.Tests.ps1`. **Release** refers to `tests/Release/Release-Validation.Tests.ps1`.
- **Browser** refers to `tests/Browser/report.mjs`. **Large** refers to `tests/Browser/large-report.mjs`. See `docs/dev/REPORT-BROWSER-TESTS.md` and `docs/dev/REPORT-SCALE.md` for the procedures and benchmark baselines. Run these on a checkout containing the corresponding integration changes.

## Contracts and navigation

| ID | Phase | Fixtures | Evidence | Test or workflow | Remaining verification |
|---|---|---|---|---|---|
| D01 | P0 | F1, F2, F12 | Local | model · retain all frozen fields, parity · missing field and schema drift | Compare both candidate modes to source rows and old folders. Explicitly review additive fields. |
| D02 | P1 | F3, F4 | Local | model · sorted duplicate IDs, ReportModel · source associations, Release · delivered observations | Follow each sorted duplicate to its original CSV and back after paging. |
| D03 | P1 | F1, F2, F5, F6 | Local | model · measured populations, briefing · accepted risk and timing | Compare the exact drill-down IDs for all nine statuses, each domain and each framework. |
| D04 | P1 | F2, F3 | Local | model · old, empty, unknown and indicator-only inputs, ReportInventory · empty collection | Open malformed optional sections and confirm unaffected views and unknown fields survive. |
| N01 | P2 | F1, F4, F9 | Local | shell · keyboard, ambiguous links and focus | Round-trip each old section link and a nested source link. Check scroll, filters, active tab and focus after Back and Forward. |
| N02 | P2 | F1, F9 | Local | shell · malformed preferences and storage | Resize, reorder, filter, sort and reopen under two tenant IDs. Test section toggles and blocked writes. |
| N03 | P2 | F9 | Local | shell · old keys, contrast and reset, Browser · dark mode | Verify all theme aliases, system changes before and after first paint and light print with both densities. |
| N04 | P2 | F9 | Local | shell · icon and compact opt-out, standalone generation check below | Run orchestrated and standalone paths with OpenReport, custom title/path and headline. Inspect white-label print and both saved copies. |
| N05 | P10 | F1, F9, F11 | Local | Browser · moved HTML, overflow, keyboard and accessibility | Complete the full workflow using keyboard and assistive technology. Test forced colors, 200% zoom, motion settings and clipboard denial across browsers. |

## Briefing

| ID | Phase | Fixtures | Evidence | Test or workflow | Remaining verification |
|---|---|---|---|---|---|
| B01 | P5 | F1–F3 | Local | briefing · empty run, incomplete scope and first priority | Open a complete run with no administrator MFA issue. Confirm the first action fits that tenant and scope. |
| B02 | P5 | F1, F2, F6 | Local | briefing · observed, readiness, quick, license and manual populations | Inspect each link for exact contributing rows. Recheck zero denominators and score exclusions. |
| B03 | P5 | F1, F6, F7 | Local | briefing · accepted risk and timing, model · active decisions | Verify first three groups against the selected lane and compare after moving and restoring a group. The legacy-only B03 exception cannot qualify the candidate. |
| B04 | P5 | F1, F2 | Local | briefing · ordered frameworks, zero peer average and history | Compare the graph, dates, components, peer value and missing series to Secure Score input, independently of baseline history. |
| B05 | P5 | F1–F3 | Local | briefing · seven area memberships and undercoverage, posture-tiles · legacy rules | Check each metric, worst severity, unassessed reason, domain denominator and click-through IDs. |
| B06 | P5 | F1, F3 | Local | briefing · curated exposures independent of severity | Exercise all pages, including passing and unassessed exposures, and inspect supporting evidence. |
| B07 | P5 | F5 | Local | briefing · empty, unknown, clean and detected hunts | Reconcile sample events, chronology, limits, full CSV and missing collectors with hunt-only and mixed reports. |

## Explore and evidence

| ID | Phase | Fixtures | Evidence | Test or workflow | Remaining verification |
|---|---|---|---|---|---|
| X01 | P3 | F1, F4, F7 | Local | explore · exact scope and combined filters, delivery · sequence for Pass and Skipped | Try all eight facets, category, values, control and source search. Verify sequence labels on passing and unassessed rows and highlighted match navigation. |
| X02 | P3 | F1, F11 | Local | explore · stable IDs and complete exports, Large · bounded result rows | Exercise all eight columns, resize, reorder, hide, reset and sort. Compare the last page and exported row order. |
| X03 | P3 | F1, F4 | Mapped | delivery · invoking set, shell · linked drawer, changes · exact History tab, parity · legacy click | Open from all six views. Check Previous and Next within the initiating set, Back, focus and narrow IDs. |
| X04 | P3 | F1, F4 | Manual | Finding drawer, actions · owner and ticket data | Check current and expected, owner, ticket, effort, impact, design intent, steps, rationale and affected count. Dates and versions cannot supply inferred counts. |
| X05 | P3 | F4, F9, F10 | Mapped | parity · legacy reference, embedding · untrusted text, actions · copied task | Verify candidate code blocks, breadcrumbs, link schemes, ticket content, full IDs and clipboard-denied selection. |
| E01 | P3 | F2–F4 | Mapped | explore · zero and false evidence | Compare actual metadata, limitations, source and method fallbacks. Test missing versus recorded empty observations. |
| E02 | P3 | F4, F5, F10 | Mapped | explore · suppress missing raw, embedding · restored untrusted text | Inspect decoded and exact original values, including invalid or nested JSON, literal quotes and copied evidence. |
| E03 | P3 | F4, F12 | Local | explore · all grants, delivery · By app and technical print | Verify 12 grants, eight distinct, four shared and both complete lists of eight and four. Compare copy, print and original record. |
| E04 | P3 | F4, F12 | Local | explore · unique identity, assessment · sorted source records | Open each same-run role and registration link. Return to the same expanded tab. Distinguish collector design from recorded metadata. |
| E05 | P3 | F4, F10 | Mapped | explore · ambiguous grants and duplicates | Try repeated names, multiline text, unknown array shapes and declared counts that disagree. Compare full wrapped originals. |

## Assessment

| ID | Phase | Fixtures | Evidence | Test or workflow | Remaining verification |
|---|---|---|---|---|---|
| S01 | P4 | F2, F3 | Mapped | assessment · incomplete collector first, ReportModel · retained partial rows | Reconcile collector errors and status against the summary, including a completed collector with an error and rows on failed or skipped collectors. |
| S02 | P4 | F1, F2, F4 | Mapped | assessment · registration and zeroes, ReportInventory · defaults and registration | Compare tenant, user, privileged, MFA and SSPR measures to source populations, including eligibility. |
| S03 | P4 | F1–F4 | Mapped | assessment · directory and workload detail | Compare licensing, role assignments, Conditional Access, DNS security and domain rows with original field values. |
| S04 | P4 | F1–F3 | Mapped | assessment · workload details and absent AD | Review mail and connectors, SharePoint, OneDrive, Intune, hybrid and AD data and a cloud-only run. |
| S05 | P4 | F2, F3 | Mapped | assessment · one permission, denied section, absent file | Compare authentication mode, time, per-section deficits and requested and granted values. |
| S06 | P4 | F3, F4, F10–F12 | Mapped | assessment · duplicate headers, multiline and exact records, Large · source export | Check every approved table, external file selection, filter, column set, sort, copy, record lookup and complete export. |
| S07 | P9 | F3, F9, F12 | Mapped | assessment · final manifest, ReportSources · stale files | Check source and external hashes, environment, duration, tool, registry and collection times. A modified copy must never validate as the original file. |

## Actions and decisions

| ID | Phase | Fixtures | Evidence | Test or workflow | Remaining verification |
|---|---|---|---|---|---|
| A01 | P6 | F1, F6 | Local | actions · unique groups, briefing · selected lane | Check unmapped rows, suggested team, effort, priority, next steps and verification across list and roadmap. |
| A02 | P6 | F1, F6, F11 | Local | actions · filtered bulk move, Chromium drag check below | Repeat on large data using keyboard and menu. Verify affected count, original lane and reset after sorting. |
| A03 | P6 | F1, F6, F10 | Local | actions · owner, notes, task text and clearing, delivery · working copy | Reopen an edited copy in another browser. Confirm both task and group copy and that no remote writes occur. |
| A04 | P6 | F6 | Local | actions · sidecar validation, model · eligibility | Test edit forms against wrong tenant, exact setting, approval, evidence, justification and date boundary cases. |
| A05 | P6 | F6 | Local | model · state transitions, actions · restored decisions | Exercise replace and remove, ineligible, ambiguous, orphan, changed value, expiry while idle and reopened state. |
| A06 | P6 | F6 | Local | actions · schema and scope, Chromium and PowerShell round trip below | Repeat with attestation, wrong tenant, duplicate and changed evidence. Inspect all outputs with current packaged code. |
| A07 | P6 | F6, F9 | Local | actions · old keys, filtered hide and restore | Verify individual and bulk restore, hidden counts, section and card migration and reset. Keep scope warnings and scores intact. |

## Compliance and changes

| ID | Phase | Fixtures | Evidence | Test or workflow | Remaining verification |
|---|---|---|---|---|---|
| C01 | P7 | F7, F12 | Mapped | compliance · catalog and compare | Compare every installed definition, dynamic addition, URL, chart, counts and selected scope against the reviewed input. |
| C02 | P7 | F7 | Mapped | compliance · profile overlap and group strategies | Test CIS combinations, CMMC levels, NIST and FedRAMP baselines, missing IDs and ungrouped controls. |
| C03 | P7 | F7, F12 | Mapped | compliance · exact destinations and all controls from final page | Compare distinct findings, expanded mappings, filtered exports and scope after Back with the local replay. |
| C04 | P7 | F7 | Mapped | compliance · ATT&CK parent and broad mapping | Open related findings and crosswalks from the drawer. Verify every child ID and profile remains accessible. |
| C05 | P7 | F7 | Mapped | compliance · CMMC practices, SCF objectives and handoff | Reconcile practice levels, limitations, guidance, verification and workbook links on an installed module. |
| H01 | P8 | F8, F12 | Mapped | changes · trend opt-in and snapshot count, ReportChanges · tenant folders | Compare totals, status mix, dates and versions. Confirm aggregate history never invents finding-level results. |
| H02 | P8 | F8 | Mapped | changes · empty and disabled trend, ReportChanges · tenant rejection and workbook | Exercise named and automatic comparisons, zero drift, value-only changes, decisions and registry differences. |
| H03 | P8 | F8 | Mapped | ReportChanges · eight production types, changes · scoped CSV | Compare each type and old/new value with the production comparator and workbook, including lost assurance. |
| H04 | P8 | F4, F8 | Mapped | ReportChanges · reorder and rename, changes · stale matches and history | Inspect repeated keys, missing identities, prior-only rows, unsupported data and no baseline. Check CSV scope. |

## Exports, interoperability and recovery

| ID | Phase | Fixtures | Evidence | Test or workflow | Remaining verification |
|---|---|---|---|---|---|
| O01 | P9 | F1, F10, F11 | Mapped | delivery · active plan, explore · complete CSV, compliance · controls, changes · CSV, assessment · sources | Compare all paged and complete exports, including the active plan, quoting, formulas, Unicode, leading zeros and ordering. |
| O02 | P9 | F1, F6 | Mapped | delivery · roadmap compatibility | Compare the original file name, header, lane vocabulary and every row to the legacy download. Check the richer plan separately. |
| O03 | P9 | F1, F3, F5–F8 | Mapped | Release · workbook reconciliation, ReportSources · original bytes, ReportChanges · drift | Compare every conditional sheet, formulas, styles and cells across indicator-only, partial, decisions and missing exporter runs. |
| O04 | P9 | F2, F5, F6, F10 | Local | parity · entire bridge, Release · observations, ReportSources · bytes | Compare schema, tenant, masking, decisions and domain totals with the moved original download after edits. |
| O05 | P9 | F6, F9, F10 | Local | delivery · working and finalized copies, actions · restored sidecar | Use a clean profile, finalize twice, inspect hidden data, personal settings, drafts and script-like strings. Hash original files before and after. |
| O06 | P9 | F2, F3, F5, F10 | Local | delivery · aggregate summary | Inspect bytes and metadata for seeded identifiers, hidden content, links and code. Verify warnings on inconclusive hunts and one readable page on Letter and A4. |
| O07 | P9 | F1, F4, F11 | Mapped | delivery · technical print | Compare complete and scoped counts after page one. Check hidden records, long grants, repeated headers, appendix, roadmap and unchanged screen state. |
| O08 | P9 | F3, F10, F12 | Mapped | ReportSources · approved inputs, paths and missing exports | Move the full HTML alone. Reconcile every table, original companion byte stream and unavailable file, including empty and partial collectors. |
| O09 | P9 | F6, F10 | Mapped | ReportSources · redacted candidate, Export-EvidencePackage · package handling | Inspect both ZIP manifests, all names, JSON, encoded data, event samples, notes and ZIP members. Require documented omission of unsafe content. |
| O10 | P10 | F1, F6 | Local | RemediationParity · paired output, Export-M365Remediation · GitHub, Jira, executive and technical backlog | Compare IDs, order, text, references and all four outputs before and after UI planning edits. |
| O11 | P10 | F9, F11 | Local | Browser · offline render, Large · timing, DOM and exports, Release · generated artifacts | Record build limits and full trial distributions for standard and private outputs in both checkout and installed module. |
| O12 | P11 | F1, F6, F12 and authorized live run | Manual | Pilot and recovery record below | Complete human verification, record the switch decision and rehearse restoration on preserved inputs. |

## Packaged sample and rollback

Run `pwsh -NoProfile -File ./scripts/Test-ReportPackage.ps1` from the repository root for a temporary local package test using the public sample. To retain the sealed private synthetic assessment and its companion files, append `-OutputRoot ./M365-Assessment/report-package`. Each rehearsal creates a separate run folder with `_Assessment-Report_contoso.html`. The separate historical comparisons and temporary module are disposable. Keep retained outputs out of version control. The script requires the module dependencies, Pester 5.7.1, ImportExcel 7.8.10 and Compress-PSResource.

## Run the integrated qualification

From a clean checkout on a development machine with the package-test prerequisites, Node 24 and all three Playwright browsers, run the following.

```powershell
npm ci --ignore-scripts
node node_modules/playwright/cli.js install chromium firefox webkit
pwsh -NoProfile -File ./scripts/Test-ReportQualification.ps1
```

The command runs on synthetic data only. A new directory under `M365-Assessment/report-qualification` contains `Qualification.md`, a machine-readable `Qualification.json`, raw results, a sealed synthetic sample, the extracted module and a revision record with bundle hashes. Use `-OutputRoot` to select another parent. Use `-Trials 1` for a short smoke run. The default is 20 cold and 20 warm samples per scenario. The runner checks the browser workflows, verifies both scale fixtures in the checkout and extracted package and compares SHA-256 digests of both the input and rendered HTML along with byte counts. Full runs fail on missed timing targets. Compare the raw measurements with the [reference distributions](REPORT-SCALE.md) on the same machine.

Read every row against its full acceptance criteria. The listed fixtures describe the planned scope. Automated evidence can cover only part of a row. Missing case evidence, skipped report tests, stale bundles, rejected exports and other test failures stop the command. The report does not confer approval for manual tests or live results. Keep the working directory local. Do not add tenant files to the output folder.

The browser checks include search cycling and return focus at 390 CSS pixels. They export both kinds of decision, submit the downloaded sidecar to the standalone PowerShell exporter, compare HTML, bridge and workbook values and test expiry and removal. Rehearse the package recovery with the wizard, explicit compact opt-out and Quick Scan. Inspect the cancellation case and unchanged original hashes.

### Additional review

1. Pin the revision, PowerShell and Node versions, browsers, module path, input hashes, registry, collector configuration, clock and decision file. Follow the [regression setup](REPORT-REGRESSION.md). Use separate staging folders for the current renderer, candidate and private candidate. Use trusted synthetic fixtures in automated tests. Keep F12, live runs, their identifiers, paths and screenshots out of Git and hosted CI.
2. Run the following from the integrated checkout. Retain per-test results, diagnostics and output sizes. A missing suite is a gap to resolve. Include Pester for the relevant Common and Release files and the [trust validation](ASSESSMENT-TRUST-VALIDATION.md) checks.

```powershell
npm ci --ignore-scripts
npm run build
npx playwright install --only-shell chromium firefox webkit
git diff --exit-code -- src/M365-Assess/assets/report-app.js src/M365-Assess/assets/report-candidate.js src/M365-Assess/assets/report-candidate.css
npm test
pwsh -NoProfile -File ./scripts/Test-ReleaseValidation.ps1
npm run test:browser -- --candidate --browser all --strict --trials 20
node tests/Browser/large-report.mjs --trials 20
```

3. Repeat generation from a clean install of the exact package. Pass `--module` with its module directory to the large-report runner. Exercise orchestrated output and standalone regeneration, including old folders, PowerShell options, copied HTML, denied storage, denied clipboard, blocked network and clean profiles. Compare original and regenerated files using the [paired comparison procedure](REPORT-REGRESSION.md). Account explicitly for additive fields and generated timestamps. Compare sets of instance IDs, individual values and array shapes as well as totals. Check every original companion and manifest before editing copies.
4. Compare the first useful view, search, drawer, export, generation, memory, DOM size and bytes by category for both modes on the same reference machine. Retain 20 cold and 20 warm samples per scenario. Supplement automated timings where necessary. The proposed representative targets are two seconds to Briefing and 200 ms at p95 for search and opening a finding. For F11 verify 10,000 findings and 100,000 source rows, bounded rendering and complete exports. Investigate regressions above 20% relative to the agreed baseline. Record the build checks separately from HTML size, including 1,000 lines per source unit and JS warnings above 2.5 MB and failure above 3 MB.
5. Test real keyboard and assistive technology use, desktop and narrow layouts, focus, contrast and print pagination. Inspect downloaded bytes and extracted members of every package. Include deliberately unsafe text, failed dependencies and mismatched local source files. Re-run the [arithmetic and evidence counterexamples](../plans/report-redesign-parity.md) after edits and reopening.
6. Store the following record for each scenario. Keep sensitive attachments in approved private storage. Use synthetic reproductions in public issues.

| Case and fixture | Revision, module, mode and options | Browser and platform | Action and expected result | Actual result and safe evidence reference | Discrepancy or replacement approval | Reviewer and date |
|---|---|---|---|---|---|---|
| ID and variant | Include input revision | Include profile and width | Include exact scoped IDs or artifact checks | Pass, fail or blocked with reason | Issue and retest | Pending |

## Pilot and recovery record

**Default switch deferred.** Automated rehearsals test recovery, including standard and private files, a packaged wizard run, re-evaluation of decisions and historical input folders. The following checkpoints still require maintainer review of the release candidate. Keep the existing renderer selected throughout qualification.

- [ ] Run a private, authorized F12 replay in both modes against preserved inputs. Confirm that private data stays in the intended files. Compare every export and the original and regenerated observations locally.
- [ ] Have a decision maker read the brief, an operator trace a priority through evidence and source records, an assessor complete the plan and regenerate with decisions, and a reviewer verify a framework gap, baseline comparison and handoff. Record each result, including offline reopening and printed pages. Use clean profiles to inspect the summary and saved copies.
- [ ] Check the packaged sample, migration guide, parameter help, report internals, decision instructions and release validation together. Resolve lost data, verdict or score changes, broken decisions, disclosure, offline failures and inaccessible core tasks before proposing a switch.
- [ ] Rehearse recovery. Preserve the original assessment folder, CSVs, hashes, registry, companion files, decision sidecar, working HTML and finalized copies. Regenerate in separate copies of the folder. A different `-OutputPath` can still leave regenerated companions in the assessment directory. During opt-in, omit both `-CandidateReport` and `-IncludeReportSources` to exercise the existing renderer. Reapply the same supported decisions and check the log, counts, outputs and new hashes. Keep planning-only state in the working copy.
- [ ] For a future switch, retain the legacy generation path for one stable release. On a blocker, restore the previously tested default or last known-good module through the maintainer process and repeat the recovery drill. Previously distributed HTML requires replacement separately. Record revision, owner, time to recover and any residual differences.
- [ ] Follow [ADR 0009](../adr/0009-live-tenant-verification-hard-gate.md) and the [release process](RELEASE-PROCESS.md). After green CI on the version PR, the **user** runs `Invoke-M365Assessment -TenantId <tenant> -AutoBaseline` on an authorized real tenant with the additional options that exercise the release. The user opens the HTML, clicks through changed sections, checks for blank views or failures, reviews WARN entries in `_Assessment-Log_*.txt` and explicitly confirms the result before a version merge, tag or publication. A prototype review or synthetic replay cannot supply that confirmation.
- [ ] Record the maintainer's switch or defer decision, unresolved blockers, tested fallback and cleanup date. Re-run the complete checklist after any switch and again before retiring the fallback.
