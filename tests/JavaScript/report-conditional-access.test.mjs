import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {before,test} from 'node:test';
import {candidate} from './parity/candidate.mjs';

let data,files;
before(() => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(),'ca-fixture-'));
  try {
    data = JSON.parse(execFileSync('pwsh',['-NoProfile','-File','tests/JavaScript/ca-fixture.ps1',
      '-AssessmentFolder',folder],{encoding:'utf8'}));
    files = new Map(data.reportExtras.sources.map(s => [s.fileName,fs.readFileSync(path.join(folder,s.fileName))]));
  } finally {
    fs.rmSync(folder,{recursive:true,force:true});
  }
});

const view = '#conditional-access';
const value = (get,name) => get('.ca-matrix button[aria-label^="'+name+' · "]')?.dataset.ca;
const modern = (get,name) => get('.ca-matrix button[data-tone][aria-label^="'+name+' · "]');
const legacy = (get,client) => get('.ca-legacy-summary[data-client="'+client+'"]');
const disabledToggle = get => get('.ca-include-disabled input');
async function includeDisabled(get,wait) {
  assert.equal(disabledToggle(get).checked,false);
  disabledToggle(get).click();
  await wait(() => disabledToggle(get)?.checked && /disabled accounts? included/.test(get('.ca-page').textContent));
}
const source = d => d.reportExtras.sources[0];
const userSource = d => d.reportExtras.sources.find(s => s.fileName === '05b-CA-User-Assignments.csv');
function revise(d,name,update) {
  const {rows,headers} = source(d);
  const cells = rows.find(row => row[headers.indexOf('DisplayName')] === name);
  const i = headers.indexOf('PolicyDetails');
  const detail = JSON.parse(cells[i]);
  update(detail);
  cells[i] = JSON.stringify(detail);
}

test('CA review survives collector CSV, shows policy exclusions and traces the excluded account across both legacy clients', async t => {
  const {get,wait,button,doc} = await candidate(t,data,'#check/CA-LEGACYAUTH-001.1');
  await wait(() => get('.ex-note'));
  assert.match(get('.ex-drawer header').textContent,/Review scope and exclusions/);
  assert.match(get('.ex-note').textContent,/Block legacy authentication \(excludes 1 user\)/);
  button('See exclusions by policy').click();
  await wait(() => button('Check other policies'));
  assert.match(get('.ex-note').textContent,/recovery@example.test/);
  button('Check other policies').click();
  await wait(() => get('.ca-alternative'));
  const matches = [...doc.querySelectorAll('.ca-alternative')];
  assert.equal(matches.length,2);
  assert.match(matches[0].textContent,/ActiveSync.*Possible coverage · Restricted accounts/);
  assert.match(matches[1].textContent,/Other legacy.*No alternative requirement/);
  matches[1].querySelector('button').click();
  await wait(() => get('.ca-page').textContent.includes('The only matching account is disabled'));
  assert.equal(legacy(get,'other'),null);
  await includeDisabled(get,wait);
  await wait(() => get('.ca-legacy-detail article'));
  assert.match(legacy(get,'exchangeActiveSync').textContent,/1 of 1 blocked/);
  assert.match(legacy(get,'other').textContent,/0 of 1 blocked/);
  assert.match(get('.ca-legacy-detail').textContent,/Recovery account.*Excluded by Direct user assignment/);
});

test('CA matrix keeps OR, report-only, disabled and risk-scoped policies distinct and previews without changing findings', async t => {
  const {get,win,wait,ReportModel} = await candidate(t,data,view);
  const before = ReportModel.create(data).totals;
  assert.equal(value(get,'Hybrid joined device · Browser'),'Optional');
  assert.equal(value(get,'Authentication strength · Browser'),'Report-only');
  assert.equal(value(get,'MFA · Browser'),'Exceptions');
  assert.equal(value(get,'MFA · Other legacy'),undefined);
  assert.equal(value(get,'Block access · Browser'),'Limited');
  assert.equal(value(get,'Compliant device · Mobile & desktop'),'Broad');
  assert.equal(value(get,'Session controls · Mobile & desktop'),'Broad');
  const risk = get('.ca-filters label:nth-child(4) select');
  risk.value = 'low';
  risk.dispatchEvent(new win.Event('change',{bubbles:true}));
  await wait(() => value(get,'Block access · Browser') === 'No match');
  get('.ca-page input[type=checkbox]').click();
  await wait(() => value(get,'Authentication strength · Browser') === 'Broad');
  assert.equal(value(get,'MFA · Browser'),'Broad');
  assert.deepEqual(ReportModel.create(win.REPORT_DATA).totals,before);
});

test('CA overlap comparison limits candidate pairs to possible intersections and distinguishes cumulative grants from blocks', async t => {
  const {button,doc,wait,get} = await candidate(t,data,view);
  button('Potential overlaps').click();
  await wait(() => get('.ca-compare'));
  const pairs = [...doc.querySelectorAll('.ca-page article')].map(el => el.textContent);
  assert.ok(pairs.some(p => /Block takes precedence.*Block high-risk browser sign-ins.*Require MFA for staff/.test(p)));
  assert.ok(pairs.some(p => /Combined controls.*Managed devices.*Require MFA for staff/.test(p)));
  assert.ok(!pairs.some(p => /Restricted accounts|Retired baseline|Pilot hardware keys/.test(p)));
  button('Policies').click();
  await wait(() => get('.ca-page article .ca-policy') && !get('.ca-compare'));
  assert.equal(doc.querySelectorAll('.ca-policy').length,8);
  assert.match(get('.ca-page').textContent,/Support rotation/);
});

test('CA handles partial, malformed, old and detached inventories without claiming full visibility', async t => {
  for (const mode of ['old','broken','partial','lightweight']) await t.test(mode,async t => {
    const input = structuredClone(data), src = source(input);
    if (mode === 'lightweight') {
      input.reportExtras.run.includeReportSources = false;
      input.reportExtras.sources.forEach(s => delete s.rows);
      delete input.reportExtras.artifacts;
    } else if (mode === 'old') src.headers[src.headers.indexOf('PolicyDetails')] = 'PreviousColumn';
    else if (mode === 'partial') src.status = 'Partial';
    else src.rows[0][src.headers.indexOf('PolicyDetails')] = 'invalid';
    const {get,wait} = await candidate(t,input,view);
    if (mode === 'old' || mode === 'lightweight') {
      assert.equal(get('.ca-matrix'),null);
      assert.match(get('.ca-page').textContent,/Policy details unavailable/);
      if (mode === 'lightweight') assert.ok(get('.ca-page input[type=file]'));
    } else {
      assert.match(get('.ca-page').textContent,/Incomplete policy inventory/);
      assert.equal(value(get,'Compliant device · Browser'),'Unknown');
      await wait(() => legacy(get,'other'));
      assert.match(legacy(get,'other').textContent,/2 of 2 blocked/);
      await includeDisabled(get,wait);
      assert.match(legacy(get,'other').textContent,/2 of 3 blocked.*To verify · 1/);
    }
  });
});

test('CA ignores disjoint apps, risk and platforms and does not count a duplicate policy ID twice', async t => {
  for (const dimension of ['includeApps','platforms','userRisk','signInRisk']) await t.test(dimension,async t => {
    const input = structuredClone(data);
    revise(input,'Block high-risk browser sign-ins',d => {d[dimension] = ['first'];});
    revise(input,'Require MFA for staff',d => {d[dimension] = ['second'];});
    const {button,doc,wait,get} = await candidate(t,input,view);
    button('Potential overlaps').click();
    await wait(() => get('.ca-compare'));
    for (const pair of doc.querySelectorAll('.ca-compare')) {
      assert.doesNotMatch(pair.textContent,/Block high-risk browser sign-ins.*Require MFA for staff/);
    }
  });
  const input = structuredClone(data);
  source(input).rows.push(source(input).rows[0]);
  source(input).rowCount++;
  const {get} = await candidate(t,input,view);
  assert.match(get('.ca-page').textContent,/8 readable records of 9/);
});

test('CA distinguishes exclusion-only reviews from partial scope, resolves group names and preserves active status', async t => {
  const {get,button,wait} = await candidate(t,data,'#check/CA-MFA-ADMIN-001.1');
  await wait(() => get('.ex-drawer .ca-review'));
  assert.equal(get('.ex-drawer .ca-review').textContent,'Review exclusions');
  assert.equal(get('.ex-drawer .ca-review').dataset.result,'Review');
  button('See exclusions by policy').click();
  await wait(() => get('.ex-note')?.textContent.includes('Support rotation'));
  assert.match(get('.ex-note').textContent,/Groups.*22222222-2222-2222-2222-222222222222/);
});

test('SharePoint Online matches suite, direct and all resources with exclusions taking priority',async t => {
  const spo = '00000003-0000-0ff1-ce00-000000000000';
  for (const [include,exclude,status,filter] of [
    ['Office365','','Broad'], ['All',spo,'Excluded'], ['Office365',spo,'Excluded'],
    [spo,'Office365','Excluded'], ['All','Office365','Excluded'], [spo,'All','Excluded'],
    ['Office365','','Limited',true], ['All','FutureSuite','Limited'], ['FutureSuite','','Limited'],
  ]) await t.test([include,exclude,filter && 'filter'].filter(Boolean).join(' except '),async t => {
    const input = structuredClone(data);
    revise(input,'Managed devices',d => {
      d.includeApps = [include];
      d.excludeApps = exclude ? [exclude] : [];
      if (filter) d.restrictions.applicationFilter = {mode:'exclude',rule:'test'};
    });
    const {get,win,wait} = await candidate(t,input,view);
    const resource = get('.ca-scope label:nth-child(2) select');
    assert.equal([...resource.options].filter(o => o.value === spo && o.textContent === 'SharePoint Online').length,1);
    resource.value = spo;
    resource.dispatchEvent(new win.Event('change',{bubbles:true}));
    await wait(() => value(get,'Compliant device · Mobile & desktop') === status);
    assert.match(get('.ca-page').textContent,/Office 365 includes SharePoint Online/);
  });
});

test('SharePoint and Office 365 only overlap when the suite has not excluded SharePoint', async t => {
  for (const exclude of [false,true]) await t.test(exclude ? 'excluded' : 'included',async t => {
    const input = structuredClone(data);
    const spo = '00000003-0000-0ff1-ce00-000000000000';
    revise(input,'Managed devices',d => {d.includeApps = ['Office365']; d.excludeApps = exclude ? [spo] : [];});
    revise(input,'Require MFA for staff',d => {d.includeApps = [spo];});
    const {get,button,wait,doc} = await candidate(t,input,view);
    button('Potential overlaps').click();
    await wait(() => get('.ca-compare'));
    const pairs = [...doc.querySelectorAll('.ca-compare')];
    assert.equal(pairs.some(p => /Managed devices.*Require MFA for staff/.test(p.textContent)),!exclude);
  });
});

test('CA grants that allow terms instead of MFA stay optional and obey the selected resource',async t => {
  const input = structuredClone(data);
  revise(input,'Partner portal',d => {
    d.controls = ['mfa'];
    d.terms = ['test-terms'];
    d.excludeApps = ['Other portal'];
  });
  const {get,win,wait} = await candidate(t,input,view);
  assert.equal(value(get,'Terms of use · Browser'),'Optional');
  const resource = get('.ca-scope label:nth-child(2) select');
  resource.value = 'Other portal';
  resource.dispatchEvent(new win.Event('change',{bubbles:true}));
  await wait(() => value(get,'Terms of use · Browser') === 'No match');
});

test('By user searches locally and explains role grants, exclusions and effective coverage',async t => {
  const {win,get,button,wait,doc} = await candidate(t,data,view);
  button('By user').click();
  await wait(() => get('.ca-people'));
  const input = get('.ca-page input[type="search"]');
  Object.getOwnPropertyDescriptor(win.HTMLInputElement.prototype,'value').set.call(input,'ALEX@');
  input.dispatchEvent(new win.Event('input',{bubbles:true}));
  await wait(() => doc.querySelectorAll('.ca-people button').length === 1);
  button('Alex Morgan').click();
  await wait(() => get('.ca-user-policies'));
  assert.match(get('.ca-person').textContent,/Global Administrator \(via Privileged operations\)/);
  assert.ok(button('In scope · 4'));
  assert.ok(button('Excluded · 1'));
  assert.ok(button('Not targeted · 1'));
  assert.match(get('.ca-user-policies').textContent,/Included by Role · Global Administrator \(via Privileged operations\)/);
  assert.match(get('.ca-user-policies .ca-help').textContent,/Retired baseline.*Excluded by Role/);
  assert.equal(win.location.hash,view);
  button('Excluded · 1').click();
  await wait(() => doc.querySelectorAll('.ca-user-policies > .ca-policy').length === 1);
  assert.match(get('.ca-user-policies > .ca-policy summary').textContent,/Included by All users. Excluded by Group · Support rotation/);
  button('View control coverage').click();
  await wait(() => get('.ca-matrix'));
  assert.equal(value(get,'MFA · Mobile & desktop'),'Excluded');
  assert.equal(legacy(get,'exchangeActiveSync').dataset.result,'direct');
  assert.equal(get('.ca-scope').textContent.includes('Identity assignment'),false);
  get('.ca-page input[type=checkbox]').click();
  await wait(() => value(get,'MFA · Browser') === 'Broad');
  button('Policy assignments').click();
  await wait(() => button('In scope · 5'));
  button('Change user').click();
  await wait(() => button('Morgan Patel'));
  button('Morgan Patel').click();
  await wait(() => get('.ca-person'));
  assert.match(get('.ca-person').textContent,/Global Administrator \(direct assignment\)/);
  assert.ok(button('Excluded · 0'));
  button('View control coverage').click();
  await wait(() => value(get,'MFA · Mobile & desktop') === 'Broad');
});

test('a single direct exclusion links to the right account and leaves a separate direct grant intact',async t => {
  const {button,wait,get} = await candidate(t,data,view);
  button('Exclusions').click();
  await wait(() => button('Review this user'));
  button('Review this user').click();
  await wait(() => get('.ca-page').textContent.includes('The selected account is disabled'));
  assert.equal(get('.ca-person'),null);
  await includeDisabled(get,wait);
  await wait(() => get('.ca-person'));
  assert.match(get('.ca-person').textContent,/Recovery account.*Account disabled/);
  assert.match(get('.ca-user-policies').textContent,/Restricted accounts.*Included by Direct user assignment/);
  assert.match(get('.ca-user-policies').textContent,/Block legacy authentication.*Excluded by Direct user assignment/);
  button('View control coverage').click();
  await wait(() => get('.ca-matrix'));
  assert.equal(disabledToggle(get).checked,true);
  assert.equal(legacy(get,'other').dataset.result,'gap');
  assert.match(legacy(get,'other').textContent,/Excluded by Direct user assignment/);
  assert.equal(legacy(get,'exchangeActiveSync').dataset.result,'direct');
  assert.match(legacy(get,'exchangeActiveSync').textContent,/Restricted accounts/);
});

test('role exclusion wins over a matching group, while another group policy can still target the account',async t => {
  const input = structuredClone(data);
  const groups = ['22222222-2222-2222-2222-222222222222'];
  revise(input,'Managed devices',d => {
    d.assignments.includeGroups = groups;
    d.assignments.includeUsers = [];
    d.assignments.excludeRoles = ['62E90394-69F5-4237-9190-012177145E10'];
  });
  revise(input,'Block legacy authentication',d => {
    d.assignments.includeGroups = groups;
    d.assignments.includeUsers = [];
  });
  const {button,wait,get} = await candidate(t,input,view);
  button('By user').click();
  await wait(() => button('Alex Morgan'));
  button('Alex Morgan').click();
  await wait(() => get('.ca-person'));
  assert.match(get('.ca-user-policies').textContent,/Included by Group · Support rotation. Excluded by Role · Global Administrator/);
  button('View control coverage').click();
  await wait(() => get('.ca-matrix'));
  assert.equal(value(get,'Compliant device · Mobile & desktop'),'Excluded');
  assert.equal(legacy(get,'other').dataset.result,'direct');
});

test('unreadable groups, role groups and unresolved guest rules cannot establish user coverage',async t => {
  const input = structuredClone(data);
  const src = userSource(input);
  src.status = 'Partial';
  for (const row of src.rows) {
    if (row[0] === 'Group') row[src.headers.indexOf('LookupStatus')] = 'Unknown';
    if (row[0] === 'User') row[src.headers.indexOf('GroupIds')] = '';
  }
  revise(input,'Managed devices',d => {d.excludeGuests = {guestOrExternalUserTypes:'b2bCollaborationMember'};});
  const {button,wait,get} = await candidate(t,input,view);
  button('By user').click();
  await wait(() => button('Alex Morgan'));
  button('Alex Morgan').click();
  await wait(() => button('Needs verification · 3'));
  assert.match(get('.ca-page').textContent,/Partial directory snapshot/);
  assert.match(get('.ca-user-policies').textContent,/Verify exclusion by Group · Support rotation/);
  assert.match(get('.ca-user-policies').textContent,/Verify inclusion by Role · Global Administrator/);
  assert.match(get('.ca-user-policies').textContent,/Verify exclusion by guest or external user criteria/);
  button('View control coverage').click();
  await wait(() => get('.ca-matrix'));
  assert.equal(value(get,'MFA · Mobile & desktop'),'Needs verification');
  assert.equal(value(get,'Hybrid joined device · Browser'),'Needs verification');
  assert.equal(value(get,'Compliant device · Mobile & desktop'),'Needs verification');
});

test('old or duplicate directory data never falls back to matching by display name',async t => {
  for (const mode of ['absent','duplicate']) await t.test(mode,async t => {
    const input = structuredClone(data), src = userSource(input);
    if (mode === 'absent') input.reportExtras.sources = input.reportExtras.sources.filter(s => s !== src);
    else {src.rows.push(src.rows.at(-1)); src.rowCount++;}
    const {button,wait,get} = await candidate(t,input,view);
    button('By user').click();
    await wait(() => get('.ca-page').textContent.includes('User assignments unavailable'));
    assert.equal(get('.ca-people'),null);
  });
});

test('Lightweight user analysis verifies both original CSVs and forgets a detached user file',async t => {
  const input = structuredClone(data);
  input.reportExtras.run.includeReportSources = false;
  input.reportExtras.sources.forEach(s => delete s.rows);
  delete input.reportExtras.artifacts;
  const {win,get,button,wait} = await candidate(t,input,view);
  Object.defineProperty(win.crypto,'subtle',{value:globalThis.crypto.subtle});
  win.TextDecoder = TextDecoder;
  function attach(src,wrong=false) {
    const name = src.fileName;
    const bytes = Uint8Array.from(wrong ? [1] : files.get(name));
    const el = get('.ca-page input[type=file]');
    Object.defineProperty(el,'files',{configurable:true,value:[{name,arrayBuffer:async () => bytes.buffer}]});
    el.dispatchEvent(new win.Event('change',{bubbles:true}));
  }
  attach(source(input));
  await wait(() => button('By user'));
  assert.match(get('.ca-account-stats').textContent,/Account counts unavailable/);
  assert.equal(get('.ca-account-stats dl'),null);
  button('By user').click();
  await wait(() => get('.ca-page input[type=file]'));
  attach(userSource(input),true);
  await wait(() => get('.ca-page').textContent.includes('File hash differs'));
  assert.equal(get('.ca-people'),null);
  attach(userSource(input));
  await wait(() => button('Alex Morgan'));
  assert.match(get('.ca-account-stats').textContent,/2 of 3 selected/);
  button('Alex Morgan').click();
  await wait(() => get('.ca-person'));
  button('Detach user CSV').click();
  await wait(() => get('.ca-page input[type=file]'));
  assert.equal(get('.ca-account-stats dl'),null);
  assert.equal(get('.ca-person'),null);
  assert.doesNotMatch(get('.ca-page').textContent,/alex@example/);
});

async function byPolicy(t,input=data,name='Block legacy authentication') {
  const context = await candidate(t,input,view);
  const {button,wait,get,win} = context;
  button('By policy').click();
  await wait(() => get('.ca-roster'));
  const select = get('.ca-policy-select select');
  select.value = 'policy-'+name;
  select.dispatchEvent(new win.Event('change',{bubbles:true}));
  await wait(() => get('.ca-policy-select summary b')?.textContent === name && get('.ca-roster'));
  return context;
}

test('By policy lists every user, identifies partial client protection and preserves filters on return',async t => {
  const {button,wait,doc,get,win} = await byPolicy(t);
  assert.ok(button('All users · 2'));
  assert.ok(button('Excluded · 0'));
  assert.equal(get('.ca-breakdown'),null);
  await includeDisabled(get,wait);
  assert.equal(doc.querySelectorAll('.ca-roster article').length,3);
  assert.ok(button('In scope · 2'));
  assert.ok(button('Excluded · 1'));
  const row = get('.ca-roster article');
  assert.match(row.textContent,/Recovery account.*Account disabled.*Excluded by Direct user assignment/);
  assert.match(row.textContent,/Partial.*ActiveSync · Restricted accounts.*Other legacy · No matching requirement found/);
  button('Partial · 1').click();
  await wait(() => doc.querySelectorAll('.ca-roster article').length === 1);
  get('.ca-roster article button').click();
  await wait(() => get('.ca-user-policies'));
  assert.match(get('.ca-person').textContent,/Recovery account/);
  button('Back to users').click();
  await wait(() => get('.ca-roster'));
  assert.equal(get('.ca-breakdown button[aria-pressed=true]').textContent,'Partial · 1');
  assert.equal(win.location.hash,view);
});

test('By policy resolves group exclusions per account, including direct and group-granted roles in other policies',async t => {
  const input = structuredClone(data);
  const src = userSource(input);
  const group = '22222222-2222-2222-2222-222222222222';
  for (const row of src.rows) {
    if (row[0] === 'User' && row[2] !== 'Alex Morgan') row[src.headers.indexOf('GroupIds')] = group;
  }
  revise(input,'Partner portal',d => {
    d.controls = ['mfa'];
    d.clients = ['all'];
    d.includeApps = ['All'];
    d.assignments.excludeUsers = ['55555555-5555-5555-5555-555555555555'];
  });
  const {button,wait,get,doc} = await byPolicy(t,input,'Require MFA for staff');
  assert.ok(button('Excluded · 2'));
  assert.ok(button('No equivalent · 1'));
  await includeDisabled(get,wait);
  assert.ok(button('Excluded · 3'));
  assert.ok(button('Covered · 1'));
  assert.ok(button('No equivalent · 2'));
  const rows = [...doc.querySelectorAll('.ca-roster article')];
  assert.match(rows[0].textContent,/Alex Morgan.*Excluded by Group · Support rotation.*Covered.*Partner portal.*Global Administrator \(via Privileged operations\)/);
  assert.match(rows[1].textContent,/Morgan Patel.*No equivalent.*Also excluded.*Excluded by Direct user assignment/);
  assert.match(rows[2].textContent,/Recovery account.*No equivalent/);
  button('Covered · 1').click();
  await wait(() => doc.querySelectorAll('.ca-roster article').length === 1);
  assert.match(get('.ca-roster article').textContent,/Alex Morgan/);
});

test('only enforced matching requirements count, even when report-only preview is on elsewhere',async t => {
  const {button,wait,get} = await candidate(t,data,view);
  get('.ca-page input[type=checkbox]').click();
  button('Exclusions').click();
  await wait(() => button('Review all excluded users'));
  const group = [...get('.ca-page').querySelectorAll('article')].find(el => el.textContent.includes('Support rotation'));
  [...group.querySelectorAll('button')].find(b => b.textContent.includes('Review all excluded users')).click();
  await wait(() => get('.ca-audience'));
  assert.equal(get('.ca-audience .tabs button[aria-pressed=true]').textContent,'Excluded · 1');
  assert.equal(get('.ca-preview input'),null);
  assert.equal(disabledToggle(get).checked,false);
  assert.equal(get('.ca-other > .ca-tag').textContent,'No equivalent');
  assert.match(get('.ca-other').textContent,/Partner portal.*Optional grant/);
  assert.match(get('.ca-other').textContent,/Pilot hardware keys.*Does not enforce/);
  assert.match(get('.ca-other').textContent,/Retired baseline.*Does not enforce/);
});

test('enabled alternatives must match required controls, conditions and client scope',async t => {
  for (const [name,expected,change] of [
    ['all clients','Covered',() => {}],
    ['narrower apps','Partial',d => {d.includeApps = ['A'];}],
    ['different risk','Partial',d => {d.signInRisk = ['high'];}],
    ['excluded resource','Partial',d => {d.excludeApps = ['A'];}],
    ['location','Needs verification',d => {d.excludeLocations = ['trusted'];}],
    ['extra device condition','Needs verification',d => {d.restrictions.devices = {rule:'example'};}],
    ['missing lookup','Needs verification',d => {d.assignments.excludeGroups = ['unknown-group'];}],
    ['alternative excludes account','No equivalent',d => {d.assignments.excludeUsers = [...d.assignments.includeUsers];}],
    ['different grant','No equivalent',d => {d.controls = ['mfa'];}],
    ['missing policy inventory','Needs verification',(d,input) => {source(input).status = 'Partial';d.clients = ['other'];}],
  ]) await t.test(name,async t => {
    const input = structuredClone(data);
    revise(input,'Restricted accounts',d => {
      d.clients = ['all'];
      change(d,input);
    });
    const {get,wait} = await byPolicy(t,input);
    await includeDisabled(get,wait);
    assert.equal(get('.ca-other > .ca-tag').textContent,expected);
  });
});

test('coverage can be split by client but cannot substitute OR choices for mandatory grants',async t => {
  for (const operator of ['AND','OR']) await t.test(operator,async t => {
    const input = structuredClone(data);
    revise(input,'Block legacy authentication',d => {d.controls = ['mfa','compliantDevice'];});
    revise(input,'Restricted accounts',d => {d.controls = ['mfa','compliantDevice'];d.operator = operator;});
    revise(input,'Block high-risk browser sign-ins',d => {
      d.signInRisk = [];
      d.clients = ['other'];
      d.controls = ['mfa','compliantDevice'];
    });
    const {get,wait} = await byPolicy(t,input);
    await includeDisabled(get,wait);
    assert.equal(get('.ca-other > .ca-tag').textContent,operator === 'AND' ? 'Covered' : 'Partial');
    assert.match(get('.ca-other').textContent,/Compliant device · Other legacy · Block high-risk browser sign-ins/);
  });
});

test('selecting a nonenforcing policy shows projected role exclusions and unresolved identities separately',async t => {
  const input = structuredClone(data);
  revise(input,'Retired baseline',d => {d.excludeGuests = {guestOrExternalUserTypes:'b2bCollaborationMember'};});
  const {get,button,wait} = await byPolicy(t,input,'Retired baseline');
  await includeDisabled(get,wait);
  assert.match(get('.ca-policy-select').textContent,/Assignment preview only/);
  assert.ok(button('Excluded · 2'));
  assert.ok(button('Needs verification · 1'));
  assert.match(get('.ca-roster').textContent,/Excluded by Role · Global Administrator \(via Privileged operations\)/);
  assert.match(get('.ca-roster').textContent,/Excluded by Role · Global Administrator \(direct assignment\)/);
  assert.match(get('.ca-roster').textContent,/Verify exclusion by guest or external user criteria/);
});

test('large policy audiences paginate and search the entire snapshot without leaking user data into navigation',async t => {
  const input = structuredClone(data), src = userSource(input);
  const sample = src.rows.find(row => row[0] === 'User');
  for (let i=0;i<505;i++) {
    const row = [...sample];
    row[1] = '55555555-6666-7777-8888-'+String(i).padStart(12,'0');
    row[2] = 'Example '+i;
    row[3] = 'person'+i+'@example.test';
    src.rows.push(row);
  }
  src.rowCount = src.rows.length;
  const {doc,get,button,win,wait} = await byPolicy(t,input);
  await includeDisabled(get,wait);
  assert.equal(doc.querySelectorAll('.ca-roster article').length,20);
  assert.ok(button('All users · 508'));
  get('.ca-audience .ex-between button:last-child').click();
  await wait(() => get('.ca-audience [role=status]').textContent.includes('21–40'));
  const box = get('.ca-audience input[type=search]');
  Object.getOwnPropertyDescriptor(win.HTMLInputElement.prototype,'value').set.call(box,'PERSON504@');
  box.dispatchEvent(new win.Event('input',{bubbles:true}));
  await wait(() => doc.querySelectorAll('.ca-roster article').length === 1);
  assert.match(get('.ca-roster').textContent,/person504@example/);
  assert.equal(win.location.hash,view);
});

test('modern requirements have no default priority, keep empty controls accessible and follow the chosen cell',async t => {
  const {get,doc,wait} = await candidate(t,data,view);
  await wait(() => modern(get,'MFA · Browser'));
  assert.deepEqual([...doc.querySelectorAll('.ca-matrix th[scope=col]')].map(e => e.textContent),['Control','Browser','Mobile & desktop']);
  assert.equal(get('.ca-matrix button[aria-pressed=true]'),null);
  assert.equal(get('.ca-overview .ca-results'),null);
  assert.match(get('.ca-matrix button[data-ca=Exceptions]').textContent,/1 of 2 covered.*1 excluded/);
  assert.equal(get('.ca-matrix button[data-ca=Broad]').textContent,'2 of 2 covered');
  const empty = get('.ca-matrix button[data-ca="No match"]');
  assert.match(empty.getAttribute('aria-label'),/Authentication strength · Mobile & desktop · 0 of 2 covered No matching policy/);
  empty.click();
  await wait(() => get('.ca-results h2')?.textContent.includes('Authentication strength · Mobile & desktop'));
  assert.equal(doc.querySelectorAll('.ca-modern-detail article').length,2);
  assert.match(get('.ca-modern-detail article').textContent,/No matching policy for Authentication strength on Mobile & desktop/);
  assert.equal(empty.getAttribute('aria-pressed'),'true');
  get('.ca-matrix button[data-ca=Broad]').click();
  await wait(() => get('.ca-results h2')?.textContent.includes('Compliant device · Mobile & desktop'));
  assert.doesNotMatch(get('.ca-page').textContent,/Review Browser MFA/);
});

test('policy state and user assignment are separately labeled, with a direct link to the same policy audience',async t => {
  const {get,wait,button} = await candidate(t,data,view);
  button('By user').click();
  await wait(() => button('Alex Morgan'));
  button('Alex Morgan').click();
  await wait(() => button('Excluded · 1'));
  button('Excluded · 1').click();
  await wait(() => get('.ca-user-policies > .ca-policy .ca-decision .ca-tag')?.textContent === 'User excluded');
  const policy = get('.ca-user-policies > .ca-policy');
  assert.equal(policy.querySelector('.ca-policy-title .ca-tag').textContent,'Policy enabled');
  assert.match(policy.querySelector('.ca-reason').textContent,/Support rotation/);
  assert.match(get('.ca-inactive').textContent,/Report-only policy.*Would include user.*Policy disabled.*Would exclude user/);
  policy.querySelector('summary').click();
  policy.querySelector('button').click();
  await wait(() => get('.ca-audience'));
  assert.equal(get('.ca-policy-select select').value,'policy-Require MFA for staff');
  assert.match(get('.ca-roster article').textContent,/Alex Morgan.*User excluded.*Support rotation/);
});

async function simulate(t,input=data,name='Block legacy authentication',remove=null) {
  const context = await candidate(t,input,view);
  const {get,wait,button,win,doc} = context;
  button('Simulate').click();
  await wait(() => get('.ca-impact-row'));
  async function choose(i,value) {
    const control = doc.querySelectorAll('.ca-simulation select')[i];
    const previous = get('.ca-impact-row');
    if (control.value === value) return;
    control.value = value;
    control.dispatchEvent(new win.Event('change',{bubbles:true}));
    await wait(() => get('.ca-impact-row') && get('.ca-impact-row') !== previous);
  }
  await choose(0,'policy-'+name);
  if (remove !== null) {
    await choose(1,'remove');
    await choose(2,String(remove));
  }
  const row = name => [...doc.querySelectorAll('.ca-impact-row')].find(el => el.textContent.includes(name));
  const status = name => row(name).querySelector('div:nth-child(2) > .ca-tag').textContent;
  return {...context,choose,row,status};
}

test('disabling a policy checks every account and keeps the saved snapshot and findings intact',async t => {
  const input = structuredClone(data);
  const before = JSON.stringify(input);
  const {win,get,row,status,button,wait,doc} = await simulate(t,input);
  assert.equal(row('Recovery account'),undefined);
  assert.match(get('.ca-impact').textContent,/2 users checked/);
  await includeDisabled(get,wait);
  assert.equal(status('Alex Morgan'),'Loses coverage');
  assert.equal(status('Morgan Patel'),'Loses coverage');
  assert.equal(status('Recovery account'),'No change');
  assert.match(row('Alex Morgan').textContent,/Removed · Basic auth block · Other legacy/);
  assert.match(row('Recovery account').textContent,/Excluded by Direct user assignment/);
  get('.ca-impact-stats button[data-impact="Loses coverage"]').click();
  await wait(() => doc.querySelectorAll('.ca-impact-row').length === 2);
  button('View recorded assignments').click();
  await wait(() => get('.ca-roster'));
  assert.ok(button('In scope · 2'));
  assert.equal(JSON.stringify(win.REPORT_DATA),before);
  assert.equal(win.location.hash,view);
});

test('removing a direct exclusion adds only the client lacking an equivalent requirement',async t => {
  const {get,status,row,button,wait,choose} = await simulate(t,data,'Block legacy authentication',0);
  assert.match(get('.ca-impact').textContent,/The excluded account is disabled/);
  assert.equal(get('.ca-impact-stats [data-impact="Gains coverage"] strong').textContent,'0');
  await includeDisabled(get,wait);
  assert.equal(get('.ca-impact-stats [data-impact="Gains coverage"] strong').textContent,'1');
  assert.equal(status('Recovery account'),'Gains coverage');
  assert.equal(status('Alex Morgan'),'No change');
  assert.equal(row('Recovery account').querySelector('.ca-impact-controls').textContent,'Added · Basic auth block · Other legacy');
  const diff = row('Recovery account').querySelector('.ca-diff');
  assert.match(diff.textContent,/ActiveSync.*Restricted accounts.*Block legacy authentication/);
  assert.match(diff.textContent,/Other legacy.*No matching requirement found.*Block legacy authentication/);
  await choose(1,'disable');
  assert.equal(status('Recovery account'),'No change');
  button('Exclusions').click();
  await wait(() => button('Simulate removing this exclusion'));
  button('Simulate removing this exclusion').click();
  await wait(() => get('.ca-impact-row'));
  assert.equal(status('Recovery account'),'Gains coverage');
});

test('removing a group exclusion respects a second exclusion and a group-granted role providing equivalent coverage',async t => {
  const input = structuredClone(data);
  const group = '22222222-2222-2222-2222-222222222222';
  const src = userSource(input);
  for (const row of src.rows) {
    if (row[0] === 'User' && row[2] !== 'Alex Morgan') row[src.headers.indexOf('GroupIds')] = group;
  }
  revise(input,'Require MFA for staff',d => {d.assignments.excludeUsers = ['55555555-5555-5555-5555-555555555555'];});
  revise(input,'Partner portal',d => {
    d.clients = ['all'];d.controls = ['mfa'];d.includeApps = ['All'];
  });
  const {row,status,choose,get,wait} = await simulate(t,input,'Require MFA for staff',1);
  await includeDisabled(get,wait);
  assert.equal(status('Recovery account'),'Gains coverage');
  assert.equal(status('Alex Morgan'),'Already covered');
  assert.match(row('Alex Morgan').textContent,/Coverage retained through Partner portal/);
  assert.equal(status('Morgan Patel'),'No change');
  assert.match(row('Morgan Patel').textContent,/Still excluded.*Direct user assignment/);
  await choose(2,'0');
  assert.equal(status('Morgan Patel'),'No change');
  assert.match(row('Morgan Patel').textContent,/Still excluded.*Support rotation/);
});

test('simulated losses distinguish an explicit block, an unsatisfiable mandatory legacy grant and a real alternative',async t => {
  for (const [name,controls,expected] of [
    ['MFA',['mfa'],'Still covered'],
    ['device',['compliantDevice'],'Still covered'],
    ['mandatory legacy denial',['mfa','compliantDevice'],'Still covered'],
    ['optional MFA',['mfa','customAlternative'],'Loses coverage'],
    ['explicit block',['block'],'Still covered'],
  ]) await t.test(name,async t => {
    const input = structuredClone(data);
    revise(input,'Partner portal',d => {
      d.clients = ['all'];d.controls = controls;d.includeApps = ['All'];
    });
    const {status,row} = await simulate(t,input);
    assert.equal(status('Alex Morgan'),expected);
    if (name === 'MFA') assert.match(row('Alex Morgan').textContent,/Partner portal \(MFA required\)/);
    if (name === 'explicit block') assert.match(row('Alex Morgan').textContent,/Partner portal \(explicit block\)/);
  });
});

test('the simulator limits app and platform changes to the removed slice and never counts the selected policy as its own backup',async t => {
  for (const [dimension,id] of [['Apps','Payroll'],['Platforms','windows']]) await t.test(dimension,async t => {
    const input = structuredClone(data);
    revise(input,'Require MFA for staff',d => {
      d.assignments.excludeGroups = [];
      d['exclude'+dimension] = [id];
    });
    revise(input,'Partner portal',d => {
      d.clients = ['all']; d.controls = ['mfa']; d.includeApps = ['All'];
      d[dimension === 'Apps' ? 'includeApps' : 'platforms'] = [id];
    });
    const {status,get,wait} = await simulate(t,input,'Require MFA for staff',0);
    await includeDisabled(get,wait);
    assert.equal(status('Alex Morgan'),'Already covered');
    assert.equal(status('Recovery account'),'Gains coverage');
  });
});

test('unknown or incomplete assignments and overlapping locations never produce a definite gain',async t => {
  for (const mode of ['membership','inventory','locations','guest']) await t.test(mode,async t => {
    const input = structuredClone(data);
    revise(input,'Require MFA for staff',d => {
      d.assignments.excludeGroups = [];
      if (mode === 'membership') d.assignments.excludeGroups = ['unreadable-group'];
      if (mode === 'locations') d.excludeLocations = ['branch','hq'];
      if (mode === 'guest') d.excludeGuests = {guestOrExternalUserTypes:'b2bCollaborationGuest'};
      if (mode === 'inventory') {
        d.assignments.excludeRoles = ['62e90394-69f5-4237-9190-012177145e10'];
        source(input).status = 'Partial';
      }
    });
    const {status} = await simulate(t,input,'Require MFA for staff',0);
    assert.equal(status('Alex Morgan'),'Needs verification');
  });
});

test('legacy outcomes count each account once, prefer direct denial and explain an unmet requirement',async t => {
  const input = structuredClone(data);
  revise(input,'Require MFA for staff',d => {d.clients = ['all'];});
  revise(input,'Pilot hardware keys',d => {d.clients = ['all'];});
  revise(input,'Managed devices',d => {d.clients = ['all'];});
  revise(input,'Partner portal',d => {d.clients = ['all'];});
  const {get,wait} = await candidate(t,input,view);
  await includeDisabled(get,wait);
  assert.doesNotMatch(get('.ca-matrix').textContent,/ActiveSync|Other legacy/);
  assert.match(legacy(get,'exchangeActiveSync').textContent,/3 of 3 blocked.*Direct block · 3/);
  assert.match(legacy(get,'other').textContent,/3 of 3 blocked.*Direct block · 2.*Unmet requirement · 1/);
  legacy(get,'other').click();
  await wait(() => get('.ca-legacy-detail article'));
  assert.match(get('.ca-legacy-detail article').textContent,/Recovery account.*Blocked by a requirement.*Basic authentication cannot satisfy/);
  assert.equal(get('.ca-matrix button[aria-pressed=true]'),null);
});

test('switching from legacy details to a modern cell replaces the explanation without a separate review link',async t => {
  const {get,wait,doc,button} = await candidate(t,data,view);
  await includeDisabled(get,wait);
  assert.match(legacy(get,'other').textContent,/2 of 3 blocked.*No block found for Recovery account \(disabled\)/);
  legacy(get,'other').click();
  await wait(() => get('.ca-legacy-detail article'));
  [...doc.querySelectorAll('.ca-legacy-detail .tabs button')].find(b => b.textContent === 'No block found · 1').click();
  await wait(() => doc.querySelectorAll('.ca-legacy-detail article').length === 1);
  assert.match(get('.ca-legacy-detail article').textContent,/recovery@example.test/);
  get('.ca-matrix button[aria-label^="Compliant device · Mobile"]').click();
  await wait(() => get('.ca-results h2')?.textContent.includes('Compliant device'));
  assert.equal(get('.ca-legacy-detail'),null);
  assert.equal(get('.ca-legacy-summary[aria-pressed=true]'),null);
  assert.equal(button('Review Browser MFA'),undefined);
});

test('legacy counts follow sign-in filters, keep report-only out until preview, and flag unknown conditions',async t => {
  const input = structuredClone(data);
  revise(input,'Block legacy authentication',d => { d.signInRisk = ['high']; });
  revise(input,'Pilot hardware keys',d => { d.clients = ['all']; });
  const {get,wait,win} = await candidate(t,input,view);
  await includeDisabled(get,wait);
  assert.match(legacy(get,'other').textContent,/0 of 3 blocked.*Conditional · 2.*No block found · 1/);
  const risk = get('.ca-scope label:nth-child(4) select');
  risk.value = 'high';
  risk.dispatchEvent(new win.Event('change',{bubbles:true}));
  await wait(() => legacy(get,'other')?.textContent.includes('2 of 3 blocked'));
  get('.ca-preview input').click();
  await wait(() => legacy(get,'other')?.textContent.includes('3 of 3 would be blocked'));
  assert.match(legacy(get,'other').textContent,/Direct block · 2.*Unmet requirement · 1/);
});

test('a missing directory shows scope only, with no invented account totals',async t => {
  const input = structuredClone(data);
  input.reportExtras.sources = input.reportExtras.sources.filter(s => s.fileName !== '05b-CA-User-Assignments.csv');
  const {get,wait,button} = await candidate(t,input,view);
  await wait(() => legacy(get,'other'));
  assert.match(get('.ca-legacy').textContent,/Policy scope only/);
  assert.equal(disabledToggle(get),null);
  assert.doesNotMatch(get('.ca-legacy').textContent,/of \d+ blocked/);
  assert.equal(get('.ca-matrix button[data-ca=Exceptions]').textContent,'Has exclusions');
  assert.equal(get('.ca-matrix button[data-ca=Broad]').textContent,'Required');
  assert.equal(get('.ca-matrix button[data-tone]'),null);
  button('Load user assignments').click();
  await wait(() => get('.ca-page').textContent.includes('User assignments unavailable'));
});

test('the summary keeps policy states fixed and groups the same filtered accounts by type and admin status',async t => {
  const {get,button,wait} = await candidate(t,mixedDirectory(),view);
  const values = selector => Object.fromEntries([...get(selector).querySelectorAll('dl > div')]
    .map(item => [item.querySelector('dt').textContent,Number(item.querySelector('dd').textContent)]));
  const policies = {Enabled:6,'Report-only':1,Disabled:1,'Enabled with exclusions':2};
  function check(total,members,guests,admins,others) {
    assert.deepEqual(values('.ca-policy-stats'),policies);
    assert.equal(get('.ca-account-stats header span').textContent,total+' of 3 selected');
    assert.deepEqual(values('.ca-account-stats'),{Members:members,Guests:guests,Admins:admins,'Non-admins':others});
  }
  check(2,1,1,2,0);
  get('.ca-preview input').click();
  await wait(() => get('.ca-preview input').checked);
  await includeDisabled(get,wait);
  check(3,1,2,2,1);
  button('Guests only').click();
  await wait(() => get('.ca-account-stats header span').textContent.startsWith('2 of'));
  check(2,0,2,1,1);
  button('By user').click();
  await wait(() => get('.ca-people'));
  button('Non-admins only').click();
  await wait(() => get('.ca-filters').textContent.includes('1 of 1 user'));
  check(1,0,1,0,1);
  button('By policy').click();
  await wait(() => button('All users · 1'));
  check(1,0,1,0,1);
  button('Simulate').click();
  await wait(() => get('.ca-impact'));
  disabledToggle(get).click();
  await wait(() => get('.ca-impact').textContent.includes('0 users checked'));
  check(0,0,0,0,0);
});

test('the account summary calls out unknowns without treating them as members or non-admins',async t => {
  const input = mixedDirectory(), src = userSource(input);
  const recovery = src.rows.find(r => r[2] === 'Recovery account');
  recovery[src.headers.indexOf('UserType')] = '';
  recovery[src.headers.indexOf('RoleInventory')] = 'Incomplete';
  const {get,wait} = await candidate(t,input,view);
  await includeDisabled(get,wait);
  const summary = get('.ca-account-stats');
  assert.equal(summary.querySelector('header span').textContent,'3 of 3 selected');
  assert.deepEqual([...summary.querySelectorAll('dd')].map(el => el.textContent),['1','1','2','0']);
  assert.match(summary.textContent,/1 with unknown account type.*1 with unverified admin status/);
});

test('admin filters follow direct and group grants across the four views, including disabled guests',async t => {
  const {get,button,wait} = await candidate(t,mixedDirectory(),view);
  const selected = () => get('.ca-admin-types [aria-pressed=true]').textContent;
  const mfa = () => modern(get,'MFA · Browser')?.textContent;
  await wait(() => mfa());
  assert.equal(selected(),'Both');
  assert.match(get('.ca-coverage-context').textContent,/2 of 3 directory accounts/);
  await includeDisabled(get,wait);
  assert.match(mfa(),/2 of 3 covered/);
  button('Admins only').click();
  await wait(() => mfa().includes('1 of 2 covered'));
  assert.match(get('.ca-coverage-context').textContent,/2 of 3 directory accounts/);
  assert.match(legacy(get,'other').textContent,/2 of 2 blocked/);
  modern(get,'MFA · Browser').click();
  await wait(() => get('.ca-modern-detail article'));
  assert.match(get('.ca-modern-detail').textContent,/Alex Morgan.*Admin · via group/);
  button('By user').click();
  await wait(() => get('.ca-people'));
  assert.equal(selected(),'Admins only');
  assert.match(button('Morgan Patel').textContent,/Admin · direct/);
  assert.equal(button('Recovery account'),undefined);
  button('Guests only').click();
  await wait(() => get('.ca-filters').textContent.includes('1 of 1 user'));
  button('Alex Morgan').click();
  await wait(() => get('.ca-person'));
  assert.match(get('.ca-person').textContent,/Global Administrator \(via Privileged operations\)/);
  button('Non-admins only').click();
  await wait(() => get('.ca-people'));
  assert.match(get('.ca-page').textContent,/Choose Both under Admin status/);
  assert.ok(button('Recovery account'));
  assert.equal(button('Alex Morgan'),undefined);
  button('By policy').click();
  await wait(() => button('All users · 1'));
  assert.equal(selected(),'Non-admins only');
  assert.ok(button('Excluded · 1'));
  button('Simulate a change').click();
  await wait(() => get('.ca-impact'));
  assert.match(get('.ca-impact').textContent,/1 user checked.*0 users would leave/);
  button('Admins only').click();
  await wait(() => get('.ca-impact').textContent.includes('1 user would leave'));
  assert.doesNotMatch(get('.ca-impact').textContent,/Recovery account/);
  get('.ca-admin-types button:last-child').click();
  await wait(() => get('.ca-impact').textContent.includes('2 users checked'));
  button('Coverage').click();
  await wait(() => mfa());
  assert.equal(selected(),'Both');
  assert.match(mfa(),/1 of 2 covered/);
  assert.match(legacy(get,'other').textContent,/1 of 2 blocked/);
});

test('a role unrelated to policy targeting counts and a user holding it through two paths counts once',async t => {
  const input = structuredClone(data), {headers,rows} = userSource(input);
  const role = rows.find(r => r[0] === 'Role');
  role[1] = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  role[2] = 'Directory Readers';
  rows.find(r => r[2] === 'Alex Morgan')[headers.indexOf('RoleIds')] = role[1];
  rows.find(r => r[2] === 'Morgan Patel')[headers.indexOf('RoleIds')] = '';
  const {get,button,wait} = await candidate(t,input,view);
  button('Admins only').click();
  await wait(() => modern(get,'MFA · Browser')?.textContent.includes('0 of 1 covered'));
  button('By user').click();
  await wait(() => button('Alex Morgan'));
  assert.match(button('Alex Morgan').textContent,/Admin · direct and group/);
  assert.equal(button('Morgan Patel'),undefined);
  button('Alex Morgan').click();
  await wait(() => get('.ca-person'));
  assert.match(get('.ca-person').textContent,/Directory Readers \(direct assignment, via Privileged operations\)/);
  button('Non-admins only').click();
  await wait(() => button('Morgan Patel'));
  assert.equal(button('Alex Morgan'),undefined);
});

for (const scenario of ['missing inventory column','unreadable role group','failed role inventory']) {
  test('unverified admin status stays out of non-admin totals with '+scenario,async t => {
    const input = structuredClone(data), {headers,rows} = userSource(input);
    const i = headers.indexOf('RoleInventory');
    rows.find(r => r[2] === 'Recovery account')[headers.indexOf('AccountEnabled')] = 'True';
    if (scenario === 'missing inventory column') {
      headers.splice(i,1);
      rows.forEach(row => row.splice(i,1));
    } else if (scenario === 'unreadable role group') {
      rows.find(r => r[2] === 'Privileged operations')[headers.indexOf('LookupStatus')] = 'Incomplete';
    } else {
      rows.forEach(row => {row[i] = 'Incomplete';});
    }
    const {get,button,wait} = await candidate(t,input,view);
    await wait(() => modern(get,'MFA · Browser'));
    assert.match(get('.ca-matrix').textContent,/1 account with unverified admin status included/);
    button('Non-admins only').click();
    await wait(() => get('.ca-page').textContent.includes('No confirmed non-admins'));
    assert.equal(get('.ca-matrix'),null);
    assert.match(get('.ca-page').textContent,/1 account with unverified admin status omitted/);
    button('Admins only').click();
    await wait(() => modern(get,'MFA · Browser'));
    assert.match(legacy(get,'other').textContent,/2 of 2 blocked/);
    button('By user').click();
    await wait(() => get('.ca-people'));
    assert.equal(button('Recovery account'),undefined);
    get('.ca-admin-types button:last-child').click();
    await wait(() => button('Recovery account'));
    assert.match(button('Recovery account').textContent,/Admin status unknown/);
  });
}

test('a partner group from another tenant is named and leaves admin status verified (#1290)',async t => {
  const input = structuredClone(data), {headers,rows} = userSource(input);
  const partner = rows.find(r => r[2] === 'Privileged operations');
  partner[headers.indexOf('LookupStatus')] = 'ExternalPrincipal';
  rows.forEach(row => {if (row[0] === 'User') row[headers.indexOf('GroupIds')] = '';});
  const {get,button,wait} = await candidate(t,input,view);
  button('By user').click();
  await wait(() => button('Alex Morgan'));
  assert.match(get('.ca-partner-groups').textContent,/A partner group holds directory\s+roles here: Privileged operations/);
  assert.doesNotMatch(get('.ca-page').textContent,/unverified admin status|Admin status unknown|Partial directory snapshot/);
  assert.match(button('Morgan Patel').textContent,/Admin · direct/);
  button('Alex Morgan').click();
  await wait(() => get('.ca-user-policies'));
  assert.doesNotMatch(get('.ca-user-policies').textContent,/Verify inclusion by Role/);
});

function mixedDirectory() {
  const input = structuredClone(data), src = userSource(input);
  for (const row of src.rows) {
    if (row[0] !== 'User') continue;
    row[src.headers.indexOf('UserType')] = row[2] === 'Morgan Patel' ? 'MEMBER' : ' guest ';
  }
  return input;
}

test('member and guest selections follow the reviewer across all four views and combine with disabled accounts',async t => {
  const {get,doc,button,wait} = await candidate(t,mixedDirectory(),view);
  const type = () => get('.ca-account-types [aria-pressed=true]').textContent;
  const mfa = () => modern(get,'MFA · Browser')?.textContent;
  await wait(() => mfa());
  assert.equal(type(),'Both');
  assert.match(mfa(),/1 of 2 covered/);
  modern(get,'MFA · Browser').click();
  await wait(() => get('.ca-modern-detail article'));
  button('Members only').click();
  await wait(() => mfa().includes('1 of 1 covered'));
  assert.match(get('.ca-modern-detail article').textContent,/Morgan Patel/);
  assert.doesNotMatch(get('.ca-modern-detail').textContent,/Alex Morgan/);
  button('Guests only').click();
  await wait(() => mfa().includes('0 of 1 covered'));
  assert.match(get('.ca-modern-detail article').textContent,/Alex Morgan.*Guest.*Excluded/);
  assert.match(legacy(get,'other').textContent,/1 of 1 blocked/);
  await includeDisabled(get,wait);
  assert.match(mfa(),/1 of 2 covered/);
  assert.match(legacy(get,'other').textContent,/1 of 2 blocked.*Recovery account/);
  legacy(get,'other').click();
  await wait(() => get('.ca-legacy-detail article'));
  assert.equal(doc.querySelectorAll('.ca-legacy-detail article').length,2);
  button('By user').click();
  await wait(() => get('.ca-people'));
  assert.equal(type(),'Guests only');
  assert.match(get('.ca-filters').textContent,/2 of 2 users/);
  assert.doesNotMatch(get('.ca-people').textContent,/Morgan Patel/);
  button('Alex Morgan').click();
  await wait(() => get('.ca-person'));
  button('Members only').click();
  await wait(() => get('.ca-people'));
  assert.equal(get('.ca-person'),null);
  assert.match(get('.ca-people').textContent,/Morgan Patel/);
  assert.match(get('.ca-page').textContent,/The selected account is a guest. Choose Both/);
  button('By policy').click();
  await wait(() => button('All users · 1'));
  assert.equal(type(),'Members only');
  assert.ok(button('Excluded · 0'));
  button('Guests only').click();
  await wait(() => button('All users · 2'));
  assert.ok(button('Excluded · 1'));
  assert.ok(button('Partial · 1'));
  assert.doesNotMatch(get('.ca-roster').textContent,/Morgan Patel/);
  button('Simulate a change').click();
  await wait(() => get('.ca-impact'));
  assert.equal(type(),'Guests only');
  assert.match(get('.ca-impact').textContent,/2 users checked.*1 user would leave/);
  assert.doesNotMatch(get('.ca-impact').textContent,/Morgan Patel/);
  button('Both').click();
  await wait(() => get('.ca-impact').textContent.includes('3 users checked'));
  assert.match(get('.ca-impact').textContent,/2 users would leave/);
  disabledToggle(get).click();
  await wait(() => get('.ca-impact').textContent.includes('2 users checked'));
  button('Members only').click();
  await wait(() => get('.ca-impact').textContent.includes('1 user checked'));
  button('Coverage').click();
  await wait(() => mfa());
  assert.equal(type(),'Members only');
  assert.equal(disabledToggle(get).checked,false);
  assert.match(mfa(),/1 of 1 covered/);
});

test('type changes preserve a simulated exclusion and remove an out-of-scope inspected user',async t => {
  const {get,button,wait,row} = await simulate(t,mixedDirectory(),'Block legacy authentication',0);
  await includeDisabled(get,wait);
  row('Recovery account').querySelector('button').click();
  await wait(() => get('.ca-person'));
  button('Members only').click();
  await wait(() => get('.ca-impact'));
  assert.equal(get('.ca-person'),null);
  assert.equal(get('.ca-simulation label:nth-child(2) select').value,'remove');
  assert.match(get('.ca-impact').textContent,/1 user checked.*The excluded account is a guest. Choose Both.*0 users would enter/);
  button('Guests only').click();
  await wait(() => row('Recovery account'));
  assert.match(get('.ca-impact').textContent,/2 users checked.*1 user would enter/);
  assert.match(row('Recovery account').textContent,/Guest.*Account disabled.*Gains coverage/);
});

test('unknown account types are identified in Both and never inferred from an address or policy target',async t => {
  const input = mixedDirectory(), src = userSource(input);
  const alex = src.rows.find(r => r[2] === 'Alex Morgan');
  alex[src.headers.indexOf('UserType')] = '';
  alex[src.headers.indexOf('UserPrincipalName')] = 'alex_partner.example#EXT#@example.test';
  const {get,button,wait} = await candidate(t,input,view);
  await wait(() => modern(get,'MFA · Browser'));
  assert.match(get('.ca-matrix').textContent,/1 account with unknown type included/);
  button('Guests only').click();
  await wait(() => get('.ca-page').textContent.includes('The only matching account is disabled'));
  button('Members only').click();
  await wait(() => modern(get,'MFA · Browser'));
  assert.match(modern(get,'MFA · Browser').textContent,/1 of 1 covered/);
  assert.match(get('.ca-legacy').textContent,/1 account with unknown type omitted/);
  button('By user').click();
  await wait(() => get('.ca-people'));
  assert.equal(button('Alex Morgan'),undefined);
  button('Both').click();
  await wait(() => button('Alex Morgan'));
  assert.match(button('Alex Morgan').textContent,/Type unknown/);
});

test('an empty account type stays selectable without falling back to the whole directory',async t => {
  const {get,button,wait} = await candidate(t,data,view);
  button('Guests only').click();
  await wait(() => get('.ca-page').textContent.includes('No guests match this assignment'));
  assert.equal(get('.ca-legacy-summary'),null);
  button('By user').click();
  await wait(() => get('.ca-people'));
  assert.equal(get('.ca-people button'),null);
  button('By policy').click();
  await wait(() => button('All users · 0'));
  button('Simulate').click();
  await wait(() => get('.ca-impact'));
  assert.match(get('.ca-impact').textContent,/0 users checked/);
  button('Members only').click();
  await wait(() => get('.ca-impact').textContent.includes('2 users checked'));
});

test('account scope follows the user across all four tabs and filters search, policy counts and simulation totals',async t => {
  const {button,doc,get,wait,win} = await candidate(t,data,view);
  button('By user').click();
  await wait(() => get('.ca-people'));
  assert.equal(disabledToggle(get).checked,false);
  assert.equal(doc.querySelectorAll('.ca-people button').length,2);
  assert.equal(button('Recovery account'),undefined);
  const input = get('.ca-page input[type=search]');
  Object.getOwnPropertyDescriptor(win.HTMLInputElement.prototype,'value').set.call(input,'recovery@');
  input.dispatchEvent(new win.Event('input',{bubbles:true}));
  await wait(() => get('.ca-filters [role=status]').textContent === '0 of 2 users');
  await includeDisabled(get,wait);
  assert.equal(get('.ca-filters [role=status]').textContent,'1 of 3 users');
  button('Recovery account').click();
  await wait(() => get('.ca-person'));
  disabledToggle(get).click();
  await wait(() => get('.ca-people'));
  assert.equal(get('.ca-person'),null);
  assert.equal(button('Recovery account'),undefined);
  button('By policy').click();
  await wait(() => button('All users · 2'));
  assert.equal(disabledToggle(get).checked,false);
  assert.ok(button('Excluded · 0'));
  await includeDisabled(get,wait);
  assert.ok(button('Excluded · 1'));
  assert.ok(button('Partial · 1'));
  button('Simulate a change').click();
  await wait(() => get('.ca-impact'));
  assert.equal(disabledToggle(get).checked,true);
  assert.match(get('.ca-impact').textContent,/3 users checked/);
  const change = get('.ca-simulation label:nth-child(2) select');
  change.value = 'remove';
  change.dispatchEvent(new win.Event('change',{bubbles:true}));
  const gains = () => get('.ca-impact-stats [data-impact="Gains coverage"] strong')?.textContent;
  await wait(() => gains() === '1');
  button('Recovery account').click();
  await wait(() => get('.ca-person'));
  disabledToggle(get).click();
  await wait(() => gains() === '0');
  assert.equal(get('.ca-person'),null);
  assert.equal(change.value,'remove');
  assert.match(get('.ca-impact').textContent,/2 users checked.*excluded account is disabled.*0 users would enter/);
  assert.doesNotMatch(get('.ca-impact').textContent,/Recovery account/);
  button('Coverage').click();
  await wait(() => legacy(get,'other'));
  assert.equal(disabledToggle(get).checked,false);
  assert.match(legacy(get,'other').textContent,/2 of 2 blocked/);
  assert.match(modern(get,'MFA · Browser').textContent,/1 of 2 covered/);
});

test('a policy audience drops a hidden profile without losing the chosen policy or search',async t => {
  const {get,button,wait,win} = await byPolicy(t,data,'Managed devices');
  await includeDisabled(get,wait);
  const box = get('.ca-audience input[type=search]');
  Object.getOwnPropertyDescriptor(win.HTMLInputElement.prototype,'value').set.call(box,'recovery@');
  box.dispatchEvent(new win.Event('input',{bubbles:true}));
  await wait(() => get('.ca-audience [role=status]').textContent === '1 user');
  button('Recovery account').click();
  await wait(() => get('.ca-person'));
  disabledToggle(get).click();
  await wait(() => get('.ca-audience'));
  assert.equal(get('.ca-policy-select select').value,'policy-Managed devices');
  assert.equal(get('.ca-audience input[type=search]').value,'recovery@');
  assert.ok(button('All users · 2'));
  assert.ok(button('In scope · 2'));
  assert.equal(get('.ca-roster'),null);
  await includeDisabled(get,wait);
  assert.ok(button('Recovery account'));
  assert.equal(get('.ca-person'),null);
});

test('a fully disabled snapshot still has working account filters and zero policy and impact counts',async t => {
  const input = structuredClone(data), src = userSource(input);
  for (const row of src.rows) if (row[0] === 'User') row[src.headers.indexOf('AccountEnabled')] = 'False';
  const {button,get,wait,doc} = await candidate(t,input,view);
  button('By user').click();
  await wait(() => get('.ca-people'));
  assert.equal(doc.querySelectorAll('.ca-people button').length,0);
  assert.match(get('.ca-coverage-context').textContent,/0 of 3 directory accounts/);
  button('By policy').click();
  await wait(() => button('All users · 0'));
  assert.ok(button('In scope · 0'));
  assert.ok(button('Excluded · 0'));
  button('Simulate').click();
  await wait(() => get('.ca-impact'));
  assert.match(get('.ca-impact').textContent,/0 users checked/);
  assert.equal(get('.ca-impact-row'),null);
  await includeDisabled(get,wait);
  assert.equal(doc.querySelectorAll('.ca-impact-row').length,3);
  button('By user').click();
  await wait(() => get('.ca-people'));
  assert.equal(doc.querySelectorAll('.ca-people button').length,3);
});

test('one disabled-account toggle updates both client panels and the selected account list',async t => {
  const {get,doc,wait,button} = await candidate(t,data,view);
  await wait(() => legacy(get,'other'));
  assert.equal(doc.querySelectorAll('.ca-include-disabled input').length,1);
  assert.equal(disabledToggle(get).checked,false);
  assert.match(get('.ca-matrix').textContent,/1 disabled account omitted/);
  assert.match(get('.ca-legacy').textContent,/1 disabled account omitted/);
  assert.match(modern(get,'MFA · Browser').textContent,/1 of 2 covered/);
  assert.match(modern(get,'MFA · Mobile & desktop').textContent,/1 of 2 covered/);
  assert.match(legacy(get,'exchangeActiveSync').textContent,/2 of 2 blocked/);
  assert.match(legacy(get,'other').textContent,/2 of 2 blocked/);
  assert.equal(get('.ca-legacy-gap'),null);
  modern(get,'Compliant device · Mobile & desktop').click();
  await wait(() => get('.ca-modern-detail article'));
  assert.doesNotMatch(get('.ca-modern-detail').textContent,/Recovery account/);
  await includeDisabled(get,wait);
  assert.match(get('.ca-modern-total').textContent,/3 of 3 covered/);
  assert.match(get('.ca-modern-detail').textContent,/Recovery account.*Account disabled/);
  assert.match(modern(get,'MFA · Browser').textContent,/2 of 3 covered/);
  assert.match(modern(get,'MFA · Mobile & desktop').textContent,/2 of 3 covered/);
  assert.match(legacy(get,'exchangeActiveSync').textContent,/3 of 3 blocked/);
  assert.match(legacy(get,'other').textContent,/2 of 3 blocked.*Recovery account/);
  legacy(get,'other').click();
  await wait(() => get('.ca-legacy-detail article'));
  get('.ca-legacy-detail .tabs button:nth-child(2)').click();
  await wait(() => doc.querySelectorAll('.ca-legacy-detail article').length === 1);
  assert.match(get('.ca-legacy-detail article').textContent,/Recovery account/);
  disabledToggle(get).click();
  await wait(() => doc.querySelectorAll('.ca-legacy-detail article').length === 2);
  assert.doesNotMatch(get('.ca-legacy-detail').textContent,/Recovery account/);
  assert.equal(get('.ca-legacy-gap'),null);
  assert.match(modern(get,'MFA · Browser').textContent,/1 of 2 covered/);
  await includeDisabled(get,wait);
  button('Policies').click();
  await wait(() => get('.ca-inventory'));
  button('Coverage').click();
  await wait(() => legacy(get,'other'));
  assert.equal(disabledToggle(get).checked,true);
  assert.equal(get('.ca-preview input').checked,false);
  assert.match(legacy(get,'other').textContent,/2 of 3 blocked/);
});

test('a directory of disabled users stays available and unknown account states remain in scope',async t => {
  const input = structuredClone(data);
  const src = userSource(input), index = src.headers.indexOf('AccountEnabled');
  const users = src.rows.filter(r => r[0] === 'User');
  users.forEach(row => { row[index] = 'false'; });
  const all = await candidate(t,structuredClone(input),view);
  await all.wait(() => all.get('.ca-page').textContent.includes('All matching accounts are disabled'));
  assert.equal(all.get('.ca-legacy-summary'),null);
  disabledToggle(all.get).click();
  await all.wait(() => modern(all.get,'MFA · Browser'));
  assert.match(all.get('.ca-matrix').textContent,/3 disabled accounts included/);
  assert.match(legacy(all.get,'other').textContent,/2 of 3 blocked/);
  users[0][index] = '';
  const {get,wait} = await candidate(t,input,view);
  await wait(() => modern(get,'MFA · Browser'));
  assert.match(modern(get,'MFA · Browser').textContent,/of 1 covered/);
  assert.match(legacy(get,'other').textContent,/of 1 blocked/);
  assert.match(get('.ca-legacy').textContent,/2 disabled accounts omitted/);
});

test('modern coverage searches beyond the first scan batch and builds policy details on demand',async t => {
  const input = structuredClone(data), src = userSource(input);
  const alex = src.rows.find(row => row[2] === 'Alex Morgan');
  for (let i=0;i<505;i++) {
    const row = [...alex];
    row[1] = '22222222-3333-4444-5555-'+String(i).padStart(12,'0');
    row[2] = 'Example '+i;
    row[3] = 'person'+i+'@example.test';
    src.rows.push(row);
  }
  src.rowCount = src.rows.length;
  const {get,doc,wait,win} = await candidate(t,input,view);
  await wait(() => modern(get,'MFA · Browser'));
  assert.match(modern(get,'MFA · Browser').textContent,/1 of 507 covered.*506 excluded/);
  modern(get,'MFA · Browser').click();
  await wait(() => get('.ca-modern-detail article'));
  assert.equal(doc.querySelectorAll('.ca-modern-detail article').length,20);
  assert.equal(get('.ca-modern-detail article .ca-policy'),null);
  get('.ca-modern-detail .ca-filters button:last-child').click();
  await wait(() => get('.ca-modern-detail .ca-filters').textContent.includes('21–40'));
  const box = get('.ca-modern-detail input[type=search]');
  Object.getOwnPropertyDescriptor(win.HTMLInputElement.prototype,'value').set.call(box,'PERSON504@');
  box.dispatchEvent(new win.Event('input',{bubbles:true}));
  await wait(() => doc.querySelectorAll('.ca-modern-detail article').length === 1);
  assert.match(get('.ca-modern-detail article').textContent,/person504@example/);
  get('.ca-modern-detail article summary').click();
  await wait(() => get('.ca-modern-detail article .ca-policy'));
  assert.equal(win.location.hash,view);
});

test('modern drilldown opens gaps first, explains the group exclusion and links to the account',async t => {
  const {get,wait,doc,win} = await candidate(t,data,view);
  await wait(() => modern(get,'MFA · Browser'));
  modern(get,'MFA · Browser').click();
  await wait(() => get('.ca-modern-detail article'));
  assert.equal(get('.ca-modern-detail .tabs [aria-pressed=true]').textContent,'Not covered · 1');
  assert.equal(doc.querySelectorAll('.ca-modern-detail article').length,1);
  assert.match(get('.ca-modern-detail article').textContent,/Alex Morgan.*Excluded.*Require MFA for staff.*Excluded by Group · Support rotation/);
  get('.ca-modern-detail article .shell-link').click();
  await wait(() => get('.ca-person'));
  assert.match(get('.ca-person').textContent,/Alex Morgan/);
  assert.equal(win.location.hash,view);
});

test('alternative mandatory role coverage resolves a group exclusion, counts once and respects assignment scope',async t => {
  const input = structuredClone(data);
  revise(input,'Partner portal',d => {
    d.controls = ['mfa','domainJoinedDevice'];
    d.includeApps = ['All'];
    d.operator = 'AND';
  });
  const {get,wait,win,doc} = await candidate(t,input,view);
  const browser = () => modern(get,'MFA · Browser');
  const mobile = () => modern(get,'MFA · Mobile & desktop');
  await wait(() => browser());
  assert.equal(browser().textContent,'2 of 2 covered');
  assert.match(mobile().textContent,/1 of 2 covered.*1 excluded/);
  browser().click();
  await wait(() => get('.ca-modern-detail article'));
  assert.equal(doc.querySelectorAll('.ca-modern-detail article').length,2);
  const alex = get('.ca-modern-detail article');
  assert.match(alex.textContent,/Alex Morgan.*Covered.*Partner portal.*Global Administrator \(via Privileged operations\)/);
  alex.querySelector('summary').click();
  await wait(() => alex.textContent.includes('Require MFA for staff'));
  assert.match(alex.textContent,/Excluded by Group · Support rotation/);
  const assignment = get('.ca-scope select');
  assignment.value = [...assignment.options].find(o => o.textContent.includes('Support rotation')).value;
  assignment.dispatchEvent(new win.Event('change',{bubbles:true}));
  await wait(() => browser()?.textContent.includes('1 of 1 covered'));
  assert.match(mobile().textContent,/0 of 1 covered.*1 excluded/);
  assert.match(legacy(get,'other').textContent,/1 of 1 blocked/);
  assert.equal(doc.querySelectorAll('.ca-modern-detail article').length,1);
});

test('modern coverage keeps report-only and optional grants separate and recalculates when preview changes',async t => {
  const {get,wait} = await candidate(t,data,view);
  const strength = () => modern(get,'Authentication strength · Browser');
  await includeDisabled(get,wait);
  assert.match(strength().textContent,/0 of 3 covered.*3 report-only/);
  const hybrid = modern(get,'Hybrid joined device · Browser');
  assert.match(hybrid.textContent,/0 of 3 covered.*2 optional.*1 not targeted/);
  hybrid.click();
  await wait(() => get('.ca-modern-detail article'));
  assert.match(get('.ca-modern-detail').textContent,/Optional grant.*another grant.*Not targeted.*Outside the assigned audience/);
  strength().click();
  await wait(() => get('.ca-modern-detail article [data-result=report]'));
  get('.ca-preview input').click();
  await wait(() => strength()?.textContent.includes('3 of 3 would be covered'));
  assert.match(modern(get,'MFA · Browser').textContent,/3 of 3 would be covered/);
  assert.match(modern(get,'MFA · Mobile & desktop').textContent,/2 of 3 would be covered/);
  assert.match(get('.ca-modern-detail article').textContent,/Would be covered.*Pilot hardware keys/);
  get('.ca-preview input').click();
  await wait(() => get('.ca-modern-detail article [data-result=report]'));
});

test('modern scope distinguishes conditional requirements from a definite block and resets the account list',async t => {
  const input = structuredClone(data);
  revise(input,'Managed devices',d => {d.includeApps = ['Partner portal'];});
  const {get,wait,win,button} = await candidate(t,input,view);
  const mobile = () => modern(get,'Compliant device · Mobile & desktop');
  const setScope = (index,value) => {
    const field = get('.ca-scope label:nth-child('+index+') select');
    field.value = value;
    field.dispatchEvent(new win.Event('change',{bubbles:true}));
  };
  await wait(() => mobile());
  assert.match(mobile().textContent,/0 of 2 covered.*2 conditional/);
  mobile().click();
  await wait(() => get('.ca-modern-detail article [data-result=conditional]'));
  assert.match(get('.ca-modern-detail article').textContent,/Selected apps · Partner portal/);
  setScope(2,'Partner portal');
  await wait(() => mobile()?.textContent.includes('2 of 2 covered'));
  assert.match(modern(get,'Session controls · Mobile & desktop').textContent,/2 of 2 covered/);
  setScope(4,'high');
  await wait(() => modern(get,'Block access · Browser')?.textContent.includes('2 of 2 blocked'));
  assert.match(modern(get,'MFA · Browser').textContent,/0 of 2 covered.*2 blocked instead/);
  modern(get,'MFA · Browser').click();
  await wait(() => get('.ca-modern-detail article [data-result=blocked]'));
  assert.match(get('.ca-modern-detail article').textContent,/Access blocked.*Block high-risk browser sign-ins/);
  button('Reset scope').click();
  await wait(() => get('.ca-modern-detail article [data-result=excluded]'));
  assert.match(modern(get,'Block access · Browser').textContent,/0 of 2 blocked.*2 conditional/);
  modern(get,'Block access · Browser').click();
  await wait(() => get('.ca-modern-detail article')?.textContent.includes('Sign-in risk · high'));
  setScope(4,'low');
  await wait(() => get('.ca-modern-detail article')?.textContent.includes('Sign-in risk is set to low. This policy targets high.'));
});

test('modern missing evidence stays out of both confirmed coverage and known gaps',async t => {
  const input = structuredClone(data);
  source(input).status = 'Partial';
  userSource(input).status = 'Partial';
  revise(input,'Require MFA for staff',d => {d.assignments.excludeGroups = ['unresolved'];});
  const {get,wait} = await candidate(t,input,view);
  await wait(() => modern(get,'MFA · Browser'));
  assert.match(get('.ca-matrix').textContent,/Partial directory/);
  assert.match(modern(get,'MFA · Browser').textContent,/0 of 2 covered.*2 to verify/);
  assert.match(modern(get,'Compliant device · Browser').textContent,/0 of 2 covered.*2 to verify/);
  assert.match(modern(get,'Compliant device · Mobile & desktop').textContent,/2 of 2 covered/);
  modern(get,'MFA · Browser').click();
  await wait(() => get('.ca-modern-detail article'));
  assert.match(get('.ca-modern-detail').textContent,/Needs verification · 2.*Verify exclusion by Group · unresolved/);
  assert.doesNotMatch(get('.ca-modern-detail .tabs').textContent,/Not covered/);
});

test('Policies uses aligned expandable rows with a direct audience action',async t => {
  const {get,wait,button,doc} = await candidate(t,data,view);
  button('Policies').click();
  await wait(() => get('.ca-inventory article'));
  assert.equal(doc.querySelectorAll('.ca-inventory article').length,8);
  const row = [...doc.querySelectorAll('.ca-inventory article')].find(r => r.textContent.includes('Block legacy authentication'));
  assert.match(row.querySelector('summary').textContent,/Block legacy authentication.*All users.*1 exclusion.*Policy enabled/);
  row.querySelector('summary').click();
  assert.ok(row.querySelector('details[open] .ex-pairs'));
  row.querySelector('button[aria-label="View users for Block legacy authentication"]').click();
  await wait(() => get('.ca-roster'));
  assert.doesNotMatch(get('.ca-roster').textContent,/Recovery account/);
  await includeDisabled(get,wait);
  assert.match(get('.ca-roster').textContent,/Recovery account.*User excluded/);
});

test('Policy card spells out every condition and control, and the source record indents the policy snapshot',async t => {
  const input = structuredClone(data);
  revise(input,'Block legacy authentication',d => {
    d.restrictions = {authenticationFlows:{transferMethods:'deviceCodeFlow,authenticationTransfer'},
      devices:{deviceFilter:{mode:'exclude',rule:'device.isCompliant -eq True'}}};
    d.excludeGuests = {guestOrExternalUserTypes:'internalGuest,b2bCollaborationGuest',externalTenants:{membershipKind:'all'}};
    d.locations = ['All']; d.excludeLocations = ['AllTrusted'];
    d.platforms = ['all']; d.excludePlatforms = ['iOS'];
  });
  const {get,wait,button,doc} = await byPolicy(t,input);
  const card = get('.ca-policy-select .ca-policy');
  const section = title => card.querySelector('section[aria-label="'+title+'"]').textContent;
  assert.deepEqual([...card.querySelectorAll('.ca-policy-details h4')].map(h => h.textContent),
    ['Users','Target resources','Network','Conditions','Grant','Session','Policy']);
  assert.match(section('Users'),/IncludeAll usersExclude.*User · recovery@example\.test.*Guests · Local guest users, B2B collaboration guest users · All external organizations/);
  assert.match(section('Target resources'),/IncludeAll resourcesExcludeNone/);
  assert.match(section('Network'),/IncludeAny network or locationExcludeAll trusted networks and locations/);
  const conditions = section('Conditions');
  assert.match(conditions,/User riskNot configured.*Sign-in riskNot configured/);
  assert.match(conditions,/Device platformsAny deviceExcluded platformsiOS/);
  assert.match(conditions,/Client appsActiveSync.*Other legacy/);
  assert.match(conditions,/Filter for devicesExclude devices matching · device\.isCompliant -eq True/);
  assert.match(conditions,/Authentication flowsDevice code flow.*Authentication transfer/);
  assert.doesNotMatch(card.textContent,/[{}]|transferMethods/);
  assert.match(section('Grant'),/AccessBlock access/);
  assert.match(section('Session'),/ControlsNone/);
  assert.match(section('Policy'),/StateEnabled.*Created.*Modified.*Policy IDpolicy-Block legacy authentication/);
  [...card.querySelectorAll('button')].find(b => b.textContent.startsWith('Source record')).click();
  await wait(() => get('.assess-inspector .assess-json'));
  const json = get('.assess-inspector .assess-json').textContent;
  assert.match(json,/^\{\n {2}"version": 1,/);
  assert.match(json,/\n {6}"transferMethods": "deviceCodeFlow,authenticationTransfer"/);
  assert.equal(doc.querySelectorAll('.assess-inspector .assess-json').length,1);
});

test('Policy card humanizes grant choices and session controls',async t => {
  const {get} = await byPolicy(t,data,'Managed devices');
  const card = get('.ca-policy-select .ca-policy');
  assert.match(card.querySelector('summary').textContent,/Session Sign-in frequency · every 8 hours/);
  assert.match(card.querySelector('section[aria-label="Grant"]').textContent,/AccessGrant accessRequireCompliant device/);
  assert.match(card.querySelector('section[aria-label="Session"]').textContent,/Sign-in frequency · every 8 hours/);
});
