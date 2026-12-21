// Source identities are assigned before filtering and sorting. All table cells
// stay positional so duplicate headers, leading zeroes and multiline text survive.
const ReportAssessment = (() => {
  const list = value => value == null ? [] : [].concat(value);
  const text = value => value == null ? '' : typeof value === 'object' ? JSON.stringify(value) : String(value);
  const defined = value => value != null && value !== '';
  const label = key => key.replace(/([a-z])([A-Z])/g, '$1 $2').replace(/^./, c => c.toUpperCase());
  const count = (n, name) => n + ' ' + name + (n === 1 ? '' : 's');
  const csvCell = raw => {
    let value = text(raw);
    if (/^[\s\u200B-\u200D]*[=+\-@]|^[\t\r\n]/.test(value)) value = "'" + value;
    return '"' + value.replaceAll('"','""') + '"';
  };
  function csv(headers, rows) {
    return '\ufeff' + [headers, ...rows].map(row => row.map(csvCell).join(',')).join('\r\n');
  }
  function download(value, name) {
    const url = URL.createObjectURL(new Blob([value], {type: 'text/csv;charset=utf-8'}));
    const link = document.createElement('a');
    link.href = url;
    link.download = name;
    document.body.appendChild(link);
    try { link.click(); } finally {
      link.remove();
      setTimeout(() => URL.revokeObjectURL(url), 30000);
    }
  }

  function parseCsv(input) {
    const lines = [];
    const data = input.replace(/^\uFEFF/, '').replace(/^#TYPE [^\r\n]*(?:\r\n|\n|\r)/i, '');
    let cells = [], value = '', quoted = false, closed = false, started = false;
    function nextCell() {
      cells.push(value);
      value = '';
      closed = false;
    }
    for (let i = 0; i < data.length; i++) {
      const char = data[i];
      if (quoted) {
        if (char !== '"') value += char;
        else if (data[i + 1] === '"') { value += '"'; i++; }
        else { quoted = false; closed = true; }
      } else if (char === '\n' || char === '\r') {
        if (started) {
          nextCell();
          lines.push(cells);
          cells = [];
          started = false;
        }
        if (char === '\r' && data[i + 1] === '\n') i++;
      } else {
        started = true;
        if (char === ',') nextCell();
        else if (closed || (char === '"' && value)) throw Error('Invalid CSV quoting.');
        else if (char === '"') quoted = true;
        else value += char;
      }
    }
    if (quoted) throw Error('Unterminated CSV value.');
    if (started) { nextCell(); lines.push(cells); }
    return {headers: lines.shift() || [], rows: lines};
  }

  const indexCache = new WeakMap();
  function sources(model) {
    if (indexCache.has(model)) return indexCache.get(model);
    const files = model.sources.filter(src => src && typeof src === 'object');
    const catalog = files.map(src => {
      const {sourceId, fileName, availability, rowCount} = src;
      const safeName = typeof fileName === 'string' && /^[^\\/:*?"<>|\x00-\x1f]+\.csv$/i.test(fileName);
      const unique = safeName && files.filter(s => text(s.fileName).toLowerCase() === fileName.toLowerCase()).length === 1
        && /^s[1-9]\d*$/.test(sourceId) && files.filter(s => s.sourceId === sourceId).length === 1;
      const headers = src.headers?.length ? src.headers : (src.columns ?? []);
      const known = ['Available','Empty','Blocked','Excluded','Missing','Unreadable'].includes(availability);
      const state = !unique || !known ? 'Blocked' : availability;
      const readable = state === 'Available' && Number.isSafeInteger(rowCount) && rowCount >= 0 &&
        Array.isArray(headers) && headers.length > 0 && headers.every(h => typeof h === 'string');
      const canAttach = readable && /^[0-9a-f]{64}$/i.test(src.sha256);
      return {sourceId, fileName: safeName ? fileName : '', section: src.section, collector: src.collector,
        state, status: src.status, rowCount, sha256: src.sha256, readable, canAttach,
        exclusionReason: typeof src.exclusionReason === 'string' ? src.exclusionReason : null,
        headers: Array.isArray(headers) ? headers : [], embedded: readable && model.data.reportExtras?.schemaVersion === '1.0' && model.data.reportExtras.run?.includeReportSources === true && Array.isArray(src.rows) ? src.rows : null};
    });
    indexCache.set(model, catalog);
    return catalog;
  }
  function validate(src, table) {
    if (!src.readable || table.headers.length !== src.headers.length ||
        table.headers.some((h, i) => h !== src.headers[i])) throw Error('Column headers differ from the recorded source.');
    if (table.rows.length !== src.rowCount) throw Error('Record count differs from the recorded source.');
    if (!table.rows.every(cells => Array.isArray(cells) && cells.length === src.headers.length &&
        cells.every(cell => cell === null || typeof cell === 'string'))) throw Error('A record does not match the source columns.');
    return table.rows;
  }
  async function hash(bytes) {
    if (!globalThis.crypto?.subtle) throw Error('This browser cannot verify files offline.');
    const bytesHash = new Uint8Array(await crypto.subtle.digest('SHA-256', bytes));
    return [...bytesHash].map(n => n.toString(16).padStart(2, '0')).join('');
  }
  async function verify(src, file) {
    if (!src.canAttach || file.name !== src.fileName) throw Error('Choose the original file named ' + src.fileName + '.');
    if (['31b-SharePoint-Review.csv','31c-SharePoint-Changes.csv'].includes(src.fileName) && file.size>32*1024*1024)
      throw Error('SharePoint table exceeds 32 MiB. Repeat with fewer sites or libraries.');
    const bytes = await file.arrayBuffer();
    const digest = await hash(bytes);
    if (digest !== src.sha256.toLowerCase()) throw Error('File hash differs from the recorded source.');
    return validate(src, parseCsv(new TextDecoder('utf-8', {fatal:true}).decode(bytes)));
  }

  const localFiles = new WeakMap();
  function attached(model) {
    if (!localFiles.has(model.data)) localFiles.set(model.data, new Map());
    return localFiles.get(model.data);
  }
  const verifiedTables = new WeakMap();
  function tableFor(model, src) {
    if (!src?.readable) return {};
    if (attached(model).has(src.sourceId)) return {rows: attached(model).get(src.sourceId), local: true};
    if (!src.embedded) return {};
    try {
      if (!verifiedTables.has(src)) verifiedTables.set(src, validate(src, {headers: src.headers, rows: src.embedded}));
      return {rows: verifiedTables.get(src)};
    } catch (error) { return {error: error.message}; }
  }
  const numeric = new Intl.Collator('en', {numeric: true, sensitivity: 'base'});
  function project(rows, {query = '', column, sort, descending}) {
    const search = query.toLowerCase();
    const results = [];
    for (const [index, cells] of rows.entries()) {
      if (!search || (Number.isInteger(column) ? [cells[column]] : cells)
          .some(value => text(value).toLowerCase().includes(search))) results.push({ordinal:index + 1, cells});
    }
    if (Number.isInteger(sort)) results.sort((a,b) =>
      numeric.compare(a.cells[sort], b.cells[sort]) * (descending ? -1 : 1));
    return results;
  }
  function linked(model, src, ordinal, cells) {
    const row = model.byRecord(src.sourceId, ordinal);
    if (!row || !src.readable) return null;
    if (!cells) return row;
    for (const [key, expected] of [['CheckId',row.checkId], ['Setting',row.setting]]) {
      const columns = src.headers.map((h,i) => h.toLowerCase() === key.toLowerCase() ? i : -1).filter(i => i >= 0);
      if (columns.length > 1 || (columns.length && cells[columns[0]] !== text(expected))) return null;
    }
    return row;
  }

  function collectors(model) {
    const files = sources(model);
    const records = new Map();
    for (const row of [...model.findings, ...model.indicators]) {
      if (!row.sourceRef) continue;
      const id = row.sourceRef.sourceId;
      if (!records.has(id)) records.set(id, []);
      records.get(id).push(row);
    }
    const items = model.collection.collectors;
    return items.map((item, i) => {
      const c = item || {};
      const match = f => c.Collector && f.collector === c.Collector && f.section === c.Section && f.status === c.Status;
      const candidates = files.filter(match);
      const file = candidates.length === 1 ? candidates[0] : null;
      const rows = file ? records.get(file.sourceId) || [] : [];
      return {c, file, rows, i, incomplete: c.Status !== 'Complete' || !!c.Error ||
        !!(file && !['Available','Excluded'].includes(file.state))};
    }).sort((a, b) => Number(b.incomplete) - Number(a.incomplete));
  }
  function explore(navigate, rows, title) {
    navigate('explore', {ids: rows.map(row => row.instanceId), title, label:title});
  }
  return {list, text, defined, label, count, csv, download, parseCsv, sources, verify, hash, attached, tableFor, project, linked, collectors, explore};
})();

function AssessmentFields({values, labels = {}, className = 'assess-fields', format = ReportAssessment.text}) {
  const pairs = Object.entries(values || {}).filter(([, value]) => ReportAssessment.defined(value));
  if (!pairs.length) return <p className="muted">No data recorded in this report.</p>;
  return <dl className={className}>{pairs.map(([field, value]) => <div key={field}>
    <dt>{Object.hasOwn(labels, field) ? labels[field] : ReportAssessment.label(field)}</dt>
    <dd>{format(value)}</dd>
  </div>)}</dl>;
}

function AssessmentPager({length, page, size, onPage, sizes, onSize}) {
  const pages = size ? Math.ceil(length / size) : 1;
  const first = page * size + 1, last = Math.min(length, (page + 1) * size);
  const sizer = onSize && length > sizes[0] && <label className="assess-size">Rows per page{' '}
    <select value={size || 0} onChange={e => onSize(Number(e.target.value))}>
      {sizes.map(n => <option key={n} value={n}>{n}</option>)}
      <option value={0}>All ({length})</option>
    </select></label>;
  if (pages < 2) return sizer ? <div className="flex assess-pages">{sizer}</div> : null;
  return <div className="flex assess-pages">
    <button className="btn" disabled={!page} aria-label="First page" onClick={() => onPage(0)}>«</button>
    <button className="btn" disabled={!page} onClick={() => onPage(page - 1)}>Previous</button>
    <span aria-live="polite">Page {page + 1} of {pages}</span>
    <button className="btn" disabled={page + 1 >= pages} onClick={() => onPage(page + 1)}>Next</button>
    <button className="btn" disabled={page + 1 >= pages} aria-label="Last page" onClick={() => onPage(pages - 1)}>»</button>
    {onSize && <span className="muted">Showing {first}–{last} of {length}</span>}
    {sizer}
  </div>;
}

function CollectorMessage({collector}) {
  const detail = String(collector.Error || '').trim();
  if (!detail) return <p>Review source availability and permissions before drawing conclusions from this collector.</p>;
  const technical = detail.length > 180 || /[\r\n]|request-id|GraphCollectionIncomplete|https?:\/\/|HTTP[ /]|[0-9a-f]{8}-[0-9a-f]{4}-/i.test(detail);
  if (!technical) return <p className="shell-warning">{detail}</p>;
  const summary = /\b403\b|access denied|forbidden|insufficient privileges/i.test(detail)
    ? 'Access was denied. Check the account’s permissions for this service.'
    : /\b404\b|Request_ResourceNotFound/i.test(detail)
      ? 'Some requested records could not be found or read. Verify the affected resources and access.'
      : /timed? out|timeout|\b429\b|throttl/i.test(detail)
        ? 'Requests timed out or were rate limited. Retry this collector before relying on its results.'
        : 'Collection was incomplete. Review the technical details before relying on these results.';
  return <>
    <p className="shell-warning">{summary}</p>
    <details className="collector-diagnostic">
      <summary>Technical details</summary>
      <pre>{detail}</pre>
    </details>
  </>;
}

function AssessmentCollection({model, navigate, route}) {
  const {collection} = model;
  const list = React.useMemo(() => ReportAssessment.collectors(model), [model]);
  const {query = '', status = ''} = route;
  const update = patch => navigate('assessment', {...route, page:0, ...patch}, true);
  const statuses = [...new Set(list.map(({c}) => c.Status || 'Unspecified'))];
  const rows = list.filter(({c,file}) => (!status || (c.Status || 'Unspecified') === status) &&
    [c.Collector,c.Section,c.Status,c.Error,file?.fileName].join(' ').toLowerCase().includes(query.toLowerCase()));
  const size = 15;
  const page = Math.min(route.page || 0, Math.max(0, Math.ceil(rows.length / size) - 1));
  const unavailable = model.findings.filter(row => ['Unknown','Skipped','NotLicensed'].includes(row.status));
  const reasons = [['Unknown','unknown'], ['Skipped','skipped'], ['NotLicensed','not licensed']]
    .filter(([key]) => model.totals.counts[key])
    .map(([key,label]) => model.totals.counts[key] + ' ' + label);
  const gaps = collection.incompleteCollectors;
  const summary = gaps && gaps <= list.length ? gaps + ' of ' + ReportAssessment.count(list.length,'collector') + ' incomplete'
    : gaps ? ReportAssessment.count(gaps,'incomplete collector') : collection.state;
  function exportStatus() {
    const columns = ['Section','Collector','Status','Items','Error','File','Availability','Linked observations'];
    ReportAssessment.download(ReportAssessment.csv(columns, rows.map(({c,file,rows}) =>
      [c.Section,c.Collector,c.Status,c.Items,c.Error,file?.fileName,file?.state,file ? rows.length : ''])), 'Collection-status.csv');
  }
  return <>
    <div className="card">
      <div className="eyebrow">Assessment coverage</div>
      <h2>{summary}</h2>
      {gaps > 0 && <p>Some data sources returned partial or missing results. Review the affected services below.</p>}
      {!list.length && <p>Collector status was not supplied for this assessment.</p>}
      {list.length > 0 && !collection.incompleteCollectors && <p>{ReportAssessment.count(list.length,'collector')}</p>}
      {unavailable.length > 0 && <p><strong>{ReportAssessment.count(unavailable.length,'unavailable check')}</strong> · {reasons.join(' · ')}</p>}
      {model.totals.counts.NotApplicable > 0 && <p>{model.totals.counts.NotApplicable} not applicable · {model.totals.unassessed} unassessed in total</p>}
      {model.totals.unassessed > 0 && <p>Both rates exclude unassessed checks. Licensing and applicability are separate from missing data.</p>}
      {collection.scope && <details><summary>Collection scope</summary><p className="muted">{collection.scope}</p></details>}
      {[...new Set(model.warnings)].map(text => <p className="assess-note" key={text}>{text}</p>)}
      {collection.sections.assessed.length > 0 && <p><strong>Sections assessed</strong> · {collection.sections.assessed.join(', ')}</p>}
      {collection.sections.label && <p><strong>Not in this run</strong> · {collection.sections.missing.join(', ')}</p>}
      <div className="flex">
        {unavailable.length > 0 && <button className="shell-link" onClick={() =>
          ReportAssessment.explore(navigate, unavailable, 'Unavailable checks')}>View unavailable checks</button>}
        {model.data.permissions && <button className="shell-link"
          onClick={() => navigate('assessment', {tab: 'permissions'})}>Review permissions</button>}
      </div>
    </div>
    {list.length > 0 && <>
      <div className="flex assess-tools">
        <input type="search" aria-label="Find a collector" value={query} placeholder="Find a collector or service"
          onChange={e => update({query:e.target.value})}/>
        <select aria-label="Collection status" value={status} onChange={e => update({status:e.target.value})}>
          <option value="">All statuses</option>{statuses.map(s => <option key={s}>{s}</option>)}
        </select>
        <button className="btn" disabled={!rows.length} onClick={exportStatus}>Export status</button>
      </div>
      <p className="muted" aria-live="polite">{rows.length} of {list.length} collectors · Incomplete results first</p>
      <div className="card assess-list">
        {rows.slice(page * size, (page + 1) * size).map(({c,file,rows,i,incomplete}) => <details key={i}>
          <summary><span>{c.Collector || 'Unnamed collector'}<small>{c.Section} · {ReportAssessment.count(c.Items ?? 'Unknown','record')}</small></span>
            <span className="assess-status" data-gap={incomplete}>{c.Status || 'Unspecified'}</span></summary>
          {incomplete && <CollectorMessage collector={c}/>}
          {file ? <>
            <AssessmentFields values={{source: file.fileName, availability:file.state, reason:file.exclusionReason, records:file.rowCount, linkedObservations:rows.length}}/>
            <div className="flex">
              {file.fileName && file.state !== 'Blocked' && <button className="btn" onClick={() =>
                navigate('assessment',{tab:'sources', sourceId:file.sourceId})}>View source</button>}
              {!!rows.length && <button className="shell-link" onClick={() =>
                ReportAssessment.explore(navigate, rows, c.Collector)}>Linked observations ({rows.length})</button>}
            </div>
          </> : <p className="muted">No unique source link for this collector.</p>}
        </details>)}
        {!rows.length && <p role="status">No matching collectors.</p>}
      </div>
      <AssessmentPager {...{length:rows.length, page, size}} onPage={page => update({page})}/>
    </>}
  </>;
}

// Collectors store nested snapshots (such as Conditional Access PolicyDetails)
// as compact JSON. Indent them for reading; Copy record keeps the original text.
function AssessmentValue({value}) {
  const json = React.useMemo(() => {
    if (typeof value !== 'string' || !/^\s*[[{]/.test(value)) return null;
    try { return JSON.stringify(JSON.parse(value), null, 2); } catch { return null; }
  }, [value]);
  return json ? <pre className="assess-json">{json}</pre> : value;
}

function AssessmentInspector({model, src, ordinal, rows, openFinding, copyText, dismiss}) {
  const inspector = React.useRef(null);
  React.useEffect(() => {
    inspector.current?.focus({preventScroll:true});
    inspector.current?.scrollIntoView?.({block:'nearest'});
  }, [ordinal, src.sourceId]);
  const cells = rows?.[ordinal - 1];
  const linked = ReportAssessment.linked(model, src, ordinal, cells);
  return <div className="card assess-inspector" tabIndex={-1} ref={inspector}>
    <h3>Record {ordinal} · {src.fileName}</h3>
    <div className="flex assess-tools">
      {cells && <button className="btn" onClick={() =>
        copyText(JSON.stringify({file:src.fileName, ordinal, headers:src.headers, cells},null,2))}>Copy record</button>}
      {linked && <button className="btn" onClick={() =>
        openFinding(linked.instanceId, 'evidence', [linked.instanceId])}>Open {linked.isIndicator ? 'indicator' : 'finding'}</button>}
      <button className="shell-link" onClick={dismiss}>Close record</button>
    </div>
    {cells ? <dl className="assess-fields">{cells.map((value,i) => <div key={i}>
      <dt>{i+1} · {src.headers[i] || 'Unnamed column'}</dt>
      <dd>{value == null ? <em className="muted">Null</em> : value === '' ? <em className="muted">Empty</em> : <AssessmentValue value={value}/>}</dd>
    </div>)}</dl> : <p>The source reference is recorded. Open the verified table to review the original fields.</p>}
  </div>;
}

const sourceBatch = 500;

function AssessmentTable({model, route, navigate, openFinding, copyText, src}) {
  const [revision, reload] = React.useReducer(n => n + 1, 0);
  const [message, setMessage] = React.useState('');
  const {rows, local, error} = React.useMemo(() => ReportAssessment.tableFor(model,src), [model,src,revision]);
  const {headers, sourceId} = src;
  const {query = '', column, sort, descending, ordinal} = route;
  const all = headers.map((_,i) => i);
  const shown = all.filter(i => !route.hidden?.includes(i));
  const results = React.useMemo(() => ReportAssessment.project(rows || [], {query,column,sort,descending}),
    [rows,query,column,sort,descending]);
  // One CSV is shown at a time, so every matching record is listed in a single scroll area.
  // Rows mount in batches as the reader scrolls so very large sources stay responsive.
  const [mounted, setMounted] = React.useState(sourceBatch);
  React.useEffect(() => setMounted(sourceBatch), [results]);
  const target = ordinal ? results.findIndex(r => r.ordinal === ordinal) : -1;
  const count = Math.min(results.length, Math.max(mounted, target + 1));
  const more = () => setMounted(Math.min(results.length, count + sourceBatch));
  const region = React.useRef(null), sentinel = React.useRef(null);
  React.useEffect(() => {
    const node = sentinel.current;
    if (!node || typeof IntersectionObserver !== 'function') return;
    const observer = new IntersectionObserver(entries => entries.some(e => e.isIntersecting) && more(),
      {root:region.current, rootMargin:'600px 0px'});
    observer.observe(node);
    return () => observer.disconnect();
  });
  function update(patch) {
    navigate('assessment', {...route, sourceId, page:undefined, ordinal:undefined, ...patch}, true);
  }
  async function attach(e) {
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;
    try {
      const checked = await ReportAssessment.verify(src,file);
      ReportAssessment.attached(model).set(sourceId,checked);
      setMessage('Verified against this run’s SHA-256 hash.');
      reload();
    } catch (err) { setMessage(err.message); }
  }
  function exportAll() {
    ReportAssessment.download(ReportAssessment.csv(headers,results.map(r => r.cells)), 'Source-' + sourceId + '.csv');
  }
  return <>
    <div className="card">
      <h2>{src.fileName || 'Unavailable source'}</h2>
      <p>{[src.section,src.collector,src.status].filter(Boolean).join(' · ')}</p>
      <p>{src.state} · {src.rowCount ?? 'Unknown'} records · {headers.length} columns</p>
      {rows && <p className="muted">{local ? 'Verified local file. Reloading discards its contents.' : 'Full report · source records are embedded in this file.'}</p>}
      {src.state === 'Excluded' && <p className="shell-warning">{src.exclusionReason || 'This source was excluded from the report.'} Local file contents were not verified.</p>}
      {error && <p className="shell-warning">{error}</p>}
      {!rows && src.state === 'Available' && <p>Original records are unavailable in this copy. {src.canAttach
        ? 'Choose the original CSV to verify it locally against this run.'
        : 'A table manifest with verified headers and a file hash is required.'}</p>}
      {src.canAttach && !rows && <label>Choose original CSV
        <input type="file" accept=".csv" onChange={attach}/>
      </label>}
      {local && <button className="shell-link" onClick={() => {
        ReportAssessment.attached(model).delete(sourceId); setMessage('Local file detached.'); reload();
      }}>Detach file</button>}
      {message && <p role="status">{message}</p>}
      {src.sha256 && <details><summary>Recorded SHA-256</summary><code>{src.sha256}</code></details>}
      {!rows && !!headers.length && <details><summary>Recorded columns</summary>{headers.join(' · ')}</details>}
    </div>
    {ordinal != null && (src.readable && Number.isSafeInteger(ordinal) && ordinal > 0 && ordinal <= src.rowCount
      ? <AssessmentInspector {...{model,src,ordinal,rows,openFinding,copyText}} dismiss={() => update({})}/>
      : <p role="alert">This record cannot be resolved against the source catalog.</p>)}
    {rows && <>
      <div className="flex assess-tools">
        <input type="search" value={query} placeholder="Search records" aria-label="Search records" onChange={e => update({query:e.target.value})}/>
        <select aria-label="Search column" value={column ?? ''} onChange={e => update({column:e.target.value === '' ? undefined : Number(e.target.value)})}>
          <option value="">All columns</option>
          {headers.map((name,i) => <option key={i} value={i}>{i + 1} · {name}</option>)}
        </select>
        <button className="btn" disabled={!results.length} onClick={exportAll}>Export matching rows</button>
        <button className="shell-link" onClick={() => navigate('assessment',{tab:'sources',sourceId},true)}>Reset table</button>
      </div>
      <details className="assess-columns">
        <summary>Columns · {shown.length} of {headers.length} visible</summary>
        <div className="assess-options">{headers.map((name,i) => <label key={i}>
          <input type="checkbox" checked={shown.includes(i)} disabled={shown.length === 1 && shown.includes(i)}
            onChange={() => update({hidden: all.filter(k => k === i ? shown.includes(k) : !shown.includes(k))})}/>
          {i + 1} · {name}
        </label>)}</div>
      </details>
      <p className="muted" aria-live="polite">{results.length} of {rows.length} records · Export includes every column across all matching records.</p>
      <div className="table-wrap assess-table assess-source" role="region" aria-label="Source table" tabIndex={0} ref={region}>
        <table>
          <thead><tr><th scope="col">Record</th>{shown.map(i => <th key={i} scope="col"
            aria-sort={sort === i ? descending ? 'descending' : 'ascending' : 'none'}>
            <button className="shell-link" onClick={() => update({sort:i, descending:sort === i && !descending})}>
              {headers[i] || 'Column ' + (i+1)} {sort === i ? descending ? '↓' : '↑' : '↕'}
            </button></th>)}</tr></thead>
          <tbody>{results.slice(0, count).map(({cells,ordinal:n}) => <tr key={n} aria-current={ordinal === n || undefined}>
            <th scope="row"><button className="shell-link" aria-label={'Inspect record ' + n} onClick={() => update({ordinal:n})}>#{n}</button></th>
            {shown.map(i => <td key={i}>{cells[i]?.length > 120 ? cells[i].slice(0,120) + '…' : cells[i]}</td>)}
          </tr>)}</tbody>
        </table>
        {count < results.length && <button className="shell-link assess-more" ref={sentinel} onClick={more}>
          Showing {count} of {results.length} · Load more records</button>}
      </div>
    </>}
  </>;
}

function AssessmentSources(props) {
  const {model, route, navigate} = props;
  const catalog = ReportAssessment.sources(model);
  if (!catalog.length) return <p className="card">This report contains no source catalog. Existing findings and summaries remain available.</p>;
  const src = route.sourceId && catalog.find(item => item.sourceId === route.sourceId && item.state !== 'Blocked');
  return <>
    <div className="flex assess-tools">
      <label>Source file <select value={src?.sourceId || ''} onChange={e =>
        navigate('assessment',{tab:'sources',sourceId:e.target.value},true)}>
        <option value="">All source tables ({catalog.length})</option>
        {catalog.map((s,i) => <option key={i} value={s.sourceId} disabled={s.state === 'Blocked'}>
          {s.fileName || s.collector || 'Unavailable source'} · {s.state}
        </option>)}
      </select></label>
    </div>
    {src ? <AssessmentTable key={src.sourceId} {...props} src={src}/> : <>
      {route.sourceId && <p role="status">The requested source is unavailable or ambiguous.</p>}
      <div className="card assess-list">{catalog.map((s,i) =>
        <button className="assess-line" key={i} disabled={s.state === 'Blocked'} onClick={() =>
          navigate('assessment', {tab:'sources', sourceId:s.sourceId})}>
          <span>{s.fileName || s.collector || 'Unavailable source'}<small>{s.section} · {s.collector}</small></span>
          <span>{s.state} · {s.rowCount ?? 'Unknown'} records</span>
        </button>)}</div>
    </>}
  </>;
}

const inventorySizes = [12, 25, 50, 100];

function TenantInventory({title, rows, columns, note}) {
  const [query, setQuery] = React.useState('');
  const [page, setPage] = React.useState(0);
  const [size, setSize] = React.useState(inventorySizes[0]);
  const keys = Object.keys(columns);
  const results = rows.filter(row => keys.some(k => ReportAssessment.text(row[k]).toLowerCase().includes(query.toLowerCase())));
  const shown = size ? results.slice(page * size, (page + 1) * size) : results;
  return <details className="card assess-inventory">
    <summary>{title} · {rows.length || 'Unavailable'}</summary>
    {note && <p>{note}</p>}
    {!rows.length ? <p className="muted">No records provided for this inventory.</p> : <>
      <input type="search" value={query} placeholder={'Search ' + title.toLowerCase()} aria-label={'Search ' + title}
        onChange={e => {setPage(0); setQuery(e.target.value);}}/>
      <p aria-live="polite">{results.length} matching records</p>
      <div className="table-wrap assess-table" tabIndex={0} role="region" aria-label={title}
        data-expanded={shown.length > inventorySizes[0]}>
        <table>
          <thead><tr>{Object.entries(columns).map(([key,value]) => <th scope="col" key={key}>{value}</th>)}</tr></thead>
          <tbody>{shown.map((row,i) => <tr key={i}>
            {keys.map(key => <td key={key}>{ReportAssessment.text(row[key]) || '—'}</td>)}
          </tr>)}</tbody>
        </table>
      </div>
      <AssessmentPager page={page} size={size} length={results.length} onPage={setPage}
        sizes={inventorySizes} onSize={n => {setPage(0); setSize(n);}}/>
    </>}
  </details>;
}

function TenantCard({title, icon, source, children, note}) {
  return <div className="card tenant-card">
    <div className="flex tenant-heading">
      <h2><ShellIcon name={icon} size={21}/>{title}</h2>
      {source}
    </div>
    {children}
    {note && <p className="tenant-note">{note}</p>}
  </div>;
}

function tenantCount(value) {
  return /^\d+$/.test(value) && Number.isSafeInteger(Number(value)) ? Number(value).toLocaleString() : ReportAssessment.text(value);
}

function TenantRates({rates, labels}) {
  const rows = Object.entries(rates || {});
  if (!rows.length) return <p className="muted">No data recorded in this report.</p>;
  return <dl className="tenant-rates">{rows.map(([key, rate]) => {
    const {yes, known, unknown} = rate || {};
    const percent = known > 0 && ReportAssessment.defined(yes) ? 100 * yes / known : null;
    return <div key={key}>
      <dt>{Object.hasOwn(labels,key) ? labels[key] : ReportAssessment.label(key)}</dt>
      <dd>
        {Number.isFinite(percent) ? <>
          <span className="tenant-track" aria-hidden="true"><span style={{width: percent + '%'}}/></span>
          <strong>{percent > 0 && percent < 1 ? '<1' : percent > 99 && percent < 100 ? '>99' : Math.round(percent)}%</strong>
          <span className="tenant-base">{tenantCount(yes)} of {tenantCount(known)}</span>
        </> : <span className="tenant-unavailable">Unavailable</span>}
        {unknown > 0 && <small>{tenantCount(unknown)} unknown</small>}
      </dd>
    </div>;
  })}</dl>;
}

function AssessmentTenant({model, navigate, overrides, sections}) {
  const show = key => !overrides?.hiddenElements?.includes('appendix-' + key);
  const data = model.data;
  const extras = data.reportExtras?.schemaVersion === '1.0' ? data.reportExtras.inventory : null;
  const {list, sources, defined} = ReportAssessment;
  const directory = data.tenant?.[0];
  const defaults = model.findings.filter(row => /^ENTRA-SECDEFAULT-001(?:\.|$)/.test(row.checkId));
  const mfa = data.mfaStats;
  const hybrid = data.adHybrid;
  const {securityFindings,highRiskFindings,...sync} = hybrid || {};
  const dns = list(data.dns);
  const ca = list(data.ca);
  const categories = new Map();
  const intune = [
    [/^COMPLIANCE/,'Device compliance'], [/^DEVICE/,'Device configuration'], [/^CONFIG/,'Configuration profiles'],
    [/^APP/,'App protection'], [/^SECURITY/,'Security baselines'], [/^(VPN|WIFI|REMOTE)/,'VPN and network'],
    [/^REMOVABLEMEDIA/,'Removable media'], [/^(ENROLLMENT|ENROLL|INVENTORY|AUTODISC)/,'Enrollment'],
    [/^(ENCRYPTION|MOBILEENCRYPT|FIPS)/,'Encryption'], [/^(RBAC|MAA|WIPEAUDIT|UPDATE|MOBILECODE|PORTSTORAGE)/,'Administration and updates'],
  ];
  for (const row of model.findings.filter(row => row.domain === 'Intune')) {
    const id = String(row.checkId).replace(/^INTUNE-/, '');
    const name = intune.find(([pattern]) => pattern.test(id))?.[1] || 'Other';
    if (!categories.has(name)) categories.set(name, []);
    categories.get(name).push(row);
  }
  function link(fileName, compact = false) {
    const src = sources(model).find(s => s.fileName === fileName && s.state !== 'Blocked');
    const label = 'View source · ' + fileName;
    return src && <button className="shell-link" title={compact ? fileName : undefined} aria-label={label} onClick={() =>
      navigate('assessment', {tab:'sources',sourceId:src.sourceId})}>
      {compact ? 'View source' : label}
      {compact && <ShellIcon name="forward" size={15}/>}
    </button>;
  }
  const facts = (title, values, file, labels, note) => <div className="card">
    <h2>{title}</h2>
    <AssessmentFields values={values} labels={labels}/>
    {note && <p className="muted">{note}</p>}
    {file && link(file)}
  </div>;
  const securityDefaults = extras?.securityDefaultsEnabled ?? directory?.SecurityDefaultsEnabled ??
    (defaults.length === 1 ? defaults[0].current : null);
  const defaultsLabel = /^true$/i.test(securityDefaults) ? 'Enabled' : /^false$/i.test(securityDefaults) ? 'Disabled' : securityDefaults;
  const users = {...data.users?.[0],...extras?.users};
  const strengthLabels = {phishResistant:'Phishing-resistant',standard:'Standard',weak:'Weak',none:'None or unrecorded'};
  const strength = {};
  if (mfa?.total > 0) {
    for (const key of Object.keys(strengthLabels)) {
      if (defined(mfa[key])) strength[key] = {yes:mfa[key], known:mfa.total};
    }
  }
  const states = new Map();
  for (const row of ca) states.set(row.State || 'Unknown', (states.get(row.State || 'Unknown') || 0) + 1);
  const caNote = [...states].map(([name,n]) => n + ' ' + name).join(' · ');
  const dnsNote = dns.length ? [
    dns.filter(r => r.SPF && !r.SPF.includes('Not')).length + ' SPF records',
    dns.filter(r => r.DKIMStatus === 'OK').length + ' DKIM OK',
    dns.filter(r => ['reject','quarantine'].includes(r.DMARCPolicy)).length + ' enforcing DMARC',
  ].join(' · ') : '';
  return <>
    <div className="tenant-pair">
      {show('tenant') && <TenantCard title="Directory" icon="building" source={link('01-Tenant-Info.csv',true)}>
        <AssessmentFields values={{...directory, SecurityDefaultsEnabled:defaultsLabel}}
          labels={{OrgDisplayName:'Organization',TenantId:'Tenant ID',DefaultDomain:'Default domain',
            CreatedDateTime:'Created',tenantAgeYears:'Tenant age (years)',SecurityDefaultsEnabled:'Security Defaults'}}/>
      </TenantCard>}
      <TenantCard title="Accounts" icon="groups" source={link('02-User-Summary.csv',true)}
        note={<>{defined(users.StaleMember) && 'Stale members are enabled non-guests who haven’t signed in for 90 days or have never signed in. '}
          {sections?.inventory.some(({set}) => set.id === 'users') &&
            <button className="shell-link" onClick={() => navigate('inventory',{tab:'users'})}>Review accounts in Inventory →</button>}</>}>
        <AssessmentFields className="tenant-counts" format={tenantCount} values={{
          'Total users':users.TotalUsers, Licensed:users.Licensed, 'Guest users':users.GuestUsers,
          'Cloud only':users.CloudOnly, 'On-premises sync':users.SyncedFromOnPrem, 'Disabled users':users.DisabledUsers,
          'Signed in':users.SignedIn, 'Never signed in':users.NeverSignedIn, 'Stale members':users.StaleMember,
        }}/>
      </TenantCard>
    </div>
    {show('mfa-coverage') && <div className="tenant-pair">
      <TenantCard title="MFA strength" icon="shield" source={link('03-MFA-Report.csv',true)}
        note={mfa?.total > 0 && (mfa.excluded > 0
          ? `Only MFA-capable users count as having MFA. ${tenantCount(mfa.excluded)} accounts that cannot do MFA are left out (${mfa.excludedReasons}).`
          : 'Only MFA-capable users count as having MFA: a method the authentication methods policy blocks counts as none.')}>
        <TenantRates rates={strength} labels={strengthLabels}/>
        {mfa?.total > 0 && <AssessmentFields className="tenant-admins" format={tenantCount}
          values={{'Accounts in MFA scope':mfa.total,Administrators:mfa.admins,'Admins without MFA':mfa.adminsWithoutMfa,
            'Registered but not MFA capable':mfa.registeredNotCapable,'Excluded (cannot do MFA)':mfa.excluded}}/>}
      </TenantCard>
      <TenantCard title="Registration and capability" icon="lock" source={link('03-MFA-Report.csv',true)}
        note={extras?.registration && 'Each rate excludes unknown values. SSPR means self-service password reset.'}>
        <TenantRates rates={extras?.registration} labels={{IsMfaRegistered:'MFA registered',IsMfaCapable:'MFA capable',
          IsSsprRegistered:'SSPR registered',IsSsprCapable:'SSPR capable',IsPasswordlessCapable:'Passwordless capable'}}/>
      </TenantCard>
    </div>}
    {['licenses','privileged-roles','ca-policies','email-auth'].some(show) && <div className="flex tenant-heading">
      <h2>Directory and policy inventory</h2>
      {sections?.pages.inventory && <button className="shell-link" onClick={() => navigate('inventory')}>Browse the full inventory →</button>}
    </div>}
    {show('licenses') && <TenantInventory title="Licenses" rows={list(data.licenses)} columns={{License:'SKU',Assigned:'Assigned',Total:'Total'}}
      note={link('08-License-Summary.csv')}/>}
    {show('privileged-roles') && <TenantInventory title="Privileged role assignments" rows={list(data['admin-roles'])} columns={{RoleName:'Role',MemberDisplayName:'Member'}}
      note={link('04-Admin-Roles.csv')}/>}
    {show('ca-policies') && <TenantInventory title="Conditional Access policies" rows={ca} columns={{DisplayName:'Policy',State:'State'}}
      note={<>{caNote} {sections?.pages['conditional-access'] &&
        <button className="shell-link" onClick={() => navigate('conditional-access')}>Review coverage and overlaps →</button>} {link('05-Conditional-Access.csv')}</>}/>}
    {show('email-auth') && <TenantInventory title="Email authentication" rows={dns}
      columns={{Domain:'Domain',SPF:'SPF',DKIM:'DKIM',DKIMStatus:'DKIM status',DMARC:'DMARC',DMARCPolicy:'DMARC policy'}}
      note={<>{dnsNote} {link('12-DNS-Email-Authentication.csv')}</>}/>}
    <h2>Workloads and hybrid identity</h2>
    <div className="assess-grid">
      {facts('Mailbox summary',data.mailboxSummary,'09-Mailbox-Summary.csv')}
      {facts('Mail flow',data.mailflowStats,'10-Mail-Flow.csv',{transportRules:'Enabled transport rules'})}
      {facts('SharePoint and OneDrive',data.sharepointConfig,'20b-SharePoint-Security-Config.csv',
        {SharingLevel:'SharePoint external sharing limit', OneDriveSharingLevel:'OneDrive external sharing limit', DefaultLinkType:'Default link type'},
        data.sharepointConfig && 'The more restrictive organization or site limit applies. A default link type describes a sharing choice. Check actual permissions for access.') }
      {facts('Device compliance',data.deviceStats,'13-Device-Summary.csv')}
      {show('hybrid-sync') && facts('Hybrid sync',sync,hybrid?.entraOnly ? '01-Tenant-Info.csv' : '23-Hybrid-Sync.csv',
        {pwHashSync:'Password hash sync',entraOnly:'Entra only'},hybrid?.entraOnly && 'Only Entra-side synchronization data was supplied.')}
      {facts('Active Directory security',hybrid?.entraOnly ? null : {securityFindings,highRiskFindings},'26-AD-Security.csv')}
    </div>
    <h2>Intune coverage by category</h2>
    {!categories.size ? <p className="muted">No Intune observations were supplied.</p>
      : <div className="card assess-list">{[...categories].map(([name,rows]) => {
        const {counts, observed} = ReportModel.summarize(rows);
        return <button key={name} className="assess-line" onClick={() => ReportAssessment.explore(navigate, rows, 'Intune · ' + name)}>
          <span>{name}<small>{rows.length} checks · {counts.Fail} failed · {counts.Warning} warning</small></span>
          <span>{observed.denominator ? observed.numerator + ' of ' + observed.denominator + ' passed' : 'No scored checks'}</span>
        </button>;
      })}</div>}
  </>;
}

function AssessmentDecisions({model,navigate,openFinding,sections}) {
  return <>
    <div className="flex assess-tools">
      <h2>Assessor decisions ({model.decisions.length})</h2>
      {sections?.pages.actions && <button className="btn" onClick={() => navigate('actions')}>Open actions</button>}
    </div>
    <p className="muted">Only active decisions affect the open queue. They leave collected observations and scores unchanged.</p>
    <div className="card assess-list">
      {model.decisions.map((d,i) => {
        const linked = model.findings.filter(r => r.decision === d);
        return <details key={i}>
          <summary><span>{d.setting}<small>{d.checkId} · {d.type}</small></span><span>{d.state}</span></summary>
          <AssessmentFields values={{approvedBy:d.approvedBy, approvedAt:d.approvedAt, expiresAt:d.expiresAt,
            justification:d.justification, evidence:d.evidence, observedValue:d.observedValue}}/>
          {linked.length === 1 && <button className="shell-link" onClick={() =>
            openFinding(linked[0].instanceId,'finding',[linked[0].instanceId])}>View original finding</button>}
        </details>;
      })}
      {!model.decisions.length && <p>No decisions recorded.</p>}
    </div>
  </>;
}

// The final external manifest is written after HTML generation. Its entries can
// be compared with this snapshot and any explicitly selected local artifacts.
async function checkAssessmentManifest(model, manifest, files = []) {
  if (manifest?.toolName !== 'M365-Assess' || !Array.isArray(manifest.outputArtifacts) ||
      !Number.isFinite(Date.parse(manifest.generatedAtUtc))) throw Error('Unrecognized provenance format.');
  const {data} = model;
  const run = data.reportExtras?.run || {};
  const tenant = data.tenant?.[0]?.TenantId || data.assessmentDecisions?.tenantId || run.tenantId;
  if (!tenant || !manifest.tenantId || String(tenant).toLowerCase() !== String(manifest.tenantId).toLowerCase()) {
    throw Error('The tenant could not be matched to this report.');
  }
  if (Date.parse(manifest.generatedAtUtc) < Date.parse(data.assessedAt)) throw Error('The manifest predates this assessment.');
  for (const key of ['toolVersion','registryDataVersion','environment']) {
    if (run[key] && run[key] !== manifest[key]) throw Error('The manifest describes a different run.');
  }
  const artifacts = new Map();
  for (const item of manifest.outputArtifacts) {
    if (typeof item?.name !== 'string' || !/^[^\\/:*?"<>|\x00-\x1f]+$/.test(item.name) ||
        !/^[a-f0-9]{64}$/i.test(item.sha256) || artifacts.has(item.name.toLowerCase())) {
      throw Error('Invalid or ambiguous manifest entries.');
    }
    artifacts.set(item.name.toLowerCase(),item);
  }
  const expected = [...ReportAssessment.sources(model).filter(s => s.readable),
    ...ReportAssessment.list(data.reportExtras?.artifacts).filter(a => a.availability === 'Available')]
    .filter(s => s.fileName && s.sha256);
  if (!expected.length) throw Error('No recorded source or attachment hashes to identify this run.');
  const different = [];
  for (const src of expected) {
    const item = artifacts.get(src.fileName.toLowerCase());
    if (item && item.sha256.toLowerCase() === src.sha256.toLowerCase()) continue;
    // Regeneration creates new companions. Never count them as verified originals.
    if (run.regenerated === true && ['workbook','bridge'].includes(src.kind) &&
        data.reportExtras.artifacts?.includes(src)) {
      different.push(src.fileName);
      continue;
    }
    throw Error('Missing or mismatched source · ' + src.fileName);
  }
  const checked = new Set();
  for (const file of files) {
    const key = file.name.toLowerCase();
    const item = artifacts.get(key);
    if (!item || checked.has(key) || item.bytes !== file.size ||
        await ReportAssessment.hash(await file.arrayBuffer()) !== item.sha256.toLowerCase()) {
      throw Error('Missing or mismatched local artifact · ' + file.name);
    }
    checked.add(key);
  }
  if (different.length === expected.length) throw Error('No matching hashes to identify this run.');
  return {matched:expected.length-different.length,checked,different};
}

function AssessmentRun({model,navigate}) {
  const {data} = model;
  const extras = data.reportExtras?.schemaVersion === '1.0' ? data.reportExtras : {};
  const run = extras.run || {};
  const [result, setResult] = React.useState(null);
  async function verify(e) {
    const files = Array.from(e.target.files);
    e.target.value = '';
    if (!files.length) return;
    setResult({pending:true});
    try {
      const manifests = files.filter(file => file.name === '_Assessment-Provenance.json');
      if (manifests.length !== 1) throw Error('Select exactly one original _Assessment-Provenance.json.');
      const manifest = JSON.parse((await manifests[0].text()).replace(/^\uFEFF/,''));
      const checked = await checkAssessmentManifest(model,manifest,files.filter(f => f !== manifests[0]));
      setResult({manifest,...checked});
    } catch (e) { setResult({error:e instanceof SyntaxError ? 'Unreadable provenance JSON.' : e.message}); }
  }
  return <>
    <div className="card">
      <h2>Assessment run</h2>
      <AssessmentFields values={{collected:data.assessedAt, generated:run.generatedAtUtc, durationSeconds:run.durationSeconds,
        toolVersion:run.toolVersion || data.permissions?.assessmentVersion, registryDataVersion:run.registryDataVersion,
        environment:run.environment, authentication:data.permissions?.authMode, compact:run.compact, quickScan:run.quickScan,
        privateSources:run.includeReportSources, reportSchema:data.schemaVersion, sourceSchema:extras.schemaVersion}}/>
      {model.collection.scope && <p>{model.collection.scope}</p>}
    </div>
    <h2>Recorded files and hashes</h2>
    <div className="card assess-list">
      {ReportAssessment.list(extras.artifacts).map((a,i) => <details key={i}>
        <summary>{a.fileName || a.kind} · {a.availability}</summary>
        <AssessmentFields values={{bytes:a.size, sha256:a.sha256}}/>
      </details>)}
      {ReportAssessment.sources(model).map((s,i) => <details key={i}>
        <summary>{s.fileName || s.collector} · {s.state}</summary>
        <AssessmentFields values={{records:s.rowCount,sha256:s.sha256}}/>
        {s.readable && <button className="shell-link" onClick={() => navigate('assessment',{tab:'sources',sourceId:s.sourceId})}>Inspect source</button>}
      </details>)}
      {!model.sources.length && !extras.artifacts?.length && <p>No file metadata was supplied.</p>}
    </div>
    <div className="card">
      <h2>Verify external provenance</h2>
      {run.regenerated && <p className="shell-warning">This report was regenerated. The HTML and companion files may differ from the original manifest. Only selected files are checked byte for byte.</p>}
      <p>Select the final _Assessment-Provenance.json and any original files you want to check. The manifest is written after report generation. Its hashes can detect differences but do not authenticate the author.</p>
      <label>Choose manifest and optional artifacts <input type="file" multiple disabled={result?.pending} onChange={verify}/></label>
      {result?.pending && <p role="status">Checking files locally…</p>}
      {result?.error && <p role="alert">{result.error}</p>}
      {result?.manifest && <>
        {result.different.length > 0 && <p role="alert" className="shell-warning">
          Regenerated files that are missing from or differ from this manifest remain unverified · {result.different.join(', ')}
        </p>}
        <p role="status">{result.matched} recorded hashes agree with the manifest. {result.checked.size} selected {result.checked.size === 1 ? 'file' : 'files'} verified byte for byte.</p>
        <AssessmentFields values={{manifestGenerated:result.manifest.generatedAtUtc, durationSeconds:result.manifest.durationSeconds,
          toolVersion:result.manifest.toolVersion,registryDataVersion:result.manifest.registryDataVersion,
          environment:result.manifest.environment, sections:result.manifest.sectionsRun, collectors:result.manifest.collectorsRun}}/>
        {result.manifest.outputArtifacts.map(item => <details key={item.name}>
          <summary>{item.name} · {result.checked.has(item.name.toLowerCase()) ? 'File verified' : 'File not selected'}</summary>
          <code>{item.sha256}</code>
        </details>)}
      </>}
    </div>
  </>;
}

function AssessmentPage(props) {
  const views = {
    tenant:['Tenant overview',AssessmentTenant], collection:['Collection',AssessmentCollection],
    sources:['Source tables',AssessmentSources], permissions:['Permissions',AssessmentPermissions],
    decisions:['Decisions',AssessmentDecisions], run:['Run details',AssessmentRun],
  };
  const tab = Object.hasOwn(views,props.route.tab) ? props.route.tab : 'tenant';
  const View = views[tab][1];
  return <section className="assess" aria-label="Assessment details">
    <h1>Assessment details</h1>
    <div className="flex assess-tabs" role="group" aria-label="Assessment view">
      {Object.entries(views).map(([id,[label]]) => <button key={id} className="shell-link"
        aria-pressed={id === tab} onClick={() => props.navigate('assessment',{tab:id})}>{label}</button>)}
    </div>
    <View {...props}/>
  </section>;
}

reportViews.assessment = AssessmentPage;
