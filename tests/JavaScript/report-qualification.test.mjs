import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {test} from 'node:test';

// A coverage index is not a passing test result. Keep planned and manual work
// visible even when more automated checks are added.
function index(file) {
  const rows = readFileSync(file,'utf8').split(/\r?\n/)
    .filter(line => /^\| [A-Z]\d{2} \| P\d+ \|/.test(line))
    .map(line => line.split('|').slice(1,-1).map(value=>value.trim()));
  const ids = rows.map(([id])=>id);
  assert.equal(new Set(ids).size,rows.length,'Repeated case ID in '+file);
  return rows;
}

test('Every planned parity case has a distinct qualification row, fixture and evidence locator', () => {
  const plan = index('docs/plans/report-redesign-parity.md');
  const evidence = index('docs/dev/REPORT-QUALIFICATION.md');
  assert.ok(plan.length >= 61,'Review any removal from the accepted scope');
  const assignments = rows => rows.map(([id,phase])=>id+' '+phase).sort();
  const expectedFixtures = new Map(plan.map(row=>[row[0],row.at(-1)]));
  assert.deepEqual(assignments(evidence),assignments(plan));
  for (const [id,,fixtures,status,locator,remaining] of evidence) {
    assert.match(fixtures,/\bF\d+/,id);
    assert.equal(fixtures,expectedFixtures.get(id),'Missing or changed fixture coverage for '+id);
    assert.ok(status && locator && remaining,id+' needs an outcome, locator and verification notes');
    assert.doesNotMatch([status,locator,remaining].join(' '),/\b(?:TODO|TBD)\b/i,id);
  }
});
