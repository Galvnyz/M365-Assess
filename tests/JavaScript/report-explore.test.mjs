import assert from 'node:assert/strict';
import {test} from 'node:test';
import {readFileSync} from 'node:fs';
import {transformFileSync} from '@babel/core';

const src = 'src/M365-Assess/assets/report/candidate/';
const views = {};
const load = name => transformFileSync(src + name + '.jsx').code;
const {model, evidence, explore} = new Function('reportViews', [
  load('Model'), load('Evidence'), load('Explore'),
  'return {model:ReportModel,evidence:ReportEvidence,explore:ReportExplore};'
].join('\n'))(views);
const input = JSON.parse(readFileSync('tests/Fixtures/Report/legacy-report.json'));
const fixture = model.create(input);

test('E03 E05 count and preserve all grants by app and by common membership', () => {
  const row = fixture.findings[1];
  const {grants} = evidence.details(row);
  assert.deepEqual([grants.count,grants.distinct,grants.shared],[12,8,4]);
  assert.deepEqual(grants.apps.map(a=>a.entries.length),[8,4]);
  assert.deepEqual(grants.groups.map(g=>g.entries.length),[4,4]);
  const pairs = groups => groups.flatMap(g=>g.names.flatMap(n=>g.entries.map(e=>n+': '+e))).sort();
  assert.deepEqual(pairs(grants.apps), row.current.replace(/^12 finding\(s\): /,'').split('; ').sort());
  assert.deepEqual(pairs(grants.groups),pairs(grants.apps));
  const other = '3 finding(s): X: A.B; Y: A.B; Z: B.C';
  assert.equal(evidence.grants(row,other).groups.length,2);
  assert.equal(evidence.grants(row,'1 finding(s): X: A.B').count,1);
  assert.equal(evidence.grants(row,'2 finding(s): X: A.B; Y: B.C').shared,0);
  for (const value of ['3 finding(s): X: A.B','2 finding(s): X: A.B; X: A.B',
    '1 finding(s): X: Y: A.B','1 finding(s): X: not a permission']) {
    assert.equal(evidence.grants(row,value),undefined);
  }
  assert.equal(evidence.grants(fixture.findings[0],row.current),undefined);
});

test('E01 E02 retain false and zero, suppress missing raw and never mutate evidence', () => {
  assert.equal(evidence.details(fixture.findings[0]).raw,null);
  const {raw,observed} = evidence.details(fixture.findings[2]);
  assert.equal(observed,'0');
  assert.equal(raw.observations[0].enabled,false);
  assert.equal(raw.observations[0].note,'<example>');
  const example = {current:'other',evidence:{observedValue:false,confidence:0,raw:'0'}};
  const details = evidence.details(example);
  assert.equal(details.observed,false);
  assert.equal(details.raw,0);
  assert.deepEqual(details.fields,[['Confidence',0]]);
  assert.equal(evidence.details({current:''}).observed,'');
  assert.equal(evidence.details({}).observed,undefined);
  for (const raw of ['""', '  ', '{}', '[]',null]) assert.equal(evidence.details({evidence:{raw}}).raw,null);
  assert.ok(Object.isFrozen(fixture.findings[2].evidence));
});

test('E04 same-run role links require unique identity, retain dates and duplicate display names', () => {
  const role = {sourceId:'s1',fileName:'04-Admin-Roles.csv',availability:'Available',rowCount:5,
    headers:['MemberId','MemberUPN','RoleName','MemberDisplayName'],
    rows:Array.from({length:5},(_,i)=>['id'+i,'a'+i+'@example.test','Global Administrator','User'])};
  const mfa = {sourceId:'s2',fileName:'03-MFA-Report.csv',availability:'Available',rowCount:5,
    headers:['UserId','UserPrincipalName','IsMfaRegistered','MfaStrength'],
    rows:role.rows.map(([id,name],i)=>[id,name.toUpperCase(),i>=3,i<3?'None':i===3?'Standard':'Phishing-resistant'])};
  mfa.rows[1][0] = '';
  const rows = evidence.related([role,mfa]);
  assert.equal(rows.length,5);
  assert.equal(rows.filter(r=>!r.reg.data.IsMfaRegistered).length,3);
  assert.equal(rows[1].reg.ordinal,2);
  mfa.rows[0][0] = 'different';
  assert.equal(evidence.related([role,mfa]).length,4);
  mfa.rows[2] = mfa.rows[1];
  assert.equal(evidence.related([role,mfa]).length,2);
  assert.equal(evidence.related([role,mfa,mfa]).length,0);
  assert.equal(evidence.related([role]).length,0);
});

test('X01 X02 exact scope, combined filters, stable duplicate IDs, safe complete exports', () => {
  const data = structuredClone(input);
  data.findings[0].setting = '=unsafe()';
  data.findings.push(...Array(99).fill({...data.findings[0],setting:'Shared name'}));
  const m = model.create(data);
  const all = explore.select(m,{},{filters:{domain:['Entra ID'],status:['Fail'],framework:['nist-800-53'],profile:['Moderate']}});
  assert.equal(all.length,100);
  assert.equal(new Set(all.map(e=>e.row.instanceId)).size,100);
  assert.equal(explore.select(m,{query:'shared AC-2'},{}).length,99);
  assert.equal(explore.select(m,{ids:[]},{}).length,0);
  assert.equal(explore.select(m,{ids:[m.findings[0].instanceId]},{filters:{status:['Pass']}}).length,1);
  assert.equal(explore.select(m,{},{filters:{framework:['nist-800-53'],profile:['E3']}}).length,0);
  const csv = explore.csv(all);
  assert.equal(csv.split('\r\n').length,101);
  assert.match(csv,/"'=unsafe\(\)"/);
});
