import assert from 'node:assert/strict';
import fs from 'node:fs';
import {test} from 'node:test';
import {candidate, fixture} from './parity/candidate.mjs';

const {deadlines} = JSON.parse(fs.readFileSync('src/M365-Assess/controls/microsoft-deadlines.json'));
const registry = new Set(JSON.parse(fs.readFileSync('src/M365-Assess/controls/registry.json')).checks.map(check => check.checkId));
const before = Date.parse('2027-01-10'), between = Date.parse('2027-02-10'), after = Date.parse('2027-04-02');

let next = 0;
const table = (fileName, headers, rows) => ({sourceId:'s' + ++next, fileName, headers, rows:rows.map(row => headers.map(h => row[h] ?? '')), rowCount:rows.length,
  availability:'Available', section:'Identity', collector:fileName, status:'Complete', sha256:'a'.repeat(64)});
const finding = (checkId, status, raw, more = {}) => ({checkId:checkId + '.1', status, severity:'medium', domain:'Exchange Online', section:'Email', setting:'Setting ' + checkId,
  current:'Observed ' + checkId, recommended:'', lane:'later', frameworks:[], evidence:raw ? {raw:JSON.stringify(raw)} : {}, ...more});
const apps = rows => table('06b-Enterprise-Apps.csv', ['DisplayName','AppId','Origin','PublisherName','ApplicationPermissions','DelegatedPermissions','UserConsentPermissions','LastSignInDateTime','SignInDataStatus','Enabled'], rows);
const signIns = (coverage, ...accounts) => table('03b-SMTP-Sign-Ins.csv', ['RowType','UserPrincipalName','SignIns','LastSignIn','IPAddresses','PeriodDays','DataStatus'],
  [{RowType:'Coverage', PeriodDays:'30', ...coverage}, ...accounts.map(row => ({RowType:'Account', PeriodDays:'30', ...row}))]);
function report(findings, sources = []) {
  const data = fixture();
  Object.assign(data, {findings:[...data.findings, ...findings]});
  data.reportExtras = {schemaVersion:'1.0', run:{includeReportSources:true}, references:[], sources};
  return data;
}
const list = [
  {DisplayName:'Backup', AppId:'app-1', Origin:'Outside publisher', PublisherName:'Backup Inc.', ApplicationPermissions:'full_access_as_app (Exchange Online)', LastSignInDateTime:'2026-12-20T00:00:00Z', SignInDataStatus:'Available', Enabled:'True'},
  {DisplayName:'Room panel', AppId:'app-2', Origin:'Outside publisher', DelegatedPermissions:'User.Read; EWS.AccessAsUser.All', SignInDataStatus:'Available', Enabled:'True'},
  {DisplayName:'CRM', AppId:'app-3', Origin:'Outside publisher', UserConsentPermissions:'EWS.AccessAsUser.All', SignInDataStatus:'Unavailable', Enabled:'False'},
  {DisplayName:'Other', AppId:'app-4', Origin:'This tenant', ApplicationPermissions:'Mail.Read', SignInDataStatus:'Available', Enabled:'True'}];
const scanner = {Allowed:1, OrganizationAllows:false, TurnedOn:[{Name:'Scanner', Address:'Scanner@contoso.example'}]};
const project = async (t, data, now) => {
  const {ReportModel, ReportComingUp} = await candidate(t, data);
  return ReportComingUp.project(ReportModel.create(data), now);
};

test('every date has a source, the day it was checked and a check that exists', () => {
  assert.ok(deadlines.length >= 2);
  assert.equal(new Set(deadlines.map(item => item.id)).size, deadlines.length);
  for (const item of deadlines) {
    for (const key of ['id','checkId','title','when','stops','action']) assert.ok(item[key]?.trim(), item.id + ' ' + key);
    assert.match(item.source?.url || '', /^https:\/\//, item.id + ' source');
    assert.ok(item.source.title?.trim(), item.id + ' source title');
    for (const key of ['date','checked']) assert.ok(/^\d{4}-\d\d-\d\d$/.test(item[key]) && !Number.isNaN(Date.parse(item[key])), item.id + ' ' + key);
    assert.ok(registry.has(item.checkId), item.checkId);
  }
});

test('nothing shows when the checks passed or did not run', async t => {
  const passed = await candidate(t, report([finding('EXO-EWS-001','Pass'), finding('EXO-SMTPAUTH-001','Pass')]));
  assert.equal(passed.get('.coming-up'), null);
  const absent = await candidate(t, report([]));
  assert.equal(absent.get('.coming-up'), null);
});

test('names the apps with EWS access, their publisher and last sign-in, soonest date first', async t => {
  const data = report([finding('EXO-EWS-001','Warning',{State:'NotSet', AllowedAppIds:[]}), finding('EXO-SMTPAUTH-001','Warning',scanner)], [apps(list)]);
  const entries = await project(t, data, before);
  assert.deepEqual([...entries].map(entry => entry.id), ['smtp-password','exchange-web-services']);
  const ews = entries[1];
  assert.equal(ews.when, '1 April 2027');
  assert.equal(ews.text, '3 apps have permission to use EWS, and it is on.');
  assert.deepEqual(JSON.parse(JSON.stringify(ews.items)), [
    ['Backup','Backup Inc.','Every mailbox','2026-12-20'],
    ['Room panel','Outside publisher','Mailboxes of people who sign in','None recorded'],
    ['CRM','Outside publisher','Mailboxes of people who sign in, turned off','Not collected']]);
  assert.deepEqual([...ews.inventory.focus.ordinals], [1,2,3]);
});

test('an allow list decides which apps stop, also one that is not in the list of apps', async t => {
  const data = report([finding('EXO-EWS-001','Review',{State:'Listed', AllowedAppIds:['APP-1','unknown-id']})], [apps(list)]);
  const [ews] = await project(t, data, before);
  assert.equal(ews.text, '2 apps on the allow list stop getting mail and calendars this way.');
  assert.deepEqual([...ews.items].map(row => row[0]), ['Backup','unknown-id']);
  assert.equal(ews.items[1][1], 'Not in the list of apps');
});

test('says so when the list of apps is missing or holds no app for EWS', async t => {
  const row = finding('EXO-EWS-001','Warning',{State:'NotSet', AllowedAppIds:[]});
  assert.match((await project(t, report([row]), before))[0].text, /does not hold the list of apps/);
  assert.match((await project(t, report([row], [apps(list.slice(3))]), before))[0].text, /No app with permission for it was found/);
  assert.match((await project(t, report([finding('EXO-EWS-001','Review',{State:'NoList', AllowedAppIds:[]})], [apps(list)]), before))[0].text, /already blocks every app.*3 apps have permission/);
});

test('says whether mail with only a password was sent, or only may be', async t => {
  const row = finding('EXO-SMTPAUTH-001','Warning',scanner);
  const text = async (...sources) => (await project(t, report([row], sources), before))[0].text;
  const account = {UserPrincipalName:'scanner@contoso.example', SignIns:'12', LastSignIn:'2026-12-30T00:00:00Z', IPAddresses:'203.0.113.5'};
  assert.equal(await text(), '1 mailbox may send this way. The sign-in log was not read, so it is not known who does.');
  assert.match(await text(signIns({DataStatus:'Not licensed'})), /needs Microsoft Entra ID P1/);
  assert.equal(await text(signIns({DataStatus:'Read'})), '1 mailbox may send this way. Nobody did in the last 30 days.');
  assert.match(await text(signIns({DataStatus:'Incomplete'})), /not read to the end, so it is not known who does/);
  assert.match(await text(signIns({DataStatus:'Incomplete'}, account)), /^At least 1 account signed in/);
  assert.equal(await text(signIns({DataStatus:'Read'}, account)), '1 account signed in with only a password to send mail in the last 30 days.');
  const [entry] = await project(t, report([row], [signIns({DataStatus:'Read'}, account)]), before);
  assert.deepEqual(JSON.parse(JSON.stringify(entry.items)), [['scanner@contoso.example','This mailbox','2026-12-30, 12 sign-ins','203.0.113.5']]);
});

test('a date that has passed reads as past', async t => {
  const data = report([finding('EXO-EWS-001','Warning',{State:'NotSet'}), finding('EXO-SMTPAUTH-001','Warning',scanner)]);
  const when = async now => [...await project(t, data, now)].map(entry => [entry.when, entry.past]).flat();
  assert.deepEqual(await when(between), ['Since late January 2027', true, '1 April 2027', false]);
  assert.deepEqual(await when(after), ['Since late January 2027', true, 'Since 1 April 2027', true]);
});

test('an unread check says that nobody knows, and does not change a score', async t => {
  const base = report([]), data = report([finding('EXO-EWS-001','Unknown',null,{evidence:{collectionMethod:'Not collected', limitations:'Access denied'}})]);
  const {get, ReportModel} = await candidate(t, data);
  assert.match(get('.coming-up').textContent, /could not read whether this tenant is affected/);
  assert.deepEqual({...ReportModel.create(data).totals.observed}, {...ReportModel.create(base).totals.observed});
});

test('the Briefing opens the check and the apps, and the list can be hidden', async t => {
  const data = report([finding('EXO-EWS-001','Warning',{State:'NotSet'})], [apps(list)]);
  const {get, doc, wait, button} = await candidate(t, data);
  assert.equal(doc.querySelectorAll('.coming-list details').length, 1);
  assert.equal(doc.querySelectorAll('.coming-list tbody tr').length, 3);
  assert.match(get('.coming-more a').href, /^https:/);
  button('View the check').click();
  await wait(() => get('dialog.drawer'));
  assert.match(get('dialog.drawer').textContent, /EXO-EWS-001/);
  const second = await candidate(t, data);
  second.button('Show these apps in Inventory').click();
  await second.wait(() => /Backup/.test(second.get('main').textContent) && !second.get('.brief-home'));
  assert.doesNotMatch(second.get('main table').textContent, /Other/);
  const hidden = await candidate(t, data, '', {hiddenElements:['briefing-coming-up']});
  assert.equal(hidden.get('.coming-up'), null);
});

test('the client summary gives the dates and counts but no names', async t => {
  const data = report([finding('EXO-EWS-001','Warning',{State:'NotSet'}), finding('EXO-SMTPAUTH-001','Warning',scanner)], [apps(list)]);
  const {win, ReportModel} = await candidate(t, data);
  const model = ReportModel.create(data);
  const summary = win.eval('clientSummary')({model, overrides:{hiddenElements:[]}});
  assert.match(summary, /Coming up/);
  assert.match(summary, /3 apps have permission/);
  assert.doesNotMatch(summary, /Backup|scanner@contoso|Room panel/i);
});
