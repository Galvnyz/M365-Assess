import test from 'node:test';
import assert from 'node:assert/strict';
import {candidate, fixture} from './parity/candidate.mjs';

test('Briefing names the sections with gaps and links to the collection details', async t => {
  const data = fixture();
  data.collection.collectors.push({Collector:'Mailbox Summary',Status:'Skipped'},
    {Collector:'DLP Policies',Status:'Failed',Error:'PRIVATE-ERROR'});
  const {get,wait,button} = await candidate(t,data);
  const note = get('.coverage-glance');
  assert.match(note.textContent,/1 of 4 data sources collected in full/);
  assert.match(note.textContent,/Partly collected/);
  assert.doesNotMatch(note.textContent,/PRIVATE-|Mailbox Summary|DLP Policies/);
  assert.match(get('.brief-strip').textContent,/50%.*40%/);
  button('View collection details').click();
  await wait(() => get('[aria-label="Find a data source"]'));
  assert.match(get('main').textContent,/1 of 4 data sources collected in full/);
});

test('What was collected lists sections the same way on every line', async t => {
  const data = fixture();
  data.collection.collectors = [{Collector:'MFA',Section:'Identity',Status:'Complete'},
    {Collector:'Sign-ins',Section:'Identity',Status:'Failed'}, {Collector:'Mail Flow',Section:'Email',Status:'Complete'},
    {Collector:'Defender',Section:'Security',Status:'Failed'}];
  const {get} = await candidate(t,data);
  const rows = [...get('.coverage-glance dl').children].map(row =>
    [row.querySelector('dt').textContent, ...[...row.querySelector('dd').children].map(item => item.textContent)]);
  assert.deepEqual(rows.slice(0,3),[['Collected','Email'],['Partly collected','Identity 1 of 2'],['Not collected','Security']]);
});

test('Unassessed checks alone do not suggest any collectors failed', async t => {
  const data = fixture();
  data.collection = {state:'Complete', collectors:[{Collector:'Mail Flow',Status:'Complete'}]};
  const {get} = await candidate(t,data);
  assert.match(get('.coverage-glance').textContent,/Everything requested was collected · 2 checks could not be assessed/);
  assert.doesNotMatch(get('.coverage-glance').textContent,/Partly collected|Not collected/);
});

test('B01 B02 B03 — work and scores reconcile even after accepting a risk and moving the last item', async t => {
  const data = fixture();
  data.indicators = [];
  const {get,win,ReportModel,ReportBriefing} = await candidate(t,data);
  const model = ReportModel.create(data);
  const view = ReportBriefing.project(model);
  assert.equal(get('.brief-home h1').textContent,'Internal app grants');
  assert.equal(get('.brief-priority').textContent.includes('Admin MFA Method Strength'),false);
  assert.equal(view.selected.length,1);
  assert.equal(view.observed.length,4);
  assert.equal(view.readiness.length,5);
  assert.equal(view.unassessed.length,4);
  assert.match(get('.brief-scope').textContent,/1 check · 1 warning/);
  assert.equal(get('#brief-work-title').textContent,'Schedule for later');
  assert.match(get('.brief-story .primary').textContent,/Review this finding/);
  assert.equal(get('.brief-ring strong').textContent,'1');
  assert.match(get('.brief-strip').textContent,/50%.*40%/);
  assert.equal(view.quick.length,0);
  assert.equal(view.manual.length,0);
  assert.equal(view.licensed.length,1);
  const id = model.open[0].instanceId;
  const changed = ReportModel.create(data,{overrides:{roadmapOverrides:{[id]:'now'}}});
  assert.equal(ReportBriefing.project(changed).lane,'now');
  assert.deepEqual(model.totals.observed,changed.totals.observed);
  assert.equal(win.REPORT_DATA.findings[0].status,'Fail');
  assert.equal(model.totals.observed.percent,50);
  assert.equal(model.totals.readiness.percent,40);
});

test('Scope and scores shows what missing licenses hold back, only when some checks are unlicensed', async t => {
  const rates = async data => {
    const {get,doc,wait,button} = await candidate(t,data);
    button('Scope and scores').click();
    await wait(() => get('#scoring'));
    return {text:get('#scoring').textContent, wait, get,
      cards:[...doc.querySelectorAll('#scoring > .brief-stat-grid .card')]};
  };
  const data = fixture();
  data.findings.push({...data.findings.find(row => row.status === 'NotLicensed'), checkId:'TEAMS-EXTRA-001.1', setting:'Second unlicensed check'});
  const view = await rates(data);
  const card = label => view.cards.find(node => node.querySelector('span').textContent === label);
  assert.equal(card('Observed pass rate').querySelector('strong').textContent,'50%');
  assert.equal(card('Pass rate with unlicensed checks').querySelector('strong').textContent,'33%');
  assert.match(card('Pass rate with unlicensed checks').textContent,/2 of 6\..*17 points below the observed rate/);
  assert.match(view.text,/All three rates use the same passing checks/);
  card('Pass rate with unlicensed checks').click();
  await view.wait(() => /Pass rate with unlicensed checks/.test(view.get('main h1')?.textContent));
  assert.match(view.get('main').textContent,/Second unlicensed check/);

  const licensed = fixture();
  licensed.findings = licensed.findings.filter(row => row.status !== 'NotLicensed');
  const without = await rates(licensed);
  assert.doesNotMatch(without.text,/Pass rate with unlicensed checks|below the observed rate/);
  assert.match(without.text,/Both rates use the same passing checks/);
});

test('B01 — priority and chart expand the exact checks counted in the featured lane without leaving Briefing', async t => {
  const data = fixture();
  data.assessmentDecisions = null;
  const row = (checkId,status, lane = 'now') => ({checkId, setting:checkId, status, severity:'critical',lane,domain:'Identity'});
  data.findings = [
    row('CA-MFA-ADMIN-001.1','Fail'),row('ENTRA-BREAKGLASS-001.1','Warning'),
    row('CA-MFA-ALL-001.1','Review'),row('ENTRA-ENTAPP-010.1','Warning'),
    row('ENTRA-ADMIN-004.1','Fail','soon'),row('CA-PHISHRES-001.1','Fail'),row('CA-MFA-ADMIN-002.1','Pass'),
  ];
  const {get,doc,wait} = await candidate(t,data,'#briefing',{hiddenFindings:['CA-PHISHRES-001.1']});
  assert.match(get('.brief-scope').textContent,/2 checks · 1 failure · 1 warning/);
  assert.match(get('.brief-story').textContent,/View action plan \(5 open\)/);
  assert.match(get('.brief-story .primary').textContent,/Review 2 administrator access checks/);
  assert.equal(get('#brief-work-title').textContent,'Needs attention now');
  assert.equal(get('.brief-ring strong').textContent,'4');
  assert.equal(get('.brief-ring span').textContent,'Open checks');
  assert.deepEqual([...doc.querySelectorAll('.brief-legend strong')].map(el=>el.textContent),['1','2','1']);
  const review = get('.brief-story .primary');
  const first = get('.brief-risk details');
  assert.equal(review.getAttribute('aria-controls'),first.id);
  const scrolls = [];
  first.scrollIntoView = options => scrolls.push([first.open,options.block]);
  review.click();
  review.click();
  assert.deepEqual(scrolls,[[true,'start'],[true,'start']]);
  assert.equal(doc.activeElement,first.querySelector('summary'));
  assert.equal(get('nav [aria-current]').textContent,'Briefing');
  assert.equal(doc.querySelectorAll('.brief-risk details[open]').length,1);
  const checks = [...first.querySelectorAll('.brief-evidence button')];
  assert.equal(checks.length,2);
  assert.ok(checks.every((check,i) => check.textContent.includes(data.findings[i].setting)));
  const list = get('#brief-work-list');
  const total = get('.brief-ring');
  const [fail,warn,manual] = doc.querySelectorAll('.brief-legend button');
  const scrollTargets = [];
  list.scrollIntoView = () => scrollTargets.push(list.querySelector('h2').textContent);
  assert.ok(list.hidden);
  for (const [control,label,expected] of [
    [total,'All open checks',[0,1,2,3]], [fail,'Failed checks',[0]],
    [manual,'Manual reviews',[2]], [warn,'Warnings',[1,3]],
  ]) {
    control.click();
    assert.equal(list.hidden,false);
    assert.equal(scrollTargets.pop(),label + ' (' + expected.length + ') · Now');
    assert.equal(doc.activeElement,list.querySelector('h2'));
    assert.equal(control.getAttribute('aria-controls'),list.id);
    assert.equal(list.querySelector('.brief-heading button').textContent.trim(),'Close ' + label.toLowerCase());
    assert.deepEqual([...doc.querySelectorAll('.brief-counts [aria-expanded=true]')],[control]);
    const settings = [...list.querySelectorAll('.brief-evidence button')].map(el=>el.children[1].lastChild.textContent);
    assert.deepEqual(settings.sort(),expected.map(index=>data.findings[index].setting).sort());
    assert.ok(first.open);
    assert.equal(get('nav [aria-current]').textContent,'Briefing');
    assert.equal(get('.ex-results, dialog'),null);
  }
  list.querySelector('.brief-evidence button').click();
  await wait(()=>get('dialog'));
  assert.equal(get('dialog footer [role=status]').textContent,'1 of 2');
  get('dialog .dialog-close').click();
  await wait(()=>!get('dialog'));
  assert.equal(list.hidden,false);
  assert.equal(list.querySelectorAll('.brief-evidence button').length,2);
  list.querySelector('.brief-heading button').click();
  assert.equal(doc.activeElement,warn);
  assert.ok(list.hidden);
  assert.equal(get('.brief-counts [aria-expanded=true]'),null);
  assert.ok(first.open);
  for (const control of [total,fail,warn,manual]) {
    control.click();
    assert.equal(list.hidden,false);
    control.focus();
    control.click();
    assert.ok(list.hidden,'selecting the open count again closes its list');
    assert.equal(control.getAttribute('aria-expanded'),'false');
    assert.equal(doc.activeElement,control);
  }
});

test('B01 — review remains useful with a hidden priority list or no open work', async t => {
  const data = fixture();
  data.assessmentDecisions = null;
  data.findings = [data.findings[0],{...data.findings[0],checkId:'CA-MFA-ADMIN-001.1',setting:'Administrator MFA'}];
  const hidden = await candidate(t,data,'#briefing',{hiddenElements:['briefing-actions']});
  assert.equal(hidden.get('.brief-risk'),null);
  assert.equal(hidden.get('.brief-story .primary').hasAttribute('aria-controls'),false);
  const disabled = hidden.get('.brief-legend button:nth-child(2)');
  assert.ok(disabled.disabled);
  disabled.click();
  assert.ok(hidden.get('#brief-work-list').hidden);
  hidden.get('.brief-ring').click();
  assert.equal(hidden.doc.querySelectorAll('#brief-work-list .brief-evidence button').length,2);
  hidden.get('.brief-story .primary').click();
  await hidden.wait(() => hidden.get('dialog'));
  assert.equal(hidden.get('dialog footer [role=status]').textContent,'1 of 2');
  assert.equal(hidden.get('nav [aria-current]').textContent,'Briefing');
  const empty = await candidate(t,{findings:[]});
  empty.button('Review collection').click();
  await empty.wait(() => empty.get('.assess-tabs'));
  assert.equal(empty.get('.assess-tabs [aria-pressed=true]').textContent,'Collection');
});

test('Briefing separates counts, manual reviews and coverage, and links a priority to the matching plan', async t => {
  const findings = [
    ['CA-MFA-ADMIN-001.1','Fail'],['ENTRA-BREAKGLASS-001.1','Warning'],['EXTRA-001','Review'],
    ['PASS-001','Pass'],['SKIP-001','Skipped'],['LICENSE-001','NotLicensed'],['NA-001','NotApplicable'],['INFO-001','Info'],
  ].map(([checkId,status],i) => ({checkId,setting:checkId,domain:'Identity',status,severity:'high',lane:i===2?'later':'now'}));
  const {doc,get,button,wait} = await candidate(t,{findings});
  assert.deepEqual([...doc.querySelectorAll('.brief-snapshot strong')].map(el=>el.textContent),['8','33%','25%','3']);
  assert.match(get('.brief-snapshot').textContent,/1 skipped · 1 not licensed · 1 not applicable/);
  assert.doesNotMatch(get('main').textContent,/Changes since baseline/);
  assert.equal(get('.brief-ring strong').textContent,'2');
  assert.match(get('.brief-story').textContent,/3 open/);
  get('.brief-story .primary').click();
  button('Plan these checks').click();
  await wait(()=>get('.work-plan'));
  assert.match(get('.work-plan').textContent,/Priority · Administrator access/);
  assert.deepEqual([...doc.querySelectorAll('.plan-group strong')].map(el=>el.textContent).sort(),
    ['CA-MFA-ADMIN-001.1','ENTRA-BREAKGLASS-001.1']);
  button('Show full plan').click();
  await wait(()=>get('.plan-board'));
  assert.equal(doc.querySelectorAll('.plan-group').length,3);
  get('a[href="#assessment"]').click();
  await wait(()=>get('.assess'));
  button('Collection').click();
  await wait(()=>get('.coverage-detail'));
  assert.match(get('.assess').textContent,/2 unavailable checks.*1 not applicable · 3 unassessed/);
});

test('A transport-only email issue cannot imply a sender authentication problem', async t => {
  const findings = [['DNS-MTASTS-001.1','Fail'],['DNS-DMARC-001.1','Pass'],['DNS-SPF-001.1','Pass'],
    ['DNS-DKIM-001.1','Unknown']].map(([checkId,status])=>({checkId,setting:checkId,status,lane:'later',severity:'low'}));
  const {get}=await candidate(t,{findings});
  assert.equal(get('.brief-name strong').textContent,'Email transport security');
  assert.match(get('.brief-home').textContent,/MTA-STS/);
  assert.doesNotMatch(get('.brief-home').textContent,/SPF|DKIM|DMARC|spoofing|impersonat/i);
});

test('B01 S01 — the header carries no verdict and coverage leads to the counts, exclusions and unavailable checks', async t => {
  const data = fixture();
  data.reportExtras = {schemaVersion:'1.0',sources:[{sourceId:'s1',status:'Partial',availability:'Excluded'}]};
  const {get,doc,wait,button} = await candidate(t,data);
  assert.doesNotMatch(get('.report-context').textContent,/incomplete/i);
  assert.match(get('.coverage-glance').textContent,/Source notes need review/);
  assert.doesNotMatch(get('main').textContent,/stale evidence|collectors incomplete|unavailable checks/);
  assert.equal(get('.brief-notice'),null);
  assert.match(get('.brief-priorities').textContent,/Potential signs of compromise/);
  get('a[href="#explore"]').click();
  await wait(()=>get('.ex-page'));
  button('Actions').click();
  await wait(()=>get('.work-plan'));
  assert.doesNotMatch(get('main').textContent,/stale evidence/);
  get('a[href="#briefing"]').click();
  await wait(()=>get('.coverage-glance'));
  get('.coverage-glance button').click();
  await wait(()=>get('.assess-note'));
  assert.match(get('.assess').textContent,/1 of 2 data sources collected in full/);
  assert.match(get('.assess').textContent,/3 unavailable checks.*1 not collected.*1 skipped.*1 not licensed/);
  assert.match(get('.assess-note').textContent,/stale evidence/);
  button('View unavailable checks').click();
  await wait(()=>get('.ex-results'));
  assert.equal(doc.querySelectorAll('.ex-results tbody tr').length,3);
});

test('B01 S01 — coverage distinguishes complete, missing and source-only notes', async t => {
  const data = {findings:[], collection:{state:'Complete', collectors:[{Status:'Complete'}]}};
  const complete = await candidate(t,data);
  assert.match(complete.get('.coverage-glance').textContent,/Everything requested was collected/);
  const missing = await candidate(t,{findings:[]});
  assert.match(missing.get('.coverage-glance').textContent,/Collection details were not recorded/);
  const source = await candidate(t,{...data,reportExtras:{schemaVersion:'unsupported'}});
  assert.match(source.get('.coverage-glance').textContent,/Source notes need review/);
  source.get('.coverage-glance button').click();
  await source.wait(()=>source.get('.assess-note'));
  assert.match(source.get('.assess-note').textContent,/unsupported/);
});

test('B01 B07 — an empty assessment and a hunt without configuration rows never imply a pass', async t => {
  const empty = {findings:[], indicators:[], frameworks:[]};
  const {get,ReportModel,ReportBriefing} = await candidate(t,empty);
  assert.match(get('h1').textContent,/No configuration checks/);
  const state = data => ReportBriefing.hunt(ReportModel.create(data)).state;
  assert.equal(state(empty),'absent');
  assert.equal(state({...empty,indicators:[{status:'Pass'}]}),'clear');
  assert.equal(state({...empty,indicators:[{status:'Skipped'}]}),'inconclusive');
  assert.equal(state({...empty,indicators:[{status:'Pass'}],collection:{collectors:[{Section:'Compromise', Status:'Partial'}]}}),'inconclusive');
  const hunt = {...empty, indicators:fixture().indicators};
  assert.equal(state(hunt),'detected');
  const model = ReportModel.create(hunt);
  assert.equal(model.totals.observed.percent,null);
  assert.equal(model.open.length,0);
  assert.equal(model.totals.total,0);
  assert.equal(ReportBriefing.events(hunt.indicators[0]).samples.length,1);
  const panel = await candidate(t,hunt,'#compromise-indicators');
  assert.match(panel.get('main').textContent,/Showing 1 of 2\./);
  assert.match(panel.get('table').textContent,/Sample event/);
});

test('B07 — a compromise indicator reads as found, why, what to do, then a table to scan', async t => {
  const events = [
    {Time:'11/20/2026 20:47:36', Actor:'admin@example.test', Target:"application 'Payroll Sync'",
      Detail:"Added helper@example.test as owner of application 'Payroll Sync'", IpAddress:'', Activity:'Add owner to application', Result:'success'},
    {Time:'2026-12-02T08:05:00Z', Actor:'dev@example.test', Target:"application 'Expense Bot'",
      Detail:"Added themselves as owner of application 'Expense Bot'", IpAddress:'203.0.113.8', Activity:'Add owner to application', Result:'success'},
  ];
  const raw = JSON.stringify({total:2, shown:2, window:'the last 30 days',
    coverage:{scope:'audit queries', total:3, examined:3, complete:true}, events});
  const indicator = {...fixture().indicators[0], checkId:'IOC-APPOWNER-001.1', status:'Warning', setting:'Owners added to applications',
    rationale:'A new owner can add credentials to the application.', remediation:'Confirm each new owner.',
    evidence:{raw, limitations:'Standing owners added before the window are not shown.'}};
  const {get,doc} = await candidate(t,{findings:[], indicators:[indicator], frameworks:[]},'#compromise-indicators');
  const card = get('.hunt-card');
  assert.equal(get('.hunt-lead').textContent,'2 events found in the last 30 days. Examined all 3 audit queries.');
  assert.deepEqual([...card.querySelectorAll('.hunt-part h3')].map(h => h.textContent),['Why it matters','What to do','Events']);
  assert.deepEqual([...card.querySelectorAll('thead th')].map(th => th.textContent),['Time (UTC)','What happened','Done by','IP address']);
  assert.match(get('.hunt-same').textContent,/Activity: Add owner to application · Result: success/);
  const cells = [...doc.querySelectorAll('.hunt-table tbody tr')].map(tr => [...tr.cells].map(td => td.textContent));
  assert.deepEqual(cells.map(c => c[0]),['2026-12-02 08:05','2026-11-20 20:47']);
  assert.equal(cells[1][3],'—');
  assert.equal(card.querySelector('.hunt-scope').open,false);
  assert.match(get('.hunt-scope').textContent,/Standing owners/);
});

test('B07 — a compromise-only run leads the Briefing with the hunt, not empty configuration scores', async t => {
  const base = fixture().indicators[0];
  const ind = (checkId, status, severity, total) => ({...base, checkId, setting:checkId, status, severity,
    evidence:{raw:JSON.stringify({total, window:'the last 30 days', coverage:{scope:'audit queries', total:1, examined:1, complete:true}, events:[]})}});
  const data = {findings:[], frameworks:[], indicators:[
    ind('IOC-A-001.1','Warning','medium',4), ind('IOC-B-001.1','Fail','high',2), ind('IOC-C-001.1','Pass','high',0)]};
  const {get,doc,button,wait} = await candidate(t,data);
  assert.equal(get('h1').textContent,'2 of 3 checks flagged potential signs of compromise');
  assert.equal(doc.querySelector('.brief-notice'),null);
  assert.doesNotMatch(get('main').textContent,/Observed pass rate|Critical exposure/);
  assert.deepEqual([...doc.querySelectorAll('.brief-strip strong')].map(s => s.textContent),['2','1','0','30 days']);
  assert.deepEqual([...doc.querySelectorAll('.hunt-list strong')].map(s => s.textContent),['IOC-B-001.1','IOC-A-001.1']);
  assert.match(get('.hunt-list small').textContent,/High severity · 2 events/);
  button('Review all indicators').click();
  await wait(() => get('#compromise-indicators'));
});

test('B01 — the top priority opens the Briefing, before the priorities, the counts and the coverage', async t => {
  const data = fixture();
  data.indicators = [{...data.indicators[0],status:'Unknown'}];
  const {get} = await candidate(t,data);
  const order = ['.brief-lead','.brief-priorities','.brief-notice','.brief-snapshot','.coverage-glance'];
  assert.deepEqual([...get('.brief-home').querySelectorAll(order.join())].map(el => order.find(s => el.matches(s))),order);
  assert.ok(get('.brief-home > :first-child').matches('.brief-lead'));
});

test('B02 B03 B04 — custom framework order, zero peer average and secure score history survive', async t => {
  const data = fixture();
  data.headlineFrameworks = ['missing','nist-800-53','cis-m365-v6'];
  data.score = [{Percentage:0, AverageComparativeScore:0, MicrosoftScore:0, CustomerScore:0, CreatedDateTime:'2026-02-02'},
    {Percentage:1, CreatedDateTime:'2026-02-01'}];
  const {get,doc,button,wait} = await candidate(t,data,'#scoring');
  assert.equal(get('select').value,'nist-800-53');
  assert.match(get('main').textContent,/Peer average 0%/);
  assert.match(get('main').textContent,/Customer-earned 0/);
  assert.ok(get('polyline'));
  assert.equal(doc.querySelectorAll('.brief-stat-grid button').length,6);
  button('Observed pass rate').click();
  await wait(() => get('nav [aria-current]').textContent === 'Findings');
});

test('B05 B06 — shared area membership, undercoverage and curated exposures use separate scopes', async t => {
  const data = fixture();
  data.findings[3].criticalExposure = true;
  data.findings[3].severity = 'low';
  const {doc,get,ReportModel,reportViews,ReportBriefing} = await candidate(t,data,'#overview');
  const model = ReportModel.create(data);
  assert.equal(doc.querySelectorAll('.brief-stat-grid:first-of-type > section').length,7);
  assert.match(get('main').textContent,/Missing sections/);
  const areas = reportViews.areas(model);
  assert.deepEqual([...areas.find(a => a.id === 'admin').ids],[model.findings[0].instanceId]);
  assert.ok(ReportBriefing.project(model).exposure.includes(model.findings[3]));
});

// Named after its setting, "SMTP AUTH Disabled (Org-Wide)" read as if it were already off.
test('SMTP sign-in belongs to sign-in protection instead of ranking under its own setting name', async t => {
  const data = fixture();
  const row = checkId => ({checkId,setting:checkId,status:'Fail',severity:'critical',lane:'now',domain:'Exchange Online'});
  data.findings = [row('CA-MFA-ALL-001.1'),row('EXO-AUTH-002.1')];
  data.indicators = [];
  const {ReportModel,ReportBriefing} = await candidate(t,data);
  const {priorities} = ReportBriefing.project(ReportModel.create(data));
  assert.deepEqual(Array.from(priorities,group => [group.key,group.rows.length]),[['signin',2]]);
});

// Independent of source order, report mode, repeated subchecks and presentation edits.
test('B01 — group risk across workloads and explain each tie without counting reviews as measured failures', async t => {
  const data = fixture();
  data.indicators = [];
  data.assessmentDecisions = null;
  const row = (checkId,status = 'Fail',extras = {}) =>
    ({checkId,setting:checkId,status,severity:'critical',lane:'now',domain:'Identity',...extras});
  data.findings = [
    row('DEFENDER-REALTIMESCAN-001.1'), row('POWERBI-AUTH-002.1','Review'),
    row('POWERBI-AUTH-003.1','Review'), row('ENTRA-ENTAPP-010.1','Warning'),
    row('SPO-AUTH-001.1','Fail',{domain:'SharePoint'}), row('CA-SIGNINRISK-001.1'),
    row('CA-SIGNINRISK-001.2'), row('CA-MFA-ADMIN-001.1'),
    row('ENTRA-BREAKGLASS-001.1','Warning',{criticalExposure:true}),
    row('CA-MFA-ALL-001.1','Fail',{lane:'soon'}), row('ENTRA-ADMIN-003.1','Unknown'),
    row('IOC-FAKE-001.1'),
  ];
  const {doc,get,wait,ReportModel,ReportBriefing} = await candidate(t,data);
  const project = items => ReportBriefing.project(ReportModel.create({...data,findings:items}));
  for (const items of [data.findings,[...data.findings].reverse()]) {
    const view = project(items);
    assert.deepEqual(Array.from(view.priorities,g => g.key),['admin','signin','apps','["Identity","DEFENDER-REALTIMESCAN-001"]','compromise']);
    assert.deepEqual(Array.from(view.priorities,g => g.distinct),[2,2,1,1,1]);
    assert.equal(view.selected.length,9);
    assert.equal(view.critical.length,9);
    assert.equal(view.critical.at(-1).checkId,'DEFENDER-REALTIMESCAN-001.1');
    assert.deepEqual(Array.from(view.critical,r => r.instanceId),Array.from(view.priorities.slice(0,4).flatMap(g => g.ids)));
    assert.equal(new Set(view.critical.map(r => r.instanceId)).size,9);
  }
  assert.equal(get('main h1').textContent,'Protect administrator access');
  const why = doc.querySelectorAll('.brief-risk > details');
  assert.match(why[0].textContent,/critical exposure list/);
  assert.match(why[1].textContent,/2 distinct checks/);
  assert.match(why[2].textContent,/Tier 0 app permissions/);
  why[2].querySelector('summary').click();
  assert.ok(why[2].open);
  assert.equal(why[2].querySelectorAll('.brief-evidence button').length,3);
  why[2].querySelector('.brief-evidence button').click();
  await wait(() => get('dialog'));
  assert.match(get('dialog').textContent,/ENTRA-ENTAPP-010/);
  assert.equal(get('dialog [aria-pressed=true]').textContent,'Finding');
});

test('B01 — a manual review cannot inflate a tie and hidden findings cannot influence priority explanations', async t => {
  const data = fixture();
  data.indicators = [];
  data.assessmentDecisions = null;
  data.findings = ['ENTRA-CONSENT-001.1','POWERBI-AUTH-002.1','CA-MFA-ALL-001.1','ENTRA-ENTAPP-003.1']
    .map((checkId,i) => ({checkId,setting:checkId,domain:'Identity',status:['Warning','Review','Fail','Fail'][i],
      severity:'critical',lane:'now'}));
  const {ReportModel,ReportBriefing} = await candidate(t,data);
  const before = ReportModel.create(data);
  assert.equal(ReportBriefing.project(before).priorities[0].key,'apps');
  const hidden = before.findings[3].instanceId;
  const after = ReportModel.create(data,{overrides:{hiddenFindings:[hidden]}});
  const view = ReportBriefing.project(after);
  assert.equal(view.priorities[0].key,'signin');
  assert.equal(view.priorities[1].distinct,1);
  assert.equal(view.hidden,1);
  assert.ok(!view.priorities.flatMap(g=>g.ids).includes(hidden));
  assert.deepEqual(before.totals.observed,after.totals.observed);
});

test('B01 — show every open critical check in this lane in place and return from evidence', async t => {
  const data = fixture();
  data.indicators = [];
  data.assessmentDecisions = null;
  const row = (checkId,status = 'Fail',extras = {}) =>
    ({checkId,setting:checkId,status,severity:'critical',lane:'now',domain:'Identity',...extras});
  data.findings = [
    row('CA-MFA-ADMIN-001.1'),row('CA-MFA-ALL-001.1','Warning'),row('ENTRA-ENTAPP-010.1','Review'),
    row('DEFENDER-REALTIMESCAN-001.1'),row('ENTRA-ADMIN-004.1','Warning',{severity:'high'}),
    row('CA-PHISHRES-001.1'),row('CA-SIGNINRISK-001.1','Fail',{lane:'soon'}),
    row('SPO-AUTH-001.1','Unknown'),row('POWERBI-AUTH-002.1','Pass'),
  ];
  const {doc,get,wait} = await candidate(t,data,'#briefing',{hiddenFindings:['CA-PHISHRES-001.1']});
  assert.equal(doc.querySelectorAll('summary.brief-priority').length,4);
  const toggle = get('[aria-controls=brief-critical-list]');
  assert.match(toggle.textContent,/Show all 4 critical checks · Now/);
  assert.equal(get('.brief-critical .muted'),null);
  assert.equal(toggle.getAttribute('aria-expanded'),'false');
  toggle.click();
  await wait(() => get('#brief-critical-list button'));
  assert.equal(toggle.getAttribute('aria-expanded'),'true');
  const checks = [...doc.querySelectorAll('#brief-critical-list button')];
  assert.deepEqual(checks.map(b => b.children[1].lastChild.textContent).sort(),data.findings.slice(0,4).map(r=>r.setting).sort());
  checks.at(-1).click();
  await wait(() => get('dialog'));
  assert.match(get('dialog').textContent,/ENTRA-ENTAPP-010/);
  get('dialog .dialog-close').click();
  await wait(() => !get('dialog'));
  assert.equal(get('nav [aria-current]').textContent,'Briefing');
  assert.equal(get('#brief-critical-list').hidden,false);
  toggle.click();
  await wait(() => get('#brief-critical-list').hidden);
  assert.equal(get('#brief-critical-list button'),null);
});

test('B01 — keep large priorities bounded and reveal the next checks inline', async t => {
  const data = fixture();
  data.indicators = [];
  data.assessmentDecisions = null;
  data.findings = Array.from({length:35},(_,i)=>({...data.findings[0],severity:'high',checkId:'ENTRA-ADMIN-004.'+(i+1)}));
  const {doc,get,wait,button} = await candidate(t,data);
  assert.equal(get('.brief-critical'),null);
  assert.equal(doc.querySelectorAll('.brief-evidence button').length,25);
  get('.brief-risk summary').click();
  button('Show 10 more checks').click();
  await wait(() => doc.querySelectorAll('.brief-evidence button').length === 35);
  assert.equal(doc.activeElement,doc.querySelectorAll('.brief-evidence button')[25]);
  assert.equal(get('nav [aria-current]').textContent,'Briefing');
  assert.ok(get('.brief-risk details').open);
  get('.brief-ring').click();
  const list = get('#brief-work-list');
  assert.equal(list.querySelectorAll('.brief-evidence button').length,25);
  list.querySelector('.brief-evidence + button').click();
  await wait(() => list.querySelectorAll('.brief-evidence button').length === 35);
  get('.brief-legend button').click();
  assert.equal(list.querySelectorAll('.brief-evidence button').length,25);
});

test('B01 — email DNS gaps form one priority from every lane and rank by severity, never ahead of a more severe group', async t => {
  const data = fixture();
  data.indicators = [];
  data.assessmentDecisions = null;
  const row = (checkId,status,extras = {}) =>
    ({checkId,setting:checkId,status,severity:'critical',lane:'now',domain:'Identity',...extras});
  const dns = (checkId,status,setting,extras = {}) =>
    row(checkId,status,{setting,severity:'high',lane:'later',domain:'Exchange Online',...extras});
  const others = [row('CA-MFA-ADMIN-001.1','Fail'),row('ENTRA-ENTAPP-010.1','Fail'),row('FORMS-CONFIG-001.1','Fail')];
  const names = doc => [...doc.querySelectorAll('.brief-name strong')].map(el => el.textContent);
  data.findings = [...others,
    dns('DNS-SPF-001.1','Fail','SPF Records',{current:'1/2 domains -- missing: contoso.com'}),
    dns('DNS-DKIM-001.1','Fail','DKIM Signing',{lane:'soon'}),
    dns('DNS-DMARC-001.1','Fail','DMARC Records'),dns('DNS-MX-001.1','Pass','MX Records')];
  const major = await candidate(t,data,'#briefing',{hiddenFindings:['DNS-DMARC-001.1']});
  assert.deepEqual(names(major.doc),['ENTRA-ENTAPP-010.1','CA-MFA-ADMIN-001.1','FORMS-CONFIG-001.1']);
  major.button('Also found · Email authentication').click();
  await major.wait(() => names(major.doc).length === 4);
  const group = major.doc.querySelectorAll('.brief-risk')[3];
  assert.equal(group.querySelector('.brief-rank').textContent,'');
  assert.match(group.querySelector('.brief-expand').textContent,/2 checks/);
  assert.match(group.querySelector('.brief-reason').textContent,/Confirm which services send mail/);
  assert.doesNotMatch(group.textContent,/DMARC/);
  assert.equal(group.querySelector('.brief-timing').textContent,'Next / Later');
  const checks = [...group.querySelectorAll('.brief-evidence button')];
  assert.deepEqual(checks.map(b => b.children[1].childNodes[1].textContent),['DKIM Signing','SPF Records']);
  assert.match(checks[1].textContent,/missing: contoso\.com/);
  const lead = major.doc.querySelectorAll('.brief-reason')[0].textContent;
  assert.match(lead,/CA-MFA-ADMIN-001\.1/);
  assert.doesNotMatch(lead,/Email authentication/);

  // At equal severity it takes the place its rank earns, from any lane.
  data.findings = [others[0],row('FORMS-CONFIG-001.1','Review'),
    dns('DNS-DKIM-001.1','Fail','DKIM Signing',{severity:'critical'}),dns('DNS-MTASTS-001.1','Fail','MTA-STS',{severity:'critical'})];
  const equal = await candidate(t,data,'#briefing');
  assert.deepEqual(names(equal.doc),['Email authentication and delivery','CA-MFA-ADMIN-001.1','FORMS-CONFIG-001.1']);
  assert.match(equal.doc.querySelectorAll('.brief-reason')[0].textContent,/2 distinct checks/);

  data.findings = [others[0],row('FORMS-CONFIG-001.1','Fail',{severity:'medium'}),dns('DNS-SPF-002.1','Fail','SPF Enforcement')];
  const middle = await candidate(t,data,'#briefing');
  assert.equal(names(middle.doc)[1],'Email authentication');

  data.findings = [dns('DNS-DKIM-001.1','Fail','DKIM Signing'),dns('DNS-MX-001.1','Warning','MX Records',{lane:'soon'})];
  const alone = await candidate(t,data,'#briefing');
  assert.equal(alone.get('.brief-story h1').textContent,'Review how your domains send and receive email');
  assert.match(alone.get('.brief-scope').textContent,/2 checks · 1 failure · 1 warning/);
  assert.match(alone.get('.brief-story .primary').textContent,/Review 2 email authentication and delivery checks/);
});

test('B01 — phishable MFA methods form one sign-in priority that credits a passing risk policy once', async t => {
  const data = fixture();
  data.indicators = [];
  data.assessmentDecisions = null;
  const row = (checkId,status,setting = checkId,extras = {}) =>
    ({checkId,setting,status,severity:'critical',lane:'now',domain:'Identity',...extras});
  const gaps = [row('CA-PHISHRES-001.1','Fail','Phishing-Resistant MFA for Admins'),
    row('ENTRA-AUTHMETHOD-001.1','Fail','SMS Authentication'),row('ENTRA-AUTHMETHOD-001.2','Fail','Voice Call Authentication'),
    row('ENTRA-AUTHMETHOD-002.1','Pass','Email OTP Authentication'),row('ENTRA-AUTHMETHOD-004.1','Fail','System-Preferred MFA'),
    row('CA-MFA-ADMIN-001.1','Fail')];
  data.findings = [...gaps,row('CA-SIGNINRISK-001.1','Pass'),row('CA-USERRISK-001.1','Pass')];
  const {doc,get,ReportModel,ReportBriefing} = await candidate(t,data,'#briefing');
  const view = ReportBriefing.project(ReportModel.create(data));
  assert.deepEqual(Array.from(view.priorities,g => g.key),['methods','admin']);
  assert.equal(view.priorities[0].distinct,3);
  assert.equal(get('.brief-story h1').textContent,'Make sign-in resistant to phishing');
  const story = get('.brief-story').textContent;
  assert.match(story,/Your risky sign-in policy is a good layer.*phished password and code/);
  assert.match(story,/Turn off text-message and phone-call codes\. Require phishing-resistant methods/);
  assert.doesNotMatch(story,/email codes/);
  const card = doc.querySelectorAll('.brief-risk')[0];
  assert.equal(card.querySelector('.brief-name strong').textContent,'Phishing-resistant sign-in');
  assert.match(card.querySelector('.brief-reason').textContent,/relay MFA codes in real time/);
  // The verdict already credits the policy, so the first card does not repeat it.
  assert.doesNotMatch(card.querySelector('.brief-reason').textContent,/good layer/);
  assert.equal(card.querySelectorAll('.brief-evidence button').length,4);

  // No credit when the risk policy is itself open; the credit moves to the card when it is not the lead.
  data.findings = [...gaps,row('CA-SIGNINRISK-001.1','Fail'),row('CA-USERRISK-001.1','Pass')];
  const open = await candidate(t,data,'#briefing');
  assert.match(open.get('.brief-story').textContent,/Your risky user policy is a good layer/);
  data.findings = [...gaps.slice(1,3),row('ENTRA-ENTAPP-010.1','Fail'),row('ENTRA-ENTAPP-003.1','Fail'),
    row('CA-SIGNINRISK-002.1','Pass')];
  const second = await candidate(t,data,'#briefing');
  const cards = second.doc.querySelectorAll('.brief-risk');
  assert.equal(cards[1].querySelector('.brief-name strong').textContent,'Phishing-resistant sign-in');
  assert.match(cards[1].querySelector('.brief-reason').textContent,/risky sign-in policy is a good layer/);
  assert.doesNotMatch(second.get('.brief-story').textContent,/good layer/);

  // A failed block and an unverified policy cannot earn credit for risk protection.
  data.findings = [...gaps,row('CA-SIGNINRISK-002.1','Fail'),row('CA-USERRISK-001.1','Unknown')];
  const limited = await candidate(t,data,'#briefing');
  assert.doesNotMatch(limited.get('.brief-story').textContent,/good layer/);
  assert.doesNotMatch(limited.get('.brief-priorities').textContent,/good layer/);
  assert.match(limited.get('.brief-priorities').textContent,/Plan these checks/);
});

test('B01 B07 — flagged indicators rank by severity like any other priority and never claim a compromise', async t => {
  const data = fixture();
  data.assessmentDecisions = null;
  const row = (checkId,status,severity,extras = {}) =>
    ({checkId,setting:checkId,status,severity,lane:'now',domain:'Identity',...extras});
  const hit = (n,status,severity) => ({...fixture().indicators[0],checkId:'IOC-X-00'+n+'.1',setting:'Signal '+n,status,severity});
  data.findings = [row('CA-MFA-ADMIN-001.1','Fail','critical'),row('ENTRA-ENTAPP-010.1','Fail','medium')];
  data.indicators = [hit(1,'Fail','high'),hit(2,'Warning','high'),hit(3,'Pass','critical')];
  const {doc,get,button,wait,ReportModel,ReportBriefing} = await candidate(t,data);
  assert.equal(get('.brief-notice'),null);
  const view = ReportBriefing.project(ReportModel.create(data));
  assert.deepEqual(Array.from(view.priorities,g => g.key),['admin','compromise','apps']);
  // Indicators stay out of the open work counts and the critical check list.
  assert.equal(view.selected.length,2);
  assert.equal(view.critical.length,1);
  const card = doc.querySelectorAll('.brief-risk')[1];
  assert.match(card.textContent,/Potential signs of compromise.*1 strong signal · 1 to review/);
  assert.match(card.textContent,/often legitimate/);
  assert.equal(card.querySelector('.brief-timing'),null);
  assert.doesNotMatch(card.textContent,/Plan these checks/);
  button('Review indicators').click();
  await wait(() => get('#compromise-indicators'));
  assert.match(get('main').textContent,/potential sign of compromise, not proof/);

  // With nothing else open the group leads. A copy that hides indicators keeps a link.
  data.findings = [row('CA-MFA-ADMIN-001.1','Pass','critical')];
  const alone = await candidate(t,data);
  assert.equal(alone.get('.brief-story h1').textContent,'Confirm potential signs of compromise');
  assert.match(alone.get('.brief-story .primary').textContent,/Review 2 flagged checks/);
  const hidden = await candidate(t,data,'#briefing',{hiddenElements:['briefing-indicators']});
  assert.equal(hidden.get('.brief-priority'),null);
  assert.ok(hidden.button('Potential signs of compromise (2)'));
});

test('B01 — the list grows past three only for critical groups, up to five, and offers what ranked below', async t => {
  const data = fixture();
  data.assessmentDecisions = null;
  data.indicators = [{...fixture().indicators[0],severity:'medium'}];
  const {doc,get,button,wait,ReportModel,ReportBriefing} = await candidate(t,(() => {
    data.findings = project(4); return data;
  })());
  function project(critical, email = false) {
    return Array.from({length:7},(_,i) => ({checkId:'TEST-AREA'+i+'-001.1',setting:'Area '+i,status:'Fail',
      severity:i < critical ? 'critical' : 'high',lane:'now',domain:'Identity'}))
      .concat(email ? [{checkId:'DNS-SPF-001.1',setting:'SPF',status:'Fail',severity:'high',lane:'now',domain:'Email'}] : []);
  }
  const shown = (...args) => ReportBriefing.project(ReportModel.create({...data,findings:project(...args)})).priorities;
  assert.deepEqual([0,2,3,4,5,7].map(n => shown(n).length),[3,3,3,4,5,5]);
  // A high email group cannot take a place from a critical one.
  assert.deepEqual([3,4].map(n => shown(n,true).map(g => g.level).join()),['critical,critical,critical','critical,critical,critical,critical']);
  assert.equal(doc.querySelectorAll('.brief-priority').length,4);
  button('Also found · Potential signs of compromise').click();
  await wait(() => doc.querySelectorAll('.brief-priority').length === 5);
  assert.deepEqual([...doc.querySelectorAll('.brief-rank')].map(el => el.textContent),['01','02','03','04','']);
  assert.ok(get('.brief-critical'));
});

test('#1462 — an open alert of high severity is always on the Briefing, whatever its lane', async t => {
  const data = fixture();
  data.indicators = [];
  const alert = {...data.findings.find(row => row.status === 'Warning'), checkId:'DEFENDER-ALERTS-001.1', severity:'critical',
    setting:'Open Defender Alerts of High Severity', domain:'Defender', status:'Fail', lane:'now',
    current:"1 open, 1 not picked up: 'Suspected DCSync attack' (new, created 6 days ago)"};
  data.findings.push(alert);
  const {get, ReportModel, ReportBriefing} = await candidate(t,data);
  assert.match(get('.brief-home').textContent, /Open security alerts|Look into open security alerts/);
  assert.match(get('.brief-home').textContent, /Suspected DCSync attack/);
  // Someone works on it: a warning in a later lane still shows, behind the work that is due now.
  const later = structuredClone(data);
  later.findings.at(-1).status = 'Warning';
  later.findings.at(-1).lane = 'later';
  later.findings.push({...alert, checkId:'ENTRA-ADMIN-001.1', setting:'Something due now', status:'Fail', lane:'now', current:'x'});
  const view = ReportBriefing.project(ReportModel.create(later));
  assert.equal(view.lane, 'now');
  assert.ok([...view.priorities, ...view.more].some(group => group.key === 'alerts'));
  // An open medium alert joins the same story but does not claim a place on its own.
  const medium = structuredClone(data);
  Object.assign(medium.findings.at(-1), {checkId:'DEFENDER-ALERTS-002.1', status:'Pass'});
  assert.ok(!ReportBriefing.project(ReportModel.create(medium)).order.some(group => group.key === 'alerts'));
});
