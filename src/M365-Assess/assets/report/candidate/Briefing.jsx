// Counts and destinations use the same instances. Scope and work choices never
// remove a measured failure from the observed or readiness denominators.
const ReportBriefing = (() => {
  function ranked(rows) {
    const list = [...rows].sort((a,b) =>
      (PT_SEV_RANK[a.severity] ?? 9) - (PT_SEV_RANK[b.severity] ?? 9) ||
      ['Fail','Warning','Review'].indexOf(a.status) - ['Fail','Warning','Review'].indexOf(b.status));
    // A fix that is unsafe before another one never comes before it.
    for (const row of list.filter(item => item.fixFirst)) {
      const from = list.indexOf(row);
      const last = list.map(item => ptBaseId(item.checkId)).lastIndexOf(row.fixFirst.checkId);
      if (last > from) list.splice(last, 0, ...list.splice(from, 1));
    }
    return list;
  }
  function groups(rows) {
    const byCheck = new Map();
    for (const row of ranked(rows)) {
      const key = JSON.stringify([row.domain, ptBaseId(row.checkId) || row.setting]);
      if (!byCheck.has(key)) byCheck.set(key, {label:row.setting || row.checkId, ids:[]});
      byCheck.get(key).ids.push(row.instanceId);
    }
    return [...byCheck.values()];
  }
  function headlines(data) {
    const defs = data.frameworks || [];
    const valid = new Set(defs.map(def => def.id));
    const ids = [...new Set([].concat(data.headlineFrameworks || []).filter(id => valid.has(id)))];
    if (!ids.length && defs.length) ids.push(['cis-m365-v7','cis-m365-v6'].find(id => valid.has(id)) || defs[0].id);
    return [...ids, ...defs.map(def => def.id).filter(id => !ids.includes(id))];
  }
  function hunt(model) {
    const rows = model.indicators;
    const hits = rows.filter(r => ['Fail','Warning'].includes(r.status));
    const clean = rows.filter(r => r.status === 'Pass').length;
    const unavailable = rows.length - hits.length - clean;
    const collectors = model.collection.collectors.filter(c => c?.Section === 'Compromise');
    const partial = collectors.some(c => c.Status !== 'Complete' || c.Error);
    const state = hits.length ? 'detected' : !rows.length && !collectors.length ? 'absent'
      : !rows.length || unavailable || partial ? 'inconclusive' : 'clear';
    return {state, hits, clean, unavailable, rows, partial};
  }
  // Shared with the public brief. Use fixed workload names only, never the
  // supplied collector name, section or error. DNS may succeed without EXO.
  const sourceNames = new Map([
    ['Mailbox Summary','Exchange Online'], ['Mail Flow','Exchange Online'],
    ['EXO Email Policies','Exchange Online'], ['EXO Security Config','Exchange Online'],
    ['DNS Security Config','Email DNS'], ['DNS Email Authentication','Email DNS'],
    ['Defender Policies','Defender policies'], ['Defender Security Config','Defender policies'],
    ['DLP Policies','Data loss prevention'], ['Compliance Security Config','Purview'],
    ['Purview Retention Config','Purview'], ['SharePoint Security Config','SharePoint'],
    ['Teams Security Config','Teams'], ['Forms Security Config','Forms'],
  ]);
  const sectionNames = new Map([
    ['Tenant','Tenant'], ['Identity','Identity'], ['Licensing','Licensing'], ['Email','Email'],
    ['Intune','Intune'], ['Security','Security'], ['Collaboration','Collaboration'],
    ['PowerBI','Power BI'], ['PowerPlatform','Power Platform'], ['Hybrid','Hybrid identity'],
    ['Inventory','Inventory'], ['ActiveDirectory','Active Directory'], ['SOC2','SOC 2'],
    ['ValueOpportunity','Value Opportunity'], ['Compromise','Compromise investigation'],
  ]);
  function collectorGaps(collectors) {
    const groups = new Map([['Skipped','skipped'], ['Failed','failed'], ['Partial','partial'], ['Other','with other issues']]);
    const rows = collectors.filter(c => c?.Status !== 'Complete' || c.Error);
    return [...groups].flatMap(([key, label]) => {
      const affected = rows.filter(c => (groups.has(c?.Status) ? c.Status : 'Other') === key);
      if (!affected.length) return [];
      const areas = new Set(affected.map(c => sourceNames.get(c?.Collector) || sectionNames.get(c?.Section) || 'Other sources'));
      return [affected.length + ' ' + label + ' (' + [...areas].join(', ') + ')'];
    }).join(' · ');
  }
  // A customized report can leave flagged indicators or exposures out of the priorities.
  function project(model, {showIndicators = true, showExposures = true} = {}) {
    const rows = model.findings;
    const visible = model.open.filter(r => !r.hidden);
    const lane = ['now','soon','later'].find(l => visible.some(r => r.effectiveLane === l));
    const selected = ranked(visible.filter(r => r.effectiveLane === lane));
    const rankedGroups = BriefPriorities.rank(selected, rows);
    // Email DNS gaps form one group drawn from every lane (see BriefPriorities).
    const isEmail = r => BriefPriorities.isEmail(r.checkId);
    const found = hunt(model);
    const flagged = showIndicators ? found.hits.filter(r => !r.hidden) : [];
    const alerts = ranked(visible.filter(r => BriefPriorities.isAlert(r) && !selected.includes(r)));
    const order = BriefPriorities.place(BriefPriorities.rank([...selected.filter(r => !isEmail(r)), ...alerts, ...flagged], rows,
        showExposures ? ReportExposures.build(model) : []),
      BriefPriorities.email(ranked(visible.filter(isEmail))));
    const priorities = BriefPriorities.top(order);
    const more = order.slice(priorities.length).filter(group => group.exposures.length || ['compromise','email-dns','alerts'].includes(group.key));
    // Explain each place against the next ranked group.
    const after = order.map((group,i) => order[i+1]);
    return {
      lane, selected, hidden: model.open.length - visible.length,
      priorities, more, order, after, hunt: found, collectorGaps: collectorGaps(model.collection.collectors),
      critical: rankedGroups.flatMap(group => group.rows.filter(row => row.severity === 'critical')),
      observed: rows.filter(r => ['Fail','Warning','Pass'].includes(r.status)),
      readiness: rows.filter(r => ['Fail','Warning','Pass','Review'].includes(r.status)),
      withUnlicensed: rows.filter(r => ['Fail','Warning','Pass','NotLicensed'].includes(r.status)),
      unassessed: rows.filter(r => ['Unknown','Skipped','NotLicensed','NotApplicable'].includes(r.status)),
      quick: ranked(model.open.filter(r => r.status === 'Fail' && ['small','low'].includes(r.effort))),
      licensed: model.byStatus('NotLicensed'),
      manual: model.open.filter(r => r.status === 'Review'),
      exposure: rows.filter(r => r.criticalExposure === true),
      frameworks: headlines(model.data),
    };
  }
  function events(row) {
    let evidence = row.evidence?.raw;
    for (let i = 0; i < 2 && typeof evidence === 'string'; i++) {
      try { evidence = JSON.parse(evidence); } catch { evidence = null; }
    }
    const samples = Array.isArray(evidence?.events) ? evidence.events : [];
    const total = Number.isFinite(evidence?.total) ? evidence.total : null;
    return {samples, total};
  }
  // The original renderer stored the "soon" column under its display label.
  const laneVisible = (overrides,id) => !overrides?.hiddenElements?.includes('roadmap-lane-' + (id === 'soon' ? 'next' : id));
  return {project, groups, hunt, events, laneVisible};
})();

const briefCheckCount = n => n + (n === 1 ? ' check' : ' checks');
const briefNames = items => items.length < 2 ? items.join('') : items.slice(0,-1).join(', ') + ' and ' + items.at(-1);
const briefExposureCount = n => n + (n === 1 ? ' exposure' : ' exposures');
const briefPercent = ratio => ratio.denominator ? ratio.percent + '%' : 'Unavailable';
const briefLanes = {now:'Now', soon:'Next', later:'Later'};

function focusBriefSection(section, target, block = 'start') {
  target.focus({preventScroll:true});
  section.scrollIntoView({
    block, behavior:window.matchMedia('(prefers-reduced-motion: reduce)').matches ? 'instant' : 'smooth',
  });
}

function BriefWork({selected, lane, openFinding}) {
  const chart = useRef(null);
  const list = useRef(null);
  const [filter, setFilter] = useState(null);
  const scope = briefLanes[lane];
  const totalLabel = selected.length === 1 ? 'Open check' : 'Open checks';
  const parts = [['Fail','Failed checks'], ['Warning','Warnings'], ['Review','Manual reviews']]
    .map(([status,label]) => ({status, label, rows:selected.filter(row => row.status === status)}));
  const active = filter === 'all' ? {label:'All open checks', rows:selected}
    : parts.find(part => part.status === filter && part.rows.length);

  function expand(status) {
    // Lay out the new rows before scrolling, even when switching to a shorter list.
    ReactDOM.flushSync(() => setFilter(status));
    focusBriefSection(list.current, list.current.querySelector('h2'));
  }
  function collapse() {
    const trigger = chart.current.querySelector('[aria-expanded="true"]');
    ReactDOM.flushSync(() => setFilter(null));
    focusBriefSection(chart.current, trigger, 'center');
  }
  // The control that opened a list closes it again and keeps focus.
  const toggle = status => active && filter === status ? ReactDOM.flushSync(() => setFilter(null)) : expand(status);
  const control = status => ({
    'aria-controls':'brief-work-list', 'aria-expanded':!!active && filter === status, onClick:() => toggle(status),
  });
  let offset = 0;
  return <>
    <section className="brief-counts" ref={chart} aria-labelledby="brief-work-title">
      <h2 className="eyebrow" id="brief-work-title">{({now:'Needs attention now',soon:'Plan for next',later:'Schedule for later'})[lane]}</h2>
      <div className="brief-chart">
        <button className="brief-ring" aria-describedby="brief-work-title" {...control('all')}
          title={'View open checks · ' + scope}>
          <strong>{selected.length}</strong>{' '}
          <span>{totalLabel}</span>
        </button>
        <svg viewBox="0 0 100 100" aria-hidden="true">
          {parts.map(({status, label, rows}) => {
            if (!rows.length) return null;
            const start = offset;
            const share = 100 * rows.length / selected.length;
            offset += share;
            const arc = share === 100 ? share : share - Math.min(.8, share / 4);
            return <circle key={status} className={'brief-' + status} cx="50" cy="50" r="44" pathLength="100"
              fill="none" stroke="currentColor" strokeWidth="8" strokeDasharray={arc + ' 100'} strokeDashoffset={-start}
              onClick={() => toggle(status)}><title>{label} ({rows.length})</title></circle>;
          })}
        </svg>
      </div>
      <div className="brief-legend">
        {parts.map(({status, label, rows}) => <button key={status} disabled={!rows.length} {...control(status)}>
          <span className={'brief-dot brief-' + status}/>{label}<strong>{rows.length}</strong><ShellIcon name="down" size={15}/>
        </button>)}
      </div>
    </section>
    <div className="brief-work-list" id="brief-work-list" ref={list} hidden={!active}>
      {active && <>
        <div className="brief-heading">
          <h2 tabIndex="-1">{active.label} ({active.rows.length}) <span>· {scope}</span></h2>
          <button className="shell-link" onClick={collapse}>Close {active.label.toLowerCase()} <ShellIcon name="down" size={16}/></button>
        </div>
        <BriefChecks key={filter} rows={active.rows} openFinding={openFinding}/>
      </>}
    </div>
  </>;
}

function AssessmentSnapshot({model, stats, inspect, show, navigate}) {
  const {total, counts, scored, observed, readiness, unassessed, other} = model.totals;
  const reasons = ReportModel.unassessedReasons(model.totals);
  return <section className="brief-snapshot" aria-label="Assessment overview">
    <div className="brief-heading">
      <h2>Assessment overview</h2>
      <button className="shell-link" onClick={() => show('scores')}>Scope and scores <ShellIcon name="forward"/></button>
    </div>
    <div className="brief-strip">
      <button onClick={() => inspect('All assessment results',model.findings)}>
        <span>Configuration checks</span><strong>{total}</strong>
        <small>{counts.Info ? counts.Info + ' for information only' : 'All recorded results'}{other ? ' · ' + other + ' other' : ''}</small>
      </button>
      <button onClick={() => inspect('Observed pass rate',stats.observed)}>
        <span>Observed pass rate</span><strong>{briefPercent(observed)}</strong>
        <small>{scored ? counts.Pass + ' of ' + scored + ' scored checks passed' : 'No scored checks'}</small>
      </button>
      <button onClick={() => inspect('Pass rate with reviews',stats.readiness)}>
        <span>Pass rate with reviews</span><strong>{briefPercent(readiness)}</strong>
        <small>{readiness.denominator ? counts.Pass + ' of ' + readiness.denominator + ' passed · ' +
          counts.Review + (counts.Review === 1 ? ' manual review' : ' manual reviews') : 'No eligible checks'}</small>
      </button>
      <button onClick={() => inspect('Unassessed checks',stats.unassessed)}>
        <span>Unassessed</span><strong>{unassessed}</strong>
        <small>{reasons.join(' · ') || 'No checks in this category'}</small>
      </button>
    </div>
  </section>;
}

function Briefing({model, route, navigate, openFinding, overrides}) {
  const showCard = key => !overrides.hiddenElements.includes(key);
  const showIndicators = showCard('briefing-indicators'), showExposures = showCard('briefing-exposures');
  const stats = useMemo(() => ReportBriefing.project(model, {showIndicators, showExposures}),
    [model, showIndicators, showExposures]);
  const {lane, selected, hidden, priorities, exposure, hunt} = stats;
  const {collection, totals} = model;
  const comingUp = useMemo(() => showCard('briefing-coming-up') ? ReportComingUp.project(model) : [], [model, showCard('briefing-coming-up')]);
  const panel = route.brief || ({
    scoring:'scores', posture:'scores', overview:'areas',
    'critical-exposure':'critical', 'compromise-indicators':'hunt',
  })[route.anchor];
  const show = brief => navigate('briefing', {brief});
  const inspect = (title, rows) => navigate('explore', {title, ids:rows.map(r => r.instanceId)});
  if (panel === 'hunt') return <Investigation {...{hunt, openFinding, navigate}}/>;
  if (!model.totals.total && hunt.state !== 'absent' && !panel) return <>
    <HuntBriefing {...{hunt, show, navigate}}/>
    <CoverageGlance {...{model, navigate}}/>
  </>;
  if (panel === 'scores') return <BriefScores {...{model, stats, inspect, navigate, route, showCard}}/>;
  if (panel === 'areas') return <BriefAreas {...{model, inspect, showCard}}/>;
  if (panel === 'critical') return <section id="critical-exposure" className="brief-detail">
    <h1>Critical exposure checklist</h1>
    <p>These selected safeguards include all results, even checks that passed or could not be assessed. Severity varies by check.</p>
    <ResultIndex {...{rows:exposure, route, navigate, openFinding}}/>
  </section>;
  const lead = priorities[0];
  const first = lead && model.get(lead.ids[0]);
  const reviewLabel = !lead ? 'Review collection' : !first ? 'See how we know' : lead.ids.length === 1 ? 'Review this finding'
    : lead.key === 'compromise' ? 'Review ' + lead.ids.length + ' flagged checks'
    : 'Review ' + lead.ids.length + ' ' + (lead.grouped ? lead.label.toLowerCase() : 'related') + ' checks';
  const incomplete = collection.state !== 'Complete';
  const priorityId = lead && showCard('briefing-actions') ? 'brief-first-priority' : undefined;
  const openCount = model.open.length - hidden;
  function review() {
    if (!lead) return navigate('assessment',{tab:'collection'});
    // A customized report can hide First priorities while keeping the recommendation.
    if (!priorityId) {
      const ids = first ? lead.ids : lead.exposures.flatMap(item => item.chain.map(step => step.findingId).filter(Boolean));
      return ids.length ? openFinding(ids[0], 'finding', ids) : navigate('assessment',{tab:'sources'});
    }
    const priority = document.getElementById(priorityId);
    priority.open = true;
    focusBriefSection(priority, priority.querySelector('summary'));
  }
  // Flagged indicators rank with the other priorities. When they are not listed
  // there, a link below keeps them reachable.
  const huntListed = !!priorityId && stats.order.some(group => group.key === 'compromise');
  const huntLabels = {
    inconclusive:'Compromise checks inconclusive',
    clear:'No indicators found within the checks performed',
  };
  const verb = {Fail:'Fix', Warning:'Evaluate', Review:'Verify'};
  return <section className="brief-home">
    {!showCard('briefing-verdict') && <h1>Executive briefing</h1>}
    {showCard('briefing-verdict') && <div className="card brief-lead">
      <div className="brief-story">
        {lead ? <div className="brief-scope">
          <span className="eyebrow">Top priority</span>
          <span>{first && briefCheckCount(lead.ids.length) + ' · '}{lead.breakdown}</span>
        </div> : <p className="eyebrow">Executive briefing</p>}
        <h1>{lead ? lead.headline : !totals.total ? 'No configuration checks recorded'
          : hidden ? 'All open work is hidden' : incomplete ? 'Review assessment coverage' : 'No configuration actions open'}</h1>
        {lead?.credit && <p>{lead.credit}</p>}
        {lead?.exposures.map(item => <p key={item.id}><strong>{item.sentence}</strong></p>)}
        {lead?.grouped ? <p>{lead.guidance}</p>
          : first ? <p>{verb[first.status]} · {first.severity || 'Unrated'} severity · {first.domain || first.section}.
          {' '}{first.remediation && first.remediation.length <= 170 ? first.remediation : 'Review the observations and recommended settings.'}</p>
          : <p>{totals.scored ? totals.counts.Pass + ' of ' + totals.scored + ' scored checks passed.' : 'No observed pass rate is available.'}
            {' '}{collection.scope}</p>}
        <div className="flex">
          <button className="btn primary" aria-controls={priorityId} onClick={review}>
            {reviewLabel} <ShellIcon name={priorityId ? 'down' : 'forward'}/>
          </button>
          {openCount > 0 && <button className="shell-link" onClick={() => navigate('actions',
            Object.keys(briefLanes).every(id => ReportBriefing.laneVisible(overrides,id)) ? {} : {layout:'list'})}>
            View action plan ({openCount} open) <ShellIcon name="forward" size={15}/>
          </button>}
        </div>
      </div>
      {lane && <BriefWork key={lane} {...{selected, lane, openFinding}}/>}
    </div>}
    {model.elsewhere.length > 0 && <p>
      The Briefing and the plan cover {briefNames(model.applicable)}. {briefCheckCount(model.elsewhere.length)} that {model.elsewhere.length === 1 ? 'belongs' : 'belong'} only
      to other frameworks {model.elsewhere.length === 1 ? 'has its' : 'have their'} own list and still {model.elsewhere.length === 1 ? 'counts' : 'count'} in the pass rates.{' '}
      <button className="shell-link" onClick={() => navigate('actions',{mode:'elsewhere',layout:'list'})}>View the other {model.elsewhere.length === 1 ? 'check' : 'checks'} <ShellIcon name="forward" size={15}/></button>
    </p>}
    {hidden > 0 && <p>{briefCheckCount(hidden)} hidden from priorities. Scores include all observations.</p>}
    {priorityId && <section>
      <div className="brief-heading"><h2>Where to start</h2>
        {lane && <button className="shell-link" onClick={() => navigate('actions',{lane})}>View {briefLanes[lane]} list ({selected.length}) <ShellIcon name="forward"/></button>}
      </div>
      <div className="brief-priorities">
        {priorities.map((group,i) => <BriefPriority key={group.key} group={group} id={i === 0 ? priorityId : undefined}
          next={stats.after[i]} index={i} leadShown={showCard('briefing-verdict')} {...{openFinding,navigate}}/>)}
        <BriefMore groups={stats.more} order={stats.order} after={stats.after} {...{openFinding,navigate}}/>
        {stats.critical.length > 0 && <BriefCritical key={lane} rows={stats.critical} {...{priorities,lane,openFinding}}/>}
      </div>
    </section>}
    <ComingUp entries={comingUp} {...{navigate,openFinding}}/>
    {/* What to do comes first. Scores and coverage support it. */}
    {huntLabels[hunt.state] && (hunt.state !== 'clear' || showIndicators) && <div className={'brief-notice ' + hunt.state}>
      <div><strong>{huntLabels[hunt.state]}</strong></div>
      <button className="shell-link" onClick={() => show('hunt')}>Review indicators <ShellIcon name="forward"/></button>
    </div>}
    {showCard('briefing-stats') && totals.total > 0 && <AssessmentSnapshot {...{model,stats,inspect,show,navigate}}/>}
    {/* Limits on the evidence stay visible even when the scores are hidden. */}
    <CoverageGlance {...{model, navigate}}/>
    {showCard('briefing-stats') && <SpoEntry {...{model,navigate}}/>}
    <div className="flex brief-links">
      {hunt.state === 'detected' && !huntListed && <button className="shell-link" onClick={() => show('hunt')}>Potential signs of compromise ({hunt.hits.length})</button>}
      {hunt.state === 'clear' && !showCard('briefing-indicators') && <button className="shell-link" onClick={() => show('hunt')}>Review indicators</button>}
      {(!showCard('briefing-stats') || !totals.total) && <button className="shell-link" onClick={() => show('scores')}>Scope and scores</button>}
      <button className="shell-link" onClick={() => show('areas')}>Areas and domains</button>
      {exposure.length > 0 && <button className="shell-link" onClick={() => show('critical')}>Critical exposure checklist · All statuses ({exposure.length})</button>}
      {reportSections(model).pages.changes && <button className="shell-link" onClick={() => navigate('changes')}>Changes since baseline</button>}
    </div>
  </section>;
}
reportViews.briefing = Briefing;
