# OSCAL export

M365 Assess can write its results as an [OSCAL](https://pages.nist.gov/OSCAL/)
**assessment-results** document (OSCAL 1.1.3, JSON), the machine-readable
format FedRAMP and GRC tools import. Control ids are NIST SP 800-53 Rev. 5.

```powershell
# During a run
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -OscalFramework nist-800-53, fedramp

# From a finished assessment folder (no tenant connection, no network)
Export-M365AssessmentOscal -AssessmentFolder ./M365-Assessment/Assessment_20261217_060000_contoso
Export-M365AssessmentOscal -AssessmentFolder $folder -Framework fedramp -AssessmentPlanHref 'https://example.org/ap.json'
```

Output: `_Assessment-OSCAL-<framework>.json` in the assessment folder. During a
run it is written before outputs are sealed, so it is in the provenance hashes.

A small validated example: [`docs/reference/samples/oscal-assessment-results.sample.json`](../reference/samples/oscal-assessment-results.sample.json).

## Frameworks

| `-Framework` | Control ids come from | Catalog |
|---|---|---|
| `nist-800-53` (default) | The registry's NIST SP 800-53 mapping | NIST SP 800-53 Rev. 5 |
| `fedramp` | The registry's FedRAMP mapping (800-53 ids at FedRAMP baselines) | NIST SP 800-53 Rev. 5, for use with a FedRAMP profile |

Registry ids such as `AC-06(05)` become OSCAL catalog ids such as `ac-6.5`.
Mappings that are not 800-53 controls are skipped.

CMMC and NIST SP 800-171 are not exported yet: NIST publishes no OSCAL catalog
for SP 800-171 Rev. 2, which CMMC Level 2 uses, so there are no control ids to
point at.

## How results map

| M365 Assess | OSCAL |
|---|---|
| The tool | `assessment-assets` component and assessment platform; actor of every observation and finding |
| The tenant | A `local-definitions` component (type `service`), the subject of every observation |
| Each check result | One **observation**: method `TEST`, type `finding` for Fail/Warning and `control-objective` otherwise; observed and expected values as relevant evidence; check id, status, severity, mapped controls and any assessor decision as properties (namespace `https://github.com/Galvnyz/M365-Assess/ns/oscal`) |
| Each mapped control | One **finding** targeting the control's assessment objective (`<control>_obj`) |
| Controls with mapped checks | `reviewed-controls` |

A control's finding is:

- **not-satisfied** when any mapped check is Fail or Warning,
- **satisfied** when every determinable mapped check passed,
- **left out** when its checks were only Review, Unknown, NotLicensed,
  NotApplicable, Info or Skipped. Those observations are still in the document.

Assessor decisions (accepted risk, attestation) appear as observation
properties and do not change a control's status. Compromise hunt results
(`IOC-*`) are not control evidence and are not exported.

**Scope.** A satisfied finding means the Microsoft 365 configuration checks
mapped to that control passed. It does not mean the whole control is
implemented; every finding says so in its description.

## The assessment plan

The OSCAL model requires every assessment-results document to reference an
assessment plan (`import-ap`). M365 Assess does not write one. By default
`import-ap` points at a back-matter resource that says this is a placeholder.
Pass `-AssessmentPlanHref` with the URI of your authoritative plan before
submitting the results anywhere.

## Identifiers

UUIDs are name-based (version 5) from the tenant, the run time and the check
id, so exporting the same run twice gives the same document. A new run gives
new UUIDs.

## Validation

The test suite validates generated documents and the published sample against
the NIST OSCAL 1.1.3 assessment-results JSON schema
(`tests/Fixtures/Oscal/`). To check a file yourself:

```powershell
Test-Json -Path ./_Assessment-OSCAL-nist-800-53.json -SchemaFile ./oscal_assessment-results_schema.json
```

The schema is published with each [OSCAL release](https://github.com/usnistgov/OSCAL/releases).
