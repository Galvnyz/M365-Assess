// Counts and destinations use the same instances. Scope and work choices never
// remove a measured failure from the observed or readiness denominators.
const ReportBriefing = (() => {
  const ranked = rows => [...rows].sort((a,b) =>
    (PT_SEV_RANK[a.severity] ?? 9) - (PT_SEV_RANK[b.severity] ?? 9) ||
    ['Fail','Warning','Review'].indexOf(a.status) - ['Fail','Warning','Review'].indexOf(b.status));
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
    const collectors = model.collection.collectors.filter(c => c.Section === 'Compromise');
    const partial = collectors.some(c => c.Status !== 'Complete' || c.Error);
    const state = hits.length ? 'detected' : !rows.length && !collectors.length ? 'absent'
      : !rows.length || unavailable || partial ? 'inconclusive' : 'clear';
    return {state, hits, clean, unavailable, rows, partial};
  }
  function project(model) {
    const rows = model.findings;
    const visible = model.open.filter(r => !r.hidden);
    const lane = ['now','soon','later'].find(l => visible.some(r => r.effectiveLane === l));
    const selected = ranked(visible.filter(r => r.effectiveLane === lane));
    const rankedGroups = BriefPriorities.rank(selected, rows);
    // Email DNS gaps form one group drawn from every lane (see BriefPriorities).
    const isEmail = r => BriefPriorities.isEmail(r.checkId);
    const order = BriefPriorities.place(BriefPriorities.rank(selected.filter(r => !isEmail(r)), rows),
      BriefPriorities.email(ranked(visible.filter(isEmail))));
    const priorities = order.slice(0,3);
    // Explain each place against the next ranked group, skipping a placed email group.
    const after = order.map((group,i) => order.slice(i+1).find(next => !next.pinned));
    return {
      lane, selected, hidden: model.open.length - visible.length,
      priorities, after, hunt: hunt(model),
      critical: rankedGroups.flatMap(group => group.rows.filter(row => row.severity === 'critical')),
      observed: rows.filter(r => ['Fail','Warning','Pass'].includes(r.status)),
      readiness: rows.filter(r => ['Fail','Warning','Pass','Review'].includes(r.status)),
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
  const scope = briefLanes[lane] + ' lane';
  const totalLabel = selected.length === 1 ? 'Open check' : 'Total checks';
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
  const control = status => ({
    'aria-controls':'brief-work-list', 'aria-expanded':!!active && filter === status, onClick:() => expand(status),
  });
  let offset = 0;
  return <>
    <section className="brief-counts" ref={chart} aria-labelledby="brief-work-title">
      <h2 className="eyebrow" id="brief-work-title">{scope} · All priorities</h2>
      <div className="brief-chart">
        <button className="brief-ring" aria-describedby="brief-work-title" {...control('all')}
          title={'View all open checks in the ' + scope}>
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
              onClick={() => expand(status)}><title>{label} ({rows.length})</title></circle>;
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
          <button className="shell-link" onClick={collapse}>Back to chart <ShellIcon name="down" size={16}/></button>
        </div>
        <BriefChecks key={filter} rows={active.rows} openFinding={openFinding}/>
      </>}
    </div>
  </>;
}

function Briefing({model, route, navigate, openFinding, overrides}) {
  const showCard = key => !overrides.hiddenElements.includes(key);
  const stats = useMemo(() => ReportBriefing.project(model), [model]);
  const {lane, selected, hidden, priorities, exposure, hunt} = stats;
  const {collection, totals} = model;
  const panel = route.brief || ({
    scoring:'scores', posture:'scores', overview:'areas',
    'critical-exposure':'critical', 'compromise-indicators':'hunt',
  })[route.anchor];
  const show = brief => navigate('briefing', {brief});
  const inspect = (title, rows) => navigate('explore', {title, ids:rows.map(r => r.instanceId)});
  if (panel === 'hunt') return <Investigation {...{hunt, openFinding, navigate}}/>;
  if (!model.totals.total && hunt.state !== 'absent' && !panel) return <HuntBriefing {...{hunt, show, navigate}}/>;
  if (panel === 'scores') return <BriefScores {...{model, stats, inspect, navigate, route, showCard}}/>;
  if (panel === 'areas') return <BriefAreas {...{model, inspect, showCard}}/>;
  if (panel === 'critical') return <section id="critical-exposure" className="brief-detail">
    <h1>Critical exposure checks</h1>
    <p>This curated set includes passing and unassessed checks at every severity.</p>
    <ResultIndex {...{rows:exposure, route, navigate, openFinding}}/>
  </section>;
  const lead = priorities[0];
  const first = lead && model.get(lead.ids[0]);
  const reviewLabel = !lead ? 'Review collection' : lead.ids.length === 1 ? 'Review this finding'
    : 'Review ' + lead.ids.length + ' ' + (lead.grouped ? lead.label.toLowerCase() : 'related') + ' checks';
  const incomplete = collection.state !== 'Complete';
  const priorityId = lead && showCard('briefing-actions') ? 'brief-first-priority' : undefined;
  function review() {
    if (!lead) return navigate('assessment',{tab:'collection'});
    // A customized report can hide First priorities while keeping the recommendation.
    if (!priorityId) return openFinding(lead.ids[0], 'finding', lead.ids);
    const priority = document.getElementById(priorityId);
    priority.open = true;
    focusBriefSection(priority, priority.querySelector('summary'));
  }
  const huntLabels = {
    detected:'Signs of compromise found', inconclusive:'Compromise checks inconclusive',
    clear:'No indicators found within the checks performed',
  };
  const verb = {Fail:'Fix', Warning:'Evaluate', Review:'Verify'};
  return <section className="brief-home">
    {hunt.state !== 'absent' && (hunt.state !== 'clear' || showCard('briefing-indicators')) && <div className={'brief-notice ' + hunt.state}>
      <div><strong>{huntLabels[hunt.state]}</strong>
        {showCard('briefing-indicators') && hunt.hits.length > 0 && <p>{briefCheckCount(hunt.hits.length)} flagged activity. Investigate separately from configuration work.</p>}
      </div>
      <button className="shell-link" onClick={() => show('hunt')}>Review indicators <ShellIcon name="forward"/></button>
    </div>}
    {!showCard('briefing-verdict') && <h1>Executive briefing</h1>}
    {showCard('briefing-verdict') && <div className="card brief-lead">
      <div className="brief-story">
        {lead ? <div className="brief-scope">
          <span className="eyebrow">Top priority</span>
          <span>{lead.key === 'email-dns' ? briefCheckCount(lead.ids.length) + ' across all lanes'
            : (selected.length === 1 ? 'Only open check' : lead.ids.length + ' of ' + selected.length + ' open checks') +
            ' in the ' + briefLanes[lane] + ' lane'}</span>
        </div> : <p className="eyebrow">Executive briefing</p>}
        <h1>{lead ? lead.headline : !totals.total ? 'No configuration checks recorded'
          : hidden ? 'All open work is hidden' : incomplete ? 'Review assessment coverage' : 'No configuration actions open'}</h1>
        {lead?.credit && <p>{lead.credit}</p>}
        {lead?.grouped ? <p>{lead.guidance}</p>
          : first ? <p>{verb[first.status]} · {first.severity || 'Unrated'} severity · {first.domain || first.section}.
          {' '}{first.remediation && first.remediation.length <= 170 ? first.remediation : 'Review the observations and recommended settings.'}</p>
          : <p>{totals.scored ? totals.counts.Pass + ' of ' + totals.scored + ' scored checks passed.' : 'No observed pass rate is available.'}
            {' '}{collection.scope}</p>}
        <div className="flex">
          <button className="btn primary" aria-controls={priorityId} onClick={review}>
            {reviewLabel} <ShellIcon name={priorityId ? 'down' : 'forward'}/>
          </button>
          {totals.total > 0 && <button className="shell-link" onClick={() => navigate('actions')}>Open roadmap</button>}
        </div>
      </div>
      {lane && <BriefWork key={lane} {...{selected, lane, openFinding}}/>}
    </div>}
    {hidden > 0 && <p>{briefCheckCount(hidden)} hidden from priorities. Scores include all observations.</p>}
    {priorityId && <section>
      <div className="brief-heading"><h2>First priorities</h2>
        <button className="shell-link" onClick={() => navigate('actions',{lane})}>View {briefLanes[lane]} list ({selected.length}) <ShellIcon name="forward"/></button>
      </div>
      <div className="brief-priorities">
        {priorities.map((group,i) => <BriefPriority key={group.key} group={group} id={i === 0 ? priorityId : undefined}
          next={stats.after[i]} index={i} openFinding={openFinding}
          credited={i === 0 && showCard('briefing-verdict')}/>)}
        {stats.critical.length > 0 && <BriefCritical key={lane} rows={stats.critical} {...{priorities,lane,openFinding}}/>}
      </div>
    </section>}
    {showCard('briefing-stats') && <section>
      <SpoEntry {...{model,navigate}}/>
      <div className="brief-heading"><h2>Assessment results</h2>
        <button className="shell-link" onClick={() => show('scores')}>Scope and scores <ShellIcon name="forward"/></button>
      </div>
      <div className="brief-strip">
        <button onClick={() => inspect('All assessment results',model.findings)}>
          <span>All results</span><strong>{totals.total}</strong><small>Configuration checks</small>
        </button>
        <button onClick={() => inspect('Observed pass rate',stats.observed)}>
          <span>Observed pass rate</span><strong>{briefPercent(totals.observed)}</strong>
          <small>{totals.scored ? totals.counts.Pass + ' of ' + totals.scored + ' scored checks passed' : 'No scored checks'}</small>
        </button>
        <button onClick={() => inspect('Compliance Readiness',stats.readiness)}>
          <span>Compliance readiness</span><strong>{briefPercent(totals.readiness)}</strong>
          <small>{totals.readiness.denominator ? totals.counts.Pass + ' of ' + totals.readiness.denominator + ' including manual reviews' : 'No eligible checks'}</small>
        </button>
        <button onClick={() => inspect('Unassessed checks',stats.unassessed)}>
          <span>Unassessed</span><strong>{totals.unassessed}</strong>
          <small>Excluded from both rates</small>
        </button>
      </div>
    </section>}
    <div className="flex brief-links">
      {hunt.state === 'clear' && !showCard('briefing-indicators') && <button className="shell-link" onClick={() => show('hunt')}>Review indicators</button>}
      {!showCard('briefing-stats') && <button className="shell-link" onClick={() => show('scores')}>Scope and scores</button>}
      <button className="shell-link" onClick={() => show('areas')}>Areas and domains</button>
      <button className="shell-link" onClick={() => show('critical')}>Critical exposure checks ({exposure.length})</button>
      {reportSections(model).pages.changes && <button className="shell-link" onClick={() => navigate('changes')}>Changes since baseline</button>}
    </div>
  </section>;
}
reportViews.briefing = Briefing;
