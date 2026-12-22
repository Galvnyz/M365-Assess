// ======================== Filter bar ========================
function FilterBar({ filters, setFilters, counts, total, search, setSearch, inFindings }) {
  const [domainOpen, setDomainOpen] = useState(false);
  const [fwOpen, setFwOpen] = useState(false);
  const domainRef = useRef(null);
  const fwRef = useRef(null);

  useEffect(() => {
    if (!domainOpen) return;
    const onKey     = e => { if (e.key === 'Escape') setDomainOpen(false); };
    const onOutside = e => { if (domainRef.current && !domainRef.current.contains(e.target)) setDomainOpen(false); };
    document.addEventListener('keydown',   onKey);
    document.addEventListener('mousedown', onOutside);
    return () => {
      document.removeEventListener('keydown',   onKey);
      document.removeEventListener('mousedown', onOutside);
    };
  }, [domainOpen]);

  useEffect(() => {
    if (!fwOpen) return;
    const onKey     = e => { if (e.key === 'Escape') setFwOpen(false); };
    const onOutside = e => { if (fwRef.current && !fwRef.current.contains(e.target)) setFwOpen(false); };
    document.addEventListener('keydown',   onKey);
    document.addEventListener('mousedown', onOutside);
    return () => {
      document.removeEventListener('keydown',   onKey);
      document.removeEventListener('mousedown', onOutside);
    };
  }, [fwOpen]);

  const update = (k, v) => {
    setFilters(f => {
      const cur = new Set(f[k]);
      if (cur.has(v)) cur.delete(v); else cur.add(v);
      return { ...f, [k]: [...cur] };
    });
  };
  const active = filters.status.length + (filters.sequence||[]).length + filters.severity.length + filters.framework.length + filters.domain.length + (filters.profile||[]).length + (filters.area||[]).length;
  // #1060: area filter set by a posture tile. Shown only while active, as a
  // removable chip, because it has no picker of its own.
  const areaGroup = (filters.area||[]).length === 0 ? null : (
    <div className="filter-group">
      <span className="filter-group-label">Area</span>
      {filters.area.map(id => {
        const def = PT_TILE_DEFS.find(d => d.id === id);
        const n = FINDINGS.filter(f => ptTileHasCheck(id, f.checkId)).length;
        return (
          <button key={id} className="chip selected" onClick={() => update('area', id)} title="Remove this area filter">
            {def ? def.label : id}<span className="ct">{n}</span><span aria-hidden="true" style={{marginLeft:4}}>×</span>
          </button>
        );
      })}
    </div>
  );
  const hasActiveFilters = search.length > 0 || active > 0;
  const isActive = hasActiveFilters && inFindings;

  // [data-value, css-class, optional-display-label]
  const statusChips = [
    ['Fail','fail'], ['Warning','warn'], ['Review','review'], ['Pass','pass'], ['Info','info'],
    ['Skipped','skipped'], ['Unknown','unknown'],
    ['NotApplicable','notapplicable','Not Applicable'],
    ['NotLicensed','notlicensed','Not Licensed'],
  ];
  const sevChips = [ ['critical','crit','Critical'],['high','high','High'],['medium','med','Medium'],['low','low','Low'] ];
  // #898: sequence chips. Multi-select; matches the table column + state-strip
  // pill semantics. Lane (now/soon/later) for active remediation; "done" for
  // Pass status; the "—" / no-sequence case is filtered via "none".
  const seqChips = [
    ['now','now','Now'],
    ['soon','next','Next'],
    ['later','later','Later'],
    ['done','done','Done'],
  ];

  const DOM_ORDER = ['Entra ID','Conditional Access','Enterprise Apps','Exchange Online','Intune','Defender','Purview / Compliance','SharePoint & OneDrive','Teams','Forms','Power BI','Power Platform','Active Directory','SOC 2','Value Opportunity'];
  const domainList = DOM_ORDER.filter(d => counts.domain[d]).concat(
    Object.keys(counts.domain).filter(d => !DOM_ORDER.includes(d)).sort()
  );

  // Issue #847: level chip group renders inline alongside other groups (no
  // longer a dedicated row). Compute it eagerly so JSX stays flat.
  const levelGroup = (() => {
    const singleFw = filters.framework.length === 1 ? filters.framework[0] : null;
    if (!singleFw) return null;
    const isCmmc = singleFw.startsWith('cmmc');
    const isCis  = singleFw.startsWith('cis-');
    if (!isCmmc && !isCis) return null;
    const c = { L1: 0, L2: 0, L3: 0, E3: 0, E5only: 0 };
    FINDINGS.forEach(f => {
      const profs = [].concat(f.fwMeta?.[singleFw]?.profiles || []);
      if (profs.length === 0) return;
      // Issue #844: chip counts reflect the registry's exact tags. No
      // synthetic inheritance. See docs/LEVELS.md.
      if (matchProfileToken(profs, 'L1')) c.L1++;
      if (matchProfileToken(profs, 'L2')) c.L2++;
      if (matchProfileToken(profs, 'L3')) c.L3++;
      const hasE3 = profs.some(p => p.startsWith('E3'));
      if (hasE3) c.E3++; else c.E5only++;
    });
    const tokenList = isCmmc
      ? ['L1','L2','L3'].filter(t => c[t] > 0)
      : ['L1','L2','E3','E5only'].filter(t => c[t] > 0);
    if (!tokenList.length) return null;
    const lvlCss = { L1: 'level', L2: 'level2', L3: 'level3', E3: 'lic', E5only: 'lic5' };
    const lvlLabel = { L1: 'L1', L2: 'L2', L3: 'L3', E3: 'E3', E5only: 'E5 only' };
    return (
      <div className="filter-group">
        <span className="filter-group-label">Level</span>
        {tokenList.map(tok => (
          <button key={tok} className={'chip ' + (lvlCss[tok]||'level') + ((filters.profile||[]).includes(tok) ? ' selected' : '')} onClick={() => update('profile', tok)}>
            {lvlLabel[tok]}<span className="ct">{c[tok]||0}</span>
          </button>
        ))}
      </div>
    );
  })();

  return (
    <div className={'filter-bar' + (isActive ? ' filter-bar-active' : '')}>
      {/* Issue #847: search row stays as a dedicated full-width row. */}
      <div className="fb-row fb-row-search">
        <div className="fb-search">
          <svg width="15" height="15" viewBox="0 0 16 16" fill="none" stroke="currentColor" strokeWidth="1.6"><circle cx="7" cy="7" r="5"/><path d="M11 11l3 3"/></svg>
          <input value={search} onChange={e=>setSearch(e.target.value)} placeholder="Search findings, check IDs, categories…"/>
          {search && <button className="fb-clear-x" onClick={()=>setSearch('')} aria-label="Clear">×</button>}
        </div>
      </div>
      {/* Issue #847: single flowing row for STATUS / SEVERITY / FRAMEWORK / DOMAIN /
          LEVEL groups separated by vertical dividers. Groups break as units when
          the viewport is narrower than the combined width; chips within a group
          still wrap internally as a fallback. Clear-all sits inline at the end
          when filters are active (was a dedicated trailing row). */}
      <div className="fb-row fb-row-flow">
        {areaGroup}
        {areaGroup && <div className="filter-divider"/>}
        <div className="filter-group">
          <span className="filter-group-label">Status</span>
          {statusChips
            .filter(([v]) => (counts.status[v] || 0) > 0 || filters.status.includes(v))
            .map(([v,cls,label])=>(
              <button key={v} className={'chip '+cls+(filters.status.includes(v)?' selected':'')} onClick={()=>update('status',v)} title={STATUS_TIP[v]}>
                <span className="dot"/>{label || v}<span className="ct">{counts.status[v]||0}</span>
              </button>
            ))}
        </div>
        <div className="filter-divider"/>
        {/* #898: SEQUENCE filter group. Same semantic as the table column +
            state strip pill. Multi-select. */}
        <div className="filter-group">
          <span className="filter-group-label">Sequence</span>
          {seqChips
            .filter(([v]) => (counts.sequence?.[v] || 0) > 0 || (filters.sequence||[]).includes(v))
            .map(([v,cls,label]) => (
              <button key={v} className={'chip ' + cls + ((filters.sequence||[]).includes(v) ? ' selected' : '')} onClick={() => update('sequence', v)}>
                {label}<span className="ct">{counts.sequence?.[v]||0}</span>
              </button>
            ))}
        </div>
        <div className="filter-divider"/>
        <div className="filter-group">
          <span className="filter-group-label">Severity</span>
          {sevChips.map(([v,cls,label])=>(
            <button key={v} className={'chip '+cls+(filters.severity.includes(v)?' selected':'')} onClick={()=>update('severity',v)}>
              <span className="dot"/>{label}<span className="ct">{counts.severity[v]||0}</span>
            </button>
          ))}
        </div>
        <div className="filter-divider"/>
        <div className="filter-group" ref={fwRef}>
          <span className="filter-group-label">Framework</span>
          <button className={'chip chip-more'+(filters.framework.length?' selected':'')} onClick={()=>setFwOpen(o=>!o)}>
            {filters.framework.length ? `${filters.framework.length} selected` : 'All frameworks'}
            <svg width="10" height="10" viewBox="0 0 10 10" style={{marginLeft:4,opacity:.6}}><path d="M2 3l3 3 3-3" stroke="currentColor" strokeWidth="1.4" fill="none"/></svg>
          </button>
          {fwOpen && (
            <div className="domain-menu">
              {FRAMEWORKS.map(f=>(
                <label key={f.id} className={'domain-opt'+(filters.framework.includes(f.id)?' sel':'')}>
                  <input type="checkbox" checked={filters.framework.includes(f.id)} onChange={()=>update('framework',f.id)}/>
                  <span style={{fontFamily:'var(--font-mono)',fontSize:12}}>{f.id}</span>
                  <span className="ct">{counts.framework[f.id]||0}</span>
                </label>
              ))}
            </div>
          )}
        </div>
        <div className="filter-divider"/>
        <div className="filter-group" ref={domainRef}>
          <span className="filter-group-label">Domain</span>
          <button className={'chip chip-more'+(filters.domain.length?' selected':'')} onClick={()=>setDomainOpen(o=>!o)}>
            {filters.domain.length ? `${filters.domain.length} selected` : 'All domains'}
            <svg width="10" height="10" viewBox="0 0 10 10" style={{marginLeft:4,opacity:.6}}><path d="M2 3l3 3 3-3" stroke="currentColor" strokeWidth="1.4" fill="none"/></svg>
          </button>
          {domainOpen && (
            <div className="domain-menu">
              {domainList.map(d => (
                <label key={d} className={'domain-opt'+(filters.domain.includes(d)?' sel':'')}>
                  <input type="checkbox" checked={filters.domain.includes(d)} onChange={()=>update('domain',d)}/>
                  <span>{d}</span>
                  <span className="ct">{counts.domain[d]||0}</span>
                </label>
              ))}
            </div>
          )}
        </div>
        {levelGroup && <div className="filter-divider"/>}
        {levelGroup}
        {active > 0 && (
          <button className="filter-clear filter-clear-inline"
            onClick={()=>setFilters({status:[],sequence:[],severity:[],framework:[],domain:[],profile:[],area:[]})}>
            Clear {active} filter{active===1?'':'s'}
          </button>
        )}
      </div>
    </div>
  );
}

// ======================== Search highlight helper ========================
function Highlight({ text, query }) {
  if (!query || !text) return text || null;
  const str = String(text);
  const q = query.toLowerCase();
  const parts = [];
  let lower = str.toLowerCase();
  let last = 0, idx;
  while ((idx = lower.indexOf(q, last)) !== -1) {
    if (idx > last) parts.push(str.slice(last, idx));
    parts.push(<mark key={idx} className="search-hl">{str.slice(idx, idx + q.length)}</mark>);
    last = idx + q.length;
  }
  if (last < str.length) parts.push(str.slice(last));
  return parts.length ? parts : text;
}
