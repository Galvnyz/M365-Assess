function BriefScores({model, stats, inspect, navigate, route, showCard}) {
  const {totals, data} = model;
  const id = stats.frameworks.includes(route.framework) ? route.framework : stats.frameworks[0];
  const rows = id ? model.byFramework(id) : [];
  const ratio = ReportModel.summarize(rows).observed;
  const mapped = new Set(rows);
  const quick = stats.quick.filter(r => mapped.has(r));
  // Without unlicensed checks this rate equals the observed one, so it is left out.
  const unlicensed = totals.scored > 0 && totals.counts.NotLicensed > 0;
  const drag = totals.observed.percent - totals.withUnlicensed.percent;
  const measures = [
    ['Observed pass rate', totals.observed, stats.observed, 'Counts passes, failures and warnings.'],
    ['Pass rate with reviews', totals.readiness, stats.readiness, 'Includes manual reviews without counting them as passes.'],
    ...(unlicensed ? [['Pass rate with unlicensed checks', totals.withUnlicensed, stats.withUnlicensed,
      'Includes checks this tenant has no license for, without counting them as passes.' +
      (drag > 0 ? ' ' + drag + (drag === 1 ? ' point' : ' points') + ' below the observed rate.' : '')]] : []),
    ['Quick wins', null, stats.quick, 'Failed checks estimated to take less effort to fix.'],
    ['Not licensed', null, stats.licensed, 'The required license was unavailable.'],
    ['Pending reviews', null, stats.manual, 'Checks still awaiting manual confirmation.'],
  ];
  const breakdown = [
    ['kpi-critical', 'Open critical findings', model.open.filter(r => r.severity === 'critical')],
    ['kpi-fails', 'Failed checks', model.byStatus('Fail')],
    ['kpi-warnings', 'Warnings', model.byStatus('Warning')],
    ['kpi-passing', 'Passing checks', model.byStatus('Pass')],
    ['briefing-stats', 'Manual reviews', model.byStatus('Review')],
    ['briefing-stats', 'Information only', model.byStatus('Info')],
    ['kpi-notassessed', 'Not assessed', stats.unassessed],
  ].filter(([key]) => showCard(key));
  return <section className="brief-detail" id="scoring">
    <h1>Scope and scores</h1>
    <p>{unlicensed ? 'All three rates use the same passing checks. The second adds manual reviews and the third adds checks that need another license. No rate measures compliance.'
      : 'Both rates use the same passing checks. Only the second includes manual reviews. Neither rate measures compliance.'}</p>
    <ResultGuide/>
    <div className="brief-stat-grid">
      {measures.map(([label, rate, population, text]) => <button className="card" key={label}
        onClick={() => inspect(label, population)}>
        <span>{label}</span><strong>{rate ? briefPercent(rate) : population.length}</strong>
        <small>{rate && rate.denominator > 0 && rate.numerator + ' of ' + rate.denominator + '. '}{text}</small>
      </button>)}
    </div>
    {breakdown.length > 0 && <details className="card">
      <summary>Result counts</summary>
      <p>{totals.total} configuration results. Informational and unassessed checks stay out of {unlicensed ? 'the rates, apart from unlicensed checks in the third' : 'both rates'}. Critical findings overlap the status counts. Decisions affect open work only.</p>
      <div className="flex">{breakdown.map(([,label,population]) => <button key={label} className="btn"
        disabled={!population.length} onClick={() => inspect(label,population)}>{label} ({population.length})</button>)}</div>
    </details>}
    {id && <div className="card">
      <div className="brief-heading"><h2>Pass rate for mapped checks</h2>
        <select aria-label="Headline framework" value={id}
          onChange={e => navigate('briefing',{brief:'scores', framework:e.target.value},true)}>
          {stats.frameworks.map(key => <option key={key} value={key}>{data.frameworks.find(fw => fw.id === key)?.full || key}</option>)}
        </select>
      </div>
      <p>{ratio.denominator ? briefPercent(ratio) + ' · ' + ratio.numerator + ' of ' + ratio.denominator + ' scored checks passed.'
        : 'No scored checks.'} {rows.length} results mapped to this framework.</p>
      {quick.length > 0 && <p>If {quick.length === 1 ? 'the quick win' : 'all ' + quick.length + ' quick wins'} passed, the pass rate would be {Math.round(100*(ratio.numerator+quick.length)/ratio.denominator)}%.</p>}
      {rows.length > 0 && <div className="flex">
        <button className="shell-link" onClick={() => inspect('Framework results',rows)}>View mapped checks</button>
        <button className="shell-link" onClick={() => navigate('compliance',{scope:{id}})}>Open framework</button>
      </div>}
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
    const unassessed = ReportModel.unassessedOutcomes.filter(s => stats.outcomes[s]);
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
      {unassessed.map(s => <button key={s} className="shell-link" onClick={() => inspect(title+' · '+ReportModel.statusLabel(s), rows.filter(r => r.outcome === s))}>{ReportModel.statusLabel(s)} ({stats.outcomes[s]})</button>)}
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

// Compromise indicator events arrive as generic rows (Time, Actor, Target,
// Detail, ...). These helpers turn them into a table a person can scan:
// UTC times in one format, newest first, and no column that is empty,
// identical on every row, or only repeats what the Detail sentence says.
const HUNT_LABELS = {Time:'Time (UTC)', Detail:'What happened', Actor:'Done by', Target:'Target', IpAddress:'IP address'};
const HUNT_ORDER = ['Time','Detail','Actor','Target','IpAddress'];
// The Detail sentence already says where the mail goes and what kind of place that is.
const HUNT_HIDDEN = ['Destination','Addresses','Deliveries'];

function huntTime(value) {
  const text = String(value ?? '').trim();
  if (!text) return null;
  let ms = NaN;
  const iso = /^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}/.test(text);
  // Older collectors wrote US-format UTC with no zone marker.
  const us = text.match(/^(\d{1,2})\/(\d{1,2})\/(\d{4})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(AM|PM)?$/i);
  if (iso) ms = Date.parse(/(Z|[+-]\d{2}:?\d{2})$/i.test(text) ? text : text.replace(' ','T') + 'Z');
  else if (us) {
    let hour = Number(us[4]) % (us[7] ? 12 : 24);
    if (us[7]?.toUpperCase() === 'PM') hour += 12;
    ms = Date.UTC(Number(us[3]), Number(us[1]) - 1, Number(us[2]), hour, Number(us[5]), Number(us[6] || 0));
  }
  return Number.isFinite(ms) ? ms : null;
}

const huntStamp = ms => new Date(ms).toISOString().slice(0,16).replace('T',' ');

function huntTable(samples) {
  const rows = samples.filter(s => s && typeof s === 'object');
  const text = (row,key) => String(row?.[key] ?? '').trim();
  const keys = [...new Set(rows.flatMap(Object.keys))].filter(key => !HUNT_HIDDEN.includes(key))
    .sort((a,b) => (HUNT_ORDER.indexOf(a) + 1 || 99) - (HUNT_ORDER.indexOf(b) + 1 || 99));
  const same = [];
  const columns = keys.filter(key => {
    const values = rows.map(row => text(row,key));
    if (values.every(v => !v)) return false;
    if (key !== 'Time' && key !== 'Detail' && rows.length > 1 && values.every(v => v === values[0])) {
      same.push([HUNT_LABELS[key] || key, values[0]]);
      return false;
    }
    if (key === 'Target' && keys.includes('Detail')) {
      const covered = rows.every(row => text(row,'Target').split(/,\s*/).filter(Boolean)
        .every(part => text(row,'Detail').includes(part.replace(/^(application|service principal) /,'').replace(/^'|'$/g,''))));
      if (covered) return false;
    }
    return true;
  });
  const times = rows.map(row => huntTime(row.Time));
  const order = rows.map((row,i) => i);
  if (times.every(t => t !== null)) order.sort((a,b) => times[b] - times[a]);
  return {
    columns, same,
    rows: order.map(i => columns.map(key => key === 'Time' && times[i] !== null ? huntStamp(times[i]) : text(rows[i],key))),
  };
}

function huntParse(row) {
  let evidence = row.evidence?.raw;
  for (let i = 0; i < 2 && typeof evidence === 'string'; i++) {
    try { evidence = JSON.parse(evidence); } catch { evidence = null; }
  }
  return evidence && typeof evidence === 'object' ? evidence : null;
}

// One plain sentence for what the check found and how much it examined.
function huntHeadline(row, evidence, total) {
  const coverage = evidence?.coverage;
  const span = evidence?.window ? String(evidence.window) : '';
  const scope = !span ? '' : /^(the|in) /.test(span) ? ' in ' + span.replace(/^in /,'') : ' in the ' + span;
  let found;
  if (row.status === 'Pass') found = 'Nothing found' + scope + '.';
  else if (total !== null && total > 0) found = total + (total === 1 ? ' event' : ' events') + ' found' + scope + '.';
  else return row.current;
  if (!coverage || !Number.isFinite(coverage.total) || !coverage.scope) return found;
  const examined = coverage.complete
    ? (coverage.total === 1 ? 'Coverage was complete.' : 'Examined all ' + coverage.total + ' ' + coverage.scope + '.')
    : 'Examined only ' + coverage.examined + ' of ' + coverage.total + ' ' + coverage.scope + ', so more may exist.';
  return found + ' ' + examined;
}

function Investigation({hunt, openFinding, navigate}) {
  const ids = hunt.rows.map(r => r.instanceId);
  return <section className="brief-detail" id="compromise-indicators">
    <h1>Compromise indicators</h1>
    <p>{hunt.hits.length} flagged · {hunt.clean} clear within scope · {hunt.unavailable} not evaluated</p>
    <p>Flagged activity is a potential sign of compromise, not proof. Results cover only the checks and observation windows shown. These checks are excluded from configuration scores and the remediation plan.</p>
    {hunt.partial && <p className="shell-warning">Some compromise collectors could not complete.</p>}
    {!ids.length && <button className="shell-link" onClick={() => navigate('assessment',{tab:'collection'})}>No recorded checks · View collection</button>}
    {hunt.rows.map(row => {
      const {samples, total} = ReportBriefing.events(row);
      const evidence = huntParse(row);
      const table = huntTable(samples);
      const flagged = row.status === 'Fail' || row.status === 'Warning';
      return <details key={row.instanceId} className="card hunt-card" open={row.status !== 'Pass'}>
        <summary>{ReportModel.resultLabel(row)} · {row.setting}</summary>
        <p className="hunt-lead">{huntHeadline(row, evidence, total)}</p>
        {flagged && row.rationale && <div className="hunt-part"><h3>Why it matters</h3><p>{row.rationale}</p></div>}
        {row.remediation && <div className="hunt-part"><h3>{flagged ? 'What to do' : 'Next step'}</h3><p>{row.remediation}</p></div>}
        {table.columns.length > 0 && <div className="hunt-part">
          <h3>Events</h3>
          {total !== null && total > samples.length && <p>Showing {samples.length} of {total}. The full list is in the collector CSV in the assessment folder.</p>}
          {table.same.length > 0 && <p className="hunt-same">Every event · {table.same.map(([k,v]) => k + ': ' + v).join(' · ')}</p>}
          <TableWrap tabIndex="0" role="region" aria-label={row.setting + ' events'}>
            <table className="hunt-table"><thead><tr>{table.columns.map(k => <th key={k} scope="col" className={'hunt-' + k.toLowerCase()}>{HUNT_LABELS[k] || k}</th>)}</tr></thead>
              <tbody>{table.rows.map((cells,i) => <tr key={i}>{cells.map((v,j) => <td key={j} className={'hunt-' + table.columns[j].toLowerCase()}>{v || '—'}</td>)}</tr>)}</tbody>
            </table>
          </TableWrap>
        </div>}
        {(row.evidence?.limitations || row.checkId) && <details className="hunt-scope">
          <summary>Scope and limits</summary>
          {row.evidence?.limitations && <p>{row.evidence.limitations}</p>}
          <p>{row.checkId} · {row.severity || 'Unrated'} severity</p>
        </details>}
        <button className="shell-link" onClick={() => openFinding(row.instanceId,'evidence',ids)}>
          View evidence {row.sourceRef && '· ' + row.sourceRef.fileName + ' · record ' + row.sourceRef.ordinal}
        </button>
      </details>;
    })}
  </section>;
}

// The Briefing for a run that collected compromise indicators and no
// configuration checks. Configuration scores would all read zero or
// Unavailable, so the page leads with what the hunt found instead.
function huntLookback(rows) {
  const days = rows.map(row => String(huntParse(row)?.window || '').match(/last (\d+) days?/i))
    .filter(Boolean).map(m => Number(m[1]));
  return days.length ? Math.max(...days) : null;
}

function HuntBriefing({hunt, show, navigate}) {
  const rank = row => (row.status === 'Fail' ? 0 : 10) + (PT_SEV_RANK[row.severity] ?? 9);
  const flagged = [...hunt.hits].sort((a,b) => rank(a) - rank(b));
  const days = huntLookback(hunt.rows);
  const examined = hunt.rows.length;
  const title = {
    detected: briefCheckCount(hunt.hits.length).replace(/ checks?$/, '') + ' of ' + briefCheckCount(examined) + ' flagged potential signs of compromise',
    inconclusive: 'Compromise checks were inconclusive',
    clear: 'No signs of compromise found in the checks performed',
  }[hunt.state];
  const summary = {
    detected: 'Each flagged check lists the events behind it. Confirm whether each change was expected before treating it as an incident.',
    inconclusive: 'Some checks could not examine everything, so a missing result here is not a clean result.',
    clear: 'A clean result covers only what each check examined. It is not proof that the tenant is uncompromised.',
  }[hunt.state];
  const tiles = [
    ['Flagged', hunt.hits.length, hunt.hits.length ? hunt.hits.filter(r => r.status === 'Fail').length + ' strong · ' + hunt.hits.filter(r => r.status === 'Warning').length + ' to review' : 'No activity flagged'],
    ['Clear', hunt.clean, 'Nothing found within scope'],
    ['Not evaluated', hunt.unavailable, hunt.unavailable ? 'Could not be examined fully' : 'Every check ran'],
    ['Lookback', days ? days + ' days' : 'Current state', days ? 'Audit log window; mailbox and risk checks read current state' : 'Checks read current settings'],
  ];
  return <section className="brief-home hunt-home">
    <div className={'card brief-lead hunt-hero ' + hunt.state}>
      <div className="brief-story">
        <p className="eyebrow">Compromise assessment</p>
        <h1>{title}</h1>
        <p>{summary}</p>
        {hunt.partial && <p className="shell-warning">Some compromise collectors could not complete.</p>}
        <div className="flex">
          <button className="btn primary" onClick={() => show('hunt')}>Review all indicators <ShellIcon name="forward"/></button>
        </div>
      </div>
    </div>
    <section>
      <div className="brief-heading"><h2>Results</h2></div>
      <div className="brief-strip">
        {tiles.map(([label, value, note]) => <button key={label} onClick={() => show('hunt')}>
          <span>{label}</span><strong>{value}</strong><small>{note}</small>
        </button>)}
      </div>
    </section>
    {flagged.length > 0 && <section>
      <div className="brief-heading"><h2>Most serious first</h2></div>
      <ol className="hunt-list">
        {flagged.slice(0,5).map(row => {
          const {total} = ReportBriefing.events(row);
          return <li key={row.instanceId}><button onClick={() => show('hunt')}>
            <span className={'hunt-badge ' + row.status.toLowerCase()}>{row.status === 'Fail' ? 'Strong signal' : 'Review'}</span>
            <strong>{row.setting}</strong>
            <small>{[row.severity && row.severity[0].toUpperCase() + row.severity.slice(1) + ' severity', total !== null && total + (total === 1 ? ' event' : ' events')].filter(Boolean).join(' · ')}</small>
          </button></li>;
        })}
      </ol>
      {flagged.length > 5 && <button className="shell-link" onClick={() => show('hunt')}>{flagged.length - 5} more flagged <ShellIcon name="forward"/></button>}
    </section>}
    <p className="hunt-note">This run collected compromise indicators only, so there are no configuration scores. Run the full assessment for posture and compliance results.</p>
    <div className="flex brief-links">
      <button className="shell-link" onClick={() => navigate('assessment',{tab:'collection'})}>What was collected</button>
    </div>
  </section>;
}
