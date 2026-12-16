// Framework group extractors (#751, #1098): control-lookup maps opaque IDs
// (DISA STIG V-numbers) to the group the framework JSON declares.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import {spawnSync} from 'node:child_process';

const assets = 'src/M365-Assess/assets/';
const fixtureRun = spawnSync('pwsh', ['-NoProfile', '-File', 'tests/JavaScript/report-fixture.ps1'], {encoding: 'utf8'});
assert.equal(fixtureRun.status, 0, fixtureRun.stderr || String(fixtureRun.error));
const fixture = JSON.parse(fixtureRun.stdout);
const bundle = fs.readFileSync(assets + 'report-app.js', 'utf8');

const context = vm.createContext({window: {REPORT_DATA: structuredClone(fixture)},
  React: {createContext: () => ({}), createElement: () => ({})}, ReactDOM: {createRoot: () => ({render() {}})},
  document: {getElementById: () => ({})}, Date});
vm.runInContext(bundle, context);
const extractors = vm.runInContext('GROUP_EXTRACTORS', context);

test('control-lookup returns the group declared for a controlId', () => {
  const meta = {controlGroups: {'V-270233': 'CAT I', 'V-270208': 'CAT II'}};
  assert.equal(extractors['control-lookup']('V-270233', meta), 'CAT I');
  assert.equal(extractors['control-lookup']('V-270208', meta), 'CAT II');
});

test('control-lookup returns null for an unknown controlId or a missing map', () => {
  assert.equal(extractors['control-lookup']('V-999999', {controlGroups: {}}), null);
  assert.equal(extractors['control-lookup']('V-270233', {}), null);
});

test('prefix extractors ignore the framework argument', () => {
  assert.equal(extractors['section-prefix']('5.2.2.1', {controlGroups: {}}), '5');
});
