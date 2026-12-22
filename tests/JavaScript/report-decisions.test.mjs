import assert from 'node:assert/strict';
import fs from 'node:fs';
import {test} from 'node:test';
import Ajv from 'ajv';
import addFormats from 'ajv-formats';
import {candidate, fixture} from './parity/candidate.mjs';

const list = '#explore';
const detail = '#check/ENTRA-ADMIN-004.1';
// Findings 0 (Fail) and 2 (Review) carry the fixture's two active decisions.
const states = {
  'Accepted risk':[() => {}, true],
  'Accepted risk · Expired':[d => { d.approvedAt = '2020-01-01T00:00:00Z'; d.expiresAt = '2020-06-01T00:00:00Z'; }, false],
  'Accepted risk · Evidence changed':[d => { d.observedValue = '1 admin(s) without MFA: Account Z'; }, false],
  'Accepted risk · Not in effect yet':[d => { d.approvedAt = '2098-01-01T00:00:00Z'; }, false],
  'Accepted risk · Matches several checks':[(d,data) => { data.findings.push({...data.findings[0],checkId:'ENTRA-ADMIN-004.2'}); }, false],
  'Attested · Does not apply':[d => { d.type = 'ManualAttestation'; }, false],
};
const seeded = change => {
  const data = fixture();
  change(data.assessmentDecisions.decisions[0],data);
  return data;
};

for (const [label,[change,active]] of Object.entries(states)) {
  test('Findings and the detail panel show a decision as "' + label + '" beside the recorded status (#1101)', async t => {
    const page = await candidate(t,seeded(change),list);
    const row = [...page.doc.querySelectorAll('.ex-results tbody tr')].find(tr => /ENTRA-ADMIN-004\.1/.test(tr.textContent));
    const cell = row.querySelector('[data-col=status]');
    assert.equal(cell.querySelector('[data-result]').textContent,'Fail');
    assert.equal(cell.querySelector('.ex-decision').textContent,label);
    assert.equal(row.hasAttribute('data-decided'),active,'Only an active decision mutes the row');

    const panel = await candidate(t,seeded(change),detail);
    await panel.wait(() => panel.get('.ex-decision-note'));
    assert.equal(panel.get('.ex-drawer header [data-result]').textContent,'Fail');
    assert.equal(panel.get('.ex-drawer header .ex-decision').textContent,label);
    const note = panel.get('.ex-decision-note').textContent;
    for (const text of ['Fixture only','Reviewer','Ticket 42','Expires']) assert.ok(note.includes(text),text);
    assert.equal(/open again|not applied|not taken effect|does not apply/.test(note),!active,'An inactive decision says why');
    assert.equal(/Value when accepted.*Account Z.*Value now.*Account A/s.test(note),label.endsWith('Evidence changed'));
  });
}

test('An attested review is labelled and a finding without a decision has no badge (#1101)', async t => {
  const {doc} = await candidate(t,fixture(),list);
  const badges = Object.fromEntries([...doc.querySelectorAll('.ex-results tbody tr')].map(tr =>
    [tr.querySelector('[data-col=finding] button').textContent,tr.querySelector('.ex-decision')?.textContent]));
  assert.equal(badges['Review access'],'Attested');
  assert.equal(badges['Internal app grants'],undefined);
});

test('The badge moves to the finding when the Status column is hidden (#1101)', async t => {
  const {doc,get,wait} = await candidate(t,fixture(),list);
  get('.ex-config summary').click();
  [...doc.querySelectorAll('.ex-option label')].find(el => el.textContent.trim() === 'Status').querySelector('input').click();
  await wait(() => !get('.ex-results [data-col=status]'));
  assert.equal(get('.ex-results [data-col=finding] .ex-decision').textContent,'Accepted risk');
});

test('Search and the Decision filter find findings by decision, and the CSV records it (#1101)', async t => {
  const data = seeded(states['Accepted risk · Expired'][0]);
  const {doc,get,wait,win} = await candidate(t,data,list);
  const names = () => [...doc.querySelectorAll('.ex-results [data-col=finding] .shell-link')].map(el => el.textContent);
  const box = label => [...doc.querySelectorAll('.ex-filterbar label')].find(el => el.textContent.trim() === label).querySelector('input');
  box('Expired').click();
  await wait(() => names().length === 1);
  assert.deepEqual(names(),['Admin MFA Method Strength']);
  box('Expired').click();
  box('Attested').click();
  await wait(() => names()[0] === 'Review access');
  box('Attested').click();
  const search = get('[aria-label="Filter findings"]');
  Object.getOwnPropertyDescriptor(win.HTMLInputElement.prototype,'value').set.call(search,'accepted risk expired');
  search.dispatchEvent(new win.Event('input',{bubbles:true}));
  await wait(() => names().length === 1 && /Admin MFA/.test(names()[0]));

  let saved;
  win.Blob = class { constructor(parts) { saved = parts.join(''); } };
  win.URL.createObjectURL = () => 'blob:test';
  win.URL.revokeObjectURL = () => {};
  win.HTMLAnchorElement.prototype.click = () => {};
  [...doc.querySelectorAll('.ex-toolbar button')].find(b => /^Export/.test(b.textContent)).click();
  assert.match(saved,/"Decision"\r\n.*"Accepted risk · Expired"$/);
});

test('A risk accepted by result survives value changes, returns when worse and must be renewed yearly (#1104)', async t => {
  const data = fixture();
  data.assessmentDecisions = null;
  const {ReportPlan,ReportModel} = await candidate(t,data);
  const form = {approvedBy:'Reviewer',justification:'Test',evidence:'REF-1',match:'SameResult',
    approvedAt:'2026-01-01T00:00:00Z',expiresAt:'2026-12-31T00:00:00Z'};
  const base = ReportModel.create(data);
  const [fail,warning,review] = base.findings;
  const doc = ReportPlan.decide(base,ReportPlan.decide(base,ReportPlan.documentFor(base),fail,form),warning,form);
  const ajv = new Ajv();
  addFormats(ajv);
  const schema = JSON.parse(fs.readFileSync('src/M365-Assess/schemas/assessment-decisions.schema.json'));
  assert.ok(ajv.validate(schema,JSON.parse(JSON.stringify(doc))),ajv.errorsText());
  const states = change => {
    const next = structuredClone(data);
    change(next.findings);
    return [...ReportModel.create(next,{decisions:doc,asOf:'2026-06-01'}).decisions].map(d => d.state);
  };
  assert.deepEqual(states(([a,b]) => { a.current = '9 admin(s) without MFA'; b.current = '1 finding(s)'; }),['Active','Active']);
  assert.deepEqual(states(([a,b]) => { a.status = 'Warning'; b.status = 'Fail'; }),['Active','EvidenceChanged'],'Better holds, worse returns');
  assert.deepEqual(states(([a,b]) => { a.status = 'Pass'; b.status = 'Unknown'; }),['EvidenceChanged','EvidenceChanged']);
  assert.throws(() => ReportPlan.decide(base,doc,fail,{...form,expiresAt:'2027-06-01T00:00:00Z'}),/12 months/);
  assert.equal(ReportPlan.decide(base,doc,fail,{...form,match:'ExactValue',expiresAt:'2029-01-01T00:00:00Z'}).decisions.at(-1).match,'ExactValue');
  assert.equal('match' in ReportPlan.decide(base,doc,review,form).decisions.at(-1),false,'An attestation has no match rule');
  for (const broken of [{observedStatus:undefined},{match:'Always'},{type:'ManualAttestation'},{expiresAt:'2099-01-01T00:00:00Z'}]) {
    const bad = structuredClone(JSON.parse(JSON.stringify(doc)));
    Object.assign(bad.decisions[0],broken);
    assert.notEqual(ReportModel.create(data,{decisions:bad,asOf:'2026-06-01'}).decisions[0].state,'Active');
    assert.throws(() => ReportPlan.validate(bad,base));
  }
});

test('The form offers both rules, and the panel names the rule and what changed since (#1104)', async t => {
  const data = fixture();
  Object.assign(data.assessmentDecisions.decisions[0],{match:'SameResult',observedStatus:'Fail',observedValue:'2 admin(s) without MFA',
    approvedAt:new Date(Date.now() - 86400000).toISOString().slice(0,19) + 'Z',expiresAt:new Date(Date.now() + 200 * 86400000).toISOString().slice(0,19) + 'Z'});
  const {get,doc,button,wait} = await candidate(t,data,detail);
  await wait(() => get('.ex-decision-note'));
  assert.equal(get('.ex-drawer header .ex-decision').textContent,'Accepted risk');
  assert.match(get('.ex-decision-note').textContent,/value has changed.*no worse.*Accepted while.*no worse than Fail.*2 admin\(s\).*3 admin\(s\)/s);
  button('Plan or record decision').click();
  await wait(() => get('.plan-editor'));
  button('Replace decision').click();
  await wait(() => get('[name=match]'));
  assert.deepEqual([...doc.querySelectorAll('[name=match]')].map(el => [el.value,el.checked]),[['ExactValue',false],['SameResult',true]]);
});

test('A check that no longer fails says its accepted risk is not needed (#1104)', async t => {
  const data = seeded((d,input) => { input.findings[0].status = 'Pass'; });
  const {get,wait} = await candidate(t,data,detail);
  await wait(() => get('.ex-decision-note'));
  assert.match(get('.ex-decision-note').textContent,/no longer reports a risk/);
  assert.doesNotMatch(get('.ex-decision-note').textContent,/open again/);
});

// A decision that runs out in the given number of days, whatever today is.
const expiring = (days, warningDays) => {
  const data = seeded(d => { d.expiresAt = new Date(Date.now() + (days - .5) * 86400000).toISOString().slice(0,19) + 'Z'; });
  if (warningDays !== undefined) data.reportExtras = {schemaVersion:'1.0',sources:[],references:[],run:{decisionWarningDays:warningDays}};
  return data;
};

test('A decision that expires in 10 days is marked everywhere it appears and stays applied (#1105)', async t => {
  const page = await candidate(t,expiring(10),list);
  const row = [...page.doc.querySelectorAll('.ex-results tbody tr')].find(tr => /ENTRA-ADMIN-004\.1/.test(tr.textContent));
  assert.equal(row.querySelector('.ex-decision').textContent,'Accepted risk · Expires soon');
  assert.ok(row.hasAttribute('data-decided'),'The finding stays out of open work until the decision lapses');

  const panel = await candidate(t,expiring(10),detail);
  await panel.wait(() => panel.get('.ex-decision-note'));
  assert.match(panel.get('.ex-decision-note').textContent,/expires in 10 days\. Renew it before then/);

  const plan = await candidate(t,expiring(1),'#actions');
  const tab = [...plan.doc.querySelectorAll('.plan-views button')].find(el => /^Decisions/.test(el.textContent));
  assert.equal(tab.textContent,'Decisions (2) · 1 expires soon');
  tab.click();
  await plan.wait(() => plan.get('[role=note]'));
  assert.match(plan.get('.plan-form [role=note]').textContent,/1 decision expires soon,\s+the first in 1 day\. Renew it here/);
});

test('The warning period follows the run, and 0 turns it off (#1105)', async t => {
  for (const [days, warningDays, label] of [[40,undefined,'Accepted risk'],[40,60,'Accepted risk · Expires soon'],[10,0,'Accepted risk']]) {
    const {doc} = await candidate(t,expiring(days,warningDays),list);
    const row = [...doc.querySelectorAll('.ex-results tbody tr')].find(tr => /ENTRA-ADMIN-004\.1/.test(tr.textContent));
    assert.equal(row.querySelector('.ex-decision').textContent,label,days + ' days left, warning at ' + warningDays);
  }
});

test('Renewing asks for a new expiry instead of repeating the old one (#1105)', async t => {
  const {get,button,wait} = await candidate(t,expiring(10),detail);
  await wait(() => get('.ex-decision-note'));
  button('Plan or record decision').click();
  await wait(() => get('.plan-editor'));
  button('Renew decision').click();
  await wait(() => get('[name=expiresAt]'));
  assert.equal(get('[name=expiresAt]').value,'');
  assert.equal(get('[name=justification]').value,'Fixture only');
});
