// One answer to "what did this run collect?" for Briefing and Details → Collection.
// A gap is always named with its section, so a routine partial source reads as a
// specific limit instead of a verdict on the whole report.
const ReportCoverage = (() => {
  const states = {
    collected: {label:'Collected', icon:'checkCircle'},
    partly: {label:'Partly collected', icon:'partial'},
    missing: {label:'Not collected', icon:'ban'},
    unlicensed: {label:'Not licensed', icon:'minus'},
    absent: {label:'Not in this run', icon:'minus'},
  };
  // Neither value was observed. NotLicensed and NotApplicable are tenant conditions.
  const unread = row => ['Unknown','Skipped'].includes(row.status);

  function source({c, file, rows, incomplete}) {
    const name = c.Collector || 'Unnamed source';
    const gaps = rows.filter(unread).length;
    const state = c.Status === 'Complete' ? incomplete ? 'partly'
        : rows.length && rows.every(row => row.status === 'NotLicensed') ? 'unlicensed' : 'collected'
      : c.Status === 'Partial' ? 'partly' : 'missing';
    const counted = state === 'partly' && gaps ? gaps + ' of ' + ReportAssessment.count(rows.length,'check') + ' not assessed' : '';
    const detail = !['partly','missing'].includes(state) ? ''
      : String(c.Error || '').trim() ? ReportAssessment.reason(c.Error).text
      : c.Status === 'Complete' ? 'The source file could not be read.'
      : !c.Status ? 'No status was recorded.'
      : counted ? '' : 'No reason was recorded.';
    return {name, state, reason:[counted, detail].filter(Boolean).join(' · ')};
  }

  function sectionState(sources) {
    const has = state => sources.some(s => s.state === state);
    if (has('partly') || (has('missing') && sources.some(s => s.state !== 'missing'))) return 'partly';
    return has('missing') ? 'missing' : has('collected') ? 'collected' : 'unlicensed';
  }

  function project(model) {
    const {names, missing, optional} = model.collection.sections;
    const grouped = new Map();
    // Collectors arrive incomplete first. Restore the order they ran in.
    for (const item of [...ReportAssessment.collectors(model)].sort((a,b) => a.i - b.i)) {
      const id = item.c.Section || '';
      if (!grouped.has(id)) grouped.set(id, []);
      grouped.get(id).push(source(item));
    }
    const observations = [...model.findings, ...model.indicators].filter(unread);
    const sections = [...grouped].map(([id, sources]) => ({
      id, sources, label: Object.hasOwn(names,id) ? names[id] : id || 'Other sources', state: sectionState(sources),
      collected: sources.filter(s => s.state === 'collected'),
      gaps: sources.filter(s => s.state !== 'collected'),
      unread: id ? observations.filter(row => row.section === id) : [],
    }));
    const all = sections.flatMap(s => s.sources);
    const counts = Object.fromEntries(['collected','partly','missing','unlicensed']
      .map(state => [state, all.filter(s => s.state === state).length]));
    return {sections, counts, total: all.length, unread: observations, missing, optional,
      // Older reports can record a count without naming every affected collector.
      unnamed: Math.max(0, model.collection.incompleteCollectors - counts.partly - counts.missing)};
  }

  function headline({total, counts, unnamed}) {
    if (!total) return unnamed ? ReportAssessment.count(unnamed,'data source') + ' incomplete' : 'Collection details were not recorded';
    if (counts.collected === total && !unnamed) return 'Everything requested was collected';
    return counts.collected + ' of ' + ReportAssessment.count(total,'data source') + ' collected in full';
  }
  return {states, project, headline};
})();

function CoverageState({state}) {
  const {label, icon} = ReportCoverage.states[state];
  return <span className="coverage-state" data-coverage={state}><ShellIcon name={icon} size={16}/>{label}</span>;
}

// Every section on one line each, grouped by outcome.
function CoverageGlance({model, navigate}) {
  const coverage = useMemo(() => ReportCoverage.project(model), [model]);
  const {sections, unread, missing, unnamed} = coverage;
  const notes = [
    unnamed > 0 && coverage.total > 0 && ReportAssessment.count(unnamed,'more incomplete source') + ' not itemized',
    unread.length > 0 && ReportAssessment.count(unread.length,'check') + ' could not be assessed',
    model.warnings.length > 0 && 'Source notes need review',
  ].filter(Boolean);
  const groups = ['collected','partly','missing','unlicensed'].map(state => [state,
    sections.filter(s => s.state === state).map(s => ({label:s.label,
      count: state === 'partly' && s.collected.length + ' of ' + s.sources.length}))]);
  if (sections.length) groups.push(['absent',missing.map(label => ({label}))]);
  return <section className="card coverage-glance" aria-labelledby="coverage-glance-title">
    <div className="coverage-heading">
      <div>
        <h2 id="coverage-glance-title">What was collected</h2>
        <p>{[ReportCoverage.headline(coverage), ...notes].join(' · ')}</p>
      </div>
      <button className="shell-link" onClick={() => navigate('assessment',{tab:'collection'})}>View collection details <ShellIcon name="forward"/></button>
    </div>
    {sections.length > 0 && <dl>{groups.filter(([,items]) => items.length).map(([state, items]) => <div key={state}>
      <dt><CoverageState state={state}/></dt>
      <dd>{items.map(({label, count}) => <span key={label}>{label}{count && <>{' '}<small>{count}</small></>}</span>)}</dd>
    </div>)}</dl>}
  </section>;
}

// The full account: what each section holds, what it lacks and why.
function CoverageTable({model, navigate, children}) {
  const coverage = useMemo(() => ReportCoverage.project(model), [model]);
  const {sections, counts, total, missing, optional, unnamed} = coverage;
  const shown = Object.keys(counts).filter(state => counts[state]);
  return <div className="card coverage-detail">
    <div className="eyebrow">What was collected</div>
    <h2>{ReportCoverage.headline(coverage)}</h2>
    {!total && <p>Collector status was not supplied for this assessment.</p>}
    {total > 0 && <>
      <div className="coverage-bar" aria-hidden="true">
        {shown.map(state => <span key={state} data-coverage={state} style={{flexGrow:counts[state]}}/>)}
      </div>
      <ul className="coverage-legend">{shown.map(state => <li key={state}>
        <CoverageState state={state}/><strong>{counts[state]}</strong></li>)}</ul>
    </>}
    {total > 0 && unnamed > 0 && <p className="shell-warning">{ReportAssessment.count(unnamed,'more incomplete source')} recorded without details.</p>}
    {total > 0 && <div className="table-wrap"><table>
      <thead><tr><th scope="col">Section</th><th scope="col">Result</th><th scope="col">Collected in full</th><th scope="col">Missing or limited</th></tr></thead>
      <tbody>
        {sections.map(({id,label,state,collected,gaps,unread}) => <tr key={id}>
          <th scope="row">{label}</th>
          <td data-label="Result"><CoverageState state={state}/></td>
          <td data-label="Collected in full">{collected.map(s => s.name).join(', ') || <span className="muted">None</span>}</td>
          <td data-label="Missing or limited">
            {gaps.length > 0 && <ul>{gaps.map((s,i) => <li key={i}>
              <strong>{s.name}</strong> <span data-coverage={s.state}>{ReportCoverage.states[s.state].label}</span>
              {s.reason && <small>{s.reason}</small>}
            </li>)}</ul>}
            {!gaps.length && !unread.length && <span className="muted">Nothing</span>}
            {unread.length > 0 && <button className="shell-link" onClick={() =>
              ReportAssessment.explore(navigate, unread, label + ' checks not assessed')}>
              View {ReportAssessment.count(unread.length,'unassessed check')}</button>}
          </td>
        </tr>)}
      </tbody>
    </table></div>}
    {sections.length > 0 && missing.length > 0 && <p><strong>Not in this run</strong> · {missing.join(', ')}</p>}
    {sections.length > 0 && optional.length > 0 && <p><strong>Optional sections not requested</strong> · {optional.join(', ')}</p>}
    {children}
  </div>;
}
