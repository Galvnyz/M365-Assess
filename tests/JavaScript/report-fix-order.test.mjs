import assert from 'node:assert/strict';
import {test} from 'node:test';
import {candidate, fixture} from './parity/candidate.mjs';

// Issue #1467: the second fix comes first in the data, as it does in a real run.
function pair() {
  const data = fixture();
  data.assessmentDecisions = null;
  const base = {...data.findings[0], status:'Fail', actionable:true, severity:'high', effort:'medium', lane:'soon'};
  data.findings = [
    {...base, checkId:'ENTRA-PERUSER-001.1', setting:'Per-user MFA (Legacy)', remediation:'Do this second. Then: turn it off.',
      fixFirst:{checkId:'CA-MFA-ALL-001', setting:'MFA Required for All Users', reason:'Why.'}},
    {...base, checkId:'CA-MFA-ALL-001.1', setting:'MFA Required for All Users', remediation:'Require it.', fixFirst:null},
  ];
  return data;
}

test('#1467 — the roadmap lists the first fix first, also after someone moves it to a later lane', async t => {
  const {ReportBriefing, ReportModel} = await candidate(t, pair());
  // Arrays from the page have another prototype, so copy them before comparing.
  const order = overrides => Array.from(ReportBriefing.groups(ReportModel.create(pair(), {overrides}).open), group => group.label);
  assert.deepEqual(order({}), ['MFA Required for All Users', 'Per-user MFA (Legacy)']);
  const lanes = overrides => Array.from(ReportModel.create(pair(), {overrides}).findings, row => row.effectiveLane);
  assert.deepEqual(lanes({}), ['soon', 'soon']);
  assert.deepEqual(lanes({roadmapOverrides:{'CA-MFA-ALL-001.1':'later'}}), ['later', 'later']);
  assert.deepEqual(lanes({roadmapOverrides:{'CA-MFA-ALL-001.1':'now'}}), ['soon', 'now']);
  assert.deepEqual(lanes({roadmapOverrides:{'ENTRA-PERUSER-001.1':'now'}}), ['now', 'soon']);
});

test('#1467 — the finding links the fix that comes first', async t => {
  const {get, wait, button} = await candidate(t, pair(), '#check/ENTRA-PERUSER-001.1');
  await wait(() => get('.ex-guidance'));
  assert.match(get('.ex-guidance').textContent, /Do this second/);
  button('Open the fix that comes first: MFA Required for All Users').click();
  await wait(() => /CA-MFA-ALL-001/.test(get('.ex-drawer header').textContent));
  assert.ok(!button('Open the fix that comes first'));
});
