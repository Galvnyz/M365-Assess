# CI/CD and continuous compliance

Run M365 Assess on a schedule, fail the pipeline when the tenant has serious
findings or something regressed, and post a summary to Teams or Slack.

The pieces:

| Piece | What it does |
|---|---|
| `-FailOn` | Turns a run into a pass/fail gate with a documented exit code |
| `-AutoBaseline` | Saves each run and compares it with the previous one (drift) |
| `-AlertWebhook` | Posts the drift and gate summary to a Teams or Slack channel |
| `-AssessmentDecisionsPath` | Accepted risks and attestations, so known exceptions never block |
| [`templates/ci/`](../../templates/ci/) | Copy-paste GitHub Actions and Azure DevOps pipelines |

> Run pipelines from a **private** repository or project. Reports, XLSX and the
> bridge JSON contain the tenant's configuration.

## The gate: `-FailOn`

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -ClientId $appId `
    -CertificatePath ./app.pfx -QuickScan -FailOn High, Regression -NonInteractive
```

`-FailOn` takes one or more of:

| Value | Fails when |
|---|---|
| `Critical`, `High`, `Medium`, `Low` | An unwaived **Fail** or **Warning** finding is at that severity **or worse**. `High` includes Critical. With several severities, the lowest one counts. |
| `Regression` | A check went from **Pass** to **Fail** or **Warning** since the previous baseline. Turns on `-AutoBaseline` when no baseline option is given. A check that works differently since the baseline does not count, see below. |
| `Unknown` | A check at the severity you name (any severity when you name none) could not be read. |

The gate cannot vouch for a check that could not be read. It always says how many
there are at your threshold, in the console and in `_Gate-Result.json`. Two things
decide whether they block:

- A check that **passed in the previous baseline and can no longer be read** always
  blocks, with exit code `1`. This is how a lost permission shows. It needs a baseline,
  so add `-AutoBaseline` or `Regression`.
- Other checks that could not be read block only with `Unknown`. Some checks can never
  be read with app-only sign-in, so expect them in the list. `-FailOn High, Unknown`
  is strict, `-FailOn High` is not.

What never blocks:

- Findings with an **active assessor decision** (accepted risk, manual
  attestation) from `-AssessmentDecisionsPath` or, with `-AutoBaseline`, from this
  tenant's newest saved baseline. They are counted as waived. Add
  `-SkipSavedDecisions` to gate only on the file you pass. See
  [Assessor decisions](ASSESSOR-DECISIONS.md).
- **Review**, **Info**, **NotLicensed** and **NotApplicable** rows.
  Review means "a person has to look", which a pipeline cannot do.
- A first run with no previous baseline: the Regression gate passes and says so.
- After an update of M365 Assess, a check that works differently in the new version.
  Its result can change while the tenant stays the same, so it is not a regression.
  The gate names these checks once. Look at them, because they do not pass.

### Exit codes

| Code | Meaning |
|---|---|
| `0` | Gate passed |
| `1` | Run failure: the run threw or stopped early, no bridge JSON was produced, or a collector failed or was skipped with an error (for example a service that did not connect). Also when a check that passed before can no longer be read, or with `Unknown` when any check could not be read (`outcome` is then `ChecksNotRead`). The gate cannot vouch for checks it did not collect. |
| `2` | Unwaived findings at or above the severity threshold |
| `3` | Regressions since the previous baseline |

When findings and regressions both fail, the code is `2`; `_Gate-Result.json`
lists everything either way. A failed collector or a check that could not be read
reports `1` only when nothing else already failed the gate.

The process exits with the code under `-NonInteractive` or in any
non-interactive host (a pipeline agent, a scheduled task). In an interactive
session the run does not close your shell; it returns the gate result instead:

```powershell
$gate = Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -FailOn High
$gate.exitCode; $gate.blockingFindings
```

Run the assessment with `pwsh -File <script>.ps1` when the pipeline needs the
exact code. Under `pwsh -Command` (which is how a GitHub Actions `shell: pwsh`
step runs) a non-zero exit from a script surfaces as `1`, so `2` and `3` cannot
be told apart. Both templates use `-File`.

### `_Gate-Result.json`

Written to the assessment folder before outputs are sealed, so it is part of
the provenance hashes.

```json
{
  "schemaVersion": "1.0",
  "failOn": ["High", "Regression"],
  "severityThreshold": "high",
  "outcome": "FindingsOverThreshold",
  "exitCode": 2,
  "counts": { "blocking": 4, "waived": 1, "regressed": 0, "regressedWaived": 0, "failedCollectors": 0, "notRead": 1, "assuranceLost": 0 },
  "blockingFindings": [ { "checkId": "ENTRA-ADMIN-004.1", "severity": "critical", "status": "Fail" } ],
  "regressions": [],
  "notReadFindings": [ { "checkId": "PURVIEW-RETENTION-001.1", "severity": "high" } ],
  "assuranceLost": [],
  "failedCollectors": [],
  "baseline": { "evaluated": true, "label": "auto_2026-12-16T06-00-12" },
  "notes": [ "1 check(s) at high or worse could not be read, so the gate says nothing about them. See notReadFindings. Add Unknown to -FailOn to fail on them." ]
}
```

### Severity gate or regression gate?

They answer different questions:

- A **severity** gate is persistent. It stays red until every High finding is
  fixed or has an accepted-risk decision. Good once a tenant is clean.
- A **regression** gate is change detection. It compares with the **previous
  run**, so a regression fails that run, and the next run compares with the
  regressed state and passes. The alert is the signal; the red run is the
  record. Good for a tenant that still has open findings.

Most tenants start with `-FailOn Regression` (plus `Critical` once there are no
Critical findings left), then tighten to `High`.

## Drift alerts: `-AlertWebhook`

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -AutoBaseline `
    -AlertWebhook $env:M365_ALERT_WEBHOOK
```

The post says how many checks regressed since the last run, lists up to ten
of them, gives the gate verdict when `-FailOn` is set, and links the pipeline
run on GitHub Actions or Azure DevOps.

| Parameter | Values |
|---|---|
| `-AlertWebhookType` | `Auto` (default, from the URL host), `Teams`, `Slack`, `Generic` |
| `-AlertOn` | `Change` (default: only when something regressed or the gate failed), `Always` |

**Teams.** Microsoft is retiring Office 365 connector webhooks. Create the
webhook with **Workflows** instead: in the channel, choose *Workflows* >
*Post to a channel when a webhook request is received*, and copy the URL. The
alert is an Adaptive Card, which both Workflows and the older connector
webhooks accept.

**Slack.** Create an incoming webhook for the channel (Slack app >
*Incoming Webhooks*). The alert uses Block Kit with a text fallback.

**Generic.** Any HTTPS endpoint that accepts JSON receives
`{ source, title, facts, counts, regressed, runUrl }`.

The webhook URL is a credential: keep it in a pipeline secret. It is never
written to the log, and a failed post is a warning that never changes the
exit code.

**Email.** Not built in: sending mail from the tool would need a write
permission (`Mail.Send`) on a read-only app registration. Use the pipeline's
own failure notifications, or a Teams Workflow that forwards the card to email.

## Pipeline templates

| Template | Copy to |
|---|---|
| [`templates/ci/github-actions.yml`](../../templates/ci/github-actions.yml) | `.github/workflows/m365-assess.yml` |
| [`templates/ci/azure-pipelines.yml`](../../templates/ci/azure-pipelines.yml) | A new pipeline in Azure DevOps |

Both run a **QuickScan daily** (Monday to Saturday) and a **full assessment on
Sunday**, upload the HTML, XLSX, bridge JSON, gate result and log as build
artifacts, and keep each mode's baseline separate.

### 1. App registration with a certificate

Follow [Authentication](AUTHENTICATION.md#certificate-based-app-only) to create
the app registration, grant consent, and export the certificate as a `.pfx`.
On Linux runners use the `.pfx` file (`-CertificatePath`); the Windows
certificate store is not available.

### 2a. GitHub Actions

1. Base64-encode the certificate:
   `[Convert]::ToBase64String([IO.File]::ReadAllBytes('app.pfx')) | Set-Clipboard`
2. Add repository secrets: `M365_TENANT_ID`, `M365_CLIENT_ID`,
   `M365_CERT_BASE64`, and optionally `M365_CERT_PASSWORD`,
   `M365_ALERT_WEBHOOK`, `M365_DECISIONS_JSON` (the contents of your assessor
   decisions file).
3. Copy the template to `.github/workflows/m365-assess.yml`. Adjust
   `FAIL_ON_SEVERITY` and `FAIL_ON_REGRESSION` at the top.
4. Run it once by hand (*Actions* > *M365 Assess* > *Run workflow*). The first
   run saves the baseline; drift starts with the second.

Baselines live in the Actions cache and are saved even when the gate fails, so
each run compares with the one before it. GitHub evicts cache entries unused
for 7 days, which a daily schedule never hits.

### 2b. Azure DevOps

1. *Pipelines* > *Library*: upload the `.pfx` as the secure file
   `m365-assess.pfx`, and create the variable group `m365-assess` with
   `M365_TENANT_ID`, `M365_CLIENT_ID`, and optionally `M365_CERT_PASSWORD` and
   `M365_ALERT_WEBHOOK` as secrets.
2. Create a pipeline from `templates/ci/azure-pipelines.yml` and authorise the
   variable group and secure file on first run.

`Cache@2` only saves from a successful job, so the template runs the assessment
in a child process, records the exit code, and fails the pipeline from a
separate *Enforce gate* job. The baseline is saved either way.

## Troubleshooting

| Symptom | Cause |
|---|---|
| Exit `1` every run, `failedCollectors` lists one collector | That collector's service did not connect or lacks a permission. Check the log and [Permissions](../reference/PERMISSIONS.md). |
| Regression never fires | No previous baseline was restored. Check the cache restore step, and that daily and weekly runs use their own cache keys. |
| A known exception keeps failing the gate | Record it as an accepted risk and pass the decisions file. An accepted risk whose evidence changed stops waiving. |
| Teams returns HTTP 400 | The URL is not a Workflows "when a webhook request is received" trigger, or the flow's *Post card* step expects a different shape. |
