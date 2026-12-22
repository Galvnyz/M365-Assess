function searchIndex(model) {
  const pages = Object.entries(reportSections(model).pages).map(([view, label]) => ({view, label, text:label.toLowerCase()}));
  const results = [...model.findings, ...model.indicators].filter(row => !row.hidden).map(row => ({
    row, label: row.setting || row.checkId,
    text: [row.checkId, row.setting, row.status, ReportModel.resultLabel(row), row.domain, row.current, row.recommended,
      row.severity, row.remediation, (row.frameworks || []).join(' '),
      ...Object.values(row.fwMeta || {}).map(meta => meta?.controlId),
    ].join(' ').toLowerCase(),
  }));
  return [...pages, ...results];
}

function ReportSearch({model, navigate, openFinding, dismiss}) {
  const [query, setQuery] = useState('');
  const [cursor, setCursor] = useState(0);
  const index = useMemo(() => searchIndex(model), [model]);
  const matches = useMemo(() => {
    const words = query.toLowerCase().trim().split(/\s+/);
    return index.filter(result => words.every(word => result.text.includes(word)));
  }, [index, query]);
  const count = matches.length;
  const start = Math.max(0, Math.min(cursor - 3, count - 7));
  function advance(by) { if (count) setCursor((cursor + by + count) % count); }
  function choose(result) {
    if (!result) return;
    dismiss();
    if (result.view) navigate(result.view);
    else openFinding(result.row.instanceId, 'finding', matches.filter(r => r.row).map(r => r.row.instanceId));
  }
  const keyboard = e => {
    if (e.isComposing) return;
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      advance(e.key === 'ArrowDown' ? 1 : -1);
    } else if (e.key === 'Enter') {
      e.preventDefault();
      choose(matches[cursor]);
    }
  };
  return <>
    <h2>Search the report</h2>
    <div className="search-line">
      <input data-initial-focus type="search" aria-label="Search the report" autoComplete="off"
        placeholder="Check, control, result or view" value={query} onKeyDown={keyboard}
        onChange={e => { setQuery(e.target.value); setCursor(0); }}/>
      <button aria-label="Previous match" className="icon-button" disabled={!count} onClick={() => advance(-1)}><ShellIcon name="back"/></button>
      <button aria-label="Next match" className="icon-button" disabled={!count} onClick={() => advance(1)}><ShellIcon name="forward"/></button>
    </div>
    <p role="status">{count ? <>{cursor + 1} of {count}<span className="sr"> · {matches[cursor].label}</span></> : 'No matching results'}</p>
    <div className="match-list">{matches.slice(start, start + 7).map((result, offset) =>
      <button key={result.view || result.row.instanceId} aria-current={offset + start === cursor ? 'true' : undefined}
        className="match" onClick={() => choose(result)}>
        <strong>{result.label}</strong>
        <span>{result.view ? 'Report view' : [result.row.checkId, result.row.domain, ReportModel.resultLabel(result.row)].filter(Boolean).join(' · ')}</span>
      </button>)}</div>
    <p className="muted">Use ↑ and ↓ to move between results and Enter to open.</p>
  </>;
}
