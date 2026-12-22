import assert from 'node:assert/strict';
import fs from 'node:fs';
import test from 'node:test';
import {transformFileSync} from '@babel/core';
import {candidate} from './parity/candidate.mjs';

const src = 'src/M365-Assess/assets/report/candidate/';
const load = name => transformFileSync(src + name + '.jsx').code;
const {ReportModel, ReportOutside: outside} = new Function('reportViews', 'React', 'ptBaseId', 'ShellIcon',
  ['const {useState, useMemo} = React;', ...['Model', 'Assessment', 'Inventory', 'InventoryAccounts', 'OutsideAccess', 'Reach', 'Exposures'].map(load),
    'return {ReportModel, ReportOutside};'].join('\n'))({}, {useState() {}, useMemo() {}}, id => String(id || '').replace(/\.\d+$/, ''));

let next = 0;
const table = (fileName, headers, rows) => ({sourceId:'s' + ++next, fileName, headers, rows:rows.map(row => headers.map(h => row[h] ?? '')), rowCount:rows.length,
  availability:'Available', section:'Identity', collector:fileName, status:'Complete', sha256:'a'.repeat(64)});
const finding = (checkId, value, setting = checkId) => ({checkId:checkId + '.1', status:'Fail', severity:'high', domain:'Entra ID', section:'Identity', setting, current:'', lane:'now',
  evidence:{raw:JSON.stringify(value)}});
const tenants = {old:'11111111-1111-1111-1111-111111111111', backup:'22222222-2222-2222-2222-222222222222', unnamed:'33333333-3333-3333-3333-333333333333', home:'99999999-9999-9999-9999-999999999999'};

const users = table('27-User-Inventory.csv', ['DisplayName','UserPrincipalName','UserType','AccountEnabled','CreatedDateTime','LastActivityDateTime','SignInDataStatus','ObjectId'], [
  {DisplayName:'Pat', UserPrincipalName:'pat_oldmsp.example#EXT#@home.example', UserType:'Guest', AccountEnabled:'True', CreatedDateTime:'2021-03-01T00:00:00Z', LastActivityDateTime:'2022-02-01T00:00:00Z', SignInDataStatus:'Available', ObjectId:'u1'},
  {DisplayName:'Lee', UserPrincipalName:'lee_gmail.com#EXT#@home.example', UserType:'Guest', AccountEnabled:'True', CreatedDateTime:'2025-12-20T00:00:00Z', LastActivityDateTime:'', SignInDataStatus:'Available', ObjectId:'u2'},
  {DisplayName:'OldMSP Admin', UserPrincipalName:'oldmsp-admin@home.example', UserType:'Member', AccountEnabled:'True', CreatedDateTime:'2020-06-01T00:00:00Z', LastActivityDateTime:'2025-12-01T00:00:00Z', SignInDataStatus:'Available', ObjectId:'u3'},
  {DisplayName:'Goldmspin', UserPrincipalName:'goldmspin@home.example', UserType:'Member', AccountEnabled:'True', CreatedDateTime:'2020-06-01T00:00:00Z', SignInDataStatus:'Available', ObjectId:'u4'}]);
const roles = table('04-Admin-Roles.csv', ['RoleName','MemberDisplayName','MemberUPN','MemberType','MemberId','HomeTenantId'], [
  {RoleName:'Global Administrator', MemberDisplayName:'OldMSP Admin', MemberUPN:'oldmsp-admin@home.example', MemberType:'User', MemberId:'u3'}]);
const apps = table('06b-Enterprise-Apps.csv', ['DisplayName','AppId','Origin','PublisherTenantId','VerifiedPublisher','Domains','Enabled','PermissionTier','DirectoryRoles','CreatedDateTime','LastSignInDateTime','SignInDataStatus'], [
  {DisplayName:'Old RMM', AppId:'a1', Origin:'Outside publisher', PublisherTenantId:tenants.old, Domains:'oldmsp.example', Enabled:'True', PermissionTier:'Tier 0', CreatedDateTime:'2021-04-01T00:00:00Z', LastSignInDateTime:'2023-01-01T00:00:00Z', SignInDataStatus:'Available'},
  {DisplayName:'Backup', AppId:'a2', Origin:'Outside publisher', PublisherTenantId:tenants.backup, VerifiedPublisher:'Backup Inc.', Enabled:'True', PermissionTier:'Tier 1', CreatedDateTime:'2025-06-01T00:00:00Z', LastSignInDateTime:'2026-01-14T00:00:00Z', SignInDataStatus:'Available'},
  {DisplayName:'Own', AppId:'a3', Origin:'This tenant', PublisherTenantId:tenants.home, PermissionTier:'Tier 0'}]);
const tenant = table('01-Tenant-Info.csv', ['TenantId','VerifiedDomains','TechnicalNotificationMails'], [{TenantId:tenants.home, VerifiedDomains:'home.example', TechnicalNotificationMails:'it@home.example; alerts@oldmsp.example'}]);
const flow = table('10-Mail-Flow.csv', ['ItemType','Name','Status','Details'], [
  {ItemType:'InboundConnector', Name:'Filter', Status:'Enabled', Details:'ConnectorType=Partner; SenderDomains=smtp:*;1; RequireTls=True; TlsSenderCertificateName=*.filter.example'},
  {ItemType:'OutboundConnector', Name:'Archive', Status:'Enabled', Details:'ConnectorType=Partner; RecipientDomains=*; SmartHosts=mx.archive.example'},
  {ItemType:'OutboundConnector', Name:'Bank', Status:'Enabled', Details:'ConnectorType=Partner; RecipientDomains=bank.example; SmartHosts='},
  {ItemType:'Domain', Name:'home.example', Status:'Default', Details:'DomainType=Authoritative'}]);
const findings = [
  finding('ENTRA-GDAP-001', {PartnerGroups:[{Name:'AdminAgents @oldmsp.example', PartnerTenantId:tenants.old, PartnerDomain:'oldmsp.example', LegacyDap:true, Roles:['Global Administrator']}]}),
  finding('DEFENDER-ANTISPAM-002', {Policy:'Default', Domains:['newsletter.example'], Senders:['boss@oldmsp.example']}),
  finding('ENTRA-XTAP-002', {Partners:[{TenantId:tenants.unnamed, Grants:['trusts MFA']}, {TenantId:tenants.home, Grants:[]}]}),
  finding('COMPLIANCE-ALERTPOLICY-001', {Recipients:[{Policy:'Malware', Address:'soc@filter.example'}]}),
];
function data(sources = [users, roles, apps, tenant, flow], list = findings) {
  const out = JSON.parse(fs.readFileSync('tests/Fixtures/Report/legacy-report.json'));
  Object.assign(out, {assessedAt:'2026-01-15T12:00:00Z', findings:list, indicators:[]});
  out.reportExtras = {schemaVersion:'1.0', run:{includeReportSources:true}, references:[], sources};
  return out;
}
const by = (rows, name) => rows.find(row => row.name.startsWith(name));

test('O01 · every way in is grouped by the outside party behind it', () => {
  const rows = outside.build(ReportModel.create(data()));
  const old = by(rows, 'oldmsp.example');
  assert.deepEqual(old.paths.map(p => p.type).sort(), ['Account', 'Enterprise app', 'Guest account', 'Notification address', 'Partner group', 'Spam filter exception']);
  assert.equal(old.$level, 0);
  assert.equal(new Date(old.$first).toISOString().slice(0, 10), '2020-06-01');
  assert.equal(new Date(old.$last).toISOString().slice(0, 10), '2025-12-01');
  assert.match(old.paths.find(p => p.type === 'Partner group').detail, /^Legacy delegated admin, no end date · Global Administrator/);
  // Only a whole word counts as the provider's name, and the row says that it is a guess.
  assert.deepEqual(old.paths.filter(p => p.type === 'Account').map(p => p.name), ['OldMSP Admin']);
  assert.match(old.paths.find(p => p.type === 'Account').detail, /^Name matches this party/);
  assert.deepEqual(rows.map(r => r.name).sort(), ['Backup Inc.', 'Personal mail accounts (gmail.com)', 'Tenant ' + tenants.unnamed, 'bank.example', 'filter.example', 'mx.archive.example', 'newsletter.example', 'oldmsp.example']);
  assert.deepEqual(by(rows, 'filter.example').paths.map(p => p.type).sort(), ['Mail connector', 'Notification address']);
  assert.deepEqual([by(rows, 'mx.archive').$level, by(rows, 'bank').$level], [1, 2], 'only a connector for every domain passes all mail');
  assert.equal(rows[0], old);
});

test('O02 · quiet needs a source that would have shown use', () => {
  const rows = outside.build(ReportModel.create(data()));
  assert.equal(by(rows, 'oldmsp.example').$quiet, false);
  assert.equal(by(rows, 'filter.example').$quiet, false, 'connectors carry no dates');
  assert.equal(by(rows, 'Personal mail').$quiet, false, 'a guest invited last month has had little time');
  const idle = data([users, apps, tenant].map(s => s === users ? {...users, rows:users.rows.slice(0, 1), rowCount:1} : s), []);
  assert.equal(by(outside.build(ReportModel.create(idle)), 'oldmsp.example').$quiet, true);
});

test('O03 · a mark follows the party when a new link joins two of its names', () => {
  const [party] = outside.build(ReportModel.create(data()));
  assert.equal(outside.marks({outsideParties:{[tenants.old]:{mark:'Former', note:'Left in 2023'}}})(party).mark, 'Former');
  assert.deepEqual(outside.marks({outsideParties:{'oldmsp.example':{mark:'Gone', note:7}, constructor:{mark:'Former'}}})(party), {mark:'', note:'', reviewedOn:''});
  assert.equal(outside.marks(null)(party).mark, '');
});

test('O04 · marking a party Former lists everything it still holds', async t => {
  const {doc, get, wait, button, win} = await candidate(t, data(), '#inventory');
  button('Outside access').click();
  await wait(() => get('.out-line'));
  assert.match(get('.shell-warning').textContent, /Not in this report: mail and file activity/);
  assert.equal(get('.out-removal'), null);
  const select = doc.querySelector('select[aria-label="Relationship with oldmsp.example"]');
  Object.getOwnPropertyDescriptor(win.HTMLSelectElement.prototype, 'value').set.call(select, 'Former');
  select.dispatchEvent(new win.Event('change', {bubbles:true}));
  await wait(() => get('.out-removal'));
  assert.match(get('.out-removal').textContent, /Removal list: 6 items.*Remove the partner’s roles/);
  button('oldmsp.example').click();
  await wait(() => get('.out-detail'));
  assert.equal(get('.out-detail tbody').children.length, 6);
  [...get('.out-detail').querySelectorAll('button')].find(b => /View record of Old RMM/.test(b.textContent)).click();
  await wait(() => get('.inv-focus'));
  assert.match(get('.inv-focus').textContent, /From Outside access.*Enterprise app of oldmsp.example.*Showing 1 of 3 records in Enterprise apps/);
});

test('O05 · a report with no outside party has no Outside access tab', async t => {
  const own = {...users, rows:[users.rows[3]], rowCount:1};
  const quiet = {...tenant, rows:[[tenants.home, 'home.example', 'it@home.example']]};
  const {doc} = await candidate(t, data([own, quiet], []), '#inventory');
  assert.equal([...doc.querySelectorAll('.assess-tabs button')].some(b => /Outside access/.test(b.textContent)), false);
});

test('O06 · a reader role is limited access, and an eligible role says that it has to be activated', () => {
  const guest = (name, org, id) => ({DisplayName:name, UserPrincipalName:name + '_' + org + '#EXT#@home.example', UserType:'Guest', AccountEnabled:'True', CreatedDateTime:'2025-12-01T00:00:00Z', SignInDataStatus:'Available', ObjectId:id});
  const guests = table('27-User-Inventory.csv', users.headers, [guest('Reader', 'audit.example', 'g1'), guest('Later', 'partner.example', 'g2'), guest('Now', 'helper.example', 'g3')]);
  const held = table('04-Admin-Roles.csv', ['RoleName','MemberUPN','MemberType','MemberId','AssignmentType'], [{RoleName:'Global Reader', MemberType:'User', MemberId:'g1', AssignmentType:'Active'},
    {RoleName:'Exchange Administrator', MemberType:'User', MemberId:'g2', AssignmentType:'Eligible'}, {RoleName:'Exchange Administrator', MemberType:'User', MemberId:'g3', AssignmentType:'Eligible'},
    {RoleName:'Helpdesk Administrator', MemberType:'User', MemberId:'g3', AssignmentType:'Active'}]);
  const app = table('06b-Enterprise-Apps.csv', apps.headers, [{DisplayName:'Log export', AppId:'a9', Origin:'Outside publisher', PublisherTenantId:tenants.backup, Domains:'siem.example', Enabled:'True', PermissionTier:'Other', DirectoryRoles:'Security Reader; Reports Reader', SignInDataStatus:'Available'}]);
  const rows = outside.build(ReportModel.create(data([guests, held, app], [])));
  assert.deepEqual(['audit', 'partner', 'helper', 'siem'].map(n => [by(rows, n).$level, by(rows, n).$eligible]), [[2, false], [0, true], [0, false], [2, false]]);
  assert.equal(by(rows, 'partner').paths[0].detail, 'Exchange Administrator (eligible)');
  assert.equal(by(rows, 'helper').paths[0].detail, 'Helpdesk Administrator · Exchange Administrator (eligible)'.replace(' · ', ', '));
});

test('O07 · a publisher is named by its own domain, and a guest from a subdomain joins it', () => {
  const headers = [...apps.headers, 'PublisherName'];
  const app = (name, id, more) => ({DisplayName:name, AppId:name, Origin:'Outside publisher', PublisherTenantId:id, Enabled:'True', PermissionTier:'Other', SignInDataStatus:'Available', ...more});
  const list = table('06b-Enterprise-Apps.csv', headers, [app('Portal', tenants.old, {PublisherName:'Vendor Group', Domains:'vendor-group.example; vg.example'}),
    app('Small', tenants.backup, {PublisherName:'Small Shop', Domains:'smallshop.onmicrosoft.com; shop.example'}), app('Bare', tenants.unnamed, {PublisherName:'Bare Ltd', Domains:'bare.onmicrosoft.com'})]);
  const guests = table('27-User-Inventory.csv', users.headers, [{DisplayName:'Kim', UserPrincipalName:'kim_mail.vendor-group.example#EXT#@home.example', UserType:'Guest', AccountEnabled:'True', SignInDataStatus:'Available', ObjectId:'g1'}]);
  const alone = outside.build(ReportModel.create(data([list], [])));
  assert.deepEqual(alone.map(r => r.name).sort(), ['bare.onmicrosoft.com (Bare Ltd)', 'shop.example (Small Shop)', 'vendor-group.example (Vendor Group)']);
  const joined = outside.build(ReportModel.create(data([list, guests], [])));
  assert.equal(joined.length, 3);
  // Of many app domains, the one that carries the publisher's name wins, and a country domain comes after it.
  const many = table('06b-Enterprise-Apps.csv', headers, [app('Suite', tenants.old, {PublisherName:'Default Directory', Domains:'bigvendor.onmicrosoft.com; bv.example; bigvendor.de; bigvendor.example'})]);
  assert.deepEqual(outside.build(ReportModel.create(data([many], []))).map(r => r.name), ['bigvendor.example']);
  // Everyone with a personal Microsoft account publishes from one tenant, so those apps stay apart.
  const personal = '9188040d-6c67-4c5b-b112-36a304b66dad';
  const hobby = table('06b-Enterprise-Apps.csv', headers, [app('Notes', personal, {PublisherName:'Personal Microsoft account'}), app('Timer', personal, {PublisherName:'Personal Microsoft account', Domains:'timer.example'})]);
  assert.deepEqual(outside.build(ReportModel.create(data([hobby], []))).map(r => r.name).sort(), ['Notes, published from a personal account', 'timer.example (Timer, published from a personal account)']);
  assert.deepEqual(joined.find(r => r.paths.length === 2).paths.map(p => p.type).sort(), ['Enterprise app', 'Guest account']);
});

test('O08 · a domain that unrelated publishers list never joins them', () => {
  const headers = [...apps.headers, 'PublisherName'];
  const [one, two, three] = ['aaaaaaaa', 'bbbbbbbb', 'cccccccc'].map(id => id + '-0000-0000-0000-000000000000');
  const app = (name, id, PublisherName, Domains, more) => ({DisplayName:name, AppId:'id-' + name, Origin:'Outside publisher', PublisherTenantId:id, PublisherName, Domains, Enabled:'True', PermissionTier:'Other', SignInDataStatus:'Available', ...more});
  const build = (rows, extra = []) => outside.build(ReportModel.create(data([table('06b-Enterprise-Apps.csv', headers, rows), ...extra], [])));
  const parties = rows => rows.map(r => [r.name, r.paths.length]).sort();

  // The collector leaves out the shared services it knows. No list names them all, so the report does not rely on it.
  const pair = build([app('Payroll', one, 'Fabrikam', 'fabrikam.example; tool.example'), app('Tickets', two, 'Tailspin', 'tailspin.example; tool.example')]);
  assert.deepEqual(parties(pair), [['fabrikam.example (Fabrikam)', 1], ['tailspin.example (Tailspin)', 1]]);
  assert.equal(pair.some(r => r.keys.includes('tool.example')), false);
  const mark = outside.marks({outsideParties:{[pair[0].keys[0]]:{mark:'Former'}}});
  assert.deepEqual(pair.map(r => mark(r).mark), ['Former', '']);
  // Without names from the publisher lookup they stay apart too.
  assert.equal(build([app('Payroll', one, '', 'tool.example'), app('Tickets', two, '', 'tool.example')]).length, 2);

  // An app that sends its users to another vendor's site does not become that vendor.
  assert.deepEqual(parties(build([app('Flow', one, 'Northwind', 'northwind.example'), app('Tickets', two, 'Tailspin', 'tailspin.example; northwind.example')])),
    [['northwind.example (Northwind)', 1], ['tailspin.example (Tailspin)', 1]]);
  // The display name of an app from a personal account is no proof either.
  assert.equal(build([app('Flow', one, 'Northwind', 'northwind.example'), app('Northwind helper', '9188040d-6c67-4c5b-b112-36a304b66dad', 'Personal Microsoft account', 'northwind.example')]).length, 2);

  // One vendor with two tenants is still one party, and its guests belong to it.
  const guest = table('27-User-Inventory.csv', users.headers, [{DisplayName:'Kim', UserPrincipalName:'kim_fabrikam.example#EXT#@home.example', UserType:'Guest', AccountEnabled:'True', SignInDataStatus:'Available', ObjectId:'g1'}]);
  assert.deepEqual(parties(build([app('Payroll', one, 'Fabrikam', 'fabrikam.example; tool.example'), app('Payroll test', three, 'Fabrikam Dev', 'fabrikamdev.onmicrosoft.com; fabrikam.example; tool.example'),
    app('Tickets', two, 'Tailspin', 'tailspin.example; tool.example')], [guest])), [['fabrikam.example (Fabrikam)', 3], ['tailspin.example (Tailspin)', 1]]);
});
