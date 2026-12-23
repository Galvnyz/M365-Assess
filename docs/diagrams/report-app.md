# Report App

What happens after someone opens the HTML report. The other diagrams stop when the file is written. From there on the report is a self-contained React app: it makes no network requests and cannot write back to its own file, so changes last only if the reader saves a copy.

This describes the default report. `-ReportMode Legacy` uses an older app with its own edit mode, and is due to be removed.

## From file to screen

```mermaid
graph TD
    Open([Reader opens the .html file]) --> Early

    Early["Inline script in the head<br/>applies the saved theme and density<br/>before the first paint"]
    Early --> Data

    subgraph File["Embedded in the file"]
        direction LR
        Data["window.REPORT_DATA<br/>results as collected"]
        Overrides["window.REPORT_OVERRIDES<br/>null in a new report,<br/>edits in a saved copy"]
    end

    Data --> Model
    Overrides --> Work["useReportWork<br/>checks saved edits against the data<br/>and drops what no longer matches"]
    Work --> Model["ReportModel.create<br/>frozen snapshot of results,<br/>decisions, order and hidden items"]

    Model --> Sections["reportSections<br/>shows only pages the run has data for"]
    Sections --> Route["useReportNavigation<br/>page or finding from the # address"]
    Route --> Page["Page<br/>Briefing, Action plan, Findings,<br/>Compliance and others"]
    Browser[("Browser storage")] --> Prefs["usePreferences<br/>appearance and table layout"]
    Prefs --> Page
```

The collected results are never changed. `ReportModel.create` freezes a copy and lays the reader's edits over it, so scores always reflect what was collected.

## Editing and saving

```mermaid
sequenceDiagram
    actor Reader
    participant Page as Page
    participant Work as useReportWork
    participant Model as ReportModel
    participant Copy as ReportDelivery.copyDocument
    participant Disk as New .html file

    Reader->>Page: Hide a finding, move it to Now / Next / Later,<br/>add an owner, ticket or note, record a decision
    Page->>Work: updateWork(patch)
    Work->>Work: Mark as unsaved,<br/>warn before the tab closes
    Work->>Model: Build a new model from the same data
    Model-->>Page: Open work and order change,<br/>pass rates do not

    alt Save working copy
        Reader->>Copy: Export, Save working copy
        Copy->>Disk: copyKind "working"<br/>all edits and preferences
        Copy-->>Work: markSaved
    else Share the full report
        Reader->>Copy: Export, Full report to share
        Copy->>Disk: copyKind "finalized"<br/>decisions, order and hidden items only
    end

    Note over Copy,Disk: The original file is never changed
    Disk-->>Reader: Opening the copy loads REPORT_OVERRIDES and starts again
```

## What each copy carries

| Edit | Stored in `REPORT_OVERRIDES` as | Working copy | Shared copy |
|---|---|---|---|
| Hidden findings | `hiddenFindings` | Yes | Yes, and still recoverable from the file |
| Hidden page elements | `hiddenElements` | Yes | Yes |
| Now / Next / Later moves | `roadmapOverrides` | Yes | Yes |
| Accepted risks and attestations | `decisions` | Yes | Yes |
| Owner, ticket and notes | `planning.items` | Yes | No |
| Account reviews and SharePoint tasks | `accountReviews`, `siteReviews` | Yes | No |
| Theme, density, text size, table layout | `preferences` | Yes | No, the report's defaults apply |

Order starts from the `lane` the run recorded for each finding (`now`, `soon` or `later`). A move is stored separately, so resetting it brings the recorded order back. The Findings table, the action plan and the CSV exports all read the result as `effectiveLane`.

Saved decisions are checked again on every open. They need a matching tenant ID and lapse on their expiry date, or when the collected value they covered has changed. If saved decisions cannot be used, the report says so and shows the results without them.

## What the browser keeps

Browser storage holds display settings only. It never holds findings, edits or notes. It stays in that browser and does not travel with the report.

| Key | Content |
|---|---|
| `report-appearance` | Light, dark, system or high contrast, once the reader picks one |
| `report-density`, `report-scale` | Row spacing and text size |
| `report-table-<tenant ID>` | Filters, sort, column order, widths and hidden columns |

Older `m365-*` keys are still read so that earlier choices carry over. When storage is blocked, settings apply until the report is closed.

## Where the code lives

| Part | Source in `src/M365-Assess/assets/report/candidate/` |
|---|---|
| Results, decisions and scores | `Model.jsx` |
| Edits and the unsaved state | `Plan.jsx` |
| Pages and addresses | `Navigation.jsx` |
| Preferences and dialogs | `Shell.jsx` |
| Saved copies and exports | `Delivery.jsx`, `ClientSummary.jsx` |

See [Report internals](../dev/REPORT-INTERNALS.md) for the build and the data schema.
