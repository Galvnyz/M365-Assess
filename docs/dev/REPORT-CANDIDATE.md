# Offline report candidate

The current renderer remains the default during the [redesign](../plans/2026-12-16-report-redesign.md). The candidate is a development build. Views without their own registered components use a read-only index of the available records. Use the current renderer for normal delivery until the [parity checklist](../plans/report-redesign-parity.md) is complete.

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
