import assert from 'node:assert/strict';
import {test} from 'node:test';
import {candidate, fixture} from './parity/candidate.mjs';

const learnUrl = 'https://learn.microsoft.com/en-us/example';
const feature = (id, result, more = {}) => ({id, name:'Feature ' + id, description:'What ' + id + ' does.', category:'Identity', learnUrl, result,
  evidence:'Found ' + id + '.', checks:[], source:'', products:['Product A'], effort:'Medium', needsFirst:[], ...more});
function report(value) {
  const data = fixture();
  data.reportExtras = {schemaVersion:'1.0', run:{includeReportSources:true}, references:[], sources:[{sourceId:'s1', fileName:'13-Device-Summary.csv', section:'Intune',
    collector:'Device Summary', status:'Complete', availability:'Available', sha256:'a'.repeat(64), rowCount:1, headers:['DeviceName'], rows:[['PC-1']]}]};
  if (value) data.valueOpportunity = {licensesRead:true, notLicensed:[], features:[], ...value};
  return data;
}
const full = () => report({
  features:[
    feature('waits', 'Not in use', {effort:'Quick Win', needsFirst:['Feature on']}),
    feature('project', 'Not in use', {effort:'Strategic', category:'Security'}),
    feature('quick', 'Not in use', {effort:'Quick Win', checks:['CA-FIXTURE-002']}),
    feature('on', 'In use', {source:'13-Device-Summary.csv'}),
    feature('part', 'Partly set up'),
    feature('dark', 'Not verified', {products:[], learnUrl:'javascript:alert(1)'}),
  ],
  notLicensed:[{id:'extra', name:'Feature extra', description:'More.', category:'Compliance', learnUrl, licenseName:'License B'}],
});
const names = (doc, selector) => [...doc.querySelectorAll(selector)].map(el => el.textContent);

test('counts every result and starts with the least effort, with waiting features after ready ones', async t => {
  const {doc,get} = await candidate(t, full(), '#value-opportunity');
  assert.equal(get('main h1').textContent, 'Value Opportunity');
  assert.deepEqual(names(doc, '.value-counts > div'), ['In use1','Partly set up1','Not in use3','Not verified1']);
  assert.ok(!get('.value').textContent.includes('%'));
  assert.deepEqual(names(doc, '.value-start h3'), ['Feature quick','Feature waits','Feature project']);
  assert.match(get('.value-start li:nth-child(2)').textContent, /Set up firstFeature on/);
  assert.deepEqual(names(doc, '.value-area'), ['Identity','Security']);
  assert.equal(doc.querySelectorAll('.value-table tbody tr:not(.value-area)').length, 6);
  const more = get('.value-more');
  assert.equal(more.open, false);
  assert.match(more.textContent, /Feature extra.*Included in License B/);
  assert.equal(doc.querySelectorAll('.value a[href^="javascript"]').length, 0);
});

test('opens the checks and the source table behind a result', async t => {
  const first = await candidate(t, full(), '#value-opportunity');
  const open = [...first.doc.querySelectorAll('.value-start button')].find(el => el.textContent.startsWith('Open 2 checks'));
  open.click();
  await first.wait(() => first.get('dialog.drawer'));
  assert.match(first.get('dialog.drawer').textContent, /CA-FIXTURE-002/);

  const second = await candidate(t, full(), '#value-opportunity');
  [...second.doc.querySelectorAll('.value-table button')].find(el => el.textContent.startsWith('View source')).click();
  await second.wait(() => second.get('main').getAttribute('aria-label') === 'Details');
  assert.match(second.get('main').textContent, /13-Device-Summary\.csv/);
});

test('says so when nothing is left to start', async t => {
  const {get} = await candidate(t, report({features:[feature('on', 'In use'), feature('part', 'Partly set up')]}), '#value-opportunity');
  assert.equal(get('ol.value-start'), null);
  assert.match(get('[aria-labelledby=value-start]').textContent, /Every licensed feature that could be verified is in use or partly set up/);
  assert.equal(get('.value-more'), null);
});

test('warns when the licenses could not be read, and when most results are not verified', async t => {
  const features = [feature('a', 'Not verified'), feature('b', 'Not verified'), feature('on', 'In use')];
  const unread = await candidate(t, report({licensesRead:false, features}), '#value-opportunity');
  assert.match(unread.get('.value [role=note]').textContent, /licenses could not be read/);
  assert.equal(unread.get('.value-counts + p').textContent, '3 features checked.');
  assert.match(unread.get('[aria-labelledby=value-start]').textContent, /needs the licenses/);
  assert.equal(unread.get('#value-all').textContent, 'All features');
  const {get} = await candidate(t, report({features}), '#value-opportunity');
  assert.equal(get('.value [role=note]'), null);
  assert.match(get('.value-counts + p').textContent, /3 features in your licenses.*-Comprehensive/);
});

test('is in the Tenant menu, search and guide when the section ran', async t => {
  const {win,doc,get,wait} = await candidate(t, full());
  get('.nav-menu > button').click();
  get('.nav-menu [href="#value-opportunity"]').click();
  await wait(() => get('.value h1'));
  assert.equal(win.location.hash, '#value-opportunity');
  assert.equal(get('.nav-menu > button').getAttribute('aria-current'), 'true');
  const guide = await candidate(t, full(), '#guide');
  assert.ok(names(guide.doc, '#guide-pages ~ dl dt').includes('Value OpportunityTenant menu'));
  assert.ok(doc);
});

test('a run without the section has no page, and the guide says how to add it', async t => {
  const {win,doc,get} = await candidate(t, report(), '#value-opportunity');
  assert.equal(get('.value'), null);
  assert.equal(get('main').getAttribute('aria-label'), 'Briefing');
  assert.equal(win.location.hash, '#briefing');
  assert.equal(doc.querySelector('[href="#value-opportunity"]'), null);
  const guide = await candidate(t, report(), '#guide');
  assert.match(guide.get('.guide-missing').textContent, /Value Opportunity \(needs the Value Opportunity section, included in -Comprehensive\)/);

  // A run from before the page existed has the section's files, so naming the section again would not help.
  const older = report();
  older.reportExtras.sources.push({sourceId:'s2', fileName:'41-Feature-Adoption.csv', section:'ValueOpportunity', collector:'Feature Adoption', status:'Complete',
    availability:'Available', sha256:'b'.repeat(64), rowCount:1, headers:['FeatureId','AdoptionState'], rows:[['conditional-access','Adopted']]});
  const old = await candidate(t, older, '#guide');
  assert.match(old.get('.guide-missing').textContent, /Value Opportunity \(needs a new assessment, because this run has no results for it\)/);
});
