# SharePoint review verification

Use the [operator guide](../user/SHAREPOINT-REVIEW.md) for source prerequisites, sample commands and the expected results for each [milestone scenario](https://github.com/Galvnyz/M365-Assess/issues/1258).

## Evidence and identity

| Artifact | Meaning and safeguards |
| --- | --- |
| `31-SharePoint-Inventory.csv` | Site collection and web identity, data sources, coverage, reported owner, report refresh and activity window. Exclude personal, conflicting and concealed identities from joins. |
| `31b-SharePoint-Review.csv` | Evidence version 2 has a record kind, source, status and ingestion time. Observation time, report generation, source row, scope and next step remain separate when supplied. Empty fields are unknown. Source ordinals are run-local. |
| `_SharePoint-Scan.csv` | Private automatic inspection order, reason and per-site permission-read status. Compare the site GUIDs against inventory and check **NotStarted**, failed and capped sites. |
| `_SharePoint-Review-000002.csv` and later parts | Normalized private overflow from large automatic inspections, outside report and baseline coverage. Verify counts and the Partial notice in the primary table. |
| `_SharePoint-Review.json` | Private baseline schema 1 records site IDs, privilege and audience classes, comparable timestamps, filter fingerprints, route digests and optional hashed owner and policy context. Older baselines without context can still supply grant evidence. |
| `31c-SharePoint-Changes.csv` | Dated changes in grants, group paths, policy and ownership. Site ID and route key link comparable observations. Open each run's original CSVs for private detail. |

Bind to the tenant and site collection before matching webs, libraries, granting scopes and principals. Numeric SharePoint group IDs are local to the collection. Directory references are tenant-bound. Hashed references are private, linkable identifiers. Membership uses direct edges. Unknown account states, conflicting dates, missing pages, unmatched totals and hidden membership prevent a complete roster.

A new or missing grant requires comparable coverage. A membership removal requires the same group grant with newer complete rosters throughout the chain. A caller-limited Graph read or site-sharing export can establish an observed route. It cannot prove absence. Changes in discovery restrictions or owner rosters cannot close permission issues. Operational rows remain separate from framework mappings and control scores.

When Graph omits `isPersonalSite`, verify the HTTPS SharePoint address and the tenant, collection and web IDs against the active tenant and the selected site. Compare a visible inventory address with the returned address. Personal sites, malformed flags and incomplete or conflicting identities must stop before drive or policy reads. Check the reason in `_SharePoint-Scan.csv` to distinguish a site identity failure from a rejected drive list or drive ID.

## Offline checks

Use PowerShell 7.6 or later with project dependencies and Chrome. Run from the repository root with fresh output directories.

```powershell
npm run build
npm test
pwsh -NoProfile -File ./tests/JavaScript/spo-fixture.ps1 -Folder ./spo-example
node ./tests/Browser/sharepoint.mjs --folder=./spo-example --channel=chrome
pwsh -NoProfile -File ./tests/JavaScript/spo-scale.ps1 -Folder ./spo-import-scale
node ./tests/Browser/large-report.mjs --channel=chrome --trials=3
```

| Work | Regression checks |
| --- | --- |
| #1263–1265 | `Get-SharePointSecurityConfig.Tests.ps1`, `Build-ReportData.Tests.ps1`, the control registry and Conditional Access tests check missing settings, targeting and separate sharing limits and defaults. |
| #1266–1268 | `Get-SharePointInventory.Tests.ps1`, `Invoke-SharePointReview.Tests.ps1` and `Resolve-SharePointReviewAccess.Tests.ps1` cover inventory, sovereign usage support, ownership and per-identity site reads. Compare delegated and app-only permission previews with a default run. |
| #1269–1271 | `ReportSources.Tests.ps1` and `Import-SharePointReviewEvidence.Tests.ps1` cover bounded files, unsafe fields, stale data, corrupt archives, duplicate, foreign, mixed-workload and unmatched rows. Test both HTML modes, workbooks, bridge JSON, redacted copies, evidence ZIPs and the baseline for private markers. |
| #1272–1273 | `SharePointReviewBatches.Tests.ps1`, `Select-SharePointReviewSites.Tests.ps1` and `Export-SharePointReviewRows.Tests.ps1` cover ranked reads, batch limits, interrupted scans and private overflow. `Get-SharePointReviewEvidence.Tests.ps1` and `Resolve-SharePointReviewAccess.Tests.ps1` check selected libraries, limits, continuations, interruptions, scope-bound in-memory resume, cycles and hidden membership. Include the picker, bounded automatic selection, URLs and composite IDs. Verify that an unavailable inventory or failed URL lookup cannot broaden the review. Verify no write or content requests. |
| #1275–1278 | `report-spo-evidence.test.mjs`, `report-spo-sharing.test.mjs` and `report-sharepoint.test.mjs` cover routes, policy, membership, intent, ticket export, saved work and expiry. The offline browser test opens four reports, checks pilot filtering and file verification, runs axe and checks narrow, forced-color and print presentations. |
| #1279–1280 | `SharePointReviewBaseline.Tests.ps1` and the two-run sample distinguish narrowing, independent retained grants, changed coverage and stale evidence. Compare domain summaries across the two runs. |

### Synthetic scale check

The fictional 25,001-member import produced 25,000 projected records plus one coverage notice and a Partial result. The input was 5,475,327 bytes and the output was 13,240,359 bytes. Two Windows runs took 12.5 and 16.1 seconds. Peak PowerShell working set was 261.5 and 262.6 MiB, including process overhead. The projected CSV contained neither the private marker nor raw member GUIDs.

F11 used 10,000 findings and, in Full, 100,000 source records. The table shows the highest cold-open measurements in three local trials with Chrome 159. Checks verified all exported rows and zero external requests. These are smoke measurements. Follow [the scale procedure](REPORT-SCALE.md) for release qualification.

| Mode | HTML bytes | Cold open | Cold sampled JS heap | Rows mounted at once |
| --- | ---: | ---: | ---: | --- |
| Lightweight | 10,330,074 | 687 ms | 85.8 MiB | 25 Explore |
| Full | 13,859,782 | 747 ms | 108.9 MiB | 25 Explore and 15 source records |

## Human release check

The synthetic checks cannot validate tenant behavior, license availability or the installed SharePoint Online Management Shell. Follow [ADR 0009](../adr/0009-live-tenant-verification-hard-gate.md) on the proposed release build. A human maintainer must run an authorized assessment with `-AutoBaseline` and report the result.

1. Use `-SharePointSelectSites` to choose a site after inventory. Repeat the same selection with the same account and output folder. Check that `-SharePointSiteUrl` resolves its address to the same site collection and web IDs. Check that `-SharePointInspectSites 5` selects at most five eligible sites by sharing priority. Exercise `-SharePointInspectAll -SharePointBatchSize 2` on an authorized small tenant. Check `_SharePoint-Scan.csv` for one entry per eligible collection and confirm that a recently reported broad grant outranks a public site without known sharing. Verify the same site remains comparable when batch size changes. Record authentication mode, cloud, enabled sources, report mode and limits reached.
2. Compare one inventoried site with the admin center, confirming the current owner role and account state separately. For a channel, compare the actual Teams channel roster.
3. Verify a grant in Manage access, including every group in the chain and any independent direct or link route. Confirm a site policy against a per-site administration view.
4. Verify an intentionally limited read or missing export shows a gap. Reopen one saved task and confirm another path stays visible after removing a membership.
5. Inspect reports, CSVs, workbook, baseline, log warnings and redacted package. Record sanitized outcomes and untested combinations. Keep tenant artifacts private.
