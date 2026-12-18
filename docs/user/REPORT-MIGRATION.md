# Finding your way around the redesigned report

The report title shows **Full** or **Lightweight** when the report can verify its mode. Both contain sensitive assessment data. Open **Export** to see what a saved copy includes.

**Full is the default.** It bundles approved CSV records and available workbook and bridge JSON exports into the HTML. Use it for offline investigation. Keep the file and all working and finalized copies private.

**Lightweight** shows the same findings, scores and controls. Source records and companion files stay separate. Under **Assessment → Source tables**, choose the original CSV to inspect its records locally. Findings and evidence can still identify people or the tenant. Neither mode redacts or encrypts your data.

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com'
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -ReportMode Lightweight
```

In the interactive wizard, toggle **Lightweight report** under Report Options. Compact Report controls the starting view independently. Existing HTML files keep their original interface. See the [legacy walkthrough](REPORT-USER-GUIDE.md) for earlier reports.

Open the HTML in a browser. The report works offline. A link to external guidance, a separate workbook or a source CSV can require another file or network access. Treat all assessment files and copied evidence as sensitive.

## Where did it go?

| In the legacy report | In the redesigned report | What to do there |
|---|---|---|
| Posture, executive summary and What to do first | **Briefing** | Review the leading recommendation, open checks and assessment results. |
| Security Risk, Compliance Readiness and Microsoft Secure Score | **Briefing → Scope and scores** | Inspect the checks behind a rate and the available Secure Score history. |
| Posture tiles, domains and critical exposures | **Briefing → Areas and domains** or **Critical exposure checks** | Follow a count to the checks it represents. |
| Compromise indicators | **Briefing → Review indicators** | Inspect hunt results, event samples and limitations when collected. |
| Remediation Action Plan and roadmap | **Actions → Roadmap** or **List** | Assign work, record tickets and adjust timing. |
| Edit mode, hide and restore | **Actions → Display edits** and **Hidden findings** | Control visibility and restore content. |
| Assessor decisions | **Actions → Decisions** and **Assessment → Decisions** | Review decisions, edit eligible ones in Actions and download them for regeneration. |
| Findings table | **Explore** | Search, filter, sort, choose columns and export matching results. |
| Finding detail and evidence | Open a result in **Explore** | Switch among **Finding**, **Evidence**, **Mappings** and **History**. |
| Compliance Overview and cross-reference matrix | **Compliance** | Choose a framework, inspect its profiles and controls or compare standards. |
| Baseline drift and assessment trend | **Changes** | Review old and new observations, changed decisions and available snapshots. |
| Coverage, errors and missing permissions | **Assessment → Collection** and **Permissions** | Investigate skipped, failed or partial collection and missing permissions. |
| Organization profile, identity KPIs and workload inventory | **Assessment → Tenant overview** | Inspect tenant, licensing, MFA, SSPR, roles and workload details where collected. |
| Appendix and collector tables | **Assessment → Source tables** | Locate original records and export a filtered table. |
| Provenance and run metadata | **Assessment → Run details** | Inspect run details and verify selected files against the original manifest. |
| Save, finalize, downloads and print | **Export** | Choose a working copy, finalized report, brief, CSV or technical print. |

## How Briefing chooses priorities

Briefing uses the first lane with visible open work, starting with **Now**, then **Next**, then **Later**. Moving or hiding a check and recording an active decision can change the list. The underlying observations and scores stay intact. Compromise indicators have a separate investigation section.

**Top priority** shows how many of the lane’s open checks relate to the recommendation. The review button expands the first priority and scrolls to its checks on **Briefing**. If you’ve hidden **First priorities**, it opens the first finding with **Next** available for related checks.

The chart counts visible open checks across all priorities in that lane. Select the total to expand the full list on **Briefing**. Select a colored segment or its label to see only **Failed checks**, **Warnings** or **Manual reviews**. The report scrolls to the matching checks. Select a check to open its finding, with **Evidence** one tab away, or select **Back to chart** to collapse the list. **Open roadmap** shows all visible lanes. **Assessment results** covers the whole assessment.

Related checks across workloads share one priority, such as administrator access, sign-in protection or application permissions and consent. Checks outside a recognized area stay grouped by domain and base check ID. The highest-ranked group supplies the headline.

**First priorities** lists up to three groups. Expand a row to see why it ranks there and which checks it covers. The control below the rows expands all visible open critical checks in the lane, including those in the groups above. Select a check to open its finding. Closing the pane returns you to the expanded list. **Critical exposure checks** is a separate curated list that can include passing and unassessed results at any severity.

**Why this priority?** explains the ranking. The report compares the highest severity in each group. At that severity, a measured failure or warning takes precedence over manual review alone. It then considers, in order, a measured check on the critical exposure list, the number of distinct failed or warning checks, Tier 0 app permissions, and a failure before a warning. Repeated observations of one base check count once. A stable group ID resolves exact ties. The order describes the available evidence and can change with collection coverage. The **Executive brief** download remains an aggregate summary.

## Trace a priority to its evidence

1. Start in **Briefing**. Select **Collection incomplete** or **Coverage unavailable** beside the assessment time to open **Assessment → Collection**. Check the affected collectors, unavailable results and any source exclusions. **Review permissions** shows missing access. An unavailable check cannot establish a pass.
2. Expand a priority or select a chart count to review its checks in **Briefing**. Select an area or a score to open a focused list in **Explore**. **Reset filters** clears search and filters within that set. **Show all findings** leaves the set. Use **Columns** to reveal identifiers or framework mappings and reset sorting.
3. Open a finding. Read the observed and recommended values, impact, rationale and available remediation guidance. Use **Previous** and **Next** to inspect adjacent results. **Copy ticket** prepares text for your tracker. It creates no ticket.
4. Select **Evidence**. For recognized application grants, use **Compare** to see shared and distinct rights or **By app** to inspect each full list. For administrator MFA, related role and registration records require unambiguous matches in available same-run data. **How this check works** describes the collector's design. Only **Recorded details** represents collection metadata supplied with this observation. A missing raw record has no raw-data panel.
5. Follow the source filename and record number to **Assessment → Source tables**. Record numbers identify positions in the original table. Sorting does not renumber them. When prompted, choose the original CSV for local verification. If the run lacks the required identity, headers or hash, consult the preserved assessment folder.
6. Open **Mappings** to inspect related controls. Open **History** to see a verified baseline match, when available. Use browser **Back** to return to the previous view.

**Finding a specific result.** Press **Ctrl+K**, **Command+K** or **/** outside a text field. Use the arrow keys and **Enter** to open a result and **Esc** to dismiss the dialog. Use **Copy link** for a particular occurrence of a repeated check. A local file link depends on the report's location. Share the check ID and record reference with someone opening a different copy.

**Tracing a control.** In **Explore**, the **Control #** column shows one framework and control ID per finding. The additional count includes distinct framework and control pairs. Filter by framework or search for a code to bring it into view. Select the preview to open **Mappings** with that framework and code first. The findings CSV retains the complete control field. Use **Compliance → Export mappings** for individual rows with framework IDs.

## Read scores and changes

- **Security Risk** shows the percentage of Pass results among Pass, Fail and Warning. **Compliance Readiness** adds Review to that denominator. With two passes, one failure, one warning and one review, the rates are 50% and 40%. Empty denominators have no rate. Informational results, unassessed checks and indicators are excluded.
- A valid decision can reduce open work while the measured result and both rates stay unchanged. A hidden result still counts. **Critical exposure checks** is a curated set covering multiple severities and can include passing and unassessed results.
- **Review indicators** is separate from configuration scores. Check collection status and sample limits before drawing conclusions. See [Compromise hunt](COMPROMISE-HUNT.md) for the original outputs.
- In **Compliance**, use **Manage comparison** and **Compare selected** to compare frameworks. A single check can contribute several mapping rows. Profile memberships can overlap. Each framework can cover a different population. Inspect controls and supporting evidence before making any compliance claim.
- **Changes** separates baseline differences from aggregate trends. A named comparison uses `-CompareBaseline`. Automatic comparison uses `-AutoBaseline`. Trend display uses `-IncludeTrend` and requires multiple saved assessments. A trend alone cannot establish what happened to an individual finding. A missing comparison and a comparison with zero changes are different outcomes.

## Plan work and record decisions

**Actions** opens the **Roadmap**. Choose a task title to see the recommended change, verification steps and timing menu. Drag an individual task between **Now**, **Next** and **Later**, or use the menu with the keyboard. Choose **Edit plan** to assign an owner, add a ticket or record a decision. You can also open **Plan or record decision** from a finding.

Each lane starts with six groups. **Show more** adds up to 25 groups to just that lane. Select a lane heading to open its **List**. **Select all matching** and **Export plan CSV** include every matching check in the visible lanes, including groups beyond the first six. Check the selected count before applying bulk changes. Use **All findings** to include results outside the open queue.

**Planning is local.** Add an owner, ticket or notes, then save a working copy before leaving. The report makes no tenant changes. Use **Hidden findings** to restore individual results or **Display edits → Restore all** to undo visibility changes. Hiding is unsuitable for redaction.

For an eligible Fail or Warning, **Accept risk** records the decision against the observed value. **Manual attestation** applies to an eligible Review. Supply approver, justification, evidence reference and UTC approval and expiry times. Check the state again after expiry or a new assessment.

To carry decisions forward, select **Actions → Decisions → Download decisions**. Preserve `_Assessment-Decisions.json` and pass its path with `-AssessmentDecisionsPath` for the same tenant. Review expired, unmatched and changed observations after regeneration. Keep a working copy for assignments and draft notes. See [Assessor decisions](ASSESSOR-DECISIONS.md) for validation rules.

## Choose the right output

| Goal | Control | What to check |
|---|---|---|
| Resume work later | **Export → Save working copy** | Includes assignments, draft notes, decisions, edits and preferences. Reopen the downloaded file to continue. |
| Deliver an interactive copy | **Export → Finalize** | Keeps decisions, visibility and lane changes. Omits planning drafts and personal preferences. Hidden findings, underlying evidence and any embedded source files remain recoverable. |
| Present a short summary | **Export → Executive brief** | A separate aggregate HTML page with coverage warnings. Inspect the downloaded file before sharing. |
| Export findings | **Explore → Export results** or **Export → Filtered CSV** | Includes matching results across pages. **All visible findings CSV** uses the broader visible population. |
| Hand off tasks | **Actions → Export plan CSV** | Check the selected scope and review assignments, tickets and notes. **Export → Roadmap CSV** provides the separate `Assessment-Roadmap.csv` format. |
| Export controls, changes or source rows | **Compliance**, **Changes** or **Assessment → Source tables** | Use the export in the relevant view. Confirm filters, row counts and sensitive fields before sharing. |
| Print or save as PDF | **Export → Technical print** | Choose **Full visible report** or **Filtered results** in Explore. Restore any hidden findings you need to include. Inspect long tables in print preview. |
| Retrieve original files | **Export** or the preserved assessment folder | Original workbook and bridge availability depends on generation mode and successful export. Report edits do not rewrite original files. |

In **Assessment → Run details**, select the original `_Assessment-Provenance.json` and the original files you want to verify. Matching hashes check file contents against the manifest. They cannot establish who authored the manifest. Expect new working and finalized copies to have different bytes. See [Evidence packages](EVIDENCE-PACKAGE.md) before preparing a separate handoff.

## Appearance and generation options

**Appearance and preferences** offers Light, blue-tinted Dark, System and High contrast. **Compact** fits more cards and rows on screen. **Comfortable** increases spacing across all six views. Text size is independent of density. Older Neon and Console selections resolve to Dark. Blocked browser storage can limit preferences to the current session. White label controls branding only.

To regenerate a report, work from a copy of the assessment folder. The standalone generator also writes companion files into that folder even with a custom HTML path. Keep the original assessment, manifest, decision sidecar and working copies intact.

```powershell
./src/M365-Assess/Common/Export-AssessmentReport.ps1 `
    -AssessmentFolder './assessment-copy' `
    -ReportMode Lightweight `
    -OutputPath './assessment-copy/review.html'
```

Omit `-ReportMode` for Full. To roll back on a fresh copy, pass `-ReportMode Legacy` to either command. The previous renderer remains available for one stable release. Check the HTML, workbook and bridge against the original findings and scores. A regenerated file has a new hash.

**Compatibility.** Existing preview scripts using `-CandidateReport` alone continue to produce Lightweight reports. Using it with `-IncludeReportSources` selects Full. Replace those flags when adopting `-ReportMode`. Quick Scan still starts in Explore unless overridden with `-CompactReport:$false`.
