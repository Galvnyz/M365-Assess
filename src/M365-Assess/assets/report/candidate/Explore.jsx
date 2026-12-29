// Shared filtered population for the list, drawer navigation, print and downloads.
const ReportExplore = (() => {
  const labels = {status:'Status',finding:'Finding',domain:'Domain',controlId:'Control #',checkId:'Check ID',
    sequence:'Sequence',severity:'Severity',frameworks:'Frameworks'};
  const filterNames = {status:'Status',sequence:'Timing',severity:'Severity',framework:'Framework',
    domain:'Domain',profile:'Profile',area:'Security area',effort:'Effort',decision:'Decision'};
  const lanes = {now:'Now',soon:'Next',later:'Later',elsewhere:'Other frameworks',done:'Done',none:'—'};
  const sequence = row => row.isIndicator ? 'none' : row.status === 'Pass' ? 'done' :
    !row.actionable ? 'none' : row.otherFrameworksOnly ? 'elsewhere' : row.effectiveLane;
  const list = v => (Array.isArray(v) ? v : v == null ? [] : [v]).filter(Boolean);
  const facets = new WeakMap();
  function index(model) {
    if (facets.has(model)) return facets.get(model);
    const areas = reportViews.areas?.(model) || [];
    const areaIds = new Map();
    for (const area of areas) for (const id of area.ids) {
      if (!areaIds.has(id)) areaIds.set(id, []);
      areaIds.get(id).push(area.id);
    }
    const names = new Map((model.data.frameworks || []).map(def => [def.frameworkId || def.id,def.full || def.label]));
    const groups = Object.fromEntries(Object.keys(filterNames).map(k => [k,new Set()]));
    const entries = model.findings.filter(row => !row.hidden).map(row => {
      const meta = Object.entries(row.fwMeta || {});
      const controls = [...new Set(meta.flatMap(([,m]) => list(m?.controlId)))];
      const framework = [...new Set([...list(row.frameworks), ...meta.map(([k]) => k)])];
      const values = {status:list(row.outcome), sequence:list(sequence(row)), severity:list(row.severity),
        framework, domain:list(row.domain), profile:[...new Set(meta.flatMap(([,m]) => list(m?.profiles)))],
        area:areaIds.get(row.instanceId) || [], effort:list(row.effort), decision:ReportModel.decisionNames(row.decision)};
      for (const [key, options] of Object.entries(values)) for (const option of options) groups[key].add(option);
      const cells = {status:row.outcome === 'NotCollected' ? ReportModel.resultLabel(row) : row.status,finding:row.setting,domain:row.domain,controlId:controls.join(', '),
        checkId:row.checkId,sequence:lanes[sequence(row)],severity:row.severity,
        frameworks:framework.map(id => names.get(id) || id).join(', ')};
      const text = [...Object.values(cells), ...Object.values(values).flat(), row.category, row.section,
        row.current, row.recommended, row.remediation, row.sourceRef?.fileName, row.evidence?.evidenceSource].join(' ').toLowerCase();
      return {row, text, values, cells};
    });
    const name = (k,v) => k === 'area' ? areas.find(a => a.id === v)?.label || v :
      k === 'framework' ? names.get(v) || v : k === 'sequence' ? lanes[v] || v : k === 'status' ? ReportModel.statusLabel(v) : v;
    const out = {name, entries, groups};
    facets.set(model,out);
    return out;
  }
  function select(model, route, preferences) {
    const {entries} = index(model);
    const scope = Array.isArray(route.ids) ? new Set(route.ids) : null;
    const filters = route.filters || (scope ? {} : preferences.filters || {});
    const wanted = Object.entries(filters || {}).filter(([k,v]) => Object.hasOwn(filterNames,k) && v.length);
    const words = (route.query || '').trim().toLowerCase().split(/\s+/).filter(Boolean);
    const results = entries.filter(({row, text, values}) => {
      if (scope && !scope.has(row.instanceId)) return false;
      if (!words.every(w => text.includes(w))) return false;
      if (!wanted.every(([key,set]) => values[key].some(id => set.includes(id)))) return false;
      if (filters.framework?.length && filters.profile?.length) {
        return filters.framework.some(id => list(row.fwMeta?.[id]?.profiles).some(p => filters.profile.includes(p)));
      }
      return true;
    });
    const sort = preferences.sort;
    if (sort?.key) {
      const collate = new Intl.Collator(undefined, {numeric:true, sensitivity:'base'});
      // A list opened from one framework sorts Control # by that framework's codes.
      const focus = sort.key === 'controlId' && route.focus?.framework;
      const value = e => focus ? ReportCompliance.controls(e.row, focus).join(', ') : e.cells[sort.key] ?? '';
      results.sort((a,b) => (sort.dir === 'desc' ? -1 : 1) * collate.compare(value(a), value(b)));
    }
    return results;
  }
  function csv(entries) {
    const text = value => value != null && typeof value === 'object' ? JSON.stringify(value) : value;
    const cell = value => {
      const v = String(value ?? '');
      return '"' + (/^\s*[=+@-]|^[\t\r\n]/.test(v) ? "'" : '') + v.replaceAll('"','""') + '"';
    };
    // Later columns were added after the original eight. Keep them at the end.
    const extra = {'Current value':row => row.current,'Recommended value':row => row.recommended,'How to fix':row => row.remediation,
      Decision:row => ReportModel.decisionLabel(row.decision)};
    return '\uFEFF' + [[...Object.values(labels),...Object.keys(extra)],
      ...entries.map(e => [...Object.keys(labels).map(k => e.cells[k]),...Object.values(extra).map(value => text(value(e.row)))])]
      .map(cells => cells.map(cell).join(',')).join('\r\n');
  }
  function download(entries, model) {
    const all = model.findings.filter(row => !row.hidden).length;
    const name = ReportDelivery.fileName(model, entries.length < all ? 'Findings-Filtered' : 'Findings', '.csv');
    ReportDelivery.save(name, csv(entries), 'text/csv;charset=utf-8');
    return name;
  }
  // Keep the existing CSV headings for downstream consumers.
  return {index, select, labels:{...labels, controlId:'Controls', sequence:'Timing'}, filterNames, lanes, sequence, csv, download};
})();

// Shared with the report guide.
function ResultKey() {
  return <>
    <p><strong>Status</strong> shows what the assessment found. <strong>Severity</strong> describes the importance of the check, even when it passes. <strong>Timing</strong> suggests when to act.</p>
    <dl>
      <div><dt>Pass</dt><dd>The setting met the check.</dd></div>
      <div><dt>Fail</dt><dd>The setting fell short of the recommendation.</dd></div>
      <div><dt>Warning</dt><dd>Evaluate the potential issue in your environment.</dd></div>
      <div><dt>Review</dt><dd>Someone needs to verify the result manually.</dd></div>
      <div><dt>Info</dt><dd>Provided for context and excluded from scores.</dd></div>
      <div><dt>Not collected</dt><dd>The data for this check could not be read, so there is no result. The reason is shown with the check.</dd></div>
      <div><dt>Unknown</dt><dd>Data was read, but it was not enough to settle the result.</dd></div>
      <div><dt>Accepted risk, Attested</dt><dd>An assessor signed off this result. It leaves the open work but keeps its status and still counts in scores. If the sign-off has lapsed, the label says why.</dd></div>
      <div><dt>Unassessed</dt><dd>Not collected, unknown, skipped, unlicensed or inapplicable checks are excluded from the observed pass rate.</dd></div>
    </dl>
  </>;
}

function ResultGuide() {
  return <details className="ex-guide">
    <summary>How to read the results</summary>
    <ResultKey/>
  </details>;
}

// Findings and Actions are two pages under one menu entry, so both start with the same title and tabs.
function FindingsTitle({title, children}) {
  return <div className="ex-between"><div><span className="eyebrow">Assessment results</span>
    <h1>{title || 'Findings'}</h1></div>{children}</div>;
}
function FindingsTabs({section, choose}) {
  return <>
    <ResultGuide/>
    <div className="tabs" role="group" aria-label="Findings view">
      {Object.entries({findings:'All findings',actions:pageLabels.actions,area:'Security areas',domain:'Domains'}).map(([key,label]) =>
        <button key={key} aria-pressed={section === key} onClick={() => choose(key)}>{label}</button>)}
    </div>
  </>;
}

function ExploreTableSettings({preferences:p,setPreferences:update}) {
  return <details className="ex-config"><summary>Columns</summary>
    <div className="ex-options">
      {p.colOrder.map((key,i) => {
        const label = ReportExplore.labels[key], visible = !p.colHidden.includes(key);
        const move = by => {
          const order = [...p.colOrder];
          order.splice(i,1);
          order.splice(i+by,0,key);
          update({colOrder:order});
        };
        return <div key={key} className="ex-option">
          <label><input type="checkbox" checked={visible} disabled={key === 'finding'}
            onChange={() => update({colHidden:visible ? [...p.colHidden,key] : p.colHidden.filter(k => k !== key)})}/> {label}</label>
          <button className="btn" aria-label={'Move ' + label + ' left'} disabled={!i} onClick={() => move(-1)}>←</button>
          <button className="btn" aria-label={'Move ' + label + ' right'} disabled={i === p.colOrder.length-1} onClick={() => move(1)}>→</button>
        </div>;
      })}
      <button className="btn" onClick={() => update({colHidden:['checkId','frameworks'],colWidths:{},sort:null,colOrder:Object.keys(ReportExplore.labels)})}>Reset columns and sorting</button>
    </div></details>;
}

// Default widths grow with the report's text size. Widths someone has set stay as they are.
const ExploreColumn = {min:80, max:900, width:(key, scale) =>
  Math.round((key === 'finding' ? 330 : 140) * ({large:1.125, xlarge:1.25}[scale] || 1))};

// Drag handle on a header's right edge. While dragging, every visible column is
// frozen at its rendered width so the edge tracks the pointer exactly; the new
// widths are saved once on release. Arrow keys resize by 10px, double-click resets.
// With auto, a table without widths is laid out by the browser until its first resize.
function ExploreResizer({field, fields, label, widths, setWidths, commit, scale, auto = false}) {
  const clamp = n => Math.round(Math.min(ExploreColumn.max, Math.max(ExploreColumn.min, n)));
  const current = widths[field] || ExploreColumn.width(field,scale);
  const rendered = handle => {
    const row = handle.closest('tr');
    return Object.fromEntries(fields.map((key,i) => [key, Math.round(row.children[i].getBoundingClientRect().width)]));
  };
  const start = e => {
    if (e.button !== 0) return;
    e.preventDefault();
    e.stopPropagation();
    const handle = e.currentTarget, x = e.clientX;
    const frozen = rendered(handle);
    const from = frozen[field];
    let next = frozen;
    handle.setPointerCapture?.(e.pointerId);
    const move = ev => { next = {...frozen,[field]:clamp(from + ev.clientX - x)}; setWidths(next); };
    const end = () => {
      handle.removeEventListener('pointermove',move);
      handle.removeEventListener('pointerup',end);
      handle.removeEventListener('pointercancel',end);
      document.body.classList.remove('ex-resizing');
      handle.classList.remove('is-active');
      setWidths(null);
      commit(next);
    };
    handle.addEventListener('pointermove',move);
    handle.addEventListener('pointerup',end);
    handle.addEventListener('pointercancel',end);
    document.body.classList.add('ex-resizing');
    handle.classList.add('is-active');
  };
  const key = e => {
    const by = {ArrowLeft:-10, ArrowRight:10}[e.key];
    if (!by) return;
    e.preventDefault();
    const base = auto && !widths[field] ? {...widths,...rendered(e.currentTarget)} : widths;
    commit({...base,[field]:clamp((base[field] || current) + by)});
  };
  const reset = () => { const rest = {...widths}; delete rest[field]; commit(rest); };
  return <span className="ex-resize" role="separator" aria-orientation="vertical" tabIndex="0"
    aria-label={'Resize ' + label + ' column'} aria-valuenow={current} aria-valuemin={ExploreColumn.min} aria-valuemax={ExploreColumn.max}
    title="Drag to resize · double-click to reset" onPointerDown={start} onKeyDown={key} onDoubleClick={reset}
    onClick={e => e.stopPropagation()}/>;
}

function ExploreMatch({value, query}) {
  const str = String(value ?? '—');
  const parts = query.trim().split(/\s+/).filter(Boolean).map(w => w.replace(/[.*+?^$()|[\]{}\\]/g,'\\$&'));
  if (!parts.length) return str;
  return str.split(new RegExp('(' + parts.join('|') + ')','gi')).map((s,i) =>
    i % 2 ? <mark key={i}>{s}</mark> : s);
}

// A match in a hidden column or source field should be explainable on the
// current page. Keep the full record in the drawer and limit only its preview.
function ExploreMatchContext({entry, fields, query}) {
  const {row,cells,values} = entry;
  const visible = [row.checkId,...fields.map(key => cells[key])].join(' ').toLowerCase();
  const missing = query.toLowerCase().split(/\s+/).find(word => word && !visible.includes(word));
  if (!missing) return null;
  const candidates = [
    ['Category',row.category], ['Section',row.section], ['Observed',row.current],
    ['Recommended',row.recommended], ['Guidance',row.remediation],
    ['Source',row.sourceRef?.fileName], ['Source',row.evidence?.evidenceSource],
    ...Object.entries(cells).map(([k,v]) => [ReportExplore.labels[k],v]),
    ...Object.entries(values).map(([k,v]) => [ReportExplore.filterNames[k],v.join(' ')]),
  ];
  for (const [label,value] of candidates) {
    const text = String(value ?? '');
    const at = text.toLowerCase().indexOf(missing);
    if (at < 0) continue;
    const from = Math.max(0,at-24), to = at + missing.length + 48;
    return <small className="ex-context">{label} · {from > 0 && '…'}
      <ExploreMatch value={text.slice(from,to)} query={query}/>{to < text.length && '…'}</small>;
  }
  return null;
}

function ExploreControl({model, row, filters, query, focus, open}) {
  const preview = ReportCompliance.controlPreview(model, row, filters, query, focus);
  if (!preview) return '—';
  const {id, code, more} = preview;
  const full = ReportCompliance.catalog(model).defs.get(id)?.full || id;
  const label = full.length <= 16 ? full : id.toUpperCase().replace('-', ' ');
  const title = full + ' · ' + code + (more ? ' · +' + more + ' more' : '');
  return <button className="shell-link ex-control" title={title}
    aria-description={'View mappings for ' + row.checkId + ' · ' + full}
    onClick={() => open(row,'mappings')}>
    <span>{label}</span>
    <span><ExploreMatch value={code} query={query}/></span>
    {more > 0 && <span>+{more} {more === 1 ? 'mapping' : 'mappings'}</span>}
  </button>;
}

function ExplorePage(props) {
  const {model, route, preferences:p, setPreferences:update, navigate, openFinding, copyText} = props;
  const {groups,name,entries} = ReportExplore.index(model);
  const query = route.query || '';
  const scoped = Array.isArray(route.ids);
  const filters = route.filters || (scoped ? {} : p.filters);
  const rows = useMemo(() => ReportExplore.select(model,route,p),[model,route.ids,route.focus,query,filters,p]);
  const size = route.pageSize || 25;
  const pages = Math.max(1,Math.ceil(rows.length/size));
  const page = Math.min(route.page || 1,pages);
  const fields = p.colOrder.filter(k => !p.colHidden.includes(k));
  const [dragWidths, setDragWidths] = React.useState(null);
  const widths = dragWidths || p.colWidths;
  const columnWidth = key => widths[key] || ExploreColumn.width(key,p.scale);
  const tableWidth = fields.reduce((n,key) => n + columnWidth(key),0);
  const change = opts => navigate('explore',{...route,page:1,match:undefined,...opts},true);
  const offset = (page-1) * size;
  const shown = usePrintPage(page-1,size);
  const start = shown.page * shown.size;
  const searching = !!query.trim() && rows.length > 0;
  const match = route.match >= offset && route.match < Math.min(rows.length,offset+size) ? route.match : offset;
  const step = by => {
    const next = (match + by + rows.length) % rows.length;
    change({match:next,page:1 + Math.floor(next / size)});
  };
  const setFilters = next => {
    if (scoped || route.filters) change({filters:next});
    else { update({filters:next}); change({filters:undefined}); }
  };
  const tags = Object.entries(filters).flatMap(([key,values]) => values.map(value => [key,value]));
  const toggle = (key,value) => {
    const sel = filters[key] || [];
    setFilters({...filters,[key]:sel.includes(value) ? sel.filter(v => v !== value) : [...sel,value]});
  };
  const sort = key => update({sort:{key,dir:p.sort?.key === key && p.sort.dir === 'asc' ? 'desc' : 'asc'}});
  const ids = rows.map(r => r.row.instanceId);
  const pageLink = (row,tab) => openFinding(row.instanceId,tab,ids);
  const selected = scoped ? new Set(route.ids) : null;
  const hidden = selected ? [...selected].filter(id => model.get(id)?.hidden) : [];
  const grouped = useMemo(() => selected ? entries.filter(e => selected.has(e.row.instanceId)) : entries,[entries,route.ids]);
  const listed = useMemo(() => grouped.map(e => e.row),[grouped]);
  const section = route.section || 'findings';
  return <section className="ex-page">
    <FindingsTitle title={route.title || route.label}>
      {scoped && <button className="btn" onClick={() => {update({filters:{}}); navigate('explore');}}>Show all findings</button>}
    </FindingsTitle>
    {hidden.length > 0 && <p role="status">{hidden.length} hidden in this selection. Counts and scores include hidden results.{' '}
      <button className="shell-link" onClick={() => navigate('actions',{mode:'hidden',ids:hidden})}>Review hidden findings</button>
    </p>}
    <FindingsTabs section={section} choose={key => key === 'actions' ? navigate('actions') : change({section:key})}/>
    {section !== 'findings' ? <ExploreAreaGrid {...{model,section,scoped,openFinding}} entries={grouped}
      choose={value => change({section:'findings',filters:{[section]:[value]},query:''})}/> : <>
      <SetupSteps {...{model,navigate,copyText}} rows={listed}/>
      <div className="ex-toolbar">
        <input type="search" aria-label="Filter findings" placeholder="Search checks, values, controls or sources"
          value={query} onChange={e => change({query:e.target.value})} aria-describedby={searching ? 'ex-current-match' : undefined}
          onKeyDown={e => {
            if (e.nativeEvent.isComposing || !rows.length) return;
            if (searching && ['ArrowUp','ArrowDown'].includes(e.key)) {
              e.preventDefault();
              step(e.key === 'ArrowUp' ? -1 : 1);
            }
            if (e.key === 'Enter') {
              // Focus moves to Close synchronously. Prevent the same key press
              // from activating that button and instantly dismissing the drawer.
              e.preventDefault();
              pageLink(rows[e.shiftKey ? rows.length-1 : match].row,'finding');
            }
          }}/>
        <button className="btn" onClick={() => {setFilters({}); change({query:'',filters:(scoped || route.filters) ? {} : undefined});}}>Reset filters</button>
        <button className="btn" disabled={!rows.length} onClick={() => ReportExplore.download(rows,model)}>Export {rows.length} results</button>
      </div>
      {searching && <div className="flex ex-matches">
        <button className="btn" aria-label="Previous match" disabled={rows.length < 2} onClick={() => step(-1)}>↑</button>
        <button className="btn" aria-label="Next match" disabled={rows.length < 2} onClick={() => step(1)}>↓</button>
        <span id="ex-current-match" role="status">{match+1} of {rows.length} · {rows[match].row.setting || rows[match].row.checkId}</span>
        <button className="shell-link" onClick={() => pageLink(rows[match].row,'finding')}>Open match</button>
      </div>}
      <div className="ex-filterbar">
        {Object.entries(groups).map(([key,values]) => values.size ? <details key={key}><summary>
          {ReportExplore.filterNames[key]}{filters[key]?.length ? ' ('+filters[key].length+')' : ''}</summary>
          <div>{[...values].sort().map(v => <label key={v}><input type="checkbox" checked={filters[key]?.includes(v) || false}
            onChange={() => toggle(key,v)}/> {name(key,v)}</label>)}</div>
        </details> : null)}
      </div>
      {!!tags.length && <div className="flex">{tags.map(([key,v]) => <button key={key+v} className="btn" data-print=""
        onClick={() => toggle(key,v)}>{name(key,v)} ×</button>)}</div>}
      <div className="ex-between"><strong role="status">{rows.length} of {scoped ? route.ids.length : entries.length} findings</strong>
        <ExploreTableSettings {...props}/></div>
      {rows.length ? <TableWrap className="ex-results" tabIndex="0" aria-label="Filtered findings" role="region">
        <table style={{width:tableWidth}}><colgroup>{fields.map(key => <col key={key} style={{width:columnWidth(key)}}/>)}</colgroup>
          <thead><tr>{fields.map(key => <th scope="col" key={key} aria-sort={p.sort?.key === key ? (p.sort.dir === 'asc' ? 'ascending' : 'descending') : 'none'}>
            <button onClick={() => sort(key)}>{ReportExplore.labels[key]} {p.sort?.key === key ? p.sort.dir === 'asc' ? '↑' : '↓' : '↕'}</button>
            <ExploreResizer field={key} fields={fields} label={ReportExplore.labels[key]} widths={widths} scale={p.scale}
              setWidths={setDragWidths} commit={colWidths => update({colWidths})}/></th>)}</tr></thead>
          <tbody>{rows.slice(start,start+shown.size).map(({row,cells},i) =>
            <tr key={row.instanceId} aria-current={searching && i+start === match ? 'true' : undefined}
              data-decided={row.decision?.state === 'Active' ? '' : undefined}>
              {fields.map(key => <td key={key} data-col={key} data-label={ReportExplore.labels[key]}>
              {key === 'finding' ? <><button className="shell-link" onClick={() => pageLink(row,'finding')}>
                <ExploreMatch value={row.setting || row.checkId} query={query}/></button>
                <small><ExploreMatch value={row.checkId} query={query}/></small>
                {!fields.includes('status') && <DecisionBadge decision={row.decision}/>}
                {row.microsoft?.agreement === 'differs' && <small>Microsoft gives a different answer</small>}
                {row.outcome === 'NotCollected' && <small>{ReportEvidence.notCollected(row).short}</small>}
                {searching && <ExploreMatchContext entry={rows[i+start]} fields={fields} query={query}/>}
                <button className="ex-evidence" onClick={() => pageLink(row,'evidence')}>{ReportEvidence.caReview(row)?.label || 'Evidence'} →</button></>
                : key === 'controlId' ? <ExploreControl {...{model,row,filters,query}} focus={route.focus} open={pageLink}/>
                : <><span data-result={key === 'status' ? row.status : undefined}><ExploreMatch value={key === 'status' ? ReportModel.resultLabel(row) : cells[key] || '—'} query={query}/></span>
                  {key === 'status' && <DecisionBadge decision={row.decision}/>}</>}
            </td>)}</tr>)}</tbody></table></TableWrap>
        : <div className="card">No matching results. Check the selected scope or reset filters.</div>}
      <PrintLimit total={rows.length}/>
      <div className="ex-between ex-pager"><label>Rows per page <select value={size} onChange={e => change({pageSize:Number(e.target.value)})}>
        {[25,50,100].map(n => <option key={n}>{n}</option>)}</select></label>
        <div className="flex"><button className="btn" disabled={page<=1} onClick={() => change({page:page-1})}>Previous</button>
          <span>Page {page} of {pages}</span><button className="btn" disabled={page>=pages} onClick={() => change({page:page+1})}>Next</button></div></div>
    </>}
  </section>;
}
reportViews.explore = ExplorePage;
