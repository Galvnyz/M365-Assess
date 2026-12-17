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
    const selected = visible.filter(r => r.effectiveLane === lane);
    const rankedGroups = BriefPriorities.rank(selected);
    const priorities = rankedGroups.slice(0,3);
    const shown = new Set(priorities.flatMap(group => group.ids));
    return {
      lane, selected, hidden: model.open.length - visible.length,
      priorities, nextPriority: rankedGroups[3], hunt: hunt(model),
      otherCritical: selected.filter(row => row.severity === 'critical' && !shown.has(row.instanceId)),
      observed: rows.filter(r => ['Fail','Warning','Pass'].includes(r.status)),
      readiness: rows.filter(r => ['Fail','Warning','Pass','Review'].includes(r.status)),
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
  if (panel === 'scores') return <BriefScores {...{model, stats, inspect, navigate, route, showCard}}/>;
  if (panel === 'areas') return <BriefAreas {...{model, inspect, showCard}}/>;
  if (panel === 'critical') return <section id="critical-exposure" className="brief-detail">
    <h1>Critical exposure checks</h1>
    <p>This curated set includes passing and unassessed checks at every severity.</p>
    <ResultIndex {...{rows:exposure, route, navigate, openFinding}}/>
  </section>;
  const lead = priorities[0];
  const first = lead && model.get(lead.ids[0]);
  const incomplete = collection.state !== 'Complete';
  const detail = group => group.ids.length === 1 ? openFinding(group.ids[0], 'finding', group.ids)
    : navigate('explore', {title:group.label, ids:group.ids});
  const review = () => navigate('assessment',{tab:'collection'});
  const huntLabels = {
    detected:'Signs of compromise found', inconclusive:'Compromise checks inconclusive',
    clear:'No indicators found within the checks performed',
  };
  const verb = {Fail:'Fix', Warning:'Evaluate', Review:'Verify'};
  const eligible = [
    ['Fail','Failed checks'], ['Warning','Warnings'], ['Review','Manual reviews'],
  ];
  return <section className="brief-home">
    {hunt.state !== 'absent' && (hunt.state !== 'clear' || showCard('briefing-indicators')) && <div className={'brief-notice ' + hunt.state}>
      <div><strong>{huntLabels[hunt.state]}</strong>
        {showCard('briefing-indicators') && hunt.hits.length > 0 && <p>{briefCheckCount(hunt.hits.length)} flagged activity. Investigate separately from configuration work.</p>}
      </div>
      <button className="shell-link" onClick={() => show('hunt')}>Review indicators <ShellIcon name="forward"/></button>
    </div>}
    {incomplete && <div className="brief-notice inconclusive">
      <div><strong>{collection.state === 'Incomplete' ? 'Collection incomplete' : 'Coverage unavailable'}</strong>
        {collection.incompleteCollectors > 0 && <> · {collection.incompleteCollectors} of {collection.collectors.length} collectors incomplete</>}
        {totals.unavailable > 0 && <> · {totals.unavailable} unavailable results</>}
      </div>
      <button className="shell-link" onClick={review}>Review coverage <ShellIcon name="forward"/></button>
    </div>}
    {!showCard('briefing-verdict') && <h1>Executive briefing</h1>}
    {showCard('briefing-verdict') && <div className="brief-lead">
      <div className="brief-story">
        <p className="eyebrow">Executive briefing</p>
        <h1>{lead ? lead.headline : !totals.total ? 'No configuration checks recorded'
          : hidden ? 'All open work is hidden' : incomplete ? 'Review assessment coverage' : 'No configuration actions open'}</h1>
        {lead?.grouped ? <p>{lead.guidance}</p>
          : first ? <p>{verb[first.status]} · {first.severity || 'Unrated'} severity · {first.domain || first.section} · {briefCheckCount(lead.ids.length)} in {briefLanes[lane]}.
          {' '}{first.remediation && first.remediation.length <= 170 ? first.remediation : 'Review the observations and recommended settings.'}</p>
          : <p>{totals.scored ? totals.counts.Pass + ' of ' + totals.scored + ' scored checks passed.' : 'No observed pass rate is available.'}
            {' '}{collection.scope}</p>}
        <div className="flex">
          <button className="btn primary" onClick={() => lead ? detail(lead) : review}>
            {lead ? lead.ids.length > 1 ? 'Review ' + briefCheckCount(lead.ids.length) : 'Review finding' : 'Review collection'} <ShellIcon name="forward"/>
          </button>
          {totals.total > 0 && <button className="shell-link" onClick={() => navigate('actions')}>Open action plan</button>}
        </div>
      </div>
      <section className="card brief-counts">
        <div><h3>{lane ? 'Open work · ' + briefLanes[lane] : 'Open work'}</h3><span>{briefCheckCount(selected.length)}</span></div>
        {eligible.map(([status,label]) => {
          const rows = selected.filter(r => r.status === status);
          return <button key={status} disabled={!rows.length} onClick={() => inspect(label, rows)}>
            <strong className={'brief-' + status}>{rows.length}</strong>{label}<ShellIcon name="forward" size={15}/>
          </button>;
        })}
      </section>
    </div>}
    {hidden > 0 && <p>{briefCheckCount(hidden)} hidden from priorities. Scores include all observations.</p>}
    {showCard('briefing-actions') && priorities.length > 0 && <section>
      <div className="brief-heading"><h2>First priorities</h2>
        <button className="shell-link" onClick={() => navigate('actions',{lane})}>View lane · {briefLanes[lane]} <ShellIcon name="forward"/></button>
      </div>
      {priorities.map((group,i) => <BriefPriority key={group.key} group={group}
        next={priorities[i+1] || stats.nextPriority} index={i} {...{lane,detail,openFinding}}/>)}
      {stats.otherCritical.length > 0 && <button className="shell-link brief-other" onClick={() =>
        inspect('Other critical checks · ' + briefLanes[lane],stats.otherCritical)}>
        {stats.otherCritical.length} other critical {stats.otherCritical.length === 1 ? 'check' : 'checks'} in {briefLanes[lane]}
        <ShellIcon name="forward" size={15}/>
      </button>}
    </section>}
    {showCard('briefing-stats') && <div className="card brief-strip">
      <button className="shell-link" onClick={() => inspect('All assessment results', model.findings)}>{totals.total} assessment results <ShellIcon name="forward"/></button>
      <div><div className="brief-bar" aria-hidden="true">
        {Object.entries(totals.counts).map(([status,n]) => n ? <span key={status} className={'brief-' + status} style={{flex:n}}/> : null)}
      </div><p>{totals.scored ? totals.counts.Pass + ' of ' + totals.scored + ' scored checks passed' : 'Observed rate unavailable'} · {totals.unassessed} unassessed</p></div>
      <button className="shell-link" onClick={() => show('scores')}>Scope and scores <ShellIcon name="forward"/></button>
    </div>}
    <div className="flex brief-links">
      {hunt.state === 'clear' && !showCard('briefing-indicators') && <button className="shell-link" onClick={() => show('hunt')}>Review indicators</button>}
      {!showCard('briefing-stats') && <button className="shell-link" onClick={() => show('scores')}>Scope and scores</button>}
      <button className="shell-link" onClick={() => show('areas')}>Areas and domains</button>
      <button className="shell-link" onClick={() => show('critical')}>Critical exposure checks ({exposure.length})</button>
      <button className="shell-link" onClick={() => navigate('changes')}>Changes since baseline</button>
    </div>
  </section>;
}
reportViews.briefing = Briefing;
