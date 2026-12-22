import assert from 'node:assert/strict';
import {test} from 'node:test';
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
