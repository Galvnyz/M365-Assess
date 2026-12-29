import {test} from 'node:test';
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import fs from 'node:fs';
import {setTimeout as delay} from 'node:timers/promises';
import {JSDOM, VirtualConsole} from 'jsdom';

const base = 'src/M365-Assess/assets/report/candidate/';
const modelSource = fs.readFileSync(base + 'Model.jsx', 'utf8');
const selectors = fs.readFileSync(base + 'Changes.jsx', 'utf8').split('function ChangeTrend')[0];
const {ReportModel, ReportChanges} = Function(modelSource + selectors + 'return {ReportModel, ReportChanges}')();

function fixture() {
  const data = JSON.parse(fs.readFileSync('tests/Fixtures/Report/legacy-report.json', 'utf8'));
  const row = data.findings[0];
  const fileName = 'Checks.csv';
  const change = {
    CheckId: row.checkId, Setting: row.setting, ChangeType: 'Regressed',
    PreviousStatus:'Pass', PreviousValue:'Old value', CurrentStatus:row.status, CurrentValue:row.current,
  };
  const match = {
    fileName, ordinal:2, basis:'Occurrence', changeIndex:0, checkId:row.checkId, setting:row.setting,
    previousCheckId:'ENTRA-ADMIN-004.2', previousSetting:row.setting, previousStatus:'Pass', previousValue:'Old value',
  };
  data.trendOptIn = false;
  data.reportExtras = {
    schemaVersion:'1.0', sources:[{fileName,sourceId:'s1',availability:'Available',rowCount:3}],
    references:[{sourceId:'s1',ordinal:2,kind:'findings',index:0,checkId:row.checkId,setting:row.setting}],
    drift:{label:'December test',timestamp:'2025-12-17T01:23:00Z', mode:'automatic', matches:[match], changes:[
      change, {CheckId:'CA-OLD',Setting:'Old setting',ChangeType:'Removed',PreviousValue:'=1+1',PreviousStatus:'Pass'},
      {CheckId:'ENTRA-ADMIN-004', Setting:row.setting, ChangeType:'Modified', Category:'Assessor decision', CurrentValue:'Updated'},
    ]},
  };
  return data;
}

test('H03 H04 — verified record identity, explicit unchanged, stale matches and filtered CSV across pages', () => {
  const data = fixture();
  const drift = data.reportExtras.drift;
  const model = ReportModel.create(data);
  const {history, decisions, all} = ReportChanges.index(model);
  assert.equal(history.get('s1-r2').basis, 'Occurrence');
  assert.equal(decisions.get('s1-r2').change.CurrentValue, 'Updated');
  assert.equal(all[1].basis, 'PriorOnly');
  assert.equal(all[1].row, null);
  for (let i = 0; i < 31; i++) drift.changes.push({...drift.changes[1], Setting:'Another ' + i});
  const results = ReportChanges.select(ReportModel.create(data), {changeType:'Removed', changeQuery:'=1+', changePage:1});
  const csv = ReportChanges.csv(results.rows);
  assert.equal(results.rows.length, 32);
  assert.equal(csv.split('\r\n').length, 33);
  assert.match(csv, /"'=1\+1"/);
  assert.match(csv, /Another 30/);
  assert.doesNotMatch(csv, /Regressed/);
  drift.matches[0].ordinal = 3;
  assert.equal(ReportChanges.index(ReportModel.create(data)).history.size, 0);
  drift.matches[0].ordinal = 2;
  drift.matches[0].changeIndex = null;
  drift.matches[0].previousStatus = data.findings[0].status;
  drift.matches[0].previousValue = data.findings[0].current;
  drift.changes = [];
  const unchanged = ReportChanges.index(ReportModel.create(data)).history;
  assert.equal(unchanged.get('s1-r2').unchanged, true);
  assert.equal(unchanged.has('gf-2'), false);
});

let template;
async function render(t, data) {
  if (!template) {
    const generated = spawnSync('pwsh', ['-NoProfile', '-Command',
      ". ./src/M365-Assess/Common/Get-ReportTemplate.ps1; Get-ReportTemplate -Candidate -ReportDataJson 'window.REPORT_DATA = {};'"],
      {encoding:'utf8', maxBuffer:8 * 1024 * 1024});
    assert.equal(generated.status, 0, generated.stderr);
    template = generated.stdout;
  }
  const errors = [];
  const virtualConsole = new VirtualConsole();
  virtualConsole.on('error', (...args) => errors.push(args));
  virtualConsole.on('jsdomError', err => errors.push(String(err)));
  const dom = new JSDOM(template, {
    url:'file:///assessment.html#changes', pretendToBeVisual:true, runScripts:'outside-only', virtualConsole,
  });
  const w = dom.window, doc = w.document;
  t.after(() => { w.close(); assert.deepEqual(errors, []); });
  w.matchMedia = () => ({matches:false, addEventListener(){}, removeEventListener(){}});
  w.HTMLElement.prototype.scrollIntoView = () => {};
  for (const script of doc.scripts) {
    w.eval(script.textContent);
    if (script.textContent.includes('window.REPORT_DATA = {};')) w.REPORT_DATA = data;
  }
  const wait = async probe => {
    for (let i = 0; i < 160 && !probe() && !errors.length; i++) await delay(10);
    assert.deepEqual(errors, []);
    assert.ok(probe(), String(probe));
  };
  const get = s => doc.querySelector(s);
  await wait(() => get('main'));
  return {doc, get, wait};
}

test('H01 H02 H04 — offline baseline stays visible with trend disabled, filtering opens the exact History tab', async t => {
  const {get, doc, wait} = await render(t, fixture());
  assert.match(get('.changes-page').textContent, /Automatic baseline · December test/);
  assert.equal(get('.change-snapshot'), null);
  const filter = [...doc.querySelectorAll('.change-types button')].find(el => el.textContent.includes('Regressed'));
  filter.click();
  await wait(() => doc.querySelectorAll('.change-item').length === 1);
  get('.change-item summary').click();
  assert.match(get('.change-item').textContent, /Old value/);
  get('.change-item button').click();
  await wait(() => get('dialog .change-history'));
  assert.match(get('dialog .change-history').textContent, /paired by occurrence/);
  assert.match(get('dialog .change-history').textContent, /Assessor decision changed/);
});

test('H01 H02 — two aggregate snapshots, one snapshot, missing baseline and explicit zero changes', async t => {
  const data = fixture();
  data.trendOptIn = true;
  data.reportExtras.drift.changes = [];
  data.reportExtras.drift.matches = [];
  const first = await render(t, data);
  assert.match(first.get('.changes-page').textContent, /No changes since this baseline/);
  assert.equal(first.doc.querySelectorAll('.change-snapshot').length, 2);
  assert.match(first.get('.change-snapshot').textContent, /fixture-13/);
  delete data.reportExtras.drift;
  const trend = await render(t, data);
  assert.equal(trend.doc.querySelectorAll('.change-snapshot').length, 2);
  data.trendData.pop();
  const second = await render(t, data);
  assert.equal(second.get('nav a[href="#changes"]'),null);
  assert.equal(second.get('.changes-page'),null);
  assert.equal(second.get('nav [aria-current]').textContent,'Briefing');
  assert.doesNotMatch(second.get('main').textContent,/Changes since baseline/);
});

test('#1232 — a section run on only one side is noted once, not listed as changes', async t => {
  const data = fixture();
  data.reportExtras.drift.sectionsNotCompared = [{section:'Compromise', ranIn:'baseline', checks:16}];
  const {get} = await render(t, data);
  assert.match(get('.change-heading').textContent, /Compromise was not run this time; 16 checks not compared\./);
});

test('#1459 #1460 — entries from a tool update or an old log say so and are not regressions', async t => {
  const data = fixture();
  const {drift} = data.reportExtras;
  Object.assign(drift.changes[0], {ChangeType:'CheckChanged', Note:'Checked differently since v3.4.0'});
  drift.changes.push({CheckId:'IOC-ROLEADD-001.1', Setting:'Members added to privileged roles', ChangeType:'LeftWindow',
    PreviousStatus:'Warning', CurrentStatus:'Pass', Note:'No longer in the log window'});
  Object.assign(drift, {previousVersion:'3.3.1', currentVersion:'3.4.0'});
  const {doc, get, wait} = await render(t, data);
  assert.match(get('.change-heading').textContent,
    /This run used version 3\.4\.0 of the assessment tool, the baseline version 3\.3\.1\. 1 entry comes from a check that works differently now/);
  const types = [...doc.querySelectorAll('.change-types button')].map(el => el.textContent);
  assert.ok(types.includes('Checked differently 1'));
  assert.ok(types.includes('No longer in the log window 1'));
  assert.ok(!types.some(text => /Regressed|Improved/.test(text)));
  assert.equal(get('.change-label').textContent, 'Checked differently since v3.4.0');
  get('.change-item summary').click();
  assert.match(get('.change-item').textContent, /This check works differently since the baseline was made/);
  get('.change-item button').click();
  await wait(() => get('dialog .change-history'));
  assert.match(get('dialog .change-history h3').textContent, /Checked differently since v3\.4\.0/);
  assert.match(ReportChanges.csv(ReportChanges.index(ReportModel.create(data)).all), /"Note"\r\n.*"Checked differently since v3\.4\.0"/);
});

test('#1459 — a comparison within one version has no version line', async t => {
  const data = fixture();
  Object.assign(data.reportExtras.drift, {previousVersion:'3.4.0', currentVersion:'3.4.0'});
  const {get} = await render(t, data);
  assert.doesNotMatch(get('.change-heading').textContent, /M365 Assess v/);
});

function withItems(data) {
  const area = (key, label, more = {}) => ({key, label, compared:true, reason:'', before:3, after:3, added:0, removed:0, changed:0, ...more});
  data.reportExtras.inventoryChanges = {
    areas:[area('adminRoles', 'Admin roles', {added:1}), area('apps', 'Apps with access', {changed:1}), area('connectors', 'Mail connectors'),
      area('accounts', 'Accounts', {added:30}), area('devices', 'Devices', {compared:false, reason:'Not complete in this run'}),
      area('crossTenant', 'Cross-tenant access', {compared:false, reason:'Not collected in this run'})],
    changes:[
      {area:'adminRoles', change:'Added', risk:'High', what:'New holder of an admin role', name:'Zoe', id:'zoe@example.test', access:'Global Administrator',
        details:[{field:'Assignment', before:'', after:'Active'}]},
      {area:'apps', change:'Changed', risk:'High', what:'App got new permissions for the whole organization', name:'CRM', id:'a1', access:'',
        details:[{field:'ApplicationPermissions', before:'User.Read.All; Group.Read.All', after:'User.Read.All; Mail.ReadWrite'}]},
      ...Array.from({length:30}, (_, i) => ({area:'accounts', change:'Added', risk:'Low', what:'New account', name:'=User ' + i, id:'u' + i + '@example.test', access:'', details:[]})),
    ], omitted:0,
  };
  return data;
}

test('#1461 — a new admin role holder is the first thing on the page, and lists that were not read in full say so', async t => {
  const {doc, get, wait} = await render(t, withItems(fixture()));
  const card = get('.item-changes');
  assert.match(card.querySelector('.change-item').textContent, /ZoeGlobal Administrator · zoe@example\.testNew holder of an admin roleHigh/);
  assert.ok(card.compareDocumentPosition(doc.querySelectorAll('.change-list')[1]) & 4, 'the list comes before the check results');
  assert.match(card.textContent, /No changes: Mail connectors\./);
  assert.match(card.textContent, /Not compared: Devices\. Not complete in this run, so anything missing may only be unread\./);
  assert.match(card.textContent, /Not compared: Cross-tenant access\. Not collected in this run\./);
  assert.match(card.querySelectorAll('.change-item')[1].textContent, /New: Mail\.ReadWrite\. Gone: Group\.Read\.All/);
  assert.equal(card.querySelectorAll('.change-item').length, 25);
  const button = text => [...get('.item-changes').querySelectorAll('button')].find(el => el.textContent.startsWith(text));
  button('Next').click();
  await wait(() => get('.item-changes').querySelectorAll('.change-item').length === 7);
  button('Apps with access').click();
  await wait(() => get('.item-changes').querySelectorAll('.change-item').length === 1);
  assert.match(get('.item-changes [role=status]').textContent, /1 of 32 changes/);
  // The check results keep their own filter.
  assert.equal(doc.querySelectorAll('.change-list')[1].querySelectorAll('.change-item').length, 3);
});

test('#1461 — the first run after an update says when lists can be compared', async t => {
  const data = withItems(fixture());
  const {inventoryChanges} = data.reportExtras;
  inventoryChanges.changes = [];
  for (const area of inventoryChanges.areas) Object.assign(area, {compared:false, reason:'The baseline has no lists'});
  const {get} = await render(t, data);
  assert.match(get('.item-changes').textContent, /saved by an older version\. The next comparison will have them\./);
  assert.equal(get('.item-changes .change-item'), null);
});

test('#1461 — a redacted copy shows what changed without names', async t => {
  const data = withItems(fixture());
  data.redacted = {names:0, values:0, steps:0, decisions:0};
  delete data.reportExtras.drift;
  for (const row of data.reportExtras.inventoryChanges.changes) Object.assign(row, {name:'Withheld', id:'', details:[]});
  const {get} = await render(t, data);
  assert.ok(get('nav a[href="#changes"]'));
  assert.match(get('.changes-page').textContent, /Changed check results are left out of this redacted copy/);
  assert.match(get('.item-changes').textContent, /Names are left out of this copy/);
  assert.match(get('.item-changes .change-item').textContent, /WithheldGlobal AdministratorNew holder of an admin roleHigh/);
});
