// Only run locally generated, synthetic reports. Never evaluate caller-provided HTML.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {createRequire} from 'node:module';
import {pathToFileURL} from 'node:url';
import {parseArgs} from 'node:util';
import {chromium, firefox, webkit} from 'playwright';

const {values} = parseArgs({options: {
  browser: {type: 'string', default: 'all'},
  candidate: {type: 'boolean', default: false},
  trials: {type: 'string', default: '1'},
  strict: {type: 'boolean', default: false},
}});
const engines = {chromium, firefox, webkit};
const names = values.browser === 'all' ? Object.keys(engines) : [values.browser];
const trials = Number(values.trials);
assert.ok(names.every(n => Object.hasOwn(engines, n)), 'Choose chromium, firefox, webkit or all');
assert.ok(Number.isInteger(trials) && trials >= 1 && trials <= 100, 'Use 1–100 trials');
const axe = createRequire(import.meta.url).resolve('axe-core/axe.min.js');
const query = 'CA-FIXTURE-001.1';
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'report browser '));
const moved = path.join(tmp, 'Moved report – 01.html');
const url = pathToFileURL(moved).href;
const viewport = {width: 1280, height: 850};
const visible = locator => locator.waitFor({state: 'visible'});

async function inspect(page, result) {
  const overflow = () => page.evaluate(() =>
    document.documentElement.scrollWidth - document.documentElement.clientWidth);
  const dialog = page.getByRole('dialog');
  for (const width of [320, 390, 640, 1280]) {
    await page.setViewportSize({...viewport, width});
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
    const extra = await overflow();
    if (extra > 1) result.overflow.push({width, extra});
  }
  const script = fs.readFileSync(axe, 'utf8');
  await page.addScriptTag({content: script});
  // Record rule IDs and counts only. Avoid including example data or snippets in CI output.
  result.accessibility = await page.evaluate(async () => {
    const report = await window.axe.run(document, {runOnly: {
      type: 'tag', values: ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa']
    }});
    return report.violations.map(v => ({id: v.id, impact: v.impact, count: v.nodes.length}));
  });
  if (values.candidate) {
    await page.getByRole('button', {name: 'Appearance and preferences'}).click();
    await dialog.getByRole('combobox', {name: 'Appearance', exact: true}).selectOption('dark');
    await page.keyboard.press('Escape');
    await dialog.waitFor({state: 'hidden'});
    assert.equal(await page.evaluate(() =>
      getComputedStyle(document.documentElement).getPropertyValue('--bg').trim().toLowerCase()), '#0c1627');
  }
  if (values.strict) {
    assert.deepEqual(result.overflow, [], 'Unscoped horizontal scrolling');
    assert.deepEqual(result.accessibility, [], 'Accessibility findings require review');
  }
  await page.emulateMedia({media: 'print'});
  await visible(page.locator('#root'));
  await page.emulateMedia({media: 'screen', forcedColors: 'active'});
  await visible(page.locator('#root'));
}

async function interact(page, sample) {
  const start = performance.now();
  await page.goto(url, {waitUntil: 'domcontentloaded'});
  const candidate = await page.locator('html[data-report-candidate]').count();
  assert.equal(!!candidate, values.candidate, 'Wrong renderer selected');
  if (values.candidate) {
    await visible(page.getByRole('navigation', {name: 'Report navigation'}));
  } else {
    await visible(page.locator('.scoring-view-num').first());
    assert.equal(await page.locator('[id^="finding-row-"]').count(), 10);
  }
  sample.openMs = Math.round(performance.now() - start);
  const search = values.candidate
    ? page.getByRole('searchbox', {name: 'Search the report'})
    : page.locator('.topbar .search input');
  // React binds the global shortcut in a passive effect after the first paint.
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  await page.keyboard.press('/');
  await visible(search);
  await page.waitForFunction(el => document.activeElement === el, await search.elementHandle());
  const began = performance.now();
  await search.fill(query);
  if (values.candidate) {
    await visible(page.getByRole('dialog').getByText('Review access', {exact: true}).first());
  } else {
    await visible(page.locator('.search-counter').getByText('1/1', {exact: true}));
  }
  sample.searchMs = Math.round(performance.now() - began);
  const open = performance.now();
  if (values.candidate) {
    await search.press('Enter');
    const drawer = page.getByRole('dialog', {name: /Review access/});
    await visible(drawer);
    sample.detailMs = Math.round(performance.now() - open);
    await page.keyboard.press('Escape');
    await drawer.waitFor({state: 'hidden'});
  } else {
    await search.press('Escape');
    const row = page.locator('#finding-row-CA-FIXTURE-001-1');
    await row.click();
    const detail = page.locator('#finding-row-CA-FIXTURE-001-1 + .finding-detail');
    await visible(detail);
    sample.detailMs = Math.round(performance.now() - open);
    await detail.locator('.fdd-prov > summary').click();
    assert.match(await detail.innerText(), /Manual review/);
    await row.click();
    await detail.waitFor({state: 'hidden'});
  }
  sample.nodes = await page.locator('*').count();
}

async function exercise(browser, result, trial) {
  const context = await browser.newContext({
    viewport, offline: true, reducedMotion: 'reduce', colorScheme: 'dark', serviceWorkers: 'block',
  });
  const unexpected = [];
  context.on('request', req => {
    const u = new URL(req.url());
    if (!['data:', 'blob:', 'about:'].includes(u.protocol) && u.href.split('#')[0] !== url)
      unexpected.push(req.resourceType() + ' ' + u.protocol);
  });
  await context.route(/^https?:/, route => route.abort());
  await context.addInitScript(() => {
    Object.defineProperty(window, 'localStorage', {
      get() { throw new DOMException('Unavailable', 'SecurityError'); }
    });
    Object.defineProperty(navigator, 'clipboard', {value: undefined});
  });
  try {
    const page = await context.newPage();
    page.setDefaultTimeout(8000);
    page.on('pageerror', e => unexpected.push(e.message));
    page.on('console', msg => { if (msg.type() === 'error') unexpected.push(msg.text().slice(0, 160)); });
    page.on('websocket', () => unexpected.push('WebSocket'));
    for (const mode of ['cold', 'warm']) {
      const sample = {mode, trial};
      await interact(page, sample);
      result.samples.push(sample);
    }
    if (trial === 1) await inspect(page, result);
  } finally {
    await context.close();
    assert.deepEqual(unexpected, [], 'Unexpected asset, network or runtime error');
  }
}

try {
  const folder = path.join(tmp, 'generated');
  const generation = performance.now();
  execFileSync('pwsh', ['-NoProfile', '-File', 'tests/JavaScript/parity/New-ReportFixture.ps1',
    '-OutputDirectory', folder, ...(values.candidate ? ['-Candidate'] : [])], {stdio: 'inherit'});
  const generationMs = Math.round(performance.now() - generation);
  fs.renameSync(path.join(folder, 'unreviewed.html'), moved);
  fs.rmSync(folder, {recursive: true});
  for (const name of names) {
    const result = {name, candidate: values.candidate, generationMs, bytes: fs.statSync(moved).size,
      samples: [], overflow: [], accessibility: []};
    const browser = await engines[name].launch();
    try {
      for (let i = 1; i <= trials; i++) await exercise(browser, result, i);
      for (const mode of ['cold', 'warm']) {
        const rows = result.samples.filter(s => s.mode === mode);
        result[mode + 'P95'] = Object.fromEntries(['openMs', 'searchMs', 'detailMs'].map(metric =>
          [metric, rows.map(s => s[metric]).sort((a,b) => a - b)[Math.ceil(rows.length * .95) - 1]]));
      }
    } finally {
      console.log(JSON.stringify(result));
      await browser.close();
    }
  }
} finally {
  fs.rmSync(tmp, {recursive: true, force: true});
}
