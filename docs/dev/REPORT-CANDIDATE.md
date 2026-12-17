# Offline report candidate

The current renderer remains the default during the [redesign](../plans/2026-12-16-report-redesign.md). The candidate is a development build. The [migration guide](../user/REPORT-MIGRATION.md) maps existing workflows to Briefing, Explore, Changes, Assessment, Compliance and Actions. The [verification record](REPORT-QUALIFICATION.md) tracks open checks. Use the current renderer for normal delivery until the [parity checklist](../plans/report-redesign-parity.md) is complete.

## Run a local comparison

Use PowerShell 7.6 and Node 24. Generate from a **copy** of a synthetic assessment folder. Regeneration can also write workbook and bridge files in that folder even with a custom HTML path.

```powershell
npm ci --ignore-scripts
npm run build
node --test tests/JavaScript/report-shell.test.mjs
./src/M365-Assess/Common/Export-AssessmentReport.ps1 -CandidateReport -AssessmentFolder ./sample-copy -OutputPath ./review.html
```

The orchestrator accepts the same opt-in switch. Quick Scan starts in Explore unless explicitly overridden with `-CompactReport:$false`. Both generators keep the existing report flags. Neon and Console select blue dark mode, Light selects light mode, and HighContrast selects high contrast. Saved display choices take precedence. System follows the browser. Reset appearance restores the baked-in selection. White-label output omits the embedded icon and product label. The standalone HTML needs neither Node nor a server to open.

## Extend the shell

Add a JSX unit and an optional stylesheet to `src/M365-Assess/assets/report/candidate/`. The [manifest](../../src/M365-Assess/assets/report-sources.json) loads Model, Shell, the remaining views by filename, then Start. Use named components and register them on `reportViews` before mounting. Avoid reading another view at module initialization. Regenerate and commit the compiled JS and CSS together.

Each page receives the immutable `model`, `route`, `navigate(view, state, replace)`, `openFinding(instanceId, tab, ids)`, `preferences`, `setPreferences`, `copyText` and `notify`. Use replace for edits to the current page, and a new entry for drill-downs. Pass a scoped result set as `{ids, title}` to Explore. The drawer receives `row`, `ids`, `tab`, `selectTab`, `copyLink` and `close`. The shell owns its dialog, focus return and Escape behavior.

Keep filters, search terms and arbitrary strings out of the address. Unique safe IDs use `#check/<id>` and `#evidence/<id>`. Repeated checks use opaque run-local instance references. A copied link is specific to the file it targets. Filter, sort and column preferences persist only with a known tenant ID. Blocked storage leaves in-memory settings usable.

## Baselines and trends

Use `-CandidateReport` with the existing `-CompareBaseline` or `-AutoBaseline` switch for a comparison in Changes. `-IncludeTrend` separately controls the aggregate chart. Two saved snapshots for the same tenant are required. Counts alone cannot establish individual history.

The optional `reportExtras.drift` object contains the baseline label, timestamp, mode, registry versions, completeness, workbook-order changes and current-row matches. A missing object means no comparison. An empty change list means zero reported changes. Tenant conflicts mark a comparison unsupported. Incomplete runs carry a warning.

For offline regeneration with the standalone exporter, supply the comparator's output as `-DriftReport` with `-DriftBaselineLabel` and `-DriftBaselineTimestamp`. Capture the pairing details using an empty hashtable passed as `-ComparisonContext` to `Compare-AssessmentBaseline` alongside the tenant identifiers. Pass that same hashtable as `-DriftContext` to the exporter. Without it, prior-only and changed rows remain readable, but the report cannot verify individual matches.

Matching uses the original file and record ordinal within the current run and the production comparator across runs. Its basis identifies exact settings, repeated-key occurrence pairing, the unique rename fallback and unpaired observations. A null change index on a confirmed pair records unchanged evidence. Decision comparisons follow the assessor scope. The Changes CSV contains every filtered result across pages.

## Full private report

The standard candidate includes source references and file hashes. To embed the registered source tables and original workbook and bridge in one HTML file, add **both** `-CandidateReport` and `-IncludeReportSources` to the orchestrator or standalone generator. The same switches work when running the interactive wizard. Only enable this for recipients authorized to see the entire assessment.

```powershell
./src/M365-Assess/Common/Export-AssessmentReport.ps1 -AssessmentFolder ./sample-copy -CandidateReport -IncludeReportSources -OutputPath ./private-review.html
```

Use a separate copy for regeneration. This rewrites companion files in the selected assessment directory. Existing provenance describes the original completed run. In Assessment → Run details, select the original manifest and any original files to verify. Regenerated workbook or bridge hashes that differ are called out separately. A selected file that differs from its manifest entry fails verification. Regenerating files does not update the original manifest. The orchestrator records the new run’s final hashes after all exports and logging finish.

The private path stages a single summary, only the registered CSVs in scope, identity information, permission deficits and the selected decisions. Source fingerprints and tenant identity are checked against existing provenance where available. A mismatch or unsafe input stops generation. CSV data is represented by positional `headers` and `rows` under `reportExtras.sources`. Inconsistent or unreadable tables have no raw records. The `reportExtras.run.includeReportSources` flag marks a private build. The `artifacts` array contains availability, filename, media type and, for successful exports, size, SHA-256 and original bytes encoded as base64. A missing optional exporter cannot cause a stale attachment to be embedded.

Hiding findings does not remove their source data. Redacted evidence packages rebuild candidate HTML without original attachments, raw source tables, assessor decisions or working state. A report that cannot be rebuilt safely is omitted. Redaction of other fields remains pattern-based. Review free text before sharing.
