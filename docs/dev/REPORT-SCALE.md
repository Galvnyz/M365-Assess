# Candidate report scale and export checks

These are development checks for [F11, O10 and O11](../plans/report-redesign-parity.md). They use public fixtures and generate inputs locally. Report content and edited working copies are never read from an assessment directory.

## Reproduce

From the repository root with dependencies installed and a trusted local module, run the checks below. The existing browser suite needs Playwright Chromium. The larger benchmark accepts the installed Chrome channel or Playwright Chromium when the channel is omitted.

```powershell
npm run build
git diff --exit-code -- src/M365-Assess/assets
Invoke-Pester -Path ./tests/Common/RemediationParity.Tests.ps1, ./tests/Common/Export-M365Remediation.Tests.ps1
node tests/Browser/report.mjs --browser=chromium --candidate --strict --trials=20
node tests/Browser/large-report.mjs --channel=chrome --trials=20
```

The large test defaults to one trial. It generates two self-contained HTML files in sequence. The standard file includes a source catalog and the full synthetic file also includes 100,000 source rows. Both contain 10,000 observations with repeated check IDs, long Unicode names, many-to-many mappings and multiple trend snapshots. Binary workbook and bridge attachment sizes are outside this fixture.

Each trial opens a new offline browser context, measures the first load and then loads the report again in the same context. This measures a cold browser context and a warm page load. The browser process and operating system caches can remain warm. The script emits JSON lines containing all samples and nearest-rank 95th percentiles. It fails on unexpected requests or errors, excess rendered rows, missing finding identities or dropped source records. It exercises print media, with print completeness covered separately by O07.

To check packaged assets without publishing a module, use a fresh temporary directory.

```powershell
$stage = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N')))
$package = Compress-PSResource -Path ./src/M365-Assess -DestinationPath $stage.FullName -PassThru
$module = Join-Path $stage.FullName 'module'
[IO.Compression.ZipFile]::ExtractToDirectory($package.FullName, $module)
Test-ModuleManifest -Path (Join-Path $module 'M365-Assess.psd1')
node tests/Browser/large-report.mjs --channel=chrome --module $module
```

## Baseline measurements

The measurements below used the candidate renderer at `231eb5b` on Windows with a Ryzen 9 7900X, Node 24.20.0, PowerShell 7.7.0, Playwright 1.66.0 and a 1280 × 850 viewport. The reference run used Chromium 160.0.8195.19 and the scale run used Chrome 159.0.8154.107. Each row represents 20 cold or 20 warm samples. Recheck on the same hardware and browser after changes. Investigate regressions above 20% against this baseline.

| Scenario | Open p95 (ms) | Search p95 (ms) | Drawer p95 (ms) | Filter p95 (ms) | Findings export p95 (ms) | Source export p95 (ms) | Sampled JS heap p95 (MB) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Reference, cold | 94 | 10 | 24 | — | — | — | — |
| Reference, warm | 35 | 9 | 15 | — | — | — | — |
| Standard F11, cold | 521 | 63 | 81 | 29 | 162 | — | 82.6 |
| Standard F11, warm | 316 | 41 | 69 | 27 | 178 | — | 108.4 |
| Full F11, cold | 713 | 69 | 101 | 27 | 169 | 204 | 118.6 |
| Full F11, warm | 433 | 50 | 98 | 30 | 210 | 217 | 169.0 |

Opening measures navigation to a usable shell. F11 also waits two animation frames. Its search measurement includes opening the search dialog. Reference search starts with that dialog open. F11 samples the used JavaScript heap after loading, opening details and downloading each CSV. The table shows the p95 of each load's highest sample. The largest individual sample was 169,139,035 bytes. This excludes browser process memory and may miss brief allocation spikes.

| Artifact | Bytes |
| --- | ---: |
| Candidate JavaScript including React and appearance | 367,240 |
| Reference HTML | 417,049 |
| Standard F11 HTML | 9,904,649 |
| Full F11 HTML | 13,434,357 |
| Findings JSON | 8,112,301 |
| Record references JSON | 1,377,485 |
| Full source rows JSON | 3,529,701 |
| Findings CSV | 1,852,388 |
| Source CSV | 3,429,731 |

Fixture construction took 155 ms for standard and 131 ms for full. Template generation including PowerShell startup took 1,171 ms and 1,619 ms respectively, measured once per mode. These figures exclude collection, workbook generation and packaging.

Explore mounted 25 rows with 610 total document elements. The full table mounted 15 rows. All 80 runs exported 10,000 unique finding settings. Each of the 40 full runs exported all 100,000 source records in order. One further cold and warm pair per mode from the locally packaged 2.15.0 module passed the same assertions with equal payload digests and HTML sizes.

The O10 check compares all four local remediation formats using the same collector CSV, with a candidate working copy containing decisions, hidden findings and a lane override. It verifies stable identifiers, order, populated fields, original sequence and collector file integrity. It does not run the generated issue-creation helper or contact Jira or GitHub.
