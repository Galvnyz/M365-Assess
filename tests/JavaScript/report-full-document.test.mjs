// Export → Full PDF report: the whole assessment as one document to read from front to back.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {candidate, fixture} from './parity/candidate.mjs';

// Opens Export and takes the document at the moment it is sent to the printer.
async function print(t, data, overrides = null) {
  const page = await candidate(t, data, '', overrides);
  const {doc, get, wait} = page;
  let printed;
  const append = doc.body.append.bind(doc.body);
  doc.body.append = (...nodes) => {
    append(...nodes);
    for (const frame of nodes) if (frame.tagName === 'IFRAME') frame.contentWindow.print = () => { printed = {name:doc.title, doc:frame.contentDocument}; };
  };
  get('.shell-tools > .primary').click();
  await wait(() => get('.delivery'));
  get('[aria-label="Print / PDF · Full PDF report"]').click();
  await wait(() => printed);
  const all = selector => [...printed.doc.querySelectorAll(selector)];
  const texts = selector => all(selector).map(el => el.textContent);
  // A check starts with its number.
  const article = name => all('article[id^="check-"]').find(el => el.querySelector('h4').textContent.replace(/^[\d.]+ /,'') === name);
  return {...page, ...printed, body:printed.doc.body.textContent, all, texts, article};
}

test('The full PDF report has every check once, with what was found, the fix and the evidence', async t => {
  const data = fixture();
  Object.assign(data.findings[0],{rationale:'Because of <b>this</b>.', evidence:{raw:JSON.stringify({checked:2, accounts:[
    {upn:'ana@example.test', methods:['Text message','Phone call']},{upn:'ben@example.test', methods:[]}]})}});
  const {ReportModel, name, all, texts, article, body} = await print(t,data);
  const model = ReportModel.create(data);
  assert.match(name,/^[^-].*-Full-Report-2026-01-15$/);
  for (const row of [...model.findings,...model.indicators]) assert.equal(all('article[id="check-' + row.instanceId + '"]').length,1,row.checkId);
  const first = article(data.findings[0].setting);
  const parts = [...first.querySelectorAll('h5')].map(el => el.textContent);
  assert.deepEqual(parts.filter(part => /^(Why|How|Evidence|Framework)/.test(part)),['Why it matters','How to fix it','Evidence','Framework controls']);
  assert.match(first.textContent,/What was foundWhat is recommended/);
  // Evidence of any shape becomes a table with readable headings, and markup stays text.
  assert.deepEqual([...first.querySelectorAll('.evidence table:last-child tbody tr')].map(tr => [...tr.children].map(td => td.textContent)),
    [['ana@example.test','Text message, Phone call'],['ben@example.test','—']]);
  assert.match(first.textContent,/Because of <b>this<\/b>\./);
  assert.ok(first.textContent.indexOf('Because of') < first.textContent.indexOf('How to fix it'));
  assert.equal(all('script, article b b').length,0);
  assert.deepEqual(texts('h2').slice(0,3).map(title => title.replace(/^\d+ /,'')),['Contents','How to read this report','Results at a glance']);
  assert.match(body,/If something is not clear/);
});

test('Every number in the full PDF report leads to a heading with that number', async t => {
  const {doc, all} = await print(t,fixture());
  const links = all('a[href^="#"]');
  assert.ok(links.length > 20);
  for (const link of links) {
    const target = doc.getElementById(link.getAttribute('href').slice(1));
    assert.ok(target,link.outerHTML);
    const heading = /^H\d$/.test(target.tagName) ? target : target.querySelector('h4');
    const number = link.closest('nav') ? link.querySelector('b').textContent : link.closest('td.see') && link.textContent;
    if (number) assert.ok(heading.textContent.startsWith(number + ' '),number + ' leads to ' + heading.textContent);
  }
  // The top of the page names the chapter, so a reader can find a number while turning pages.
  const css = all('style').map(el => el.textContent).join('');
  for (const section of all('section')) assert.ok(css.includes('@page ' + section.style.getPropertyValue('page') + '{@top-right{content:'));
});

test('The full PDF report cuts very long lists and says so', async t => {
  const data = fixture();
  data.findings[0].evidence = {raw:JSON.stringify({accounts:Array.from({length:130},(_,i) => ({upn:'person' + i + '@example.test', state:'enabled'}))})};
  const {article} = await print(t,data);
  const {textContent:text} = article(data.findings[0].setting);
  assert.match(text,/Accounts · 130/);
  assert.match(text,/person99@/);
  assert.doesNotMatch(text,/person100@/);
  assert.match(text,/30 more left out here\. The interactive report has all of them\./);
});

test('The full PDF report says the same thing once', async t => {
  const data = fixture();
  const found = ['App A: Mail.Read','App A: Mail.Read','App B: Mail.Read','App C: Mail.Read','App D: Mail.Read','App E: Mail.Read'];
  const ids = [1,2].map(n => '00000000-0000-4000-8000-00000000000' + n);
  Object.assign(data.findings[0],{current:'6 grants: ' + found.join('; '), evidence:{raw:JSON.stringify({Findings:found, Count:6, Kept:['Not said above'],
    Accounts:[{Id:ids[0], UserPrincipalName:'ana@example.test'},{Id:ids[1], UserPrincipalName:'ben@example.test'}], Unnamed:[{Id:ids[0], State:'on'}]})}});
  const role = (RoleName, MemberDisplayName) => ({RoleName, MemberDisplayName});
  data['admin-roles'] = [role('Billing Administrator','Ana'),role('Global Administrator','Ben'),role('Global Administrator','Ana'),role('Global Administrator','Ben')];
  const {article, all} = await print(t,data);
  const first = article(data.findings[0].setting), evidence = first.querySelector('.evidence').textContent;
  assert.match(first.textContent,/6 grants: App A: Mail\.Read \(2 times\); App B: Mail\.Read; App C/);
  assert.doesNotMatch(evidence,/Mail\.Read/);
  assert.match(evidence,/Count6/);
  assert.match(evidence,/Not said above/);
  // An ID beside a name goes, an ID that is all there is stays.
  const heads = [...first.querySelectorAll('.evidence thead tr')].map(tr => [...tr.children].map(th => th.textContent).join());
  assert.ok(heads.includes('Account'),heads.join(' | '));
  assert.ok(heads.includes('Id,State'),heads.join(' | '));
  const roles = all('table').find(table => /^RoleHeld by/.test(table.textContent));
  assert.deepEqual([...roles.querySelectorAll('tbody tr')].map(tr => [...tr.children].map(td => td.textContent)),
    [['Global Administrator','Ben · Ana'],['Billing Administrator','Ana']]);
});

test('The full PDF report names the most powerful roles of a partner and counts the rest', async t => {
  const data = fixture();
  data.reportExtras = {schemaVersion:'1.0', run:{includeReportSources:true}, references:[], sources:[{sourceId:'s1', fileName:'27-User-Inventory.csv',
    headers:['DisplayName','UserPrincipalName','UserType','ObjectId'], rows:[['Ana','ana@home.example','Member','u1']], rowCount:1,
    availability:'Available', section:'Identity', collector:'Users', status:'Complete', sha256:'a'.repeat(64)}]};
  const Roles = [...Array.from({length:20},(_,i) => 'Minor ' + String(i).padStart(2,'0') + ' Administrator'),'Security Administrator','Global Administrator'];
  Object.assign(data.findings[0],{checkId:'ENTRA-GDAP-001.1', evidence:{raw:JSON.stringify({PartnerGroups:[
    {Name:'Helpers', PartnerTenantId:'11111111-1111-4111-8111-111111111111', PartnerDomain:'partner.example', LegacyDap:true, Roles}]})}});
  const {all} = await print(t,data);
  const row = all('tr').find(tr => tr.firstChild.textContent === 'Partner group');
  assert.match(row.children[2].textContent,/^Legacy delegated admin, no end date · Global Administrator, Security Administrator, Minor 00 Administrator, .*Minor 09 Administrator and 10 more$/);
});

test('The full PDF report leaves out what the assessor hid, and owners, tickets and notes', async t => {
  const data = fixture();
  const {ReportModel} = await candidate(t,data);
  const [row, other] = ReportModel.create(data).findings;
  const {body, texts, article} = await print(t,data,{hiddenFindings:[row.instanceId], hiddenElements:['roadmap-lane-later','appendix-ca-policies'],
    planning:{schemaVersion:'1.0', items:{[other.instanceId]:{owner:'OWNER-SENTINEL', ticket:'TICKET-SENTINEL', notes:'NOTE-SENTINEL'}}}});
  assert.equal(article(row.setting),undefined);
  assert.match(body,/1 check left out by the assessor\. The totals still count it\./);
  assert.doesNotMatch(body,/SENTINEL/);
  assert.equal(texts('h3').some(title => /Later · /.test(title)),false);
  assert.equal(texts('h2').some(title => /Conditional Access policies/.test(title)),false);
});

test('The full PDF report explains only the words that it uses, and never calls a gap a pass', async t => {
  const data = fixture();
  data.findings[0].rationale = 'A break-glass account needs MFA.';
  const {texts, body} = await print(t,data);
  const words = texts('section:has(h2) td:first-child');
  assert.ok(words.includes('Emergency access account'));
  assert.ok(words.includes('MFA (multifactor authentication)'));
  assert.ok(!words.includes('MTA-STS'));
  assert.match(body,/A missing result is not a pass\./);
  const empty = await print(t,{...fixture(), findings:[], indicators:[], assessmentDecisions:null});
  assert.match(empty.body,/This run recorded no configuration checks\./);
  assert.equal(empty.texts('h2').some(title => /Every check|Index of checks|Action plan/.test(title)),false);
});

test('The full PDF report of a redacted copy says that names are left out and has no tenant chapter', async t => {
  const {all, texts} = await print(t,{...fixture(), redacted:{names:0, decisions:0}});
  assert.match(all('.cover')[0].textContent,/left out of this copy/);
  assert.equal(texts('h2').some(title => /Your tenant|Conditional Access policies|Outside access|Changes since/.test(title)),false);
});

test('The full PDF report shows a logo only in a white label report', async t => {
  const tenantLogo = 'data:image/png;base64,iVBORw0KGgo=';
  assert.equal((await print(t,{...fixture(), tenantLogo})).all('.cover img').length,0);
  assert.equal((await print(t,{...fixture(), tenantLogo, whiteLabel:true})).all('.cover img')[0].getAttribute('src'),tenantLogo);
});

test('The full PDF report names the dates Microsoft switches something off and what they affect', async t => {
  const data = fixture();
  assert.doesNotMatch((await print(t,data)).body,/Coming up/);
  data.findings.push({checkId:'EXO-SMTPAUTH-001.1', status:'Warning', severity:'medium', domain:'Exchange Online', section:'Email', setting:'Mailboxes Allowed to Use SMTP AUTH',
    current:'1 mailbox', recommended:'', lane:'later', frameworks:[],
    evidence:{raw:JSON.stringify({Allowed:1, OrganizationAllows:false, TurnedOn:[{Name:'Scanner', Address:'scanner@example.test'}]})}});
  const {texts, body} = await print(t,data);
  assert.ok(texts('h2').some(title => /Coming up$/.test(title)));
  assert.ok(texts('h3').some(title => /Sending mail with only a password \(SMTP AUTH\) · Late January 2027$/.test(title)));
  assert.match(body,/What to do: Move each device or app/);
  assert.match(body,/scanner@example\.test/);
  assert.doesNotMatch((await print(t,data,{hiddenElements:['briefing-coming-up']})).body,/Coming up/);
});

test('The full PDF report has a chapter about AI agents', async t => {
  const headers = ['DisplayName','Origin','Enabled','PermissionTier','ApplicationPermissions','SignInDataStatus','AgentBlueprint','AgentBlueprintOrigin','AgentSponsors','AgentDataStatus'];
  const data = fixture();
  data.reportExtras = {schemaVersion:'1.0', run:{includeReportSources:true}, references:[], sources:[{sourceId:'s1', fileName:'06b-Enterprise-Apps.csv', section:'Identity', collector:'Enterprise Apps', status:'Complete',
    availability:'Available', sha256:'a'.repeat(64), rowCount:2, headers, rows:[['Mail agent','Agent identity','True','Tier 1','Mail.Send','Available','Studio','Microsoft','','Available'],['Helper','Agent identity','True','None','','Available','Studio','Microsoft','ana@example.test','Available']]}]};
  const {all, texts} = await print(t,data);
  assert.ok(texts('h2').some(title => /AI agents$/.test(title)));
  const tables = all('table').map(table => [...table.querySelectorAll('tbody tr')].map(tr => [...tr.children].map(td => td.textContent)));
  assert.ok(tables.some(rows => JSON.stringify(rows) === JSON.stringify([['Studio','Microsoft','2','1']])));
  assert.ok(tables.some(rows => rows.length === 1 && rows[0][0] === 'Mail agent' && /can send mail as anyone \(Mail\.Send\)/.test(rows[0][1]) && rows[0][2] === 'No one'));
});

test('The full PDF report leaves out the evidence heading when every recorded list is empty', async t => {
  const data = fixture();
  Object.assign(data.findings[0],{evidence:{raw:JSON.stringify({Roles:[], Accounts:{Synced:[], Named:''}})}});
  Object.assign(data.findings[1],{evidence:{raw:JSON.stringify({Roles:[], Checked:0})}});
  const {article} = await print(t,data);
  const heads = row => [...article(row.setting).querySelectorAll('h5')].map(el => el.textContent);
  assert.equal(heads(data.findings[0]).includes('Evidence'),false);
  assert.equal(heads(data.findings[1]).includes('Evidence'),true,'a zero is a result');
});
