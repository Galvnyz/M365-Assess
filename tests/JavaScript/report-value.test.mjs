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

test('starts with six features and says how many are left', async t => {
  const features = Array.from({length:9}, (_, i) => feature('n' + i, 'Not in use', {effort:i < 5 ? 'Strategic' : 'Quick Win'}));
  const {doc,get} = await candidate(t, report({features}), '#value-opportunity');
  assert.deepEqual(names(doc, '.value-start h3'), ['n5','n6','n7','n8','n0','n1'].map(id => 'Feature ' + id));
  assert.match(get('[aria-labelledby=value-start]').textContent, /These are 6 of 9\. The others are in the table below/);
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

const seats = more => ({accountsRead:true, signInRead:true, inactiveDays:90, learnUrl, leftOut:['Free thing'], suspended:['Old thing'], products:[
  {name:'Product tidy', seats:5, assigned:7, unassigned:0, disabled:[], inactive:[], included:[]},
  {name:'Product A', seats:10, assigned:7, unassigned:3, disabled:[2], inactive:[1,3], included:[{by:'Product B', accounts:[1]}]},
], ...more});
function withUsers(value) {
  const data = report({features:[feature('on', 'In use')], ...value});
  data.reportExtras.sources.push({sourceId:'s9', fileName:'27-User-Inventory.csv', section:'Inventory', collector:'User Inventory', status:'Complete', availability:'Available',
    sha256:'c'.repeat(64), rowCount:3, headers:['DisplayName','UserPrincipalName','UserType','AccountEnabled'],
    rows:[['Ann','ann@example.test','Member','True'],['Ben','ben@example.test','Member','False'],['Cem','cem@example.test','Member','True']]});
  return data;
}
const cells = row => [...row.children].map(el => el.textContent);

test('seats to review open their accounts in Inventory (#1396)', async t => {
  const {doc,get,wait} = await candidate(t, withUsers({seats:seats()}), '#value-opportunity');
  const rows = [...doc.querySelectorAll('.seat-table tbody tr')];
  assert.deepEqual(rows.map(row => row.firstChild.textContent), ['Product A','Product tidy']);
  assert.deepEqual([...rows[0].querySelectorAll('td')].slice(0, 2).map(el => el.textContent), ['10','3']);
  assert.match(cells(rows[0])[5], /^1 accounts: .* also has Product B$/);
  assert.equal(rows[1].children[2].textContent, '02 more assigned than seats');
  assert.match(get('[aria-labelledby=value-seats]').textContent, /shared mailbox.*left out: Free thing\..*every seat is suspended.*Old thing\./);
  assert.ok(!/saving/i.test(get('[aria-labelledby=value-seats]').textContent));
  rows[0].children[4].querySelector('button').click();
  await wait(() => get('.inv-focus'));
  assert.match(get('.inv-focus').textContent, /From Value Opportunity.*No sign-in for 90 days, with Product A.*Showing 2 of 3 records/);
});

test('seats say what is missing without the accounts or their sign-in dates (#1396)', async t => {
  const only = [{name:'Product A', seats:10, assigned:7, unassigned:3, disabled:[], inactive:[], included:[]}];
  const none = await candidate(t, report({features:[feature('on', 'In use')], seats:seats({accountsRead:false, signInRead:false, products:only})}), '#value-opportunity');
  assert.match(none.get('[aria-labelledby=value-seats] [role=note]').textContent, /did not collect the accounts.*-Comprehensive/);
  assert.equal(none.doc.querySelectorAll('.seat-table thead th').length, 3);
  const dates = await candidate(t, withUsers({seats:seats({signInRead:false})}), '#value-opportunity');
  assert.match(dates.get('[aria-labelledby=value-seats] [role=note]').textContent, /Inactive accounts were not checked.*Entra ID P1/);
  assert.equal(dates.doc.querySelector('.seat-table tbody tr').children[4].textContent, 'Not checked');
  // The counts stay when the report holds no account records, but there is nothing to open.
  const plain = await candidate(t, report({features:[feature('on', 'In use')], seats:seats()}), '#value-opportunity');
  assert.equal(plain.doc.querySelectorAll('.seat-table button').length, 0);
  assert.equal(plain.doc.querySelector('.seat-table tbody tr').children[4].textContent, '2');
});

test('shows every subscription with its date and marks a trial, also on the feature it supplies (#1397)', async t => {
  const {doc,get} = await candidate(t, report({features:[feature('on', 'In use', {trial:{product:'Product A', date:'2027-01-15'}})], subscriptions:[
    {name:'Product A', seats:5, status:'Enabled', trial:true, date:'2027-01-15', days:17},
    {name:'Product A', seats:25, status:'Enabled', trial:false, date:'2027-06-01', days:154},
    {name:'Product B', seats:3, status:'Warning', trial:false, date:'2026-12-30', days:1},
    {name:'Product B', seats:2, status:'Warning', trial:false, date:'2026-12-07', days:-22},
    {name:'Product C', seats:3, status:'Suspended', trial:false, date:'', days:null}]}), '#value-opportunity');
  const rows = [...doc.querySelectorAll('[aria-labelledby=value-dates] tbody tr')].map(cells);
  assert.deepEqual(rows, [['Product A Trial','5','Trial ends','Jan 15, 2027 (in 17 days)'], ['Product A','25','Renews or ends','Jun 1, 2027 (in 154 days)'],
    ['Product B','3','Expired, stops working','Dec 30, 2026 (in 1 day)'], ['Product B','2','Expired, still works for now','Dec 7, 2026 (22 days ago)'],
    ['Product C','3','Stopped working, data is deleted','No date given']]);
  assert.match(get('.value-table .value-trial-note').textContent, /Trial only: ends on Jan 15, 2027/);
});

test('shows active users with their period, or that the cloud has no such report (#1398)', async t => {
  const row = (area, service, users, active, periodDays) => ({area, service, users, active, periodDays, refreshDate:'2026-12-20', status:'Read'});
  const {doc,get} = await candidate(t, report({features:[feature('on', 'In use')], usage:[row('Microsoft 365', 'Teams', 50, 38, 30), row('Microsoft 365 Copilot', 'Any app', 0, 0, 28)]}), '#value-opportunity');
  assert.match(get('[aria-labelledby=value-usage] p').textContent, /Microsoft 365: 30 days until Dec 20, 2026\. Microsoft 365 Copilot: 28 days until/);
  assert.deepEqual([...doc.querySelectorAll('[aria-labelledby=value-usage] tbody tr:not(.value-area)')].map(cells), [['Teams','50','38','76%'], ['Any app','0','0','—']]);
  const gov = await candidate(t, report({features:[feature('on', 'In use')], usage:[{area:'Microsoft 365', service:'All services', users:null, active:null, periodDays:0, refreshDate:'',
    status:'Not available in this cloud'}]}), '#value-opportunity');
  assert.match(gov.get('[aria-labelledby=value-usage]').textContent, /Not available in this cloud/);
  assert.equal(gov.doc.querySelector('[aria-labelledby=value-usage] table'), null);
});

test('a report without the new parts shows none of them', async t => {
  const {get} = await candidate(t, full(), '#value-opportunity');
  for (const id of ['value-seats','value-dates','value-usage']) assert.equal(get('#' + id), null);
});
