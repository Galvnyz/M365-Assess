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
  assert.deepEqual(rows(doc, 'Device items with points to gain'), [
    ['Item big', '9', '0 of 9', '12 of 12', 'Low'], ['Item small', '1', '8 of 9', '1 of 12', 'Low']]);
  assert.deepEqual(rows(doc, 'Device items with full points').map(row => row[0]), ['Item done']);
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

const answer = (agreement, more = {}) => ({source:'Secure Score', item:'exo_x', title:'Ensure auditing is on', answer:'open', points:0, maxPoints:3,
  status:'Auditing is off', agreement, reason:'', url:'https://security.microsoft.com/securescore', ...more});
const withAnswers = (...answers) => {
  const data = report();
  const template = data.findings[0];
  data.findings = answers.map(([setting, status, microsoft], i) => ({...template, checkId:'EXO-TEST-00' + (i + 1) + '.1', setting, status, microsoft}));
  return data;
};

test("shows Microsoft's answer in a finding when it differs, with the reason when it is known (#1458)", async t => {
  const data = withAnswers(['Audit one', 'Pass', answer('differs')], ['Audit two', 'Pass', answer('known', {reason:'It is not reliable.'})],
    ['Audit three', 'Pass', answer('same', {answer:'done', points:3})], ['Audit four', 'Review', answer('none', {url:'javascript:alert(1)'})], ['Audit five', 'Pass', undefined]);
  const page = await candidate(t, data, '#explore');
  const open = async name => {
    [...page.doc.querySelectorAll('.ex-results tbody button')].find(b => b.textContent === name).click();
    await page.wait(() => page.get('dialog h2')?.textContent === name);
    return page.get('dialog .ex-detail').textContent;
  };
  assert.equal(page.doc.querySelectorAll('.ex-results tbody small').length > 0 &&
    [...page.doc.querySelectorAll('.ex-results tbody small')].filter(s => s.textContent === 'Microsoft gives a different answer').length, 1);
  assert.match(await open('Audit one'), /Microsoft gives a different answerEnsure auditing is onAuditing is off · 0 of 3 points/);
  assert.equal(page.get('dialog .ex-note a').getAttribute('href'), 'https://security.microsoft.com/securescore');
  assert.match(await open('Audit two'), /Why Microsoft gives a different answer.*It is not reliable\./);
  assert.doesNotMatch(await open('Audit three'), /Microsoft/);
  [...page.doc.querySelectorAll('dialog .tabs button')].find(b => b.textContent === 'Evidence').click();
  await page.wait(() => /Microsoft Secure Score/.test(page.get('dialog').textContent));
  assert.match(page.get('dialog').textContent, /Ensure auditing is on: Auditing is off · 3 of 3 points/);
  assert.match(await open('Audit four'), /What Microsoft says.*It does not decide this check/);
  assert.equal(page.doc.querySelector('dialog .ex-note a'), null);
  assert.doesNotMatch(await open('Audit five'), /Microsoft/);
});

test('lists the different answers on the Secure Score page, also without other items (#1458)', async t => {
  const page = await candidate(t, withAnswers(['Audit one', 'Pass', answer('differs')], ['Audit two', 'Fail', answer('known', {reason:'Why'})]), '#secure-score');
  assert.equal(page.get('main h1').textContent, 'Secure Score');
  assert.deepEqual(rows(page.doc, 'Settings with different answers'), [['Audit one', 'Pass', 'Auditing is off · 0 of 3 points', 'Ensure auditing is on']]);
  [...page.doc.querySelectorAll('.assess-inventory tbody button')][0].click();
  await page.wait(() => page.get('dialog h2')?.textContent === 'Audit one');
  const agreed = await candidate(t, withAnswers(['Audit one', 'Pass', answer('same')]), '#secure-score');
  assert.equal(agreed.doc.querySelector('[href="#secure-score"]'), null);
});
