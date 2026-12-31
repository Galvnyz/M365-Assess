import assert from 'node:assert/strict';
import fs from 'node:fs';
import {test} from 'node:test';
import {transformFileSync} from '@babel/core';
import {JSDOM} from 'jsdom';
import {fixture, candidate} from './parity/candidate.mjs';

const modules = ['Model','Evidence','Explore','../06-PostureRules','Assessment','Inventory','ExposureDevices','Exposures','BriefPriorities','ComingUp','Briefing','Delivery','Print','ClientSummary'].map(file =>
  transformFileSync('src/M365-Assess/assets/report/candidate/'+file+'.jsx').code);
const {ReportModel,ReportDelivery,ReportExplore,technicalReport,clientSummary} = new Function('reportViews','appearance','microsoftDeadlines',
  [...modules,'return { ReportModel,ReportDelivery,ReportExplore,technicalReport,clientSummary };'].join('\n'))({},{defaults:{mode:'dark',density:'comfort'}},
  JSON.parse(fs.readFileSync('src/M365-Assess/controls/microsoft-deadlines.json','utf8')));

test('O02 O01 active plan and original roadmap use the same effective lanes and distinct columns', () => {
  const data = fixture();
  data.assessmentDecisions = null;
  const model = ReportModel.create(data,{overrides:{roadmapOverrides:{'ENTRA-ADMIN-004.1':'later'}}});
  const row = model.findings[0];
  const csv = ReportDelivery.roadmap(model);
  assert.match(csv,/^\uFEFFLane,Setting,CheckID,Severity,Effort,Domain,Section,CurrentValue,RecommendedValue,Remediation,LearnMore,ControlRef,Owner,Ticket,Notes\r\n/);
  assert.match(csv,/"Later","Admin MFA Method Strength"/);
  assert.match(csv,/"cis-m365-v6: 1.2.3"/);
  const text = ReportDelivery.actionCsv([row],{[row.instanceId]:{owner:'=2+3',ticket:'123',notes:'line 1\n"quoted"'}});
  assert.match(text,/"'=2\+3"/);
  assert.match(text,/"line 1\n""quoted"""/);
  assert.ok(!csv.includes('quoted'));
  assert.match(ReportDelivery.roadmap(model,{[row.instanceId]:{owner:'Ana',ticket:'=1',notes:'Call "first"'}}),/"Ana","'=1","Call ""first"""/);
  assert.ok(!text.includes('Internal app grants'));
  const entries = ReportExplore.select(model, {}, {});
  assert.equal(entries.find(e=>e.row.status === 'Pass').cells.sequence,'Done');
  assert.equal(entries.find(e=>e.row.status === 'Skipped').cells.sequence,'—');
});

test('O05 save, reopen and finalize twice with hostile notes and a clean root', () => {
  const doc = new JSDOM('<html data-report-candidate lang="en"><head><title>Report</title></head><body><div id="root"><dialog>draft UI</dialog></div><script id="report-overrides">window.REPORT_OVERRIDES=null;</script></body></html>').window.document;
  const model = ReportModel.create(fixture());
  const note = '</script><script>draft-note()</script>';
  const props = {model, preferences:{scale:'large'},decisions:model.data.assessmentDecisions,
    overrides:{hiddenFindings:['gf-1'],roadmapOverrides:{'gf-2':'now'},planning:{schemaVersion:'1.0',items:{'gf-2':{notes:note}}}}};
  const reopen = html => {
    const d = new JSDOM(html).window.document;
    assert.equal(d.querySelector('#root').childNodes.length,0);
    assert.equal(d.scripts.length,1);
    return {doc:d,state:JSON.parse(d.scripts[0].textContent.replace(/^window.REPORT_OVERRIDES = /,'').slice(0,-1))};
  };
  const working = reopen(ReportDelivery.copyDocument(doc,props,false));
  assert.equal(working.state.planning.items['gf-2'].notes,note);
  assert.equal(working.state.preferences.scale,'large');
  const first = ReportDelivery.copyDocument(working.doc,props,true);
  assert.doesNotMatch(first,/draft-note|draft UI/);
  const finalized = reopen(first);
  assert.equal(finalized.state.preferences,undefined);
  assert.deepEqual(finalized.state.hiddenFindings,['gf-1']);
  assert.equal(finalized.state.roadmapOverrides['gf-2'],'now');
  assert.deepEqual(finalized.state.decisions,props.decisions);
  assert.deepEqual(reopen(ReportDelivery.copyDocument(finalized.doc,props,true)).state,finalized.state);
  assert.equal(doc.querySelector('#root').textContent,'draft UI');
});

test('O06 fresh aggregate HTML excludes source payloads, links and identifiers', () => {
  const data = fixture();
  data.tenant[0].OrgDisplayName = 'PRIVATE-SENTINEL';
  data.findings[0].current = '<script>unsafe()</script>';
  data.reportExtras = {schemaVersion:'1.0',run:{quickScan:true},artifacts:[{base64:'PRIVATE-BASE64'}]};
  data.indicators = [{status:'Unknown',checkId:'IOC-FIXTURE'}];
  const html = ReportDelivery.summary(ReportModel.create(data));
  assert.doesNotMatch(html,/script|PRIVATE-|example\.test|href|https?:|11111111-|unsafe|fixture|Admin MFA|REPORT_DATA/i);
  assert.match(html,/Quick Scan · Critical and high severity only/);
  assert.match(html,/inconclusive/i);
  assert.match(html,/incomplete/i);
  assert.doesNotMatch(html,/<aside>/);
  assert.ok(html.indexOf('Collection coverage') > html.indexOf('Observed pass rate'));
  assert.ok(html.indexOf('Collection coverage') < html.indexOf('Open work'));
  assert.match(html, /<b>Collectors<\/b> · 1 partial \(Identity\)/);
  assert.match(html, /<b>Unassessed checks<\/b> · 1 not collected · 1 skipped/);
  assert.match(html,/2 of 4/);
  assert.match(html,/2 of 5/);
});

test('Executive coverage counts collectors, groups by workload and excludes supplied descriptions', () => {
  const data = fixture();
  data.collection.collectors = [
    ...['Mailbox Summary','Mail Flow','EXO Email Policies','EXO Security Config',
      'Defender Policies','Defender Security Config'].map(Collector => ({Collector,Status:'Skipped'})),
    {Collector:'DNS Email Authentication',Status:'Complete'},
    {Collector:'DLP Policies',Status:'Failed',Error:'PRIVATE-ERROR'},
    {Collector:'PRIVATE-COLLECTOR',Section:'Identity',Status:'Partial'},
    {Collector:'<img src=x>',Section:'PRIVATE-SECTION',Status:'Partial'},
    {Collector:'PRIVATE-COLLECTOR',Section:'Teams',Status:'PRIVATE-STATUS'},
  ];
  const html = ReportDelivery.summary(ReportModel.create(data));
  assert.match(html,/6 skipped \(Exchange Online, Defender policies\) · 1 failed \(Data loss prevention\)/);
  assert.match(html,/2 partial \(Identity, Other sources\) · 1 with other issues \(Other sources\)/);
  assert.doesNotMatch(html,/Email DNS|PRIVATE-|<img|DLP Policies|Mail Flow|EXO Security/);
  assert.doesNotMatch(ReportDelivery.summary(ReportModel.create({})),/<b>Collectors/);
});

test('Executive summary and filename retain only the validated assessment day in the original zone', () => {
  for (const assessedAt of ['2024-02-29','2024-02-29 09:22:30','2024-02-29T23:45:00.1234567Z',
    '2024-02-29T00:05:00+14:00','2024-02-29T23:50:00-08:00']) {
    const model = ReportModel.create({assessedAt});
    assert.equal(ReportDelivery.summaryName(model),'Executive-Summary-2024-02-29.html');
    assert.match(ReportDelivery.summary(model),/Assessed on <time datetime="2024-02-29">2024-02-29<\/time>/);
  }
  for (const assessedAt of [null,undefined,'',['2024-02-29'],'0000-01-01','2025-02-29','2026-13-01',
    '2026-07-15 24:00:00','2026-07-15T12:05:00+29:00','2026-07-15"><img src=PRIVATE-X>']) {
    const model = ReportModel.create({assessedAt});
    assert.equal(ReportDelivery.summaryName(model),'Executive-Summary.html');
    const html = ReportDelivery.summary(model);
    assert.match(html,/Assessment date unavailable/);
    assert.doesNotMatch(html,/<time|<img|PRIVATE-/);
  }
});

test('The executive summary download uses the assessment date and says what was saved', async t => {
  const {win,get,wait,button} = await candidate(t,fixture());
  let name;
  win.URL.createObjectURL = () => 'blob:brief';
  win.HTMLAnchorElement.prototype.click = function () { name = this.download; };
  button('Export').click();
  await wait(() => get('.delivery'));
  get('[aria-label="HTML · Executive summary"]').click();
  assert.equal(name,'Executive-Summary-2026-01-15.html');
  await wait(() => get('.export-status [role=status]').textContent === 'Download started: ' + name);
});

test('Executive topics come only from fixed categories, including the transport-only case', () => {
  const findings = ['DNS-MTASTS-001.1','CA-MFA-ADMIN-001.1','PRIVATE-ID.1'].map(checkId => ({
    status:'Fail',lane:'now',severity:'high',checkId,setting:'<img src=x>PRIVATE-SETTING',domain:'PRIVATE-DOMAIN',
    current:'PRIVATE-VALUE',remediation:'PRIVATE-FIX',impact:'PRIVATE-IMPACT',
  }));
  const html = ReportDelivery.summary(ReportModel.create({findings}));
  assert.match(html,/Administrator access/);
  assert.match(html,/Email transport security/);
  assert.doesNotMatch(html,/PRIVATE-|<img|DMARC|spoofing|script|href/i);
});

test('Executive summary names the topics that ranked below its list, without any private text', () => {
  const row = (checkId,severity,extras = {}) => ({status:'Fail',lane:'now',severity,checkId,setting:'PRIVATE-SETTING',domain:'PRIVATE-DOMAIN',...extras});
  const findings = [row('CA-MFA-ADMIN-001.1','critical'),row('CA-MFA-ALL-001.1','critical'),row('ENTRA-CONSENT-001.1','critical'),
    row('DNS-SPF-001.1','high',{lane:'later'})];
  const indicators = [row('IOC-SPCRED-001.1','medium')];
  const html = ReportDelivery.summary(ReportModel.create({findings,indicators}));
  assert.match(html,/<p><b>Also found<\/b> · Email authentication, Potential signs of compromise<\/p>/);
  assert.doesNotMatch(html,/PRIVATE-/);
  assert.doesNotMatch(ReportDelivery.summary(ReportModel.create({findings:findings.slice(0,3)})),/Also found/);
});

test('O07 print beyond the first page, with full original grants, and print a filtered subset', () => {
  const data = fixture();
  data.reportExtras = {schemaVersion:'1.0',run:{quickScan:true}};
  data.ca = Array.from({length:30},(_,i)=>({DisplayName:'Policy-'+i,State:'enabled'}));
  data.findings.push(...Array.from({length:28},(_,i)=>({...data.findings[4],checkId:'CASE-'+i})));
  const model = ReportModel.create(data);
  const items = ReportExplore.select(model,{}, {});
  const full = new JSDOM().window.document;
  technicalReport(full,{model},items,{full:true,everyCheck:true,mappings:true});
  assert.equal(full.querySelectorAll('article').length,40);
  assert.match(full.body.textContent,/CASE-27/);
  assert.match(full.body.textContent,/Policy-29/);
  assert.match(full.body.textContent,/Quick Scan/);
  assert.equal(full.body.textContent.match(/Policy.ReadWrite.ConditionalAccess/g).length,2);
  const part = new JSDOM().window.document;
  technicalReport(part,{model},items.slice(-1),{everyCheck:true});
  assert.equal(part.querySelectorAll('article').length,1);
  assert.doesNotMatch(part.body.textContent,/Internal app grants|Source appendix|Policy-29/);
  const edited = new JSDOM().window.document;
  technicalReport(edited,{model,overrides:{hiddenElements:['roadmap-lane-later','appendix-ca-policies']}},items,{full:true,everyCheck:true});
  assert.equal(edited.querySelectorAll('article').length,40);
  assert.doesNotMatch(edited.body.textContent,/Action plan|Policy-29/);
  assert.match(edited.body.textContent,/1 open check omitted from the action plan/);
});

test('E03 X03 switch grant views and navigate within the invoking result set', async t => {
  const {get,wait} = await candidate(t,fixture(),'#explore');
  await wait(()=>get('.ex-evidence'));
  const buttons = selector => [...get('.ex-page').querySelectorAll(selector)];
  buttons('.ex-evidence')[1].click();
  await wait(()=>get('.observed-grants'));
  const drawer = get('dialog');
  assert.equal(drawer.querySelectorAll('.grant-set code').length,8);
  assert.ok(!drawer.textContent.includes('Raw evidence'));
  [...drawer.querySelectorAll('button')].find(b=>b.textContent==='By app').click();
  await wait(()=>drawer.querySelectorAll('.grant-set code').length===12);
  drawer.querySelector('footer button').click();
  await wait(()=>drawer.textContent.includes('Admin MFA Method Strength'));
  assert.match(drawer.textContent,/How this check works/);
  assert.ok(!drawer.textContent.includes('Not recorded'));
});

test('O08 O12 Full says its sources are embedded and explains embedded files at export', async t => {
  const data = fixture();
  data.reportExtras = {schemaVersion:'1.0',run:{includeReportSources:true},sources:[]};
  const {get,wait,button} = await candidate(t,data);
  assert.equal(get('.report-title').textContent,'Microsoft 365 security assessment');
  assert.match(get('.report-footer').textContent,/Source records embedded/);
  assert.match(get('.report-sensitivity').textContent,/Contains sensitive assessment data/);
  assert.equal(get('.private-warning'),null);
  button('Export').click();
  await wait(() => get('.delivery'));
  assert.deepEqual([...get('.delivery').querySelectorAll('.export-tag')].map(el => el.textContent),
    ['Private · Names the company and its main risks','No company, account or finding names','Private · Names the company, accounts and evidence',
    'Private · Includes all findings and source records','Private · Includes all findings, source records and your notes']);
});

test('O08 O12 Lightweight is labeled inline and explains separate files at export', async t => {
  const data = fixture();
  data.reportExtras = {schemaVersion:'1.0',run:{includeReportSources:false},sources:[]};
  const {get,wait,button} = await candidate(t,data);
  assert.equal(get('.report-title').textContent,'Microsoft 365 security assessment · Lightweight');
  assert.match(get('.report-footer').textContent,/Lightweight report/);
  assert.match(get('.report-sensitivity').textContent,/Contains sensitive assessment data/);
  assert.equal(get('.private-warning'),null);
  button('Export').click();
  await wait(() => get('.delivery'));
  assert.deepEqual([...get('.delivery').querySelectorAll('.export-tag')].slice(3).map(el => el.textContent),
    ['Private · Includes all findings','Private · Includes all findings and your notes']);
});

test('a partial Full run names its sections in the header and links to what was left out', async t => {
  const data = fixture();
  data.reportExtras = {schemaVersion:'1.0',run:{includeReportSources:true},sources:[]};
  data.collection = {state:'Complete',collectors:[{Section:'Collaboration',Collector:'Teams Access',Status:'Complete',Items:1}]};
  const {get,wait} = await candidate(t,data);
  assert.doesNotMatch(get('.report-context').textContent,/Full/);
  assert.match(get('.run-scope').textContent,/^Partial assessment · Collaboration \(SharePoint, Teams, Forms\) only/);
  get('.run-scope').click();
  await wait(() => /Not in this run · Tenant, Identity/.test(get('main').textContent));
});

test('O08 O09 missing mode and unverified sources show no mode label', async t => {
  const data = fixture();
  for (const extra of [undefined, {schemaVersion:'1.0',run:{}},
    {schemaVersion:'2.0',run:{includeReportSources:false}}, {schemaVersion:'1.0',run:{includeReportSources:'false'}}]) {
    const unknown = await candidate(t,{...data,reportExtras:extra});
    assert.equal(unknown.get('.report-title').textContent,'Microsoft 365 security assessment');
    assert.match(unknown.get('.report-sensitivity').textContent,/Contains sensitive assessment data/);
    assert.equal(unknown.get('.private-warning'),null);
    assert.doesNotMatch(unknown.get('.report-footer').textContent,/Source records|Lightweight report/);
  }
  const reportExtras = {schemaVersion:'1.0',run:{includeReportSources:false},sources:[{rows:[['private']]}]};
  const blocked = await candidate(t,{...data,reportExtras});
  assert.equal(blocked.get('.report-title').textContent,'Microsoft 365 security assessment');
  assert.equal(blocked.get('.report-sensitivity'),null);
  assert.doesNotMatch(blocked.get('.report-footer').textContent,/Source records|Lightweight report/);
  assert.match(blocked.get('.private-warning[role=alert]').textContent,/Unverified private content/);
  blocked.button('Export').click();
  await blocked.wait(() => blocked.get('.delivery'));
  assert.equal(blocked.button('Save working copy').disabled,true);
  assert.equal(blocked.get('[aria-label="HTML · Full report to share"]').disabled,true);
});

test('O08 O09 embedded private data requires both a supported schema and a declared source mode', () => {
  const data = fixture();
  data.reportExtras = {schemaVersion:'1.0', run:{includeReportSources:false},
    sources:[{rows:[['private']]}], artifacts:[{kind:'workbook',base64:'example'}]};
  const model = ReportModel.create(data);
  assert.equal(ReportDelivery.boundary(model).blocked,true);
  assert.deepEqual(ReportDelivery.boundary(model).files,[]);
  assert.throws(() => ReportDelivery.copyDocument(null,{model},true), /Unexpected embedded/);
  data.reportExtras.run.includeReportSources = true;
  assert.equal(ReportDelivery.boundary(ReportModel.create(data)).files.length,1);
  data.reportExtras.schemaVersion = '2.0';
  assert.equal(ReportDelivery.boundary(ReportModel.create(data)).blocked,true);
});

test('Executive summary uses valid brand colors from the page and ignores anything else', () => {
  const model = ReportModel.create({assessedAt:'2024-02-29'});
  const plain = ReportDelivery.summary(model);
  globalThis.document = {documentElement:{}, querySelector:() => null};
  const page = value => { globalThis.getComputedStyle = () => ({getPropertyValue: () => value}); };
  try {
    page(' #0078d4');
    assert.match(ReportDelivery.summary(model),/border-top:5px solid #0078d4/);
    page('#0078d4}</style><img src=x>');
    assert.equal(ReportDelivery.summary(model),plain);
  } finally { delete globalThis.getComputedStyle; delete globalThis.document; }
});

// Parse the saved text the way a browser would, so escaped values are read back as text.
const summarize = (data,overrides) => {
  const html = clientSummary({model:ReportModel.create(data,{overrides}),overrides},new JSDOM().window.document);
  const {document} = new JSDOM(html).window;
  const texts = selector => [...document.querySelectorAll(selector)].map(el => el.textContent);
  return {html, document, texts, text:document.body.textContent};
};
const gap = (checkId,severity,extras = {}) => ({status:'Fail',lane:'now',severity,checkId,setting:checkId,domain:'Entra ID',
  current:'PRIVATE-VALUE',evidence:{raw:'PRIVATE-EVIDENCE'},remediation:'Run: PRIVATE-COMMAND',...extras});

test('Client summary lists the Briefing priorities in order, then the next steps', () => {
  const {document,texts,text} = summarize({tenant:[{OrgDisplayName:'Contoso'}],assessedAt:'2026-01-15',xlsxFileName:'matrix.xlsx',findings:[
    gap('ENTRA-CONSENT-001.1','high',{lane:'later'}), gap('CA-MFA-ALL-001.1','critical'), gap('CA-LEGACYAUTH-001.1','critical'),
    gap('OTHER-CHECK-001.1','critical',{setting:'Single setting',impact:'Single impact.'}),
    gap('OTHER-CHECK-002.1','low',{setting:'Manual setting',status:'Review'}),
    ...Array.from({length:3},(_,i) => gap('GOOD-' + i,'low',{status:'Pass'})),
  ]});
  assert.match(text,/Contoso · Assessed 2026-01-15/);
  assert.match(text,/This assessment ran 8 checks/);
  assert.deepEqual(texts('.facts > div'),['Observed pass rate43%3 of 7 scored checks passed','To fix43 critical · 1 high severity','To confirm1A person has to check these']);
  assert.deepEqual(texts('.priorities h3'),['Strengthen sign-in protection','Single setting','Manual setting']);
  const [first,second,third] = texts('.priorities dl');
  assert.match(first,/What we found2 checks need attention: CA-LEGACYAUTH-001\.1 and CA-MFA-ALL-001\.1\.Why it mattersGaps in sign-in.*What to doReview older sign-in methods/);
  assert.match(second,/This check failed\.Why it mattersSingle impact\.What to doCompare the current setting/);
  assert.match(third,/This check needs a person to confirm it\.What to doHave an administrator confirm/);
  assert.deepEqual(texts('.steps b'),['Agree on owners and dates.','Fix what is marked Now.','Schedule the work for Later.','Check the scope.','Assess again after the changes.']);
  assert.match(text,/Now\. 4 checks, starting with Sign-in protection\./);
  assert.match(text,/Later\. 1 check, starting with Application permissions and consent\./);
  assert.match(text,/compliance workbook/);
  assert.equal(document.querySelector('img, script, a'),null);
});

test('Client summary never shows an observed value, evidence, command or markup from the data', () => {
  const markup = '<img src=x onerror=alert(1)>';
  const findings = ['critical','high','medium'].map((severity,i) => gap('CHECK-' + i,severity,{setting:markup + i}));
  const indicators = [gap('IOC-SPCRED-001.1','medium',{setting:'App credentials'})];
  const {html,document,texts,text} = summarize({tenant:[{OrgDisplayName:markup}],assessedAt:'PRIVATE-DATE',findings,indicators,
    collection:{state:'Incomplete',collectors:[{Section:'Email',Collector:'PRIVATE-COLLECTOR',Status:'Partial',Error:'PRIVATE-ERROR'}]}});
  assert.doesNotMatch(html,/PRIVATE-/);
  assert.equal(document.querySelector('img'),null);
  assert.equal(texts('.priorities h3')[0],markup + '0');
  assert.match(text,/Assessment date unavailable/);
  assert.match(text,/Also found: Potential signs of compromise\./);
  assert.ok(texts('.steps b').includes('Look into the flagged activity.'));
  assert.match(text,/Some data is missing: 1 partial \(Email\)\. A missing result is not a pass/);
  assert.doesNotMatch(text,/compliance workbook/);
});

test('Client summary follows hidden findings, hidden timing and accepted risks, and says so', () => {
  const data = {findings:[gap('CHECK-1','critical',{setting:'Hidden one'}),gap('CHECK-2','high',{setting:'Shown one'}),gap('CHECK-3','low',{lane:'later'})]};
  const tenantId = '11111111-1111-1111-1111-111111111111';
  data.tenant = [{TenantId:tenantId}];
  data.findings.push(gap('CHECK-4','critical',{setting:'Accepted one'}));
  data.assessmentDecisions = {schemaVersion:'1.0',tenantId,decisions:[{type:'AcceptedRisk',checkId:'CHECK-4',setting:'Accepted one',observedValue:'PRIVATE-VALUE',
    approvedBy:'PRIVATE-APPROVER',justification:'PRIVATE-REASON',evidence:'PRIVATE-TICKET',approvedAt:'2026-01-01T00:00:00Z',expiresAt:'2099-01-01T00:00:00Z'}]};
  const {html,texts,text} = summarize(data,{hiddenFindings:['CHECK-1'],hiddenElements:['roadmap-lane-later']});
  assert.deepEqual(texts('.priorities h3'),['Shown one']);
  assert.match(text,/1 check has an accepted risk or attestation and is not counted as open/);
  assert.doesNotMatch(html,/PRIVATE-|Accepted one/);
  assert.doesNotMatch(text,/Hidden one|for Later\. /);
  assert.match(text,/1 check left out by the assessor\. This does not change the pass rate/);
  assert.match(text,/Open checks not listed in the next steps: 1 for Later\./);
});

test('Client summary is honest about runs without open work, without checks and with indicators only', () => {
  const complete = {state:'Complete',collectors:[{Section:'Identity',Collector:'Users',Status:'Complete'}]};
  const clean = summarize({findings:[gap('CHECK-1','low',{status:'Pass'})],collection:complete});
  assert.match(clean.text,/No open work was found in the selected scope/);
  assert.deepEqual(clean.texts('.steps b'),['Assess again regularly.']);
  const empty = summarize({});
  assert.match(empty.text,/did not check configuration settings.*No priorities could be ranked/s);
  assert.equal(empty.document.querySelector('.facts'),null);
  const hunt = summarize({indicators:[gap('IOC-SPCRED-001.1','high',{setting:'App credentials'})]});
  assert.match(hunt.text,/looked for signs of compromise/);
  assert.deepEqual(hunt.texts('.priorities h3'),['Confirm potential signs of compromise']);
  assert.match(hunt.text,/1 check flagged activity: App credentials\./);
});

test('Client summary shows an embedded logo only in a white label report', () => {
  const logo = 'data:image/png;base64,AAAA';
  const src = data => summarize(data).document.querySelector('img')?.src;
  assert.equal(src({whiteLabel:true,tenantLogo:logo}),logo);
  assert.equal(src({whiteLabel:true,tenantLogo:'data:image/png;base64,BBBB',reportLogo:logo}),logo);
  assert.equal(src({tenantLogo:logo}),undefined);
  assert.equal(src({whiteLabel:true,tenantLogo:'https://example.test/logo.png'}),undefined);
});

test('Client summary prints and downloads under the company name', async t => {
  const {win,doc,get,wait} = await candidate(t);
  const saved = [];
  let text;
  win.Blob = Blob;
  win.URL.createObjectURL = blob => { text = blob.text(); return 'blob:summary'; };
  win.HTMLAnchorElement.prototype.click = function () { saved.push(this.download); };
  const append = doc.body.append.bind(doc.body);
  doc.body.append = (...nodes) => {
    append(...nodes);
    for (const frame of nodes) if (frame.tagName === 'IFRAME') frame.contentWindow.print = () =>
      saved.push([doc.title,frame.contentDocument.compatMode,frame.contentDocument.querySelector('h1').textContent]);
  };
  get('.shell-tools > .primary').click();
  await wait(() => get('.delivery'));
  get('[aria-label="HTML · Client summary"]').click();
  get('[aria-label="Print / PDF · Client summary"]').click();
  assert.match(saved[0],/^[^-].*-Client-Summary-2026-01-15\.html$/);
  assert.deepEqual(saved[1],[saved[0].replace('.html',''),'CSS1Compat','Microsoft 365 security: priorities and next steps']);
  assert.match(await text,/^<!doctype html>\n<html lang="en">/);
});

test('The findings PDF details open checks in order and lists the rest without framework codes', () => {
  const data = fixture();
  data.findings.push({...data.findings[0],checkId:'LOW-FIRST-001.1',setting:'Low severity',severity:'low',lane:'now'},
    {...data.findings[0],checkId:'CRIT-LAST-001.1',setting:'Critical severity',severity:'critical',lane:'now'});
  data.assessmentDecisions = null;
  const model = ReportModel.create(data);
  const items = ReportExplore.select(model,{},{});
  const print = options => {
    const doc = new JSDOM().window.document;
    technicalReport(doc,{model,plan:{[model.findings.at(-1).instanceId]:{owner:'Ana'}}},items,options);
    return doc;
  };
  const doc = print({full:true});
  assert.equal(doc.querySelectorAll('article').length,model.open.length + model.indicators.length);
  const titles = [...doc.querySelectorAll('article h3')].map(el => el.textContent);
  assert.ok(titles.indexOf('Critical severity') < titles.indexOf('Low severity'));
  const headings = [...doc.querySelectorAll('h2')].map(el => el.textContent);
  assert.equal(headings[0],'Action plan');
  assert.ok(headings.includes('Passed and other checks · ' + (items.length - model.open.length)));
  assert.match(doc.querySelector('table').textContent,/Critical severityCRIT-LAST-001\.1Ana/);
  // Every selected check appears, whether in full or as a row.
  for (const {row} of items) assert.ok(doc.body.textContent.includes(row.checkId),row.checkId);
  assert.doesNotMatch(doc.body.textContent,/Framework controls/);
  assert.match(print({mappings:true}).body.textContent,/Framework controls.*1\.2\.3/s);
});

test('Export files name the company, content and assessment date', () => {
  const name = (tenant,assessedAt = '2026-01-15') =>
    ReportDelivery.fileName(ReportModel.create({tenant:[{OrgDisplayName:tenant}],assessedAt}),'Findings','.csv');
  assert.equal(name('Contoso, Ltd.'),'Contoso-Ltd-Findings-2026-01-15.csv');
  assert.equal(name('Société Générale / Zürich'),'Société-Générale-Zürich-Findings-2026-01-15.csv');
  assert.equal(name('..\\..\\<tenant>'),'tenant-Findings-2026-01-15.csv');
  assert.equal(name(undefined,null),'Assessment-Findings.csv');
  assert.equal(name('x'.repeat(90)),'x'.repeat(40) + '-Findings-2026-01-15.csv');
});

test('The findings CSV keeps its original columns and adds values and fixes', () => {
  const data = fixture();
  data.findings[0].current = '=cmd';
  const csv = ReportExplore.csv(ReportExplore.select(ReportModel.create(data),{},{}));
  assert.match(csv,/^\uFEFF"Status","Finding","Domain","Control #","Check ID","Sequence","Severity","Frameworks","Current value","Recommended value","How to fix","Decision"\r\n/);
  assert.match(csv,/"'=cmd"/);
});

test('Export offers the current filter on Findings and everything elsewhere', async t => {
  const {win,doc,get,wait} = await candidate(t,fixture(),'#explore');
  let blob, name;
  win.Blob = Blob;
  win.URL.createObjectURL = value => { blob = value; return 'blob:export'; };
  win.HTMLAnchorElement.prototype.click = function () { name = this.download; };
  await wait(() => get('.ex-filterbar input'));
  [...doc.querySelectorAll('.ex-filterbar label')].find(el => el.textContent.trim() === 'Fail').querySelector('input').click();
  await wait(() => /Fail ×/.test(get('main').textContent));
  get('.shell-tools > .primary').click();
  await wait(() => get('.export-scope'));
  const records = async () => { get('[aria-label="CSV · Findings"]').click(); return (await blob.text()).split('\r\n').length - 1; };
  const some = await records();
  assert.match(name,/Findings-Filtered-/);
  get('.export-scope input[value=all]').click();
  await wait(() => get('.export-scope input[value=all]').checked);
  assert.ok(await records() > some);
  assert.doesNotMatch(name,/Filtered/);
  const other = await candidate(t);
  other.get('.shell-tools > .primary').click();
  await other.wait(() => other.get('.delivery'));
  assert.equal(other.get('.export-scope'),null);
});

test('Export flags unsaved changes until a working copy is saved', async t => {
  const {win,doc,get,wait,button} = await candidate(t,fixture(),'#actions');
  doc.documentElement.setAttribute('data-report-candidate','');
  const script = doc.createElement('script');
  script.id = 'report-overrides';
  doc.body.append(script);
  win.URL.createObjectURL = () => 'blob:copy';
  win.HTMLAnchorElement.prototype.click = () => {};
  const leaving = () => {
    const event = new win.Event('beforeunload',{cancelable:true});
    win.dispatchEvent(event);
    return event.defaultPrevented;
  };
  assert.equal(leaving(),false);
  button('Select all matching').click();
  await wait(() => button('Hide selected'));
  button('Hide selected').click();
  await wait(leaving);
  get('.shell-tools > .primary').click();
  await wait(() => get('.export-unsaved'));
  assert.match(get('.delivery').textContent,/hidden findings? stays? in the file/);
  get('[aria-label="HTML · Full report to share"]').click();
  await wait(() => /Security-Report/.test(get('.export-status').textContent));
  assert.ok(get('.export-unsaved'),'A shared copy leaves out notes, so changes are still unsaved');
  button('Save working copy').click();
  await wait(() => !get('.export-unsaved'));
  assert.equal(leaving(),false);
});

test('Print / PDF lends the document its file name and reports a blocked print window', async t => {
  const {doc,get,wait} = await candidate(t);
  const printed = [];
  const append = doc.body.append.bind(doc.body);
  let blocked = false;
  doc.body.append = (...nodes) => {
    append(...nodes);
    for (const frame of nodes) if (frame.tagName === 'IFRAME') frame.contentWindow.print = () => {
      if (blocked) throw Error('blocked');
      printed.push([doc.title,frame.contentDocument.body.textContent]);
    };
  };
  get('.shell-tools > .primary').click();
  await wait(() => get('.delivery'));
  const title = doc.title;
  get('[aria-label="Print / PDF · Executive summary"]').click();
  get('[aria-label="Print / PDF · Findings"]').click();
  assert.equal(printed.length,2);
  assert.equal(printed[0][0],'Executive-Summary-2026-01-15');
  assert.match(printed[0][1],/EXECUTIVE SUMMARY/);
  assert.match(printed[1][0],/Findings-2026-01-15$/);
  assert.match(printed[1][1],/Action plan/);
  assert.equal(doc.title,title);
  blocked = true;
  get('[aria-label="Print / PDF · Findings"]').click();
  await wait(() => /Printing is unavailable/.test(get('.export-status [role=alert]')?.textContent || ''));
  assert.equal(doc.title,title);
});
