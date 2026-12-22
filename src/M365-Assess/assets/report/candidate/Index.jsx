// Read-only index for partial builds. Registering a complete view replaces
// this route without changing navigation, links or keyboard behavior.
function ResultIndex({rows, openFinding, route, navigate}) {
  const ids = rows.map(r => r.instanceId);
  const page = Math.max(0, Math.min(route.page || 0, Math.ceil(rows.length / 25) - 1));
  const move = delta => navigate(route.view, {...route, page:page + delta}, true);
  return rows.length ? <>
    <div className="result-index">{rows.slice(page * 25, (page + 1) * 25).map(row =>
      <button className="result-line" key={row.instanceId} onClick={() => openFinding(row.instanceId, 'finding', ids)}>
        <span><strong>{row.setting || row.checkId}</strong><small>{[row.checkId, row.domain, row.instanceId].filter(Boolean).join(' · ')}</small></span>
        <span>{ReportModel.resultLabel(row)}</span><ShellIcon name="forward" size={15}/>
      </button>)}</div>
    {rows.length > 25 && <div className="flex">
      <button className="btn" disabled={!page} onClick={() => move(-1)}>Previous</button>
      {page + 1} of {Math.ceil(rows.length / 25)}
      <button className="btn" disabled={(page + 1) * 25 >= rows.length} onClick={() => move(1)}>Next</button>
    </div>}
  </> : <p>No results in this scope.</p>;
}

function FindingChoices(props) {
  const rows = props.route.choices.map(props.model.get).filter(Boolean);
  return <>
    <h1>{rows.length ? 'Choose a matching observation' : 'No matching observation'}</h1>
    {rows.length ? <ResultIndex {...props} rows={rows}/> : <p>This link does not match a result in this report.</p>}
    {props.sections.pages.explore && <button className="shell-link" onClick={() => props.navigate('explore')}>Explore all findings</button>}
  </>;
}

function ReportIndex(props) {
  const {model, route, navigate} = props;
  const {view} = route;
  const scope = route.ids && new Set(route.ids);
  const rows = view === 'actions' ? model.open.filter(row => !route.lane || row.effectiveLane === route.lane)
    : model.findings.filter(row => !scope || scope.has(row.instanceId));
  const {data, totals, collection} = model;
  const names = (data.headlineFrameworks || []).map(id => data.frameworks?.find(f => f.id === id)?.full || id);
  return <section className="index-page">
    {view === 'briefing' ? <>
      <p className="eyebrow">Executive briefing</p>
      <h1>{totals.total} assessment results</h1>
      <p>{totals.observed.denominator ? totals.observed.numerator + ' of ' + totals.observed.denominator + ' scored checks passed.' : 'No scored checks.'}</p>
      <div className="flex">
        <button className="btn primary" onClick={() => navigate('actions')}>Open actions ({model.open.length}) <ShellIcon name="forward"/></button>
        <button className="shell-link" onClick={() => navigate('explore')}>Explore all findings</button>
      </div>
      <div className="card">
        <h2>Collection · {collection.state}</h2>
        <p>{data.collection?.scope}</p>
        <button className="shell-link" onClick={() => navigate('assessment',{tab:'collection'})}>Review coverage</button>
      </div>
      {names.length > 0 && <button className="shell-link" onClick={() => navigate('compliance')}>{names.join(' · ')}</button>}
      {model.indicators.length > 0 && <section id="compromise-indicators">
        <h2>Compromise indicators</h2><ResultIndex {...props} rows={model.indicators}/>
      </section>}
    </> : <h1>{route.title || pageLabels[view]}</h1>}
    {['explore', 'actions'].includes(view) && <ResultIndex {...props} rows={rows.filter(row => !row.hidden)}/>}
    {view === 'assessment' && <>
      <h2>Collection · {collection.state}</h2>
      <p>{data.collection?.scope}</p>
      {(data.collection?.collectors || []).map((item, i) => <details className="card" key={i}>
        <summary>{item.Collector || item.Section} · {item.Status}</summary>
        <p>{item.Items} records</p>{item.Error && <p>{item.Error}</p>}
      </details>)}
      <details className="card" id="permissions" open={route.tab === 'permissions'}>
        <summary>Missing permissions</summary>
        <p>{data.permissions?.missing?.join(', ') || 'No missing permissions recorded.'}</p>
      </details>
    </>}
    {view === 'compliance' && ((data.frameworks || []).length ? data.frameworks.map(fw =>
      <button className="result-line" key={fw.id} onClick={() => navigate('explore', {
        title:fw.full, ids:model.byFramework(fw.id).map(r => r.instanceId)})}>
        <strong>{fw.full || fw.id}</strong><span>{model.byFramework(fw.id).length}</span><ShellIcon name="forward"/>
      </button>) : <p>No frameworks recorded.</p>)}
    {view === 'changes' && (data.trendOptIn && data.trendData?.length >= 2
      ? data.trendData.map((s, i) => <p key={i}>{s.label || s.savedAt} · {s.total} results</p>)
      : <p>{data.trendOptIn ? 'At least two snapshots are required for a trend.' : 'Trend display was not requested.'}</p>)}
  </section>;
}

function FindingSummary(props) {
  const {row, tab, selectTab, copyLink} = props;
  const Mapping = reportViews.mappings;
  const History = reportViews.history;
  return <div className="index-page">
    <p className="eyebrow">{row.domain} · {row.checkId}</p>
    <h2>{row.setting || row.checkId}</h2>
    <div className="tabs">{reportTabs.map(key => <button key={key} aria-pressed={tab === key} onClick={() => selectTab(key)}>
      {key[0].toUpperCase() + key.slice(1)}</button>)}</div>
    {tab === 'finding' && <><strong>{ReportModel.resultLabel(row)}</strong><p>{row.remediation}</p></>}
    {tab === 'evidence' && <>
      {row.sourceRef && <p>{row.sourceRef.fileName} · record {row.sourceRef.ordinal}</p>}
      <h3>Observed value</h3><p>{String(row.current ?? 'Unavailable')}</p>
      <h3>Expected value</h3><p>{String(row.recommended ?? 'Unavailable')}</p>
    </>}
    {tab === 'mappings' && (Mapping ? <Mapping {...props}/> : <p>{row.frameworks?.join(', ') || 'No mappings recorded.'}</p>)}
    {tab === 'history' && (History ? <History {...props}/> : <p>No individual history recorded.</p>)}
    <button className="btn" onClick={() => copyLink(tab)}>Copy link</button>
  </div>;
}
