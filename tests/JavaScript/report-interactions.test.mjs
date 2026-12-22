import assert from 'node:assert/strict';
import test from 'node:test';
import {candidate, fixture} from './parity/candidate.mjs';

function population() {
  const data = fixture();
  data.assessmentDecisions = null;
  const seed = data.findings[0];
  data.findings = Array.from({length:57}, (_,i) => ({
    ...seed, checkId:'ENTRA-ADMIN-004.' + (i+1), setting:'Test policy ' + (i+1),
    status:i % 2 ? 'Warning' : 'Fail', current:'Observation with hidden-value-' + (i+1),
    decision:null, actionable:true,
  }));
  data.findings.push({...seed,checkId:'TEST-OTHER-001',setting:'Outside the search',status:'Pass'});
  return data;
}

function enterValue(win,input,value) {
  const setter = Object.getOwnPropertyDescriptor(win.HTMLInputElement.prototype,'value').set;
  setter.call(input,value);
  input.dispatchEvent(new win.Event('input',{bubbles:true}));
}

test('X01 C01 — Explore pairs a bounded control preview with its framework and opens that mapping first', async t => {
  const data = fixture();
  const seed = data.findings[0];
  const ids = Array.from({length:320}, (_,i) => 'T' + (1000+i));
  const mitre = 'mitre-attack';
  data.frameworks.push({id:mitre,full:'MITRE ATT&CK'});
  data.headlineFrameworks = ['nist-800-53'];
  data.findings = [{...seed,frameworks:[mitre,'cis-m365-v6','nist-800-53'],fwMeta:{
    'nist-800-53':{controlId:['AC-2;AC-2', 'AC-20']},
    'cis-m365-v6':{controlId:'AC-2, 1.2.3'},
    [mitre]:{controlId:ids.join(';')},
  }}];
  const {doc,get,wait,win} = await candidate(t,data,'#explore');
  const preview = () => get('[data-col=controlId] button');
  await wait(preview);
  const lines = () => Array.from(preview().children,s=>s.textContent);
  assert.deepEqual(lines(),['NIST fixture','AC-2','+323 mappings']);
  assert.ok(!preview().textContent.includes('T1319'));
  const framework = [...doc.querySelectorAll('.ex-filterbar label')].find(el=>el.textContent.includes('CIS fixture'));
  framework.querySelector('input').click();
  await wait(()=>lines()[0] === 'CIS fixture');
  assert.deepEqual(lines(),['CIS fixture','AC-2','+323 mappings']);
  enterValue(win,get('input[type=search]'),'T1319');
  await wait(()=>preview()?.querySelector('mark'));
  assert.deepEqual(lines(),['MITRE ATT&CK','T1319','+323 mappings']);
  assert.equal(preview().hasAttribute('aria-label'),false,'Visible framework and control provide the accessible name');
  assert.match(preview().getAttribute('aria-description'), /View mappings/);
  preview().click();
  await wait(()=>get('dialog .cmp-reference'));
  const first = get('dialog .cmp-reference');
  assert.equal(first.querySelector('.cmp-name').textContent,'MITRE ATT&CK');
  assert.equal(first.querySelector('details[open] .cmp-codes button').textContent,'T1319');
  assert.equal(doc.querySelectorAll('dialog .cmp-reference').length,3);
});

test('X01 X02 X03 — match context, cycling, pagination, drawer return and scope use the same ordered set', async t => {
  const {doc,get,wait,win,button} = await candidate(t,population(),'#explore');
  const input = get('input[type=search]');
  const key = key => doc.activeElement.dispatchEvent(new win.KeyboardEvent('keydown',{key,bubbles:true,cancelable:true}));
  const current = () => get('tr[aria-current=true]');
  input.focus();
  enterValue(win,input,'hidden-value');
  await wait(() => current());
  assert.match(get('#ex-current-match').textContent,/1 of 57/);
  assert.equal(current().querySelector('.ex-context mark').textContent,'hidden-value');
  assert.equal(get('.ex-results tbody').children.length,25);
  key('ArrowUp');
  await wait(() => get('#ex-current-match').textContent.startsWith('57 of 57'));
  assert.equal(get('.ex-results tbody').children.length,7);
  assert.match(current().textContent,/Test policy 57/);
  assert.equal(doc.activeElement,input);
  assert.equal(key('Enter'),false,'Enter must not activate the drawer Close button');
  await wait(() => get('dialog.drawer'));
  assert.equal(get('dialog.drawer h2').textContent,'Test policy 57');
  assert.match(get('dialog footer').textContent,/57 of 57/);
  assert.ok(!win.location.hash.includes('hidden-value'));
  key('Escape');
  await wait(() => !get('dialog'));
  assert.equal(doc.activeElement,input);
  assert.match(current().textContent,/Test policy 57/);
  get('[aria-label="Next match"]').click();
  await wait(() => get('#ex-current-match').textContent.startsWith('1 of 57'));
  [...doc.querySelectorAll('.ex-page button')].find(b => b.textContent === 'Next').click();
  await wait(() => get('#ex-current-match').textContent.startsWith('26 of 57'));
  input.focus();
  key('Enter');
  await wait(() => get('dialog h2'));
  assert.equal(get('dialog h2').textContent,'Test policy 26');
  key('Escape');
  await wait(() => !get('dialog'));
  button('Reset filters').click();
  await wait(() => !get('#ex-current-match'));
  assert.equal(current(),null);
  assert.equal(input.value,'');
  assert.equal(get('strong[role=status]').textContent,'58 of 58 findings');
});

test('X01 X02 — combine eight facets with two statuses, reorder, resize, sort, page and reset', async t => {
  const data = population();
  const {doc,get,wait,win,button} = await candidate(t,data,'#explore');
  const find = (selector,label) => [...doc.querySelectorAll(selector)].find(el => el.textContent.trim() === label);
  const filter = async (label, value) => {
    const group = [...doc.querySelectorAll('.ex-filterbar details')].find(el=>el.querySelector('summary').textContent.startsWith(label));
    assert.ok(group,label);
    const items = [...group.querySelectorAll('label')];
    const check = (value ? items.find(el=>el.textContent.trim().includes(value)) : items[0])?.querySelector('input');
    assert.ok(check,label+' '+value);
    check.click();
    await wait(() => group.querySelector('summary').textContent.includes('('));
  };
  await filter('Status','Fail');
  await wait(() => get('strong[role=status]').textContent.startsWith('29 of'));
  await filter('Status','Warning');
  await wait(() => get('strong[role=status]').textContent.startsWith('57 of'));
  for (const label of ['Domain','Security area','Severity','Effort']) await filter(label);
  await filter('Timing','Now');
  await filter('Framework','CIS');
  await filter('Profile','E3');
  await wait(() => [...doc.querySelectorAll('.ex-filterbar details')].every(d=>d.querySelector('summary').textContent.includes('(')));
  assert.equal(get('strong[role=status]').textContent,'57 of 58 findings');
  assert.ok(button('Export 57 results'));
  find('.ex-option label','Check ID').querySelector('input').click();
  await wait(() => get('td[data-col=checkId]'));
  get('[aria-label="Move Finding left"]').click();
  await wait(() => get('td').dataset.col === 'finding');
  assert.equal(get('[aria-label="Finding width"]'),null);
  for (let width = 340; width <= 410; width += 10) {
    get('[aria-label="Resize Finding column"]').dispatchEvent(new win.KeyboardEvent('keydown',{key:'ArrowRight',bubbles:true}));
    await wait(() => get('.ex-results col').style.width === width + 'px');
  }
  get('th button').click();
  await wait(() => get('th').getAttribute('aria-sort') === 'ascending');
  get('th button').click();
  await wait(() => get('th').getAttribute('aria-sort') === 'descending');
  assert.match(get('tbody tr').textContent,/Test policy 57/);
  [...doc.querySelectorAll('.ex-page button')].find(b => b.textContent === 'Next').click();
  await wait(() => get('tbody tr').textContent.includes('Test policy 32'));
  const saved = JSON.parse(win.localStorage.getItem('report-table-'+data.tenant[0].TenantId));
  assert.equal(saved.colWidths.finding,410);
  assert.equal(saved.sort.dir,'desc');
  assert.equal(saved.colOrder[0],'finding');
  button('Reset columns and sorting').click();
  await wait(() => get('td').dataset.col === 'status');
  assert.equal(get('td[data-col=checkId]'),null);
  assert.equal(get('th[aria-sort=descending]'),null);
  assert.equal(get('strong[role=status]').textContent,'57 of 58 findings');
  button('Reset filters').click();
  await wait(() => get('strong[role=status]').textContent === '58 of 58 findings');
});

test('A04 A05 A06 — reject impossible calendar dates and unexpected fields before applying or downloading a saved sidecar', async t => {
  const data = fixture();
  const {ReportPlan,ReportModel} = await candidate(t,data);
  const model = ReportModel.create(data);
  const original = data.assessmentDecisions;
  for (const expiresAt of ['2099-02-29T00:00:00Z','2099-06-31T00:00:00Z','2099-01-01T24:00:00Z','2099-01-01']) {
    const document = structuredClone(original);
    document.decisions[0].expiresAt = expiresAt;
    assert.throws(() => ReportPlan.validate(document,model),/valid dates/);
    const current = ReportModel.create(data,{decisions:document,asOf:'2026-05-01'});
    assert.equal(current.decisions[0].state,'Ineligible');
    assert.equal(current.findings[0].actionable,true);
  }
  const valid = structuredClone(original);
  valid.decisions[0].expiresAt = '2028-02-29T13:00:00.123+02:00';
  assert.equal(ReportPlan.validate(valid,model),valid);
  const extra = structuredClone(original);
  extra.decisions[0].state = 'Active';
  assert.throws(() => ReportPlan.validate(extra,model),/fields/);
  assert.throws(() => ReportPlan.validate({...original,notes:'draft'},model),/document/);
  const clean = fixture();
  clean.assessmentDecisions = null;
  const saved = await candidate(t,clean,'#actions',{decisions:extra});
  assert.ok(saved.button('Decisions (0)'));
  assert.match(saved.get('[role=alert]').textContent,/Saved decisions could not be applied/);
});

test('X01 — Security areas and Domains rank by urgency, open the top issue and filter the list', async t => {
  const data = population();
  const seed = data.findings[0];
  const row = (checkId,setting,status,severity) => ({...seed,checkId,setting,status,severity,lane:'now'});
  data.findings = [
    row('EXO-AUDIT-001.1','Mailbox audit','Pass','high'),
    row('ENTRA-GUEST-001.1','Guest invites','Warning','medium'),
    row('ENTRA-ADMIN-001.1','Admin count','Fail','high'),
    row('ENTRA-ADMIN-002.1','Admin MFA','Fail','critical'),
    row('ENTRA-ADMIN-003.1','Admin note','Info','info'),
    row('ENTRA-ADMIN-005.1','Admin baseline','Pass','low'),
  ];
  const {doc,get,wait,button} = await candidate(t,data,'#explore');
  button('Security areas').click();
  await wait(() => get('.area-card'));
  const cards = () => [...doc.querySelectorAll('.area-card')];
  const named = name => cards().find(card => card.querySelector('h2').textContent === name);
  assert.equal(cards()[0],named('Admin protection'));
  assert.equal(cards()[0].dataset.state,'bad');
  assert.equal(cards()[1],named('External access'));
  assert.match(cards()[0].querySelector('.area-score').textContent,/33% passing.*2 open of 4/);
  // Info needs no action, so it is not counted as a review.
  assert.deepEqual([...cards()[0].querySelectorAll('.area-legend li')].map(li => li.textContent),['1 Pass','2 Fail','1 Info']);
  // An area without checks is named, and has nothing to open.
  const empty = named('Devices');
  assert.ok(empty.querySelector('.area-state').textContent);
  assert.equal(empty.querySelector('button'),null);
  const top = cards()[0].querySelector('.area-top');
  assert.match(top.textContent,/critical.*Admin MFA/);
  top.click();
  await wait(() => get('dialog h2'));
  assert.equal(get('dialog h2').textContent,'Admin MFA');
  get('dialog [aria-label=Close]').click();
  await wait(() => !get('dialog'));
  button('Domains').click();
  await wait(() => cards().length && !named('Admin protection'));
  assert.ok(cards().every(card => card.querySelector('.area-open')));
  button('Security areas').click();
  await wait(() => named('Admin protection'));
  named('Admin protection').querySelector('.area-open').click();
  await wait(() => get('strong[role=status]'));
  assert.equal(get('strong[role=status]').textContent,'4 of 6 findings');
});
