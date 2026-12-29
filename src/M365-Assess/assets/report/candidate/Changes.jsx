// Both the view and CSV use the production comparator rows. The per-record
// index is optional. Never infer unchanged checks from absence in the change list.
const ReportChanges = (() => {
  const cache = new WeakMap();
  const labels = {
    Regressed: 'Regressed', AssuranceLost: 'Assurance lost', Improved: 'Improved', Modified: 'Modified',
    New: 'New', Removed: 'Removed', SchemaNew: 'Added to registry', SchemaRemoved: 'Removed from registry',
    CheckChanged: 'Checked differently', LeftWindow: 'No longer in the log window',
  };
  const basisLabels = {
    Occurrence: 'Repeated setting · paired by occurrence, identity uncertain',
    Rename: 'Renamed setting · paired as the only remaining records for this check',
    Setting: 'Matched by base check and setting',
    Ambiguous: 'Multiple possible matches · left unpaired',
    Unmatched: 'No matching record in the baseline',
    Decision: 'Assessor decision · matched by scope',
    PriorOnly: 'Previous assessment only',
    Unverified: 'Record link unavailable',
  };
  const text = value => typeof value === 'object' && value !== null ? JSON.stringify(value) : String(value ?? '');
  const label = type => Object.hasOwn(labels, type) ? labels[type] : 'Other change';
  // The note carries the version that changed the check.
  const name = change => change.Note || label(change.ChangeType);
  const describe = basis => Object.hasOwn(basisLabels, basis) ? basisLabels[basis] : basisLabels.Unverified;
  const scope = (id, setting) => JSON.stringify([String(id).replace(/\.\d+$/, '').toUpperCase(), setting]);
  function only(map, key, value) {
    map.set(key, map.has(key) ? null : value);
  }

  function index(model) {
    if (cache.has(model)) return cache.get(model);
    const extras = model.data.reportExtras;
    const drift = extras?.schemaVersion === '1.0' ? extras.drift : null;
    const changes = Array.isArray(drift?.changes) && !drift.unsupported ? drift.changes : [];
    const ids = new Map(), byScope = new Map(), pairs = new Map(), byChange = new Map();
    const history = new Map();
    for (const source of model.sources) if (source?.fileName) only(ids, source.fileName.toLowerCase(), source.sourceId);
    for (const row of [...model.findings, ...model.indicators]) only(byScope, scope(row.checkId, row.setting), row);
    for (const match of Array.isArray(drift?.matches) ? drift.matches : []) {
      if (typeof match?.fileName !== 'string' || !Number.isSafeInteger(match.ordinal)) continue;
      const sourceId = ids.get(match.fileName.toLowerCase());
      const row = sourceId && model.byRecord(sourceId, match.ordinal);
      if (!row || row.checkId !== match.checkId || row.setting !== match.setting) continue;
      only(pairs, row.instanceId, {match, row});
      if (Number.isSafeInteger(match.changeIndex)) only(byChange, match.changeIndex, row);
    }
    for (const pair of pairs.values()) {
      if (!pair) continue;
      const {match, row} = pair;
      const i = match.changeIndex;
      if (i === null && ['Setting', 'Rename', 'Occurrence'].includes(match.basis)) {
        history.set(row.instanceId, {...pair, basis: match.basis, unchanged: true});
      } else if (byChange.get(i) === row) {
        const change = changes[i];
        if (!change || change.CheckId !== row.checkId || change.Setting !== row.setting ||
            change.CurrentStatus !== row.status || text(change.CurrentValue) !== text(row.current)) {
          byChange.delete(i);
        }
      }
    }
    const decisions = new Map();
    const all = changes.map((change, i) => {
      const decision = change.Category === 'Assessor decision';
      const priorOnly = ['Removed', 'SchemaRemoved'].includes(change.ChangeType);
      const linked = decision ? byScope.get(scope(change.CheckId, change.Setting)) : byChange.get(i);
      const pair = linked && pairs.get(linked.instanceId);
      const row = !priorOnly && (decision || pair) ? linked : null;
      const match = row && !decision ? pair.match : null;
      const basis = priorOnly ? 'PriorOnly' : decision && row ? 'Decision' : match?.basis || 'Unverified';
      const entry = {change, i, row, match, basis};
      if (row) (decision ? decisions : history).set(row.instanceId, entry);
      return entry;
    });
    const result = {drift, all, history, decisions};
    cache.set(model, result);
    return result;
  }
  function select(model, route = {}) {
    const source = index(model);
    const query = (route.changeQuery || '').trim().toLowerCase();
    const rows = source.all.filter(({change, match}) =>
      (!route.changeType || change.ChangeType === route.changeType) &&
      (!query || [change.CheckId, change.Setting, change.Section, change.Category, change.PreviousValue,
        change.CurrentValue, change.PreviousStatus, change.CurrentStatus, change.Note, match?.previousSetting]
        .some(value => text(value).toLowerCase().includes(query))));
    return {...source, rows};
  }
  function csv(rows) {
    const headers = ['CheckId', 'Setting', 'Section', 'Category', 'ChangeType', 'PreviousStatus',
      'CurrentStatus', 'PreviousValue', 'CurrentValue'];
    function quote(cell) {
      const raw = text(cell);
      const safe = /^[\t\r\n]|^\s*[=+@-]/.test(raw) ? "'" + raw : raw;
      return '"' + safe.replace(/"/g, '""') + '"';
    }
    return [[...headers, 'Pairing', 'PreviousCheckId', 'PreviousSetting', 'Note'],
      ...rows.map(({change, basis, match}) => [
        ...headers.map(key => change[key]), basis, match?.previousCheckId, match?.previousSetting, change.Note,
      ])].map(fields => fields.map(quote).join(',')).join('\r\n');
  }
  return {index, select, text, label, name, describe, csv};
})();

function ChangeTrend({data}) {
  const samples = data.trendOptIn === true && Array.isArray(data.trendData) ? data.trendData : [];
  if (samples.length < 2) return <div className="change-trend-note">
    {data.trendOptIn ? 'Trends require at least two saved assessments for this tenant.'
      : 'Trend history was not included. A future report can show trends from saved assessments.'}
  </div>;
  const mix = [['pass', 'Pass'], ['warn', 'Warning'], ['fail', 'Fail'], ['review', 'Review'], ['info', 'Info'],
    ['skipped', 'Skipped'], ['unknown', 'Unknown or not collected'], ['notApplicable', 'Not applicable'], ['notLicensed', 'Not licensed']];
  return <section className="card change-trend">
    <h2>Assessment trend</h2>
    <p>Aggregate results across {samples.length} saved assessments. The checks in scope may vary.</p>
    {samples.map((item, i) => {
      const other = item.total - mix.reduce((n, [key]) => n + (item[key] || 0), 0);
      return <div className="change-snapshot" key={i}>
        <div><strong>{item.label || 'Snapshot'}</strong><small>{item.savedAt} · {item.version || 'Version unavailable'}</small></div>
        <div><strong>{item.total} observations</strong>
          <div className="change-strip" aria-hidden="true">{mix.map(([key]) => item[key] > 0 &&
            <span key={key} className={'change-' + key} style={{flex: item[key]}}/>)}
            {other > 0 && <span style={{flex: other}}/>}</div>
          <small>{mix.filter(([key]) => item[key] != null).map(([key, name]) => name + ' ' + item[key])
            .concat(other > 0 ? ['Other ' + other] : []).join(' · ')}</small>
        </div>
      </div>;
    })}
  </section>;
}

function ChangeHeading({drift, model}) {
  if (model.data.redacted) return <p>Changed check results are left out of this redacted copy.</p>;
  if (!drift) return <p>No comparison baseline was recorded for this assessment.</p>;
  if (drift.unsupported || !Array.isArray(drift.changes)) return <p role="status">
    {drift.unsupported === 'TenantMismatch' ? 'The baseline belongs to another tenant. Comparison was skipped.'
      : 'This baseline cannot be compared. No history is available.'}
  </p>;
  const differently = drift.changes.filter(change => change.ChangeType === 'CheckChanged').length;
  const updated = drift.previousVersion && drift.currentVersion && drift.previousVersion !== drift.currentVersion;
  return <div className="change-heading">
    <strong>{drift.mode === 'automatic' ? 'Automatic baseline' : 'Baseline'} · {drift.label || 'Label unavailable'}</strong>
    <span>{drift.timestamp || 'Baseline date unavailable'}</span>
    {updated && <p role="note">
      This run used version {drift.currentVersion} of the assessment tool, the baseline version {drift.previousVersion}.
      {differently === 1 && ' 1 entry comes from a check that works differently now, so it may not be a change in the tenant.'}
      {differently > 1 && ' ' + differently + ' entries come from checks that work differently now, so they may not be changes in the tenant.'}
    </p>}
    {(drift.previousRegistryVersion || drift.currentRegistryVersion) &&
      <span>Registry {drift.previousRegistryVersion || 'unknown'} → {drift.currentRegistryVersion || 'unknown'}</span>}
    {(Array.isArray(drift.sectionsNotCompared) ? drift.sectionsNotCompared : []).map((note, i) => <p key={i} role="note">
      {note?.ranIn === 'baseline' ? (note.section || 'A section') + ' was not run this time; '
        : (note?.section || 'A section') + ' was not in the baseline; '}
      {Number(note?.checks) || 0} {Number(note?.checks) === 1 ? 'check' : 'checks'} not compared.
    </p>)}
    {drift.incomplete && <p className="shell-warning">Comparison is incomplete. Missing records may reflect gaps in collection.</p>}
  </div>;
}

function ChangeDetail({entry}) {
  const {basis, change, match, row, unchanged} = entry;
  const value = v => v == null ? 'Unavailable' : v === '' ? 'Empty' : ReportChanges.text(v);
  const previous = unchanged ? match.previousValue : change.PreviousValue;
  const current = unchanged ? row.current : change.CurrentValue;
  const before = ReportModel.statusLabel(unchanged ? match.previousStatus : change.PreviousStatus);
  const recorded = unchanged ? row.status : change.CurrentStatus;
  const after = row && recorded ? ReportModel.resultLabel(row) : ReportModel.statusLabel(recorded);
  return <div className="change-detail">
    <small>{ReportChanges.describe(basis)}</small>
    {change?.ChangeType === 'AssuranceLost' &&
      <p>The previous assessment verified a pass. The current assessment cannot confirm whether the control still holds.</p>}
    {change?.ChangeType === 'CheckChanged' &&
      <p>This check works differently since the baseline was made. The difference can come from the check and not from the tenant.</p>}
    {change?.ChangeType === 'LeftWindow' &&
      <p>This check searches a log. The events in the baseline are now older than the period it searches. That does not mean they were dealt with.</p>}
    {basis === 'Rename' && <p>Previous setting · {match.previousSetting}</p>}
    <div className="change-values">
      <div><strong>Baseline {before && '· ' + before}</strong>
        <div>{['New','SchemaNew'].includes(change?.ChangeType) ? 'No matching record' : value(previous)}</div>
      </div>
      <div><strong>Current {after && '· ' + after}</strong>
        <div>{basis === 'PriorOnly' ? 'No matching record' : value(current)}</div>
      </div>
    </div>
  </div>;
}

function FindingHistory({model, row}) {
  const {drift, history, decisions} = ReportChanges.index(model);
  const entry = history.get(row.instanceId);
  const decision = decisions.get(row.instanceId);
  return <section className="change-history">
    <ChangeHeading {...{drift,model}}/>
    {drift && !drift.unsupported && <>
      {entry ? <>
        <h3>{entry.unchanged ? 'Unchanged' : ReportChanges.name(entry.change)}</h3>
        <ChangeDetail entry={entry}/>
      </> : <p>No verified match for this observation. Aggregate trends cannot establish per-check history.</p>}
      {decision && <><h3>Assessor decision changed</h3><ChangeDetail entry={decision}/></>}
    </>}
  </section>;
}

function ChangesPage({model, route, navigate, openFinding}) {
  const {drift, all, rows} = ReportChanges.select(model, route);
  const types = new Map();
  for (const item of all) types.set(item.change.ChangeType, (types.get(item.change.ChangeType) || 0) + 1);
  const ids = [...new Set(rows.map(entry => entry.row?.instanceId).filter(Boolean))];
  const pages = Math.ceil(rows.length / 25);
  const page = Math.max(0, Math.min(pages - 1, route.changePage || 0));
  const shown = usePrintPage(page,25);
  const items = ReportInventoryChanges.index(model);
  function update(state) {
    navigate('changes', {...route, changePage: 0, ...state}, true);
  }
  function download() {
    const link = document.createElement('a');
    link.href = URL.createObjectURL(new Blob(['\uFEFF', ReportChanges.csv(rows)], {type:'text/csv;charset=utf-8'}));
    link.download = 'Assessment-Changes.csv';
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 1000);
  }
  return <section className="changes-page">
    <div><p className="eyebrow">Baseline comparison</p><h1>Changes</h1></div>
    <SpoEntry model={model} navigate={navigate} view="changes"/>
    <ChangeHeading {...{drift,model}}/>
    <InventoryChanges {...{model,route}} update={state => navigate('changes', {...route, ...state}, true)}/>
    {drift && !drift.unsupported && Array.isArray(drift.changes) && (all.length === 0 ?
      <p className="card">{drift.incomplete ? 'No changes reported in the available records.'
        : items ? 'No check has another result since this baseline.' : 'No changes since this baseline.'}</p>
      : <section className="card change-list">
        {items && <h2>Check results</h2>}
        <div className="flex change-types" role="group" aria-label="Change type">
          <button className="btn" aria-pressed={!route.changeType} onClick={() => update({changeType: ''})}>All {all.length}</button>
          {[...types].map(([type, count]) => <button key={type} className="btn" aria-pressed={route.changeType === type}
            onClick={() => update({changeType:type})}>{ReportChanges.label(type)} {count}</button>)}
        </div>
        <div className="flex">
          <input type="search" aria-label="Search changes" placeholder="Search checks, statuses and values"
            value={route.changeQuery || ''} onChange={e => update({changeQuery:e.target.value})}/>
          <button className="btn" onClick={download} disabled={!rows.length}>Export changes CSV</button>
        </div>
        <div className="flex">
          <strong role="status">{rows.length} of {all.length} changes</strong>
          {(route.changeQuery || route.changeType) && <button className="shell-link"
            onClick={() => update({changeQuery:'', changeType:''})}>Clear filters</button>}
        </div>
        {rows.slice(shown.page * shown.size, (shown.page + 1) * shown.size).map(entry => {
          const {change, row, i} = entry;
          return <details className="change-item" key={i}>
            <summary>
              <span className="change-name">
                <strong>{change.Setting || change.CheckId}</strong>
                <small>{change.CheckId}{change.Section && ' · ' + change.Section}</small>
              </span>
              <span className="change-label" data-change={change.ChangeType}>{ReportChanges.name(change)}</span>
              <span>{[ReportModel.statusLabel(change.PreviousStatus), row && change.CurrentStatus ? ReportModel.resultLabel(row) : ReportModel.statusLabel(change.CurrentStatus)].filter(Boolean).join(' → ') || 'Decision'}</span>
            </summary>
            <ChangeDetail entry={entry}/>
            {row && <button className="shell-link" onClick={() => openFinding(row.instanceId, 'history', ids)}>
              View finding history →
            </button>}
          </details>;
        })}
        <PrintLimit total={rows.length}/>
        {pages > 1 && <div className="flex change-pager">
          <button className="btn" disabled={!page} onClick={() => update({changePage:page - 1})}>Previous</button>
          {page + 1} of {pages}
          <button className="btn" disabled={page + 1 >= pages} onClick={() => update({changePage:page + 1})}>Next</button>
        </div>}
      </section>)}
    <ChangeTrend data={model.data}/>
  </section>;
}

reportViews.changes = ChangesPage;
reportViews.history = FindingHistory;
