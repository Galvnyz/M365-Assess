import assert from 'node:assert/strict';
import {test} from 'node:test';
import {candidate, fixture} from './parity/candidate.mjs';

const reason = 'Access denied reading Fabric tenant settings. The account needs the Fabric administrator role. (403 Forbidden)';
const sample = () => {
  const data = fixture();
  const row = (checkId, setting, status, extra) => ({checkId, setting, status, severity:'critical', domain:'Power BI', section:'PowerBI',
    frameworks:['cis-m365-v6'], fwMeta:{'cis-m365-v6':{controlId:'9.1.9'}}, ...extra});
  data.findings = [
    row('POWERBI-AUTH-001.1','Block ResourceKey Authentication','Unknown',{current:'Not evaluated: could not read Fabric tenant settings',
      evidence:{collectionMethod:'Not collected', permissionRequired:'Fabric administrator role',
        limitations:'Evidence unavailable: Fabric tenant settings (' + reason + ').'}}),
    row('EXO-AUDIT-001.1','Organization auditing','Unknown',{current:'Not evaluated: collection error',
      evidence:{limitations:'Not evaluated: Get-ExoSecurityConfig reported a problem and this check produced no result. First problem: Exchange Online not connected'}}),
    row('COMPLIANCE-DLP-001.1','DLP Policies','Unknown',{current:'1 with unverified enforcement', evidence:{collectionMethod:'Derived'}}),
    row('ENTRA-ADMIN-004.1','Admin MFA','Pass',{current:'All'}),
  ];
  data.indicators = [];
  return data;
};

test('A check whose data could not be read says Not collected with its reason, apart from an undecided one', async t => {
  const {get,doc,win,button,wait} = await candidate(t, sample(), '#findings');
  await wait(() => get('.ex-results'));
  const line = id => [...doc.querySelectorAll('.ex-results tbody tr')].find(tr => tr.textContent.includes(id));
  const status = id => line(id).querySelector('[data-col=status]').textContent;
  assert.deepEqual(['POWERBI-AUTH-001','EXO-AUDIT-001','COMPLIANCE-DLP-001','ENTRA-ADMIN-004'].map(status),
    ['Not collected','Not collected','Unknown','Pass']);
  assert.match(line('POWERBI-AUTH-001').textContent, /Could not read Fabric tenant settings: access was denied/);
  assert.match(line('EXO-AUDIT-001').textContent, /Exchange Online not connected/);
  // Both labels are separate filters.
  const filter = [...doc.querySelectorAll('.ex-filterbar label')].find(el => el.textContent.trim() === 'Not collected');
  filter.querySelector('input').click();
  await wait(() => doc.querySelectorAll('.ex-results tbody tr').length === 2);
  button('Block ResourceKey Authentication').click();
  await wait(() => get('.ex-drawer'));
  const drawer = get('.ex-drawer').textContent;
  assert.match(drawer, /Why it was not collectedFabric tenant settings: Access denied reading.*\(403 Forbidden\)Access needed/);
  assert.match(drawer, /Access needed · Fabric administrator role/);
  assert.doesNotMatch(drawer, /Unknown/);
  const copied = [];
  Object.defineProperty(win.navigator,'clipboard',{value:{writeText:async text => copied.push(text)}});
  button('Copy ticket').click();
  await wait(() => copied.length);
  assert.match(copied[0], /Not collected · critical\nNot collected because: /);
});

test('The Briefing counts both labels and leaves the recorded status and totals unchanged', async t => {
  const {get,wait} = await candidate(t, sample(), '');
  await wait(() => get('.brief-strip'));
  assert.match(get('.brief-strip').textContent, /Unassessed32 not collected · 1 unknown/);
});
