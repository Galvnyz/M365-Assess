# Offline browser checks for the HTML report

Run these from a checkout with PowerShell 7.6 and Node 24. The test runner builds synthetic HTML in a temporary directory, moves one report to a Unicode filename, deletes its companion directory and opens it via `file://`. It never accepts an existing report or tenant folder.

```powershell
npm ci --ignore-scripts
npm run build
npx playwright install --only-shell chromium firefox webkit
npm run test:browser
npm run test:browser -- --browser chromium --trials 20
```

Use `--candidate` on a checkout with the P2 candidate template and build. Use `--strict` to fail on horizontal overflow or WCAG A and AA findings. The initial legacy baseline reports those measurements for comparison. Any engine error, unexpected resource request, failed keyboard search or failure to display the matching detail fails the run even without strict mode.

Each trial creates a fresh offline context with storage blocked, clipboard unavailable, dark system colors and reduced motion. Cold opens use a new context in the running browser. Warm opens navigate to the same file a second time. The first trial also checks widths 320, 390, 640 and 1280, print and forced-color visibility, and the axe rules. With `--candidate`, it navigates all six views by keyboard and repeats the width checks and desktop accessibility scan in blue dark mode. It invokes Copy ticket with clipboard access denied, checks focus in the manual copy dialog, inspects the grant comparison, edits a plan, reopens a working copy and checks the finalized copy and aggregate brief. Reported search and details times include Playwright dispatch and DOM visibility checks. Generation timing covers the entire PowerShell fixture batch. Compare p95 across repeated runs on the same machine and use the same browser and trial count.

## Baseline observations

On the synthetic ten-observation report, blocking storage originally caused a blank page. The preference write guard restores access in memory. Twenty cold and twenty warm opens per engine completed after that fix. The existing renderer still extends beyond the viewport on phones (#1063). The initial axe scan also reported missing document language, contrast, nested interactive controls and target size. Review these in the candidate under `--strict`.

This covers part of N05 and O11 in the [parity checklist](../plans/report-redesign-parity.md). A successful smoke run cannot certify screen-reader workflows, zoom, actual print layout, every subview, all decisions, all export formats or the large-data workload. Retain the separate human pilot.
