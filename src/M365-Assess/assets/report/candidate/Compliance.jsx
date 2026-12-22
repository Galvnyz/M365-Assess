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

  // Name a family by what its key is in the standard: "Section 5", not a bare "5".
  function familyCode(def, key) {
    if (!key) return '';
    if (def.groupBy === 'hipaa-section') return '§164.' + key;
    const kind = typeof def.groupLabel === 'string' && def.groupLabel || 'section';
    return /^\d/.test(key) ? kind[0].toUpperCase() + kind.slice(1) + ' ' + key : key;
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
  // The live report opens its embedded copy. A moved file links to the one beside it.
  function workbook(data, open) {
    if (open) return {open};
    const file = data.xlsxFileName;
    const {privateRun, blocked} = ReportDelivery.boundary({data});
    return !privateRun && !blocked && typeof file === 'string' && /^[^<>:"/\\|?*\x00-\x1f]+\.xlsx$/i.test(file) ? {file} : null;
  }
  function explore(navigate, rows, label, framework, control) {
    const focus = framework ? {framework, ...(control ? {control} : {})} : undefined;
    navigate('explore', {ids: rows.map(row => row.instanceId), title: label, label, focus});
  }
  return {catalog, project, mappingRows, related, attackParents, memberships, controls, profiles,
    family, familyCode, csv, download, workbook, explore, controlPreview};
})();

function ComplianceWorkbookButton({workbook}) {
  if (!workbook) return null;
  return workbook.open ? <button className="btn" onClick={workbook.open}>Original workbook</button>
    : <a className="btn" download={workbook.file} href={'./' + encodeURIComponent(workbook.file)}>Original workbook</a>;
}

function ComplianceWorkbook({data, row, onWorkbook}) {
  const workbook = ReportCompliance.workbook(data, onWorkbook);
  const objectives = row?.scf?.assessmentObjectives;
  const base = row?.checkId?.replace(/\.\d+$/, '');
  return <div className="cmp-workbook">
    <ComplianceWorkbookButton workbook={workbook}/>
    <small className="muted">{workbook
      ? <>See the <strong>Verification</strong> worksheet for SCF objectives when available{base && <> · {base}</>}.</>
      : 'No companion workbook was linked to this report.'}</small>
    {Array.isArray(objectives) && objectives.length > 0 && <details>
      <summary>SCF objectives ({objectives.length})</summary>
      {objectives.map((obj, i) => <p key={i}><strong>{obj.aoId}</strong> {obj.text}</p>)}
    </details>}
  </div>;
}

function ComplianceAbout({def, workbook}) {
  return <details className="cmp-about">
    <summary>About this framework and its pass rate</summary>
    <p><strong>{def.full || def.id}</strong> · {def.id}</p>
    {def.desc && <p>{def.desc}</p>}
    {def.unlisted && <p>The report includes this mapping without a framework definition.</p>}
    <p>The pass rate counts each pass, failure or warning once. Checks to review are left out of it. A check can appear on several rows when it maps to more than one control.</p>
    <p>{workbook ? <>The original workbook’s <strong>Verification</strong> worksheet lists SCF objectives when available.</>
      : 'No companion workbook was linked to this report.'}</p>
    {/^https?:\/\/\S+$/i.test(def.url) && <p>
      <a href={def.url} target="_blank" rel="noopener noreferrer">Open published standard ↗</a>
    </p>}
  </details>;
}

function ComplianceDistribution({stats}) {
  return <span className="cmp-bar" aria-hidden="true">
    {Object.entries(stats.outcomes).map(([status, count]) => count > 0 &&
      <span key={status} data-tone={status} title={count + ' ' + ReportModel.statusLabel(status)} style={{flex: count}}/>)}
  </span>;
}

function ComplianceRate({stats}) {
  const {percent, numerator, denominator} = stats.observed;
  return <span className="cmp-rate">
    <strong>{denominator ? percent + '%' : '—'}</strong>
    <small className="muted">{denominator ? numerator + ' of ' + denominator + ' passed' : 'No scored checks'}</small>
  </span>;
}

function ComplianceHead({name, pick}) {
  return <div className={'cmp-grid cmp-head' + (pick ? ' cmp-pickable' : '')} aria-hidden="true">
    {pick && <span/>}<span>{name}</span><span>Checks</span><span>Failed</span><span>To review</span><span>Pass rate</span>
  </div>;
}

// Families, controls and frameworks share one row, so the two tabs read the same way.
function ComplianceRow({name, heading, note, stats, open, browse, pick}) {
  return <div className={'cmp-grid' + (pick ? ' cmp-pickable' : '')} data-picked={pick?.checked || undefined}>
    {pick && <label className="cmp-tick"><input type="checkbox" checked={pick.checked} onChange={pick.toggle}
      aria-label={'Select ' + heading}/></label>}
    <button className="cmp-link cmp-name" onClick={open}>
      <span>{name}</span>{note && <small className="muted">{note}</small>}
    </button>
    {[['', stats.total, 'checks'], ['Fail', stats.counts.Fail, 'failed'], ['Review', stats.counts.Review, 'to review']]
      .map(([status, count, unit]) => <button key={unit} className="cmp-link cmp-count" disabled={!count}
        aria-label={heading + ' · ' + count + ' ' + unit} onClick={() => browse(status)}>
        {count}<span className="cmp-narrow"> {unit}</span>
      </button>)}
    <div className="cmp-chart"><ComplianceDistribution stats={stats}/><ComplianceRate stats={stats}/></div>
  </div>;
}

function ComplianceSummary({scope, navigate, children, actions}) {
  const {def, rows, stats} = scope;
  const label = def.full || def.id;
  const browse = status => ReportCompliance.explore(navigate, status ? rows.filter(row => row.outcome === status) : rows,
    label + (status ? ' · ' + ReportModel.statusLabel(status) : ''), def.id);
  return <div className="card cmp-overview">
    {actions}
    <div className="cmp-summary">
      <div>
        <div className="eyebrow">Pass rate</div>
        <ComplianceRate stats={stats}/>
      </div>
      <div className="cmp-breakdown">
        <ComplianceDistribution stats={stats}/>
        <div className="cmp-legend">
          {Object.entries(stats.outcomes).map(([status, count]) => count > 0 &&
            <button key={status} className="cmp-link" onClick={() => browse(status)}>
              <span className="cmp-dot" data-tone={status}/>{count} {ReportModel.statusLabel(status)}
            </button>)}
          <button className="cmp-link cmp-all" disabled={!rows.length} onClick={() => browse()}>
            View all {rows.length} {rows.length === 1 ? 'check' : 'checks'}
          </button>
        </div>
      </div>
    </div>
    {children}
  </div>;
}

function ComplianceProfiles({totals, selected, update}) {
  return <div className="cmp-profiles" role="group" aria-label="Profiles">
    <div>
      <h3>Profiles</h3>
      <small className="muted">{selected.length ? 'Checks in any selected profile' : 'All profiles'}</small>
    </div>
    <div className="cmp-tiles">
      {[...totals].map(([key, count]) => <button key={key} className="cmp-tile" disabled={!count}
        aria-pressed={selected.includes(key)} onClick={() =>
          update({selected: selected.includes(key) ? selected.filter(k => k !== key) : [...selected, key]})}>
        <span>{key}</span>{' '}<strong>{count}</strong>
      </button>)}
    </div>
  </div>;
}

function ComplianceTable({scope, navigate, page, update}) {
  const perPage = 24;
  const total = Math.ceil(scope.buckets.length / perPage);
  const index = Math.max(0, Math.min(total - 1, page || 0));
  const shown = usePrintPage(index,perPage);
  const {def, mode} = scope;
  if (!scope.buckets.length) return <p className="card" role="status">
    {scope.query || scope.selected.length ? 'No mappings match the current filters.' : 'No checks map to this framework in the report.'}
  </p>;
  return <>
    <div className="card cmp-list">
      <ComplianceHead name={mode === 'controls' ? 'Control' : 'Family'}/>
      {scope.buckets.slice(shown.page * shown.size, (shown.page + 1) * shown.size).map(({key, label, rows, stats}) => {
        // A bare section number under a name reads like a count, so say what it is.
        const code = mode === 'controls' ? '' : ReportCompliance.familyCode(def, key);
        const name = code && key === label ? code : label;
        const note = code && key !== label ? code : '';
        const heading = note ? label + ' · ' + note : name;
        const browse = status => ReportCompliance.explore(navigate,
          status ? rows.filter(row => row.outcome === status) : rows,
          [def.full || def.id, heading, status && ReportModel.statusLabel(status)].filter(Boolean).join(' · '), def.id,
          mode === 'controls' ? key : undefined);
        return <ComplianceRow key={key} {...{name, heading, note, stats, browse}} open={() => browse()}/>;
      })}
    </div>
    <PrintLimit total={scope.buckets.length}/>
    {total > 1 && <div className="cmp-row cmp-pager">
      <button className="btn" disabled={!index} onClick={() => update({page: index - 1})}>Previous</button>
      <span aria-live="polite">Page {index + 1} of {total}</span>
      <button className="btn" disabled={index === total - 1} onClick={() => update({page: index + 1})}>Next</button>
    </div>}
  </>;
}

function ComplianceSegments({label, items, value, choose}) {
  return <div className="cmp-segments" role="group" aria-label={label}>
    {items.map(([key, name, count]) => <button key={key} aria-pressed={value === key}
      disabled={count === 0} onClick={() => choose(key)}>
      {name}{count != null && <strong> {count}</strong>}
    </button>)}
  </div>;
}

// Every framework is listed, so there is no comparison to set up first. Ticking
// rows only narrows the table to the ones the reader wants side by side.
function ComplianceComparison({index, picked, only, sort, focus, update, navigate}) {
  const rates = entry => entry.stats.observed.percent ?? -1;
  const all = [...index.defs].map(([id, def]) => ({id, label: def.full || id, stats: index.summary(id)}));
  const narrowed = only && picked.length > 0;
  const entries = narrowed ? all.filter(entry => picked.includes(entry.id)) : all;
  entries.sort((a, b) => (sort === 'name' ? 0
    : sort === 'gaps' ? b.stats.counts.Fail - a.stats.counts.Fail
      : sort === 'count' ? b.stats.total - a.stats.total
        : sort === 'lowest' ? !a.stats.observed.denominator - !b.stats.observed.denominator || rates(a) - rates(b)
          : rates(b) - rates(a)) || a.label.localeCompare(b.label));
  return <>
    <p className="muted">Every framework in this report, across all profiles. Tick the ones to see side by side, then choose Selected. Each covers different checks, so pass rates do not measure equal risk.</p>
    <div className="cmp-row cmp-toolbar">
      <ComplianceSegments label="Frameworks shown" value={narrowed ? 'selected' : 'all'}
        items={[['all', 'All frameworks', all.length], ['selected', 'Selected', picked.length]]}
        choose={key => update({only: key === 'selected'})}/>
      {picked.length > 0 && <button className="cmp-link" onClick={() => update({picked: [], only: false})}>Clear selection</button>}
      <label className="cmp-sort">Sort by <select value={sort} onChange={e => update({sort: e.target.value})}>
        <option value="rate">Highest pass rate</option><option value="lowest">Lowest pass rate</option>
        <option value="gaps">Most failed checks</option><option value="count">Most checks</option><option value="name">Name</option>
      </select></label>
    </div>
    <div className="card cmp-list">
      <ComplianceHead name="Framework" pick/>
      {entries.map(({id, label, stats}) => {
        const checked = picked.includes(id);
        const next = checked ? picked.filter(key => key !== id) : [...picked, id];
        return <ComplianceRow key={id} {...{stats}} name={label} heading={label} open={() => focus(id)}
          pick={{checked, toggle: () => update({picked: next, only: only && next.length > 0})}}
          browse={status => ReportCompliance.explore(navigate, index.mappings(id).entries.map(entry => entry.row)
            .filter(row => !status || row.outcome === status), label + (status ? ' · ' + ReportModel.statusLabel(status) : ''), id)}/>;
      })}
    </div>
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

function CompliancePage({model, route, navigate, onWorkbook, preferences, setPreferences}) {
  const index = ReportCompliance.catalog(model);
  const {defs, initial} = index;
  const scope = route.scope || {};
  const id = defs.has(scope.id) ? scope.id : initial;
  const def = defs.get(id);
  const compare = scope.mode === 'compare';
  const hasBaselines = React.useMemo(() => ReportBaselines.groups(model).length > 0, [model]);
  const baselines = hasBaselines && scope.mode === 'baselines';
  const mode = scope.mode === 'controls' || (scope.mode === 'handoff' && id === 'cmmc') ? scope.mode : 'families';
  const handoff = mode === 'handoff';
  const selected = scope.selected || [];
  const query = scope.query || '';
  const picked = [].concat(scope.picked || []).filter(key => defs.has(key));
  const update = patch => navigate('compliance', {scope: {...scope, page: 0, ...patch}}, true);
  // Filters belong to one framework. The view, and any comparison, carry over.
  const pick = value => update({id: value, selected: [], query: '', mode: value !== 'cmmc' && handoff ? 'families' : mode});
  const focus = value => update({id: value, selected: [], query: '', mode: 'families'});
  const project = !compare && !baselines && id;
  // The overview describes the framework and its profiles. The search narrows only the table and its export.
  const overall = React.useMemo(() => project ? ReportCompliance.project(model, {id, selected}) : null,
    [model, project, id, scope.selected]);
  const view = React.useMemo(() => project && !handoff ? ReportCompliance.project(model, {id, selected, mode, query}) : null,
    [model, project, id, scope.selected, mode, query, handoff]);
  const workbook = ReportCompliance.workbook(model.data, onWorkbook);
  const unit = mode === 'controls' ? ['control', 'controls'] : ['family', 'families'];
  return <section className="cmp" aria-label="Compliance">
    <header>
      <h1>Compliance</h1>
      <p className="muted">Review evidence mapped to each standard. Mappings support audit preparation and do not establish compliance.</p>
    </header>
    {!defs.size ? <p className="card">This report contains no framework definitions or mappings.</p> : <>
      <div className="tabs" role="group" aria-label="Compliance view">
        <button aria-pressed={!compare && !baselines} onClick={() => (compare || baselines) && update({mode: 'families'})}>By framework</button>
        <button aria-pressed={compare} onClick={() => update({mode: 'compare'})}>Compare frameworks</button>
        {hasBaselines && <button aria-pressed={baselines} onClick={() => update({mode: 'baselines'})}>Device baselines</button>}
      </div>
      {baselines ? <ComplianceBaselines {...{model, scope, update, navigate, preferences, setPreferences}}/>
        : compare ? <ComplianceComparison {...{index, picked, focus, update, navigate}} only={!!scope.only} sort={scope.sort || 'rate'}/> : <>
        <ComplianceSummary scope={overall} navigate={navigate} actions={<div className="cmp-top">
          <label className="cmp-pick">Framework
            <select onChange={e => pick(e.target.value)} value={id}>
              {[...defs].map(([key, item]) => <option key={key} value={key}>{item.full || key}</option>)}
            </select>
          </label>
          <ComplianceWorkbookButton workbook={workbook}/>
        </div>}>
          {overall.totals.size > 0 && <ComplianceProfiles totals={overall.totals} {...{selected, update}}/>}
          <ComplianceAbout def={def} workbook={workbook}/>
        </ComplianceSummary>
        <div className="cmp-row cmp-toolbar">
          <ComplianceSegments label="Group results by" value={mode} choose={key => update({mode: key, query: ''})}
            items={[['families', 'Families'], ['controls', 'Controls'], ...(id === 'cmmc' ? [['handoff', 'CMMC handoff']] : [])]}/>
          {view && <>
            <input type="search" value={query} placeholder={mode === 'controls' ? 'Find a control' : 'Find a family'}
              aria-label="Filter mappings" onChange={e => update({query: e.target.value})}/>
            {(selected.length > 0 || query) && <button className="cmp-link" onClick={() =>
              update({selected: [], query: ''})}>Clear filters</button>}
            <span className="muted cmp-tally" aria-live="polite">{view.buckets.length} {unit[+(view.buckets.length !== 1)]}</span>
            <button className="btn" disabled={!view.rows.length} onClick={() =>
              ReportCompliance.download(ReportCompliance.mappingRows(view), 'Assessment-Mappings.csv')}>Export mappings</button>
          </>}
        </div>
        {handoff ? <ComplianceHandoff {...{model, navigate}}/>
          : <ComplianceTable scope={view} {...{navigate, page: scope.page, update}}/>}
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
          navigate('compliance', {scope: {id}})}>{def?.full || id}</button>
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
