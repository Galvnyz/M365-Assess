// The framework choice (-ApplicableFramework, #1468) moves checks out of the plan, never out of the counts.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import {test} from 'node:test';
import {JSDOM} from 'jsdom';
import {transformFileSync} from '@babel/core';
import {candidate, fixture} from './parity/candidate.mjs';

const modules = ['Model','Evidence','Explore','../06-PostureRules','Assessment','Inventory','ExposureDevices','Exposures','BriefPriorities','ComingUp','Briefing','Delivery','Print','ClientSummary'].map(file =>
  transformFileSync('src/M365-Assess/assets/report/candidate/' + file + '.jsx').code);
const {ReportModel,ReportDelivery,ReportExplore,technicalReport,clientSummary} = new Function('reportViews','appearance','microsoftDeadlines',
  [...modules,'return {ReportModel,ReportDelivery,ReportExplore,technicalReport,clientSummary};'].join('\n'))({},{defaults:{mode:'dark',density:'comfort'}},
  JSON.parse(fs.readFileSync('src/M365-Assess/controls/microsoft-deadlines.json','utf8')));

const row = (checkId, status, more) => ({...fixture().findings[1], checkId, setting:'Setting ' + checkId, status, actionable:true,
  severity:'high', lane:'now', frameworks:['nist-800-53'], fwMeta:{'nist-800-53':{controlId:'AC-1', profiles:[]}}, ...more});
function report(chosen) {
  const data = fixture();
  data.indicators = [];
  data.findings = [
    row('CA-FIXTURE-001.1','Fail',{frameworks:['cis-m365-v6'], fwMeta:{'cis-m365-v6':{controlId:'1.1', profiles:[]}}}),
    row('INTUNE-FIXTURE-001.1','Fail',chosen && {otherFrameworksOnly:true}),
    row('INTUNE-FIXTURE-002.1','Warning',chosen && {otherFrameworksOnly:true}),
    row('CA-FIXTURE-009.1','Pass',chosen && {otherFrameworksOnly:true}),
  ];
  if (chosen) data.applicableFrameworks = ['cis-m365-v6'];
  return data;
}
const options = get => [...get('select[aria-label="Plan scope"]').options].map(el => el.textContent);

test('checks for other frameworks leave the Briefing and the plan, and the pass rate stays', async t => {
  const {get,ReportBriefing} = await candidate(t, report(true), '#briefing');
  const [before, after] = [false,true].map(chosen => ReportModel.create(report(chosen)));
  assert.deepEqual({...after.totals.observed}, {...before.totals.observed});
  assert.deepEqual([before.open.length, after.open.length, after.elsewhere.length], [3,1,2]);
  assert.deepEqual([before.totals.open, after.totals.open], [3,1]);
  assert.equal(ReportBriefing.project(after).priorities.flatMap(group => group.rows.map(item => item.checkId)).join(), 'CA-FIXTURE-001.1');
  assert.match(get('.brief-home').textContent, /cover CIS fixture\. 2 checks that belong only\s+to other frameworks have their own list and still count in the pass rates/);
});

test('the list of other checks opens from the Briefing', async t => {
  const {get,button,wait} = await candidate(t, report(true), '#briefing');
  button('View the other checks').click();
  await wait(() => get('.work-plan'));
  assert.equal(get('select[aria-label="Plan scope"]').value, 'elsewhere');
  assert.match(get('#plan-result-count').textContent, /^2 checks/);
  assert.match(get('.work-plan').textContent, /Critical checks and open Defender alerts always stay in the plan/);
  assert.match(get('.plan-groups').textContent, /Setting INTUNE-FIXTURE-001\.1/);
});

test('without a choice nothing mentions other frameworks', async t => {
  const briefing = await candidate(t, report(false), '#briefing');
  assert.doesNotMatch(briefing.get('main').textContent, /other frameworks/i);
  const plan = await candidate(t, report(false), '#actions');
  assert.deepEqual(options(plan.get), ['Open work','All findings','Hidden findings']);
});

test('the findings list keeps them and names them in the timing column', () => {
  const {entries} = ReportExplore.index(ReportModel.create(report(true)));
  assert.deepEqual(entries.map(entry => entry.cells.sequence), ['Now','Other frameworks','Other frameworks','Done']);
});

test('every export lists or counts what was left out', () => {
  const model = ReportModel.create(report(true));
  const lanes = ReportDelivery.roadmap(model).split('\r\n').slice(1).map(line => line.split(',')[0]);
  assert.deepEqual(lanes, ['"Do Now"','"Other frameworks"','"Other frameworks"']);
  assert.match(ReportDelivery.summary(model), /2 checks for frameworks that were not chosen for this assessment are left out here/);
  assert.match(clientSummary({model, overrides:{}}, new JSDOM().window.document), /2 checks for frameworks that were not chosen.*This does not change the pass rate/);
  const doc = new JSDOM().window.document;
  technicalReport(doc, {model}, ReportExplore.index(model).entries, {full:true});
  assert.match(doc.body.textContent, /Open checks for other frameworks · 2/);
});
