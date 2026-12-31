import assert from 'node:assert/strict';
import fs from 'node:fs';
import test from 'node:test';
import {transformFileSync} from '@babel/core';
import {candidate} from './parity/candidate.mjs';

const src = 'src/M365-Assess/assets/report/candidate/';
const load = name => transformFileSync(src + name + '.jsx').code;
const {ReportModel, ReportExposures: exp} = new Function('reportViews', 'React', 'ptBaseId', 'ShellIcon',
  ['const {useState, useMemo} = React; const consumerMail = ' + fs.readFileSync('src/M365-Assess/controls/consumer-mail-domains.json') + ';', load('Model'), load('Assessment'), load('Inventory'), load('InventoryAccounts'), load('OutsideAccess'), load('Permissions'), load('Reach'), load('ExposureDevices'), load('Exposures'),
    'return {ReportModel, ReportExposures};'].join('\n'))({}, {useState() {}, useMemo() {}}, id => String(id || '').replace(/\.\d+$/, ''));

// Source ids follow the collector's file number, as the report requires (s1, s2...).
const table = (fileName, headers, rows) => ({sourceId:'s' + (parseInt(fileName, 10) * 10 + ('abcd'.indexOf(fileName.match(/^\d+([a-d])/)?.[1]) + 1)), fileName, headers, rows, rowCount:rows.length,
  availability:'Available', section:'Identity', collector:fileName, status:'Complete', sha256:'a'.repeat(64)});
const finding = (checkId, status, extra = {}) => ({checkId:checkId + '.1', status, severity:'high', domain:'Entra ID',
  section:'Identity', setting:checkId, current:'', lane:'now', ...extra});
const userHeaders = ['DisplayName','UserPrincipalName','UserType','AccountEnabled','LastSignInDateTime','SignInDataStatus','LicenseCount','ObjectId'];
const user = (name, patch = {}) => {
  const row = {DisplayName:name, UserPrincipalName:name.toLowerCase() + '@example.test', UserType:'Member', AccountEnabled:'True',
    LastSignInDateTime:'2026-01-10T00:00:00Z', SignInDataStatus:'Available', LicenseCount:'1', ObjectId:'id-' + name.toLowerCase(), ...patch};
  return userHeaders.map(h => row[h] ?? '');
};
const people = [user('Ana'), user('Ben'), user('Cy'), user('Scanner', {LicenseCount:'0'}), user('Root'),
  user('Old', {LastSignInDateTime:'2025-01-01T00:00:00Z'}), user('Gone', {AccountEnabled:'False'})];
const mfa = names => table('03-MFA-Report.csv', ['UserPrincipalName','IsMfaRegistered'],
  people.map(p => [p[1], String(names.includes(p[0]))]));
const roles = table('04-Admin-Roles.csv', ['RoleName','MemberDisplayName','MemberUPN','MemberType','OnPremisesSyncEnabled'], [
  ['Global Administrator','Root','root@example.test','User','True'],
  ['Global Administrator','Old','old@example.test','User','False'],
  ['Global Administrator','Ana','ana@example.test','User','False'],
  ['Global Administrator','Partners','','Group','']]);
const policy = (name, detail, state = 'enabled') => [name, state, JSON.stringify({assignments:{}, includeApps:['All'], controls:[], clients:['all'], ...detail})];
const policies = rows => table('05-Conditional-Access.csv', ['DisplayName','State','PolicyDetails'], rows);
const perUser = accounts => ({raw:JSON.stringify({checked:6, unread:0, total:accounts.length, shown:accounts.length,
  accounts:accounts.map(n => ({upn:n.toLowerCase() + '@example.test', state:'enforced'}))})});
function model(findings, sources) {
  const data = JSON.parse(fs.readFileSync('tests/Fixtures/Report/legacy-report.json'));
  data.assessedAt = '2026-01-15T12:00:00Z';
  data.findings = findings;
  data.reportExtras = {schemaVersion:'1.0', run:{includeReportSources:true}, references:[], sources};
  return ReportModel.create(data);
}
const users = table('27-User-Inventory.csv', userHeaders, people);
const names = item => item.who.map(w => w.name);
const one = (list, id) => list.find(item => item.id === id);

test('X01 · password-only accounts are proven only with the full per-user list and policy audience', () => {
  const base = [finding('CA-MFA-ALL-001','Fail'), finding('ENTRA-PERUSER-001','Fail', {evidence:perUser(['Ana','Ben'])})];
  const item = one(exp.build(model(base, [users, mfa(['Ana','Ben','Cy']), roles, policies([])])), 'password-only');
  assert.equal(item.certainty, 'Proven');
  assert.match(item.sentence, /^4 enabled accounts can sign in with only a password/);
  assert.deepEqual(names(item).slice(0, 2), ['Old', 'Root']);
  assert.equal(names(item).includes('Gone'), false);
  assert.equal(item.level, 'critical');
  assert.ok(item.chain[0].findingId && item.chain.at(-1).sourceId);

  const cut = [base[0], finding('ENTRA-PERUSER-001','Fail')];
  const likely = one(exp.build(model(cut, [users, mfa(['Ana','Ben','Cy']), roles])), 'password-only');
  assert.equal(likely.certainty, 'Likely');
  assert.match(likely.sentence, /^At least 3 enabled accounts/);
  assert.deepEqual(names(likely).sort(), ['Old', 'Root', 'Scanner']);
  assert.match(likely.note, /per-user MFA list is not in this run/);

  const system = [...people, user('HealthMailbox-1'), user('Sync'), user('Visitor', {UserType:'Guest'})];
  const scoped = table('03-MFA-Report.csv', ['UserPrincipalName','IsMfaRegistered','MfaScope'],
    system.map(p => [p[1], 'False', p[0] === 'Sync' ? 'Excluded' : 'Included']));
  const kept = one(exp.build(model(cut, [table('27-User-Inventory.csv', userHeaders, system), scoped, roles])), 'password-only');
  assert.equal(names(kept).some(name => /HealthMailbox|Sync|Visitor/.test(name)), false);
  assert.match(kept.note, /1 guest left out, because another organization signs them in/);
  assert.match(kept.note, /2 system accounts left out/);
  const mailboxes = table('28-Mailbox-Inventory.csv', ['UserPrincipalName','RecipientTypeDetails'], [[system[0][1],'SchedulingMailbox']]);
  const booked = one(exp.build(model(cut, [table('27-User-Inventory.csv', userHeaders, system), scoped, roles, mailboxes])), 'password-only');
  assert.match(booked.note, /3 system accounts left out/);
});

test('X02 · an MFA policy for a group covers its members, and a risk-only policy covers nobody', () => {
  const audience = table('05b-CA-User-Assignments.csv', ['RecordType','ObjectId','GroupIds','RoleIds'],
    people.map(p => ['User', p[7], ['Cy','Scanner'].includes(p[0]) ? 'g1; g9' : '', '']));
  const rows = [policy('Staff MFA', {assignments:{includeGroups:['G1'], excludeUsers:['id-scanner']}, controls:['mfa']}),
    policy('Risk', {assignments:{includeUsers:['All']}, controls:['mfa'], signInRisk:['high']}),
    policy('Draft', {assignments:{includeUsers:['All']}, controls:['mfa']}, 'disabled')];
  const findings = [finding('CA-MFA-ALL-001','Fail'), finding('ENTRA-PERUSER-001','Pass')];
  const item = one(exp.build(model(findings, [users, mfa([]), policies(rows), audience])), 'password-only');
  assert.equal(item.certainty, 'Proven');
  assert.equal(names(item).includes('Cy'), false);
  assert.equal(names(item).includes('Scanner'), true);
  assert.equal(item.who.length, 5);
  const blind = one(exp.build(model(findings, [users, mfa([]), policies(rows)])), 'password-only');
  assert.equal(blind.certainty, 'Likely');
});

test('X03 · no exposure when the tenant requires MFA, uses security defaults or lacks the sources', () => {
  const sources = [users, mfa([])];
  assert.equal(one(exp.build(model([finding('CA-MFA-ALL-001','Pass')], sources)), 'password-only'), undefined);
  assert.equal(one(exp.build(model([finding('CA-MFA-ALL-001','Unknown')], sources)), 'password-only'), undefined);
  const defaults = [finding('CA-MFA-ALL-001','Fail'), finding('ENTRA-SECDEFAULT-001','Pass', {current:'True'})];
  assert.equal(one(exp.build(model(defaults, sources)), 'password-only'), undefined);
  assert.equal(one(exp.build(model([finding('CA-MFA-ALL-001','Fail')], [users])), 'password-only'), undefined);
  assert.deepEqual(exp.build(model([finding('CA-MFA-ALL-001','Fail')], [])), []);
});

test('X04 · administrators: synced and unused Global Administrators are named, groups are not counted', () => {
  const item = one(exp.build(model([finding('ENTRA-PIM-001','Fail')], [users, roles])), 'administrators');
  assert.equal(item.sentence, 'Of 3 Global Administrators, 1 is controlled by on-premises Active Directory and 1 has not signed in interactively for 379 days.');
  assert.match(item.chain[0].text, /3 user accounts hold Global Administrator, all permanently/);
  assert.match(item.chain[2].text, /^1 has no interactive sign-in in the 90 days/);
  // The link lists exactly the accounts counted, by their row in the user inventory.
  assert.deepEqual(item.chain[2].records.ordinals, [6]);
  assert.equal(item.chain[2].records.tab, 'users');
  assert.deepEqual(item.who.map(w => [w.name, w.reasons.join()]), [['Root', 'Controlled by on-premises Active Directory'],
    ['Old', 'Last interactive sign-in 379 days ago'], ['Ana', '']]);
  const eligible = table('04-Admin-Roles.csv', [...roles.headers, 'AssignmentType'], roles.rows.map((r, i) => [...r, i ? 'Active' : 'Eligible']));
  assert.match(one(exp.build(model([], [users, eligible])), 'administrators').sentence, /^Of 2 Global Administrators/);
  const clean = table('04-Admin-Roles.csv', roles.headers, [roles.rows[2]]);
  assert.equal(one(exp.build(model([], [users, clean])), 'administrators'), undefined);
});

test('X04b · never used, long unused and emergency administrators are told apart', () => {
  const headers = [...userHeaders, 'LastActivityDateTime'];
  const row = (name, patch, activity = '') => [...user(name, patch), activity];
  const accounts = table('27-User-Inventory.csv', headers, [row('New', {LastSignInDateTime:''}), row('Vault', {LastSignInDateTime:''}), row('Quiet', {LastSignInDateTime:'2025-06-01T00:00:00Z'}),
    row('Old', {LastSignInDateTime:'2025-01-01T00:00:00Z'}), row('Ana')]);
  const held = table('04-Admin-Roles.csv', roles.headers, ['New','Vault','Quiet','Old','Ana'].map(n => ['Global Administrator', n, n.toLowerCase() + '@example.test', 'User', 'False']));
  const spare = finding('ENTRA-BREAKGLASS-001','Warning', {evidence:{raw:JSON.stringify({Accounts:[{UserPrincipalName:'Vault@example.test'}], Confidence:'High'})}});
  const item = one(exp.build(model([spare], [accounts, held])), 'administrators');
  assert.equal(item.sentence, 'Of 5 Global Administrators, 1 has never signed in and 2 have not signed in interactively for more than 90 days.');
  assert.match(item.chain[1].text, /^3 have no interactive sign-in in the 90 days before this assessment\. Of these, 1 never signed in\.$/);
  assert.deepEqual(item.chain[1].records.ordinals, [1, 3, 4]);
  assert.deepEqual(item.who.find(w => w.name === 'Vault').reasons, ['Emergency access account']);
  assert.deepEqual(item.who.find(w => w.name === 'New').reasons, ['Never signed in']);
  assert.match(item.note, /^Emergency access accounts are not counted/);
  // Without the emergency result, the same account counts as unused.
  assert.match(one(exp.build(model([], [accounts, held])), 'administrators').sentence, /2 have never signed in/);
  // A session that renews itself is use, so "never" would be wrong.
  const renewed = table('27-User-Inventory.csv', headers, [row('New', {LastSignInDateTime:''}, '2026-01-10T00:00:00Z')]);
  assert.match(one(exp.build(model([], [renewed, held])), 'administrators').sentence, /1 has not signed in interactively for more than 90 days/);
  // An attempt that failed yesterday is not a sign-in.
  const tried = {...renewed, headers:[...headers, 'LastAttemptDateTime'], rows:[[...row('New', {LastSignInDateTime:'2026-01-14T00:00:00Z'}, '2025-01-01T00:00:00Z'), '2026-01-14T00:00:00Z']]};
  assert.match(one(exp.build(model([], [tried, held])), 'administrators').sentence, /1 has not signed in interactively for 379 days/);
});

test('X05 · legacy mail: enabled accounts excluded from the block are joined with MFA and SMTP sign-in', () => {
  const rows = [policy('Block old mail', {assignments:{includeUsers:['All'], excludeUsers:['id-scanner','id-ben','id-gone']},
    controls:['block'], clients:['other'], labels:[{id:'id-scanner', name:'scanner@example.test'}]}),
    policy('Block countries', {assignments:{includeUsers:['All'], excludeUsers:['id-ana']}, controls:['block'], clients:['browser']})];
  const item = one(exp.build(model([finding('EXO-AUTH-002','Fail')], [users, mfa(['Ben']), policies(rows)])), 'legacy-mail');
  assert.equal(item.sentence, '2 accounts are exempt from the block on older mail sign-in, and only 1 of them has MFA.');
  assert.deepEqual(names(item).sort(), ['Ben', 'Scanner']);
  assert.equal(item.chain.length, 3);
  assert.equal(item.chain[0].sourceId, 's50');
  assert.equal(item.certainty, 'Proven');
  const named = one(exp.build(model([], [policies(rows)])), 'legacy-mail');
  assert.deepEqual(names(named), ['scanner@example.test']);
  assert.equal(named.who[0].records, null);
  assert.equal(named.certainty, 'Likely');
});

test('X05b · only a general block counts, and an account that another block covers is not exempt', () => {
  const block = (name, excludeUsers, more = {}) => policy(name, {assignments:{includeUsers:['All'], excludeUsers}, controls:['block'], clients:['other','exchangeActiveSync'], ...more});
  const build = (rows, ...more) => one(exp.build(model([], [users, policies(rows), ...more])), 'legacy-mail');
  // A policy that needs a place, a risk or an unusual app leaves older sign-in open the rest of the time.
  const limited = [block('Countries', ['id-ana'], {locations:['loc-1']}), block('Trusted places', ['id-ana'], {locations:['All'], excludeLocations:['loc-2']}),
    block('Risk', ['id-ana'], {userRisk:['high']}), block('No Office', ['id-ana'], {excludeApps:['Office365']}), block('One app', ['id-ana'], {includeApps:['app-1']}),
    block('Device code', ['id-ana'], {restrictions:{authenticationFlows:{}}})];
  assert.equal(build(limited), undefined);
  const item = build([block('Old mail', ['id-ben','id-cy']), block('Old mail for Cy', [], {assignments:{includeUsers:['id-cy']}}), ...limited]);
  assert.deepEqual(names(item), ['Ben'], 'the second policy covers Cy');
  assert.match(item.chain[0].text, /^The policy that blocks older sign-in methods excludes 1 enabled account: Old mail\.$/);
  // A group exclusion exempts its members too, once the group members are in the run.
  const audience = table('05b-CA-User-Assignments.csv', ['RecordType','ObjectId','GroupIds','RoleIds'], [['User','id-ana','g-1',''], ['User','id-ben','',''], ['User','id-gone','g-1','']]);
  const grouped = build([policy('Old mail', {assignments:{includeUsers:['All'], excludeGroups:['g-1']}, controls:['block'], clients:['other']})], audience);
  assert.deepEqual(names(grouped), ['Ana']);
  // One account reads as one account.
  const single = one(exp.build(model([], [users, mfa([]), policies([block('Old mail', ['id-ben'])])])), 'legacy-mail');
  assert.equal(single.sentence, '1 account is exempt from the block on older mail sign-in and has no MFA.');
  assert.equal(single.chain[1].text, 'This account has no MFA method registered.');
});

test('X06 · forwards and compliance use the tenant domains and the device policy result', () => {
  const boxes = table('28-Mailbox-Inventory.csv', ['DisplayName','PrimarySmtpAddress','ForwardingSmtpAddress'], [
    ['Help','help@example.test','smtp:desk@vendor.example'], ['Ana','ana@example.test','smtp:ben@second.example'],
    ['Ben','ben@example.test','']]);
  const tenant = table('01-Tenant-Info.csv', ['VerifiedDomains'], [['example.test; second.example']]);
  const devices = table('13-Device-Summary.csv', ['DeviceName','ComplianceState'], [['PC-1','noncompliant'],['PC-2','noncompliant'],['PC-3','compliant']]);
  const list = exp.build(model([finding('EXO-FORWARD-001','Fail'), finding('CA-DEVICE-001','Fail')], [boxes, tenant, devices]));
  assert.deepEqual(list.map(item => item.id), ['forwards', 'compliance']);
  assert.deepEqual([list[0].who[0].name, ...list[0].who[0].reasons], ['Help', 'Forwards to vendor.example']);
  assert.equal(list[0].chain.length, 3);
  assert.match(list[1].sentence, /^2 of 3 managed devices are not compliant/);
  const required = exp.build(model([finding('CA-DEVICE-001','Pass')], [devices]));
  assert.deepEqual(required, []);
});

test('X06b · the compliance exposure names the settings that fail most (#1463)', () => {
  const fleet = failing => table('13-Device-Summary.csv', ['DeviceName','ComplianceState'],
    Array.from({length:10}, (_, i) => ['PC-' + i, i < failing ? 'noncompliant' : 'compliant']));
  const settings = table('14b-Compliance-Settings.csv', ['Setting','Platform','NotCompliant'], [
    ['BitLocker','Windows','2'], ['Is active','Windows','5'], ['Is active','iOS','3'], ['Secure Boot','Windows','0'],
    ['Firewall','Windows','1'], ['Antivirus','Windows','4']]);
  const score = devices => table('17-Improvement-Actions.csv', ['ActionName','ImplementationStatus'],
    [['scid_2010','4/' + devices + ' exposed device(s)'], ['scid_96','1/7 exposed device(s)'], ['MFARegistrationV2','9/900 exposed device(s)']]);
  const found = (...sources) => one(exp.build(model([finding('CA-DEVICE-001','Fail')], sources)), 'compliance');

  const most = found(fleet(9), settings, score(25));
  assert.equal(most.level, 'high', 'most devices fail');
  assert.match(most.sentence, /^9 of 10 managed devices are not compliant, .* Most often they fail “Is active”\.$/);
  assert.equal(most.chain[1].text, 'The settings that fail most are “Is active” (8 devices), “Antivirus” (4 devices) and “BitLocker” (2 devices).');
  assert.ok(most.chain[1].sourceId, 'the fact opens the table it comes from');
  assert.match(most.chain[3].text, /^Defender for Endpoint sees at least 25 devices, and Intune manages 10\./);
  assert.match(most.fix, /^Start with “Is active”/);

  assert.equal(found(fleet(6), settings).level, 'medium', 'six of ten is not most of the fleet');
  assert.ok(!found(fleet(9), settings, score(10)).chain.some(step => /Defender/.test(step.text)), 'every device that Defender sees is managed');
  const unread = found(fleet(9));
  assert.doesNotMatch(unread.sentence, /fail “/);
  assert.match(unread.note, /cause is not known/);
});

const activityHeaders = ['RecordType','Activity','OutsideParty','Account','Item','Delivered','NotDelivered','Opened','Downloaded','FirstSeen','LastSeen','State','Days'];
const activity = rows => table('11d-Outside-Activity.csv', activityHeaders, rows.map(row => activityHeaders.map(h => row[h] ?? '')));
const sentTo = (to, delivered, patch = {}) => ({RecordType:'Forward', OutsideParty:to, Item:'Mailbox forwarding, on now', Account:'ana@example.test',
  Delivered:String(delivered), NotDelivered:'0', LastSeen:delivered ? '2026-01-14T08:00:00Z' : '', State:'Recorded', Days:'90', ...patch});
const setFor = (to, patch = {}) => ({RecordType:'ForwardChange', OutsideParty:to, Item:'Mailbox forwarding for ana', Account:'admin@example.test',
  FirstSeen:'2025-12-01T08:00:00Z', LastSeen:'2025-12-01T08:00:00Z', State:'Recorded', Days:'180', ...patch});

test('X09 · a forward shows what Exchange delivered and who set it', () => {
  const boxes = table('28-Mailbox-Inventory.csv', ['DisplayName','PrimarySmtpAddress','ForwardingSmtpAddress'], [['Ana','ana@example.test','smtp:Desk@vendor.example']]);
  const build = (rows, sources = [boxes]) => one(exp.build(model([], [...sources, activity(rows)])), 'forwards');
  const sent = build([sentTo('desk@vendor.example', 12), setFor('desk@vendor.example')]);
  assert.equal(sent.level, 'high');
  assert.equal(sent.sentence, '1 mailbox sends a copy of all mail outside the organization.');
  assert.match(sent.chain[2].text, /^Exchange delivered 12 messages to this address in the last 90 days, including any that people sent there by hand/);
  assert.deepEqual(sent.chain[2].records.ordinals, [1]);
  assert.deepEqual(sent.who[0].reasons, ['Forwards to vendor.example', '12 messages delivered in 90 days, the last on 2026-01-14',
    'Set on 2025-12-01 by admin@example.test']);

  // Only a full trace of every address can lower the level.
  const quiet = build([sentTo('desk@vendor.example', 0, {NotDelivered:'4'})]);
  assert.equal(quiet.level, 'medium');
  assert.equal(quiet.sentence, '1 mailbox is set to send a copy of all mail outside the organization, but no mail was delivered there in the last 90 days.');
  assert.match(quiet.who[0].reasons[1], /blocked or not delivered/);
  for (const state of ['Partial', 'Not collected']) {
    const unsure = build([sentTo('desk@vendor.example', 0, {State:state})]);
    assert.equal(unsure.level, 'high');
    assert.deepEqual(unsure.who[0].reasons, ['Forwards to vendor.example']);
  }

  // The mailbox inventory is optional: the activity report still names the address.
  const alone = build([sentTo('desk@vendor.example', 1), sentTo('rule@vendor.example', 5, {Item:"Inbox rule 'x' set on 2026-01-01"})], []);
  assert.equal(alone.sentence, 'Mailbox forwarding sends a copy of all mail outside the organization.');
  assert.deepEqual(names(alone), ['desk@vendor.example']);
  assert.match(alone.who[0].reasons[0], /^From ana@/);
});

test('X10 · forwards that were set, links used by anyone and exports are named from the audit log', () => {
  const rule = {Item:"Inbox rule '.'", Account:'ben@example.test'};
  const rows = [
    {RecordType:'Coverage', Activity:'Outside forwarding set', State:'Partial', Days:'180'},
    {RecordType:'Coverage', Activity:'Files opened or downloaded by outsiders', State:'Complete', Days:'30'},
    sentTo('desk@vendor.example', 3), setFor('desk@vendor.example'), setFor('drop@evil.example', rule),
    sentTo('drop@evil.example', 7, {Item:"Inbox rule '.' set on 2025-12-01"}),
    {RecordType:'FileAccess', OutsideParty:'Anyone with the link', Item:'https://x.example/sites/a/Plan%20B.docx', Opened:'1', Downloaded:'2', LastSeen:'2026-01-10T00:00:00Z', Days:'30'},
    {RecordType:'FileAccess', OutsideParty:'pat@partner.example', Item:'https://x.example/sites/a', Opened:'0', Downloaded:'9', LastSeen:'2026-01-10T00:00:00Z', Days:'30'},
    {RecordType:'Export', Item:'Case 7', Account:'admin@example.test', FirstSeen:'2026-01-02T00:00:00Z', LastSeen:'2026-01-02T00:00:00Z', Days:'180'},
  ];
  const list = exp.build(model([], [activity(rows)]));
  const change = one(list, 'forward-changes');
  // The mailbox forward that is still on belongs to the forwards exposure, not here.
  assert.deepEqual(names(change), ['drop@evil.example']);
  assert.equal(change.level, 'high');
  assert.equal(change.sentence, 'Rules or settings that forward mail outside the organization were set once in the last 180 days.');
  assert.match(change.note, /not whether it is still there.*could not be read/);
  const link = one(list, 'anonymous-use');
  assert.equal(link.sentence, '1 item was opened or downloaded in the last 30 days through links that work for anyone.');
  assert.deepEqual([link.who[0].name, ...link.who[0].reasons], ['Plan B.docx', 'Opened 1 time', 'Downloaded 2 times', 'Last used 2026-01-10']);
  assert.equal(link.note, '');
  assert.deepEqual(link.who[0].records.ordinals, [7]);
  const moved = one(list, 'ediscovery-exports');
  assert.deepEqual([moved.who[0].name, ...moved.who[0].reasons], ['Case 7', 'Started on 2026-01-02 by admin@example.test']);
  assert.deepEqual(exp.build(model([], [activity(rows.slice(0, 2))])), []);
});

test('X11 · outside apps that read everything are listed only when they signed in lately', () => {
  const app = (Name, LastSignIn, patch = {}) => ({Name, AppId:Name, PublisherTenant:'t', Permissions:['Mail.Read'], LastSignIn, IsAssessmentApp:false, ...patch});
  const apps = [app('Backup', '2026-01-14T00:00:00Z'), app('Old', '2025-06-01T00:00:00Z'), app('Never', ''),
    app('Assessment', '2026-01-15T00:00:00Z', {IsAssessmentApp:true})];
  const build = raw => one(exp.build(model([finding('ENTRA-ENTAPP-011','Warning', {evidence:{raw}})], [users])), 'reader-apps');
  const item = build(JSON.stringify({DataReaders:apps}));
  assert.equal(item.sentence, '1 outside app that can read everyone’s mail, chats or files signed in during the last 30 days.');
  assert.deepEqual([item.who[0].name, ...item.who[0].reasons], ['Backup', 'Can read mail in every mailbox (Mail.Read)', 'Last sign-in 2026-01-14']);
  assert.match(item.chain[0].text, /^3 apps from other organizations have permission/);
  assert.equal(item.certainty, 'Likely');
  assert.equal(build(JSON.stringify({DataReaders:[]})), undefined);
  // A report from an older version saved this evidence as plain text.
  assert.equal(build('@{Findings=System.Object[]; Count=1}'), undefined);
});

const evidence = value => ({evidence:{raw:JSON.stringify(value)}});
// The indicators live beside the findings in the report data.
const withIndicators = (findings, sources, indicators) => {
  const data = structuredClone(model(findings, sources).data);
  data.indicators = indicators;
  return ReportModel.create(data);
};
const inboxRule = (rule, to, patch = {}) => ({Actor:'ana@example.test', Target:rule, Detail:'Rule (enabled) sends mail to external address(es): ' + to,
  Destination:/gmail/.test(to) ? 'Personal mail' : 'Other', Addresses:to, ...patch});

test('X12 · mail sent to personal accounts is its own exposure, named by mailbox and rule', () => {
  const saved = {Forwards:[{Kind:'Mailbox forwarding', Name:'ben@example.test', Address:'ben@gmail.com'}, {Kind:'Mail flow rule', Name:'Copy', Address:'boss@icloud.com'}]};
  const rules = {...finding('IOC-INBOXRULE-001','Fail'), ...evidence({events:[inboxRule('Home', 'ana@gmail.com'), inboxRule('Desk', 'desk@vendor.example'),
    inboxRule('Off', 'x@gmail.com', {Detail:'Rule (disabled) sends mail to external address(es): x@gmail.com'}),
    // A name that looks like an address, for a recipient that is not in the directory (#1441), is not a place mail goes to.
    inboxRule('Gone', '', {Detail:"Rule (enabled) sends mail to a recipient that Exchange does not have in its directory: 'old@gmail.com'", Destination:''})]})};
  const boxes = table('28-Mailbox-Inventory.csv', ['DisplayName','UserPrincipalName','PrimarySmtpAddress','ForwardingSmtpAddress'], [
    ['Ben','ben@example.test','ben@example.test','smtp:ben@gmail.com'], ['Help','help@example.test','help@example.test','smtp:desk@vendor.example']]);
  const list = exp.build(withIndicators([finding('EXO-PERSONALMAIL-001','Fail', evidence(saved))], [boxes, activity([sentTo('ana@gmail.com', 4)])], [rules]));
  const item = one(list, 'personal-mail');
  assert.equal(item.sentence, '3 forwards and rules send business mail to personal mail accounts.');
  assert.deepEqual(item.who.map(w => [w.name, ...w.reasons]), [['Ben', 'Mailbox forwarding', 'Sends to ben@gmail.com'],
    ['Copy', "Mail flow rule 'Copy'", 'Sends to boss@icloud.com'],
    ['ana@example.test', "Inbox rule 'Home'", 'Sends to ana@gmail.com', '4 messages delivered in 90 days, the last on 2026-01-14']]);
  assert.equal(item.level, 'high');
  assert.ok(item.chain[0].findingId && item.chain[1].findingId);

  // The other outside forwards keep their exposure, now with the inbox rule.
  const other = one(list, 'forwards');
  assert.equal(other.sentence, '1 mailbox and 1 inbox rule send mail outside the organization.');
  assert.deepEqual(names(other), ['Help', "Rule 'Desk'"]);
  assert.equal(other.note.includes('Compromise section'), false);

  // One rule with two addresses is one rule, and its mail counts together.
  const two = {...finding('IOC-INBOXRULE-001','Fail'), ...evidence({events:[inboxRule('Both', 'desk@vendor.example; copy@vendor.example'), inboxRule('Home', 'ana@gmail.com; ana@outlook.com')]})};
  const headers = [...activityHeaders, 'PartyType'];
  const traced = [['desk@vendor.example', 4], ['copy@vendor.example', 3, {LastSeen:'2026-01-02T00:00:00Z'}], ['ana@gmail.com', 1, {PartyType:'Personal mail'}], ['ana@outlook.com', 1, {PartyType:'Personal mail'}]]
    .map(([to, sent, more]) => sentTo(to, sent, {Item:'Inbox rule', ...more}));
  const twice = exp.build(withIndicators([], [users, table('11d-Outside-Activity.csv', headers, traced.map(r => headers.map(h => r[h] ?? '')))], [two]));
  const rule = one(twice, 'forwards');
  assert.equal(rule.count, 1);
  assert.equal(rule.sentence, '1 inbox rule sends mail outside the organization.');
  assert.deepEqual(rule.who.map(w => [w.name, ...w.reasons]), [["Rule 'Both'", 'In the mailbox of ana@example.test', 'Sends to desk@vendor.example, copy@vendor.example',
    '7 messages delivered in 90 days, the last on 2026-01-14']]);
  assert.deepEqual(rule.who[0].records.ordinals, [1, 2]);
  assert.equal(one(twice, 'personal-mail').sentence, '1 forward or rule sends business mail to personal mail accounts.');
});

test('X12b · an old inbox rule says what Exchange delivered from the compromise check', () => {
  const to = (Address, Delivered, more = {}) => ({Address, Delivered, NotDelivered:0, State:'Recorded', LastSeen:Delivered ? '2026-01-12' : '', Days:90, ...more});
  const build = (...events) => one(exp.build(withIndicators([], [users], [{...finding('IOC-INBOXRULE-001','Fail'), ...evidence({events})}])), 'forwards');
  const item = build(inboxRule('Used', 'desk@vendor.example', {Deliveries:[to('desk@vendor.example', 26)]}), inboxRule('Idle', 'old@vendor.example', {Deliveries:[to('old@vendor.example', 0)]}));
  assert.deepEqual(item.who.map(w => w.reasons.at(-1)), ['26 messages delivered in 90 days, the last on 2026-01-12', 'No mail sent there in the last 90 days']);
  assert.equal(item.who[0].records, null, 'the activity report has no row to open');
  const step = item.chain.find(s => /^Exchange delivered 26 messages/.test(s.text));
  assert.ok(step.findingId);
  // One rule that never delivered lowers the level only when every address was traced in full.
  assert.equal(build(inboxRule('Idle', 'old@vendor.example', {Deliveries:[to('old@vendor.example', 0)]})).sentence,
    '1 inbox rule is set to send mail outside the organization, but no mail was delivered there in the last 90 days.');
  assert.equal(build(inboxRule('Idle', 'old@vendor.example', {Deliveries:[to('old@vendor.example', 0, {State:'Partial'})]})).level, 'high');
});

test('X13 · a personal forward known only from the audit log is not called current', () => {
  const headers = [...activityHeaders, 'PartyType'];
  const row = {...setFor('ana@gmail.com', {Item:"Inbox rule 'Home'", Account:'ana@example.test'}), PartyType:'Personal mail'};
  const list = exp.build(model([], [table('11d-Outside-Activity.csv', headers, [headers.map(h => row[h] ?? '')])]));
  assert.deepEqual(list.map(item => item.id), ['personal-mail']);
  assert.equal(list[0].sentence, 'A forward to a personal mail account was set once in the last 180 days.');
  assert.equal(list[0].level, 'medium');
  assert.match(list[0].chain[0].text, /may have been removed since/);
  assert.match(list[0].note, /Compromise section reads them/);
});

const grants = rows => table('11c-Mailbox-Permissions.csv', ['Mailbox','MailboxAddress','PermissionType','GrantedTo'], rows);
const many = name => ['one','two','three','four','five'].map(box => [box, box + '@example.test', 'FullAccess', name]);

test('X14 · mailbox access names delegates with many mailboxes, no MFA, admin roles or no owner', () => {
  const rows = [...many('ben@example.test'), ['Cy','cy@example.test','FullAccess','ana@example.test'], ['Cy','cy@example.test','SendOnBehalf','Root'],
    ['Ben','ben@example.test','FullAccess','gone@example.test'], ['Ben','ben@example.test','SendAs','S-1-5-21-1-2-3-400'], ['Ana','ana@example.test','FullAccess','ana@example.test'],
    ['Ana','ana@example.test','SendOnBehalf','cy@example.test']];
  const item = one(exp.build(model([], [grants(rows), users, mfa(['Ana','Cy']), roles])), 'mailbox-access');
  assert.equal(item.sentence, 'Of 6 accounts with access to other people’s mailboxes, 1 can open 5 or more, 1 has no MFA method and 1 is an administrator.');
  assert.deepEqual(item.who.map(w => [w.name, ...w.reasons]), [['Ben', 'Opens 5 mailboxes', 'No MFA method registered'],
    ['Ana', 'Opens 1 mailbox', 'Global Administrator'], ['Gone', 'Opens 1 mailbox', 'Disabled account'],
    ['Deleted account', 'Sends from 1 mailbox', 'S-1-5-21-1-2-3-400']]);
  assert.equal(item.level, 'high');
  assert.equal(item.certainty, 'Proven');
  // The link opens the five grants, not the whole table.
  const open = item.chain.find(step => /5 or more mailboxes/.test(step.text));
  assert.deepEqual([open.records.tab, open.records.ordinals], ['mailbox-access', [1,2,3,4,5]]);

  const alone = one(exp.build(model([], [grants(many('ben@example.test'))])), 'mailbox-access');
  assert.equal(alone.certainty, 'Likely');
  assert.match(alone.note, /user inventory is not in this run/);
  assert.equal(one(exp.build(model([], [grants([['Cy','cy@example.test','FullAccess','ana@example.test']]), users, mfa(['Ana'])])), 'mailbox-access'), undefined);
});

test('X14b · shared mailboxes are counted apart, and using many of them is no finding', () => {
  const typed = rows => table('11c-Mailbox-Permissions.csv', ['Mailbox','MailboxAddress','PermissionType','GrantedTo','MailboxType'], rows);
  const shared = (name, access = 'FullAccess') => ['one','two','three','four','five'].map(box => [box, box + '@example.test', access, name, 'SharedMailbox']);
  const registered = mfa(['Ana','Cy']);
  // An administrator with MFA who uses five shared mailboxes does normal work.
  assert.equal(one(exp.build(model([], [typed(shared('ana@example.test')), users, registered, roles])), 'mailbox-access'), undefined);
  const item = one(exp.build(model([], [typed([...shared('ben@example.test'), ['Cy','cy@example.test','FullAccess','ben@example.test','UserMailbox'],
    ['Desk','desk@example.test','SendAs','gone@example.test','RoomMailbox'], ['Desk','desk@example.test','SendOnBehalf','ana@example.test','RoomMailbox']]), users, registered, roles])), 'mailbox-access');
  assert.equal(item.sentence, 'Of 3 accounts with access to other people’s or shared mailboxes, 1 has no MFA method and 1 is unused.');
  assert.deepEqual(item.who.map(w => [w.name, ...w.reasons]), [['Ben', 'Opens 1 mailbox', 'Uses 5 shared mailboxes', 'No MFA method registered'], ['Gone', 'Uses 1 shared mailbox', 'Disabled account']]);
  assert.deepEqual(item.chain.slice(0, 2).map(step => [step.text, [...step.records.ordinals].sort()]), [['1 account or group has direct access to someone else’s mailbox.', [6]],
    ['3 accounts and groups have direct access to a shared, room or equipment mailbox.', [1,2,3,4,5,7,8]]]);
  assert.doesNotMatch(item.note, /not to shared mailboxes/);
});

test('X15 · devices assigned to unused, deleted or administrator accounts are named with the reason', () => {
  const devices = table('13-Device-Summary.csv', ['DeviceName','UserDisplayName','UserPrincipalName'], [['PC-1','Ben','ben@example.test'], ['PC-2','Gone','gone@example.test'],
    ['PC-3','Old','old@example.test'], ['PC-4','Left','left@example.test'], ['PC-5','Scanner','scanner@example.test'], ['KIOSK','','']]);
  const item = one(exp.build(model([], [devices, users, roles])), 'device-users');
  assert.equal(item.sentence, '5 of 6 managed devices are assigned to an account that needs a second look, or to nobody.');
  assert.deepEqual(item.who.map(w => [w.name, ...w.reasons]), [['PC-3', 'Old', 'Administrator: Global Administrator', 'Last sign-in 379 days ago'],
    ['PC-2', 'Gone', 'Disabled account'], ['PC-4', 'Left', 'Account no longer exists'], ['PC-5', 'Scanner', 'No license'], ['KIOSK', 'No user recorded']]);
  assert.equal(item.level, 'medium');
  assert.match(item.note, /kiosk devices often have no user/);
  assert.equal(one(exp.build(model([], [devices])), 'device-users'), undefined);
  // The most powerful role is named, whatever the order in the file. A reader role does not make an administrator.
  const held = table('04-Admin-Roles.csv', ['RoleName','MemberDisplayName','MemberUPN','MemberType','AssignmentType'], [['Global Administrator','Ben','ben@example.test','User','Active'],
    ['Teams Administrator','Ben','ben@example.test','User','Active'], ['Global Reader','Cy','cy@example.test','User','Active'], ['User Administrator','Cy','cy@example.test','User','Eligible']]);
  const pair = table('13-Device-Summary.csv', devices.headers, [devices.rows[0], ['PC-6','Cy','cy@example.test']]);
  assert.deepEqual(one(exp.build(model([], [pair, users, held])), 'device-users').who.map(w => w.reasons), [['Ben', 'Administrator: Global Administrator']]);
  const kiosk = table('13-Device-Summary.csv', devices.headers, [devices.rows[5]]);
  assert.equal(one(exp.build(model([], [kiosk, users, roles])), 'device-users').level, 'low');
});

test('X16 · open mailing lists rank higher when the tenant’s mail can be spoofed', () => {
  const saved = {Broad:['all@example.test'], OpenLists:[{Name:'All Staff', Address:'all@example.test', Members:140, Use:'Everyone'}, {Name:'Vendors', Address:'v@example.test', Members:3, Use:''}]};
  const build = more => one(exp.build(model([finding('EXO-GROUPSENDER-001','Fail', evidence(saved)), ...more], [users])), 'open-lists');
  const item = build([finding('DNS-DMARC-001','Fail'), finding('DNS-SPF-001','Pass')]);
  assert.equal(item.level, 'high');
  assert.equal(item.sentence, 'Anyone outside the organization can write to 1 large or all-staff mailing list.');
  assert.deepEqual([item.who[0].name, ...item.who[0].reasons], ['All Staff', '140 members', 'Named like an all-staff list']);
  assert.match(item.chain[1].text, /^The DMARC check fails/);
  assert.equal(build([]).level, 'medium');
});

test('X17 · an administrator with only text message codes is named', () => {
  const methods = table('03-MFA-Report.csv', ['UserPrincipalName','IsMfaRegistered','MfaStrength'], [['ana@example.test','True','Weak'], ['root@example.test','True','Standard']]);
  const clean = table('04-Admin-Roles.csv', roles.headers, [roles.rows[2]]);
  const item = one(exp.build(model([], [users, clean, methods])), 'administrators');
  assert.equal(item.sentence, 'Of 1 Global Administrator, 1 has no MFA method stronger than a text message or phone call.');
  assert.deepEqual(item.who[0].reasons, ['Only text message, phone call or email codes']);
});

test('X18 · an outside party that administers the tenant is named, and an unused one ranks higher', () => {
  const apps = lastSignIn => table('06b-Enterprise-Apps.csv', ['DisplayName','AppId','Origin','PublisherTenantId','Domains','Enabled','PermissionTier','CreatedDateTime','LastSignInDateTime','SignInDataStatus'],
    [['Remote tool','a1','Outside publisher','11111111-1111-1111-1111-111111111111','oldmsp.example','True','Tier 0','2023-01-01T00:00:00Z',lastSignIn,'Available']]);
  const active = one(exp.build(model([], [users, apps('2026-01-10T00:00:00Z')])), 'outside-admins');
  assert.equal(active.level, 'medium');
  assert.equal(active.sentence, '1 outside party could take control of the tenant.', 'an app permission is a way to get there, not a role');
  assert.match(active.chain[1].text, /^It holds no admin role today, but an app of theirs/);
  assert.deepEqual(active.who[0].records, {tab:'outside-access', ordinals:[1], title:'oldmsp.example'});
  const unused = one(exp.build(model([], [users, apps('2024-01-10T00:00:00Z')])), 'outside-admins');
  assert.equal(unused.level, 'high');
  assert.equal(unused.sentence, '1 outside party could take control of the tenant and shows no use in 90 days.');
  assert.equal(unused.chain[2].text, 'It shows no use in the last 90 days.');
  assert.deepEqual(unused.who[0].reasons, ['Enterprise app', 'The app Remote tool has an app permission that is a known way to take over a tenant', 'No use in 90 days']);

  // A name match alone is a hint, so the exposure is only likely.
  const named = [...people, user('Oldmsp', {UserPrincipalName:'oldmsp@example.test'})];
  const held = table('04-Admin-Roles.csv', ['RoleName','MemberDisplayName','MemberUPN','MemberType'], [['Global Administrator','Oldmsp','oldmsp@example.test','User']]);
  const contact = table('01-Tenant-Info.csv', ['TenantId','VerifiedDomains','TechnicalNotificationMails'], [['t','example.test','noc@oldmsp.example']]);
  const guess = one(exp.build(model([], [table('27-User-Inventory.csv', userHeaders, named), held, contact])), 'outside-admins');
  assert.equal(guess.sentence, '1 outside party can administer the tenant.');
  assert.equal(guess.certainty, 'Likely');
  assert.deepEqual(guess.who[0].reasons, ['Account with this name']);
});

test('X07 · exposures join the area they affect and rank with the other priorities', async t => {
  const data = JSON.parse(fs.readFileSync('tests/Fixtures/Report/legacy-report.json'));
  data.assessmentDecisions = null;
  data.indicators = [];
  const at = (id, severity) => ({...finding(id,'Fail'), severity, lane:'now', domain:'Identity'});
  data.findings = [at('ENTRA-CONSENT-001','critical'), at('CA-MFA-ALL-001','medium'), finding('ENTRA-PERUSER-001','Pass')];
  data.reportExtras = {schemaVersion:'1.0', run:{includeReportSources:true}, references:[], sources:[users, mfa([]), roles, policies([])]};
  const {doc, get, ReportModel, ReportBriefing} = await candidate(t, data);
  const view = ReportBriefing.project(ReportModel.create(data));
  // A critical exposure lifts the medium sign-in check it explains.
  assert.deepEqual(Array.from(view.priorities, g => [g.key, g.level, g.exposures.length, g.rows.length]),
    [['admin','critical',1,0], ['apps','critical',0,1], ['signin','critical',1,1]]);
  assert.match(get('.brief-story').textContent, /Protect administrator access.*Of 3 Global Administrators/);
  assert.match(get('.brief-story .primary').textContent, /See how we know/);
  const cards = [...doc.querySelectorAll('.brief-risk')];
  assert.match(cards[2].querySelector('summary').textContent, /1 exposure · 1 failure.*6 enabled accounts can sign in with only a password/);
  assert.match(cards[2].textContent, /What to do.*Accounts.*How we know.*Related checks/);
  assert.doesNotMatch(cards[0].textContent, /Plan th/);
  const hidden = await candidate(t, data, '#briefing', {hiddenElements:['briefing-exposures']});
  assert.equal(hidden.get('.brief-exposure'), null);
  assert.equal(hidden.doc.querySelectorAll('.brief-risk').length, 2);
});

test('X08 · an account behind an exposure opens alone, with the sign-in date that flagged it', async t => {
  const data = model([finding('ENTRA-PIM-001','Fail')], [users, mfa([]), roles]).data;
  const {doc, get, wait, button} = await candidate(t, data);
  const facts = [...doc.querySelectorAll('.brief-facts li')];
  facts.find(li => /interactive sign-in/.test(li.textContent)).querySelector('button').click();
  await wait(() => get('.inv-focus'));
  assert.match(get('.inv-focus').textContent, /no interactive sign-in in over 90 days.*Showing 1 of 7 records in Users/);
  assert.equal(get('.inv-review'), null);
  const [name, , signIn] = get('.inv-table tbody tr').children;
  assert.equal(name.textContent, 'Old');
  assert.equal(signIn.textContent, '2025-01-01 (379 days earlier)');
  assert.ok(get('.inv-detail'));
  button('Show all users').click();
  await wait(() => get('.inv-review') && !get('.inv-focus'));
});
