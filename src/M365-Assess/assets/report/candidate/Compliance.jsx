// Definition-driven Compliance and finding mappings. A framework contains unique
// observations. A mapping is one observation/control pair, with its original
// profile list. The registry does not assign individual profiles to controls.
const ReportCompliance = (() => {
  const unique = items => [...new Set(items)];
  const strings = value => [].concat(value ?? []).filter(v => typeof v === 'string' && v);
  const own = (obj, key) => obj && Object.hasOwn(obj, key) ? obj[key] : undefined;
  const collator = new Intl.Collator('en', {numeric: true, sensitivity: 'base'});
  const memberships = row => unique([...strings(row.frameworks), ...Object.keys(row.fwMeta || {})]);
  const profiles = (row, id) => unique(strings(own(row.fwMeta, id)?.profiles));
  const controls = (row, id) => unique(strings(own(row.fwMeta, id)?.controlId)
    .flatMap(text => text.split(/[;,]/)).map(text => text.trim()).filter(Boolean));

  // Keep the original controls grouped, even if two frameworks use the same ID.
  // Only the visible page and its open drawer need a preview.
  // focus is the framework (and control) a scoped list came from, such as
  // "HIPAA · Fail": its codes lead unless a filter or search says otherwise.
  function controlPreview(model, row, filters = {}, query = '', focus = null) {
    const {order} = catalog(model);
    const words = query.toLowerCase().split(/\s+/).filter(Boolean);
    let best, total = 0;
    // Framework sets from PowerShell can arrive in a different order on replay.
    const position = id => order.get(id) ?? order.size;
    const ids = memberships(row).sort((a,b) => position(a) - position(b) || collator.compare(a,b));
    for (const id of ids) {
      const codes = controls(row, id);
      if (!codes.length) continue;
      total += codes.length;
      const selected = filters.framework?.includes(id) &&
        (!filters.profile?.length || profiles(row,id).some(p => filters.profile.includes(p)));
      // Prefer an exact code, then a partial code, the active filter and a framework name.
      const focused = focus?.framework === id;
      let code = focused && codes.includes(focus.control) ? focus.control : codes[0];
      let rank = selected ? 4 : focused ? 2 : 0;
      if (words.length) {
        if (words.some(w => id.toLowerCase().includes(w))) rank += 1;
        const exact = codes.find(c => words.includes(c.toLowerCase()));
        const found = exact || codes.find(c => words.some(w => c.toLowerCase().includes(w)));
        if (found) { code = found; rank += exact ? 16 : 8; }
      }
      if (!best || rank > best.rank) best = {id, code, rank};
    }
    return best && {...best, more: total - 1};
  }

  // Mirrors the shipping framework taxonomy, including the opaque STIG lookup.
  const prefixes = {
    'section-prefix': /^(\d+)/, 'family-letter-prefix': /^([A-Z]{2,3})/,
    'dot-prefix': /^([A-Z]+)\./, 'iso-clause-prefix': /^(A\.\d+)/,
    'hipaa-section': /^164\.(\d+)/, 'soc2-tsc-prefix': /^(CC|PI|[ACP](?=\d))/,
    'essential-eight-practice': /-P(\d+)/, 'scuba-service': /^(MS\.[A-Z]+)/,
    'article-prefix': /^Article\s+(\d+)/, 'nist-800-171-family': /^(\d+\.\d+)\./,
  };
  function family(def, code) {
    if (!code) return '';
    if (def.groupBy === 'control-lookup') return own(def.controlGroups, code) || '';
    if (def.groupBy === 'nist-800-171-family' && /^NFO/i.test(code)) return 'NFO';
    return own(prefixes, def.groupBy)?.exec(code)?.[1] || '';
  }

  // Honor the explicit tags only. A multi-selection includes any selected tag.
  // E5 only excludes all E3-compatible findings. See docs/reference/LEVELS.md.
  function tags(id, list) {
    const values = new Set(list);
    if (/^cis-m365-/.test(id)) {
      if (list.some(x => x.startsWith('E3'))) values.add('E3');
      else if (list.length) values.add('E5 only');
      for (const p of list) {
        if (p.includes('L1')) values.add('L1');
        if (p.includes('L2')) values.add('L2');
      }
    }
    if ((id === 'fedramp' || id.startsWith('nist-800-53')) && values.delete('Mod')) values.add('Moderate');
    return values;
  }
  function defaultTags(id) {
    if (id.startsWith('cis-m365-')) return ['E3', 'E5 only', 'L1', 'L2'];
    if (id.startsWith('cmmc')) return ['L1', 'L2', 'L3'];
    if (id === 'fedramp' || id.startsWith('nist-800-53')) return ['Low', 'Moderate', 'High'];
    return [];
  }

  // Index once per immutable model. Parse long control lists only on demand.
  const cache = new WeakMap();
  function catalog(model) {
    if (cache.has(model)) return cache.get(model);
    const data = model.data;
    const defs = new Map();
    for (const def of data.frameworks || []) if (def?.id) defs.set(def.id, def);
    const priority = unique([...strings(data.headlineFrameworks), ...defs.keys()]);
    const order = new Map(priority.map((id,i) => [id,i]));
    const include = id => { if (id && !defs.has(id)) defs.set(id, {id, full: id, unlisted: true}); };
    for (const row of model.findings) memberships(row).forEach(include);
    if (data.cmmcHandoff) include('cmmc');
    const initial = [...strings(data.headlineFrameworks), 'cis-m365-v7', 'cis-m365-v6'].find(id => defs.has(id))
      || defs.keys().next().value;
    const stats = new Map();
    function summary(id) {
      if (!stats.has(id)) stats.set(id, ReportModel.summarize(model.byFramework(id)));
      return stats.get(id);
    }
    const prepared = new Map();
    function mappings(id) {
      if (!prepared.has(id)) {
        const totals = new Map(defaultTags(id).map(label => [label, 0]));
        const entries = model.byFramework(id).map(row => {
          const labels = profiles(row, id);
          const keys = tags(id, labels);
          for (const key of keys) totals.set(key, (totals.get(key) || 0) + 1);
          const codes = controls(row, id);
          return {row, profiles: labels, tags: keys, codes: codes.length ? codes : ['']};
        });
        prepared.set(id, {entries, totals});
      }
      return prepared.get(id);
    }
    const index = {defs, initial, summary, mappings, order};
    cache.set(model, index);
    return index;
  }

  // Searches scope the displayed totals, drill-downs and full export together.
  function project(model, {id, selected = [], mode = 'families', query = ''}) {
    const index = catalog(model);
    const def = index.defs.get(id) || {id};
    const {entries, totals} = index.mappings(id);
    const search = query.trim().toLowerCase();
    const controlsMode = mode === 'controls';
    const groups = new Map();
    const matches = [];
    let mappingCount = 0;
    for (const entry of entries) {
      if (selected.length && !selected.some(key => entry.tags.has(key))) continue;
      const seen = new Set();
      const codes = [];
      for (const code of entry.codes) {
        const key = controlsMode ? code : family(def, code);
        const label = controlsMode ? code || 'Control ID unavailable'
          : own(def.groups, key) || key || (def.groupBy ? 'Other or ungrouped' : 'Ungrouped checks');
        if (search && !(key + ' ' + label).toLowerCase().includes(search)) continue;
        codes.push(code);
        if (seen.has(key)) continue;
        seen.add(key);
        if (!groups.has(key)) groups.set(key, {key, label, rows: []});
        groups.get(key).rows.push(entry.row);
      }
      if (codes.length) {
        mappingCount += codes.length;
        matches.push({...entry, codes});
      }
    }
    const buckets = [...groups.values()].map(group => ({...group, stats: ReportModel.summarize(group.rows)}));
    buckets.sort((a, b) => (!controlsMode && b.stats.counts.Fail - a.stats.counts.Fail)
      || collator.compare(a.key, b.key));
    const rows = matches.map(entry => entry.row);
    return {def, totals, selected, mode, query, matches, rows, mappingCount, buckets, stats: ReportModel.summarize(rows)};
  }

  function mappingRows(scope) {
    const {def, selected, mode, query} = scope;
    return scope.matches.flatMap(({row, codes, profiles}) => codes.map(code => ({
      Framework: def.id, ControlId: code, Family: family(def, code),
      Profiles: profiles.join('; '), CheckId: row.checkId, InstanceId: row.instanceId,
      Setting: row.setting, Status: row.outcome === 'NotCollected' ? ReportModel.resultLabel(row) : row.status, SelectedProfiles: selected.join('; '),
      View: mode, Search: query,
    })));
  }
  function attackParents(codes) {
    return unique(codes.map(code => code.split('.')[0]).filter(code => /^T\d{4}$/.test(code)));
  }
  function related(model, id, code, parent = false) {
    return catalog(model).mappings(id).entries
      .filter(entry => entry.codes.some(cid => cid === code || (parent && cid.startsWith(code + '.'))))
      .map(entry => entry.row);
  }

  // P9 consumes mappingRows. The standalone view also works in a moved HTML file.
  function csv(rows) {
    const keys = unique(rows.flatMap(row => Object.keys(row)));
    const cell = v => {
      let value = typeof v === 'object' && v !== null ? JSON.stringify(v) : String(v ?? '');
      if (/^[\s\u200B-\u200D]*[=+\-@]|^[\t\r\n]/.test(value)) value = "'" + value;
      return '"' + value.replaceAll('"', '""') + '"';
    };
    return '\uFEFF' + [keys, ...rows.map(row => keys.map(k => own(row, k)))]
      .map(row => row.map(cell).join(',')).join('\r\n');
  }
  function download(rows, name) {
    if (!rows.length) return;
    const url = URL.createObjectURL(new Blob([csv(rows)], {type: 'text/csv;charset=utf-8'}));
    const a = document.createElement('a');
    a.href = url;
    a.download = name;
    document.body.appendChild(a);
    try { a.click(); } finally {
      a.remove();
      setTimeout(() => URL.revokeObjectURL(url), 30000);
    }
  }
  function explore(navigate, rows, label, framework, control) {
    const focus = framework ? {framework, ...(control ? {control} : {})} : undefined;
    navigate('explore', {ids: rows.map(row => row.instanceId), title: label, label, focus});
  }
  return {catalog, project, mappingRows, related, attackParents, memberships, controls, profiles,
    family, csv, download, explore, controlPreview};
})();

function ComplianceWorkbook({data, row, onWorkbook}) {
  const file = data.xlsxFileName;
  const {privateRun,blocked} = ReportDelivery.boundary({data});
  const valid = !privateRun && !blocked && typeof file === 'string' && /^[^<>:"/\\|?*\x00-\x1f]+\.xlsx$/i.test(file);
  const objectives = row?.scf?.assessmentObjectives;
  const base = row?.checkId?.replace(/\.\d+$/, '');
  return <div className="cmp-workbook">
    {onWorkbook ? <button className="btn" onClick={onWorkbook}>Original workbook</button>
      : valid && <a className="btn" download={file} href={'./' + encodeURIComponent(file)}>Original workbook</a>}
    <small className="muted">{valid || onWorkbook
      ? <>See the <strong>Verification</strong> worksheet for SCF objectives when available{base && <> · {base}</>}.</>
      : 'No companion workbook was linked to this report.'}</small>
    {Array.isArray(objectives) && objectives.length > 0 && <details>
      <summary>SCF objectives ({objectives.length})</summary>
      {objectives.map((obj, i) => <p key={i}><strong>{obj.aoId}</strong> {obj.text}</p>)}
    </details>}
  </div>;
}

function ComplianceSource({def}) {
  return <details className="cmp-about">
    <summary>About this framework</summary>
    <p><strong>{def.full || def.id}</strong> · {def.id}</p>
    {def.desc && <p>{def.desc}</p>}
    {def.unlisted && <p>The report includes this mapping without a framework definition.</p>}
    {/^https?:\/\/\S+$/i.test(def.url) && <p>
      <a href={def.url} target="_blank" rel="noopener noreferrer">Open published standard ↗</a>
    </p>}
  </details>;
}

function ComplianceDistribution({stats}) {
  return <span className="cmp-bar" aria-hidden="true">
    {Object.entries(stats.outcomes).map(([status, count]) => count > 0 &&
      <span key={status} data-tone={status} style={{flex: count}}/>)}
  </span>;
}

function ComplianceRate({stats}) {
  const {percent, numerator, denominator} = stats.observed;
  return <span className="cmp-rate">
    <strong>{denominator ? percent + '%' : 'Unavailable'}</strong>
    <small className="muted">{denominator ? numerator + ' of ' + denominator + ' passed' : 'No scored checks'}</small>
  </span>;
}

function ComplianceSummary({scope, navigate}) {
  const {def, rows, stats, mappingCount} = scope;
  const label = def.full || def.id;
  return <>
    <div className="card cmp-summary">
      <div>
        <div className="eyebrow">Mapped pass rate</div>
        <ComplianceRate stats={stats}/>
      </div>
      <div className="cmp-breakdown">
        <div className="cmp-row">
          <button className="cmp-link" disabled={!rows.length}
            onClick={() => ReportCompliance.explore(navigate, rows, label, def.id)}>
            {rows.length} mapped {rows.length === 1 ? 'check' : 'checks'}
          </button>
          <span className="muted" aria-live="polite">{mappingCount} mapping {mappingCount === 1 ? 'row' : 'rows'}</span>
          <button className="cmp-link" disabled={!rows.length}
            onClick={() => ReportCompliance.download(ReportCompliance.mappingRows(scope), 'Assessment-Mappings.csv')}>
            Export mappings
          </button>
        </div>
        <ComplianceDistribution stats={stats}/>
        <div className="cmp-row">
          {Object.entries(stats.outcomes).map(([status, count]) => count > 0 &&
            <button key={status} className="cmp-link" onClick={() => ReportCompliance.explore(navigate,
              rows.filter(row => row.outcome === status), label + ' · ' + ReportModel.statusLabel(status), def.id)}>
              <span className="cmp-dot" data-tone={status}/>{count} {ReportModel.statusLabel(status)}
            </button>)}
        </div>
      </div>
    </div>
    <p className="cmp-hint muted">The pass rate counts each pass, failure or warning once. A check can appear on several rows when it maps to multiple controls.</p>
    <ComplianceSource def={def}/>
  </>;
}

function ComplianceTable({scope, navigate, page, update}) {
  const perPage = 24;
  const total = Math.ceil(scope.buckets.length / perPage);
  const index = Math.max(0, Math.min(total - 1, page || 0));
  const title = scope.mode === 'controls' ? 'Control ID' : 'Family';
  if (!scope.buckets.length) return <p className="card" role="status">
    {scope.query || scope.selected.length ? 'No mappings match the current filters.' : 'No checks map to this framework in the report.'}
  </p>;
  return <>
    <div className="card cmp-list">
      <div className="cmp-grid cmp-head" aria-hidden="true">
        <span>{title}</span><span>Checks</span><span>Failed</span><span>Review</span><span>Pass rate</span>
      </div>
      {scope.buckets.slice(index * perPage, (index + 1) * perPage).map(({key, label, rows, stats}) => {
        const heading = key && key !== label ? label + ' · ' + key : label;
        const browse = status => ReportCompliance.explore(navigate,
          status ? rows.filter(row => row.status === status) : rows,
          [scope.def.full || scope.def.id, heading, status].filter(Boolean).join(' · '), scope.def.id,
          scope.mode === 'controls' ? key : undefined);
        return <div className="cmp-grid" key={key}>
          <button className="cmp-link cmp-name" onClick={() => browse()}>
            {label}{key && key !== label && <small className="muted">{key}</small>}
          </button>
          <button className="cmp-link" aria-label={heading + ' · ' + rows.length + ' checks'}
            onClick={() => browse()}>{rows.length}<span className="cmp-narrow"> checks</span></button>
          {['Fail','Review'].map(status => {
            const count = stats.counts[status];
            const name = status === 'Fail' ? 'failed' : 'to review';
            return <button key={status} className="cmp-link" disabled={!count}
              aria-label={heading + ' · ' + count + ' ' + name} onClick={() => browse(status)}>
              {count}<span className="cmp-narrow"> {name}</span>
            </button>;
          })}
          <div className="cmp-chart"><ComplianceDistribution stats={stats}/><ComplianceRate stats={stats}/></div>
        </div>;
      })}
    </div>
    {total > 1 && <div className="cmp-row">
      <button className="btn" disabled={!index} onClick={() => update({page: index - 1})}>Previous</button>
      <span aria-live="polite">Page {index + 1} of {total}</span>
      <button className="btn" disabled={index === total - 1} onClick={() => update({page: index + 1})}>Next</button>
    </div>}
  </>;
}

function ComplianceComparison({index, visible, focus, add, remove, navigate}) {
  const [sort, setSort] = React.useState('rate');
  const [adding, setAdding] = React.useState(false);
  const entries = visible.map(id => ({id, label: index.defs.get(id).full || id, stats: index.summary(id)}));
  entries.sort((a, b) => {
    if (sort === 'name') return a.label.localeCompare(b.label);
    if (sort === 'gaps') return b.stats.counts.Fail - a.stats.counts.Fail;
    if (sort === 'count') return b.stats.total - a.stats.total;
    return (b.stats.observed.percent ?? -1) - (a.stats.observed.percent ?? -1);
  });
  const available = [...index.defs].filter(([key]) => !visible.includes(key));
  return <>
    <div className="cmp-row">
      <h2>Compare frameworks</h2>
      <label>Sort by <select value={sort} onChange={e => setSort(e.target.value)}>
        <option value="rate">Pass rate</option><option value="gaps">Failed checks</option>
        <option value="count">Mapped checks</option><option value="name">Name</option>
      </select></label>
    </div>
    <p className="muted">Comparison includes all profiles. Each standard covers a different set of checks. Pass rates do not measure equivalent risk.</p>
    {!entries.length && <p role="status">No frameworks in the comparison. Add one to start comparing.</p>}
    {entries.length > 0 && <div className="card cmp-list">
      {entries.map(({id, label, stats}) => <div key={id} className="cmp-compare">
        <button className="cmp-link cmp-name" onClick={() => focus(id)}>{label}</button>
        <div className="cmp-chart">
          <span className="cmp-bar" aria-hidden="true">
            <span data-tone="Pass" style={{width: (stats.observed.percent ?? 0) + '%'}}/>
          </span>
          <ComplianceRate stats={stats}/>
        </div>
        <button className="cmp-link" disabled={!stats.total} onClick={() =>
          ReportCompliance.explore(navigate, index.mappings(id).entries.map(entry => entry.row), label, id)}>
          {stats.total} checks
        </button>
        <button className="cmp-link" disabled={!stats.counts.Fail} onClick={() =>
          ReportCompliance.explore(navigate, index.mappings(id).entries.filter(entry => entry.row.status === 'Fail')
            .map(entry => entry.row), label + ' · Fail', id)}>
          {stats.counts.Fail} failed
        </button>
        <button className="cmp-link" aria-label={'Remove ' + label} onClick={() => remove(id)}>Remove</button>
      </div>)}
    </div>}
    {available.length > 0 && (adding || !entries.length
      ? <div className="card cmp-add" role="group" aria-label="Add frameworks to the comparison">
        <div className="cmp-row">
          <strong>Add frameworks</strong>
          {entries.length > 0 && <button className="cmp-link" onClick={() => setAdding(false)}>Done</button>}
        </div>
        <div className="cmp-picker">
          {available.map(([key, item]) => <button key={key} className="cmp-link"
            aria-label={'Add ' + (item.full || key)} onClick={() => add(key)}>+ {item.full || key}</button>)}
        </div>
      </div>
      : <button className="btn cmp-add-open" onClick={() => setAdding(true)}>+ Add framework</button>)}
  </>;
}

function ComplianceHandoff({model, navigate}) {
  const h = model.data.cmmcHandoff;
  const c = h?.Coverage;
  const practices = h?.Practices || [];
  const [level, setLevel] = React.useState('');
  const shown = level ? practices.filter(p => p.level === level) : practices;
  return <>
    <h2>CMMC practice coverage</h2>
    <p>The registry’s practice coverage is independent of this run’s mapped check results. A mapping alone cannot establish certification.</p>
    <div className="cmp-levels">
      {['L1', 'L2', 'L3'].map(key => {
        const counts = model.data.cmmcCoverage?.[key];
        const summary = h?.Summary?.[key];
        const rows = model.byFramework('cmmc').filter(row => ReportCompliance.profiles(row, 'cmmc').includes(key));
        return <div className="card" key={key}>
          <h3>{key}</h3>
          {c?.['total' + key + 'Practices'] != null && <p>
            <strong>{c['covered' + key] ?? '—'} of {c['total' + key + 'Practices']} practices mapped</strong>
            {c['gap' + key] != null && <small>{c['gap' + key]} without a mapping</small>}
          </p>}
          <button className="cmp-link" disabled={!rows.length}
            onClick={() => ReportCompliance.explore(navigate, rows, 'CMMC · ' + key, 'cmmc')}>{rows.length} checks in this run</button>
          {counts && <p>{counts.pass} pass · {counts.fail} failed · {counts.warn} warning · {counts.review} review · {counts.info} info</p>}
          {summary && <small className="muted">{summary.outOfScope} out of scope · {summary.partial} partial · {summary.coverable} coverable · {summary.inherent} inherent</small>}
        </div>;
      })}
    </div>
    {!h ? <p role="status">Practice handoff information is unavailable for this run.</p> : <>
      <div className="cmp-row">
        <h2>Practices requiring other evidence</h2>
        <button className="btn" disabled={!practices.length} onClick={() =>
          ReportCompliance.download(practices, 'CMMC-handoff.csv')}>Download all practices</button>
      </div>
      <p>{h.Description}</p>
      <small className="muted">{[h.Generated, h.SchemaVersion && 'Schema ' + h.SchemaVersion].filter(Boolean).join(' · ')}</small>
      <div className="cmp-row">
        <label>Practice level <select value={level} onChange={e => setLevel(e.target.value)}>
          <option value="">All levels</option>
          {['L1','L2','L3'].map(k => <option key={k}>{k}</option>)}
        </select></label>
        <span aria-live="polite">{shown.length} practices</span>
      </div>
      {shown.map((p, i) => <details className="cmp-about" key={p.practiceId + i}>
        <summary>{p.practiceId} · {p.domain} · {p.classification}</summary>
        <p><strong>{p.controlName}</strong></p>
        {p.description && <p>{p.description}</p>}
        <p>{p.reason}</p>
        {p.ezCmmc && <p>Included in the EZ-CMMC handoff.</p>}
      </details>)}
    </>}
  </>;
}

function CompliancePage({model, route, navigate, onWorkbook}) {
  const index = ReportCompliance.catalog(model);
  const {defs, initial} = index;
  const scope = route.scope || {};
  const ids = [...defs.keys()];
  const visible = Array.isArray(scope.visible) ? ids.filter(id => scope.visible.includes(id)) : [initial].filter(Boolean);
  const id = visible.includes(scope.id) ? scope.id : visible[0];
  const mode = scope.mode || 'families';
  const selected = scope.selected || [];
  const query = scope.query || '';
  const update = patch => navigate('compliance', {scope: {...scope, page: 0, ...patch}}, true);
  const resetView = {selected: [], query: '', mode: 'families'};
  const compare = mode === 'compare';
  const include = value => visible.includes(value) ? visible : [...visible, value];
  // Opening a framework from the comparison drills into its families.
  const focus = value => update({...resetView, id: value, visible: include(value)});
  // The Framework picker keeps the current tab; only the CMMC handoff is framework-specific.
  const pick = value => update({selected: [], query: '', id: value, visible: include(value),
    mode: mode === 'handoff' && value !== 'cmmc' ? 'families' : mode});
  // Changing the comparison set never leaves the Compare frameworks tab.
  const setVisible = next => update({visible: next, ...(next.includes(id) ? {}
    : {...resetView, id: next[0], mode: compare ? 'compare' : 'families'})});
  const add = value => setVisible(include(value));
  const remove = value => setVisible(visible.filter(k => k !== value));
  const handoff = mode === 'handoff' && id === 'cmmc';
  const view = React.useMemo(() => id && !compare && !handoff
    ? ReportCompliance.project(model, {id, selected, mode, query}) : null,
    [model, id, scope.selected, mode, query, compare, handoff]);
  const def = defs.get(id);
  const tabs = [['families', 'By family'], ['controls', 'Control IDs'],
    ['compare', 'Compare frameworks'], ...(id === 'cmmc' ? [['handoff', 'CMMC handoff']] : [])];
  return <section className="cmp" aria-label="Compliance">
    <header className="cmp-row">
      <div>
        <h1>Compliance</h1>
        <p className="muted">Review evidence mapped to each standard. Mappings support audit preparation and do not establish compliance.</p>
      </div>
      <ComplianceWorkbook data={model.data} onWorkbook={onWorkbook}/>
    </header>
    {!ids.length ? <p className="card">This report contains no framework definitions or mappings.</p> : <>
      <div className="cmp-row">
        <label className="cmp-pick">Framework
          <select onChange={e => pick(e.target.value)} value={id || ''}>
            {!id && <option value="" disabled>Choose a framework</option>}
            {[...defs].map(([key, item]) => <option key={key} value={key}>{item.full || key}</option>)}
          </select>
        </label>
        <button className="btn" onClick={() => navigate('compliance', {scope: {}}, true)}>Reset</button>
        <details className="cmp-manage">
          <summary>Manage comparison · {visible.length} of {ids.length} selected</summary>
          <div className="cmp-row">
            <button className="btn" onClick={() => setVisible(ids)}>Select all</button>
            <button className="btn" onClick={() => setVisible([])}>Clear selection</button>
            <button className="btn" disabled={!id} onClick={() => update({mode: 'compare'})}>Compare selected</button>
          </div>
          <div className="cmp-picker">
            {[...defs].map(([key, item]) => <label key={key}>
              <input type="checkbox" checked={visible.includes(key)} onChange={e =>
                e.target.checked ? setVisible([...visible, key]) : remove(key)}/>
              {item.full || key}
            </label>)}
          </div>
        </details>
      </div>
      {!def && !compare ? <p role="status">Choose a framework or reset to the default selection.</p> : <>
        <div className="cmp-row cmp-tabs" role="group" aria-label="Compliance view">
          {tabs.map(([key, name]) => <button key={key} className="cmp-link" aria-pressed={mode === key}
            onClick={() => update({mode: key, query: ''})}>{name}</button>)}
        </div>
        {compare ? <ComplianceComparison {...{index, visible, focus, add, remove, navigate}}/>
          : handoff ? <ComplianceHandoff {...{model, navigate}}/> : <>
            {view.totals.size > 0 && <details className="cmp-about" open={selected.length > 0 || undefined}>
              <summary>Profiles · {selected.length ? selected.join(', ') : 'All profiles'}</summary>
              <p className="muted">Includes any selected profile. Counts show all checks with that designation. Profiles may overlap.</p>
              <div className="cmp-row">
                {[...view.totals].map(([key, count]) => <button key={key} className="btn" disabled={!count}
                  aria-pressed={selected.includes(key)} onClick={() =>
                    update({selected: selected.includes(key) ? selected.filter(k => k !== key) : [...selected, key]})}>
                  {key} · {count}
                </button>)}
              </div>
            </details>}
            <div className="cmp-row">
              <input type="search" value={query} placeholder={mode === 'controls' ? 'Find a control ID' : 'Find a family'}
                aria-label="Filter mappings" onChange={e => update({query: e.target.value})}/>
              {(selected.length > 0 || query) && <button className="cmp-link" onClick={() =>
                update({selected: [], query: ''})}>Clear filters</button>}
              {view.stats.counts.Fail > 0 && <button className="cmp-link" onClick={() =>
                ReportCompliance.explore(navigate, view.rows.filter(row => row.status === 'Fail'), (def.full || id) + ' · Fail', id)}>
                View gaps · {view.stats.counts.Fail} failed
              </button>}
            </div>
            <ComplianceSummary scope={view} navigate={navigate}/>
            <ComplianceTable scope={view} {...{navigate, page: scope.page, update}}/>
          </>}
      </>}
    </>}
  </section>;
}

function ComplianceCodes({model, id, codes, navigate, parents = false}) {
  const [limit, setLimit] = React.useState(16);
  return <div className="cmp-row cmp-codes">
    {codes.slice(0, limit).map(code => <button key={code} className="cmp-link"
      onClick={() => ReportCompliance.explore(navigate, ReportCompliance.related(model, id, code, parents), id + ' · ' + code, id, code)}>
      {code}
    </button>)}
    {codes.length > limit && <button className="btn" onClick={() => setLimit(limit + 32)}>
      Show more ({codes.length - limit} remaining)
    </button>}
  </div>;
}

function FindingMappings({model, row, navigate, onWorkbook, route, preferences}) {
  const {defs} = ReportCompliance.catalog(model);
  const frameworks = ReportCompliance.memberships(row);
  const preview = route?.view === 'explore' && ReportCompliance.controlPreview(model, row,
    route.filters || (route.ids ? {} : preferences?.filters), route.query, route.focus);
  if (preview) frameworks.unshift(...frameworks.splice(frameworks.indexOf(preview.id), 1));
  return <section className="cmp cmp-mappings" aria-label="Finding mappings">
    <p className="muted">{frameworks.length
      ? 'Select a control to see its related checks or a framework to review its scope.'
      : 'No framework mappings were recorded for this finding.'}</p>
    {frameworks.map(id => {
      const def = defs.get(id);
      const codes = ReportCompliance.controls(row, id);
      const focused = preview?.id === id;
      if (focused) codes.unshift(...codes.splice(codes.indexOf(preview.code), 1));
      const profiles = ReportCompliance.profiles(row, id);
      const parents = id === 'mitre-attack' && ReportCompliance.attackParents(codes);
      return <div className="cmp-reference" key={id}>
        <button className="cmp-link cmp-name" onClick={() =>
          navigate('compliance', {scope: {id, visible: [id]}})}>{def?.full || id}</button>
        {profiles.length > 0 && <p>Profiles · {profiles.join(', ')}</p>}
        {!codes.length ? <small className="muted">Control ID unavailable</small>
          : parents?.length ? <>
            {parents.length <= 8
              ? <ComplianceCodes {...{model, id, navigate}} codes={parents} parents/>
              : <p>Broad mapping · {parents.length} parent techniques</p>}
            <details className="cmp-about" open={focused}>
              <summary>All mapped IDs ({codes.length})</summary>
              <ComplianceCodes {...{model, id, navigate, codes}}/>
            </details>
          </> : <ComplianceCodes {...{model, id, navigate, codes}}/>}
      </div>;
    })}
    <ComplianceWorkbook data={model.data} row={row} onWorkbook={onWorkbook}/>
  </section>;
}

reportViews.compliance = CompliancePage;
reportViews.mappings = FindingMappings;
