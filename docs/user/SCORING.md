# Scoring Model

## Reading the HTML report

**Briefing** shows two pass rates, and **Scope and scores** adds a third when the tenant has unlicensed checks. All of them use the same number of passing checks. Select a rate to inspect the results behind it.

| Measure | Checks in the total | Example |
|---|---|---|
| Observed pass rate | Pass, Fail and Warning | 2 passes, 1 failure and 1 warning give 2 of 4, or 50%. |
| Pass rate with reviews | The same checks plus Review | Adding 1 manual review gives 2 of 5, or 40%. |
| Pass rate with unlicensed checks | Pass, Fail, Warning and Not licensed | Adding 2 unlicensed checks to the first example gives 2 of 6, or 33%. |

An unavailable rate means there were no eligible checks. Active decisions change which checks need work. The rates still reflect the original results. No rate establishes compliance.

### Licensing and the pass rate

The observed pass rate leaves out checks that need a license the tenant does not have, so it describes security within the current licenses. **Pass rate with unlicensed checks** counts each of those checks as not passed:

```
Pass / (Pass + Fail + Warning + NotLicensed)
```

It is never higher than the observed rate. The difference, shown in percentage points, is how much missing licenses hold the result back. With a 50% observed rate and a 33% rate with unlicensed checks, licensing accounts for 17 points. A new license does not close that gap by itself: the checks still have to pass afterwards. Without any unlicensed or scored checks the third rate is left out, because it would add nothing.

Open **Scope and scores** for quick wins, licensing gaps, pending reviews and the available Microsoft Secure Score history. See [the report guide](REPORT-MIGRATION.md) for how to interpret coverage and priorities.

## Feature use

The **Value Opportunity** page says whether a licensed feature is in use. It is not a score and has no percentage. Each result comes from the check or the collected record that shows the feature is turned on, not from how many of its checks pass. A feature without such evidence is **Not verified** and does not count as unused. See [the report guide](REPORT-MIGRATION.md#see-which-licensed-features-are-in-use).

## Policy enforcement

An enabled policy can still be in simulation. The DLP, retention and automatic sensitivity labeling checks require enforcement mode for a pass. Workload coverage also requires explicit locations on enforcing policies. A DLP coverage warning means only one of the two areas is covered — Exchange or SharePoint/OneDrive. Missing evidence is marked **Unknown** or **Review** in the SOC 2 checklist.

The sign-in risk check requires an enabled block covering both medium and high risk for all users and applications. Separate full-scope policies can cover the two levels. A policy requiring MFA still permits successful sign-ins, so it does not satisfy this block check.

SOC 2 uses Exchange Online evidence for unified audit logging. The alert checks report observed activity and triage in a sample of up to 50 alerts. An empty sample requires review. Verify current alert policy configuration separately.

An enforcement pass describes the policy configuration. It cannot confirm that every user or item is protected. Review exclusions and rule actions before drawing that conclusion. To apply these checks to an older assessment, rerun the relevant collectors. Regenerating HTML alone preserves the original verdicts.

---

## Headline: Strict-Rule Pass%

```
Pass% = Pass / (Pass + Fail + Warning)
```

- Numerator: `Pass`
- Denominator: `Pass + Fail + Warning`
- **Excluded from both**: `Review`, `Info`, `Skipped`, `Unknown`, `NotApplicable`, `NotLicensed`

This is the rule from #802 / [`CHECK-STATUS-MODEL.md`](../reference/CHECK-STATUS-MODEL.md). Every consumer of the score (KPI tiles, section bucket scores, framework totals, XLSX `Pass Rate %`) follows it.

The justification: not-collected results can never inflate or deflate the score. If you couldn't assess a control, the score doesn't pretend it was either passed or failed.

---

## Legacy report tabs

Older HTML reports have six tabs below the headline in the executive summary. The legacy **Security Risk** and **Compliance Readiness** tabs correspond to **Observed pass rate** and **Pass rate with reviews** in the current report.

### 1. Security Risk (default)

Same formula as the headline; included as a tab so consultants always see the strict-rule number even when they've toggled away.

```
Pass / (Pass + Fail + Warning)
```

### 2. Compliance Readiness

Counts only `Pass` findings as ready; `Review` findings remain outstanding in the denominator. Recorded attestations document reviewer judgments and do not increase this score or guarantee audit acceptance. See [Assessment scope](COMPLIANCE.md) for the limits of framework mappings and scores.

```
Pass / (Pass + Fail + Warning + Review)
```

`Skipped`, `Unknown`, `NotApplicable`, `NotLicensed` are still excluded -- you can't be ready for a control you literally cannot assess.

### 3. License-Adjusted

This tab left `NotLicensed` out of the numerator and denominator. The headline already does that, so the tab always showed the same number as Security Risk and was removed (#966). To see what licensing changes, use **Pass rate with unlicensed checks** in the current report.

### 4. Quick Wins (list)

Findings with `status = Fail` AND `effort` of `small` or `low`, sorted by severity (critical → high → medium → low → none → info). Top 8 shown; "more" link deep-links to the filtered findings table.

This is the consultant's "what should we fix first" answer. High-impact, low-effort failures are by definition the highest-leverage remediation.

### 5. Requires Licensing (list)

All `status = NotLicensed` findings. Surfaces controls blocked by missing license SKUs -- candidates for an upgrade discussion. They do not lower the headline score.

### 6. Manual Validation (list)

All `status = Review` findings. These need human verification (audit log review, evidence collection, attestation). Surfacing them as a list makes the consultant's manual-validation work visible up-front rather than buried in the findings table.

---

## Choosing a legacy view

A weighted composite ("60% technical risk + 30% compliance + 10% license adjustment") would feel scientific but would obscure the trade-offs. Different conversations call for different framings:

| Audience | Right view |
|---|---|
| CISO / security architect | Security Risk |
| Compliance / audit lead | Compliance Readiness |
| Account exec / customer success | Requires Licensing, or **Pass rate with unlicensed checks** in the current report |
| MSP technician planning the next sprint | Quick Wins |
| Sales engineer scoping an upgrade | Requires Licensing |
| Auditor preparing fieldwork | Manual Validation |

A single composite would force these conversations to reverse-engineer the weights. Surfacing them as named tabs lets each role pick the framing they care about.

---

## Framework taxonomy strategies (#751, #845)

Each supported framework's expanded panel groups checks by the framework's own native control families/sections — CIS sections, CMMC families, NIST CSF functions, ISO clauses, etc. — rather than by M365-Assess internal domains. Every framework JSON in `src/M365-Assess/controls/frameworks/*.json` either declares a `groupBy` strategy + `groups` map, OR declares `taxonomyDecision: "domain-fallback"` with a documented reason.

The strategy mapping is enumerated in `GROUP_EXTRACTORS` (`src/M365-Assess/assets/report-app.jsx`):

| Strategy | Frameworks using it | controlId shape | Group key |
|---|---|---|---|
| `section-prefix` | CIS M365 v6, CIS Controls v8, PCI DSS v4 | `5.2.2.5` | leading numeric section (`5`) |
| `family-letter-prefix` | CMMC, NIST 800-53 r5, FedRAMP r5 | `AC.L2-3.1.1`, `AC-1` | letter family (`AC`) |
| `dot-prefix` | NIST CSF 2.0 | `ID.AM-1`, `PR.AC-1` | function letters before first dot (`ID`) |
| `iso-clause-prefix` | ISO 27001, ISO 27002 | `A.5.1.1` | leading clause (`A.5`) |
| `hipaa-section` | HIPAA Security Rule | `164.308(a)(1)(ii)(A)` | subsection number (`308`) |
| `soc2-tsc-prefix` | SOC 2 Trust Services Criteria | `CC1.1`, `PI1.2-POF1` | TSC category — longest-match wins (`CC`/`PI` before `P`) |
| `essential-eight-practice` | ASD Essential Eight | `ML1-P3` | practice number (`3`) — maturity level intentionally NOT the grouping |
| `scuba-service` | CISA SCUBA | `MS.AAD.1.1v1` | service prefix (`MS.AAD`) |

### Deliberate fallbacks (no native taxonomy)

| Framework | Reason |
|---|---|
| **MITRE ATT&CK** | Technique IDs (`T1078.004`) don't encode tactics. M365-Assess checks map to 100+ techniques each (semicolon-separated controlIds), and a single technique can serve multiple tactics — any per-check tactic grouping is ambiguous. To enable: ship a technique → tactic lookup table + decide how to handle multi-tactic techniques. |
| **DISA STIG** | Rule IDs (`V-NNNNNN`) are opaque — no product, category, or severity encoded. CAT-I/II/III severity exists in the published XCCDF XML but is not carried per-check in the registry's framework mapping. To enable: extend the registry to carry per-check STIG severity, or maintain a rule-ID → category lookup. |

Both are flagged in their JSON via `taxonomyDecision: "domain-fallback"` + `taxonomyReason`. The Pester regression in `tests/Behavior/Framework-Taxonomy.Tests.ps1` enforces that every framework declares either `groupBy` or `taxonomyDecision: "domain-fallback"` so a future maintainer can't silently drop a taxonomy without an explicit decision.

---

## Where the math lives

- `src/M365-Assess/assets/report/candidate/Model.jsx` calculates the rates in `ReportModel.summarize`. `Briefing.jsx` selects the checks shown when you follow a score.
- `tests/Behavior/Report-Math.Tests.ps1` -- PowerShell-side regression for the strict-rule denominator (#802); lives at the data-layer boundary so the contract stays asserted across language seams.
- [`CHECK-STATUS-MODEL.md`](../reference/CHECK-STATUS-MODEL.md) -- the canonical taxonomy these formulas operate on.

---

## See also

- [`CHECK-STATUS-MODEL.md`](../reference/CHECK-STATUS-MODEL.md) -- the 9-status taxonomy and denominator rules
- [`REPORT-SCHEMA.md`](../dev/REPORT-INTERNALS.md) -- the `findings[]` shape these formulas read
- [`EVIDENCE-MODEL.md`](../dev/EVIDENCE-MODEL.md) -- the structured evidence schema (`Limitations` field can change how you interpret a Manual Validation finding)
