// Validate the delivered HTML, including its inline assets, without network I/O.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import Ajv from 'ajv';
import addFormats from 'ajv-formats';
import {withFixtureReport} from './lib/offline-report.mjs';

const [htmlPath, expectedCount, expectedSnapshots] = process.argv.slice(2);
await withFixtureReport(htmlPath, async ({document, data, waitFor}) => {
  const ajv = new Ajv({allErrors: true});
  addFormats(ajv);
  const validate = ajv.compile(JSON.parse(fs.readFileSync(new URL('../src/M365-Assess/schemas/report-data.schema.json', import.meta.url))));
  assert.ok(validate(data), JSON.stringify(validate.errors));
  assert.equal(data.findings.length, Number(expectedCount));
  assert.equal(data.xlsxFileName, '_Compliance-Matrix_contoso.xlsx');
  assert.equal(data.tenant[0].TenantId, '11111111-1111-1111-1111-111111111111');
  assert.equal(data.trendOptIn, true);
  const snapshots = Number(expectedSnapshots);
  assert.equal(data.trendData?.length ?? 0, snapshots > 1 ? snapshots : 0);
  const changed = data.findings.find(finding => finding.checkId === 'ENTRA-SECDEFAULT-001.1');
  assert.equal(changed.status, snapshots === 1 ? 'Pass' : 'Fail');
  assert.match(document.body.textContent, /Contoso/);
  assert.equal(data.reportExtras.run.includeReportSources, true);
  assert.ok(data.reportExtras.sources.some(s => s.rows?.length));
  assert.equal(document.querySelector('.report-context .report-title').textContent, 'Microsoft 365 security assessment');
  assert.equal(document.querySelector('.report-context .report-sensitivity')?.textContent.trim(), 'Contains sensitive assessment data');
  assert.equal(document.querySelector('.private-warning'), null);
  assert.match(document.querySelector('.report-footer').textContent, /Source records embedded/);
  // Both offline runs use the public default with no report switches.
  const now = data.findings.filter(r => r.lane === 'now' && ['Fail','Warning','Review'].includes(r.status));
  const chart = document.querySelector('.brief-ring');
  assert.ok(chart && now.length, 'Expected an interactive chart on the default Briefing');
  assert.equal(Number(chart.querySelector('strong').textContent), now.length);
  chart.click();
  await waitFor(() => document.querySelector('#brief-work-list .brief-evidence'), 'Chart did not expand');
  assert.equal(document.querySelector('nav [aria-current]').textContent, 'Briefing');
  const shown = [...document.querySelectorAll('#brief-work-list .brief-evidence button')];
  assert.equal(shown.length, Math.min(now.length,25));
  document.querySelector('#brief-work-list .brief-heading button').click();
  assert.equal(document.activeElement, chart);
  document.querySelector('.shell-tools .btn.primary').click();
  // Both HTML copies must say that a Full report carries its source records.
  const warnings = () => [...document.querySelectorAll('.delivery .export-tag')].filter(el => /^Private · .*source records/.test(el.textContent));
  await waitFor(() => warnings().length === 2, 'Missing Full report warnings in Export');
  document.querySelector('dialog .dialog-close').click();
  await waitFor(() => !document.querySelector('dialog'), 'Export did not close');
  const explore = document.querySelector('nav a[href="#explore"]');
  assert.ok(explore, 'Missing Explore navigation');
  explore.click();
  const search = () => document.querySelector('input[aria-label="Filter findings"]');
  await waitFor(search, 'Explore did not open');
  const w = document.defaultView;
  Object.getOwnPropertyDescriptor(w.HTMLInputElement.prototype, 'value').set.call(search(), changed.checkId);
  search().dispatchEvent(new w.Event('input', {bubbles: true}));
  await waitFor(() => document.querySelector('.ex-results tr[aria-current=true]')?.textContent.includes(changed.checkId),
    'Expected security defaults in the delivered findings table');
  const row = document.querySelector('.ex-results tr[aria-current=true]');
  assert.equal(row.querySelector('[data-col="domain"]').textContent, changed.domain);
  row.querySelector('[data-col="finding"] button').click();
  await waitFor(() => document.querySelector('dialog .ex-pairs'), 'Finding did not open');
  const current = [...document.querySelectorAll('dialog dt')].find(dt => dt.textContent === 'Current');
  assert.equal(current?.nextElementSibling.textContent, changed.current);
  process.stdout.write(`Rendered and validated ${htmlPath}\n`);
});
