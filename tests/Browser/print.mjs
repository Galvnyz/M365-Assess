// Prints the synthetic sample report the way a browser does and reads the PDFs back.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {pathToFileURL} from 'node:url';
import {chromium} from 'playwright';
import {getDocument} from 'pdfjs-dist/legacy/build/pdf.mjs';

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'report print '));
const paper = {preferCSSPageSize: true, format: 'Letter', printBackground: true};
const viewport = {width: 1280, height: 850};
// Line breaks and kerning put spaces in different places in a PDF.
const squash = text => String(text).replace(/\s+/g, '');

function generate(mode) {
  const file = path.join(tmp, mode + '.html');
  const script = `& './src/M365-Assess/Common/Export-AssessmentReport.ps1' -AssessmentFolder '${path.join(tmp, 'run')}' -ReportMode ${mode} -OutputPath '${file}' 3>$null 6>$null | Out-Null`;
  execFileSync('pwsh', ['-NoProfile', '-NonInteractive', '-Command', script], {stdio: 'inherit'});
  return pathToFileURL(file).href;
}

async function read(bytes) {
  const task = getDocument({data: new Uint8Array(bytes), useSystemFonts: true, verbosity: 0});
  const pdf = await task.promise;
  const pages = [];
  for (let i = 1; i <= pdf.numPages; i++) {
    const page = await pdf.getPage(i);
    const {items} = await page.getTextContent();
    const words = items.filter(item => item.str?.trim());
    pages.push({text: squash(items.map(item => item.str || '').join(' ')), words, width: page.view[2]});
  }
  await task.destroy();
  return pages;
}

// Every page needs its header, footer and something between them, inside the paper's edges.
// A cover has no header or footer.
function checkPages(name, pages, margins, {cover = false} = {}) {
  pages.forEach((page, i) => {
    const at = `${name}, page ${i + 1} of ${pages.length}`;
    let rest = page.text;
    for (const box of cover && !i ? [] : [...margins, margins.length && `Page ${i + 1} of ${pages.length}`].filter(Boolean)) {
      assert.ok(rest.includes(squash(box)), `${at} is missing "${box}"`);
      rest = rest.replace(squash(box), '');
    }
    assert.ok(rest.length > 10, `${at} is blank`);
    const cut = page.words.find(word => word.transform[4] < 0 || word.transform[4] + word.width > page.width + 1);
    assert.equal(cut?.str, undefined, `${at} has text past the edge of the paper`);
  });
  return pages.map(page => page.text).join('');
}
function includes(name, text, wanted) {
  assert.deepEqual(wanted.filter(value => !text.includes(squash(value))), [], `${name} does not print everything`);
}

try {
  fs.cpSync('docs/sample-report', path.join(tmp, 'run'), {recursive: true});
  const report = generate('Full'), legacy = generate('Legacy');
  const browser = await chromium.launch();
  try {
    const context = await browser.newContext({viewport, colorScheme: 'dark'});
    // The report prints a document from a frame and removes the frame when the browser is
    // done, which can be at once. Take the document at the moment it is sent to the printer.
    await context.addInitScript(() => {
      if (window !== top) window.print = () => { top.sentToPrinter = document.documentElement.outerHTML; };
    });
    const open = async url => {
      const page = await context.newPage();
      await page.goto(url);
      await page.locator('main').waitFor();
      return page;
    };
    const page = await open(report);
    const {names, company, date, version} = await page.evaluate(() => ({
      names: [...new Set(REPORT_DATA.findings.map(row => row.setting))],
      company: REPORT_DATA.tenant[0].OrgDisplayName,
      date: REPORT_DATA.assessedAt.slice(0, 10),
      version: REPORT_DATA.reportExtras.run.toolVersion,
    }));
    assert.ok(names.length > 50, 'The sample needs more findings than one page of the list shows');
    const facts = ['Microsoft 365 security assessment', 'Assessed ' + date];
    const margins = [company + ' · ' + facts[0], facts[1], 'M365 Assess v' + version];

    const views = await page.locator('nav a[href^="#"]').evaluateAll(links => links.map(link => link.getAttribute('href')));
    const printed = {};
    await Promise.all([...new Set([...views, '#actions', '#assessment'])].map(async view => {
      const tab = await open(report + view);
      const count = () => tab.locator('main tbody tr').count();
      const before = await count();
      const pages = await read(await tab.pdf(paper));
      printed[view] = {pages, text: checkPages(view, pages, margins)};
      assert.equal(await count(), before, `${view} does not return to its screen layout after printing`);
      await tab.close();
    }));
    const findings = Object.entries(printed).find(([, {text}]) => names.every(name => text.includes(squash(name))));
    assert.ok(findings, 'No page prints the name of every finding');
    const table = printed['#explore'];
    includes('Findings', table.text, names);
    table.pages.slice(1).forEach((sheet, i) =>
      assert.ok(sheet.text.includes('Domain') && sheet.text.includes('Severity'), `Findings page ${i + 2} has no column headers`));
    // Closed on screen, so only opening them for the printer puts their text on paper.
    includes('Briefing', printed['#briefing'].text, ['Where to start', 'How was this ranked?', 'critical checks · Now']);

    // The documents behind Export → Print / PDF.
    await page.getByRole('button', {name: 'Export', exact: true}).click();
    for (const [label, boxes, wanted, unwanted] of [
      ['Findings', margins, names, []],
      ['Executive summary', [facts[0], facts[1], margins[2]], [], [company]],
      ['Client summary', margins, ['Top priorities', 'What we found', 'Next steps', 'Assess again after the changes.'], []],
      ['Full PDF report', [margins[0], margins[2]], [...names, 'If something is not clear', 'Words used in this report'], []],
    ]) {
      await page.evaluate(() => { delete window.sentToPrinter; });
      await page.getByRole('button', {name: 'Print / PDF · ' + label}).click();
      const html = await page.waitForFunction(() => window.sentToPrinter).then(handle => handle.jsonValue());
      const tab = await context.newPage();
      await tab.setContent(html);
      const sheets = await read(await tab.pdf(paper));
      const long = label === 'Full PDF report';
      const text = checkPages(label, sheets, boxes, {cover: long});
      if (long) assert.ok(sheets.length < 1.2 * names.length, `${label} takes ${sheets.length} pages for ${names.length} checks`);
      if (label === 'Client summary') assert.ok(sheets.length <= 2, `${label} takes ${sheets.length} pages`);
      if (label === 'Executive summary') assert.equal(sheets.length, 1, `${label} takes ${sheets.length} pages`);
      includes(label, text, wanted);
      for (const value of unwanted) assert.ok(!text.includes(squash(value)), `${label} names the company`);
      await tab.close();
    }

    // A tenant with many problems fills all five places. The short documents keep their length.
    const crowded = path.join(tmp, 'crowded.html');
    const state = '<script id="report-overrides">';
    const html = fs.readFileSync(path.join(tmp, 'Full.html'), 'utf8');
    assert.equal(html.split(state).length, 2, 'The report has one place for its saved state');
    const crowd = () => {
      const {findings, collection} = REPORT_DATA;
      for (const row of findings) {
        if (row.status === 'Fail') Object.assign(row, {severity: 'critical', lane: 'now'});
        if (row.status === 'Warning') row.lane = 'soon';
      }
      REPORT_DATA.indicators = ['Inbox rules forwarding to external domains', 'Consent grants for high-impact permissions',
        'Mailbox forwarding to external addresses'].map((setting, i) => ({...findings[0], checkId: `IOC-SAMPLE-00${i + 1}.1`,
        setting, status: 'Fail', severity: 'critical', domain: 'Compromise Indicators', section: 'Compromise'}));
      collection.state = 'Incomplete';
      for (const row of collection.collectors) row.Status = 'Partial';
      REPORT_DATA.whiteLabel = true;
      REPORT_DATA.reportLogo = 'data:image/svg+xml,' + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" width="240" height="80"/>');
    };
    fs.writeFileSync(crowded, html.replace(state, () => `<script>(${crowd})()</script>\n${state}`));
    const busy = await open(pathToFileURL(crowded).href);
    await busy.getByRole('button', {name: 'Export', exact: true}).click();
    for (const [label, most, wanted] of [['Executive summary', 1, ['Potential signs of compromise']],
      ['Client summary', 2, ['Start with the 5 priorities below.', 'Confirm potential signs of compromise', 'Look into the flagged activity.']]]) {
      await busy.evaluate(() => { delete window.sentToPrinter; });
      await busy.getByRole('button', {name: 'Print / PDF · ' + label}).click();
      const tab = await context.newPage();
      await tab.setContent(await busy.waitForFunction(() => window.sentToPrinter).then(handle => handle.jsonValue()));
      // The sample has one exposure. Give every priority as much text as one that has two.
      await tab.evaluate(() => {
        for (const part of document.querySelectorAll('.priorities dd:nth-of-type(odd)')) part.append(part.lastChild.cloneNode(true));
      });
      const sheets = await read(await tab.pdf(paper));
      assert.ok(sheets.length <= most, `${label} takes ${sheets.length} pages with five priorities`);
      includes(label, sheets.map(sheet => sheet.text).join(''), wanted);
      await tab.close();
    }

    const old = await open(legacy);
    await old.evaluate(() => addEventListener('beforeprint', () => { window.printMode = document.documentElement.dataset.mode; }));
    const screen = await old.evaluate(() => document.documentElement.dataset.mode);
    includes('Legacy', checkPages('Legacy', await read(await old.pdf(paper)), []), names);
    assert.equal(await old.evaluate(() => window.printMode), 'light', 'Legacy prints dark text on a dark page');
    assert.equal(await old.evaluate(() => document.documentElement.dataset.mode), screen, 'Legacy keeps the print colours');
    console.log(Object.entries(printed).map(([view, {pages}]) => `${view} ${pages.length}`).join(' · '));
  } finally {
    await browser.close();
  }
} finally {
  fs.rmSync(tmp, {recursive: true, force: true});
}
