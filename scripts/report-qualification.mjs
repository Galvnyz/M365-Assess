// Read only the synthetic runner's own files. Never load a tenant assessment here.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {pathToFileURL} from 'node:url';

export function collectEvidence({tap, powershell, browsers, checkout, installed, build}) {
  const checks = new Map();
  function record(ids, source, name) {
    for (const id of new Set(ids)) {
      if (!checks.has(id)) checks.set(id,[]);
      checks.get(id).push({source,name});
    }
  }
  const tags = name => name.match(/\b[A-Z]\d{2}\b/g) || [];
  assert.match(tap,/^# fail 0\r?$/m);
  assert.match(tap,/^# skipped 0\r?$/m);
  assert.doesNotMatch(tap,/^not ok |^Bail out!|^ok .*# (?:SKIP|TODO)\b/im);
  const passed = [...tap.matchAll(/^ok \d+ - (.+)$/gm)];
  assert.ok(passed.length && Number(tap.match(/^# pass (\d+)/m)?.[1]) === passed.length,'Incomplete JavaScript results');
  for (const [,name] of passed) record(tags(name),'javascript.tap',name);
  assert.ok(powershell.length);
  for (const test of powershell) {
    assert.equal(test.result,'Passed',test.name);
    record(tags(test.name),'powershell.json',test.file+' · '+test.name);
  }
  assert.ok(build.packageTests.length && build.packageTests.every(n=>typeof n==='string' && n.trim()));
  assert.ok(build.packageTests.some(n=>tags(n).includes('O12') && /rollback/i.test(n)),'Missing package recovery test');
  for (const id of ['O08','O11','N04','A06']) {
    assert.ok(build.packageTests.some(n=>tags(n).includes(id)),'Missing package exercise '+id);
  }
  for (const name of build.packageTests) record(tags(name),'build.json',name);
  const metrics = [];
  const trials = build.trials;
  assert.ok(Number.isInteger(trials) && trials >= 1 && trials <= 100);
  function summarize(run, label, large) {
    assert.equal(run.samples.length,2*trials,label);
    for (const mode of ['cold','warm']) {
      const rows = run.samples.filter(r=>r.mode===mode);
      assert.equal(rows.length,trials,'Incomplete timing series · '+label);
      function p95(key) {
        const values = rows.map(r=>r[key]).sort((a,b)=>a-b);
        assert.ok(values.every(n=>Number.isFinite(n) && n>=0),'Missing '+key+' · '+label);
        return values[Math.ceil(0.95*values.length)-1];
      }
      const ms = [p95('openMs'),p95('searchMs'),p95(large?'drawerMs':'detailMs')];
      const result = {label,mode,ms,withinTarget:ms[0]<=2000 && ms[1]<=200 && ms[2]<=200};
      if (large) {
        assert.ok(rows.every(r=>r.exportBytes>0 && (!run.full || r.sourceExportBytes>0)),'Empty scale export');
        result.exportMs = p95('exportMs');
        result.peakSampledHeap = Math.max(...rows.map(r=>r.maxSampledHeapBytes));
        assert.ok(result.peakSampledHeap>0,'No sampled heap measurement');
      }
      metrics.push(result);
    }
  }
  assert.deepEqual(browsers.map(r=>r.name).sort(),['chromium','firefox','webkit']);
  for (const run of browsers) {
    assert.ok(run.candidate && run.routeChecks===6 && run.copyReopen && run.decisionRoundTrip,'Missing offline workflow');
    assert.deepEqual(run.accessibility,[]);
    assert.deepEqual(run.overflow,[]);
    summarize(run,run.name,false);
    record(['X01','X03','A04','A05','A06'],'browsers.jsonl',run.name+' · scoped search, drawer return, both decisions, regeneration, expiry and removal');
    record(['N05','O05','O11'],'browsers.jsonl',run.name+' · keyboard navigation, manual copy, six views, axe, file reopening');
  }
  assert.equal(checkout.length,2);
  assert.equal(installed.length,2);
  for (const full of [false,true]) {
    const original = checkout.find(r=>r.full===full);
    const packaged = installed.find(r=>r.full===full);
    const kind = full ? 'full' : 'standard';
    assert.match(original.sha256,/^[a-f0-9]{64}$/i);
    assert.equal(original.sha256,packaged.sha256,'Packaged fixture changed');
    assert.ok(original.bytes.html>0);
    assert.match(original.htmlSHA256,/^[a-f0-9]{64}$/i);
    assert.equal(original.htmlSHA256,packaged.htmlSHA256,'Packaged HTML differs from checkout');
    assert.deepEqual(original.bytes,packaged.bytes,'Packaged output sizes changed');
    for (const [file,run] of [['checkout',original],['installed',packaged]]) {
      summarize(run,file+' · '+kind,true);
      record(['O11','O01','X02'],file+'.jsonl',kind+' · bounded rendering and all findings exported'+(full?' with 100,000 source records':''));
    }
  }
  return {checks,metrics};
}

export function reconcile(plan, log, checks) {
  const table = text => text.split(/\r?\n/).filter(line=>/^\| [A-Z]\d{2} \| P\d+ \|/.test(line))
    .map(line=>line.split('|').slice(1,-1).map(cell=>cell.trim()));
  const planned = table(plan);
  const rows = table(log);
  assert.ok(planned.length>=61);
  assert.equal(new Set(planned.map(r=>r[0])).size,planned.length);
  assert.equal(new Set(rows.map(r=>r[0])).size,planned.length);
  assert.equal(rows.length,planned.length);
  return planned.map(([id,phase,workflow,expectation,fixtures])=>{
    const row = rows.find(r=>r[0]===id);
    assert.ok(row && row[1]===phase && row[2]===fixtures && row[5],'Qualification mapping differs for '+id);
    const evidence = checks.get(id);
    assert.ok(evidence?.length,'No successful check recorded for '+id);
    return {id,phase,workflow,expectation,fixtures,evidence,review:row[5]};
  });
}

function main(folder) {
  const read = file => fs.readFileSync(path.join(folder,file),'utf8');
  const series = file => read(file).split(/\r?\n/).filter(line=>line.startsWith('{')).map(line=>JSON.parse(line));
  const build = JSON.parse(read('build.json'));
  const {checks,metrics} = collectEvidence({
    tap:read('javascript.tap'),powershell:JSON.parse(read('powershell.json')),build,
    browsers:series('browsers.jsonl'),checkout:series('checkout.jsonl'),installed:series('installed.jsonl')
  });
  const doc = name => fs.readFileSync(new URL('../docs/'+name,import.meta.url),'utf8');
  const cases = reconcile(doc('plans/report-redesign-parity.md'),doc('dev/REPORT-QUALIFICATION.md'),checks);
  const status = build.trials<20 ? 'Smoke run' : 'Automated checks';
  const output = [
    '# Report qualification','',status+' · '+build.revision+(build.dirty?' with local changes':''),'',
    cases.length+' cases have supporting checks. Each result applies only to the named tests. Fixtures are the planned scope. Follow the manual review column for remaining verification. This record cannot authorize a release or a change of default.',
    '', '[Packaged sample]('+encodeURI(build.sample)+') · [Build details](build.json) · [Release output](release.log) · [Package output](package.log)',
    '', '## Performance','',
    'Each row reports p95 in milliseconds over '+build.trials+' trials. The last column shows the largest sampled JavaScript heap. The target is 2,000 ms to open and 200 ms for search and opening a finding. Full scale trials use synthetic source records and omit binary attachments. See the raw logs for payload sizes, generation time and individual trials.',
    '', '| Scenario | Open | Search | Drawer | Export | Heap (MiB) |','|---|---:|---:|---:|---:|---:|',
    ...metrics.map(m=>'| '+[m.label+' · '+m.mode+(m.withinTarget?'':' · investigate'),...m.ms,m.exportMs??'—',m.peakSampledHeap?(m.peakSampledHeap/1048576).toFixed(1):'—'].join(' | ')+' |'),
    '', '## Results','', '| Case | Planned fixtures | Passed checks | Further review |','|---|---|---|---|',
    ...cases.map(c=>'| '+[c.phase+' · '+c.id,c.fixtures,c.evidence.map(t=>'['+t.name.replace(/[[\]|<>]/g,' ')+']('+t.source+')').join('<br>'),c.review].join(' | ')+' |')
  ];
  fs.writeFileSync(path.join(folder,'Qualification.json'),JSON.stringify({build,metrics,cases},null,2)+'\n');
  fs.writeFileSync(path.join(folder,'Qualification.md'),output.join('\n')+'\n');
  if (build.trials>=20 && metrics.some(m=>!m.withinTarget)) throw Error('Review timing targets in Qualification.md');
}

if (process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href) main(process.argv[2]);
