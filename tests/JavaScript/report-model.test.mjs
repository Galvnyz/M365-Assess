import assert from 'node:assert/strict';
import fs from 'node:fs';
import {test} from 'node:test';
import Ajv from 'ajv';

const source = fs.readFileSync('src/M365-Assess/assets/report/candidate/Model.jsx', 'utf8');
const ReportModel = Function(source + '\nreturn ReportModel;')();
const fixture = JSON.parse(fs.readFileSync('tests/Fixtures/Report/legacy-report.json', 'utf8'));
const schema = JSON.parse(fs.readFileSync('src/M365-Assess/schemas/report-data.schema.json', 'utf8'));
const asOf = '2026-03-01T12:00:00Z';
const model = (data, options = {}) => ReportModel.create(data, {asOf, ...options});

function linkedData() {
  const row = {checkId: 'CA-SAME-001.1', setting: 'Same policy', status: 'Warning', frameworks: []};
  const source = {sourceId: 's1', fileName: 'control.csv', availability: 'Available',
    rowCount: 6, headers: ['CheckId','Setting','CurrentValue']};
  const references = [2, 6].map((ordinal, index) => ({kind: 'findings', index,
    sourceId: source.sourceId, ordinal, checkId: row.checkId, setting: row.setting}));
  return {findings: [{...row, current: 'Z'}, {...row, current: 'A'}],
    reportExtras: {schemaVersion: '1.0', sources: [source], references}};
}

test('D01 — retain all frozen report fields without modifying the caller or dropping false, zero, null and []', () => {
  const input = structuredClone(fixture);
  input.findings[0].extension = {future: [null, false, 0, '', [], {nested: true}]};
  const result = model(input);
  assert.deepEqual(result.data, input);
  assert.deepEqual(result.findings.map(row => row.raw), input.findings);
  assert.deepEqual(result.indicators.map(row => row.raw), input.indicators);
  const row = result.findings[0];
  assert.throws(() => { row.status = 'Pass'; }, TypeError);
  assert.throws(() => { row.extension.future[5].nested = false; }, TypeError);
  assert.throws(() => { result.data.findings.pop(); }, TypeError);
  assert.throws(() => { result.byCheck(row.checkId).pop(); }, TypeError);
  input.findings[0].status = 'Review';
  assert.equal(row.raw.status, 'Fail');
  assert.equal(model(result.data, {decisions: null}).data, result.data);
});

test('D02 — sorted duplicate check IDs retain distinct instance and reverse record links', () => {
  const data = linkedData();
  const validate = new Ajv().compile(schema.properties.reportExtras);
  assert.ok(validate(data.reportExtras), JSON.stringify(validate.errors));
  const result = model(data);
  const sorted = [...result.byCheck('CA-SAME-001.1')].sort((a,b) => a.current.localeCompare(b.current));
  assert.deepEqual(sorted.map(row => row.sourceRef.ordinal), [6, 2]);
  assert.equal(sorted[0].sourceRef.fileName, 'control.csv');
  assert.equal(result.byRecord('s1', 2), sorted[1]);
  assert.equal(result.byRecord('s1', 6), sorted[0]);
  assert.equal(result.get(sorted[1].instanceId), sorted[1]);
  assert.notEqual(sorted[0].instanceId, sorted[1].instanceId);
  const edited = model(data, {overrides: {
    hiddenFindings: [sorted[1].instanceId],
    roadmapOverrides: {[sorted[0].instanceId]: 'now'},
  }});
  assert.deepEqual(edited.findings.map(row => row.effectiveLane), ['later', 'now']);
  assert.deepEqual(edited.findings.map(row => row.hidden), [true, false]);
  assert.equal(edited.open.length, 2);
  delete data.reportExtras;
  assert.equal(new Set(model(data).findings.map(f => f.instanceId)).size, 2);
});

test('D02 — invalid, stale or ambiguous links never select a convenient occurrence', () => {
  for (const invalidate of [
    e => { e.references[0].sourceId = 's2'; },
    e => { e.references[0].setting = 'Wrong setting'; },
    e => { e.references[0].checkId = 'CA-OUTDATED'; },
    e => { e.references[0].ordinal = 7; },
    e => { e.references[0].ordinal = 6; },
    e => { e.references[0].ordinal = 0; },
    e => { e.references.push(e.references[0]); },
    e => { e.sources.push(e.sources[0]); },
    e => { e.sources[0].availability = 'Unreadable'; },
    e => { e.sources[0].fileName = '../outside.csv'; },
    e => { e.schemaVersion = '9.0'; },
  ]) {
    const data = linkedData();
    invalidate(data.reportExtras);
    const result = model(data);
    assert.equal(result.findings.length, 2);
    assert.equal(result.findings[0].sourceRef, null, String(invalidate));
    assert.equal(result.byRecord('s1', 2), undefined);
    assert.ok(result.warnings.length);
  }
});

test('D03 B03 — decisions and lane overrides affect effective work while preserving both measured populations', () => {
  const original = model(fixture, {decisions: null});
  const risk = model(fixture, {decisions: {...fixture.assessmentDecisions, decisions: fixture.assessmentDecisions.decisions.slice(0, 1)}});
  const reviewed = model(fixture);
  const edited = model(fixture, {overrides: {roadmapOverrides: {'ENTRA-ENTAPP-010.1': 'soon'}, hiddenFindings: ['ENTRA-ENTAPP-010.1']}});
  assert.deepEqual(original.totals.counts, {Pass:2, Fail:1, Warning:1, Review:1, Info:1, Unknown:1, Skipped:1, NotLicensed:1, NotApplicable:1});
  assert.deepEqual([original, risk, reviewed, edited].map(m => m.totals.open), [3, 2, 1, 1]);
  assert.deepEqual(reviewed.open.map(f => f.checkId), ['ENTRA-ENTAPP-010.1']);
  assert.deepEqual(edited.totals.lanes, {now: 0, soon: 1, later: 0});
  assert.equal(edited.open[0].lane, 'later');
  assert.equal(edited.open[0].hidden, true);
  for (const result of [original, risk, reviewed, edited]) {
    assert.equal(result.totals.total, 10);
    assert.equal(result.totals.scored, 4);
    assert.equal(result.totals.unavailable, 3);
    assert.equal(result.totals.unassessed, 4);
    assert.deepEqual(result.totals.observed, {numerator:2, denominator:4, percent:50});
    assert.deepEqual(result.totals.readiness, {numerator:2, denominator:5, percent:40});
    assert.deepEqual(result.totals.withUnlicensed, {numerator:2, denominator:5, percent:40});
    assert.equal(result.indicators.length, 2);
    assert.deepEqual(ReportModel.summarize([...result.findings, ...result.indicators]), result.totals);
    for (const [domain, stats] of Object.entries(fixture.domainStats)) {
      assert.equal(result.byDomain(domain).length, stats.total);
      assert.deepEqual(result.byDomain(domain).map(f => f.raw), fixture.findings.filter(f => f.domain === domain));
    }
    for (const [status, count] of Object.entries(result.totals.counts)) assert.equal(result.byStatus(status).length, count);
  }
});

test('C01 — framework selectors count different instances once each across controls and profiles', () => {
  const data = linkedData();
  for (const row of data.findings) {
    row.frameworks = ['A', 'A'];
    row.fwMeta = {A: {controlId: '1,2', profiles: ['XL', 'L']}, B: {controlId: 'M', profiles: []}};
  }
  data.indicators = [{checkId: 'IOC-DEMO-001.1', status: 'Fail', frameworks: ['A']}];
  const result = model(data);
  assert.deepEqual(result.byFramework('A'), result.findings);
  assert.deepEqual(result.byFramework('B'), result.findings);
  assert.deepEqual(result.byFramework('C'), []);
  assert.equal(ReportModel.summarize(result.byFramework('A')).scored, 2);
});

test('A05 — re-evaluate the tenant, scope, eligibility, evidence and dates for each decision', () => {
  for (const [expected, change] of [
    ['Expired', (d, row) => { d.expiresAt = asOf; }],
    ['Future', d => { d.approvedAt = '2030-01-01T00:00:00Z'; }],
    ['Ambiguous', (d,row,data) => { data.findings.push({...row, checkId: 'ENTRA-ADMIN-004.9'}); }],
    ['Ambiguous', (d,row,data) => { data.assessmentDecisions.decisions.push({...d}); }],
    ['EvidenceChanged', (d,row) => { row.current = 'Updated'; }],
    ['Ineligible', d => { d.type = 'ManualAttestation'; }],
    ['Unmatched', d => { d.setting = d.setting.toLowerCase(); }],
    ['Ineligible', d => { d.expiresAt = 'bad'; }],
    ['Ineligible', d => { d.evidence = ' '; }],
    ['Ineligible', (d,row,data) => { data.assessmentDecisions.tenantId = '22222222-2222-2222-2222-222222222222'; }],
  ]) {
    const data = structuredClone(fixture);
    change(data.assessmentDecisions.decisions[0], data.findings[0], data);
    const result = model(data);
    assert.equal(result.decisions[0].state, expected);
    assert.equal(result.findings[0].actionable, true, String(change));
  }
  assert.equal(model(fixture, {asOf: '2099-01-01T00:00:00Z'}).totals.open, 3);
  const noTenant = {...fixture, tenant: []};
  assert.equal(model(noTenant).totals.open, 1);
  assert.equal(model(noTenant, {decisions: fixture.assessmentDecisions}).totals.open, 3);
});

test('D04 — old, empty, unknown and indicator-only inputs preserve scope without fabricated success', () => {
  const empty = model({});
  assert.equal(empty.collection.state, 'Unspecified');
  assert.equal(empty.totals.observed.percent, null);
  assert.equal(empty.totals.readiness.percent, null);
  assert.deepEqual(empty.findings, []);
  const input = {findings: [
    {checkId: 'IOC-DEMO-001', status: 'Fail'},
    {checkId: 'CA-OTHER', status: 'Unexpected', current: false}
  ], collection: {state: 'Complete', collectors: [{Status: 'Complete', Error: 'partial'}]}};
  const result = model(input);
  assert.equal(result.totals.other, 1);
  assert.equal(result.findings[0].current, false);
  assert.equal(result.totals.total, 1);
  assert.equal(result.indicators.length, 1);
  assert.equal(result.collection.state, 'Incomplete');
  assert.equal(result.collection.incompleteCollectors, 1);
  assert.ok(result.warnings.length);
  const hunt = model({indicators: fixture.indicators});
  assert.equal(hunt.totals.total, 0);
  assert.equal(hunt.totals.open, 0);
  assert.equal(hunt.totals.observed.percent, null);
});

test('#1231 — not licensed checks alone do not make collection Incomplete; Unknown or a Partial collector still do', () => {
  const collectors = [{Status: 'Complete'}, {Status: 'Complete'}];
  const licensed = model({
    findings: [{checkId: 'TEAMS-A-001', status: 'NotLicensed'}, {checkId: 'CA-B-001', status: 'Pass'}],
    collection: {state: 'Complete', collectors, unavailableFindings: 1, incompleteCollectors: 0},
  });
  assert.equal(licensed.collection.state, 'Complete');
  assert.equal(licensed.collection.unavailableFindings, 1);
  const unknown = model({
    findings: [{checkId: 'TEAMS-A-001', status: 'NotLicensed'}, {checkId: 'CA-B-001', status: 'Unknown'}],
    collection: {state: 'Complete', collectors},
  });
  assert.equal(unknown.collection.state, 'Incomplete');
  const partial = model({
    findings: [{checkId: 'TEAMS-A-001', status: 'NotLicensed'}],
    collection: {state: 'Complete', collectors: [{Status: 'Complete'}, {Status: 'Partial'}]},
  });
  assert.equal(partial.collection.state, 'Incomplete');
});

test('D04 — even a stale Complete summary cannot overrule zero-row failed, partial or skipped sources', () => {
  for (const status of ['Partial', 'Failed', 'Skipped']) {
    const result = model({
      collection: {state: 'Complete', collectors: [{Status: 'Complete'}]},
      reportExtras: {schemaVersion: '1.0', sources: [{sourceId: 's1', status, availability: 'Excluded'}], references: []},
    });
    assert.equal(result.collection.state, 'Incomplete');
    assert.equal(result.collection.incompleteCollectors, 1);
    assert.match(result.warnings.join(' '), /stale evidence/);
    assert.equal(result.totals.observed.percent, null);
  }
});

test('a run that skipped standard sections is labeled partial, whatever its report mode or collection state', () => {
  const standard = ['Tenant','Identity','Licensing','Email','Intune','Security','Collaboration','PowerBI','PowerPlatform','Hybrid'];
  const sections = names => model({findings: [], collection: {state: 'Complete',
    collectors: names.map(Section => ({Section, Status: 'Complete'}))}}).collection.sections;
  assert.equal(sections(['Collaboration','Collaboration']).label,
    'Partial assessment · Collaboration (SharePoint, Teams, Forms) only');
  assert.equal(sections(['Compromise']).label, 'Partial assessment · Compromise Indicators only');
  assert.equal(sections(standard.slice(0,6)).label, 'Partial assessment · 6 of 10 standard sections');
  assert.deepEqual([...sections(standard.slice(0,8)).missing], ['Power Platform','Hybrid']);
  assert.equal(sections(standard).label, '');
  assert.equal(sections([...standard,'SOC2']).label, '', 'opt-in sections are extra, not required');
  assert.equal(sections([]).label, '', 'no recorded sections, so no claim');
  assert.equal(sections(['Custom']).label, '', 'unrecognized names never reach the exported brief');
});
