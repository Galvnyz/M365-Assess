function BriefScores({model, stats, inspect, navigate, route, showCard}) {
  const {totals, data} = model;
  const id = stats.frameworks.includes(route.framework) ? route.framework : stats.frameworks[0];
  const rows = id ? model.byFramework(id) : [];
  const ratio = ReportModel.summarize(rows).observed;
  const mapped = new Set(rows);
  const quick = stats.quick.filter(r => mapped.has(r));
  const measures = [
    ['Security Risk', totals.observed, stats.observed, 'Passes among Pass, Fail and Warning results.'],
    ['Compliance Readiness', totals.readiness, stats.readiness, 'Also includes Review in the denominator.'],
    ['Quick Wins', null, stats.quick, 'Open failures with low or small remediation effort.'],
    ['Requires Licensing', null, stats.licensed, 'Checks marked NotLicensed.'],
    ['Manual Validation', null, stats.manual, 'Review checks without an active attestation.'],
  ];
  const breakdown = [
    ['kpi-critical', 'Open critical findings', model.open.filter(r => r.severity === 'critical')],
    ['kpi-fails', 'Failed checks', model.byStatus('Fail')],
    ['kpi-warnings', 'Warnings', model.byStatus('Warning')],
    ['kpi-passing', 'Passing checks', model.byStatus('Pass')],
    ['kpi-notassessed', 'Not assessed', model.findings.filter(r =>
      ['Unknown','Skipped','NotLicensed','NotApplicable'].includes(r.status))],
  ].filter(([key]) => showCard(key));
  return <section className="brief-detail" id="scoring">
    <h1>Scope and scores</h1>
    <p>{model.collection.state} collection · {totals.total} configuration results. The scores exclude informational and unassessed results and all compromise indicators. Decisions change open work only.</p>
    <div className="brief-stat-grid">
      {measures.map(([label, rate, population, text]) => <button className="card" key={label}
        onClick={() => inspect(label, population)}>
        <span>{label}</span><strong>{rate ? briefPercent(rate) : population.length}</strong>
        <small>{rate && rate.denominator > 0 && rate.numerator + ' of ' + rate.denominator + '. '}{text}</small>
      </button>)}
    </div>
    {breakdown.length > 0 && <details className="card">
      <summary>Result counts</summary>
      <p>Open critical findings can overlap the status counts. Decisions affect only open work.</p>
      <div className="flex">{breakdown.map(([key,label,population]) => <button key={key} className="btn"
        disabled={!population.length} onClick={() => inspect(label,population)}>{label} ({population.length})</button>)}</div>
    </details>}
    {id && <div className="card">
      <div className="brief-heading"><h2>Framework coverage</h2>
        <select aria-label="Headline framework" value={id}
          onChange={e => navigate('briefing',{brief:'scores', framework:e.target.value},true)}>
          {stats.frameworks.map(key => <option key={key} value={key}>{data.frameworks.find(fw => fw.id === key)?.full || key}</option>)}
        </select>
      </div>
      <p>{briefPercent(ratio)} · {ratio.numerator} of {ratio.denominator} scored checks passed across {rows.length} mapped results. Mappings alone cannot establish compliance.</p>
      {quick.length > 0 && <p>{quick.length} quick wins. If all passed, coverage would be {Math.round(100*(ratio.numerator+quick.length)/ratio.denominator)}%.</p>}
      <div className="flex">
        <button className="shell-link" onClick={() => inspect('Framework results',rows)}>View mapped checks</button>
        <button className="shell-link" onClick={() => navigate('compliance',{scope:{id,visible:[id]}})}>Open framework</button>
      </div>
    </div>}
    {showCard('posture-score-card') && <SecureScorePanel scores={data.score || []}/>}
  </section>;
}

function SecureScorePanel({scores}) {
  const number = value => value == null || String(value).trim() === '' || !Number.isFinite(Number(value)) ? null : Number(value);
  const points = value => number(value) ?? 'Unavailable';
  const percent = value => number(value) === null ? 'Unavailable' : number(value) + '%';
  const current = scores[0] || {};
  const samples = scores.filter(s => s.CreatedDateTime && Number.isFinite(Date.parse(s.CreatedDateTime)) && number(s.Percentage) !== null)
    .sort((a,b) => Date.parse(a.CreatedDateTime)-Date.parse(b.CreatedDateTime));
  const line = samples.map((s,i) => [100 * i / Math.max(samples.length-1,1), 32 - .3 * number(s.Percentage)].join(',')).join(' ');
  return <section className="card">
    <h2>Microsoft Secure Score</h2>
    <p><strong>{percent(current.Percentage)}</strong> · {points(current.CurrentScore)} of {points(current.MaxScore)} points · Peer average {percent(current.AverageComparativeScore)}</p>
    <p>Microsoft-managed {points(current.MicrosoftScore)} · Customer-earned {points(current.CustomerScore)}</p>
    {current.CreatedDateTime && <p>Published {current.CreatedDateTime}</p>}
    {samples.length > 1 ? <details>
      <summary>Microsoft score history ({samples.length})</summary>
      <svg aria-hidden="true" viewBox="-2 -2 104 38" width="260" style={{maxWidth:'100%'}}>
        <polyline fill="none" stroke="var(--accent)" strokeWidth="1.25" points={line}/>
      </svg>
      {samples.map((s,i) => <p key={i}>{s.CreatedDateTime} · {percent(s.Percentage)}</p>)}
    </details> : <p>Insufficient dated Secure Score history for a trend.</p>}
  </section>;
}

function BriefAreas({model, inspect, showCard}) {
  const topics = reportViews.areas(model);
  const domains = [...new Set(model.findings.map(r => r.domain))];
  const detail = (title, rows, tile) => {
    const stats = ReportModel.summarize(rows);
    const unassessed = ['Unknown','Skipped','NotLicensed','NotApplicable'].filter(s => stats.counts[s]);
    const worst = rows.filter(r => ['Fail','Warning'].includes(r.status))
      .sort((a,b) => (PT_SEV_RANK[a.severity] ?? 9) - (PT_SEV_RANK[b.severity] ?? 9))[0];
    return <section className="card" key={title}>
      <h3>{title}</h3>
      {tile && <p><strong>{tile.verdict}</strong> {tile.reason}</p>}
      {tile?.metric?.value != null && <p>{tile.metric.value} {tile.metric.unit}</p>}
      {tile?.missingSections.length > 0 && <p>Missing sections · {tile.missingSections.join(', ')}</p>}
      {tile?.incomplete.length > 0 && <p>Incomplete · {tile.incomplete.join(', ')}</p>}
      <p>{stats.counts.Pass} pass · {stats.counts.Fail} fail · {stats.counts.Warning} warning · {stats.counts.Review} review · {stats.counts.Info} info</p>
      {worst && <p>Highest gap severity · {worst.severity || 'Unrated'}</p>}
      {unassessed.map(s => <button key={s} className="shell-link" onClick={() => inspect(title+' · '+s, rows.filter(r => r.status === s))}>{s} ({stats.counts[s]})</button>)}
      {rows.length > 0 && <button className="shell-link" onClick={() => inspect(title, rows)}>Explore {briefCheckCount(rows.length)} <ShellIcon name="forward"/></button>}
    </section>;
  };
  return <section className="brief-detail" id="overview">
    <h1>Areas and domains</h1>
    <p>{model.collection.state} collection. A result can support several areas. Area totals may overlap.</p>
    {showCard('posture-tiles') && <div className="brief-stat-grid">{topics.map(({id,label,ids}) => detail(label, ids.map(model.get),
      ptDeriveTile(PT_TILE_DEFS.find(def => def.id === id), {...model.data, findings:model.findings})))}</div>}
    <h2>Domains</h2>
    <div className="brief-stat-grid">{domains.map(domain => detail(domain || 'Unspecified domain', model.byDomain(domain)))}</div>
  </section>;
}

function Investigation({hunt, openFinding, navigate}) {
  const ids = hunt.rows.map(r => r.instanceId);
  return <section className="brief-detail" id="compromise-indicators">
    <h1>Compromise indicators</h1>
    <p>{hunt.hits.length} flagged · {hunt.clean} clear within scope · {hunt.unavailable} not evaluated</p>
    <p>Results cover only the checks and observation windows shown. These checks are excluded from configuration scores and the remediation plan.</p>
    {hunt.partial && <p className="shell-warning">Some compromise collectors could not complete.</p>}
    {!ids.length && <button className="shell-link" onClick={() => navigate('assessment',{tab:'collection'})}>No recorded checks · View collection</button>}
    {hunt.rows.map(row => {
      const {samples, total} = ReportBriefing.events(row);
      const keys = [...new Set(samples.flatMap(s => Object.keys(s || {})))];
      return <details key={row.instanceId} className="card" open={row.status !== 'Pass'}>
        <summary>{row.status} · {row.setting}</summary>
        <p>{row.checkId} · {row.severity} · {row.current}</p>
        {row.evidence?.limitations && <p>{row.evidence.limitations}</p>}
        {row.remediation && <p>{row.remediation}</p>}
        {total !== null && <p>Showing {samples.length} of {total} events{total > samples.length && '. See the collector CSV for the full list.'}</p>}
        {keys.length > 0 && <div className="table-wrap" tabIndex="0" role="region" aria-label="Sample events">
          <table><thead><tr>{keys.map(k => <th key={k} scope="col">{k}</th>)}</tr></thead>
            <tbody>{samples.map((sample,i) => <tr key={i}>{keys.map(k => <td key={k}>{String(sample?.[k] ?? '')}</td>)}</tr>)}</tbody>
          </table>
        </div>}
        <button className="shell-link" onClick={() => openFinding(row.instanceId,'evidence',ids)}>
          View evidence {row.sourceRef && '· ' + row.sourceRef.fileName + ' · record ' + row.sourceRef.ordinal}
        </button>
      </details>;
    })}
  </section>;
}
