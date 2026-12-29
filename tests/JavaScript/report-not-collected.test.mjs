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

test('Findings and Collection group unread checks by the step they wait on (#1465)', async t => {
  const data = fixture();
  const row = (checkId, status, extra = {}) => ({checkId:checkId + '.1', setting:'Setting ' + checkId, status, severity:'high', domain:'Power BI', section:'PowerBI', frameworks:[], ...extra});
  const unread = (checkId, setupStep, limitations) => row(checkId, 'Unknown', {setupStep, evidence:{collectionMethod:'Not collected', limitations}});
  data.findings = [unread('POWERBI-AUTH-001', 'fabric-read-access', reason), unread('POWERBI-GUEST-001', 'fabric-read-access', reason),
    unread('CA-MFA-ALL-001', 'gone', 'A new reason'), unread('CA-MFA-ADMIN-001', undefined, 'A new reason'), unread('SPO-SYNC-001', undefined, 'Its own reason'),
    row('ENTRA-ADMIN-004', 'Pass', {setupStep:'fabric-read-access'}), row('ENTRA-ADMIN-001', 'Fail')];
  data.indicators = [];
  data.reportExtras = {...data.reportExtras, schemaVersion:'1.0', setupSteps:[{id:'fabric-read-access', title:'Let the app read the Fabric tenant settings',
    action:'A Fabric administrator turns it on.', command:"Grant-M365AssessFabricAccess -ClientId '<app ID>'", role:'Fabric Administrator'}]};
  const {get,doc,win,button,wait} = await candidate(t, data, '#findings');
  await wait(() => get('.setup-steps'));
  const panel = () => get('.setup-steps');
  assert.equal(panel().open, false, 'closed on Findings');
  assert.match(panel().querySelector('summary').textContent, /^2 checks wait on one step/);
  assert.match(panel().textContent, /Who can do it: Fabric Administrator/);
  assert.match(panel().textContent, /Same cause 2 checks\s*A new reason/);
  assert.match(panel().textContent, /1 check has its own cause/);
  const copied = [];
  Object.defineProperty(win.navigator,'clipboard',{value:{writeText:async text => copied.push(text)}});
  panel().querySelector('.setup-command button').click();
  await wait(() => copied.length);
  assert.equal(copied[0], "Grant-M365AssessFabricAccess -ClientId '<app ID>'");
  [...panel().querySelectorAll('button')].find(el => el.textContent.startsWith('View the 2 checks')).click();
  await wait(() => doc.querySelectorAll('.ex-results tbody tr').length === 2);
  assert.match(get('.ex-results').textContent, /POWERBI-AUTH-001.*POWERBI-GUEST-001/);
});

test('A report without unread checks shows no setup steps', async t => {
  const data = fixture();
  data.findings = data.findings.filter(row => row.status !== 'Unknown');
  const {get,wait} = await candidate(t, data, '#findings');
  await wait(() => get('.ex-results'));
  assert.equal(get('.setup-steps'), null);
});
