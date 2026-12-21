// Package only the offline release test's second run. Never run a submitted report.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync, writeFileSync} from 'node:fs';
import {dirname, join} from 'node:path';
import {chromium} from 'playwright';

const sha256 = bytes => createHash('sha256').update(bytes).digest('hex');
const read = name => readFileSync(new URL(name, import.meta.url), 'utf8');

// Fingerprint the reviewed records, independent of CSV line endings and collector order.
// Review all changed fixture values for public use before accepting a new digest.
const sourceDigest = '6b40c26bd7ba27550db95f965be385258bf47bc83deabdb400338e9cd6aaa948';

export function checkSample(data, version, folder) {
  const {run, sources, artifacts, drift} = data.reportExtras;
  assert.match(version, /^\d+\.\d+\.\d+$/);
  assert.equal(run.toolVersion, version);
  assert.equal(run.tenantId, '11111111-1111-1111-1111-111111111111');
  assert.equal(data.tenant.length, 1);
  assert.equal(data.tenant[0].TenantId, run.tenantId);
  assert.equal(data.tenant[0].DefaultDomain, 'contoso.com');
  assert.equal(run.includeReportSources, true);
  assert.equal(data.trendData.length, 2);
  assert.deepEqual(drift.changes.map(c => c.CheckId), ['ENTRA-SECDEFAULT-001.1']);
  const rows = sources.map(({fileName, headers, rows, availability}) => {
    assert.equal(availability, 'Available');
    return [fileName, headers, rows];
  }).sort(([a], [b]) => a < b ? -1 : a > b ? 1 : 0);
  assert.equal(sha256(JSON.stringify(rows)), sourceDigest, 'Review the changed Contoso records before publishing');

  const originals = {bridge: '_Assessment_contoso.json', workbook: '_Compliance-Matrix_contoso.xlsx'};
  assert.deepEqual(artifacts.map(a => a.kind).sort(), Object.keys(originals));
  for (const item of artifacts) {
    assert.equal(item.fileName, originals[item.kind]);
    assert.equal(item.availability, 'Available');
    const bytes = Buffer.from(item.base64, 'base64');
    assert.equal(bytes.length, item.size);
    assert.equal(sha256(bytes), item.sha256.toLowerCase());
    assert.ok(bytes.equals(readFileSync(join(folder, item.fileName))), 'Export differs from the validated original');
  }
}

function wrap(report, version, commit) {
  assert.match(commit, /^[0-9a-f]{40}$/);
  const head = read('m365-sample-head.html');
  const bar = read('m365-sample-bar.html').replaceAll('{{version}}', version);
  const title = '<title>M365 Assess v' + version + ' sample report — Contoso | Galvnyz</title>';
  const html = report
    .replace('<meta charset="UTF-8">', tag => tag + '\n<!-- M365 Assess ' + commit + '\n' + read('../../LICENSE') + '-->\n' + head)
    .replace('<title>Full &#183; contoso — M365 Security Assessment</title>', title)
    .replace('<body>', tag => tag + bar)
    .replaceAll('\r\n', '\n');
  assert.ok(html.includes(title) && html.includes('http-equiv="Content-Security-Policy"'));
  return html;
}

async function smokeTest(html, version) {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage({offline: true});
    page.setDefaultTimeout(10000);
    const errors = [];
    page.on('pageerror', err => errors.push(err.message));
    page.on('requestfailed', request => errors.push(request.url()));
    // Serve these bytes in memory. No website or network access is required.
    const url = 'https://galvnyz.com/tools/m365-assess/sample';
    await page.route(url, route => route.fulfill({body: html, contentType: 'text/html; charset=utf-8'}));
    await page.goto(url);
    await page.locator('.brief-ring strong').waitFor();
    const bar = page.locator('.sample-bar');
    assert.ok((await bar.innerText()).includes('Sample report v' + version));
    assert.match(await bar.innerText(), /Fictional data/);
    assert.ok(await bar.locator('[download="M365-Assess-Contoso.html"]').isVisible());
    assert.equal(await page.locator('.report-sensitivity').innerText(), 'Contains sensitive assessment data');
    await page.goto(url + '#check/CA-LEGACYAUTH-001.1');
    await page.locator('dialog .ex-detail > .ex-pairs').waitFor();
    assert.deepEqual(errors, []);
  } finally {
    await browser.close();
  }
}

if (import.meta.main) {
  const [input, version, commit, output] = process.argv.slice(2);
  const report = readFileSync(input, 'utf8');
  const payload = report.match(/window\.REPORT_DATA = (\{.*?\});\s*<\/script>/s);
  assert.ok(payload, 'Missing inline report data');
  checkSample(JSON.parse(payload[1]), version, dirname(input));
  const html = wrap(report, version, commit);
  await smokeTest(html, version);
  writeFileSync(output, html);
  console.log('Verified public sample:', output, sha256(html));
}
