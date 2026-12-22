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
import {decisionJourney} from './decisions.mjs';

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

async function checkDensity(page, name) {
  const selector = {
    Briefing:'.brief-lead', Actions:'.plan-group', Findings:'.ex-results tbody tr',
    Changes:'.changes-page', Compliance:'.cmp', Details:'.tenant-card .assess-fields > div',
  }[name];
  const heights = {};
  for (const density of ['comfort','compact']) {
    await page.getByRole('button',{name:'Appearance and preferences'}).click();
    await page.getByRole('combobox',{name:'Density'}).selectOption(density);
    await page.keyboard.press('Escape');
    await page.locator('dialog').waitFor({state:'hidden'});
    heights[density] = (await page.locator(selector).first().boundingBox()).height;
  }
  assert.ok(heights.comfort > heights.compact, name + ' needs a visible change in density');
}

// Larger text used to squeeze the header until labels split mid-word ("Briefin g").
async function checkHeaderText(page) {
  const setScale = async scale => {
    await page.getByRole('button',{name:'Appearance and preferences'}).click();
    await page.getByRole('combobox',{name:'Text size'}).selectOption(scale);
    await page.keyboard.press('Escape');
    await page.locator('dialog').waitFor({state:'hidden'});
  };
  for (const scale of ['large','xlarge']) {
    await setScale(scale);
    for (const width of [320,390,860,1100,1360,1440,1560,1720,1860,2200]) {
      await page.setViewportSize({...viewport,width});
      const problems = await page.evaluate(async () => {
        await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
        const doc = document.documentElement;
        const found = doc.scrollWidth > doc.clientWidth + 1 ? ['page overflow'] : [];
        // Clones fill the header with every tab a complete report can show.
        const nav = document.querySelector('.nav-layout nav');
        const extra = ['Conditional Access','SharePoint','Inventory'].map(text => {
          const link = nav.querySelector('a:not([aria-current])').cloneNode();
          link.textContent = text;
          nav.append(link);
          return link;
        });
        const walker = document.createTreeWalker(document.querySelector('.nav-layout'),NodeFilter.SHOW_TEXT);
        for (let node; (node = walker.nextNode());) for (const word of node.data.matchAll(/\S+/g)) {
          const range = document.createRange();
          range.setStart(node,word.index);
          range.setEnd(node,word.index + word[0].length);
          if (new Set([...range.getClientRects()].map(rect => Math.round(rect.top))).size > 1) found.push(word[0]);
        }
        extra.forEach(link => link.remove());
        return found;
      });
      assert.deepEqual(problems,[],`Header at ${scale} text, ${width}px wide`);
    }
  }
  await setScale('normal');
  await page.setViewportSize(viewport);
}

// The header measures its content, so every width needs all parts inside the row, and a wide
// window with a long company name and all nine tabs still needs only one.
async function checkHeaderFit(page) {
  await page.evaluate(() => {
    const row = document.querySelector('.nav-layout');
    const name = row.querySelector('.brand strong');
    name.dataset.original = name.textContent;
    name.className = 'company-name';
    name.textContent = 'NORTHWIND TRADERS FOUNDATION';
    for (const text of ['SharePoint','Inventory','Conditional Access']) {
      const link = row.querySelector('nav a:not([aria-current])').cloneNode();
      link.textContent = text;
      link.dataset.extra = '';
      row.querySelector('nav').append(link);
    }
  });
  for (const width of [390,860,1100,1360,1500,1700,2200]) {
    await page.setViewportSize({...viewport,width});
    const {overflow, rows} = await page.evaluate(async () => {
      await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
      const row = document.querySelector('.nav-layout');
      const top = el => el.getBoundingClientRect().top;
      return {overflow: row.scrollWidth > row.clientWidth + 1,
        rows: top(row.querySelector('nav')) >= row.querySelector('.brand').getBoundingClientRect().bottom ? 2 : 1};
    });
    assert.equal(overflow,false,`Header overflows at ${width}px`);
    if (width >= 1500) assert.equal(rows,1,`Header needs one row at ${width}px`);
  }
  await page.evaluate(() => {
    document.querySelectorAll('.nav-layout [data-extra]').forEach(link => link.remove());
    const name = document.querySelector('.brand strong');
    name.className = '';
    name.textContent = name.dataset.original;
    delete name.dataset.original;
  });
  await page.setViewportSize(viewport);
}

// Findings fit a wide window, where the page scrolls. In a narrower one the table scrolls sideways
// in an area of its own, which used to leave the column headers behind.
async function checkStickyHeader(page) {
  for (const [width,wide] of [[1440,false],[900,true]]) {
    await page.setViewportSize({width,height:420});
    const seen = await page.evaluate(async () => {
      const frame = () => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
      await frame();
      const area = document.querySelector('.ex-results');
      const header = area.querySelector('thead th');
      const tops = [];
      for (const depth of [.3,.6,1]) {
        area.scrollTop = area.scrollHeight * depth;
        const box = area.getBoundingClientRect();
        window.scrollTo(0,window.scrollY + box.top + box.height * depth * .5);
        await frame();
        tops.push(Math.round(header.getBoundingClientRect().top));
      }
      window.scrollTo(0,0);
      area.scrollTop = 0;
      return {tops,wide:area.hasAttribute('data-wide'),hidden:area.scrollHeight - area.clientHeight};
    });
    assert.equal(seen.wide,wide,`Scroll area at ${width}px`);
    if (!wide) assert.ok(seen.hidden <= 1,'The page, not the table, scrolls when the columns fit');
    assert.ok(seen.tops.every(top => Math.abs(top) <= 1),`Column headers leave the window at ${width}px: ${seen.tops}`);
  }
  await page.setViewportSize(viewport);
}

async function inspectCandidate(page, result) {
  await checkHeaderText(page);
  // Header labels stay on one line. Export text must wrap and never need a sideways scroll.
  await page.locator('.shell-tools > .primary').click();
  assert.equal(await page.locator('.delivery').evaluate(node => getComputedStyle(node).whiteSpace),'normal','Export dialog text wraps');
  for (const width of [320,390,860]) {
    await page.setViewportSize({...viewport,width});
    assert.ok(await page.locator('.shell-dialog').evaluate(node => node.scrollWidth <= node.clientWidth),`Export dialog overflows at ${width}px`);
  }
  await page.setViewportSize(viewport);
  await page.keyboard.press('Escape');
  await page.locator('dialog').waitFor({state:'hidden'});
  await checkHeaderFit(page);
  const navigation = page.getByRole('navigation', {name:'Report navigation'});
  for (const name of ['Findings','Changes','Details','Compliance','Actions','Briefing']) {
    const link = navigation.getByRole('link',{name,exact:true});
    await link.focus();
    await page.keyboard.press('Enter');
    await page.waitForFunction(el => el.getAttribute('aria-current') === 'page', await link.elementHandle());
    await checkDensity(page, name);
    if (name === 'Findings') await checkStickyHeader(page);
    if (name === 'Briefing') {
      await page.setViewportSize({width:390,height:640});
      const briefing = page.url();
      const total = page.locator('.brief-ring');
      const list = page.locator('#brief-work-list');
      await total.press('Enter');
      await visible(list.locator('.brief-evidence button').first());
      await page.waitForFunction(el => el.getBoundingClientRect().top < 70,await list.elementHandle());
      assert.equal(page.url(),briefing);
      assert.ok(await list.locator('h2').evaluate(el => el === document.activeElement));
      assert.equal(await list.locator('.brief-evidence button').count(),Number(await total.locator('strong').innerText()));
      await list.getByRole('button',{name:'Close all open checks'}).press('Enter');
      await list.waitFor({state:'hidden'});
      assert.ok(await total.evaluate(el => el === document.activeElement));
      await page.locator('.brief-story .primary').press('Enter');
      const priority = page.locator('.brief-risk').first();
      await visible(priority.locator('details[open] .brief-evidence button').first());
      await page.waitForFunction(el => el.getBoundingClientRect().top < 100,await priority.elementHandle());
      assert.equal(page.url(),briefing);
      assert.ok(await priority.locator('summary.brief-priority').evaluate(el => el === document.activeElement));
      await page.locator('[aria-controls=brief-critical-list]').press('Enter');
      const check = page.locator('#brief-critical-list button').first();
      await check.press('Enter');
      await visible(page.getByRole('dialog').getByRole('button',{name:'Finding',pressed:true}));
      await page.keyboard.press('Escape');
      await page.getByRole('dialog').waitFor({state:'hidden'});
      assert.equal(await link.getAttribute('aria-current'),'page');
      assert.ok(await check.evaluate(el => el === document.activeElement),'Return focus to the open critical list');
      const status = page.locator('.brief-legend button:enabled').first();
      await status.press('Enter');
      await visible(list.locator('.brief-evidence button').first());
      assert.equal(await list.locator('.brief-evidence button').count(),Number(await status.locator('strong').innerText()));
      await status.press('Enter');
      await list.waitFor({state:'hidden'});
      assert.ok(await status.evaluate(el => el === document.activeElement),'The open count closes its list and keeps focus');
      assert.equal(page.url(),briefing);
      await page.getByRole('button',{name:'Scope and scores'}).click();
      await visible(page.locator('#scoring'));
      await page.setViewportSize({width:320,height:640});
      assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=document.documentElement.clientWidth+1),
        'Framework selector should fit a narrow phone screen');
      await link.click();
      await visible(total);
    }
    for (const width of [320,390,640,1280]) {
      await page.setViewportSize({...viewport,width});
      const extra = await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() =>
        requestAnimationFrame(() => resolve(document.documentElement.scrollWidth-document.documentElement.clientWidth)))));
      if (extra > 1) result.overflow.push({name,width,extra});
      if (name === 'Details') {
        const cards = await page.locator('.tenant-card').evaluateAll(items => items.map(item => item.getBoundingClientRect()));
        assert.equal(cards.length,4);
        if (width === 1280) {
          assert.equal(cards[0].top,cards[1].top);
          assert.equal(cards[2].top,cards[3].top);
          assert.ok(cards[2].top >= cards[0].bottom && cards[3].left >= cards[2].right);
        } else {
          assert.ok(cards.slice(1).every((card,i) => card.top >= cards[i].bottom));
        }
      }
    }
    const violations = await page.evaluate(async () => (await window.axe.run(document, {
      runOnly: {type:'tag',values:['wcag2a','wcag2aa','wcag21a','wcag21aa','wcag22aa']}
    })).violations.map(v => ({id:v.id,impact:v.impact,count:v.nodes.length})));
    result.accessibility.push(...violations.map(v => ({name,...v})));
  }
  result.routeChecks = 6;
}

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
      getComputedStyle(document.documentElement).backgroundColor), 'rgb(12, 22, 39)');
    await inspectCandidate(page, result);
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

async function roundTrip(page, result, allowed) {
  const button = name => page.getByRole('button',{name,exact:true});
  const temp = path.join(tmp, result.name);
  fs.mkdirSync(temp);
  const download = async name => {
    await button('Export').click();
    const event = page.waitForEvent('download');
    await button(name).click();
    const file = await event;
    const output = path.join(temp, name.replace(/[^a-z]+/gi,'-') + '.html');
    await file.saveAs(output);
    return output;
  };
  await page.goto(url + '#evidence/ENTRA-ENTAPP-010.1');
  await visible(page.locator('.grant-set').first());
  assert.equal(await page.locator('.grant-set code').count(), 8);
  await button('Copy ticket').click();
  const fallback = page.getByRole('textbox',{name:'Text to copy'});
  await visible(fallback);
  assert.match(await fallback.inputValue(),/ENTRA-ENTAPP-010.1/);
  assert.ok(await fallback.evaluate(el => el.readOnly && document.activeElement === el));
  await page.keyboard.press('Escape');
  await fallback.waitFor({state:'hidden'});
  await button('By app').click();
  assert.equal(await page.locator('.grant-set code').count(), 12);
  await button('Plan or record decision').click();
  await page.locator('input[name=owner]').fill('Example reviewer');
  await page.locator('textarea[name=notes]').fill('</script><script>throw Error("unsafe-note")</script>');
  await page.locator('select[name=lane]').selectOption('now');
  await button('Save plan').click();
  const working = await download('Save working copy');
  const source = fs.readFileSync(working,'utf8');
  assert.ok(!source.includes('<script>throw Error("unsafe-note")'));
  const target = pathToFileURL(working).href;
  allowed.add(target);
  await page.goto(target + '#check/ENTRA-ENTAPP-010.1');
  await visible(page.locator('dialog .ex-detail > .ex-pairs'));
  assert.match(await page.locator('dialog').innerText(),/Example reviewer/);
  await page.keyboard.press('Escape');
  await page.locator('dialog').waitFor({state:'hidden'});
  const finalized = await download('HTML · Full report to share');
  assert.doesNotMatch(fs.readFileSync(finalized,'utf8'),/unsafe-note|Example reviewer/);
  const dest = pathToFileURL(finalized).href;
  allowed.add(dest);
  await page.goto(dest);
  await visible(page.locator('.copy-label'));
  const state = await page.evaluate(() => window.REPORT_OVERRIDES);
  assert.equal(state.copyKind,'finalized');
  assert.ok(Object.values(state.roadmapOverrides).includes('now'));
  const brief = await download('HTML · Executive summary');
  assert.doesNotMatch(fs.readFileSync(brief,'utf8'),/script|unsafe-note|Example reviewer|example\.test|REPORT_DATA|href/i);
  result.copyReopen = true;
}

async function exercise(browser, result, trial, checks) {
  const context = await browser.newContext({
    viewport, offline: true, reducedMotion: 'reduce', colorScheme: 'dark', serviceWorkers: 'block',
  });
  const unexpected = [];
  const allowed = new Set([url]);
  context.on('request', req => {
    const u = new URL(req.url());
    if (!['data:', 'blob:', 'about:'].includes(u.protocol) && !allowed.has(u.href.split('#')[0]))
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
    if (trial === 1) {
      await inspect(page, result);
      if (values.candidate) {
        await roundTrip(page, result, allowed);
        await decisionJourney(page, url, path.join(tmp,result.name), checks);
        result.decisionRoundTrip = true;
      }
    }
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
  const checks = values.candidate && fs.readFileSync(path.join(folder, 'checks.csv'));
  fs.renameSync(path.join(folder, 'unreviewed.html'), moved);
  fs.rmSync(folder, {recursive: true});
  for (const name of names) {
    const result = {name, candidate: values.candidate, generationMs, bytes: fs.statSync(moved).size,
      samples: [], overflow: [], accessibility: []};
    const browser = await engines[name].launch();
    try {
      for (let i = 1; i <= trials; i++) await exercise(browser, result, i, checks);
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
