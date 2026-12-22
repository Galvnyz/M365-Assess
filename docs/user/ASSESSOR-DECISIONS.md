# Assessor decisions

Collected observations and assessor decisions are separate records. An accepted
risk leaves the observed Fail or Warning visible, and a manual attestation leaves
the observed Review visible. Neither increases the observed pass rate. Active
decisions remove matching findings from the actionable queue and remediation
roadmap; the assessor panel and XLSX matrix retain the decision and its evidence.

## Record a decision

1. Open a finding and select **Plan or record decision**.
2. Select **Accept risk** for a Fail or Warning, or **Manual attestation** for a
   Review. Enter the approver, a justification, an evidence reference and an expiry.
   For an accepted risk, also choose [when it should come back](#when-an-accepted-risk-comes-back).
3. Go to **Findings → Actions → Decisions** and select **Download decisions** to save the file
   for later runs. To save a report that contains the decisions, use **Export**.

An attestation records that an assessor reviewed the control; it is not an
automated verification or certification. Unknown, skipped, unlicensed, and
automated Pass/Fail findings cannot receive manual attestations.

Unsaved browser edits do not survive closing the report. Existing XLSX and JSON
files are updated by report regeneration, not by editing the browser report.

In a Legacy report, enable edit mode and use the **Assessor decisions** card above
All findings, then **Export decisions JSON**.

## When an accepted risk comes back

Every accepted risk comes back when it expires or is no longer a Fail or Warning
that matches. What counts as a match is your choice for each risk:

| Keep this risk accepted while | It comes back when | Use it for |
|---|---|---|
| **The value stays exactly the same** (default) | Anything in the observed value changes, even one more account or domain | A specific exception you reviewed, such as one named app |
| **The result does not get worse** | A Warning becomes a Fail | A known gap whose count changes between runs, such as domains without DKIM |

A risk accepted by result can cover accounts or domains nobody has looked at yet.
So it must be renewed within 12 months, and the finding always shows the value from
when it was accepted next to the value now.

When an accepted risk comes back, the finding shows both values. Select **Plan or
record decision**, then **Review and approve again**. The form keeps the earlier
justification, approver and evidence for you to check. There is no one-click
renewal, because the new approval date is a new sign-off.

## Before a decision expires

For 30 days before a decision expires, the run warns on screen and in the
assessment log, with the check and the date. The report labels the finding
**Expires soon** and **Actions → Decisions** counts them. The finding stays out of
the open work until the expiry date. Open it and select **Renew decision** to
record a new approval and expiry.

Use `-DecisionWarningDays 60` for a longer period, or `0` to turn the early
warning off. A run also says when an expired decision has reopened its finding.
Decisions for checks that pass now are left out of both warnings.

## Where decisions show

The **Findings** page labels each decided finding next to its status, and the
**Decision** filter lists them. The finding panel, the findings PDF and the
findings CSV carry the same label:

| Label | Meaning |
|-------|---------|
| Accepted risk | A Fail or Warning someone signed off. It leaves the open work. |
| Attested | A Review someone verified. It leaves the open work. |
| ... · Expires soon | Still applied, but it expires within the warning period. |
| ... · Expired | The expiry date has passed, so the finding is open again. |
| ... · Evidence changed | The value changed, or the result got worse, since the risk was accepted. The finding is open again and the panel shows both values. |
| ... · Matches several checks | More than one result matches, so the decision is not applied. |
| ... · Not in effect yet | The approval date is in the future. |
| ... · Does not apply | The decision type does not fit the current result. |

A decision whose check is not in the report shows as **No matching check** under
**Details → Decisions**.

## Use the file on later runs

```powershell
# Apply a new or changed file:
Invoke-M365Assessment -TenantId '<tenant>' -AutoBaseline -AssessmentDecisionsPath './decisions.json'

# Later runs carry the same decisions over:
Invoke-M365Assessment -TenantId '<tenant>' -AutoBaseline

# Regenerate all report outputs from an existing assessment folder:
& './src/M365-Assess/Common/Export-AssessmentReport.ps1' `
    -AssessmentFolder './assessment' -AssessmentDecisionsPath './decisions.json'
```

Every saved baseline keeps the decisions its run used. With `-AutoBaseline` and no
file, the run uses the decisions from this tenant's newest baseline that has any,
and names that baseline on screen and in the log. It looks only in the `Baselines`
folder of the same output folder. `-SkipSavedDecisions` leaves them out for one run.
To clear them for good, remove the decisions in the report, download the file and
pass it once. Runs without `-AutoBaseline` need the file each time. In the
interactive wizard, choose **Accepted risks and attestations** under Report Options.

The CLI checks that the file exists and matches the schema before connecting, so
a wrong path or malformed file stops the run immediately. After collection it
checks the tenant GUID (from the Tenant section, or the Graph connection when that
section did not run) and copies the sidecar into the assessment folder before
saving baselines. If the tenant does not match, the run continues and writes its
reports without decisions, with a warning in the console and the assessment log;
fix the file and regenerate the reports. Report regeneration also discovers
`_Assessment-Decisions.json` in that folder. Tenant display names are not identity
keys.

Decisions match a base CheckId and exact Setting, not the row's changing numeric
suffix. Ambiguous matches remain inactive. Accepted risk also requires the same
observed value or, when accepted by result, a status no worse than the one accepted.
Expired, future, ineligible, ambiguous, unmatched, or changed-evidence decisions
remain visible for review and cannot suppress actionable work.
Baseline comparisons report decision-only changes as **Modified**, separately
from improved or regressed observations. Expiry is evaluated when reports are
generated or opened; a saved artifact represents its evaluation time.

When a release renames a check or setting, decisions move to the new name when the
file is read. If you already recorded a decision under the new name, that one is
used and the older one shows as unmatched.

The sidecar uses `schemas/assessment-decisions.schema.json`, version 1.1. Version 1.0
files still work and are read as exact-value matches; earlier releases cannot read a
1.1 file. Each decision includes `checkId`, `setting`, `type`, `observedValue`,
`justification`, `approvedBy`, `approvedAt`, `expiresAt`, and `evidence`. An accepted
risk can also have `match` (`ExactValue` or `SameResult`), and `SameResult` needs
`observedStatus` (`Fail` or `Warning`). Timestamps use ISO 8601 with timezone. Evidence is a reference or explanatory text, not an uploaded file.

Collection completeness is shown independently, as a one-line **Collection**
indicator at the top of the HTML report; expand it for every collector's
result. A high observed pass rate does
not compensate for failed collectors, unavailable findings, or pending review.
The Collection Status workbook sheet and JSON collection block preserve those
limitations, even when a failed collector emitted no findings.
