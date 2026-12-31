import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {test} from 'node:test';
import {candidate, fixture} from './parity/candidate.mjs';

const users = {sourceId:'s1', fileName:'27-User-Inventory.csv', section:'Inventory', collector:'User Inventory', status:'Complete',
  availability:'Available', sha256:'a'.repeat(64), rowCount:2,
  headers:['DisplayName','UserPrincipalName','UserType','AccountEnabled','ObjectId'],
  rows:[['Ana','ana@example.test','Member','True','u1'], ['Kim','kim_partner.example#EXT#@example.test','Guest','True','u2']]};
function withInventory() {
  const data = fixture();
  data.reportExtras = {schemaVersion:'1.0', run:{includeReportSources:true}, references:[], sources:[users]};
  return data;
}
const top = doc => [...doc.querySelectorAll('nav > a, .nav-menu > button')].map(el => el.textContent);
const press = (win, el, key) => el.dispatchEvent(new win.KeyboardEvent('keydown', {key, bubbles:true, cancelable:true}));

test('pages about the tenant share one menu, which marks the open page and closes after a choice', async t => {
  const {win,doc,get,wait} = await candidate(t, withInventory());
  assert.deepEqual(top(doc), ['Briefing','Findings','Tenant','Compliance']);
  const button = get('.nav-menu > button');
  const list = get('.nav-menu ul');
  assert.equal(list.hidden, true);
  assert.equal(button.getAttribute('aria-current'), null);
  button.click();
  await wait(() => !list.hidden);
  assert.equal(button.getAttribute('aria-expanded'), 'true');
  assert.deepEqual([...list.querySelectorAll('strong')].map(el => el.textContent), ['Conditional Access','Inventory','Outside access']);

  list.querySelector('[href="#outside-access"]').click();
  await wait(() => get('.inv [aria-pressed=true]')?.textContent.startsWith('Outside access'));
  assert.equal(list.hidden, true);
  assert.equal(button.getAttribute('aria-current'), 'true');
  assert.deepEqual([...list.querySelectorAll('[aria-current=page] strong')].map(el => el.textContent), ['Outside access']);

  list.querySelector('[href="#inventory"]').click();
  await wait(() => get('.inv [aria-pressed=true]')?.textContent.startsWith('Users'));
  assert.deepEqual([...list.querySelectorAll('[aria-current=page] strong')].map(el => el.textContent), ['Inventory']);

  button.click();
  await wait(() => !list.hidden);
  press(win, list.querySelector('a'), 'Escape');
  await wait(() => list.hidden);
  assert.equal(doc.activeElement, button);

  button.click();
  await wait(() => !list.hidden);
  get('main').dispatchEvent(new win.Event('pointerdown', {bubbles:true}));
  await wait(() => list.hidden);
  button.click();
  await wait(() => !list.hidden);
  list.querySelector('a').focus();
  get('.shell-tools button').focus();
  await wait(() => list.hidden);
});

// The menu names the AI agents only in a tenant that has some (#1484).
test('AI agents get a menu entry of their own', async t => {
  const data = withInventory();
  data.reportExtras.sources.push({...users, sourceId:'s2', fileName:'06b-Enterprise-Apps.csv', section:'Identity', rowCount:1,
    headers:['DisplayName','AppId','Origin'], rows:[['Helper','a1','Agent identity']]});
  const {doc,get,wait} = await candidate(t, data, '#ai-agents');
  await wait(() => get('.inv [aria-pressed=true]')?.textContent.startsWith('AI agents'));
  assert.deepEqual([...get('.nav-menu ul').querySelectorAll('strong')].map(el => el.textContent), ['Conditional Access','Inventory','Outside access','AI agents']);
  assert.equal(doc.querySelectorAll('.inv-table tbody tr').length, 1);
});

test('the guide lists every menu entry with its place and opens Outside access', async t => {
  const {doc,get,wait} = await candidate(t, withInventory(), '#guide');
  const rows = [...doc.querySelectorAll('#guide-pages ~ dl dt')];
  const places = Object.fromEntries(rows.map(row => [row.querySelector('button').textContent, row.querySelector('small')?.textContent]));
  assert.deepEqual(places, {Briefing:undefined, Findings:undefined, Actions:'Tab on Findings', 'Conditional Access':'Tenant menu',
    Inventory:'Tenant menu', 'Outside access':'Tenant menu', Compliance:undefined, Details:'Icon beside Export'});
  rows.find(row => row.textContent.startsWith('Outside access')).querySelector('button').click();
  await wait(() => get('.inv [aria-pressed=true]')?.textContent.startsWith('Outside access'));
});

test('a page alone in its group is a menu entry of its own', async t => {
  const single = await candidate(t);
  assert.deepEqual(top(single.doc), ['Briefing','Findings','Conditional Access','Compliance']);
  const data = fixture();
  data.findings = [];
  const decisions = await candidate(t, data, '#actions');
  assert.ok(top(decisions.doc).includes('Actions') && !top(decisions.doc).includes('Findings'));
  assert.equal(decisions.get('nav [aria-current]').textContent, 'Actions');
  assert.equal(decisions.get('.work-plan h1').textContent, 'Remediation plan');
  assert.equal(decisions.get('.work-plan > .ex-page'), null);
});

test('Actions is a tab on Findings and keeps its own address', async t => {
  const {win,get,wait,button} = await candidate(t, fixture(), '#actions');
  const pressed = () => get('[aria-label="Findings view"] [aria-pressed=true]').textContent;
  assert.equal(pressed(), 'Actions');
  assert.equal(get('main h1').textContent, 'Findings');
  assert.equal(get('nav [aria-current]').textContent, 'Findings');
  button('Security areas').click();
  await wait(() => win.location.hash === '#explore' && pressed() === 'Security areas');
  button('Actions').click();
  await wait(() => win.location.hash === '#actions' && get('.plan-board'));
});

test('every address from before the menu change still opens its page', async t => {
  for (const [hash, label, tab] of [['#actions','Actions'], ['#roadmap-now','Actions'], ['#explore','Findings'], ['#conditional-access','Conditional Access'],
    ['#inventory','Inventory','Users'], ['#outside-access','Inventory','Outside access'], ['#assessment','Details'], ['#permissions','Details','Permissions']]) {
    const {get} = await candidate(t, withInventory(), hash);
    assert.equal(get('main').getAttribute('aria-label'), label, hash);
    if (tab) assert.ok(get('.assess-tabs [aria-pressed=true]').textContent.startsWith(tab), hash);
  }
});

test('brand colors reach every entry on the header bar and stay out of the open list', async t => {
  const css = execFileSync('pwsh', ['-NoProfile', '-Command',
    ". ./src/M365-Assess/Common/ReportBrand.ps1; Get-BrandHeaderCss -Color '#243a5e' -Page ':root'"], {encoding:'utf8'});
  // The rules for text, hover, the current page and keyboard focus, as if every state applied at once.
  const rules = css.split('\n').filter(line => line.includes('nav-layout'))
    .map(line => line.slice(0, line.indexOf('{')).replace(/::?(hover|after|focus-visible),?/g, ''));
  assert.equal(rules.length, 4);
  const [text, , , focus] = rules;
  const {doc} = await candidate(t, withInventory(), '#inventory');
  const entries = [...doc.querySelectorAll('nav > a, .nav-menu > button')];
  assert.equal(entries.length, 4);
  for (const el of [...entries, ...doc.querySelectorAll('.shell-tools > .icon-button')]) {
    assert.ok(el.matches(text), 'No brand text color on ' + el.textContent);
    assert.ok(el.matches(focus), 'No brand focus color on ' + el.textContent);
  }
  const listed = [...doc.querySelectorAll('.nav-menu li a')];
  assert.ok(listed.length > 1);
  for (const el of listed) for (const rule of rules) assert.ok(!el.matches(rule), el.textContent + ' takes a header color');
});
