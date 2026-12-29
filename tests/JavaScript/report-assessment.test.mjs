import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import fs from 'node:fs';
import test from 'node:test';
import {transformSync} from '@babel/core';
import {JSDOM} from 'jsdom';

const assets = 'src/M365-Assess/assets/';
const shell = transformSync(fs.readFileSync(assets + 'report/candidate/Shell.jsx', 'utf8'), {filename:'Shell.jsx'}).code;
const source = ['Model','SecureScore','Assessment','AssessmentPermissions','AssessmentTenant','Coverage','SetupSteps'].map(name => fs.readFileSync(assets + 'report/candidate/' + name + '.jsx', 'utf8')).join('\n');
const code = transformSync(source, {filename:'Assessment.jsx'}).code;
const {ReportModel, ReportAssessment: a, checkAssessmentManifest} =
  new Function('const reportViews={};\n' + code + '\nreturn {ReportModel,ReportAssessment,checkAssessmentManifest};')();
const file = (name, content) => {
  const bytes = new TextEncoder().encode(content);
  return {name, size:bytes.length, arrayBuffer: async () => bytes.buffer};
};
const input = '\uFEFF#TYPE Fixture\r\nCode,Code,Text\r\n001,2,"first\r\n""line"""\r\n003,0,列\r\n';
const original = file('Fixture.csv',input);
const sha = createHash('sha256').update(input).digest('hex');
const sourceFile = {sourceId:'s1',fileName:original.name,headers:['Code','Code','Text'],availability:'Available',
  collector:'Policy',section:'Identity',status:'Failed',rowCount:2,sha256:sha};
function fixture() {
  const data = JSON.parse(fs.readFileSync('tests/Fixtures/Report/legacy-report.json'));
  data.assessedAt = '2026-01-15T12:00:00Z';
  data.collection.collectors = [
    {Collector:'Mail',Section:'Exchange',Items:0,Status:'Complete'},
    {Collector:'Policy',Section:'Identity',Items:2,Status:'Failed',Error:'Unavailable endpoint'},
    {Collector:'Licenses',Section:'Identity',Items:0,Status:'Skipped'},
  ];
  data.findings = ['Pass','Unknown'].map(status => ({checkId:'INTUNE-DEVICE-001.1',setting:'Repeated',domain:'Intune',status}));
  data.reportExtras = {
    schemaVersion:'1.0', sources:[{...sourceFile,rows:[['001','2','first\r\n"line"'],['003','0','列']]}],
    references:data.findings.map((f,index)=>({kind:'findings',index,ordinal:index+1,sourceId:'s1',checkId:f.checkId,setting:f.setting})),
    run:{includeReportSources:true,toolVersion:'1.0',environment:'Example',durationSeconds:0},
    inventory:{securityDefaultsEnabled:false,registration:{IsSsprRegistered:{yes:1,known:2,unknown:3}}},
  };
  return data;
}

test('S06 · validate original bytes, duplicate headers, quoted line breaks and stable record ordinals', async () => {
  const model = ReportModel.create(fixture());
  const [src] = a.sources(model);
  const rows = await a.verify(src, original);
  assert.deepEqual(rows, src.embedded);
  assert.deepEqual(a.project(rows,{sort:1}).map(r=>r.ordinal), [2,1]);
  assert.deepEqual(a.project(rows,{query:'0',column:1}).map(r=>r.ordinal),[2]);
  assert.equal(a.linked(model,src,2,rows[1]).instanceId,model.findings[1].instanceId);
  assert.equal(a.linked(model,{...src,headers:['CheckId']},2,['OTHER.1']),null);
  assert.deepEqual(a.parseCsv(a.csv(src.headers,rows)),{headers:src.headers,rows});
  assert.ok(a.csv(['A'],[['\t=SUM(2)']]).includes("'\t=SUM(2)"));
  await assert.rejects(a.verify(src,file('Other.csv',input)),/original file/);
  await assert.rejects(a.verify(src,file(original.name,input+'a')),/hash/);
  await assert.rejects(a.verify({...src,headers:['Code']},original),/headers/);
  await assert.rejects(a.verify({...src,rowCount:1},original),/count/);
  assert.throws(()=>a.parseCsv('a\n"open'),/Unterminated/);
  assert.throws(()=>a.parseCsv('a\n"cell"other'),/Invalid/);
});

test('D02 D04 S06 · reject ambiguous, unavailable or blocked sources and malformed embedded data', () => {
  for (const overrides of [{availability:'Missing'},{availability:'Empty'},{availability:'Excluded'},
    {fileName:'../Fixture.csv'},{fileName:'C:\\Fixture.csv'},{fileName:null},{fileName:'https://example.test/Fixture.csv'},
    {sourceId:'unsafe'},{rowCount:4},{rows:[[1,2,3],[1,2,3]]}]) {
    const data = fixture();
    Object.assign(data.reportExtras.sources[0],overrides);
    const model = ReportModel.create(data);
    const [src] = a.sources(model);
    assert.equal(a.tableFor(model,src).rows,undefined);
  }
  const data = fixture();
  data.reportExtras.sources.push({...sourceFile,sourceId:'s2'});
  assert.ok(a.sources(ReportModel.create(data)).every(src=>!src.readable));
});

test('S07 · verify tenant, timestamp, recorded hashes and selected local artifacts against final provenance',async () => {
  const model=ReportModel.create(fixture());
  const manifest = {toolName:'M365-Assess',toolVersion:'1.0',environment:'Example',tenantId:model.data.tenant[0].TenantId,generatedAtUtc:'2026-01-15T12:05:00Z',
    outputArtifacts:[{name:original.name,bytes:original.size,sha256:sha.toUpperCase()}]};
  assert.equal((await checkAssessmentManifest(model,manifest,[original])).checked.size,1);
  const replay = fixture();
  replay.reportExtras.artifacts = [{kind:'workbook',fileName:'new.xlsx',availability:'Available',sha256:'b'.repeat(64)}];
  await assert.rejects(checkAssessmentManifest(ReportModel.create(replay),manifest),/mismatched source/);
  replay.reportExtras.run.regenerated = true;
  const partial = await checkAssessmentManifest(ReportModel.create(replay),manifest,[original]);
  assert.equal(partial.matched,1);
  assert.deepEqual(partial.different,['new.xlsx']);
  await assert.rejects(checkAssessmentManifest(ReportModel.create(replay),manifest,[file('new.xlsx','new')]),/local artifact/);
  await assert.rejects(checkAssessmentManifest(ReportModel.create(replay),{...manifest,outputArtifacts:[]}),/mismatched source/);
  for(const change of [{toolVersion:'2.0'}, {tenantId:'other'}, {generatedAtUtc:'2025-01-01T00:00:00Z'}, {outputArtifacts:[]},
    {outputArtifacts:[...manifest.outputArtifacts,...manifest.outputArtifacts]}, {outputArtifacts:[{name:'../Fixture.csv',sha256:sha}]}]) {
    await assert.rejects(checkAssessmentManifest(model,{...manifest,...change}));
  }
  await assert.rejects(checkAssessmentManifest(model,manifest,[file(original.name,input+'x')]),/mismatched/);
});

function mount(t, data, start = {}) {
  const dom = new JSDOM('<div id="root"></div>',{runScripts:'outside-only'});
  const w=dom.window;
  for(const name of ['react.production.min.js','react-dom.production.min.js']) w.eval(fs.readFileSync(assets+name,'utf8'));
  w.eval(shell+'\n'+code+'\nwindow.api={ReportModel,reportViews};');
  const document = w.document;
  const root = w.ReactDOM.createRoot(document.getElementById('root'));
  t.after(()=>{root.unmount();w.close();});
  const model = w.api.ReportModel.create(data);
  const calls = [];
  function render(route) {
    const navigate = (view,next) => view === 'assessment' ? render(next) : calls.push({view,...next});
    const openFinding = id => calls.push({id});
    const copyText = content => calls.push({content});
    root.render(w.React.createElement(w.api.reportViews.assessment,{model,route,navigate,openFinding,copyText}));
  }
  w.ReactDOM.flushSync(()=>render(start));
  const click = label => {
    const b=[...document.querySelectorAll('button')].find(el => el.textContent === label || el.ariaLabel === label);
    assert.ok(b && !b.disabled,'Missing button '+label);
    w.ReactDOM.flushSync(()=>b.click());
  };
  return {document,calls,click,text:()=>document.body.textContent};
}

test('SharePoint shows the organization limit and link default separately, even with unavailable OneDrive', t => {
  const data = fixture();
  data.sharepointConfig = {SharingLevel:'Existing guests',OneDriveSharingLevel:'Unknown',DefaultLinkType:'Specific people'};
  const ui = mount(t,data);
  assert.match(ui.text(),/SharePoint external sharing limitExisting guests/);
  assert.match(ui.text(),/OneDrive external sharing limitUnknown/);
  assert.match(ui.text(),/Default link typeSpecific people/);
  assert.match(ui.text(),/more restrictive/i);
});

test('S01 S06 · incomplete collector first, retained rows, sorted record to exact finding and copy',t=>{
  const ui=mount(t,fixture(),{tab:'collection'});
  assert.match(ui.document.querySelector('.assess-list summary').textContent,/Policy/);
  assert.match(ui.text(),/Unavailable endpoint/);
  ui.click('Linked observations (2)');
  assert.deepEqual(Array.from(ui.calls.at(-1).ids),['s1-r1','s1-r2']);
  ui.click('View source');
  ui.click('Text ↕');
  ui.click('Inspect record 2');
  ui.click('Copy record');
  const copied=JSON.parse(ui.calls.at(-1).content);
  assert.deepEqual(copied.cells,['003','0','列']);
  assert.deepEqual(copied.headers,['Code','Code','Text']);
  ui.click('Open finding');
  assert.equal(ui.calls.at(-1).id,'s1-r2');
});

test('collection explains repeated errors and keeps the full diagnostics collapsed',t=>{
  const data=fixture();
  const error='GraphCollectionIncomplete HTTP 404 request-id <example> '.repeat(90);
  data.collection.collectors[1].Error=error;
  const ui=mount(t,data,{tab:'collection'});
  const warning=ui.document.querySelector('.assess-list .shell-warning');
  assert.match(warning.textContent,/records could not be found or read/);
  assert.doesNotMatch(warning.textContent,/request-id/);
  const details=ui.document.querySelector('.collector-diagnostic');
  assert.equal(details.open,false);
  assert.equal(details.querySelector('pre').textContent,error.trim());
  assert.equal(details.querySelector('example'),null);
});

test('S06 · deep link to a record in a table, private copy, and missing source state',t=>{
  const data=fixture();
  const source=data.reportExtras.sources[0];
  source.rowCount=40;
  source.rows=Array.from({length:40},(_,i)=>['0',null,'Row '+(i+1)]);
  const anchor={tab:'sources',sourceId:'s1',ordinal:39};
  const ui=mount(t,data,anchor);
  assert.match(ui.text(),/Record 39/);
  assert.doesNotMatch(ui.text(),/Page \d+ of/);
  assert.equal(ui.document.querySelectorAll('tbody tr').length,40);
  assert.equal(ui.document.querySelector('tr[aria-current=true] th').textContent,'#39');
  assert.equal(ui.document.activeElement.className,'card assess-inspector');
  delete source.rows;
  assert.match(mount(t,data,anchor).text(),/Choose the original CSV/);
  source.availability='Missing';
  assert.match(mount(t,data,anchor).text(),/cannot be resolved/);
});

test('S02 · tenant overview pairs identity and MFA cards and links both MFA views to their source',t=>{
  const data=fixture();
  data.reportExtras.sources[0].fileName='03-MFA-Report.csv';
  const ui=mount(t,data);
  const pairs=[...ui.document.querySelectorAll('.tenant-pair')];
  assert.deepEqual(pairs.map(pair=>[...pair.querySelectorAll('h2')].map(h=>h.textContent)),
    [['Directory','Accounts'],['MFA strength','Registration and capability']]);
  const links=[...pairs[1].querySelectorAll('button')];
  assert.deepEqual(links.map(b=>b.title),['03-MFA-Report.csv','03-MFA-Report.csv']);
  ui.click('View source · 03-MFA-Report.csv');
  assert.equal(ui.document.querySelector('.assess-tools select').value,'s1');
});

test('S02 · MFA percentages distinguish known zeroes, unknown flags and unavailable rates',t=>{
  const data=fixture();
  const registration=data.reportExtras.inventory.registration;
  registration.IsMfaRegistered={yes:0,known:3,unknown:2};
  registration.IsMfaCapable={yes:0,known:0,unknown:5};
  registration.IsSsprCapable={yes:999,known:1000};
  registration.IsPasswordlessCapable={yes:1,known:1000};
  const {document}=mount(t,data);
  const rows=[...document.querySelectorAll('.tenant-rates > div')];
  const row=label=>rows.find(el=>el.querySelector('dt').textContent===label);
  assert.equal(row('Phishing-resistant').querySelector('strong').textContent,'20%');
  assert.equal(row('SSPR registered').querySelector('strong').textContent,'50%');
  assert.equal(row('SSPR registered').querySelector('.tenant-base').textContent,'1 of 2');
  assert.equal(row('SSPR registered').querySelector('small').textContent,'3 unknown');
  assert.equal(row('MFA registered').querySelector('strong').textContent,'0%');
  assert.equal(row('MFA registered').querySelector('.tenant-track span').style.width,'0%');
  assert.equal(row('MFA capable').querySelector('.tenant-track'),null);
  assert.match(row('MFA capable').textContent,/Unavailable/);
  assert.equal(row('SSPR capable').querySelector('strong').textContent,'>99%');
  assert.equal(row('Passwordless capable').querySelector('strong').textContent,'<1%');
  assert.equal(mount(t,{}).document.querySelector('.tenant-track'),null);
});

test('S02 S03 S04 · preserve zeroes, registration, directory and workload detail without claiming AD coverage',t=>{
  const data=fixture();
  Object.assign(data,{adHybrid:{entraOnly:true,syncEnabled:true,securityFindings:0,highRiskFindings:0},
    mailboxSummary:{TotalMailboxes:0},mailflowStats:{transportRules:2},
    sharepointConfig:{SharingLevel:'Existing users'},deviceStats:{compliant:0,nonCompliant:2},
    ca:[{DisplayName:'Require registration',State:'enabled'}],
    'admin-roles':[{RoleName:'Administrator',MemberDisplayName:'Example'}]});
  const ui=mount(t,data,{tab:'tenant'});
  for (const expected of ['Security DefaultsDisabled','SSPR registered',
    '1 enforcing DMARC','Existing users','Total Mailboxes0','Device configuration','Administrator',
    'Only Entra-side']) assert.ok(ui.text().includes(expected),expected);
  assert.doesNotMatch(ui.text(),/Security Findings0/);
  assert.doesNotMatch(ui.text(),/Require registration/,'the Conditional Access page lists policies');
  assert.match(mount(t,{}, {tab:'tenant'}).text(),/No Intune observations/);
});

test('S05 · single-item permission lists, denied section, unknown collection and absent file',t=>{
  const data=fixture();
  data.permissions={authMode:'Application',generatedAtUtc:'2026-01-15',required:'Read.Test',granted:[],
    missing:'Read.Test',activeSections:'Identity',sections:{Identity:{required:'Read.Test',missing:'Read.Test',ok:false}}};
  const ui=mount(t,data,{tab:'permissions'});
  assert.match(ui.text(),/Read.TestMissing/);
  assert.match(ui.text(),/IdentityDeficit/);
  assert.match(ui.text(),/2026-01-15/);
  ui.click('Run details');
  assert.match(ui.text(),/Duration Seconds0/);
  ui.click('Decisions');
  assert.match(ui.text(),/No matching check/);
  const empty=mount(t,{}, {tab:'collection'});
  assert.match(empty.text(),/Collection details were not recorded/);
  empty.click('Permissions');
  assert.match(empty.text(),/Access could not be verified/);
});

test('S05 · Entra roles and service sign-ins mark a section without a Graph gap as a deficit',t=>{
  const data=fixture();
  data.permissions={authMode:'AppOnly',generatedAtUtc:'2026-01-15',required:['Read.Test'],granted:['Read.Test'],missing:[],
    activeSections:['Identity','Email','PowerBI'],
    directoryRoles:{checked:true,note:'',roles:[{name:'Global Reader',assigned:false,sections:['Email']}]},
    services:[{name:'ExchangeOnline',status:'Failed',sections:['Email']}],
    sections:{Identity:{required:'Read.Test',missing:[],roles:{required:[],missing:[]},services:[{name:'Graph',status:'Connected'}],ok:true},
      Email:{required:[],missing:[],roles:{required:'Global Reader',missing:'Global Reader'},services:{name:'ExchangeOnline',status:'Failed'},ok:false},
      PowerBI:{required:[],missing:[],prerequisites:'Fabric admin setting',ok:true}}};
  const ui=mount(t,data,{tab:'permissions'});
  assert.match(ui.text(),/Entra rolesGlobal Reader · missing/);
  assert.match(ui.text(),/Missing Entra roles · Global Reader/);
  assert.match(ui.text(),/Sign-in failed · Exchange Online/);
  assert.match(ui.text(),/IdentityNo reported deficit/);
  assert.match(ui.text(),/EmailDeficit/);
  assert.match(ui.text(),/Global ReaderMissing/);
  assert.match(ui.text(),/Exchange OnlineSign-in failed/);
  assert.match(ui.text(),/Fabric admin settingNot verified by the tool/);
  // A v3.1.0 file without the new keys still renders the Graph-only view.
  data.permissions={authMode:'AppOnly',required:['Read.Test'],granted:['Read.Test'],missing:[],activeSections:['Email'],
    sections:{Email:{required:[],missing:[],ok:true}}};
  const old=mount(t,data,{tab:'permissions'});
  assert.match(old.text(),/EmailNo reported deficit/);
  assert.doesNotMatch(old.text(),/Entra roles/);
});

test('S01 S06 · excluded files retain the reason and failed collector status',t=>{
  const data=fixture();
  Object.assign(data.reportExtras.sources[0],{availability:'Excluded',exclusionReason:'Summary reported zero rows.',rowCount:null});
  data.collection.collectors[1].Items=0;
  const ui=mount(t,data,{tab:'collection'});
  assert.match(ui.text(),/Summary reported zero rows/);
  assert.equal(ui.document.querySelector('.assess-status').textContent,'Failed');
  ui.click('View source');
  assert.match(ui.text(),/Summary reported zero rows\. Local file contents were not verified/);
  assert.equal(ui.document.querySelector('.assess-table'),null);
  assert.equal(ui.document.querySelector('input[type=file]'),null);
});

test('S02 · inventory tables jump to first or last page and show more rows',t=>{
  const data=fixture();
  data['admin-roles']=Array.from({length:74},(_,i)=>({RoleName:'Role '+(i+1),MemberDisplayName:'Member '+(i+1)}));
  const ui=mount(t,data,{tab:'tenant'});
  const region=()=>ui.document.querySelector('[aria-label="Privileged role assignments"]');
  const rows=()=>region().querySelectorAll('tbody tr');
  assert.equal(rows().length,12);
  assert.match(ui.text(),/Page 1 of 7/);
  ui.click('Last page');
  assert.match(ui.text(),/Page 7 of 7/);
  assert.match(ui.text(),/Showing 73–74 of 74/);
  ui.click('First page');
  assert.match(ui.text(),/Page 1 of 7/);
  const select=region().closest('details').querySelector('.assess-size select');
  const w=ui.document.defaultView;
  const choose=value=>w.ReactDOM.flushSync(()=>{
    w.Object.getOwnPropertyDescriptor(w.HTMLSelectElement.prototype,'value').set.call(select,value);
    select.dispatchEvent(new w.Event('change',{bubbles:true}));
  });
  choose('50');
  assert.equal(rows().length,50);
  assert.match(ui.text(),/Page 1 of 2/);
  choose('0');
  assert.equal(rows().length,74);
  assert.doesNotMatch(ui.text(),/Page \d+ of/);
});


test('Permission review separates missing Entra roles, unverified workload grants and command failures from Graph',t=>{
  const data=fixture();
  const ipps={service:'Purview',resource:'Microsoft Exchange Online Protection',permission:'Exchange.ManageAsApp',status:'Unverified'};
  const signedIn={name:'Purview',status:'Connected',commands:{status:'Missing',missing:['Get-DlpCompliancePolicy']}};
  data.permissions={authMode:'AppOnly',required:['User.Read.All'],granted:['User.Read.All'],missing:[],unverified:[],
    directoryRoles:{checked:true,roles:[{name:'Global Reader',assigned:false,sections:['Email']}]},
    servicePermissions:[ipps],services:[signedIn],sections:{
      Email:{required:[],missing:[],roles:{missing:['Global Reader']},ok:false},
      Security:{required:[],missing:[],services:[signedIn],ok:false},
      SOC2:{required:[],missing:[],servicePermissions:[ipps],ok:false}}};
  const ui=mount(t,data,{tab:'permissions'});
  assert.match(ui.text(),/Missing Entra roles · Global Reader/);
  assert.match(ui.text(),/Could not verify · Microsoft Exchange Online Protection/);
  assert.match(ui.text(),/SOC2Unverified/);
  assert.match(ui.text(),/EmailDeficit/);
  assert.match(ui.text(),/SecurityDeficit/);
  assert.match(ui.text(),/commands unavailable · Get-DlpCompliancePolicy/);
  assert.doesNotMatch(ui.text(),/Missing Graph permissions|Microsoft Graph permissions only/);
  const old=fixture();
  old.permissions={authMode:'AppOnly',required:['User.Read.All'],granted:['User.Read.All'],missing:[],sections:{}};
  assert.match(mount(t,old,{tab:'permissions'}).text(),/Microsoft Graph permissions only/);
});

test('Collection lists what each section holds, what it lacks and why',t=>{
  const data=fixture();
  const collectors=[
    ['Tenant','Tenant Information','Complete'],
    ['Identity','User Summary','Complete'],
    ['Identity','Policy','Partial','GraphCollectionIncomplete HTTP 403 request-id example'],
    ['Security','Secure Score','Failed','Service not connected'],
    ['Security','Defender Policies','Skipped'],
    ['ActiveDirectory','AD Domains','Complete',''],
    ['Custom','Other','Complete','Warning recorded'],
  ];
  data.collection={state:'Incomplete',incompleteCollectors:6,
    collectors:collectors.map(([Section,Collector,Status,Error])=>({Section,Collector,Status,Error,Items:1}))};
  data.reportExtras.sources[0].status='Partial';
  data.findings.forEach(f=>{f.section='Identity';});
  const ui=mount(t,data,{tab:'collection'});
  const detail=ui.document.querySelector('.coverage-detail');
  assert.equal(detail.querySelector('h2').textContent,'3 of 7 data sources collected in full');
  assert.match(detail.textContent,/2 more incomplete sources recorded without details/);
  const rows=Object.fromEntries([...detail.querySelectorAll('tbody tr')].map(tr=>
    [tr.querySelector('th').textContent,[...tr.querySelectorAll('td')].map(td=>td.textContent)]));
  assert.deepEqual(Object.keys(rows),['Tenant','Identity','Security','Active Directory','Custom']);
  assert.deepEqual(rows.Tenant,['Collected','Tenant Information','Nothing']);
  assert.deepEqual(rows.Identity.slice(0,2),['Partly collected','User Summary']);
  assert.match(rows.Identity[2],/^Policy Partly collected1 of 2 checks not assessed · Access was denied\./);
  assert.doesNotMatch(rows.Identity[2],/request-id/);
  assert.equal(rows.Security[0],'Not collected');
  assert.match(rows.Security[2],/Secure Score Not collectedService not connected.*Defender Policies Not collectedNo reason was recorded/);
  assert.deepEqual(rows.Custom.slice(0,2),['Partly collected','None']);
  assert.match(detail.textContent,/Not in this run · Licensing, Email, Intune/);
  assert.match(detail.textContent,/Optional sections not requested · Inventory, SOC 2/);
  ui.click('View 1 unassessed check');
  assert.deepEqual(Array.from(ui.calls.at(-1).ids),['s1-r2']);
});

test('An unlicensed workload is not reported as missing collection',t=>{
  const data=fixture();
  data.collection={state:'Complete',collectors:[{Section:'Identity',Collector:'Policy',Status:'Complete',Items:2}]};
  data.reportExtras.sources[0].status='Complete';
  data.findings.forEach(f=>{f.status='NotLicensed';});
  const ui=mount(t,data,{tab:'collection'});
  assert.equal(ui.document.querySelector('.coverage-detail td').textContent,'Not licensed');
  assert.doesNotMatch(ui.document.querySelector('.coverage-detail').textContent,/Not collected|Partly/);
});
