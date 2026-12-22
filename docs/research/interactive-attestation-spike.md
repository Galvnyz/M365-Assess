# Research: attesting to controls that no API can check

Research for issue #875 (December 2026). It decides nothing about shipping: it recommends a design and a first set of questions. The build work is tracked in #1373.

## Summary

- **Reuse the assessor decisions file.** Attestations with an approver, evidence and an expiry shipped in v2.13.0 (#1008). What is missing is something to attest *to*: today only a check that returns Review can be attested, so a control without a check cannot appear at all.
- **Add a small, opt-in set of questions** that appear as findings with status Review. Answering one is the attestation that already exists. No new status, no second file, no new approval screen.
- **Ask after the run, not during it.** The answers need documents and other people. A run is often unattended.
- **An attestation never counts as a pass.** It is reported next to the pass rate, as it is today.
- **22 questions would add a mapping for 15 of the 47 uncovered ISO 27001 Annex A controls and for 23 of the 30 management-system clauses**, of which the tool addresses two today. The first 12 give most of that.

## What exists today

| Need | State |
|---|---|
| Who attested, when, why, with what evidence | In `_Assessment-Decisions.json`: `approvedBy`, `approvedAt`, `justification`, `evidence` |
| Expiry | Required. The report and the log warn 30 days ahead (#1105) |
| Carry an answer to the next run | From the newest saved baseline of the same tenant (#1105) |
| Reopen when the facts change | An attestation holds only while the observed value is exactly the same |
| Bound to one tenant | `tenantId` in the file must match |
| Tamper evidence | The run's provenance file lists a SHA-256 hash of every output, the decisions file included |
| A question for a control without a check | **Missing** |
| The date of the activity itself, such as the day of the penetration test | **Missing.** Only the approval date is recorded |

## Catalogue

### Pure attestation: nothing in the tenant can answer it

Each question names one activity, a time limit and the evidence to refer to. The control references are Secure Controls Framework (SCF) identifiers, the same source that maps the registry, so framework mappings follow from them.

| Proposed ID | Question | Evidence to name | Renew | SCF |
|---|---|---|---|---|
| `ATTEST-POLICY-001` | An information security policy was approved or reviewed in the last 12 months | Document and approval date | 12 months | GOV-02, GOV-03 |
| `ATTEST-RISK-001` | A risk assessment was completed in the last 12 months and has a treatment plan | Risk register | 12 months | RSK-04, RSK-06 |
| `ATTEST-SCOPE-001` | The scope of the security program and the controls that apply are documented (for ISO 27001: the Statement of Applicability) | Document version | 12 months | CPL-01.2, GOV-01 |
| `ATTEST-ROLES-001` | Security responsibilities are assigned to named people | Role list | 12 months | GOV-04, HRS-03 |
| `ATTEST-MGMTREVIEW-001` | Management reviewed the security program in the last 12 months | Meeting record | 12 months | GOV-01.2, GOV-05 |
| `ATTEST-AUDIT-001` | An internal audit was completed in the last 12 months | Audit report | 12 months | CPL-02.1 |
| `ATTEST-VENDOR-001` | Suppliers with access to tenant data were reviewed in the last 12 months | Supplier list with review dates | 12 months | TPM-04.1, TPM-08 |
| `ATTEST-CONTRACT-001` | Contracts with those suppliers cover security and data protection | Contract list | 12 months | TPM-05 |
| `ATTEST-PENTEST-001` | A penetration test was completed in the last 12 months and its findings are tracked | Report reference | 12 months | VPM-07 |
| `ATTEST-IRPLAN-001` | An incident response plan exists and names current contacts | Document version | 12 months | IRO-02, IRO-04 |
| `ATTEST-TRAINING-001` | Everyone with an account completed security awareness training in the last 12 months | Completion report | 12 months | SAT-02 |
| `ATTEST-ROLETRAINING-001` | Administrators completed training for their role | Completion report | 12 months | SAT-03 |
| `ATTEST-ACCEPTABLEUSE-001` | Staff accepted the acceptable use policy | Signed or recorded acceptance | 12 months | HRS-05, HRS-05.1 |
| `ATTEST-SCREENING-001` | Staff are screened before they get access | HR procedure | 12 months | HRS-04 |
| `ATTEST-CLASSIFICATION-001` | A data classification scheme is documented and matches the published labels | Document version | 12 months | DCH-02 |
| `ATTEST-CONTINUITY-001` | A business continuity plan exists and was exercised in the last 12 months | Exercise record | 12 months | BCD-01, BCD-04 |
| `ATTEST-CHANGE-001` | Tenant changes follow a documented change process | A recent change record | 12 months | CHG-01, CHG-02 |
| `ATTEST-BREACH-001` | Breach notification contacts and deadlines are documented | Document version | 12 months | IRO-10, IRO-14 |

### Self-test: an administrator runs a procedure and reports the outcome

| Proposed ID | Procedure | Evidence to name | Renew | SCF |
|---|---|---|---|---|
| `ATTEST-BREAKGLASS-001` | Sign in with each emergency access account and confirm that the alert arrives | Sign-in time and alert reference | 3 months | IAC-15.9, MON-01.4 |
| `ATTEST-RESTORE-001` | Restore a mailbox item, a file and a site from the backup in use | Restore record | 6 months | BCD-11.1 |
| `ATTEST-IRTEST-001` | Exercise the incident response plan with a Microsoft 365 account compromise | Exercise record | 12 months | IRO-06 |
| `ATTEST-LEAVERS-001` | Take three recent leavers and confirm that access ended within the documented time | HR and sign-in records | 3 months | HRS-09, IAC-07.2 |
| `ATTEST-ACCESSREVIEW-001` | Review who holds privileged roles and remove what is not needed | Review record | 3 months | IAC-17 |

### Hybrid: the tool reads one signal and a person judges the rest

These need no new question. The check exists, and what a person adds belongs on that check.

**Checks that always return Review today.** All can be attested already. Automation comes first where a read path exists; attestation covers the gap until then.

| Checks | What the person confirms | Can it be automated? |
|---|---|---|
| `ENTRA-SSPR-003` to `-007` | Self-service password reset scope, methods and notifications | No Graph API |
| `ENTRA-GROUP-007`, `-008` | My Groups access and membership requests | No Graph API |
| `SPO-SWAY-001` | Sway sharing outside the organization | No API |
| `COPILOT-AGENTGOV-001` | Who may publish and share agents | Not with read-only access |
| `PP-ISOLATION-002` | Every tenant on the Power Platform allowlist is trusted | No: trust is a judgment |
| `ENTRA-SECDEFAULT-002` | Conditional Access covers what Security Defaults would | Partly |
| `ENTRA-BREAKGLASS-002` | An alert exists for emergency access sign-ins | Yes, with an Azure reader role |
| `ENTRA-GUEST-004` | Guest invitations go to allowed domains only | Only through an undocumented beta API |
| `PP-CSP-001` | Content security policy for Power Apps | Yes, with an app user in each environment |
| `SPO-SCRIPT-001`, `-002`, `SPO-SHARING-008` | Custom script and sharing by security group | Yes, with SharePoint administrator access |

**Checks that can Pass while the content is wrong.** The tool sees that a policy exists and is on. It cannot see whether it covers the right data.

| Checks | What the person confirms |
|---|---|
| `COMPLIANCE-DLP-001` to `-003`, `COPILOT-DLP-001`, `PP-DLP-001`, `-002` | The policies cover the data types your obligations name |
| `PURVIEW-RETENTION-001` to `-005` | The retention periods match your legal requirements |
| `COMPLIANCE-LABELS-001`, `-002` | The labels match the classification scheme |
| `COMPLIANCE-ALERTPOLICY-001` | Someone reads and acts on the alerts |

An attestation applies only to Review, so these passes cannot carry one. Turning them into Review would lower a correct result. The recommendation is one question per topic instead (`ATTEST-DLPSCOPE-001`, `ATTEST-RETENTIONSCOPE-001`), shown only when the matching check passes. They are left out of the first set because they depend on another check's result, which no finding does today.

## User flow

**Recommendation: after the run, in the report. No prompts during a run.**

| Option | For | Against |
|---|---|---|
| Prompts during `Invoke-M365Assessment` | One step | Blocks unattended runs. The person who runs the tool rarely holds the audit report or the training records. Encourages answering from memory |
| In the report, after the run | Exists today. Answers can be collected over days and reviewed before they count | The answers only take effect when the file is supplied to the next run or the report is saved |
| A separate command | Works without a browser and in scripts | A second place to maintain the same rules |

1. The assessor turns the questions on: `-Section Attestation`, or a toggle in the wizard. Off by default, so existing reports, scores and baselines do not change.
2. Each question appears under **Actions** and **Findings** as a Review item with its evidence hint and renewal period.
3. The assessor opens it, selects **Manual attestation**, and fills in the form that exists today plus the date of the activity.
4. **Download decisions** saves the file. The next run picks it up from the baseline or from `-AssessmentDecisionsPath`.

"Not applicable" and "No" need an answer too. "No" is the honest state of an open question: it stays in Review with a plan item. "Not applicable" is an attestation whose justification says why, which is also how a Statement of Applicability works. A command for filling in answers from a script can follow if someone asks for it.

## Questions and answers on disk

### Questions: shipped with the module

A new file, `controls/attestation-questions.json`:

```json
{
  "schemaVersion": "1.0",
  "questions": [
    {
      "checkId": "ATTEST-PENTEST-001",
      "version": 1,
      "kind": "Pure",
      "setting": "Penetration test",
      "question": "A penetration test was completed in the last 12 months and its findings are tracked.",
      "evidenceHint": "Report title, date and tester",
      "renewMonths": 12,
      "scf": ["VPM-07"]
    }
  ]
}
```

The registry entry carries the framework mappings, like every other check. New checks belong in CheckID upstream; until a release has them, they go in `local-extensions.json`.

### Answers: the decisions file

The finding's observed value holds the question and its version, for example `Question 1: A penetration test was completed in the last 12 months and its findings are tracked.` An attestation holds only while the observed value is unchanged, so **a reworded question reopens every earlier answer**. That gives question versioning without new code.

One addition to the decision record, in schema version 1.2:

| Field | Meaning |
|---|---|
| `activityDate` | The day the activity took place. Required for `ATTEST-*`. It may not be later than `approvedAt`, and `expiresAt` may not be later than `activityDate` plus `renewMonths` |

Without it, someone could attest today to a penetration test from three years ago and get a full year.

### Provenance and replay

| Risk | Handling |
|---|---|
| Answer copied from another tenant | `tenantId` must match. Exists |
| Old answer reused | Expiry, limited by `activityDate`. New |
| Answer to a different question | Exact match on the question text. Exists |
| Two answers to one question | Both are ignored and marked as ambiguous. Exists |
| File changed after the run | Its hash is in `_Assessment-Provenance.json`. Exists |
| File changed before the run | Not detected. The file is a statement, not proof |
| Approver's name made up | Not detected. `approvedBy` is typed text |

**Signing is not recommended for now.** A signature would show which certificate signed the file, not that the statement is true, and it needs a certificate per assessor. An auditor checks the evidence behind the statement either way. If signing is asked for later, a detached signature over the unchanged JSON file can be added without a new format.

## What it adds to framework coverage

A control counts as *mapped* when at least one check refers to it. That is not the same as satisfied, and an attested control must be shown apart from a measured one.

| Framework | Controls | Mapped today | Added by the questions | Mapped with them |
|---|---|---|---|---|
| ISO/IEC 27001:2022, Annex A | 93 | 46 (49%) | 15 | 61 (66%) |
| ISO/IEC 27001:2022, clauses 4 to 10 | 30 | 2 (7%) | 23 | 25 (83%) |
| SOC 2 Trust Services Criteria, with points of focus | 399 | 186 (47%) | 72 | 258 (65%) |
| NIST CSF 2.0 | 134 | 68 (51%) | 33 | 101 (75%) |
| PCI DSS v4.0.1 | 340 | 188 (55%) | 63 | 251 (74%) |
| CMMC 2.0, levels 1 to 3 | 151 | 101 (67%) | 9 | 110 (73%) |

How this was measured: the SCF 2025.4 crosswalk lists the controls each SCF identifier maps to. "Controls" counts the distinct identifiers in the crosswalk column, which is why it differs from the `totalControls` in the framework files. "Mapped today" counts those that `controls/registry.json` refers to (320 checks, December 2026). "Added" counts the ones that the SCF identifiers above bring in, for 22 questions; `ATTEST-BREAKGLASS-001` was left out because its controls are mapped already.

Read these as upper limits:

- SCF maps broadly. One question on policies brings in 44 controls across these frameworks, and an auditor will not accept one statement for all of them. Before the build, each question should keep only the controls it really speaks to.
- The clause figure counts a clause as mapped when any part of it is. Two clauses can be recognized in the registry today, 7.4 and 10.1. The registry stores clause 5.1 and Annex A control 5.1 as the same text, so clauses need their own prefix (for example `C5.1`) before they can be shown. Until then they would be counted as Annex A controls.
- HIPAA, NIST 800-53 and FedRAMP are left out: the registry writes some of their identifiers differently from the crosswalk, so the counts would not be reliable.

The gain is concentrated. Policy, roles, scope, risk, management review and the two supplier questions bring most of it. Breach contacts, restore, leavers and access review add no newly mapped control. They are still worth asking because they test whether a control that is already mapped works in practice.

## Out of scope

| Not to be asked | Why |
|---|---|
| Physical security of datacenters, hardware disposal, Microsoft's own staff screening | Microsoft answers these in its audit reports. The tenant cannot attest for its provider |
| Physical security of the customer's offices | A real control, but unrelated to Microsoft 365. It belongs in a governance tool |
| Anything a check already measures | An attestation must never replace a measurement, or soften a Fail. A Fail that is accepted is an accepted risk |
| "Is the organization compliant with …?" | A legal or audit conclusion, not a fact one person can state |
| Legal judgments, such as whether a processing activity is lawful under the GDPR | Same reason |
| Secrets: passwords, recovery codes, where a sealed envelope is kept | The answer ends up in the report. Ask whether the test was done, not where the secret is |
| Names of screened, trained or disciplined people | Personal data the report does not need. The evidence field should name a document |
| Approval by several people, reminders by mail, file uploads | Needs a service with accounts. Export the results to a governance tool instead |

## Recommendation for the build

1. **First set, 12 questions:** policy, risk, scope, roles, management review, internal audit, supplier review, supplier contracts, penetration test, incident response plan, awareness training, and the emergency access self-test. They bring 11 of the 15 new Annex A controls, 70 of the 72 SOC 2 entries, 31 of the 33 for NIST CSF and 55 of the 63 for PCI DSS.
2. Add `activityDate` (decisions schema 1.2) and the opt-in section.
3. Narrow each question's mappings to the controls it speaks to, with a prefix for ISO 27001 clauses, in CheckID.
4. Report "attested" as its own count on the Compliance page, next to the pass rate and never inside it.
5. Later, if asked for: the remaining questions, the two questions that depend on a policy check, and a command for scripted answers.

## Sources

- `src/M365-Assess/controls/registry.json`, `Common/AssessmentDecisions.ps1`, `Common/Complete-AssessmentArtifacts.ps1`
- [Assessor decisions](../user/ASSESSOR-DECISIONS.md)
- [ISO 27001 and 27002 mapping audit](iso-27001-vs-27002-audit.md), category C
- [Review status audit](review-status-audit.md)
- Secure Controls Framework 2025.4 crosswalk, https://securecontrolsframework.com
