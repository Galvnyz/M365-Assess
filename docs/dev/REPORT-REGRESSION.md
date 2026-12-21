# Offline report regression tests

These tests cover the baseline phase of the [report replacement plan](../plans/2026-12-16-report-redesign.md). They run on synthetic data with the production PowerShell builders and the compiled report. For the intended redesign see the [desktop, mobile and print references](../design/report-redesign/README.md).

## Run locally

From the repository root use Node 24 and PowerShell 7.6 or newer. The offline release check also uses Pester 5.7.1 and ImportExcel 7.8.10.

```powershell
npm ci --ignore-scripts
npm run build
node --test tests/JavaScript/report-parity.test.mjs
npm test
pwsh -NoProfile -File ./scripts/Test-ReleaseValidation.ps1
```

The focused suite creates an isolated temporary directory and removes it at the end. The existing CI jobs already run both `npm test` and release validation. The latter retains its outputs under `M365-Assessment/release-validation`. Its public sample goes through the real orchestrator with offline fixture collectors. It exercises a clean run and a changed run and verifies CSVs, HTML, bridge, workbook, drift and hashes.

## Compare two builds

Generate the same fixture in each checkout. Use a new destination for each run. The following compares the current checkout to the frozen reference.

```powershell
$run = Join-Path ([IO.Path]::GetTempPath()) ("report-" + [guid]::NewGuid())
pwsh -NoProfile -File tests/JavaScript/parity/New-ReportFixture.ps1 -OutputDirectory $run
# Compare the 1.1 producer with the frozen 1.0 data, preserving all nested versions.
node -e "const data = require('./tests/Fixtures/Report/legacy-report.json'); require('node:fs').writeFileSync(process.argv[1], JSON.stringify({...data, schemaVersion:'1.1'}))" "$run/report-1.1.json"
node scripts/compare-reports.mjs "$run/report-1.1.json" "$run/report.html"
node scripts/compare-reports.mjs tests/Fixtures/Report/legacy-bridge.json "$run/bridge.json"
```

Pass two HTML files directly when both builds are available. The command reads the data assignment as JSON without executing scripts. It also accepts two raw payloads or two bridge files. Supply files for the same input, run time and registry. The result reports the checklist ID, observation counts, number of differences and first 50 field paths. Exit codes are 0 for equality, 1 for differences and 2 for input errors. Treat paths and identifiers as private for real assessments.

The checker compares the full object, including keys outside the schemas. It retains null, empty, false and zero values. It pairs rows within one run by ID and setting, preserving occurrence order for duplicate keys. It tolerates reordering of distinct observations and each finding's framework memberships. Profile lists, catalog order, dates and trend order remain significant. This is a comparison of equivalent exports. Use the production baseline comparator to classify actual changes across assessments.

The [test driver](../../scripts/lib/offline-report.mjs) executes JavaScript only for trusted reports generated in the test run. Keep user-supplied HTML out of that driver.

## What the baseline covers

| Checklist IDs | Independent evidence |
|---|---|
| D01, D02, C01, C04, O04 | Frozen payloads from `392f5b4`, schema checks, nested mappings, repeated rows, every HTML and bridge observation matched to the released CSVs. |
| D03, A05, B02 | Ten configuration rows in nine statuses. Two passes from four scored checks and five readiness checks. The original three open findings become one after a manual attestation and an accepted risk. |
| D04, H01, S01 | Empty report, incomplete collection, single missing permission, two stored snapshots with display off and on. |
| B03, B07, X03 | A clickable priority, its matching detail and a separate hunt sample. A blocked event must fail the destination check. |
| X05, E01, E02 | Click to open evidence, inspect the source, method and encoded raw record, and verify the Learn reference. Dropped evidence, a wrong denominator, a replaced duplicate and a disconnected link must be detected. |

**Known gap B03.** In the reference renderer the accepted administrator MFA risk still appears under “What to do first” despite being inactive in the work queue. The test reports this exact discrepancy and rejects additional affected rows. Remove the exception when the candidate Briefing uses the effective open-work selector. Keep the score unchanged. The legacy renderer has no CSV record drawer. Its link test checks the actual guidance link. Exercise direct navigation to the exact source record when P3 introduces that control.

These are partial checks for the named cases. They do not certify full [feature parity](../plans/report-redesign-parity.md), browser layout, package privacy or live-tenant readiness.

## Updating the reference

The [PowerShell fixture](../../tests/JavaScript/parity/New-ReportFixture.ps1) fixes the timestamp, example tenant, mappings, decisions, status distribution and snapshot values. It emits `checks.csv`, `report.html`, `unreviewed.html`, `empty.html`, `repeated.html` and `bridge.json`. The frozen [report payload](../../tests/Fixtures/Report/legacy-report.json) and [bridge](../../tests/Fixtures/Report/legacy-bridge.json) were extracted at the plan's base commit. The exact builds of React and the JavaScript dependencies come from the vendored assets and lockfile at that commit.

Review every difference against the original collector rows and the consumer contract. Add a focused assertion when changing an expectation. If a new reference is needed, write it under a different versioned filename and retain the old input for compatibility tests. Never re-record fixtures just to make a failed comparison green. Use synthetic data only.
