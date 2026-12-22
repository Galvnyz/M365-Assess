import assert from 'node:assert/strict';
import test from 'node:test';
import {spawnSync} from 'node:child_process';
import fs from 'node:fs';
import {transformSync} from '@babel/core';
import {JSDOM} from 'jsdom';

const fixture = spawnSync('pwsh', ['-NoProfile', '-File', 'tests/JavaScript/parity/New-ComplianceFixture.ps1'], {encoding: 'utf8'});
assert.equal(fixture.status, 0, fixture.stderr || String(fixture.error));
const data = JSON.parse(fixture.stdout);
const assets = 'src/M365-Assess/assets/';
const source = 'const appearance = {defaults:{mode:"dark",density:"comfort"}}, PrintLimit = () => null, usePrintPage = (page,size) => ({page,size});\n' + ['Model', 'Delivery', 'Baselines', 'Compliance'].map(name => fs.readFileSync(assets + 'report/candidate/' + name + '.jsx', 'utf8')).join('\n');
const runtime = transformSync(source, {filename: 'Compliance.jsx'}).code;
const {ReportModel, ReportCompliance: cmp} = new Function(
  'const reportViews = {}; \n' + runtime + '\nreturn {ReportModel, ReportCompliance};'
)();
const model = ReportModel.create(data);
test('C01 X01 · control previews follow framework definitions regardless of input order', () => {
  const frameworks = ['other','second','first'];
  const model = ReportModel.create({frameworks:[{id:'first'},{id:'second'}],findings:[]});
  for (const ids of [frameworks,[...frameworks].reverse()]) {
    const row = {frameworks:ids,fwMeta:Object.fromEntries(ids.map(id=>[id,{controlId:'AC-2'}]))};
    const preview = cmp.controlPreview(model,row);
    assert.deepEqual([preview.id,preview.code,preview.more],['first','AC-2',2]);
    assert.equal(cmp.controlPreview(model,row,{framework:['second']}).id,'second');
  }
});

test('C01 X02 · a list opened from one framework leads with that framework\'s control', () => {
  const model = ReportModel.create({frameworks:[{id:'first'},{id:'hipaa'}],findings:[]});
  const row = {frameworks:['first','hipaa'],fwMeta:{first:{controlId:'5.2.3.1'},hipaa:{controlId:'164.308(a)(1); 164.312(d)'}}};
  assert.equal(cmp.controlPreview(model,row).id,'first');
  assert.deepEqual(Object.values(cmp.controlPreview(model,row,{},'',{framework:'hipaa'})),['hipaa','164.308(a)(1)',2,2]);
  assert.equal(cmp.controlPreview(model,row,{},'',{framework:'hipaa',control:'164.312(d)'}).code,'164.312(d)');
  // An explicit framework filter or a matching search still wins over the list's origin.
  assert.equal(cmp.controlPreview(model,row,{framework:['first']},'',{framework:'hipaa'}).id,'first');
  assert.equal(cmp.controlPreview(model,row,{},'5.2.3.1',{framework:'hipaa'}).id,'first');
  let route;
  cmp.explore((view, next) => { route = next; }, [{instanceId:'a'}], 'HIPAA · Fail', 'hipaa');
  assert.deepEqual(route.focus, {framework:'hipaa'});
});

const cis = 'cis-m365-v7';
const statuses = (id, selected) => cmp.project(model, {id, selected}).rows.map(row => row.status);

test('C01 · discover every installed definition, preserve labels and support new or missing definitions', () => {
  const names = fs.readdirSync('src/M365-Assess/controls/frameworks').filter(name => name.endsWith('.json'));
  const {defs, initial, summary} = cmp.catalog(model);
  assert.equal(initial, cis);
  assert.equal(defs.size, names.length + 2);
  for (const name of names) {
    const source = JSON.parse(fs.readFileSync('src/M365-Assess/controls/frameworks/' + name));
    const def = defs.get(source.frameworkId);
    assert.equal(def.full, source.label);
    assert.equal(def.url, source.homepageUrl || '');
    assert.equal(def.desc, source.description || '');
    assert.equal(summary(def.id).total, model.findings.filter(f => f.frameworks.includes(def.id)).length);
  }
  assert.equal(defs.get('unlisted').unlisted, true);
  assert.equal(defs.get('example').full, 'Example standard');
  const empty = ReportModel.create({frameworks: data.frameworks, findings: []});
  assert.equal(cmp.project(empty, {id: cis}).stats.observed.percent, null);
  assert.equal(cmp.catalog(ReportModel.create({})).defs.size, 0);
  const partial = ReportModel.create({findings: [{status: 'Review', fwMeta: {missing: {}}}],
    indicators: [{status: 'Fail', frameworks: ['missing', 'indicator-only']}]});
  assert.deepEqual([...cmp.catalog(partial).defs.keys()], ['missing']);
  assert.equal(cmp.project(partial, {id: 'missing'}).rows.length, 1);
});

test('C02 · count overlapping profiles once without inferring inheritance or filtering unrelated frameworks', () => {
  for (const [id, selected, expected] of [
    [cis, ['E3'], ['Pass', 'Review']], [cis, ['E5 only'], ['Fail', 'Warning']],
    [cis, ['L1'], ['Pass', 'Warning']], [cis, ['L2'], ['Pass', 'Fail', 'Review']],
    [cis, ['E3-L1'], ['Pass']], [cis, ['E5-L1'], ['Pass', 'Warning']],
    [cis, ['E3-L2'], ['Review']], [cis, ['E5-L2'], ['Pass', 'Fail']],
    [cis, ['E3', 'L2'], ['Pass', 'Fail', 'Review']],
    ['cmmc', ['L1'], ['Pass']], ['cmmc', ['L2'], ['Pass', 'Review']], ['cmmc', ['L3'], ['Fail']],
    ['nist-800-53', ['High'], ['Fail']], ['nist-800-53', ['Privacy'], ['Fail']],
    ['nist-800-53', ['Moderate', 'Low'], ['Pass']],
    ['fedramp', ['Moderate'], ['Pass']], ['fedramp', ['High'], ['Pass']],
    ['fedramp', ['LI-SaaS', 'Low'], ['Fail']],
  ]) assert.deepEqual(statuses(id, selected), expected, id + ' ' + selected);
});

test('C02 · mirror every group strategy and retain unknown controls and sparse labels', () => {
  const table = [
    ['section-prefix', '5.1.2', '5'], ['family-letter-prefix', 'AC.L2-3.1', 'AC'],
    ['dot-prefix', 'PR.AC-1', 'PR'], ['iso-clause-prefix', 'A.5.1.1', 'A.5'],
    ['hipaa-section', '164.308(a)', '308'], ['soc2-tsc-prefix', 'PI1.2', 'PI'],
    ['soc2-tsc-prefix', 'P1', 'P'], ['essential-eight-practice', 'ML1-P3', '3'],
    ['scuba-service', 'MS.AAD.1.1v1', 'MS.AAD'], ['article-prefix', 'Article 21.2(b)', '21'],
    ['nist-800-171-family', '3.1.2', '3.1'], ['nist-800-171-family', 'NFO 1', 'NFO'],
    ['unrecognized', '1.2', ''], ['constructor', '1.2', ''],
  ];
  for (const [groupBy, code, expected] of table) assert.equal(cmp.family({groupBy}, code), expected);
  const groups = cmp.project(model, {id: 'stig'}).buckets;
  assert.deepEqual(groups.map(group => group.key), ['', 'CAT I', 'CAT II']);
  assert.equal(groups[1].label, 'CAT I (High)');
  const sparse = cmp.project(model, {id: 'example'}).buckets;
  assert.equal(sparse[0].label, 'Identity');
  assert.equal(sparse[1].label, '2');
});

test('C03 · reconcile instances, profile counts and filtered exports independently of pagination', () => {
  const scope = cmp.project(model, {id: cis});
  assert.equal(new Set(scope.rows.map(row => row.checkId)).size, 1);
  assert.equal(new Set(scope.rows.map(row => row.instanceId)).size, 4);
  assert.equal(scope.mappingCount, 6);
  assert.equal(scope.stats.observed.numerator, 1);
  assert.equal(scope.stats.observed.denominator, 3);
  assert.equal(scope.totals.get('L2'), 3);
  assert.equal(scope.buckets.find(b => b.key === '5').rows.length, 2);
  const rows = cmp.mappingRows(scope);
  assert.equal(rows.length, 6);
  assert.equal(rows.find(row => row.Status === 'Review').ControlId, '');
  assert.equal(rows[0].Profiles, 'E3-L1; E5-L1; E5-L2');
  const subset = cmp.project(model, {id: cis, mode: 'controls', query: '5.1.1', selected: ['L2']});
  assert.deepEqual(cmp.mappingRows(subset).map(row => row.Status), ['Pass', 'Fail']);
  assert.equal(cmp.mappingRows(cmp.project(model, {id: 'example', query: 'Identity'})).length, 1);
  const pages = cmp.mappingRows(cmp.project(model, {id: 'example', mode: 'controls'}));
  assert.equal(pages.length, 55);
  assert.equal(pages.at(-1).ControlId, '55.1');
  const csv = cmp.csv([{a: '\u200b=1', b: '0002', c: 'quoted "雪"\n', d: false, e: 0, f: '\t@x'}]);
  assert.ok(csv.startsWith('\uFEFF'));
  assert.ok(csv.endsWith('"\u0027\u200b=1","0002","quoted ""雪""\n","false","0","\u0027\t@x"'));
});

// Mount the actual checked-in offline React runtime. Scope updates replace the
// route, and drill-downs hand P3 the exact ordered set of instance IDs.
function mount(t, {scope, finding, data: input = data} = {}) {
  const dom = new JSDOM('<div id="root"></div>', {runScripts: 'outside-only'});
  const w = dom.window;
  w.structuredClone = structuredClone;
  for (const name of ['react.production.min.js', 'react-dom.production.min.js']) w.eval(fs.readFileSync(assets + name, 'utf8'));
  w.eval('const reportViews = {};\n' + runtime + '\nwindow.api = {ReportModel, reportViews};');
  const document = w.document;
  const root = w.ReactDOM.createRoot(document.getElementById('root'));
  t.after(() => { root.unmount(); w.close(); });
  const current = w.api.ReportModel.create(input);
  const Component = w.api.reportViews[finding == null ? 'compliance' : 'mappings'];
  const route = {scope};
  const calls = [];
  function navigate(view, state, replace) {
    if (!replace) calls.push({view, ...state});
    else {
      assert.equal(view, 'compliance');
      route.scope = state.scope;
      render();
    }
  }
  function render() {
    root.render(w.React.createElement(Component, {model: current, route, navigate, row: current.findings[finding]}));
  }
  w.ReactDOM.flushSync(render);
  const find = text => {
    const button = [...document.querySelectorAll('button')].find(b => b.textContent === text || b.ariaLabel === text);
    assert.ok(button && !button.disabled, 'Missing enabled button ' + text);
    return button;
  };
  const click = text => w.ReactDOM.flushSync(() => find(text).click());
  return {document, route, calls, click, find, w};
}

test('C01 · compare every framework, narrow to the selected ones and clear the selection', t => {
  const {document, click, find, route, w} = mount(t);
  const rows = () => [...document.querySelectorAll('.cmp-grid:not(.cmp-head)')];
  const tick = label => w.ReactDOM.flushSync(() => document.querySelector(`input[aria-label="Select ${label}"]`).click());
  const cisName = data.frameworks.find(f => f.id === cis).full;
  click('Compare frameworks');
  assert.equal(rows().length, data.frameworks.length + 1, 'Nothing has to be set up before comparing');
  assert.ok([...document.querySelectorAll('button')].find(b => b.textContent === 'Selected 0').disabled);
  tick('Example standard');
  tick(cisName);
  assert.equal(rows().length, data.frameworks.length + 1, 'Selecting keeps the full list in place');
  click('Selected 2');
  assert.deepEqual(rows().map(row => row.querySelector('.cmp-name').textContent).sort(), [cisName, 'Example standard'].sort());
  tick('Example standard');
  assert.equal(rows().length, 1);
  tick(cisName);
  assert.equal(rows().length, data.frameworks.length + 1, 'Removing the last one returns to the full list');
  tick('Example standard');
  click('Clear selection');
  assert.deepEqual(Array.from(route.scope.picked), []);
  assert.equal(find('All frameworks ' + (data.frameworks.length + 1)).getAttribute('aria-pressed'), 'true');
});

test('C01 · open a framework from the comparison and return to the same selection', t => {
  const {document, click, route, calls, w} = mount(t, {scope: {mode: 'compare', picked: ['example', cis, 'gone'], only: true}});
  assert.equal(document.querySelectorAll('.cmp-grid:not(.cmp-head)').length, 2, 'Unknown frameworks are ignored');
  click('Example standard');
  assert.equal(document.querySelector('.cmp-pick select').value, 'example');
  assert.equal(route.scope.mode, 'families');
  click('Controls');
  w.ReactDOM.flushSync(() => {
    const select = document.querySelector('.cmp-pick select');
    select.value = cis;
    select.dispatchEvent(new w.Event('change', {bubbles: true}));
  });
  assert.equal(route.scope.mode, 'controls', 'Switching framework keeps the current view');
  click('Compare frameworks');
  assert.equal(document.querySelectorAll('.cmp-grid:not(.cmp-head)').length, 2);
  click(data.frameworks.find(f => f.id === cis).full + ' · 1 failed');
  assert.equal(calls.at(-1).focus.framework, cis);
  assert.equal(calls.at(-1).ids.length, 1);
});

test('C01 · family codes say what they are, so they do not read as counts', () => {
  const code = (id, key) => cmp.familyCode(cmp.catalog(model).defs.get(id), key);
  assert.equal(code(cis, '5'), 'Section 5');
  assert.equal(code('pci-dss', '8'), 'Requirement 8');
  assert.equal(code('gdpr', '32'), 'Article 32');
  assert.equal(code('hipaa', '308'), '§164.308');
  assert.equal(code('cmmc', 'AC'), 'AC');
  assert.equal(code(cis, ''), '');
});

test('C03 · exact family, control, gap and status destinations preserve the original scope', t => {
  const {document, click, route, calls} = mount(t);
  const ids = model.findings.map(row => row.instanceId);
  const familyName = data.frameworks.find(f => f.id === cis).groups['5'];
  click(familyName + 'Section 5');
  assert.deepEqual(Array.from(calls.at(-1).ids), ids.slice(0, 2));
  click('1 Fail');
  assert.deepEqual(Array.from(calls.at(-1).ids), [ids[1]]);
  click('1 ' + ReportModel.statusLabel('Review'));
  assert.deepEqual(Array.from(calls.at(-1).ids), [ids[2]]);
  click('Controls');
  click('E3 2');
  click('L2 3');
  const before = JSON.stringify(route.scope);
  click('5.1.1');
  assert.equal(calls.at(-1).view, 'explore');
  assert.deepEqual(Array.from(calls.at(-1).ids), ids.slice(0, 2));
  assert.equal(JSON.stringify(route.scope), before);
  click('Clear filters');
  assert.equal(document.querySelector('.cmp-all').textContent, 'View all 4 checks');
});

test('C03 · export all controls while displaying the final page and keep the source URL', async t => {
  const {document, click, w} = mount(t, {scope: {id: 'example', mode: 'controls'}});
  let blob;
  w.URL.createObjectURL = b => { blob = b; return 'blob:test'; };
  w.HTMLAnchorElement.prototype.click = () => {};
  click('Next');
  click('Next');
  assert.equal(document.querySelectorAll('.cmp-grid:not(.cmp-head)').length, 7);
  assert.equal(document.querySelector('.cmp-about a').href, 'https://example.test/standard');
  click('Export mappings');
  const reader = new w.FileReader();
  const text = await new Promise(resolve => { reader.onload = () => resolve(reader.result); reader.readAsText(blob); });
  assert.equal(text.split('\r\n').length, 56);
  assert.ok(text.includes('"55.1"'));
});

test('C04 · preserve ATT&CK parents, broad counts and all control IDs with cross-framework drill-downs', t => {
  const ids = model.findings.map(row => row.instanceId);
  const first = mount(t, {finding: 0});
  first.click('T1001');
  assert.deepEqual(Array.from(first.calls.at(-1).ids), ids.slice(0, 2));
  first.click('T1001.002');
  assert.deepEqual(Array.from(first.calls.at(-1).ids), [ids[0]]);
  first.click('Example standard');
  assert.equal(first.calls.at(-1).scope.id, 'example');
  assert.match(first.document.body.textContent, /E3-L1, E5-L1, E5-L2/);
  const broad = mount(t, {finding: 1});
  assert.match(broad.document.body.textContent, /Broad mapping · 12 parent techniques/);
  broad.click('T1012.001');
  assert.deepEqual(Array.from(broad.calls.at(-1).ids), [ids[1]]);
});

test('O08 · private and untrusted snapshots never fall back to an adjacent workbook', t => {
  for (const includeReportSources of [true,false]) {
    const input = structuredClone(data);
    input.reportExtras = {schemaVersion:'1.0',run:{includeReportSources},sources:[{rows:[['data']]}]};
    const {document} = mount(t,{data:input});
    assert.equal(document.querySelector('a[download]'),null);
  }
});

test('C05 · CMMC practice handoff, level summaries, available SCF objectives and safe workbook link', t => {
  const scope = {id: 'cmmc', mode: 'handoff'};
  const {document, click, calls} = mount(t, {scope});
  const first = data.cmmcHandoff.Practices[0];
  for (const name of ['practiceId','classification','reason','controlName']) assert.ok(document.body.textContent.includes(first[name]));
  assert.ok(document.body.textContent.includes(data.cmmcHandoff.Description));
  assert.equal(document.querySelectorAll('.cmp-levels .card').length, 3);
  click('2 checks in this run');
  assert.deepEqual(Array.from(calls.at(-1).ids), [model.findings[0].instanceId, model.findings[2].instanceId]);
  assert.equal(document.querySelector('.cmp-top a').getAttribute('href'), './Example%20Report.xlsx');
  assert.match(document.body.textContent, /Verification worksheet/);
  const input = structuredClone(data);
  input.cmmcHandoff = null;
  input.xlsxFileName = '../other.xlsx';
  input.findings[0].scf = {assessmentObjectives: [{aoId: 'SYN-01', text: 'Verify sample control'}]};
  const missing = mount(t, {scope, data: input});
  assert.equal(missing.document.querySelector('a[download]'), null);
  assert.match(missing.document.body.textContent, /handoff information is unavailable/);
  assert.match(mount(t, {data: input, finding: 0}).document.body.textContent, /SYN-01 Verify sample control/);
});
