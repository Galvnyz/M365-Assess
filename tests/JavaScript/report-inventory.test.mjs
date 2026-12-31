import assert from 'node:assert/strict';
import fs from 'node:fs';
import test from 'node:test';
import {JSDOM} from 'jsdom';
import {transformFileSync} from '@babel/core';
import {candidate} from './parity/candidate.mjs';

const src = 'src/M365-Assess/assets/report/candidate/';
const load = name => transformFileSync(src + name + '.jsx').code;
const views = {};
const {ReportModel, ReportInventory: inv, ReportAccounts: acc, ReportEvidence: evidence, ReportPermissions: permissions, inventoryDatasets} = new Function('reportViews', 'React', 'ptBaseId',
  ['const {useState, useMemo} = React; const consumerMail = ' + fs.readFileSync('src/M365-Assess/controls/consumer-mail-domains.json') + ';', load('Model'), load('Assessment'), load('Inventory'), load('InventoryAccounts'), load('OutsideAccess'), load('Permissions'), load('Reach'), load('ExposureDevices'), load('Exposures'), load('Evidence'),
    'return {ReportModel, ReportInventory, ReportAccounts, ReportEvidence, ReportPermissions, inventoryDatasets};'].join('\n'))(views, {useState() {}, useMemo() {}}, id => String(id || '').replace(/\.\d+$/, ''));

const userHeaders = ['DisplayName','UserPrincipalName','UserType','AccountEnabled','Source','CreatedDateTime','LastSignInDateTime',
  'LastNonInteractiveSignIn','LastActivityDateTime','SignInDataStatus','LicenseCount','Licenses','ExternalUserState','Department',
  'JobTitle','LastPasswordChangeDateTime','ObjectId'];
const user = (name, patch = {}) => {
  const row = {DisplayName:name, UserPrincipalName:name.toLowerCase() + '@example.test', UserType:'Member', AccountEnabled:'True',
    Source:'Cloud', CreatedDateTime:'2025-01-01T00:00:00Z', LastActivityDateTime:'2026-01-10T00:00:00Z', SignInDataStatus:'Available',
    LicenseCount:'1', ObjectId:'id-' + name.toLowerCase(), ...patch};
  return userHeaders.map(h => row[h] ?? '');
};
const users = [
  user('Active'),
  user('Idle', {LastActivityDateTime:'2025-08-01T00:00:00Z'}),
  user('Never', {LastActivityDateTime:''}),
  user('Fresh', {LastActivityDateTime:'', CreatedDateTime:'2026-01-10T00:00:00Z'}),
  user('Gone', {AccountEnabled:'False', LicenseCount:'2'}),
  user('Guest', {UserType:'Guest', ExternalUserState:'PendingAcceptance', LicenseCount:'0'}),
  user('Admin'),
  user('Year', {LastActivityDateTime:'2024-11-01T00:00:00Z'}),
  user('Month', {LastActivityDateTime:'2025-12-01T00:00:00Z'}),
  user('Cleaned', {AccountEnabled:'False', LicenseCount:'0'}),
  user('Vendor', {UserType:'Guest', UserPrincipalName:'pat_oldmsp.example#EXT#@tenant.onmicrosoft.com', LastActivityDateTime:''}),
];
function table(sourceId, fileName, headers, rows) {
  return {sourceId, fileName, headers, rows, rowCount:rows.length, availability:'Available', section:'Inventory', collector:fileName,
    status:'Complete', sha256:'a'.repeat(64)};
}
function fixture(extra = [], people = users, mfa = []) {
  const data = JSON.parse(fs.readFileSync('tests/Fixtures/Report/legacy-report.json'));
  data.assessedAt = '2026-01-15T12:00:00Z';
  data.reportExtras = {schemaVersion:'1.0', run:{includeReportSources:true}, references:[], sources:[
    table('s1', '27-User-Inventory.csv', userHeaders, people),
    table('s2', '03-MFA-Report.csv', ['UserPrincipalName','IsMfaRegistered'],
      [['admin@example.test','False'],['active@example.test','True'],...mfa]),
    table('s3', '04-Admin-Roles.csv', ['RoleName','MemberUPN','MemberId'],
      [['Global Administrator','admin@example.test','id-admin'],['Global Administrator','gone@example.test','']]),
    ...extra,
  ]};
  return ReportModel.create(data);
}
const accounts = model => acc.build(model)(inv.records(model, inv.source(model, '27-User-Inventory.csv')).rows);
const hits = (rows, days, id) => {
  const test = acc.signals(days).find(s => s[0] === id)[2];
  return rows.filter(test).map(r => r.DisplayName);
};

test('I01 · records keep source ordinals and ignore prototype-shaped headers', () => {
  const model = fixture([table('s4', '29-Group-Inventory.csv', ['DisplayName','__proto__'], [['A','x'],['B','y']])]);
  const {rows} = inv.records(model, inv.source(model, '29-Group-Inventory.csv'));
  assert.deepEqual(rows.map(r => r.$ordinal), [1, 2]);
  assert.equal(rows[0].DisplayName, 'A');
  assert.equal(Object.getPrototypeOf(rows[0]), null);
  assert.equal(inv.records(model, null).rows, undefined);
  assert.ok(inventoryDatasets.flatMap(d => d.files || [d.file]).every(file => /^\d+[a-z]?-[A-Za-z-]+\.csv$/.test(file)));
});

test('I01b · a locked OneDrive has its own quick filter, and older sources without LockState match nothing (#1299)', () => {
  const set = inventoryDatasets.find(d => d.id === 'onedrive');
  const model = fixture([table('s4', set.file, ['OwnerPrincipalName','LockState'], [['a@example.test',''],['b@example.test','Locked']])]);
  const {rows} = inv.records(model, inv.source(model, set.file));
  const locked = set.signals(model).find(s => s[0] === 'locked')[2];
  assert.deepEqual(rows.filter(locked).map(r => r.OwnerPrincipalName), ['b@example.test']);
  assert.equal(locked({OwnerPrincipalName:'c@example.test'}), false);
});

test('I02 · account signals use the assessment date and never infer from missing sign-in data', () => {
  const rows = accounts(fixture());
  assert.deepEqual(hits(rows, 90, 'idle90'), ['Idle']);
  assert.deepEqual(hits(rows, 90, 'idle365'), ['Year']);
  assert.deepEqual(hits(rows, 90, 'idle30'), ['Month']);
  assert.deepEqual(hits(rows, 90, 'idle60'), []);
  assert.deepEqual(hits(rows, 90, 'never').sort(), ['Never', 'Vendor']);
  assert.deepEqual(hits(rows, 90, 'disabledClean'), ['Cleaned']);
  const needs = days => acc.signals(days).filter(s => s[4]).map(s => s[0]);
  assert.ok(needs(90).includes('idle90') && !needs(90).includes('idle60'));
  assert.ok(needs(30).includes('idle30'));
  assert.equal(acc.signals(90).find(s => s[0] === 'idle365')[5], 'critical');
  assert.equal(rows.find(r => r.DisplayName === 'Vendor').$guestOrg, 'oldmsp.example');
  assert.equal(rows.find(r => r.DisplayName === 'Guest').$guestOrg, '');
  assert.deepEqual(hits(rows, 90, 'pending'), ['Guest']);
  assert.deepEqual(hits(rows, 90, 'disabledLicensed'), ['Gone']);
  assert.deepEqual(hits(rows, 90, 'disabledAdmin'), ['Gone']);
  assert.deepEqual(hits(rows, 90, 'adminNoMfa'), ['Admin']);
  assert.equal(rows.find(r => r.DisplayName === 'Idle').$idle, 167);
  assert.equal(rows.find(r => r.DisplayName === 'Never').$mfa, 'No record');
  const blind = accounts(fixture([], users.map(cells => cells.map((v, i) => userHeaders[i] === 'SignInDataStatus' ? 'Unavailable' : v))));
  assert.ok(['idle30','idle60','idle90','idle180','idle365'].every(id => !hits(blind, 90, id).length));
  assert.deepEqual(hits(blind, 90, 'never'), []);
});

test('I03 · account decisions are validated and keyed by object ID', () => {
  const [row] = accounts(fixture());
  assert.equal(acc.keyOf(row), 'id:id-active');
  assert.equal(acc.keyOf({UserPrincipalName:' A@Example.test '}), 'upn:a@example.test');
  const saved = acc.reviews({accountReviews:{
    'id:a':{decision:'Remove', note:'Leaver', reviewedOn:'2026-01-16T00:00:00Z'},
    'id:b':{decision:'Delete everything'},
    'id:c':{decision:'Keep', note:'x'.repeat(2000)},
    'id:d':'Keep',
  }});
  assert.deepEqual(saved['id:a'], {decision:'Remove', note:'Leaver', reviewedOn:'2026-01-16'});
  assert.equal(saved['id:b'], undefined);
  assert.equal(saved['id:c'].note.length, 1000);
  assert.equal(saved['id:d'], undefined);
});

test('I04 · columns sort dates, numbers and text and format dates for display', () => {
  assert.ok(inv.compare('date')('2026-01-02', '2025-12-31') > 0);
  assert.ok(inv.compare('date')('', '2025-12-31') < 0);
  assert.ok(inv.compare('number')('10', '9') > 0);
  assert.ok(inv.compare('text')('item 10', 'item 9') > 0);
  assert.equal(inv.shown({key:'d', type:'date'}, {d:'2026-01-02T23:00:00Z'}), '2026-01-02');
  assert.equal(inv.shown({key:'r', value:() => ['A', 'B']}, {}), 'A, B');
});

test('I05 · account tiles filter the table and missing sources are not shown as zero', async t => {
  const dom = new JSDOM('<!DOCTYPE html><div id="root"></div>', {runScripts:'outside-only', pretendToBeVisual:true, url:'https://example.test/#inventory'});
  const w = dom.window;
  t.after(() => w.close());
  w.matchMedia = () => ({matches:false, addEventListener() {}, removeEventListener() {}});
  w.HTMLElement.prototype.scrollIntoView = () => {};
  w.REPORT_DATA = fixture().data;
  for (const f of ['report-appearance', 'react.production.min', 'react-dom.production.min', 'report-candidate'])
    w.eval(fs.readFileSync('src/M365-Assess/assets/' + f + '.js', 'utf8'));
  const all = selector => [...w.document.querySelectorAll(selector)];
  const wait = async probe => {
    for (let i = 0; i < 200 && !probe(); i++) await new Promise(r => setTimeout(r, 10));
    assert.ok(probe(), String(probe));
  };
  const tile = label => all('.inv-tile').find(b => b.querySelector('span').textContent === label);
  const segment = label => all('.inv-segments button').find(b => b.textContent.startsWith(label));
  const records = () => w.document.querySelector('.inv-meta p').textContent;
  await wait(() => all('.inv-band').length === 3);
  assert.equal(segment('Needs review').getAttribute('aria-pressed'), 'true');
  tile('Admins without MFA').click();
  await wait(() => records() === '1 of 11 records');
  assert.equal(tile('Admins without MFA').getAttribute('aria-pressed'), 'true');
  assert.equal(segment('Needs review').getAttribute('aria-pressed'), 'false');
  w.document.querySelector('.inv-chosen').click();
  await wait(() => records() === '11 of 11 records');
  assert.equal(segment('All accounts').getAttribute('aria-pressed'), 'true');
  // Columns resize from the keyboard, are remembered per table and reset together.
  const col = () => w.document.querySelector('.inv-table col');
  assert.equal(col(), null);
  w.document.querySelector('[aria-label="Resize Account column"]')
    .dispatchEvent(new w.KeyboardEvent('keydown', {key:'ArrowRight', bubbles:true}));
  await wait(() => col()?.style.width === '150px');
  assert.ok(Object.values(w.localStorage).some(v => v.includes('"inventoryWidths":{"users":{') && v.includes('"DisplayName":150')));
  all('.inv-columns button').find(b => b.textContent === 'Reset column widths').click();
  await wait(() => !col());
  // No device source in this run, so device counts are unknown rather than zero.
  assert.match(tile('Still own managed devices').textContent, /^—.*Not loaded$/);
  assert.equal(tile('Still own managed devices').disabled, true);
});

test('I06 · Details drops the lists Inventory shows and keeps them while the source is not loaded', async t => {
  const titles = async embedded => {
    const dom = new JSDOM('<!DOCTYPE html><div id="root"></div>', {runScripts:'outside-only', pretendToBeVisual:true, url:'https://example.test/#assessment'});
    const w = dom.window;
    t.after(() => w.close());
    w.matchMedia = () => ({matches:false, addEventListener() {}, removeEventListener() {}});
    w.HTMLElement.prototype.scrollIntoView = () => {};
    const data = structuredClone(fixture([table('s4', '08-License-Summary.csv', ['License','Assigned','Total'], [['Example plan','3','5']])]).data);
    data.reportExtras.run.includeReportSources = embedded;
    data.licenses = [{License:'Example plan', Assigned:'3', Total:'5'}];
    data['admin-roles'] = [{RoleName:'Global Administrator', MemberDisplayName:'Admin'}];
    w.REPORT_DATA = data;
    for (const f of ['report-appearance', 'react.production.min', 'react-dom.production.min', 'report-candidate'])
      w.eval(fs.readFileSync('src/M365-Assess/assets/' + f + '.js', 'utf8'));
    const lists = () => [...w.document.querySelectorAll('.assess-inventory > summary')].map(s => s.textContent.split(' · ')[0]);
    for (let i = 0; i < 200 && !lists().length; i++) await new Promise(r => setTimeout(r, 10));
    return lists();
  };
  assert.deepEqual(await titles(true), ['Email authentication']);
  assert.deepEqual(await titles(false), ['Licenses','Privileged role assignments','Email authentication']);
});

test('I14 · system accounts leave the members without MFA and stay visible on their own', () => {
  const people = [...users, user('Calendar'), user('HealthMailbox0a1b2c3d'), user('Disabled calendar', {AccountEnabled:'False'})];
  const model = fixture([table('s4', '28-Mailbox-Inventory.csv', ['DisplayName','UserPrincipalName','PrimarySmtpAddress','RecipientTypeDetails'],
    [['Calendar','calendar@example.test','book@example.test','SchedulingMailbox'],['Active','active@example.test','active@example.test','UserMailbox']])], people,
    [['calendar@example.test','False'], ['healthmailbox0a1b2c3d@example.test','False']]);
  const rows = accounts(model);
  assert.deepEqual(hits(rows, 90, 'noMfa'), ['Admin']);
  assert.deepEqual(hits(rows, 90, 'system'), ['Calendar', 'HealthMailbox0a1b2c3d']);
  assert.equal(rows.find(r => r.DisplayName === 'Calendar').$system, 'Bookings scheduling mailbox');
});

test('I15 · an eligible role is named as eligible, and partner groups are easy to find', () => {
  const headers = ['RoleName','MemberUPN','MemberId','MemberType','AssignmentType'];
  const model = fixture();
  const sources = model.data.reportExtras.sources.map(s => s.fileName !== '04-Admin-Roles.csv' ? s : table('s3', s.fileName, headers,
    [['Global Administrator','active@example.test','id-active','User','Eligible'],['Global Administrator','','g1','PartnerGroup','Active']]));
  const next = ReportModel.create({...model.data, reportExtras:{...model.data.reportExtras, sources}});
  assert.deepEqual(accounts(next).find(r => r.DisplayName === 'Active').$roles, ['Global Administrator (eligible)']);
  const set = inventoryDatasets.find(d => d.id === 'roles');
  const partner = set.signals().find(s => s[0] === 'partner')[2];
  assert.deepEqual([{MemberType:'PartnerGroup'}, {MemberType:'Group'}].map(partner), [true, false]);
});

// Issue #1322: what one account can reach, in one place.
const reachSources = [
  table('s11', '11c-Mailbox-Permissions.csv', ['Mailbox','MailboxAddress','PermissionType','GrantedTo'], [
    ['Idle','idle@example.test','FullAccess','admin@example.test'], ['Never','never@example.test','FullAccess','Admin'], ['Year','year@example.test','SendAs','month@example.test']]),
  table('s28', '28-Mailbox-Inventory.csv', ['DisplayName','UserPrincipalName','PrimarySmtpAddress','ForwardingSmtpAddress'], [['Active','active@example.test','active@example.test','smtp:x@vendor.example']]),
  table('s29', '29-Group-Inventory.csv', ['DisplayName','PrimarySmtpAddress','ManagedBy'], [['Finance','finance@example.test','Active; Admin']]),
];

test('I17 · an account shows what it reaches, and tags rank the ones that matter', () => {
  const rows = accounts(fixture(reachSources));
  const by = name => rows.find(r => r.DisplayName === name);
  const labels = name => by(name).$tags.map(t => t[0]);
  assert.deepEqual(labels('Admin'), ['Global Admin', 'Opens 2 mailboxes']);
  assert.deepEqual(labels('Month'), ['Sends as others']);
  assert.deepEqual(labels('Active'), ['Forwards outside']);
  assert.deepEqual(labels('Idle'), [], 'the owner of a shared mailbox reaches nothing by it');
  // Owning a group is ordinary, so it is in the detail and not a tag.
  assert.deepEqual(by('Active').$reach.groups.map(g => g.DisplayName), ['Finance']);
  assert.deepEqual(by('Active').$reach.missing, ['Teams (Inventory)']);
  assert.deepEqual(accounts(fixture()).find(r => r.DisplayName === 'Admin').$reach.missing, ['mailbox access (Email)', 'groups (Inventory)', 'Teams (Inventory)']);
  // A collector that ran and found nothing writes no file, and that is not a gap.
  const ran = JSON.parse(JSON.stringify(fixture(reachSources).data));
  ran.collection = {state:'Complete', collectors:[{Section:'Inventory', Collector:'Teams Inventory', Status:'Complete', Items:0, Error:''}]};
  assert.deepEqual(accounts(ReportModel.create(ran)).find(r => r.DisplayName === 'Active').$reach.missing, []);
});

test('I17b · shared mailboxes are listed apart and get no tag', () => {
  const access = table('s11', '11c-Mailbox-Permissions.csv', ['Mailbox','MailboxAddress','PermissionType','GrantedTo','MailboxType'], [
    ['Info','info@example.test','FullAccess','admin@example.test','SharedMailbox'], ['Info','info@example.test','SendAs','admin@example.test','SharedMailbox'], ['Idle','idle@example.test','SendAs','admin@example.test','UserMailbox']]);
  const row = accounts(fixture([access])).find(r => r.DisplayName === 'Admin');
  assert.deepEqual(row.$tags.map(t => t[0]), ['Global Admin', 'Sends as others']);
  assert.deepEqual([row.$reach.access.shared.size, row.$reach.access.sends.size, row.$reach.access.opens.size], [1, 1, 0]);
});

test('I18 · the account detail links to exactly the mailboxes the account can open', async t => {
  const {doc, get, wait, button} = await candidate(t, fixture(reachSources).data, '#inventory');
  button('All accounts').click();
  await wait(() => [...doc.querySelectorAll('.inv-table tbody button')].some(b => b.textContent === 'Admin'));
  [...doc.querySelectorAll('.inv-table tbody button')].find(b => b.textContent === 'Admin').click();
  await wait(() => get('.inv-reach'));
  assert.match(get('.inv-reach').textContent, /Admin rolesGlobal Administrator.*Opens mailboxesIdle, Never.*Manages groupsFinance.*Controlled byMicrosoft Entra ID only/);
  assert.match(get('.inv-reach').textContent, /Not in this run: Teams/);
  [...get('.inv-reach').querySelectorAll('button')].find(b => /Mailbox access of/.test(b.textContent)).click();
  await wait(() => get('.inv-focus'));
  assert.match(get('.inv-focus').textContent, /From Admin.*Mailbox access of Admin.*Showing 2 of 3 records in Mailbox access/);
});

test('I16 · enterprise apps separate outside publishers and open from the finding that names them', () => {
  const headers = ['DisplayName','AppId','Origin','VerifiedPublisher','PermissionTier','ApplicationPermissions','DirectoryRoles','LastSignInDateTime','SignInDataStatus','IsAssessmentApp'];
  const model = fixture([table('s4', '06b-Enterprise-Apps.csv', headers, [
    ['Mailer','app-1','Outside publisher','','Tier 1','Mail.Send; User.Read.All','','2026-01-10T00:00:00Z','Available','False'],
    ['Forgotten','app-2','Outside publisher','Vendor Inc.','Tier 0','RoleManagement.ReadWrite.Directory','','','Available','False'],
    ['Assessor','app-3','Outside publisher','','Tier 1','Files.Read.All','Global Reader','2026-01-14T00:00:00Z','Available','True'],
    ['Teams','app-4','Microsoft','','Tier 0','Group.ReadWrite.All','','','Available','False'],
    ['Script','app-5','This tenant','','Tier 0','User.ReadWrite.All','','','Unavailable','False'],
    ['Login','app-6','Outside publisher','','Delegated only','','','','Available','False'],
  ])]);
  const rows = inv.records(model, inv.source(model, '06b-Enterprise-Apps.csv')).rows;
  const set = inventoryDatasets.find(d => d.id === 'enterprise-apps');
  const picked = id => rows.filter(set.signals(model).find(s => s[0] === id)[2]).map(r => r.DisplayName);
  assert.deepEqual(picked('outside'), ['Mailer', 'Forgotten', 'Login']);
  assert.deepEqual(picked('strong'), ['Mailer', 'Forgotten']);
  assert.deepEqual(picked('unverified'), ['Mailer', 'Login']);
  assert.deepEqual(picked('unused'), ['Forgotten'], 'an app without sign-in data is not called unused');
  const column = key => set.columns.find(c => c.key === key);
  assert.equal(column('$permissions').value(rows[0]), '2');
  assert.deepEqual(rows.map(r => inv.shown(column('PermissionTier'), r)), ['Can send mail as anyone', 'Could take over the tenant', 'Can read anyone’s mail, chats or files', 'Could take over the tenant',
    'Could take over the tenant', 'Acts for signed-in users'], 'plain words instead of tiers');
  assert.deepEqual([0, 1, 4].map(i => inv.shown(column('LastSignInDateTime'), rows[i])), ['2026-01-10', 'None recorded', 'Not collected']);

  const finding = raw => ({checkId:'ENTRA-ENTAPP-011.1', setting:'Outside apps', evidence:{raw}});
  assert.deepEqual(evidence.apps(finding('{"Findings":["Mailer: Mail.Send"],"AppIds":["APP-1","app-9"]}'), model),
    {tab:'enterprise-apps', focus:{ordinals:[1], title:'Outside apps', from:'From a finding'}});
  assert.equal(evidence.apps(finding('{"AppIds":[]}'), model), null);
  assert.equal(evidence.apps(finding('{"AppIds":["app-1"]}'), fixture()), null, 'an older run has no app inventory to open');
  assert.equal(evidence.apps({...finding('{"AppIds":["app-1"]}'), checkId:'ENTRA-ADMIN-001.1'}, model), null);
});

test('I17 · app permissions follow the tiers, and each dangerous one says what it allows', () => {
  const tiers = JSON.parse(fs.readFileSync('src/M365-Assess/controls/tier0-permissions.json'));
  const kinds = names => [...new Set(names.map(name => permissions.read(name).kind))].sort();
  assert.deepEqual(kinds(tiers.permissions.map(p => p.permission)), ['lockout', 'takeover']);
  assert.deepEqual(kinds([...tiers.tier1DataAccess, 'full_access_as_app']), ['data', 'send']);
  // The other way round too: nothing is called a takeover path unless the tiers say so.
  const known = new Set(tiers.permissions.map(p => p.permission.toLowerCase()));
  assert.deepEqual([...permissions.known].filter(([name, p]) => ['takeover', 'lockout'].includes(p.kind) && !known.has(name)), []);
  assert.equal([...permissions.known.values()].every(p => /^[a-z]/.test(p.effect) && !/[.()]/.test(p.effect)), true);

  // The apps that the collector lists as readers are the ones the report says can read everything (#1411).
  const reads = new Set(tiers.readsEveryone.map(name => name.toLowerCase()));
  assert.deepEqual(kinds(tiers.readsEveryone), ['data', 'read']);
  assert.deepEqual([...permissions.known].filter(([name, p]) => p.kind === 'read' && !reads.has(name)), []);
  assert.deepEqual(['MailboxItem.Read.All', 'MailboxItem.Export.All', 'MailboxItem.ImportExport.All', 'MailboxItem.ReadWrite.All', 'Chat.Read.All', 'ChannelMessage.Read.All', 'Chat.ReadWrite.All']
    .map(name => permissions.read(name).kind), ['read', 'read', 'data', 'data', 'read', 'read', 'data']);
  assert.equal(permissions.app({PermissionTier:'Other', ApplicationPermissions:'Reports.Read.All'}).why, 'has no permission that this report knows as dangerous');

  // A role held today comes first, and a permission that leads further is named next to it (#1410).
  assert.equal(permissions.app({DirectoryRoles:'Exchange Administrator', ApplicationPermissions:'Mail.Read; RoleManagement.ReadWrite.Directory'}).why,
    'holds Exchange Administrator, and can give any account any admin role (RoleManagement.ReadWrite.Directory)');
  assert.equal(permissions.app({DirectoryRoles:'Exchange Administrator', ApplicationPermissions:'Mail.Read'}).why, 'holds Exchange Administrator');

  // The older interfaces reach mail and files, but SharePoint's User.ReadWrite.All only reaches profiles.
  assert.deepEqual(['User.ReadWrite.All', 'User.ReadWrite.All (SharePoint Online)', 'Sites.FullControl.All (SharePoint Online)', 'Reports.Read.All', 'TeamSettings.ReadWrite.All', 'Exchange.ManageAsApp (Exchange Online)']
    .map(name => permissions.read(name).kind), ['takeover', 'write', 'data', 'other', 'write', 'other']);
  assert.equal(permissions.app({PermissionTier:'Tier 0', ApplicationPermissions:'User.ReadWrite.All (SharePoint Online)'}).high, false);
  // SharePoint's own names for what people consent to (#1497).
  assert.deepEqual(['AllSites.FullControl', 'AllSites.Manage', 'AllSites.Write'].map(name => permissions.read(name).effect),
    ['control every SharePoint site and its files', 'read and change everything in every SharePoint site', 'read and change everything in every SharePoint site']);
  assert.equal(permissions.app({PermissionTier:'', ApplicationPermissions:''}).label, '', 'permissions that were not read say nothing');

  const grants = evidence.grants({checkId:'ENTRA-ENTAPP-003.1'}, '2 finding(s): Sync: Directory.ReadWrite.All; Sync: Group.ReadWrite.All | 3 Microsoft first-party app(s) with Tier 0 permissions (expected, not counted)');
  assert.deepEqual([grants.count, grants.apps.length, grants.note], [2, 1, '3 Microsoft first-party app(s) with Tier 0 permissions (expected, not counted)']);
});

test('I18 · an app record explains its permissions and does not repeat them as raw text', async t => {
  const headers = ['DisplayName','AppId','Origin','PermissionTier','ApplicationPermissions','DelegatedPermissions','Enabled'];
  const data = structuredClone(fixture([table('s4', '06b-Enterprise-Apps.csv', headers, [['Sync tool','app-1','Outside publisher','Tier 0','Mail.Send; Reports.Read.All; RoleManagement.ReadWrite.Directory','User.Read','True']])]).data);
  const {doc, get, wait, button} = await candidate(t, data, '#inventory');
  button('Enterprise apps').click();
  await wait(() => get('.perm-cell'));
  assert.match(get('.perm-cell').textContent, /^Could take over the tenant\s*Can give any account any admin role \(RoleManagement\.ReadWrite\.Directory\)\.$/);
  button('Sync tool').click();
  await wait(() => get('.inv-record'));
  assert.deepEqual([...doc.querySelectorAll('.inv-record .perm-level')].map(e => e.textContent), ['Could take over the tenant', 'Can send mail as anyone', 'Other permissions', 'Acts for signed-in users']);
  const raw = [...doc.querySelectorAll('.inv-record dt')].map(e => e.textContent);
  assert.equal(raw.includes('AppId') && !raw.includes('ApplicationPermissions'), true);
});

test('I07 · outside activity says what was read and never shows an unread activity as zero', async t => {
  const headers = ['RecordType','Activity','OutsideParty','Account','Item','Events','Delivered','NotDelivered','Opened','Downloaded','Files','FirstSeen','LastSeen','State','Days','Detail'];
  const row = values => headers.map(h => values[h] ?? '');
  const cover = (Activity, State, Days, Detail = '') => row({RecordType:'Coverage', Activity, State, Days, Detail});
  const rows = [cover('Outside forwarding set', 'Partial', '180', 'Read in full from 2025-12-01.'), cover('Mail sent to a forwarding address', 'Complete', '90'),
    cover('Files and sites shared outside', 'Complete', '30'), cover('Files opened or downloaded by outsiders', 'Complete', '30'),
    cover('eDiscovery export started', 'Not collected', '180', 'Access denied.'),
    row({RecordType:'FileAccess', Activity:'Files opened or downloaded by outsiders', OutsideParty:'pat@partner.example', Item:'https://x.example/sites/a',
      Events:'3', Opened:'0', Downloaded:'3', Files:'2', LastSeen:'2026-01-10T00:00:00Z', State:'Recorded', Days:'30'})];
  const data = structuredClone(fixture([table('s11', '11d-Outside-Activity.csv', headers, rows)]).data);
  data.indicators = [{checkId:'IOC-INBOXRULE-001.1', status:'Fail', severity:'high', setting:'Inbox rules forwarding to external domains', section:'Compromise', current:'1',
    evidence:{raw:JSON.stringify({total:1, events:[{Time:'', Actor:'ana@example.test', Target:'Rule', Detail:'Exchange delivered 26 message(s) there'}]})}}];
  const {doc, get, wait, button} = await candidate(t, data, '#inventory');
  const tab = [...doc.querySelectorAll('.assess-tabs button')].find(b => /Outside activity/.test(b.textContent));
  assert.equal(tab.querySelector('.inv-count').textContent, '1');
  tab.click();
  await wait(() => get('.inv-coverage'));
  const tiles = Object.fromEntries([...doc.querySelectorAll('.inv-quick .inv-tile')].map(b => [b.querySelector('span').textContent, b]));
  assert.match(tiles['Files opened or downloaded by outsiders'].textContent, /^1.*Last 30 days$/);
  assert.match(tiles['Mail sent to a forwarding address'].textContent, /^0.*Last 90 days, without older inbox rules$/);
  assert.match(tiles['Outside forwarding set'].textContent, /^0.*Last 180 days, partly read$/);
  assert.match(tiles['eDiscovery export started'].textContent, /^—.*Not collected$/);
  assert.equal(doc.querySelectorAll('.inv-table tbody tr').length, 1);
  assert.match(get('.inv-table tbody tr').textContent, /pat@partner\.example.*sites\/a3 downloaded2026-01-10/);
  assert.equal(get('.inv-coverage').open, true);
  assert.match(get('.inv-coverage').textContent, /Partly read, last 180 days\. Read in full from 2025-12-01\..*Access denied\./);
  // The compromise check knows the inbox rules this list cannot.
  button('See each rule').click();
  await wait(() => get('.hunt-table'));
  assert.match(get('.hunt-table').textContent, /Exchange delivered 26 message.*ana@example\.test/);
});

test('failed attempts never count as use, and older accounts get no "never signed in"', () => {
  const row = (name, attempt, patch = {}) => ({...Object.fromEntries(user(name, {LastActivityDateTime:'', LastSignInDateTime:attempt, ...patch})
    .map((cell, i) => [userHeaders[i], cell])), LastAttemptDateTime:attempt});
  const rows = acc.build(fixture())([
    row('Attacked', '2026-01-14T00:00:00Z', {LastActivityDateTime:'2025-08-01T00:00:00Z'}),
    row('Old', '2026-01-14T00:00:00Z', {CreatedDateTime:'2020-01-01T00:00:00Z'}),
    row('New', '2026-01-14T00:00:00Z'), row('Used', '2026-01-10T06:00:00Z', {LastActivityDateTime:'2026-01-10T00:00:00Z'})]);
  const [attacked, old, fresh, used] = rows;
  assert.deepEqual(rows.map(r => r.$tier?.label), ['90–179 days', '365+ days', 'Never signed in', undefined]);
  assert.deepEqual(rows.map(r => !!r.$failed), [true, true, true, false]);
  assert.equal(attacked.$use.text, '2025-08-01');
  assert.equal(old.$use.text, 'Before December 2023');
  assert.equal(fresh.$last, null);
  assert.equal(used.$idle, 5);
  assert.deepEqual(hits(rows, 90, 'never'), ['New']);
});
