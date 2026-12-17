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
  assert.ok(document.querySelector('.domain-card'), 'Domain detail is missing');
  assert.match(document.body.textContent, /Contoso/);
  const row = document.getElementById('finding-row-ENTRA-SECDEFAULT-001-1');
  assert.ok(row, 'Expected security defaults in the delivered findings table');
  row.click();
  await waitFor(() => row.nextElementSibling?.matches('.finding-detail'), 'Finding did not open');
  assert.equal(row.nextElementSibling.querySelector('.value-box.current')?.textContent, changed.current);
  process.stdout.write(`Rendered and validated ${htmlPath}\n`);
});
