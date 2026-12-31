import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import Ajv from 'ajv';
import addFormats from 'ajv-formats';
import {candidate, fixture} from './parity/candidate.mjs';

function input(win, el, value) {
  const setter = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(el),'value').set;
  setter.call(el,value);
  el.dispatchEvent(new win.Event('input',{bubbles:true}));
}

test('A01 A02 — roadmap opens first and expands lanes independently without narrowing bulk scope', async t => {
  const data = fixture();
  data.assessmentDecisions = null;
  data.findings = Array.from({length:16},(_,i)=>({...data.findings[0],setting:'Task '+i,
    checkId:'CA-TASK-'+i+'.1',lane:i<8?'now':'soon'}));
  const {get,doc,wait,button} = await candidate(t,data,'#actions');
  const laneSize = id => doc.querySelectorAll('[data-lane='+id+'] .plan-group').length;
  assert.equal(laneSize('now'),6);
  assert.equal(laneSize('soon'),6);
  assert.equal(get('.plan-group').draggable,true);
  assert.match(get('.plan-meta').textContent,/Fix.*critical severity/);
  assert.doesNotMatch(get('.plan-group').textContent,/1 check/);
  assert.ok(button('Export plan CSV (16)'));
  button('Show 2 more groups in Next').click();
  await wait(()=>laneSize('soon') === 8);
  assert.equal(doc.activeElement,doc.querySelectorAll('[data-lane=soon] .plan-group-head button')[6]);
  assert.equal(laneSize('now'),6);
  button('Select all matching').click();
  await wait(()=>get('#plan-result-count').textContent.includes('16 selected'));
  get('[data-lane=now] h2 button').click();
  await wait(()=>!get('.plan-board'));
  assert.ok(button('Export plan CSV (8)'));
  assert.equal(doc.querySelectorAll('.plan-group').length,8);
  assert.equal(button('Hide selected'),undefined);
});

test('A01 A07 — a lane link opens the right list and reset restores the original plan', async t => {
  const data = fixture();
  data.assessmentDecisions = null;
  const {win,get,wait,button} = await candidate(t,data,'#roadmap-next',{
    roadmapOverrides:{[data.findings[0].checkId]:'soon'},
  });
  assert.equal(get('.plan-board'),null);
  assert.equal(button('Next (1)').getAttribute('aria-pressed'),'true');
  assert.equal(get('.plan-group-head strong').textContent,data.findings[0].setting);
  win.confirm = () => true;
  button('Reset plan').click();
  await wait(()=>button('Next (0)'));
  assert.equal(get('.plan-group'),null);
  assert.ok(button('Now (1)'));
});

test('A01 A02 A07 — bulk changes stay inside the visible filter and the lane updates in Briefing', async t => {
  const data = fixture();
  data.assessmentDecisions = null;
  data.indicators = [];
  const {win,doc,get,wait,button,ReportModel,ReportBriefing} = await candidate(t,data,'#actions');
  const model = ReportModel.create(data);
  const keys = ReportBriefing.groups(model.open).flatMap(g => g.ids);
  assert.equal(new Set(keys).size,3);
  assert.equal(keys.length,3);
  input(win,get('input[type=search]'),'Internal app grants');
  await wait(() => doc.querySelectorAll('.plan-group').length === 1);
  button('Select all matching').click();
  await wait(() => button('Move to Now'));
  assert.match(get('main').textContent,/1 selected/);
  button('Move to Now').click();
  await wait(() => !button('Move to Now'));
  button('Reset filters').click();
  await wait(() => doc.querySelectorAll('.plan-group').length === 3);
  const count = 1 + model.open.filter(r => r.effectiveLane === 'now').length;
  assert.match(get('[data-lane=now] h2 .lane-count').textContent,new RegExp('^' + count + ' tasks? in List$'));
  get('.plan-group input').click();
  await wait(() => button('Hide selected'));
  button('Hide selected').click();
  await wait(() => doc.querySelectorAll('.plan-group').length === 2);
  button('Restore all').click();
  await wait(() => doc.querySelectorAll('.plan-group').length === 3);
  get('a[href="#briefing"]').click();
  await wait(() => get('.brief-priority'));
  assert.equal(doc.querySelectorAll('.brief-priority').length,count);
});

test('A03 A07 — legacy overrides migrate by occurrence, owner and notes survive reopen and clear without mutating findings', async t => {
  const data = fixture();
  const {ReportPlan,ReportModel} = await candidate(t,data);
  const model = ReportModel.create(data);
  const row = model.open[0];
  const old = ReportPlan.normalize({hiddenFindings:[row.checkId],roadmapOverrides:{[row.checkId]:'soon'}},model);
  assert.deepEqual([...old.hiddenFindings],[row.instanceId]);
  assert.equal(old.roadmapOverrides[row.instanceId],'soon');
  const details = {owner:'Team A',ticket:'TEST-123',notes:'Check after change'};
  const changed = ReportPlan.change(old,[row.instanceId],{lane:'reset',details,hidden:false});
  const reopened = ReportPlan.normalize(JSON.parse(JSON.stringify(changed)),model);
  assert.equal(reopened.hiddenFindings.length,0);
  assert.equal(Object.keys(reopened.roadmapOverrides).length,0);
  const ticket = ReportPlan.ticket([row],reopened.planning.items);
  for (const text of ['Verify',row.checkId,row.instanceId,...Object.values(details)]) assert.ok(ticket.includes(text));
  const cleared = ReportPlan.change(reopened,[row.instanceId],{details:{owner:'',ticket:'',notes:''}});
  assert.equal(cleared.planning.items[row.instanceId],undefined);
  assert.equal(model.get(row.instanceId).lane,row.lane);
});

test('A05 A07 — reopening a saved sidecar restores matching decisions and rejects another tenant', async t => {
  const data = fixture();
  const decisions = data.assessmentDecisions;
  data.assessmentDecisions = null;
  const saved = await candidate(t,data,'#actions',{decisions});
  assert.ok(saved.button('Decisions (2)'));
  const other = await candidate(t,data,'#actions',{decisions:{...decisions,tenantId:'22222222-2222-2222-2222-222222222222'}});
  assert.ok(other.button('Decisions (0)'));
  assert.match(other.get('[role=alert]').textContent,/matching tenant/);
});

test('A04 A05 A06 — decisions keep the schema, match exact observations and expire without changing raw scores', async t => {
  const data = fixture();
  data.assessmentDecisions = null;
  const {ReportPlan,ReportModel} = await candidate(t,data);
  const base = ReportModel.create(data);
  const [fail,warning,review] = base.findings;
  const form = {approvedBy:'Reviewer',justification:'Test',evidence:'REF-1',approvedAt:'2026-01-01T00:00:00Z',expiresAt:'2027-01-01T00:00:00Z'};
  const first = ReportPlan.decide(base,ReportPlan.documentFor(base),fail,form);
  const both = ReportPlan.decide(base,first,review,form);
  const replaced = ReportPlan.decide(base,both,fail,{...form,justification:'Another reason'});
  assert.deepEqual([...replaced.decisions].map(d => d.type),['ManualAttestation','AcceptedRisk']);
  const ajv = new Ajv();
  addFormats(ajv);
  const schema = JSON.parse(fs.readFileSync('src/M365-Assess/schemas/assessment-decisions.schema.json'));
  assert.ok(ajv.validate(schema,replaced),ajv.errorsText());
  const model = (asOf,doc = replaced) => ReportModel.create(data,{decisions:doc,asOf});
  const active = model('2026-06-01');
  assert.deepEqual([...active.open].map(r => r.instanceId),[warning.instanceId]);
  assert.deepEqual(active.totals.observed,base.totals.observed);
  assert.equal(model('2025-12-31').decisions[1].state,'Future');
  assert.equal(model('2027-01-02').decisions[1].state,'Expired');
  assert.throws(() => ReportPlan.validate({...first,tenantId:'00000000-0000-0000-0000-000000000000'},base),/tenant/);
  assert.throws(() => ReportPlan.validate({...first,decisions:[...first.decisions,...first.decisions]},base),/Duplicate/);
  assert.throws(() => ReportPlan.decide(base,first,fail,{...form,approvedBy:' '}),/approver/);
  const changed = structuredClone(first);
  changed.decisions[0].observedValue = 'different';
  assert.equal(model('2026-06-01',changed).decisions[0].state,'EvidenceChanged');
  changed.decisions[0].setting += ' new';
  assert.equal(model('2026-06-01',changed).decisions[0].state,'Unmatched');
  data.findings.push({...data.findings[0]});
  const duplicate = model('2026-06-01');
  assert.equal(duplicate.decisions[1].state,'Ambiguous');
  assert.throws(() => ReportPlan.decide(duplicate,first,fail,form),/Ambiguous/);
});

test('A07 — every legacy display key maps to a control, including finalized copies and restore all', async t => {
  const oldKeys = ['01-Briefing','04-Roadmap','05-Appendix'].flatMap(file =>
    [...fs.readFileSync('src/M365-Assess/assets/report/' + file + '.jsx','utf8').matchAll(/hideKey="([^"]+)"/g)].map(m => m[1]));
  assert.equal(oldKeys.length,21);
  const saved = {copyKind:'finalized',hiddenElements:[...oldKeys,'unknown-setting']};
  const {doc,get,wait,button} = await candidate(t,fixture(),'#actions',saved);
  // Controls added after the legacy report have no legacy key to migrate.
  const added = ['briefing-exposures','briefing-coming-up'];
  const checks = () => [...doc.querySelectorAll('.plan-display input')].filter(input => !added.includes(input.value));
  const visit = async (view,selector) => {
    // Actions is a tab on Findings, not a menu entry.
    if (view === 'actions') { get('a[href="#explore"]').click(); await wait(() => get('.ex-page')); button('Actions').click(); }
    else get('a[href="#'+view+'"]').click();
    await wait(() => get(selector));
  };
  assert.deepEqual(checks().map(input => input.value).sort(), oldKeys.sort());
  assert.ok(checks().every(input => !input.checked));
  assert.match(get('main').textContent,/21 elements and 0 findings hidden/);
  assert.match(get('main').textContent,/1 unrecognized display setting retained/);
  assert.ok(button('Decisions (2)'));
  await visit('briefing','.brief-home');
  assert.equal(get('.brief-lead, .brief-priority, .brief-strip'),null);
  assert.match(get('.coverage-glance').textContent,/What was collected/,'limits on the evidence cannot be hidden');
  assert.equal(get('.brief-notice'),null);
  assert.ok(button('Potential signs of compromise (1)'),'flagged indicators stay reachable');
  button('Scope and scores').click();
  await wait(() => get('#scoring'));
  assert.doesNotMatch(get('main').textContent,/Result counts|Microsoft Secure Score/);
  assert.match(button('Observed pass rate').textContent,/50%/);
  assert.match(button('Pass rate with reviews').textContent,/40%/);
  await visit('briefing','.brief-home');
  button('Areas and domains').click();
  await wait(() => get('#overview'));
  assert.equal(doc.querySelectorAll('.brief-stat-grid').length,1);
  assert.match(get('main').textContent,/Domains/);
  await visit('assessment','.assess');
  await wait(() => get('.tenant-counts'));
  assert.equal(get('.assess-inventory'),null);
  const headings = [...doc.querySelectorAll('.assess h2')].map(h => h.textContent);
  assert.ok(headings.includes('Active Directory security'));
  for (const title of ['Directory','Hybrid sync','MFA strength','Registration and capability']) assert.ok(!headings.includes(title));
  await visit('actions','.work-plan');
  button('Roadmap').click();
  await wait(() => get('.plan-board'));
  assert.equal(get('.plan-board section'),null);
  assert.ok(button('Select all matching').disabled);
  get('input[value="roadmap-lane-later"]').click();
  await wait(() => get('.plan-board section'));
  assert.equal(get('[data-lane=later] h2 .lane-count').textContent,'1 task in List');
  assert.equal(doc.querySelectorAll('.plan-board section').length,1);
  button('Restore all').click();
  await wait(() => checks().every(input => input.checked));
  assert.equal(doc.querySelectorAll('.plan-board section').length,3);
  assert.doesNotMatch(get('main').textContent,/unrecognized display setting/);
  assert.ok(button('Decisions (2)'));
  await visit('assessment','.assess');
  await wait(() => get('.assess-inventory'));
  assert.equal(doc.querySelectorAll('.assess-inventory').length,3);
  assert.match(get('main').textContent,/MFA strength/);
  await visit('briefing','.brief-home');
  assert.ok(get('.brief-lead') && get('.brief-priority') && get('.brief-strip'));
  assert.match(get('.brief-priority').textContent,/Potential signs of compromise/);
  assert.equal(button('Potential signs of compromise (1)'),undefined);
  button('Scope and scores').click();
  await wait(() => get('#scoring'));
  for (const label of ['Open critical findings (0)','Failed checks (1)','Warnings (1)','Passing checks (2)','Not assessed (4)']) {
    assert.ok(button(label),label);
  }
  assert.match(get('main').textContent,/Microsoft Secure Score/);
});

test('A07 A02 — a hidden Next column cannot be selected, bulk edited or included in a scoped plan export', async t => {
  const data = fixture();
  data.assessmentDecisions = null;
  data.findings[1].lane = 'soon';
  const {get,wait,button,doc} = await candidate(t,data,'#actions',{hiddenElements:['roadmap-lane-next']});
  button('Roadmap').click();
  await wait(() => get('.plan-board'));
  assert.equal(doc.querySelectorAll('.plan-board section').length,2);
  assert.doesNotMatch(get('.plan-board').textContent,/Internal app grants/);
  assert.ok(button('Export plan CSV (2)'));
  button('Select all matching').click();
  await wait(() => button('Hide selected'));
  assert.match(get('main').textContent,/2 selected/);
  button('Hide selected').click();
  await wait(() => !get('.plan-group'));
  button('List').click();
  await wait(() => get('.plan-group'));
  assert.match(get('.plan-group').textContent,/Internal app grants/);
  assert.ok(button('Next (1)'));
});

test('A07 B02 — a scored scope identifies hidden observations and provides a way back to the exact rows', async t => {
  const data = fixture();
  const {get,wait,button,doc} = await candidate(t,data,'#scoring',{
    hiddenFindings:[data.findings[0].checkId,data.findings[2].checkId],
  });
  button('Observed pass rate').click();
  await wait(() => get('.ex-page'));
  assert.match(get('main').textContent,/1 hidden in this selection/);
  assert.match(get('main').textContent,/3 of 4 findings/);
  button('Review hidden findings').click();
  await wait(() => get('.plan-group'));
  assert.equal(doc.querySelectorAll('.plan-group').length,1);
  assert.match(get('.plan-group').textContent,/Admin MFA Method Strength/);
  button('Select all matching').click();
  await wait(() => button('Restore selected'));
  button('Restore selected').click();
  await wait(() => !get('.plan-group'));
  assert.match(get('main').textContent,/1 finding hidden/);
  get('a[href="#briefing"]').click();
  await wait(() => get('.brief-home'));
  button('Scope and scores').click();
  await wait(() => button('Observed pass rate'));
  assert.match(button('Observed pass rate').textContent,/50%/);
  button('Observed pass rate').click();
  await wait(() => get('.ex-page'));
  assert.match(get('main').textContent,/4 of 4 findings/);
  assert.equal(button('Review hidden findings'),undefined);
});
