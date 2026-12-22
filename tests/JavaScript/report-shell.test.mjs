import {test, before, after} from 'node:test';
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {pathToFileURL} from 'node:url';
import {setTimeout as delay} from 'node:timers/promises';
import {JSDOM, VirtualConsole} from 'jsdom';

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'report-shell-'));
const file = path.join(dir, 'moved candidate.html');
let html;
before(() => {
  const run = spawnSync('pwsh', ['-NoProfile', '-Command', `
    $ErrorActionPreference = 'Stop'
    . ./src/M365-Assess/Common/Get-ReportTemplate.ps1
    $data = Get-Content tests/Fixtures/Report/legacy-report.json -Raw | ConvertFrom-Json -DateKind String
    $json = 'window.REPORT_DATA = ' + ($data | ConvertTo-Json -Depth 40 -Compress) + ';'
    Get-ReportTemplate -Candidate -ReportDataJson $json -DefaultTheme console | Set-Content "$env:TEST_DIR/report.html"
    Get-ReportTemplate -Candidate -ReportDataJson $json -DefaultMode system | Set-Content "$env:TEST_DIR/system.html"
    $data.whiteLabel = $true
    $json = 'window.REPORT_DATA = ' + ($data | ConvertTo-Json -Depth 40 -Compress) + ';'
    Get-ReportTemplate -Candidate -ReportDataJson $json -DefaultTheme saas -DefaultMode light -DefaultDensity comfort | Set-Content "$env:TEST_DIR/white.html"
  `], {encoding:'utf8', env:{...process.env, TEST_DIR: dir}});
  assert.equal(run.status, 0, run.stderr);
  fs.renameSync(path.join(dir, 'report.html'), file);
  html = fs.readFileSync(file,'utf8');
});
after(() => fs.rmSync(dir, {recursive:true, force:true}));

async function render(t, {hash = '', source = html, storage, mutate} = {}) {
  const console = new VirtualConsole();
  const errors = [];
  console.on('error', (...args) => errors.push(...args));
  console.on('jsdomError', err => errors.push(String(err)));
  const dom = new JSDOM(source, {
    runScripts:'outside-only', pretendToBeVisual:true, virtualConsole:console,
    url:(storage ? 'https://example.test/report.html' : pathToFileURL(file).href) + hash,
  });
  const w = dom.window;
  const d = w.document;
  t.after(() => { w.close(); assert.deepEqual(errors, []); });
  w.matchMedia = () => ({matches:false, addEventListener(){}, removeEventListener(){}});
  w.HTMLElement.prototype.scrollIntoView = () => {};
  if (storage) for (const [key, value] of Object.entries(storage)) w.localStorage.setItem(key, value);
  for (const script of d.scripts) {
    w.eval(script.textContent);
    if (mutate && script.textContent.trimStart().startsWith('window.REPORT_DATA =')) mutate(w.REPORT_DATA);
  }
  const get = selector => d.querySelector(selector);
  const wait = async probe => {
    for (let i = 0; i < 200 && !probe() && !errors.length; i++) await delay(10);
    assert.deepEqual(errors, []);
    assert.ok(probe(), String(probe));
  };
  const active = () => get('main')?.getAttribute('aria-label');
  const key = (name, target = d.body) => target.dispatchEvent(new w.KeyboardEvent('keydown', {key:name, bubbles:true, cancelable:true}));
  await wait(() => active());
  return {w,d,get,wait,active,key};
}

test('N01 moves offline, searches by keyboard and restores the launching control on Back and Escape', async t => {
  const {w,d,get,wait,active,key} = await render(t, {hash:'#roadmap'});
  assert.equal(active(),'Actions');
  assert.equal(get('.masthead .brand').textContent,'M365 Assess');
  assert.equal(get('script[src], link[rel=stylesheet]'), null);
  assert.equal(d.documentElement.lang,'en');
  assert.deepEqual([...d.querySelectorAll('nav a')].map(a => a.textContent),
    ['Briefing','Findings','Conditional Access','Compliance']);
  assert.equal(get('nav [aria-current]').textContent,'Findings','Actions sits under Findings');
  const launch = get('[aria-label="Search the report"]');
  launch.focus();
  key('/');
  await wait(() => get('dialog input'));
  const input = get('dialog input');
  assert.equal(d.activeElement,input);
  const value = Object.getOwnPropertyDescriptor(w.HTMLInputElement.prototype,'value').set;
  value.call(input, 'ENTRA-');
  input.dispatchEvent(new w.Event('input', {bubbles:true}));
  await wait(() => get('.match-list').children.length === 2);
  key('ArrowDown',input);
  await wait(() => get('.match[aria-current]').textContent.includes('ENTRA-ENTAPP'));
  key('Enter',input);
  await wait(() => get('dialog.drawer'));
  assert.equal(w.location.hash,'#check/ENTRA-ENTAPP-010.1');
  key('Escape',d.activeElement);
  await wait(() => !get('dialog'));
  assert.equal(active(),'Actions');
  assert.equal(d.activeElement,launch);
  w.history.forward();
  await wait(() => get('dialog.drawer'));
  w.history.back();
  await wait(() => !get('dialog'));
  assert.equal(d.activeElement,launch);
  const text = d.body.appendChild(d.createElement('textarea'));
  assert.equal(key('/',text), true);
  assert.equal(get('dialog'), null);
});

test('Assessment opens on Tenant overview and Briefing coverage opens Collection', async t => {
  const {get,wait} = await render(t, {hash:'#assessment'});
  const selected = () => get('.assess-tabs [aria-pressed=true]').textContent;
  assert.equal(get('.assess-tabs button:first-child').textContent,'Tenant overview');
  assert.equal(get('.assess-tabs button:nth-child(2)').textContent,'Collection');
  assert.equal(selected(),'Tenant overview');
  assert.ok(get('.tenant-pair'));
  get('a[href="#briefing"]').click();
  await wait(() => get('.coverage-glance'));
  get('.coverage-glance button').click();
  await wait(() => get('.assess-tabs') && selected() === 'Collection');
  assert.ok(get('.assess-list summary'));
  get('.assess-tabs button:first-child').click();
  await wait(() => selected() === 'Tenant overview');
});

test('N01 deep links distinguish evidence, ambiguous IDs and specific duplicate instances', async t => {
  const duplicate = data => data.findings.push({...data.findings[0], setting:'Second instance'});
  const one = await render(t, {hash:'#evidence/ENTRA-ADMIN-004.1'});
  assert.equal(one.get('dialog').getAttribute('aria-label'), 'Admin MFA Method Strength');
  assert.ok(one.get('dialog').textContent.includes('Evidence'));
  const ambiguous = await render(t, {hash:'#check/ENTRA-ADMIN-004.1', mutate:duplicate});
  assert.equal(ambiguous.get('dialog'),null);
  assert.equal(ambiguous.d.querySelectorAll('.result-line').length,2);
  ambiguous.d.querySelectorAll('.result-line')[1].click();
  await ambiguous.wait(() => ambiguous.get('dialog'));
  assert.match(ambiguous.w.location.hash,/^#instance\/[a-z0-9-]+\/finding$/);
  const exact = await render(t, {hash:ambiguous.w.location.hash, mutate:duplicate});
  assert.equal(exact.get('dialog').getAttribute('aria-label'),'Second instance');
});

test('N02 N03 ignores malformed preferences, supports old keys and resets despite storage restrictions', async t => {
  const {get,wait,d} = await render(t);
  get('[aria-label="Appearance and preferences"]').click();
  await wait(() => get('dialog select'));
  const mode = get('dialog select');
  const root = d.documentElement.dataset;
  assert.equal(root.mode,'dark');
  mode.value = 'system';
  mode.dispatchEvent(new d.defaultView.Event('change',{bubbles:true}));
  await wait(() => root.mode === 'system');
  assert.match(get('dialog').textContent,/storage is blocked/i);
  get('dialog .btn').click();
  await wait(() => root.mode === 'dark');
  const old = await render(t, {storage:{'m365-theme':'high-contrast','m365-density':'invalid','m365-text-scale':'large',
    'm365-filters-11111111-1111-1111-1111-111111111111':'{broken'}});
  assert.equal(old.d.documentElement.dataset.mode,'contrast');
  assert.equal(old.d.documentElement.dataset.density,'compact');
  assert.equal(old.d.documentElement.dataset.textScale,'large');
  const explicit = await render(t, {storage:{'m365-theme':'high-contrast','report-appearance':'light'}});
  assert.equal(explicit.d.documentElement.dataset.mode,'light');
});

test('system default yields to a picked theme and is not saved by unrelated changes', async t => {
  const source = fs.readFileSync(path.join(dir,'system.html'),'utf8');
  const open = storage => render(t, {source, storage});
  const {w,d,get,wait} = await open({});
  const root = d.documentElement.dataset;
  assert.equal(root.mode,'system');
  get('[aria-label="Appearance and preferences"]').click();
  await wait(() => get('dialog select'));
  const pick = (label, value) => {
    const select = get(`dialog select[aria-label="${label}"]`);
    select.value = value;
    select.dispatchEvent(new w.Event('change',{bubbles:true}));
  };
  pick('Density','comfort');
  await wait(() => root.density === 'comfort');
  assert.equal(w.localStorage.getItem('report-density'),'comfort');
  assert.equal(w.localStorage.getItem('report-appearance'),null);
  pick('Appearance','dark');
  await wait(() => root.mode === 'dark');
  assert.equal(w.localStorage.getItem('report-appearance'),'dark');
  const mode = async storage => (await open(storage)).d.documentElement.dataset.mode;
  assert.equal(await mode({'report-appearance':'dark'}),'dark');
  assert.equal(await mode({'m365-theme':'neon','m365-mode':'dark'}),'system');
  assert.equal(await mode({'m365-theme':'neon','m365-mode':'light'}),'light');
  assert.equal(await mode({'m365-theme':'console','m365-mode':'dark'}),'dark');
});

test('navigation and search omit absent sections and normalize unavailable bookmarks', async t => {
  const {w, d, get, wait, active} = await render(t, {hash:'#conditional-access', mutate:data => {
    data.ca = [];
    data.findings = [];
    delete data.assessmentDecisions;
    data.reportExtras = {schemaVersion:'1.0',run:{compact:true},sources:[]};
  }});
  assert.deepEqual([...d.querySelectorAll('nav a')].map(a => a.textContent), ['Briefing']);
  assert.equal(active(),'Briefing');
  assert.equal(w.location.hash,'#briefing');
  assert.equal(get('.ca-page'),null);
  get('[aria-label="Search the report"]').click();
  await wait(() => get('dialog input'));
  const pages = [...d.querySelectorAll('dialog .match strong')].map(el => el.textContent);
  assert.ok(pages.includes('Details'));
  assert.ok(!pages.includes('Conditional Access') && !pages.includes('Inventory') && !pages.includes('Changes'));
  get('.dialog-close').click();
  get('.shell-tools [href="#assessment"]').click();
  await wait(() => active() === 'Details');
  w.location.hash = '#roadmap-now';
  await wait(() => w.location.hash === '#briefing' && active() === 'Briefing');
  w.history.back();
  await wait(() => active() === 'Details');
});

test('N04 white-label excludes the icon, preserves compact opt-out and honors quick-scan scope', async t => {
  assert.match(html, /data:image\/svg\+xml;base64,/);
  const white = fs.readFileSync(path.join(dir,'white.html'),'utf8');
  assert.doesNotMatch(white,/data:image\/svg\+xml;base64,|M365 Assess\b|Galvnyz/i);
  const compact = await render(t,{source:white, mutate:d => {d.tenant = []; d.reportExtras = {schemaVersion:'1.0',run:{compact:true,quickScan:true}};}});
  assert.equal(compact.active(),'Findings');
  assert.equal(compact.get('.masthead .brand').textContent,'Assessment');
  assert.ok(compact.get('.quick-scan'));
  assert.equal(compact.d.documentElement.dataset.mode,'light');
  assert.equal(compact.d.documentElement.dataset.density,'comfort');
  const normal = await render(t,{source:white, mutate:d => {d.reportExtras = {schemaVersion:'1.0',run:{compact:false,quickScan:true}};}});
  assert.equal(normal.active(),'Briefing');
});

test('a white label header shows the company name and logo and drops the repeated title line', async t => {
  const white = fs.readFileSync(path.join(dir,'white.html'),'utf8');
  const logo = 'data:image/png;base64,iVBORw0KGgo=';
  const named = await render(t,{source:white, mutate:d => { d.tenant = [{OrgDisplayName:'Contoso'}]; d.tenantLogo = logo; }});
  assert.equal(named.get('.masthead .brand').textContent,'Contoso');
  assert.equal(named.get('.masthead .brand img').getAttribute('src'),logo);
  assert.equal(named.get('.report-title'),null);
  assert.doesNotMatch(named.get('.report-context').textContent,/Contoso|security assessment/);
  assert.ok(named.get('.report-sensitivity'));
  const plain = await render(t,{source:white, mutate:d => { d.tenant = [{OrgDisplayName:'Contoso'}]; }});
  assert.equal(plain.get('.masthead .brand').textContent,'Contoso');
  assert.equal(plain.get('.masthead .brand img'),null);
  const custom = 'data:image/svg+xml;base64,PHN2Zy8+';
  const own = await render(t,{source:white, mutate:d => { d.tenant = [{OrgDisplayName:'Contoso'}]; d.tenantLogo = logo; d.reportLogo = custom; }});
  assert.equal(own.d.querySelectorAll('.masthead .brand img').length,1);
  assert.equal(own.get('.masthead .brand img').getAttribute('src'),custom);
  assert.equal(own.get('.masthead .brand img').alt,'Contoso');
  assert.equal(own.get('.masthead .brand').textContent,'');
  const regular = await render(t,{mutate:d => { d.tenant = [{OrgDisplayName:'Contoso'}]; d.tenantLogo = logo; d.reportLogo = custom; }});
  assert.equal(regular.get('.masthead .brand').textContent,'M365 Assess');
  assert.equal(regular.get('.company-logo'),null);
  assert.match(regular.get('.report-context').textContent,/Contoso.*Microsoft 365 security assessment/);
});

test('N02 N03 density is saved independently of font size and restored on open', async t => {
  const {w,get,wait,d} = await render(t,{storage:{'report-scale':'large'}});
  get('[aria-label="Appearance and preferences"]').click();
  await wait(()=>get('select[aria-label="Density"]'));
  const density = get('select[aria-label="Density"]');
  density.value = 'comfort';
  density.dispatchEvent(new w.Event('change',{bubbles:true}));
  await wait(()=>w.localStorage.getItem('report-density') === 'comfort');
  assert.equal(d.documentElement.dataset.density,'comfort');
  const reopened = await render(t,{storage:{...w.localStorage}});
  assert.equal(reopened.d.documentElement.dataset.density,'comfort');
  assert.equal(reopened.d.documentElement.dataset.textScale,'large');
  get('dialog .btn').click();
  await wait(()=>w.localStorage.getItem('report-density') === 'compact');
});
