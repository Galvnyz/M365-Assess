// F11 / O11. Exercise the shipped candidate template with synthetic data only.
// Unlike report.mjs this isolates rendering from collector and workbook time.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {pathToFileURL} from 'node:url';
import {parseArgs} from 'node:util';
import {chromium} from 'playwright';

const {values} = parseArgs({options:{
  trials:{type:'string',default:'1'},
  channel:{type:'string'},
  module:{type:'string',default:'src/M365-Assess'},
}});
const trials = Number(values.trials);
assert.ok(Number.isInteger(trials) && trials >= 1 && trials <= 100, 'Use 1–100 trials');
const moduleRoot = path.resolve(values.module);
const tmp = fs.mkdtempSync(path.join(os.tmpdir(),'m365-f11-'));
const output = path.join(tmp,'Report.html');
const url = pathToFileURL(output).href;
const count = 10000;
const sourceCount = 100000;
const query = 'F11-10000';
const name = i => 'F11-' + String(i+1).padStart(5,'0') + ' synthetic check ' + '北'.repeat(i % 100 === 0 ? 100 : 1);
const bytes = data => Buffer.byteLength(JSON.stringify(data));
const digest = data => createHash('sha256').update(data).digest('hex');
const round = value => Math.round(value * 10) / 10;

function generate(full) {
  const start = performance.now();
  const data = JSON.parse(fs.readFileSync('tests/Fixtures/Report/legacy-report.json'));
  const template = data.findings;
  delete data.assessmentDecisions;
  data.indicators = [];
  data.findings = Array.from({length: count}, (_, i) => {
    const original = template[i % template.length];
    const id = 'CA-SCALE-' + String(Math.floor(i / 2) + 1).padStart(5,'0') + '.1';
    const controls = Array.from({length:8}, (_, j) => 'AC-' + ((i+j)%100+1)).join(';');
    return {...original, checkId:id, setting:name(i), decision:null,
      actionable:['Fail','Warning','Review'].includes(original.status),
      frameworks:['cis-m365-v6','nist-800-53'], fwMeta:{
        'cis-m365-v6':{controlId:'1.1;2.3',profiles:['E3-L1','E5-L1']},
        'nist-800-53':{controlId:controls,profiles:['Low','Moderate']},
      }};
  });
  const statuses = {Pass:'pass', Fail:'fail', Warning:'warn', Review:'review', Info:'info',
    Skipped:'skipped', Unknown:'unknown', NotApplicable:'notApplicable', NotLicensed:'notLicensed'};
  data.domainStats = {};
  for (const row of data.findings) {
    const stats = data.domainStats[row.domain] ??= Object.fromEntries(Object.values(statuses).map(k=>[k,0]));
    stats[statuses[row.status]]++;
  }
  data.trendOptIn = true;
  data.trendData = [12,13,14].map(day => ({label:'f11-' + day, date:'2026-01-' + day, version:'1.0',
    pass:2000,fail:1000,warn:1000,review:1000,info:1000,skipped:1000,total:count}));
  const source = {sourceId:'s1',fileName:'F11-Config.csv',section:'Synthetic',collector:'Synthetic controls',
    status:'Partial',availability:'Available',rowCount:sourceCount,headers:['CheckId','Setting','Record']};
  const records = Array.from({length:sourceCount},(_, i) => {
    const row = data.findings[i];
    return [row?.checkId || '',row?.setting || 'Inventory ' + i, String(i+1).padStart(6,'0')];
  });
  source.sha256 = digest([source.headers,...records].map(row=>row.join(',')).join('\r\n'));
  if (full) source.rows = records;
  const references = data.findings.map(({checkId,setting},index) =>
    ({kind:'findings',index,sourceId:'s1',ordinal:index+1,checkId,setting}));
  data.reportExtras = {schemaVersion:'1.0',run:{includeReportSources:full},sources:[source],references};
  data.collection = {state:'Incomplete',scope:'Synthetic load test',incompleteCollectors:1,unavailableFindings:3000,
    collectors:[{Section:source.section,Collector:source.collector,Status:source.status,Items:sourceCount,Error:'Partial fixture'}]};
  data.summary = [{Section:source.section,Items:count}];
  const payload = JSON.stringify(data).replaceAll('<','\\u003c').replaceAll('>','\\u003e').replaceAll('&','\\u0026');
  const input = path.join(tmp,'payload.json');
  fs.writeFileSync(input,payload);
  const generated = performance.now();
  const shell = [
    "$ErrorActionPreference='Stop'",
    ". (Join-Path $env:F11_MODULE 'Common/Get-ReportTemplate.ps1')",
    "$data = 'window.REPORT_DATA = ' + [IO.File]::ReadAllText($env:F11_INPUT) + ';'",
    "$html = Get-ReportTemplate -Candidate -WhiteLabel:$false -ReportDataJson $data -ReportTitle 'F11 load test'",
    "[IO.File]::WriteAllText($env:F11_OUTPUT,$html)",
    "$PSVersionTable.PSVersion.ToString()",
  ].join('\n');
  const version = execFileSync('pwsh',['-NoProfile','-Command',shell],{
    env:{...process.env,F11_MODULE:moduleRoot,F11_INPUT:input,F11_OUTPUT:output},encoding:'utf8',
  }).trim();
  const html = fs.statSync(output).size;
  return {version,fixtureMs:round(generated-start),templateMs:round(performance.now()-generated),
    sha256:digest(payload),htmlSHA256:digest(fs.readFileSync(output)),bytes:{html,payload:Buffer.byteLength(payload),findings:bytes(data.findings),
      references:bytes(references),sourceRows:full ? bytes(records) : 0}};
}

async function sample(page, mode, full) {
  const metrics = {};
  const start = performance.now();
  await page.goto(url, {waitUntil:'domcontentloaded'});
  const visible = locator => locator.waitFor({state:'visible'});
  await visible(page.getByRole('navigation',{name:'Report navigation'}));
  const paint = () => page.evaluate(()=>new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(()=>r()))));
  await paint();
  metrics.openMs = round(performance.now()-start);
  const heap = () => page.evaluate(()=>performance.memory.usedJSHeapSize);
  const observedHeap = [await heap()];
  const globalSearch = page.getByRole('searchbox',{name:'Search the report'});
  const beforeSearch = performance.now();
  await page.keyboard.press('/');
  await visible(globalSearch);
  await globalSearch.fill(query);
  await visible(page.getByRole('dialog').getByText(name(count-1),{exact:true}).first());
  metrics.searchMs = round(performance.now()-beforeSearch);
  const beforeDrawer = performance.now();
  await globalSearch.press('Enter');
  const drawer = page.getByRole('dialog',{name:/F11-10000/});
  await visible(drawer);
  metrics.drawerMs = round(performance.now()-beforeDrawer);
  observedHeap.push(await heap());
  await page.keyboard.press('Escape');
  await drawer.waitFor({state:'hidden'});
  const beforeExplore = performance.now();
  await page.getByRole('link',{name:'Explore',exact:true}).click();
  const button = page.getByRole('button',{name:'Export 10000 results',exact:true});
  await visible(button);
  metrics.exploreMs = round(performance.now()-beforeExplore);
  const rows = page.locator('.ex-results tbody tr');
  assert.equal(await rows.count(),25, 'Explore should mount one page');
  metrics.exploreNodes = await page.locator('*').count();
  assert.ok(metrics.exploreNodes < count, 'Unexpected DOM growth in Explore');
  const filter = page.getByRole('searchbox',{name:'Filter findings'});
  const beforeFilter = performance.now();
  await filter.fill(query);
  await visible(rows.filter({hasText:query}));
  assert.equal(await rows.count(),1);
  metrics.filterMs = round(performance.now()-beforeFilter);
  await filter.fill('');
  await visible(button);
  const beforeExport = performance.now();
  const [download] = await Promise.all([page.waitForEvent('download'),button.click()]);
  const csv = fs.readFileSync(await download.path(),'utf8');
  metrics.exportMs = round(performance.now()-beforeExport);
  metrics.exportBytes = Buffer.byteLength(csv);
  const lines = csv.trimEnd().split(/\r?\n/).slice(1);
  assert.equal(lines.length,count);
  // Every expected setting occurs exactly once, even when check IDs repeat.
  const settings = new Set(lines.map(line=>line.match(/"F11-(\d{5}) synthetic check /)?.[1]));
  assert.ok(!settings.has(undefined) && settings.size === count);
  for(let i=1;i<=count;i++) assert.ok(settings.has(String(i).padStart(5,'0')));
  observedHeap.push(await heap());
  if (full) {
    await page.getByRole('link',{name:'Assessment',exact:true}).click();
    const source = page.getByRole('button',{name:'Source tables',exact:true});
    await visible(source);
    {
      await source.click();
      await page.getByRole('button',{name:/F11-Config\.csv/}).first().click();
      const sourceRows = page.locator('.assess-table tbody tr');
      await visible(sourceRows.first());
      assert.equal(await sourceRows.count(),500, 'Source table should mount its first batch');
      await page.locator('.assess-source').evaluate(el => { el.scrollTop = el.scrollHeight; });
      await page.waitForFunction(() => document.querySelectorAll('.assess-source tbody tr').length >= 1000);
      assert.match(await page.locator('.assess-more').textContent(), /of 100000/);
      const beforeSource = performance.now();
      const [file] = await Promise.all([page.waitForEvent('download'),
        page.getByRole('button',{name:'Export matching rows',exact:true}).click()]);
      const outputCsv = fs.readFileSync(await file.path(),'utf8');
      metrics.sourceExportBytes = Buffer.byteLength(outputCsv);
      const records = outputCsv.trimEnd().split(/\r?\n/).slice(1);
      metrics.sourceExportMs = round(performance.now()-beforeSource);
      assert.equal(records.length,sourceCount);
      for (let i=0;i<records.length;i++) assert.ok(records[i].endsWith('"' + String(i+1).padStart(6,'0') + '"'));
      observedHeap.push(await heap());
    }
  }
  await page.emulateMedia({media:'print'});
  await paint();
  await page.emulateMedia({media:'screen'});
  metrics.maxSampledHeapBytes = Math.max(...observedHeap);
  return {mode,...metrics};
}

const browser = await chromium.launch({channel:values.channel,args:['--enable-precise-memory-info']});
try {
  for (const full of [false,true]) {
    const build = generate(full);
    const samples = [];
    for (let i=0;i<trials;i++) {
      const context = await browser.newContext({viewport:{width:1280,height:850},offline:true,
        reducedMotion:'reduce',serviceWorkers:'block'});
      const unexpected = [];
      try {
        const page = await context.newPage();
        page.on('pageerror',err=>unexpected.push(err.message));
        page.on('request',request=>{
          const u = new URL(request.url());
          if (!['data:','blob:','about:'].includes(u.protocol) && u.href.split('#')[0] !== url) unexpected.push(u.protocol);
        });
        page.setDefaultTimeout(20000);
        for (const mode of ['cold','warm']) samples.push(await sample(page,mode,full));
      } finally {
        await context.close();
      }
      assert.deepEqual(unexpected,[]);
    }
    const p95 = mode => Object.fromEntries(Object.keys(samples[0]).filter(key=>key!=='mode').map(key=>{
      const series=samples.filter(s=>s.mode===mode).map(s=>s[key]).sort((a,b)=>a-b);
      return [key,series[Math.ceil(series.length*0.95)-1]];
    }));
    console.log(JSON.stringify({fixture:'F11',full,trials,platform:os.platform(),cpu:os.cpus()[0].model,
      chromium:browser.version(),node:process.version,playwright:JSON.parse(fs.readFileSync('node_modules/playwright/package.json')).version,
      ...build,coldP95:p95('cold'),warmP95:p95('warm'),samples}));
  }
} finally {
  await browser.close();
  fs.rmSync(tmp,{recursive:true,force:true});
}
