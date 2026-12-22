import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {after, before, test} from 'node:test';
import Ajv from 'ajv';
import addFormats from 'ajv-formats';
import {differences, readReport} from '../../scripts/compare-reports.mjs';
import {withFixtureReport} from '../../scripts/lib/offline-report.mjs';

const legacy = readReport('tests/Fixtures/Report/legacy-report.json');
// The fixture has no collection metadata. Only its top-level version changes.
const expected = {...legacy, schemaVersion: '1.1'};
const expectedBridge = readReport('tests/Fixtures/Report/legacy-bridge.json');
const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'report-parity-'));
const folder = path.join(temp, 'generated');
const file = name => path.join(folder, name);
const ajv = new Ajv({allErrors: true});
addFormats(ajv);
function validate(name, value) {
  const schema = JSON.parse(fs.readFileSync(`src/M365-Assess/schemas/${name}.schema.json`));
  assert.ok(ajv.validate(schema, value), ajv.errorsText());
}

before(() => {
  const run = spawnSync('pwsh', ['-NoProfile', '-File', 'tests/JavaScript/parity/New-ReportFixture.ps1',
    '-OutputDirectory', folder], {encoding: 'utf8'});
  assert.equal(run.status, 0, run.stderr || String(run.error));
});
after(() => fs.rmSync(temp, {recursive: true, force: true}));

test('D01 O04 — preserve the entire PowerShell payload and bridge, including fields outside the schemas', () => {
  const data = readReport(file('report.html'));
  const bridge = readReport(file('bridge.json'));
  validate('report-data', data);
  validate('assessment-bridge', bridge);
  // The fixture keeps a version 1.0 file, which the module reads as 1.1 with no other change.
  validate('assessment-decisions', {...data.assessmentDecisions, schemaVersion:'1.1'});
  assert.equal(legacy.schemaVersion, '1.0');
  assert.equal(data.schemaVersion, '1.1');
  assert.deepEqual(differences(expected, data), []);
  assert.deepEqual(differences(expectedBridge, bridge), []);
  const observations = [...data.findings, ...data.indicators].map(f => [f.checkId, f.status, f.current]);
  assert.deepEqual(bridge.findings.map(f => [f.checkId, f.status, f.currentValue]), observations);
  assert.equal(Object.values(bridge.domainSummary).reduce((n, d) => n + d.total, 0), 10);
});

test('D02 — repeated IDs and settings keep separate observations and occurrence counts', () => {
  const data = readReport(file('repeated.html'));
  assert.deepEqual(data.findings.map(f => [f.checkId, f.setting, f.current, f.status]), [
    ['CA-SAME-001.1', 'Same policy', 'First', 'Pass'],
    ['CA-SAME-001.1', 'Same policy', 'Second', 'Warning'],
  ]);
  const lost = structuredClone(data);
  lost.findings.splice(1);
  assert.match(differences(data, lost).join(), /CA-SAME-001\.1.*missing row/);
  const overwritten = structuredClone(data);
  overwritten.findings[1] = overwritten.findings[0];
  assert.match(differences(data, overwritten).join(), /current changed value/);
});

test('D01 E02 C04 — dropped evidence, duplicate rows, altered types and mapping loss are detected', () => {
  const copy = structuredClone(expected);
  copy.findings.reverse();
  copy.findings.at(-1).frameworks.reverse();
  assert.deepEqual(differences(expected, copy), [], 'Unrelated rows and framework memberships can reorder');
  const mutations = [
    [data => delete data.findings[2].evidence.raw, /CA-FIXTURE-001\.1.*evidence\.raw missing field/],
    [data => data.findings.push(data.findings[0]), /ENTRA-ADMIN-004\.1.*added row/],
    [data => data.findings[2].evidence.confidence = 0, /confidence expected string, got number/],
    [data => data.findings[0].fwMeta['cis-m365-v6'].profiles.pop(), /profiles length/],
    [data => data.findings[0].evidence.raw = null, /raw expected string, got null/],
    [data => data.findings[0].current = 'private sentinel', /current changed value/],
    [data => data.trendData.reverse(), /trendData\[0\].label changed value/],
  ];
  for (const [mutate, reason] of mutations) {
    const data = structuredClone(expected);
    mutate(data);
    const diff = differences(expected, data).join('\n');
    assert.match(diff, reason);
    assert.doesNotMatch(diff, /private sentinel|Account A|sample@example/);
  }
});

test('D03 A05 C01 — decisions change open work only, indicators and multiple mappings do not inflate totals', () => {
  const data = readReport(file('report.html'));
  const rows = data.findings;
  assert.deepEqual(Object.fromEntries(Object.entries(Object.groupBy(rows, f => f.status))
    .map(([k, list]) => [k, list.length])), {
    Pass: 2, Fail: 1, Review: 1, Warning: 1, Info: 1, Skipped: 1, Unknown: 1, NotApplicable: 1, NotLicensed: 1,
  });
  assert.equal(data.collection.unavailableFindings, 3);
  assert.equal(data.collection.incompleteCollectors, 1);
  assert.equal(data.indicators.length, 2);
  assert.equal(Object.values(data.domainStats).reduce((n, d) => n + d.total, 0), 10);
  assert.deepEqual(rows.filter(f => f.actionable).map(f => f.checkId), ['ENTRA-ENTAPP-010.1']);
  assert.deepEqual(rows.filter(f => f.decision?.state === 'Active').map(f => f.status), ['Fail', 'Review']);
  assert.deepEqual(rows[0].fwMeta['cis-m365-v6'].profiles, ['E3', 'E5']);
  assert.equal(rows[0].fwMeta['nist-800-53'].controlId, 'AC-2');
  assert.equal(rows[1].current.split('; ').length, 12);
  assert.equal(rows[1].evidence.raw, '""');
});

test('D04 H01 — empty and repeated input mount offline, trends need explicit opt-in', async () => {
  await withFixtureReport(file('empty.html'), ({document, data}) => {
    assert.equal(data.findings.length, 0);
    assert.equal(document.querySelector('.scoring-view-num')?.textContent, '—');
    assert.equal(document.querySelector('.trend-subtitle'), null);
  });
  await withFixtureReport(file('repeated.html'), ({document, data}) => {
    assert.equal(data.trendOptIn, true);
    assert.match(document.querySelector('.trend-subtitle')?.textContent, /2 snapshots/);
    assert.equal(document.querySelectorAll('[id^="finding-row-"]').length, 2);
  });
});

function assertScore(document, percent) {
  assert.equal(document.querySelector('.scoring-view-num')?.textContent, percent, 'Wrong displayed score');
}

test('B02 B07 S01 — observed 2/4, readiness 2/5, partial collection and separate hunt evidence', async () => {
  await withFixtureReport(file('report.html'), async ({document, waitFor}) => {
    assert.match(document.querySelector('.collection-status')?.textContent, /One source unavailable/);
    assert.match(document.querySelector('#permissions')?.textContent, /Policy\.Read\.All/);
    assert.equal(document.querySelector('.trend-subtitle'), null, 'Stored history is opt-in');
    assert.equal(document.querySelectorAll('[id^="finding-row-"]').length, 10);
    assert.equal(document.querySelectorAll('#compromise-indicators .finding-row').length, 2);
    assert.match(document.querySelector('.indicator-detail')?.textContent, /sample@example\.test/);
    const tab = name => [...document.querySelectorAll('[role="tab"]')].find(b => b.textContent === name);
    assertScore(document, '50%');
    tab('Compliance Readiness').click();
    await waitFor(() => tab('Compliance Readiness').getAttribute('aria-selected') === 'true', 'Score tab did not change');
    assertScore(document, '40%');
    // Negative control for treating a manual review as outside the readiness denominator.
    document.querySelector('.scoring-view-num').textContent = Math.round(100 * 2 / 4) + '%';
    assert.throws(() => assertScore(document, '40%'), /Wrong displayed score/);
  });
});

function checkReference(detail, source) {
  assert.equal(detail.querySelector('a')?.getAttribute('href'), source.url, 'Disconnected reference');
}

test('X03 X05 E01 — a real click opens the selected evidence, source and original reference', async () => {
  await withFixtureReport(file('report.html'), async ({document, waitFor}) => {
    const finding = expected.findings.find(f => f.checkId === 'CA-FIXTURE-001.1');
    const row = document.getElementById('finding-row-CA-FIXTURE-001-1');
    assert.ok(row);
    const opened = () => row.nextElementSibling?.matches('.finding-detail');
    assert.equal(opened(), false);
    row.click();
    await waitFor(opened, 'Finding did not open');
    const detail = row.nextElementSibling;
    assert.equal(detail.querySelector('.value-box.current').textContent, finding.current);
    const provenance = detail.querySelector('.fdd-prov');
    provenance.querySelector('summary').click();
    assert.ok(provenance.open);
    assert.ok(provenance.textContent.includes(finding.evidence.evidenceSource));
    assert.ok(provenance.textContent.includes(finding.evidence.collectionMethod));
    const raw = provenance.querySelector('.finding-evidence-raw');
    raw.querySelector('summary').click();
    assert.ok(raw.open);
    assert.equal(JSON.parse(raw.querySelector('pre').textContent), JSON.parse(finding.evidence.raw));
    checkReference(detail, finding.references[0]);
    detail.querySelector('a').removeAttribute('href');
    assert.throws(() => checkReference(detail, finding.references[0]), /Disconnected reference/);
    row.click();
    await waitFor(() => !opened(), 'Finding did not collapse');
  });
});

test('D01 — comparison command fails closed on drift or invalid input, without running report scripts', () => {
  const cli = (reference, candidate) => spawnSync(process.execPath,
    ['scripts/compare-reports.mjs', reference, candidate], {encoding: 'utf8'});
  const reference = file('report-1.1.json');
  fs.writeFileSync(reference, JSON.stringify(expected));
  const same = cli(reference, file('report.html'));
  assert.equal(same.status, 0, same.stdout + same.stderr);
  assert.equal(JSON.parse(same.stdout).differenceCount, 0);
  const modified = structuredClone(expected);
  delete modified.findings[2].evidence;
  fs.writeFileSync(file('changed.json'), JSON.stringify(modified));
  const drift = cli(reference, file('changed.json'));
  assert.equal(drift.status, 1);
  assert.match(drift.stdout, /CA-FIXTURE-001\.1.*evidence missing field/);
  fs.writeFileSync(file('untrusted.html'), '<script>throw new Error("should never run")</script>' +
    '<script>window.REPORT_DATA = {"schemaVersion":"1.0","findings":[]};</script>');
  assert.deepEqual(readReport(file('untrusted.html')).findings, []);
  const bad = file('bad.html');
  fs.writeFileSync(bad, '<script>window.REPORT_DATA = private-sentinel;</script>');
  const invalid = cli(reference, bad);
  assert.equal(invalid.status, 2);
  assert.doesNotMatch(invalid.stderr, /private-sentinel/);
});

test('B03 X03 — an open priority opens its own finding, and a broken click is detected', async () => {
  await withFixtureReport(file('unreviewed.html'), async ({document, data, waitFor}) => {
    const priority = document.querySelector('button.brief-action');
    const source = data.findings.find(f => f.setting === priority.querySelector('.brief-action-name').textContent);
    assert.equal(source.checkId, 'ENTRA-ADMIN-004.1');
    assert.equal(source.actionable, true);
    assert.equal(data.findings.filter(f => f.actionable).length, 3);
    assertScore(document, '50%');
    const row = document.getElementById('finding-row-ENTRA-ADMIN-004-1');
    const opened = () => row.nextElementSibling?.matches('.finding-detail');
    const checkDestination = () => {
      assert.ok(opened(), 'Priority did not open its finding');
      assert.equal(row.nextElementSibling.querySelector('.value-box.current')?.textContent, source.current);
    };
    priority.addEventListener('click', event => event.stopPropagation(), {once: true});
    priority.click();
    assert.throws(checkDestination, /Priority did not open/);
    priority.click();
    await waitFor(opened, 'Priority did not open its finding');
    checkDestination();
  });
});

test('B03 A05 — flag accepted-risk priorities and reject any new exceptions', async t => {
  await withFixtureReport(file('report.html'), ({document, data}) => {
    const mismatches = [];
    for (const item of document.querySelectorAll('.brief-action-name')) {
      const row = data.findings.find(f => f.setting === item.textContent);
      assert.ok(row, 'Priority must resolve to a finding');
      if (!row.actionable) mismatches.push(row.checkId);
    }
    if (mismatches.length) {
      // This is a known discrepancy in the reference renderer. Remove the exception at P5.
      assert.deepEqual(mismatches, ['ENTRA-ADMIN-004.1']);
      t.diagnostic('B03 gap: legacy Briefing still promotes an accepted risk. Resolve before switching renderers.');
    }
  });
});
