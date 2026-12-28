import assert from 'node:assert/strict';
import {test} from 'node:test';
import {candidate, fixture} from './parity/candidate.mjs';

const item = (id, area, points, maxPoints, more = {}) => ({id, area, title:'Item ' + id, points, maxPoints,
  exposedDevices:null, devices:null, status:'', userImpact:'Low', url:'https://security.microsoft.com/' + id, ...more});
const report = items => ({...fixture(), ...(items && {secureScoreItems:items})});
const all = () => report([
  item('small', 'Devices', 8, 9, {exposedDevices:1, devices:12}),
  item('big', 'Devices', 0, 9, {exposedDevices:12, devices:12}),
  item('done', 'Devices', 4.999999, 5, {exposedDevices:0, devices:12}),
  item('sensor', 'Active Directory', 0, 4, {status:'You have 2 domain controllers.', url:'javascript:alert(1)'}),
  item('odd', 'Active Directory', 0, null, {url:'https://microsoft.com.example.org/x'}),
]);
const rows = (doc, label) => [...doc.querySelectorAll('[role=region][aria-label="' + label + '"] tbody tr')]
  .map(row => [...row.children].map(cell => cell.textContent));

test('lists items by area with the most points to gain first', async t => {
  const {doc, get} = await candidate(t, all(), '#secure-score');
  assert.equal(get('main h1').textContent, 'Secure Score');
  assert.deepEqual(rows(doc, 'Devices items with points to gain'), [
    ['Item big', '9', '0 of 9', '12 of 12', 'Low'], ['Item small', '1', '8 of 9', '1 of 12', 'Low']]);
  assert.deepEqual(rows(doc, 'Devices items with full points').map(row => row[0]), ['Item done']);
  assert.deepEqual(rows(doc, 'Active Directory items with points to gain'), [
    ['Item sensor', '4', '0 of 4', 'You have 2 domain controllers.', 'Low'], ['Item odd', 'Unknown', '0 of Unknown', '—', 'Low']]);
  assert.match(get('main').textContent, /1 of 3 items have full points\. Source: Defender for Endpoint/);
  assert.match(get('main').textContent, /don't count in Findings, the pass rates or the action plan/);
  // Only an address on Microsoft's own sites becomes a link.
  assert.deepEqual([...doc.querySelectorAll('.assess-inventory a')].map(a => a.textContent), ['Item big', 'Item small', 'Item done']);
});

test('is in the Tenant menu, and only when there are items', async t => {
  const {doc} = await candidate(t, all());
  assert.ok(doc.querySelector('[href="#secure-score"]'));
  const without = await candidate(t, report(), '#secure-score');
  assert.equal(without.doc.querySelector('[href="#secure-score"]'), null);
  assert.equal(without.get('main').getAttribute('aria-label'), 'Briefing');
});

test('says that Active Directory was not collected and points to the items (#1404)', async t => {
  const source = (sourceId, fileName, status, rowCount) => ({sourceId, fileName, section:'Hybrid', collector:fileName, status,
    availability:rowCount ? 'Available' : 'Missing', sha256:rowCount ? 'a'.repeat(64) : null, rowCount, headers:['CheckId']});
  const run = (...sources) => ({...all(), adHybrid:{syncEnabled:true, securityFindings:0, highRiskFindings:0, entraOnly:false},
    reportExtras:{schemaVersion:'1.0', run:{}, references:[], sources}});
  const card = async data => {
    const page = await candidate(t, data, '#identity-ad');
    await page.wait(() => page.get('.assess'));
    const heading = [...page.doc.querySelectorAll('h2')].find(h => h.textContent === 'Active Directory security');
    return {...page, card:heading.closest('.card')};
  };
  const missing = await card(run(source('s1', '23-Hybrid-Sync.csv', 'Complete', 1)));
  assert.match(missing.card.textContent, /Not collected in this run/);
  assert.doesNotMatch(missing.card.textContent, /findings/i);
  [...missing.card.querySelectorAll('button')].find(b => b.textContent.includes('(2 items)')).click();
  await missing.wait(() => missing.get('main h1')?.textContent === 'Secure Score');
  const read = await card(run(source('s1', '26-AD-Security.csv', 'Complete', 0)));
  assert.match(read.card.textContent, /findings/i);
  assert.doesNotMatch(read.card.textContent, /Not collected/);
});
