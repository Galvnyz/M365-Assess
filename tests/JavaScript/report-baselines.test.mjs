import assert from 'node:assert/strict';
import test from 'node:test';
import {candidate, fixture} from './parity/candidate.mjs';

// Synthetic settings only: nothing here comes from a CIS document.
const headers = ['Benchmark','Profile','Section','Recommendation','Title','Status','CurrentValue','Policies','Reason','SettingId','BaselineCheckId'];
const recommendation = (id, number, status, benchmark = 'Synthetic Windows Benchmark v1', profile = 'L1') =>
  [benchmark, profile, 'Section', number, 'Setting ' + number, status, 'Value', 'Policy', 'Reason ' + number, 'device_test_' + number, id];
const rows = [
  recommendation('INTUNE-BASELINE-001', '1.1', 'Pass'),
  recommendation('INTUNE-BASELINE-001', '1.2', 'Fail'),
  recommendation('INTUNE-BASELINE-001', '1.3', 'Warning'),
  recommendation('INTUNE-BASELINE-001', '1.4', 'Review'),
  recommendation('INTUNE-BASELINE-006', '2.1', 'Review', 'Synthetic Edge Benchmark v1'),
];
const check = (number, status, evidence) => ({checkId:'INTUNE-BASELINE-' + number + '.1', setting:'Baseline ' + number, status, severity:'medium',
  domain:'Devices', section:'Intune', category:'Device Baselines', current:'', recommended:'', frameworks:['cis-controls-v8'], fwMeta:{'cis-controls-v8':{controlId:'4.1'}},
  // The report data wraps the collector's JSON text in JSON once more.
  evidence:evidence && {raw:JSON.stringify(JSON.stringify(evidence))}});
function report({sources = true, findings} = {}) {
  const data = fixture();
  data.findings = findings || [
    check('001', 'Fail', {Benchmark:'Synthetic Windows Benchmark v1', Profile:'L1', Passed:1, OtherValue:1, Disagree:1, NotConfirmed:1, Total:4}),
    check('006', 'Review', {Benchmark:'Synthetic Edge Benchmark v1', Profile:'L1', Passed:0, OtherValue:0, Disagree:0, NotConfirmed:1, Total:1}),
  ];
  data.reportExtras = {schemaVersion:'1.0', run:{includeReportSources:sources}, references:[], sources:[{
    sourceId:'s1', fileName:'15o-Intune-Baseline-Detail.csv', headers, rowCount:rows.length, availability:'Available', section:'Intune',
    collector:'Device baseline recommendations', status:'Complete', sha256:'a'.repeat(64), ...(sources ? {rows} : {}),
  }]};
  return data;
}
const listed = doc => [...doc.querySelectorAll('.inv-table tbody tr:not(.inv-detail) td:first-child')].map(cell => cell.textContent);

async function open(t, data) {
  const page = await candidate(t, data, '#compliance');
  page.button('Device baselines').click();
  await page.wait(() => page.get('.cmp-benchmark'));
  const named = label => [...page.doc.querySelectorAll('.cmp-list button')].find(b => b.getAttribute('aria-label') === label);
  return {...page, named};
}

test('B01 · device baselines show a score for each benchmark profile that ran', async t => {
  const {doc, get} = await open(t, report());
  assert.deepEqual([...doc.querySelectorAll('.cmp-benchmark')].map(h => h.textContent),
    ['Windows 11Synthetic Windows Benchmark v1','Microsoft EdgeSynthetic Edge Benchmark v1']);
  assert.match(get('.cmp-list .cmp-rate').textContent, /^25%1 of 4$/);
  assert.equal(listed(doc).length, rows.length);
});

test('B02 · a count lists its settings, and a wrong value and a conflict both count as to fix', async t => {
  const {doc, wait, named, button} = await open(t, report());
  named('Windows 11 Level 1 · 2 to fix').click();
  await wait(() => listed(doc).length === 2);
  assert.deepEqual(listed(doc), ['1.2','1.3']);
  assert.equal(doc.activeElement.textContent, 'Windows 11 Level 1 · To fix');
  assert.equal(named('Windows 11 Level 1 · 2 to fix').getAttribute('aria-pressed'), 'true');
  named('Windows 11 Level 1 · 1 not confirmed').click();
  await wait(() => listed(doc).join() === '1.4');
  assert.equal(named('Microsoft Edge Level 1 · 0 to fix').disabled, true);
  button('Show all benchmarks').click();
  await wait(() => listed(doc).length === rows.length);
});

test('B03 · a report without the source table keeps the scores and asks for the original file', async t => {
  const {doc, get} = await open(t, report({sources:false}));
  assert.match(get('.cmp-list .cmp-rate').textContent, /^25%/);
  assert.equal(doc.querySelectorAll('.inv-table').length, 0);
  assert.match(get('.inv .card').textContent, /15o-Intune-Baseline-Detail\.csv/);
});

test('B04 · a benchmark that could not be read shows its result instead of a score', async t => {
  const unread = check('001', 'Unknown');
  unread.evidence = {collectionMethod:'', limitations:'Evidence unavailable: Intune configuration policies (403 Forbidden).'};
  const {get, doc} = await open(t, report({findings:[unread]}));
  assert.equal(get('.cmp-nodata').textContent, 'Not collected');
  assert.equal(doc.querySelectorAll('.cmp-list .cmp-count').length, 0);
});

test('B05 · the tab is absent when no device baseline ran', async t => {
  const data = report();
  data.findings = fixture().findings;
  const {doc} = await candidate(t, data, '#compliance');
  assert.equal([...doc.querySelectorAll('.cmp .tabs button')].some(b => /Device baselines/.test(b.textContent)), false);
});

test('B06 · a baseline finding opens its own settings', async t => {
  const {doc, wait, button, get} = await candidate(t, report(), '#check/INTUNE-BASELINE-006.1');
  await wait(() => button('See each setting in this baseline'));
  button('See each setting in this baseline').click();
  await wait(() => get('.cmp-benchmark') && listed(doc).length === 1);
  assert.deepEqual(listed(doc), ['2.1']);
});

test('B07 · a redacted copy leaves the tab and the link out', async t => {
  const data = report();
  data.redacted = {names:0, values:0, steps:0, decisions:0};
  data.findings.forEach(row => { row.evidence = null; });
  const {doc, win, wait, button} = await candidate(t, data, '#compliance');
  assert.equal(button('Device baselines'), undefined);
  win.location.hash = '#check/INTUNE-BASELINE-006.1';
  await wait(() => /Baseline 006/.test(doc.querySelector('main').textContent));
  assert.equal(button('See each setting in this baseline'), undefined);
});
