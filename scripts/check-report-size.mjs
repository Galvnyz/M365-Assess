// Budget for the final HTML, not only the scripts in it (#959, #1106).
// The fixture shows what every report carries before any tenant data. The large
// synthetic tenant shows what the report adds per check. Its own limit is higher:
// each check brings about 4 KB of framework mappings and guidance, so a run of
// every check passes 3 MB with hardly any tenant data.
import {execFileSync} from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const MB = 1_000_000;
const reports = [
  {name:'Fixture, Full or Lightweight', script:'New-ReportFixture.ps1', args:['-Candidate'], file:'unreviewed.html', warn:2.5, fail:3},
  {name:'Fixture, Legacy', script:'New-ReportFixture.ps1', args:[], file:'report.html', warn:2.5, fail:3},
  {name:'Large synthetic tenant, Lightweight', script:'New-LargeReport.ps1', args:[], file:'large.html', warn:7, fail:8},
];
const tmp = fs.mkdtempSync(path.join(os.tmpdir(),'m365-size-'));
const lines = ['| Report | Size | Warns above | Fails above |','| --- | ---: | ---: | ---: |'];
try {
  for (const [i, report] of reports.entries()) {
    const folder = path.join(tmp,String(i));
    execFileSync('pwsh',['-NoProfile','-File',path.join('tests/JavaScript/parity',report.script),'-OutputDirectory',folder,...report.args],{stdio:['ignore','ignore','inherit']});
    const size = fs.statSync(path.join(folder,report.file)).size / MB;
    const text = `${report.name}: ${size.toFixed(2)} MB`;
    lines.push(`| ${report.name} | ${size.toFixed(2)} MB | ${report.warn} MB | ${report.fail} MB |`);
    if (size > report.fail) {
      console.log(`::error::${text} is over the ${report.fail} MB limit.`);
      process.exitCode = 1;
    } else if (size > report.warn) console.log(`::warning::${text} is close to the ${report.fail} MB limit.`);
    else console.log(text);
  }
} finally {
  fs.rmSync(tmp,{recursive:true,force:true});
}
if (process.env.GITHUB_STEP_SUMMARY) fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY,'### Report HTML size\n\n' + lines.join('\n') + '\n');
