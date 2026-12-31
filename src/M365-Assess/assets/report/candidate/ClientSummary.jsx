// The short companion to the full report: the priorities of the Briefing with what was
// found, why it matters and what to do, then the next steps. It names the company, so it is
// private. It never names an account: exposures add only their counted sentence, never the
// list of people behind it, and observed values stay in the full report.
function clientSummary({model, overrides}, doc = document.implementation.createHTMLDocument('')) {
  const {data, totals, collection} = model;
  const shown = 3;
  const list = items => items.length < 2 ? items.join('') : items.slice(0,-1).join(', ') + ' and ' + items.at(-1);
  const some = names => list(names.length > shown + 1 ? [...names.slice(0,shown), names.length - shown + ' more'] : names);
  const el = (parent, tag, text, className) => {
    const node = doc.createElement(tag);
    if (text != null) node.textContent = String(text);
    if (className) node.className = className;
    parent.append(node);
    return node;
  };
  const visible = key => !overrides?.hiddenElements?.includes(key);
  const {priorities, more, hunt, collectorGaps} = ReportBriefing.project(model,
    {showIndicators:visible('briefing-indicators'), showExposures:visible('briefing-exposures')});
  const open = model.open.filter(row => !row.hidden);
  const company = data.tenant?.[0]?.OrgDisplayName;
  const day = ReportDelivery.assessmentDay(model);
  const accent = brandColor('--brand-accent', '#08605d');

  doc.documentElement.lang = 'en';
  doc.title = 'Security assessment: priorities and next steps';
  el(doc.head,'meta').setAttribute('charset','utf-8');
  const viewport = el(doc.head,'meta');
  viewport.name = 'viewport';
  viewport.content = 'width=device-width,initial-scale=1';
  el(doc.head,'style',[printMargins(model),
    'body{font:1rem/1.5 "Segoe UI",system-ui,sans-serif;margin:auto;max-width:50rem;padding:clamp(1rem,4vw,3rem);color:#243b51;overflow-wrap:anywhere}',
    'header{border-top:5px solid ' + brandColor('--brand-accent', '#106b68') + ';padding-top:1rem} header img{display:block;max-width:15rem;max-height:3.5rem;margin-bottom:.8rem}',
    'h1,h2,h3,b{color:#142e46} h1{font-size:1.9rem;line-height:1.15;margin:.2rem 0 .4rem} h2{font-size:1.3rem;margin:1.8rem 0 .5rem} h3{font-size:1.08rem;margin:0}',
    'p{margin:.3rem 0} small,.note{font-size:.88rem;color:#425b70}',
    '.facts{display:grid;gap:1rem;grid-template-columns:repeat(auto-fit,minmax(min(100%,12rem),1fr));margin:1.2rem 0;padding:1rem;background:' + brandColor('--brand-soft', '#edf6f5') + '}',
    '.facts strong{display:block;font-size:1.65rem;line-height:1.25;color:' + accent + '} .facts small{display:block}',
    'ol{margin:0;padding:0;list-style:none} .priorities{counter-reset:n} .priorities>li{counter-increment:n;position:relative;padding:.9rem 0 .9rem 2.6rem;border-top:1px solid #c6d4da}',
    '.priorities>li::before{content:counter(n);position:absolute;left:0;font-size:1.5rem;line-height:1.2;font-weight:700;color:' + accent + '}',
    '.level{font-size:.88rem;margin:.1rem 0 .4rem} .level b{text-transform:capitalize} .critical{color:#a12d22} .high{color:#80480a}',
    'dl{margin:0;display:grid;grid-template-columns:8.5rem minmax(0,1fr);gap:.3rem .8rem} dt{font-weight:600;color:#142e46} dd{margin:0} dd p{margin:0 0 .25rem}',
    '.steps{counter-reset:s} .steps li{counter-increment:s;position:relative;padding:.3rem 0 .3rem 2.6rem} .steps li::before{content:counter(s) ".";position:absolute;left:0;font-weight:700;color:' + accent + '}',
    'footer{margin-top:1.5rem;border-top:1px solid #c6d4da;padding-top:.6rem}',
    '@media(max-width:36em){dl{grid-template-columns:1fr;gap:0} dd{margin-bottom:.4rem}}',
    // Two pages: a priority can continue on the next page, but only between its parts.
    '@media print{html{font-size:9.5pt} body{line-height:1.35;padding:0;max-width:none} h1{font-size:1.7rem} h2{margin:.9rem 0 .35rem} h2,h3,.level{break-after:avoid} dt,dd,.steps li{break-inside:avoid}',
    '.facts{margin:.6rem 0;padding:.45rem 0;border-block:1px solid #98aeb7} .priorities>li{padding-block:.45rem} .level{margin-bottom:.25rem} dl{row-gap:.2rem} .steps li{padding-block:.2rem} footer{margin-top:.7rem;padding-top:.4rem}}',
  ].join(''));

  const main = el(doc.body,'main');
  const header = el(main,'header');
  // A white label report carries its logo into the summary.
  const logo = data.whiteLabel && (data.reportLogo || data.tenantLogo);
  if (/^data:image\//.test(logo)) {
    const img = el(header,'img');
    img.src = logo;
    img.alt = '';
  }
  el(header,'small',[company, day ? 'Assessed ' + day : 'Assessment date unavailable'].filter(Boolean).join(' · '));
  el(header,'h1','Microsoft 365 security: priorities and next steps');
  el(header,'p',(totals.total ? 'This assessment ran ' + briefCheckCount(totals.total) + ' on your Microsoft 365 settings.'
    : hunt.state === 'absent' ? 'This assessment did not check configuration settings.'
      : 'This assessment looked for signs of compromise. It did not check configuration settings.') +
    (priorities.length > 1 ? ' Start with the ' + priorities.length + ' priorities below.' : ''));
  if (data.reportExtras?.run?.quickScan) el(header,'p','Quick Scan · Critical and high severity only.');
  if (collection.sections.label) el(header,'p',collection.sections.label + '.');

  const fact = (parent, label, value, text) => {
    const box = el(parent,'div',label);
    el(box,'strong',value);
    el(box,'small',text);
  };
  const reviews = open.filter(row => row.status === 'Review').length;
  if (totals.total) {
    const facts = el(main,'div',null,'facts');
    const {observed} = totals;
    const levels = ['critical','high'].map(level => [open.filter(row => row.status !== 'Review' && row.severity === level).length, level])
      .filter(([count]) => count).map(([count,level]) => count + ' ' + level);
    fact(facts,'Observed pass rate',observed.denominator ? observed.percent + '%' : 'Unavailable',
      observed.denominator ? observed.numerator + ' of ' + observed.denominator + ' scored checks passed' : 'No scored checks');
    fact(facts,'To fix',open.length - reviews,levels.length ? levels.join(' · ') + ' severity' : 'Failures and warnings');
    fact(facts,'To confirm',reviews,reviews ? 'A person has to check these' : 'No manual checks are open');
  }

  // Check names are the bridge to the full report, so a reader can find the evidence.
  const names = rows => [...new Set(rows.map(row => row.setting || row.checkId))];
  const single = {Fail:'This check failed.', Warning:'This check raised a warning.', Review:'This check needs a person to confirm it.'};
  function found({key, rows, exposures, grouped}) {
    if (!grouped && rows.length === 1) return [single[rows[0].status]];
    return [...exposures.slice(0,2).map(item => item.sentence),
      rows.length > 0 && briefCheckCount(rows.length) + (key === 'compromise' ? ' flagged activity: ' : rows.length === 1 ? ' needs attention: ' : ' need attention: ') +
        some(names(rows)) + '.'];
  }
  function why(group) {
    return group.impact || group.rows[0]?.impact || group.rows[0]?.rationale;
  }
  // The original fix can be a command. The full report has it, so say what to do in words.
  function fix(group) {
    if (group.grouped) return [...new Set([group.guidance, ...group.exposures.slice(0,2).map(item => item.fix)])];
    return [group.rows.every(row => row.status === 'Review') ? 'Have an administrator confirm this setting. The full report says what to look for.'
      : 'Compare the current setting with the recommended one and change it. The full report has both values and the steps.'];
  }
  el(main,'h2',priorities.length === 1 ? 'Top priority' : 'Top priorities');
  if (!priorities.length) el(main,'p',!open.length && collection.state === 'Complete' ? 'No open work was found in the selected scope.'
    : 'No priorities could be ranked. Review what was collected in the full report.');
  const ranked = priorities.length ? el(main,'ol',null,'priorities') : null;
  for (const group of priorities) {
    const item = el(ranked,'li');
    el(item,'h3',group.headline);
    const line = el(item,'p',null,'level');
    el(line,'b',group.level,group.level);
    const timing = BriefPriorities.timing(group.rows);
    line.append(' severity' + (timing ? ' · Timing: ' + timing : ''));
    const parts = el(item,'dl');
    for (const [title, texts] of [['What we found',found(group)], ['Why it matters',[why(group)]], ['What to do',fix(group)]]) {
      if (!texts.some(Boolean)) continue;
      el(parts,'dt',title);
      const body = el(parts,'dd');
      for (const text of texts.filter(Boolean)) el(body,'p',text);
    }
  }
  if (more.length) el(main,'p','Also found: ' + list(more.map(group => group.label)) + '.');

  // Counts only: the names of apps and accounts stay in the full report.
  const dates = visible('briefing-coming-up') ? ReportComingUp.project(model) : [];
  if (dates.length) {
    const coming = el(main,'section');
    el(coming,'h2','Coming up');
    el(coming,'p','Microsoft switches these off. What uses them stops working, even if nothing is wrong today.');
    const items = el(coming,'dl');
    for (const entry of dates) {
      el(items,'dt',entry.when);
      const body = el(items,'dd');
      el(el(body,'p'),'b',entry.title + '.');
      body.lastChild.append(' ' + entry.text);
    }
  }

  const plan = el(main,'section');
  el(plan,'h2','Next steps');
  const steps = el(plan,'ol',null,'steps');
  const step = (title, text) => {
    const item = el(steps,'li');
    el(item,'b',title);
    item.append(' ' + text);
  };
  // Topic names say more to a client than one check's name. Use a check only when no topic fits.
  const topics = rows => {
    const email = rows.filter(row => BriefPriorities.isEmail(row.checkId));
    const groups = BriefPriorities.place(BriefPriorities.rank(rows.filter(row => !email.includes(row))), BriefPriorities.email(email));
    const known = groups.map(group => BriefPriorities.publicTopic(group)?.[0]).filter(Boolean);
    return (known.length ? known : groups.map(group => group.label)).slice(0,shown);
  };
  if (priorities.length) step('Agree on owners and dates.','Give each priority above one owner and a target date.');
  if ([...priorities,...more].some(group => group.key === 'compromise'))
    step('Look into the flagged activity.','Do this with your security team before you change the settings involved.');
  const laneTitles = {now:'Fix what is marked Now.', soon:'Plan what comes Next.', later:'Schedule the work for Later.'};
  const unlisted = [];
  for (const [lane, title] of Object.entries(laneTitles)) {
    const rows = open.filter(row => row.effectiveLane === lane);
    if (!ReportBriefing.laneVisible(overrides,lane)) {
      if (rows.length) unlisted.push(rows.length + ' for ' + briefLanes[lane]);
    } else if (rows.length) step(title,briefCheckCount(rows.length) + ', starting with ' + list(topics(rows)) + '.');
  }
  const gaps = collectorGaps || ReportModel.unassessedReasons(totals,['NotCollected','Unknown','Skipped']).join(' · ');
  if (gaps) step('Close the gaps in this assessment.','Some data is missing: ' + gaps + '. A missing result is not a pass.');
  else if (collection.state !== 'Complete') step('Check the scope.','The run did not confirm which services were assessed.');
  if (hunt.state === 'inconclusive') step('Repeat the compromise checks.','Some could not examine everything, so nothing found is not a clean result.');
  if (open.length) step('Assess again after the changes.','Repeat the affected checks to confirm that the fixes work.');
  else if (totals.total) step('Assess again regularly.','Settings and accounts change over time.');

  const {files, privateRun} = ReportDelivery.boundary(model);
  const workbook = !privateRun && data.xlsxFileName || files.some(file => file.kind === 'workbook' && file.availability === 'Available');
  el(main,'h2','Where to find the details');
  el(main,'p','The full report has every check with its evidence and how to fix it.' +
    (workbook ? ' The compliance workbook shows the results for each framework.' : ''));

  const footer = el(main,'footer');
  const decided = model.findings.filter(row => row.decision?.state === 'Active').length;
  const hidden = model.open.length - open.length;
  for (const text of [
    decided && briefCheckCount(decided) + (decided === 1 ? ' has' : ' have') + ' an accepted risk or attestation and ' + (decided === 1 ? 'is' : 'are') + ' not counted as open.',
    hidden && briefCheckCount(hidden) + ' left out by the assessor. This does not change the pass rate.',
    model.elsewhere.length > 0 && briefCheckCount(model.elsewhere.length) + ' for frameworks that were not chosen for this assessment ' +
      (model.elsewhere.length === 1 ? 'is' : 'are') + ' left out here and listed in the full report. This does not change the pass rate.',
    unlisted.length > 0 && 'Open checks not listed in the next steps: ' + list(unlisted) + '.',
    'These results reflect the selected scope at the time of assessment. They do not certify compliance.',
  ]) if (text) el(footer,'p',text,'note');
  return '<!doctype html>\n' + doc.documentElement.outerHTML;
}
