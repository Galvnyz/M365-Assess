import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {test} from 'node:test';

// A coverage index is not a passing test result. Keep planned and manual work
// visible even when more automated checks are added.
function index(file) {
  const rows = readFileSync(file,'utf8').split(/\r?\n/)
    .filter(line => /^\| [A-Z]\d{2} \| P\d+ \|/.test(line))
    .map(line => line.split('|').slice(1,-1).map(value=>value.trim()));
  const ids = rows.map(([id])=>id);
  assert.equal(new Set(ids).size,rows.length,'Repeated case ID in '+file);
  return rows;
}

test('Every planned parity case has a distinct qualification row, fixture and evidence locator', () => {
  const plan = index('docs/plans/report-redesign-parity.md');
  const evidence = index('docs/dev/REPORT-QUALIFICATION.md');
  assert.ok(plan.length >= 61,'Review any removal from the accepted scope');
  const assignments = rows => rows.map(([id,phase])=>id+' '+phase).sort();
  const expectedFixtures = new Map(plan.map(row=>[row[0],row.at(-1)]));
  assert.deepEqual(assignments(evidence),assignments(plan));
  for (const [id,,fixtures,status,locator,remaining] of evidence) {
    assert.match(fixtures,/\bF\d+/,id);
    assert.equal(fixtures,expectedFixtures.get(id),'Missing or changed fixture coverage for '+id);
    assert.ok(status && locator && remaining,id+' needs an outcome, locator and verification notes');
    assert.doesNotMatch([status,locator,remaining].join(' '),/\b(?:TODO|TBD)\b/i,id);
  }
});

import {collectEvidence,reconcile} from '../../scripts/report-qualification.mjs';

function example() {
  const samples=['cold','warm'].map(mode=>({mode,openMs:150,detailMs:12,drawerMs:12,searchMs:10,exportMs:50,
    maxSampledHeapBytes:1024,exportBytes:12,sourceExportBytes:8}));
  const large=[false,true].map(full=>({full,sha256:'a'.repeat(64),htmlSHA256:'b'.repeat(64),bytes:{html:10},samples}));
  return {
    build:{trials:1,packageTests:['O12 Package replay and rollback','O08 O11 Private','N04 A06 Wizard','Cancel']},
    tap:'ok 1 - D01 X01 check\n# pass 1\n# fail 0\n# skipped 0\n',
    powershell:[{file:'ReportSources.Tests.ps1',name:'O03 O04 original bytes',result:'Passed'}],
    browsers:['chromium','firefox','webkit'].map(name=>({name,routeChecks:6,candidate:true,copyReopen:true,decisionRoundTrip:true,
      accessibility:[],overflow:[],samples})),
    checkout:large, installed:structuredClone(large)
  };
}

test('Qualification links executed checks and rejects missing, skipped or changed evidence',()=>{
  const {checks,metrics}=collectEvidence(example());
  assert.equal(checks.get('D01')[0].source,'javascript.tap');
  assert.equal(checks.get('O04')[0].source,'powershell.json');
  assert.equal(checks.get('O12')[0].source,'build.json');
  assert.equal(checks.get('O12').length,1);
  assert.equal(metrics.length,14);
  for (const alter of [
    f=>{ f.tap=f.tap.replace('skipped 0','skipped 1'); },
    f=>{ f.powershell[0].result='Skipped'; },
    f=>{ f.build.packageTests=[]; },
    f=>{ f.build.packageTests[0]='Untagged rollback'; },
    f=>{ f.build.packageTests.pop(); f.build.packageTests.pop(); },
    f=>{ f.installed[0].htmlSHA256='f'.repeat(64); },
    f=>{ f.browsers.pop(); },
    f=>{ f.browsers[0].routeChecks=5; },
    f=>{ f.browsers[1].decisionRoundTrip=false; },
    f=>{ f.checkout[1].sha256='b'.repeat(64); },
    f=>{ f.installed[0].bytes.html++; },
    f=>{ f.installed[1].samples.pop(); },
    f=>{ f.installed[1].samples[0].sourceExportBytes=0; }
  ]) {
    const data=example();
    alter(data);
    assert.throws(()=>collectEvidence(data));
  }
  const plan=readFileSync('docs/plans/report-redesign-parity.md','utf8');
  const report=readFileSync('docs/dev/REPORT-QUALIFICATION.md','utf8');
  assert.throws(()=>reconcile(plan,report,checks),/No successful check/);
});
