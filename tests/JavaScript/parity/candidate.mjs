import assert from 'node:assert/strict';
import fs from 'node:fs';
import {setTimeout as delay} from 'node:timers/promises';
import {JSDOM, VirtualConsole} from 'jsdom';

const read = name => fs.readFileSync('src/M365-Assess/assets/' + name,'utf8');
const scripts = ['report-appearance.js','react.production.min.js','react-dom.production.min.js','report-candidate.js'].map(read);
export const fixture = () => JSON.parse(fs.readFileSync('tests/Fixtures/Report/legacy-report.json','utf8'));

// Execute only the trusted, checked-in bundle and synthetic fixtures.
export async function candidate(t, data = fixture(), hash = '', overrides = null) {
  const errors = [];
  const virtualConsole = new VirtualConsole();
  virtualConsole.on('error', (...args) => errors.push(...args));
  virtualConsole.on('jsdomError', err => errors.push(err.message));
  const dom = new JSDOM('<html lang="en" data-theme="neon"><body><div id="root"></div></body></html>',{
    runScripts:'outside-only', pretendToBeVisual:true, virtualConsole, url:'https://example.test/report.html' + hash,
  });
  const win = dom.window;
  const doc = win.document;
  t.after(() => { win.close(); assert.deepEqual(errors, []); });
  const get = selector => doc.querySelector(selector);
  const wait = async probe => {
    for (let i = 0; i < 250 && !probe() && !errors.length; i++) await delay(10);
    assert.deepEqual(errors, []);
    assert.ok(probe(),String(probe));
  };
  win.REPORT_DATA = data;
  win.REPORT_OVERRIDES = overrides;
  win.matchMedia = () => ({matches:false,addEventListener(){},removeEventListener(){}});
  win.HTMLElement.prototype.scrollIntoView = () => {};
  for (const source of scripts.slice(0,-1)) win.eval(source);
  win.eval(scripts.at(-1) + '\nwindow.fixtureAPI = {ReportModel, ReportBriefing, ReportComingUp, ReportPlan, reportViews};');
  await wait(() => get('main'));
  const button = label => [...doc.querySelectorAll('button')].find(b => b.textContent.includes(label));
  return {win,doc,get,wait,button,...win.fixtureAPI};
}
