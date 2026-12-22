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
3. Go to **Actions → Decisions** and select **Download decisions** to save the file
   for later runs. To save a report that contains the decisions, use **Export**.

An attestation records that an assessor reviewed the control; it is not an
automated verification or certification. Unknown, skipped, unlicensed, and
automated Pass/Fail findings cannot receive manual attestations.

Unsaved browser edits do not survive closing the report. Existing XLSX and JSON
files are updated by report regeneration, not by editing the browser report.

In a Legacy report, enable edit mode and use the **Assessor decisions** card above
All findings, then **Export decisions JSON**.

## Where decisions show

The **Findings** page labels each decided finding next to its status, and the
**Decision** filter lists them. The finding panel, the findings PDF and the
findings CSV carry the same label:

| Label | Meaning |
|-------|---------|
| Accepted risk | A Fail or Warning someone signed off. It leaves the open work. |
| Attested | A Review someone verified. It leaves the open work. |
| ... · Expired | The expiry date has passed, so the finding is open again. |
| ... · Evidence changed | The result is no longer the one that was accepted, so the finding is open again. The panel shows both values. |
| ... · Matches several checks | More than one result matches, so the decision is not applied. |
| ... · Not in effect yet | The approval date is in the future. |
| ... · Does not apply | The decision type does not fit the current result. |

A decision whose check is not in the report shows as **No matching check** under
**Details → Decisions**.

## Use the file on later runs

```powershell
Invoke-M365Assessment -TenantId '<tenant>' -AssessmentDecisionsPath './decisions.json'

# Regenerate all report outputs from an existing assessment folder:
& './src/M365-Assess/Common/Export-AssessmentReport.ps1' `
    -AssessmentFolder './assessment' -AssessmentDecisionsPath './decisions.json'
```

The CLI checks that the file exists and matches the schema before connecting, so
a wrong path or malformed file stops the run immediately. After collection it
checks the tenant GUID (from the Tenant section, or the Graph connection when that
section did not run) and copies the sidecar into the assessment folder before
saving baselines. If the tenant does not match, the run continues and writes its
reports without decisions, with a warning in the console and the assessment log;
fix the file and regenerate the reports. Report regeneration also discovers
`_Assessment-Decisions.json` in that folder. Keep the exported file and pass it
explicitly on later assessments. Tenant display names are not identity keys.

Decisions match a base CheckId and exact Setting, not the row's changing numeric
suffix. Ambiguous matches remain inactive. Accepted risk also requires the same
observed value. Expired, future, ineligible, ambiguous, unmatched, or changed-
evidence decisions remain visible for review and cannot suppress actionable work.
Baseline comparisons report decision-only changes as **Modified**, separately
from improved or regressed observations. Expiry is evaluated when reports are
generated or opened; a saved artifact represents its evaluation time.

The sidecar uses `schemas/assessment-decisions.schema.json`, version 1.0. Each
decision includes `checkId`, `setting`, `type`, `observedValue`, `justification`,
`approvedBy`, `approvedAt`, `expiresAt`, and `evidence`. Timestamps use ISO 8601
with timezone. Evidence is a reference or explanatory text, not an uploaded file.

Collection completeness is shown independently, as a one-line **Collection**
indicator at the top of the HTML report; expand it for every collector's
result. A high observed pass rate does
not compensate for failed collectors, unavailable findings, or pending review.
The Collection Status workbook sheet and JSON collection block preserve those
limitations, even when a failed collector emitted no findings.
