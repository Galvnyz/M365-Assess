// Opens a redacted copy of the synthetic sample report and tries to get private text out of it.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {pathToFileURL} from 'node:url';
import {parseArgs} from 'node:util';
import {chromium, firefox, webkit} from 'playwright';

const {values} = parseArgs({options: {browser: {type: 'string', default: 'all'}}});
const engines = {chromium, firefox, webkit};
const names = values.browser === 'all' ? Object.keys(engines) : [values.browser];
assert.ok(names.every(name => Object.hasOwn(engines, name)), 'Choose chromium, firefox, webkit or all');

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'report redacted '));
const dataOf = html => JSON.parse(/window\.REPORT_DATA\s*=\s*(.*?);\s*<\/script>/s.exec(html)[1]);

// Addresses, IDs and domains anywhere in the original, and the names in its identity fields.
function privateText(original) {
  const found = new Set();
  const text = JSON.stringify(original);
  for (const pattern of [/[\w.+#-]+@[\w-]+(?:\.[\w-]+)+/g, /\b[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}\b/gi, /\b[\w-]+\.onmicrosoft\.com\b/g]) {
    for (const [match] of text.matchAll(pattern)) found.add(match);
  }
  found.add(original.tenant[0].OrgDisplayName).add(original.tenant[0].DefaultDomain);
  for (const role of original['admin-roles']) found.add(role.MemberDisplayName);
  // Guidance that ships with the module can hold a public ID or an example address. Compare
  // with the module's files, never with the copy: that would hide a leak.
  const shipped = fs.readdirSync('src/M365-Assess', {recursive: true}).filter(name => /\.(?:ps1|json)$/.test(name))
    .map(name => fs.readFileSync(path.join('src/M365-Assess', name), 'utf8')).join('\n').toLowerCase();
  return [...found].filter(value => value.length > 4 && !shipped.includes(value.toLowerCase()));
}

async function exercise(browser, file, secrets, withheld) {
  const context = await browser.newContext({viewport: {width: 1280, height: 850}, acceptDownloads: true, offline: true});
  const errors = [];
  const clean = (where, text) => {
    const lower = text.toLowerCase();
    const leaked = secrets.filter(value => lower.includes(value.toLowerCase()));
    assert.equal(leaked.length, 0, `${where} has ${leaked.length} private values`);
  };
  const open = async (url, view) => {
    const page = await context.newPage();
    page.on('pageerror', error => errors.push(error.message));
    page.on('request', request => { if (!/^(file|blob|data):/.test(request.url())) errors.push('Request to ' + request.url()); });
    await page.goto(url + '#' + view);
    await page.locator('main').waitFor();
    return page;
  };
  const check = async (page, where) => clean(where, await page.evaluate(() => document.documentElement.outerHTML + document.title));
  const url = pathToFileURL(file).href;
  const page = await open(url, 'briefing');
  assert.deepEqual(await page.locator('nav a').allInnerTexts(), ['Briefing', 'Findings', 'Compliance']);
  for (const view of ['briefing', 'actions', 'explore', 'compliance', 'assessment', 'conditional-access', 'inventory', 'guide']) {
    await page.goto(url + '#' + view);
    await page.locator('main h1, main h2').first().waitFor();
    assert.match(await page.locator('main .copy-label').innerText(), /left out of this copy/);
    assert.equal(await page.getByText('Contains sensitive assessment data').count(), 0);
    assert.equal(await page.getByText('No data recorded in this report').count(), 0, view + ' calls withheld data missing');
    await check(page, view);
  }

  await page.goto(url + '#explore');
  const search = page.getByRole('searchbox', {name: 'Filter findings'});
  await search.fill(secrets[0]);
  await page.getByText(/^0 of \d+ findings$/).waitFor();
  await search.fill(withheld.checkId);
  await page.locator('td[data-col=finding] .shell-link').first().click();
  const drawer = page.locator('dialog');
  for (const tab of ['Evidence', 'Mappings', 'History', 'Finding']) {
    await drawer.getByRole('button', {name: tab, exact: true}).click();
    await check(page, tab + ' of a finding');
  }
  assert.match(await drawer.innerText(), /Withheld/);
  await page.keyboard.press('Escape');
  await search.fill('');

  await page.getByRole('button', {name: 'Export', exact: true}).click();
  const saved = {};
  for (const name of ['HTML · Client summary', 'HTML · Executive summary', 'HTML · Full report to share', 'Save working copy', 'CSV · Findings', 'CSV · Action plan']) {
    const [download] = await Promise.all([page.waitForEvent('download'), page.getByRole('button', {name}).click()]);
    clean('The file name of ' + name, download.suggestedFilename());
    saved[name] = path.join(tmp, 'saved ' + Object.keys(saved).length + path.extname(download.suggestedFilename()));
    await download.saveAs(saved[name]);
    clean(name, fs.readFileSync(saved[name], 'utf8'));
  }
  // A printed document goes to the printer from a frame of its own. Take it there.
  await page.evaluate(() => {
    const append = document.body.append.bind(document.body);
    document.body.append = (...nodes) => {
      append(...nodes);
      for (const frame of nodes) if (frame.tagName === 'IFRAME') frame.contentWindow.print = () => {
        window.sentToPrinter = document.title + frame.contentDocument.documentElement.outerHTML;
        frame.remove();
      };
    };
  });
  for (const name of ['Findings', 'Full PDF report']) {
    await page.evaluate(() => { delete window.sentToPrinter; });
    await page.getByRole('button', {name: 'Print / PDF · ' + name}).click();
    const text = await page.waitForFunction(() => window.sentToPrinter).then(handle => handle.jsonValue());
    assert.ok(text.includes(withheld.checkId), name + ' has no checks');
    clean('The PDF of ' + name, text);
  }
  const reopened = await open(pathToFileURL(saved['Save working copy']).href, 'assessment');
  assert.match(await reopened.locator('main .copy-label').first().innerText(), /left out of this copy/);
  await check(reopened, 'A reopened working copy');
  assert.deepEqual(errors, []);
  await context.close();
}

try {
  const run = path.join(tmp, 'run');
  fs.cpSync('docs/sample-report', run, {recursive: true});
  const quote = value => "'" + value.replaceAll("'", "''") + "'";
  const original = path.join(tmp, 'original.html'), copy = path.join(tmp, 'Redacted – 01.html');
  execFileSync('pwsh', ['-NoProfile', '-NonInteractive', '-Command', `$ErrorActionPreference = 'Stop'
    & ./src/M365-Assess/Common/Export-AssessmentReport.ps1 -AssessmentFolder ${quote(run)} -OutputPath ${quote(original)} 3>$null 6>$null | Out-Null
    . ./src/M365-Assess/Common/Export-M365RedactedReport.ps1
    Export-M365RedactedReport -ReportPath ${quote(original)} -OutputPath ${quote(copy)} 3>$null | Out-Null`], {stdio: 'inherit'});
  const html = fs.readFileSync(copy, 'utf8');
  const secrets = privateText(dataOf(fs.readFileSync(original, 'utf8')));
  assert.ok(secrets.length > 5, 'The sample needs private values to look for');
  assert.deepEqual(secrets.filter(value => html.toLowerCase().includes(value.toLowerCase())), []);
  const withheld = dataOf(html).findings.find(row => row.current === 'Withheld');
  for (const name of names) {
    const browser = await engines[name].launch();
    try { await exercise(browser, copy, secrets, withheld); } finally { await browser.close(); }
    console.log(`${name}: no private text in the pages, search, downloads or a reopened copy (${secrets.length} values)`);
  }
} finally {
  fs.rmSync(tmp, {recursive: true, force: true});
}
