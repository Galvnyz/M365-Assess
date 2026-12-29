import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createHash,webcrypto} from 'node:crypto';
import {candidate,fixture} from './parity/candidate.mjs';

const site = n => '12345678-0123-4567-89ab-' + n.toString().padStart(12,'0');
const graph = n => 'example.sharepoint.com,' + site(n) + ',' + site(n+20);
function source(name, records, id) {
  const headers = [...new Set(records.flatMap(r=>Object.keys(r)))];
  return {sourceId:'s'+id,fileName:name,section:'Collaboration',collector:'SharePoint',availability:'Available',
    status:'Complete',headers,rowCount:records.length,rows:records.map(r=>headers.map(h=>String(r[h]??'')))};
}
function review(extra = []) {
  const data = fixture();
  data.assessedAt='2026-12-18T00:00:00Z';
  const sites = source('31-SharePoint-Inventory.csv',[
    {SiteId:graph(1),SiteName:'HR operations',SiteType:'Team site',OwnerDisplayName:'Team owner'},
    {SiteId:graph(2),SiteName:'Legal workspace'},
    {SiteId:graph(3),SiteName:'Archive',LastActivityDate:'2021-01-01',ActivitySource:'LastModified'},
    {SiteId:graph(4),SiteName:'Employee handbook'},
    {SiteId:graph(5),SiteName:'Other',IsDeleted:true},
  ],1);
  const grant = {Kind:'Grant',SiteId:site(1),PrincipalType:'EEEU',ScopeType:'Folder',ScopeId:'f1',
    GrantId:'g1',Role:'Edit',ObservedAtUtc:'2026-12-10',Source:'Everyone snapshot'};
  const rows = source('31b-SharePoint-Review.csv',[
    grant,grant,{...grant,GrantId:'g2',PrincipalType:'Guest',Role:'Read'},
    {Kind:'Policy',ObservedAtUtc:'2026-12-10',SiteId:site(1),SitePrivacy:'Private',RestrictedContentDiscovery:'True'},
    {Kind:'Snapshot',ObservedAtUtc:'2026-12-10',SiteId:site(2),AnyoneLinks:3,UserCount:50,UniqueItems:77},
    {Kind:'Label',ObservedAtUtc:'2026-12-10',SiteId:site(2),LabelCount:5},
    {Kind:'Coverage',SiteId:site(3),Status:'Failed',Reason:'Read denied'},
    {Kind:'Grant',SiteId:site(4),PrincipalType:'EEEU',Role:'Read',ScopeId:'w1',ScopeType:'Web',ObservedAtUtc:'2026-12-10'},
    ...extra
  ],2);
  data.reportExtras={schemaVersion:'1.0',run:{includeReportSources:true},sources:[sites,rows],references:[]};
  return data;
}

test('SharePoint keeps site evidence out of scored checks and traces a grant to its source',async t=>{
  const data=review();
  const {get,doc,wait,button,ReportModel}=await candidate(t,data,'#sharepoint');
  assert.equal(get('main h1').textContent,'SharePoint Online');
  assert.equal(doc.querySelectorAll('.spo-list button').length,4);
  assert.equal(get('.spo-detail h2').textContent,'HR operations');
  assert.match(get('.spo-detail').textContent,/Everyone except external users/);
  assert.match(get('.spo-detail').textContent,/discovery/i);
  assert.equal(doc.querySelectorAll('.spo-route').length,2);
  assert.deepEqual(ReportModel.create(data).totals,ReportModel.create(fixture()).totals);
  button('Record 1').click();
  await wait(()=>get('main h3') && get('main').textContent.includes('Record 1 · 31b-SharePoint-Review.csv'));
});

test('link permissions distinguish edit from create-only even when both roles are write',async t=>{
  const link={Kind:'Grant',SiteId:site(1),PrincipalType:'Link',LinkScope:'organization',Role:'write',
    ScopeType:'Folder',ObservedAtUtc:'2026-12-10',Source:'GraphDrivePermissions'};
  const data=review(['edit','createOnly'].map(type=>({...link,ScopeId:type,GrantId:type,LinkType:type})));
  const {doc}=await candidate(t,data,'#sharepoint');
  const labels=[...doc.querySelectorAll('.spo-route .spo-path')].map(el=>el.textContent);
  assert.ok(labels.some(text=>text.includes('Edit link')));
  assert.ok(labels.some(text=>text.includes('Create-only link')));
});

test('co-occurrence is a review, unknown coverage stays visible, modification is not inactivity',async t=>{
  const {get,wait,button,doc}=await candidate(t,review(),'#sharepoint');
  button('Legal workspace').click();
  await wait(()=>get('.spo-detail h2').textContent==='Legal workspace');
  assert.match(get('.spo-detail').textContent,/different (items|files)/);
  assert.match(get('.spo-detail').textContent,/3 Anyone links/);
  button('without permission data').click();
  await wait(()=>doc.querySelectorAll('.spo-list button').length===1);
  assert.match(get('.spo-detail').textContent,/Read denied/);
  assert.doesNotMatch(get('.spo-detail').textContent,/ownerless|inactive for/i);
  button('sites in scope').click();
  await wait(()=>button('Employee handbook'));
  button('Employee handbook').click();
  await wait(()=>get('.spo-detail h2').textContent==='Employee handbook');
  assert.doesNotMatch(get('.spo-detail').textContent,/confirmed leak|broad edit|^Now/i);
});

test('Lightweight requires the correct local CSV and detaches it without retaining site rows',async t=>{
  const data=review(), src=data.reportExtras.sources[0];
  const bytes=Buffer.from([src.headers,...src.rows].map(row=>row.map(value=>'"'+value.replaceAll('"','""')+'"').join(',')).join('\n'));
  src.sha256=createHash('sha256').update(bytes).digest('hex');
  delete src.rows;
  data.reportExtras.sources=[src];data.reportExtras.run.includeReportSources=false;
  const {get,win,wait,button}=await candidate(t,data,'#sharepoint');
  Object.defineProperty(win,'crypto',{value:webcrypto});
  win.TextDecoder=TextDecoder;
  const attach=buf=>{
    const input=get('.spo-page input[type=file]');
    Object.defineProperty(input,'files',{value:[{name:src.fileName,arrayBuffer:()=>buf}],configurable:true});
    input.dispatchEvent(new win.Event('change',{bubbles:true}));
  };
  assert.doesNotMatch(get('main').textContent,/HR operations/);
  attach(Buffer.from('bad'));
  await wait(()=>get('main').textContent.includes('hash differs'));
  attach(bytes);
  await wait(()=>button('HR operations'));
  assert.doesNotMatch(win.location.href,/HR operations|example.sharepoint/);
  button('Detach').click();
  await wait(()=>!button('HR operations'));
});

test('an oversized local review table is refused before reading or hashing it',async t=>{
  const data=review(),src=data.reportExtras.sources[1];
  src.sha256='b'.repeat(64);
  delete src.rows;
  data.reportExtras.sources=[src];data.reportExtras.run.includeReportSources=false;
  const {get,win,wait}=await candidate(t,data,'#sharepoint');
  let read=false;
  const input=get('.spo-page input[type=file]');
  Object.defineProperty(input,'files',{value:[{name:src.fileName,size:32*1024*1024+1,arrayBuffer:()=>{read=true;}}]});
  input.dispatchEvent(new win.Event('change',{bubbles:true}));
  await wait(()=>get('main').textContent.includes('exceeds 32 MiB'));
  assert.equal(read,false);
  assert.equal(get('.spo-list'),null);
});

test('a run without site sources omits SharePoint and redirects its bookmark',async t=>{
  const {get,win}=await candidate(t,fixture(),'#sharepoint');
  assert.equal(get('nav [href="#sharepoint"]'),null);
  assert.equal(get('.spo-page'),null);
  assert.equal(win.location.hash,'#briefing');
  assert.doesNotMatch(get('main').textContent,/Review SharePoint sites|0 exposed|safe to deploy/i);
});

test('a Collaboration run keeps only collected inventories and omits absent comparisons and policy details',async t=>{
  const data=review();
  data.ca=[];
  data.reportExtras.sources.push(
    {...source('27-User-Inventory.csv',[],3),availability:'Empty'},
    {...source('29-Group-Inventory.csv',[{DisplayName:'Missing'}],4),availability:'Missing'},
    {...source('30-Teams-Inventory.csv',[{DisplayName:'Excluded'}],5),availability:'Excluded'},
    {...source('31c-SharePoint-Changes.csv',[],6),availability:'Empty'},
  );
  const {get,doc,wait}=await candidate(t,data,'#inventory');
  assert.equal(get('nav [href="#conditional-access"]'),null);
  assert.equal(get('nav [href="#changes"]'),null);
  const tabs=[...doc.querySelectorAll('[aria-label="Inventory type"] button')];
  assert.equal(tabs.length,1);
  assert.match(tabs[0].textContent,/SharePoint sites/);
  assert.equal(tabs[0].getAttribute('aria-pressed'),'true');
  get('nav [href="#sharepoint"]').click();
  await wait(()=>get('.spo-list'));
  assert.doesNotMatch(get('[aria-label="SharePoint review"]').textContent,/Changes/);
});

test('shows the site scan priority separately from findings and links to the site coverage record',async t=>{
  const library={Kind:'Coverage',SiteId:graph(1),ScopeType:'Library',Source:'GraphDrivePermissions',Status:'CallerLimited'};
  const scan={...library,ScopeType:'Site',BatchNumber:2,ScanOrder:26,ReviewPriority:'High',ReviewReason:'An Anyone link was reported.'};
  const data=review([...Array(6).fill(library),scan]);
  const {get,wait,button,win}=await candidate(t,data,'#sharepoint');
  const detail=get('.spo-detail').textContent;
  assert.match(detail,/Scan priority · High · Batch 2 · Scan order 26/);
  assert.match(detail,/An Anyone link was reported.*does not confirm oversharing/);
  assert.doesNotMatch(win.location.href,/Anyone|HR operations|example.sharepoint/);
  button('Legal workspace').click();
  await wait(()=>get('.spo-detail h2').textContent==='Legal workspace');
  assert.doesNotMatch(get('.spo-detail').textContent,/Scan priority|Batch 2/);
  button('HR operations').click();
  await wait(()=>button('Record 15'));
  button('Record 15').click();
  await wait(()=>get('main').textContent.includes('Record 15 · 31b-SharePoint-Review.csv'));
});

test('keeps the site scan summary above the notice limit without repeating it',async t=>{
  const notices=Array.from({length:22},(_,i)=>({Kind:'Coverage',Status:'Failed',Reason:'Import failure '+(i+1)}));
  const scan={Kind:'Coverage',Source:'Site scan',Status:'Partial',Reason:'Inspected 29 eligible sites.',NextStep:'Check the remaining site.'};
  const {get,wait,button}=await candidate(t,review([...notices,scan]),'#sharepoint');
  button('Check coverage').click();
  await wait(()=>get('.spo-sources'));
  const text=get('.spo-sources').textContent;
  assert.match(text,/Site scan · Partial.*Inspected 29 eligible sites.*Check the remaining site/);
  assert.ok(text.indexOf('Inspected 29') < text.indexOf('Import failure 1'));
  assert.equal(text.split(scan.Reason).length,2);
  assert.match(text,/2 additional notices/);
  assert.doesNotMatch(text,/Import failure 21/);
});

test('a site whose records did not fit in the report is not called unexamined',async t=>{
  const limit=(n,count)=>({Kind:'Coverage',SiteId:site(n),Source:'Report limit',Status:'Partial',
    Reason:count+' permission records for this site did not fit in the report.',NextStep:'Filter _SharePoint-Review-000002.csv in the assessment folder by this site ID.'});
  const library=i=>({Kind:'Coverage',SiteId:site(1),Source:'GraphDrivePermissions',Status:'CallerLimited',Reason:'Library '+i});
  const data=review([...[1,2,3,4,5,6].map(library),limit(1,12),limit(3,40)]);
  const {get,doc,wait,button}=await candidate(t,data,'#sharepoint');
  const counts=()=>get('.spo-counts').textContent.replace(/\s+/g,' ');
  assert.match(counts(),/3 with permission data/);
  assert.match(counts(),/1 with data outside the report/);
  assert.match(counts(),/0 without permission data/);
  // The notice comes before the long list of library records.
  assert.match(get('.spo-detail').textContent,/12 permission records for this site did not fit/);
  [...doc.querySelectorAll('.spo-counts button')].find(b=>/outside the report/.test(b.textContent)).click();
  await wait(()=>doc.querySelectorAll('.spo-list button').length===1);
  const text=get('.spo-detail').textContent;
  assert.match(text,/Open the extra review file/);
  assert.match(text,/40 permission records.*_SharePoint-Review-000002\.csv/);
  assert.doesNotMatch(text,/Collect permission evidence|No permission evidence/);
});

test('a completed scan summary alone does not cause a missing records warning',async t=>{
  const data=review();
  data.reportExtras.sources[1]=source('31b-SharePoint-Review.csv',[
    {Kind:'Coverage',SiteId:'',Source:'Site scan',Status:'Complete',Reason:'Four eligible sites inspected.'}
  ],2);
  const {get,wait,button}=await candidate(t,data,'#sharepoint');
  assert.equal(button('Check coverage'),undefined);
  button('Coverage').click();
  await wait(()=>get('.spo-sources')?.textContent.includes('Four eligible sites inspected.'));
  assert.equal(get('.spo-sources').textContent.split('Four eligible sites inspected.').length,2);
});

test('a working copy keeps one approved audience, expires it and isolates changes to scope or privilege',async t=>{
  const data=review();
  const {win,doc,button,wait,get}=await candidate(t,data,'#sharepoint');
  const selected=async app=>{
    app.button('Employee handbook').click();
    await app.wait(()=>app.get('.spo-detail h2').textContent==='Employee handbook');
  };
  await selected({button,wait,get});
  const fill=(name,value)=>{
    const input=get('.spo-detail [name="'+name+'"]');
    const type=input.localName==='select'?'change':'input';
    Object.getOwnPropertyDescriptor(Object.getPrototypeOf(input),'value').set.call(input,value);
    input.dispatchEvent(new win.Event(type,{bubbles:true}));
  };
  fill('profile','Published resource');
  await wait(()=>get('input[name=approver]'));
  fill('approver','Handbook lead');
  fill('rationale','All staff need the handbook');
  fill('expires','2099-12-31');
  fill('owner','@handbook');
  fill('notes','Only this assignment https://example.invalid/private?secret=token');
  fill('ticket','H-215');
  fill('status','Waiting for owner');
  button('Save task').click();
  await wait(()=>get('body').textContent.includes('Site task updated'));
  assert.match(get('.spo-preview').textContent,/2099-12-31/);
  assert.doesNotMatch(get('.spo-preview').textContent,/secret|private\?|HR operations|Legal workspace/);
  let copied,blob;
  Object.defineProperty(win.navigator,'clipboard',{value:{writeText:async text=>{copied=text;}}});
  button('Copy ticket').click();
  assert.equal(copied,get('.spo-preview').textContent);
  assert.match(copied,/2026-12-10/);
  assert.match(copied,/Owner question/);
  assert.match(copied,/Impact and recovery/);
  win.Blob=Blob;
  win.URL.createObjectURL=b=>{blob=b;return 'blob:test';};
  win.URL.revokeObjectURL=()=>{};
  win.HTMLAnchorElement.prototype.click=()=>{};
  button('Export this task').click();
  const csv=await blob.text();
  assert.match(csv,/"'@handbook"/);
  assert.match(csv,/H-215/);
  assert.doesNotMatch(csv,/secret|HR operations|Legal workspace/);
  doc.documentElement.setAttribute('data-report-candidate','');
  const script=doc.createElement('script');script.id='report-overrides';doc.body.appendChild(script);
  const download=async label=>{
    const target=()=>get('[aria-label="'+label+'"]')||[...doc.querySelectorAll('.delivery button')].find(b=>b.textContent===label);
    blob=null;
    [...doc.querySelectorAll('button')].find(b=>b.textContent.trim()==='Export').click();
    await wait(target);
    target().click();
    await wait(()=>blob);
    return blob.text();
  };
  const working=await download('Save working copy');
  const saved=new win.DOMParser().parseFromString(working,'text/html').getElementById('report-overrides').textContent;
  const state=JSON.parse(saved.replace(/^window.REPORT_OVERRIDES = /,'').slice(0,-1));
  const opened=await candidate(t,data,'#sharepoint',state);
  await selected(opened);
  assert.match(opened.get('.spo-preview').textContent,/Intended access.*2099/);
  assert.equal(opened.get('input[name=ticket]').value,'H-215');
  assert.equal(opened.get('select[name=status]').value,'Waiting for owner');
  const actions=await candidate(t,data,'#actions',state);
  const task=actions.get('.spo-saved button');
  assert.match(task.textContent,/Employee handbook.*H-215.*Waiting for owner/);
  task.click();
  await actions.wait(()=>actions.get('.spo-detail [name=ticket]')?.value==='H-215');
  assert.equal(actions.get('.spo-detail h2').textContent,'Employee handbook');
  assert.ok(actions.get('.spo-detail [name=ticket]').closest('details').open);
  const expired=structuredClone(state);
  Object.values(expired.siteReviews)[0].expires='2020-01-01';
  const due=await candidate(t,data,'#sharepoint',expired);
  await selected(due);
  assert.match(due.get('.spo-preview').textContent,/expired/);
  for(const [field,value] of [['Role','Edit'],['ScopeId','another-web'],['PrincipalType','Everyone']]) {
    const fresh=review(), src=fresh.reportExtras.sources[1];
    src.rows.at(-1)[src.headers.indexOf(field)]=value;
    const changed=await candidate(t,fresh,'#sharepoint',state);
    await selected(changed);
    assert.equal(changed.get('input[name=ticket]').value,'');
    assert.doesNotMatch(changed.get('.spo-preview').textContent,/H-215|Handbook lead|Intended access/);
  }
  const finalized=await download('HTML · Full report to share');
  assert.doesNotMatch(finalized,/H-215|Handbook lead|siteReviews|Only this assignment/);
});

test('does not merge concealed, personal or foreign-tenant evidence into a matched site',async t=>{
  const grant={Kind:'Grant',SiteId:site(1),ScopeId:'hidden',PrincipalType:'Everyone',Role:'Edit',ObservedAtUtc:'2026-12-12'};
  const data=review([{...grant,TenantId:site(123)},{...grant,IdentityStatus:'Concealed'},{...grant,IsPersonalSite:true},{Kind:'Coverage',Reason:'PersonalSite',SiteId:site(7)}]);
  data.tenant[0].TenantId=site(456);
  const {get,doc,button,wait}=await candidate(t,data,'#sharepoint');
  assert.equal(doc.querySelectorAll('.spo-route').length,2);
  assert.equal(doc.querySelectorAll('.spo-list button').length,4);
  button('Check coverage').click();
  await wait(()=>get('.spo-sources')?.textContent.includes('2 unmatched'));
  assert.match(get('.spo-sources').textContent,/3 deleted or personal/);
});

function concealed(records,values) {
  const data=review();
  data.reportExtras.sources[0]=source('31-SharePoint-Inventory.csv',records.map(r=>({...r,...values})),1);
  return data;
}

test('a tenant that hides usage report names gets a notice above the SharePoint review',async t=>{
  const records=[1,2].map(n=>({SiteId:graph(n),SiteName:'Site '+n,IdentityStatus:'Verified',InventorySource:'Sites'}));
  const {get,doc}=await candidate(t,concealed(records,{UsageNameStatus:'Concealed',ConcealedUsageRows:1264}),'#sharepoint');
  const notice=get('.spo-privacy');
  assert.ok(notice.compareDocumentPosition(get('.spo-policy')) & 4,'Notice must come before the review');
  assert.match(notice.textContent,/setting is on, so 1,264 usage records could\s+not be matched/);
  assert.match(notice.textContent,/owners, last activity, file counts and site types are missing/);
  assert.match(notice.textContent,/Conceal user, group, and site names in all reports/);
  assert.doesNotMatch(notice.textContent,/Reports Reader/);
  assert.ok(doc.querySelectorAll('.spo-list button').length>0);
});

test('the hidden names notice still shows when no site can be listed',async t=>{
  const data=concealed([{IdentityStatus:'Concealed',InventorySource:'Usage',SiteId:''}],{UsageNameStatus:'Concealed',ConcealedUsageRows:1});
  data.reportExtras.sources.length=1;
  const {get,doc}=await candidate(t,data,'#sharepoint');
  assert.equal(doc.querySelectorAll('.spo-list button').length,0);
  assert.match(get('.spo-privacy').textContent,/appears to be on, so 1 usage record could/);
  assert.match(get('.spo-privacy').textContent,/no sites can be shown[\s\S]*Reports Reader/);
});

test('missing usage addresses alone do not claim that the tenant hides names',async t=>{
  for (const values of [{UsageNameStatus:'Visible',ConcealedUsageRows:8},{UsageNameStatus:'Unknown'},{ConcealedUsageRows:8}]) {
    const {get}=await candidate(t,concealed([{SiteId:graph(1),SiteName:'Site 1'}],values),'#sharepoint');
    assert.equal(get('main h1').textContent,'SharePoint Online');
    assert.equal(get('.spo-privacy'),null);
  }
});

test('pilot scope finds a group whose owners have access, and Coverage says what its count holds',async t=>{
  const group='77777777-7777-7777-7777-777777777777';
  const data=review();
  const key=createHash('sha256').update(data.tenant[0].TenantId.toLowerCase()+'|directory|'+group+'|owners').digest('hex');
  data.reportExtras.sources[1]=review([
    {Kind:'Grant',SiteId:site(2),PrincipalType:'Group',PrincipalId:'p1',SubjectKey:key,Role:'owner',ScopeId:'root',ScopeType:'Library',
      GrantId:'g9',ObservedAtUtc:'2026-12-10',Source:'GraphDrivePermissions'},
    {Kind:'Coverage',SiteId:site(2),ScopeType:'Library',Source:'GraphDrivePermissions',Status:'Capped',Inspected:430}
  ]).reportExtras.sources[1];
  const {get,doc,win,wait,button}=await candidate(t,data,'#sharepoint');
  Object.defineProperty(win,'crypto',{value:webcrypto});
  win.TextEncoder=TextEncoder;
  button('By audience').click();
  await wait(()=>get('.spo-pilot input'));
  const input=get('.spo-pilot input');
  Object.getOwnPropertyDescriptor(win.HTMLInputElement.prototype,'value').set.call(input,group);
  input.dispatchEvent(new win.Event('input',{bubbles:true}));
  await wait(()=>get('.spo-pilot input').value===group);
  button('Apply pilot scope').click();
  await wait(()=>get('.spo-pilot summary').textContent.includes('filtered'));
  await wait(()=>get('main').textContent.includes('Legal workspace') && !get('main').textContent.includes('HR operations'));
  button('Coverage').click();
  await wait(()=>get('.spo-detail h2')?.textContent==='Legal workspace' && get('.spo-detail').textContent.includes('Evidence in this run'));
  for (let i=0;i<4 && !get('.spo-detail').textContent.includes('430');i++) {
    const more=[...doc.querySelectorAll('.spo-detail button')].find(b=>/^More/.test(b.textContent));
    if (!more) break;
    more.click();
    await new Promise(done=>setTimeout(done,20));
  }
  assert.match(get('.spo-detail').textContent,/430 libraries, folders and files inspected/);
});

test('#1416 · the link on Changes counts changed permissions, not every compared one',async t=>{
  const link=async statuses=>{
    const data=review();
    if(statuses) data.reportExtras.sources.push(source('31c-SharePoint-Changes.csv',statuses.map(Status=>({Kind:'Comparison',SiteId:site(1),Status})),6));
    else data.reportExtras.sources.push({...source('31c-SharePoint-Changes.csv',[{Kind:'Comparison',SiteId:site(1),Status:'New'}],6),rows:undefined,sha256:'a'.repeat(64)});
    const {doc,wait}=await candidate(t,data,'#changes');
    const find=()=>[...doc.querySelectorAll('button')].find(b=>b.textContent.startsWith('Review SharePoint permission changes'));
    await wait(find);
    return find().textContent;
  };
  assert.equal(await link(['Persistent','Persistent','CoverageChanged','NotComparable']),'Review SharePoint permission changes · no permission changes found →');
  assert.equal(await link(['Persistent','New','Narrowed']),'Review SharePoint permission changes · 2 changes →');
  assert.equal(await link(null),'Review SharePoint permission changes →','rows that are not in the report are not counted');
});
