import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';

const read = name => fs.readFileSync('src/M365-Assess/assets/report/candidate/'+name+'.jsx','utf8');
const review = new Function('ReportDelivery','ReportAssessment',
  read('SpoSharing')+'\n'+read('SpoAccess')+'\n'+read('SpoAnalysis')+'\nreturn SharePointReview;')(
  {boundary:()=>({})}, {sources:m=>m.tables,tableFor:(_,src)=>({rows:src.rows})});
const id = '12345678-abcd-4444-9999-123456789012';
const day = '2026-12-18T12:00:00Z';
const yesterday = '2026-12-17T12:00:00Z';
const grant = {Kind:'Grant',PrincipalType:'EEEU',ScopeId:'one',Role:'Edit',GeneratedUtc:yesterday,ReportType:'Everyone detail'};
function site(rows, inventory={}, run={}) {
  const tables = [[{ObservedAtUtc:day,...inventory}],rows].map((records,i)=>{
    const headers=['SiteId',...new Set(records.flatMap(r=>Object.keys(r)))];
    return {fileName:review.names[i],sourceId:'s'+i,headers,
      rows:records.map(record=>headers.map(h=>h==='SiteId'?id:String(record[h]??'')))};
  });
  return review.build({tables,data:{assessedAt:day,reportExtras:{schemaVersion:'1.0',run}}}).sites[0];
}

test('live grants recorded after start use the original collection cutoff even when the report is rebuilt',()=>{
  const run={collectedAtUtc:'2026-12-18T12:21:00.1234567Z',generatedAtUtc:'2027-04-01T10:00:00Z'};
  const direct={...grant,GeneratedUtc:'',ObservedAtUtc:'2026-12-18T12:02:00Z',Role:'read'};
  const link={...direct,ScopeId:'two',PrincipalType:'Link',LinkScope:'organization',LinkType:'edit',Role:'write'};
  const result=site([direct,link],{},run);
  assert.deepEqual(result.reason.filter(r=>r.lane===1).map(r=>r.code),['broad','links']);
  assert.ok(result.routes.every(r=>!r.verification));

  for (const change of [
    {ObservedAtUtc:'2026-12-18T12:21:01Z'}, // after collection, before regeneration
    {ObservedAtUtc:'2026-11-18T12:02:00Z'}, // already stale when collection finished
    {ExpiresUtc:'2026-12-18T12:20:00Z'},
    {ObservedAtUtc:'unparseable'},
  ]) {
    const checked=site([{...link,...change}],{},run);
    assert.ok(checked.routes[0].verification);
    assert.ok(!checked.reason.some(r=>r.code==='links'));
  }
  for (const collectedAtUtc of [undefined,'bad','2027-02-30T00:00:00Z','2026-12-18T12:21:00']) {
    const legacy=site([direct],{},{...run,collectedAtUtc});
    assert.ok(legacy.routes[0].verification);
    assert.ok(!legacy.reason.some(r=>r.code==='broad'));
  }
});

test('newer observations replace old roles for the same route, retaining simultaneous roles and other sources',()=>{
  const old = {...grant,GeneratedUtc:'2026-12-12'};
  const current = {...grant,Role:'Read'};
  const snapshot = {Kind:'Snapshot',ObservedAtUtc:day,UserCount:10};
  for (const records of [[old,current,snapshot],[snapshot,current,old]]) {
    const result=site(records);
    assert.deepEqual(result.routes.map(r=>r.Role),['Read']);
    assert.equal(result.reason[0].code,'broad');
    assert.equal(result.reason[0].dateLabel,'Generated 2026-12-17');
    assert.equal(result.reason[0].evidence[0].Role,'Read');
    assert.equal(result.rows.length,4);
  }
  const combined=site([old,grant,current,grant,{...old,ParentId:'other'},{...old,ReportType:'Other source'}]);
  assert.equal(combined.routes.length,4);
  assert.equal(combined.reason[0].lane,0);
  assert.equal(combined.reason[0].evidence.length,3);
});

test('an old or undated grant, capped source, expired link or unknown role needs verification',()=>{
  for (const change of [
    {GeneratedUtc:''},{GeneratedUtc:'2025-01-02'},{GeneratedUtc:'2027-07-01'},{GeneratedUtc:'invalid'},
    {Capped:'true'},{Role:'Credit review'},{Role:'Unknown'},{ExpiresUtc:'2026-12-01'},
  ]) {
    const result=site([{...grant,...change}]);
    assert.equal(result.reason[0].lane,2, JSON.stringify(change));
    assert.ok(result.routes[0].verification);
    assert.doesNotMatch(result.reason[0].title,/broad edit/i);
    assert.doesNotMatch(result.dateLabel,/2026-12-18/);
  }
  assert.equal(site([{...grant,Role:'Full Control'}]).reason[0].code,'wide');
  assert.equal(site([{...grant,Role:'View'}]).reason[0].code,'broad');
});

test('undated activity cannot borrow an inventory date and stale policy cannot establish a current sharing limit',()=>{
  const result=site([{Kind:'Activity',ActivityCount:5,WindowDays:7},
    {Kind:'Policy',ObservedAtUtc:'2025-01-01',SharingCapability:'Disabled',RestrictedAccessControl:'True'}]);
  assert.ok(result.reason.every(r=>r.lane>=2 && r.code!=='activity'));
  assert.equal(result.settings.configured,'Unknown');
  assert.equal(result.policy.RestrictedAccessControl,undefined);
  assert.doesNotMatch(result.dateLabel,/2026-12-18/);
  const dated=site([{Kind:'Activity',ActivityCount:6,WindowDays:7,GeneratedUtc:yesterday}]);
  assert.equal(dated.reason[0].code,'activity');
  assert.equal(dated.dateLabel,'Generated 2026-12-17');
});

test('same-date conflicting counts or settings cannot depend on the input order',()=>{
  const snapshot={Kind:'Snapshot',GeneratedUtc:yesterday,AnyoneLinks:0,UserCount:2};
  const policy={Kind:'Policy',ObservedAtUtc:yesterday,SharingCapability:'Disabled'};
  const rows=[snapshot,{...snapshot,AnyoneLinks:40},policy,{...policy,SharingCapability:'ExternalUserAndGuestSharing'}];
  for (const records of [rows,[...rows].reverse()]) {
    const result=site(records);
    assert.equal(result.flags.AnyoneLinks,null);
    assert.equal(result.flags.UserCount,2);
    assert.equal(result.settings.configured,'Unknown');
    assert.equal(result.reason[0].lane,2);
    assert.match(result.reason[0].why,/conflict/i);
    assert.equal(result.reason[0].evidence.length,4);
  }
  const different=site([snapshot,{...snapshot,GeneratedUtc:day,AnyoneLinks:2}]);
  assert.equal(different.flags.AnyoneLinks,2);
  assert.equal(different.reason[0].code,'anyone');
});

test('fresh evidence is independent of stale and undated sources in the same site',()=>{
  const result=site([grant,{...grant,GeneratedUtc:'',Role:'Read'},
    {Kind:'Snapshot',GeneratedUtc:'2024-06-01',AnyoneLinks:2}]);
  assert.equal(result.reason[0].code,'wide');
  assert.equal(result.reason[0].dateLabel,'Generated 2026-12-17');
  assert.equal(result.reason[0].evidence.length,1);
  assert.ok(result.reason.some(r=>r.lane===2));
  assert.ok(!result.reason.some(r=>r.code==='anyone' && r.lane<2));
});

test('usage references the service refresh date and an old usage report cannot establish current inactivity',()=>{
  const usage={ActivitySource:'SharePointSiteUsageDetail',LastActivityDate:'2025-01-10',ReportRefreshDate:'2026-12-17'};
  const fresh=site([],usage);
  assert.equal(fresh.reason[0].code,'stale');
  assert.equal(fresh.dateLabel,'Refreshed 2026-12-17');
  const old=site([],{...usage,ReportRefreshDate:'2026-05-15'});
  assert.ok(!old.reason.some(r=>r.code==='stale'));
  assert.equal(old.dateLabel,'Refreshed 2026-05-15');
});

const dated = {Source:'CSV 1',ObservedAtUtc:yesterday,Status:'Imported'};
const own = (id,AccountState='Enabled',OwnerRole='GroupOwner')=>({...dated,Kind:'Owner',OwnerRole,PrincipalType:'User',SubjectKey:id,PrincipalLabel:'Owner '+id,AccountState});
const owners = (count,role='GroupOwner')=>({...dated,Kind:'OwnerRoster',ExpectedCount:count,RosterStatus:'Complete',OwnerRole:role});
const roster = (key,n)=>({...dated,Kind:'GroupRoster',GroupKey:key,GroupLabel:'Group '+key,GroupKind:'Group',ExpectedCount:n,RosterStatus:'Complete'});
const member = (group,id,PrincipalType='Guest')=>({...dated,Kind:'Member',GroupKey:group,SubjectKey:id,PrincipalType,AccountState:'Enabled'});
const assignment = (key,id,PrincipalType='Group')=>({...dated,Kind:'Grant',ScopeId:key,Role:'Read',ScopeType:'Folder',GrantId:key,SubjectKey:id,PrincipalId:id,PrincipalType,Inheritance:'Direct'});

test('requires the authoritative current roster and all its account states to assert zero, one or several owners',()=>{
  for(const [rows,status] of [
    [[owners(0)],'NoActiveOwner'],[[owners(1),own('a','Disabled')],'NoActiveOwner'],
    [[owners(2),own('a','Deleted'),own('b')],'SingleOwner'],[[owners(1),own('a'),own('a')],'SingleOwner'],
    [[owners(2),own('a'),own('b')],'MultipleOwners'],[[owners(2),own('a')],'Unverified'],
    [[owners(1),own('a','Unknown')],'Unverified'],[[owners(0),own('a')],'Unverified'],
    [[owners(1),own('a'),own('a','Disabled')],'Unverified'],
    [[{...owners(0),ObservedAtUtc:'2020-01-01'}],'Unverified'],
    [[{...owners(0),RosterStatus:'Denied'}],'Unverified'],
    [[own('primary','Enabled','Reported')],'Unverified'],
  ]) {
    const result=site(rows);
    assert.equal(result.access.owners.status,status,JSON.stringify(rows));
    assert.equal(result.reason.some(r=>r.code==='owner'),status==='NoActiveOwner');
  }
});

test('channel owners remain independent of parent Team, admin and business contact',()=>{
  const rows=[owners(1),own('parent'),own('admin','Enabled','SiteAdmin'),own('contact','Enabled','BusinessContact')];
  for(const SiteKind of ['PrivateChannel','SharedChannel']) {
    const policy={...dated,Kind:'Policy',SiteKind};
    const unknown=site([...rows,policy]);
    assert.equal(unknown.access.owners.status,'Unverified');
    assert.equal(unknown.owner,'Owner contact');
    const channel=site([...rows,policy,owners(1,'ChannelOwner'),own('channel','Enabled','ChannelOwner')]);
    assert.deepEqual(channel.access.owners.active.map(r=>r.SubjectKey),['channel']);
    assert.equal(channel.access.owners.status,'SingleOwner');
  }
});

test('retains independent direct and nested routes, owner overlap and per-user restricted access',()=>{
  const direct=assignment('file','a','Guest');
  const rows=[direct,assignment('folder','outer'),roster('outer',2),member('outer','inner','Group'),
    member('outer','a'),{...roster('inner',2),GroupKind:'DynamicGroup'},member('inner','a'),member('inner','outer','Group'),
    owners(1),own('a'),{...dated,Kind:'Eligibility',SubjectKey:'a',Eligibility:'Ineligible'},
    {...dated,Kind:'Policy',RestrictedAccessControl:'True',RestrictedContentDiscovery:'True',DlpMode:'Simulation'}];
  for (const records of [rows,[...rows].reverse()]) {
    const result=site(records);
    assert.equal(result.access.paths.length,3);
    assert.equal(result.access.people.size,1);
    assert.ok(result.access.paths.every(p=>p.owner && p.allowed==='Ineligible'));
    assert.ok(result.access.paths.some(p=>p.chain[1]?.kind==='DynamicGroup'));
    assert.ok(result.access.gaps.some(g=>g.includes('cycle')));
    assert.ok(result.tags.includes('Guest'));
    assert.ok(result.tags.includes('Nested group'));
    assert.equal(result.policy.DlpMode,'Simulation');
  }
  assert.equal(site([direct]).access.paths.length,1);
  const missing=site([assignment('folder','outer'),{...roster('outer',1),RosterStatus:'Hidden'},member('outer','a')]);
  assert.equal(missing.access.paths.length,0);
  assert.match(missing.access.gaps[0],/hidden/);
});

test('only group inherited effects under a matching stable granting scope',()=>{
  const parent=assignment('folder','a','Guest');
  const descendants=Array.from({length:10000},(_,i)=>({...parent,ScopeId:'file-'+i,ParentScopeId:'folder',Inheritance:'Inherited'}));
  const result=site([parent,...descendants,{...descendants[0],GrantId:'independent'}]);
  assert.equal(result.routes.length,2);
  assert.equal(result.routes[0].children.length,10000);
  assert.equal(result.access.paths.length,2);
  assert.equal(result.access.people.size,1);
});
