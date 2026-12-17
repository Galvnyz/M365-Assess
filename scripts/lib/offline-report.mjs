import assert from 'node:assert/strict';
import fs from 'node:fs';
import {setTimeout as delay} from 'node:timers/promises';
import {JSDOM, VirtualConsole} from 'jsdom';

// For trusted, locally generated test fixtures only. The comparison CLI never calls eval.
export async function withFixtureReport(file, check) {
  const errors = [];
  const virtualConsole = new VirtualConsole();
  virtualConsole.on('jsdomError', error => errors.push(error.message));
  virtualConsole.on('error', (...args) => errors.push(args.join(' ')));
  const dom = new JSDOM(fs.readFileSync(file, 'utf8'), {
    runScripts: 'outside-only', url: 'https://example.test', pretendToBeVisual: true,
    virtualConsole,
  });
  const w = dom.window;
  const document = w.document;
  try {
    w.addEventListener('error', event => errors.push(String(event.error)));
    w.matchMedia = () => ({matches: false, addEventListener() {}, removeEventListener() {}});
    w.IntersectionObserver = class { observe() {} disconnect() {} unobserve() {} };
    w.ResizeObserver = class { observe() {} disconnect() {} };
    w.HTMLElement.prototype.scrollIntoView = () => {};
    assert.equal(document.querySelectorAll('script[src],link[rel="stylesheet"][href]').length, 0,
      'Report must contain its own JS and CSS');
    for (const script of document.scripts) {
      if (!script.type || /javascript/.test(script.type)) w.eval(script.textContent);
    }
    async function waitFor(probe, message) {
      const deadline = Date.now() + 5000;
      while (!probe() && !errors.length && Date.now() < deadline) await delay(20);
      assert.deepEqual(errors, [], 'Generated report runtime errors');
      assert.ok(probe(), message);
    }
    await waitFor(() => document.querySelector('#root')?.childElementCount, 'React report failed to mount');
    await check({document, data: w.REPORT_DATA, waitFor});
    assert.deepEqual(errors, [], 'Generated report runtime errors');
  } finally {
    w.close();
  }
}
