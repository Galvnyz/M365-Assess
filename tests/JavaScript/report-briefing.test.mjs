import test from 'node:test';
import assert from 'node:assert/strict';
import {candidate, fixture} from './parity/candidate.mjs';

test('B01 B02 B03 — work and scores reconcile even after accepting a risk and moving the last item', async t => {
  const data = fixture();
  const {get,win,ReportModel,ReportBriefing} = await candidate(t,data);
  const model = ReportModel.create(data);
  const view = ReportBriefing.project(model);
  assert.equal(get('.brief-home h1').textContent,'Internal app grants');
  assert.equal(get('.brief-priority').textContent.includes('Admin MFA Method Strength'),false);
  assert.match(get('.inconclusive').textContent,/incomplete/);
  assert.equal(view.selected.length,1);
  assert.equal(view.observed.length,4);
  assert.equal(view.readiness.length,5);
  assert.equal(view.quick.length,0);
  assert.equal(view.manual.length,0);
  assert.equal(view.licensed.length,1);
  const id = model.open[0].instanceId;
  const changed = ReportModel.create(data,{overrides:{roadmapOverrides:{[id]:'now'}}});
  assert.equal(ReportBriefing.project(changed).lane,'now');
  assert.deepEqual(model.totals.observed,changed.totals.observed);
  assert.equal(win.REPORT_DATA.findings[0].status,'Fail');
  assert.equal(model.totals.observed.percent,50);
  assert.equal(model.totals.readiness.percent,40);
});

test('B01 B07 — an empty assessment and a hunt without configuration rows never imply a pass', async t => {
  const empty = {findings:[], indicators:[], frameworks:[]};
  const {get,ReportModel,ReportBriefing} = await candidate(t,empty);
  assert.match(get('h1').textContent,/No configuration checks/);
  const state = data => ReportBriefing.hunt(ReportModel.create(data)).state;
  assert.equal(state(empty),'absent');
  assert.equal(state({...empty,indicators:[{status:'Pass'}]}),'clear');
  assert.equal(state({...empty,indicators:[{status:'Skipped'}]}),'inconclusive');
  assert.equal(state({...empty,indicators:[{status:'Pass'}],collection:{collectors:[{Section:'Compromise', Status:'Partial'}]}}),'inconclusive');
  const hunt = {...empty, indicators:fixture().indicators};
  assert.equal(state(hunt),'detected');
  const model = ReportModel.create(hunt);
  assert.equal(model.totals.observed.percent,null);
  assert.equal(model.open.length,0);
  assert.equal(model.totals.total,0);
  assert.equal(ReportBriefing.events(hunt.indicators[0]).samples.length,1);
  const panel = await candidate(t,hunt,'#compromise-indicators');
  assert.match(panel.get('main').textContent,/Showing 1 of 2 events/);
  assert.match(panel.get('table').textContent,/Sample event/);
});

test('B02 B03 B04 — custom framework order, zero peer average and secure score history survive', async t => {
  const data = fixture();
  data.headlineFrameworks = ['missing','nist-800-53','cis-m365-v6'];
  data.score = [{Percentage:0, AverageComparativeScore:0, MicrosoftScore:0, CustomerScore:0, CreatedDateTime:'2026-02-02'},
    {Percentage:1, CreatedDateTime:'2026-02-01'}];
  const {get,doc,button,wait} = await candidate(t,data,'#scoring');
  assert.equal(get('select').value,'nist-800-53');
  assert.match(get('main').textContent,/Peer average 0%/);
  assert.match(get('main').textContent,/Customer-earned 0/);
  assert.ok(get('polyline'));
  assert.equal(doc.querySelectorAll('.brief-stat-grid button').length,5);
  button('Security Risk').click();
  await wait(() => get('nav [aria-current]').textContent === 'Explore');
});

test('B05 B06 — shared area membership, undercoverage and curated exposures use separate scopes', async t => {
  const data = fixture();
  data.findings[3].criticalExposure = true;
  data.findings[3].severity = 'low';
  const {doc,get,ReportModel,reportViews,ReportBriefing} = await candidate(t,data,'#overview');
  const model = ReportModel.create(data);
  assert.equal(doc.querySelectorAll('.brief-stat-grid:first-of-type > section').length,7);
  assert.match(get('main').textContent,/Missing sections/);
  const areas = reportViews.areas(model);
  assert.deepEqual([...areas.find(a => a.id === 'admin').ids],[model.findings[0].instanceId]);
  assert.ok(ReportBriefing.project(model).exposure.includes(model.findings[3]));
});

// Independent of source order, report mode, repeated subchecks and presentation edits.
test('B01 — group risk across workloads and explain each tie without counting reviews as measured failures', async t => {
  const data = fixture();
  data.assessmentDecisions = null;
  const row = (checkId,status = 'Fail',extras = {}) =>
    ({checkId,setting:checkId,status,severity:'critical',lane:'now',domain:'Identity',...extras});
  data.findings = [
    row('DEFENDER-REALTIMESCAN-001.1'), row('POWERBI-AUTH-002.1','Review'),
    row('POWERBI-AUTH-003.1','Review'), row('ENTRA-ENTAPP-010.1','Warning'),
    row('SPO-AUTH-001.1','Fail',{domain:'SharePoint'}), row('CA-SIGNINRISK-001.1'),
    row('CA-SIGNINRISK-001.2'), row('CA-MFA-ADMIN-001.1'),
    row('ENTRA-BREAKGLASS-001.1','Warning',{criticalExposure:true}),
    row('CA-MFA-ALL-001.1','Fail',{lane:'soon'}), row('ENTRA-ADMIN-003.1','Unknown'),
    row('IOC-FAKE-001.1'),
  ];
  const {doc,get,wait,ReportModel,ReportBriefing} = await candidate(t,data);
  const project = items => ReportBriefing.project(ReportModel.create({...data,findings:items}));
  for (const items of [data.findings,[...data.findings].reverse()]) {
    const view = project(items);
    assert.deepEqual(Array.from(view.priorities,g => g.key),['admin','signin','apps']);
    assert.deepEqual(Array.from(view.priorities,g => g.distinct),[2,2,1]);
    assert.equal(view.selected.length,9);
    assert.equal(view.otherCritical.length,1);
    assert.equal(view.otherCritical[0].checkId,'DEFENDER-REALTIMESCAN-001.1');
    const all = [...view.priorities.flatMap(g => g.ids),...view.otherCritical.map(r => r.instanceId)];
    assert.equal(new Set(all).size,9);
  }
  assert.equal(get('main h1').textContent,'Protect administrator access');
  const why = doc.querySelectorAll('.brief-risk details');
  assert.match(why[0].textContent,/critical exposure list/);
  assert.match(why[1].textContent,/2 distinct checks/);
  assert.match(why[2].textContent,/Tier 0 app permissions/);
  why[2].querySelector('summary').click();
  assert.ok(why[2].open);
  assert.equal(why[2].querySelectorAll('.brief-evidence button').length,3);
  why[2].querySelector('.brief-evidence button').click();
  await wait(() => get('dialog'));
  assert.match(get('dialog').textContent,/ENTRA-ENTAPP-010/);
  assert.ok(get('dialog').textContent.includes('Evidence'));
});

test('B01 — a manual review cannot inflate a tie and hidden findings cannot influence priority explanations', async t => {
  const data = fixture();
  data.assessmentDecisions = null;
  data.findings = ['ENTRA-CONSENT-001.1','POWERBI-AUTH-002.1','CA-MFA-ALL-001.1','ENTRA-ENTAPP-003.1']
    .map((checkId,i) => ({checkId,setting:checkId,domain:'Identity',status:['Warning','Review','Fail','Fail'][i],
      severity:'critical',lane:'now'}));
  const {ReportModel,ReportBriefing} = await candidate(t,data);
  const before = ReportModel.create(data);
  assert.equal(ReportBriefing.project(before).priorities[0].key,'apps');
  const hidden = before.findings[3].instanceId;
  const after = ReportModel.create(data,{overrides:{hiddenFindings:[hidden]}});
  const view = ReportBriefing.project(after);
  assert.equal(view.priorities[0].key,'signin');
  assert.equal(view.priorities[1].distinct,1);
  assert.equal(view.hidden,1);
  assert.ok(!view.priorities.flatMap(g=>g.ids).includes(hidden));
  assert.deepEqual(before.totals.observed,after.totals.observed);
});

test('B01 — bound the disclosure and drill into every observation for a large group', async t => {
  const data = fixture();
  data.assessmentDecisions = null;
  data.findings = Array.from({length:35},(_,i)=>({...data.findings[0],checkId:'ENTRA-ADMIN-004.'+(i+1)}));
  const {doc,get,wait,button} = await candidate(t,data);
  assert.equal(doc.querySelectorAll('.brief-evidence button').length,6);
  get('.brief-risk summary').click();
  button('View all 35 checks').click();
  await wait(() => get('.ex-results'));
  assert.match(get('main').textContent,/35 findings/);
});
