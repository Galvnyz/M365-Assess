// Basic authentication has one outcome per account and client. A direct
// denial and an impossible grant can both explain it, but count the user once.
const CaLegacy = (() => {
  const clients = {exchangeActiveSync:'Exchange ActiveSync',other:'Other legacy clients'};
  const labels = {direct:'Blocked directly',indirect:'Blocked by a requirement',conditional:'Depends on conditions',
    unknown:'Needs verification',gap:'No block found'};
  const priority = ['direct','indirect','unknown','conditional','gap'];
  const reviewOrder = ['gap','unknown','conditional','indirect','direct'];
  const confirmed = key => key === 'direct' || key === 'indirect';
  function prepare(inventory,filters,preview,individual) {
    const rules = [];
    for (const p of inventory.policies) {
      if (!p.appPolicy || (!p.enabled && !p.preview)) continue;
      const types = p.clientList.filter(CaAnalysis.legacy);
      if (!types.length) continue;
      const grant = CaPolicyAudience.legacyGrant(p,types[0]);
      if (!grant) continue;
      // The directory resolves identity assignments separately for every
      // person. Resource, network and risk scope are shared across the scan.
      const scope = CaAnalysis.scope(p,individual ? {...filters,label:inventory.label,subject:null,assignment:{status:'In scope'}} : filters);
      if (!scope) continue;
      const restrictions = [...scope.reasons];
      if (scope.exceptions.length) restrictions.push('Excludes '+scope.exceptions.map(e => inventory.label(e.id)).join(', '));
      rules.push({p,types,grant,out:scope.out,restrictions,reportOnly:p.preview && !preview});
    }
    function evaluate(person,matches,details=false) {
      const uncertain = !!person?.uncertain;
      const results = {exchangeActiveSync:'gap',other:'gap'};
      const evidence = details ? [] : null;
      for (const {p,types,grant,out,restrictions,reportOnly} of rules) {
        const assignment = person ? person.match(p) : matches?.get(p.id);
        if (assignment?.status === 'Not targeted') continue;
        const excluded = out || assignment?.status === 'Excluded';
        const kind = excluded || reportOnly ? 'gap' :
          assignment?.status === 'Needs verification' || grant.kind === 'unknown' ? 'unknown' :
          restrictions.length ? 'conditional' : grant.kind;
        for (const client of types) {
          if (priority.indexOf(kind) < priority.indexOf(results[client])) results[client] = kind;
        }
        if (details) {
          const why = excluded ? out || '' : reportOnly ? 'Report-only. This policy does not block access.' :
            kind === 'conditional' ? 'Limited to these conditions · '+restrictions.join(', ') :
            assignment?.status === 'Needs verification' ? '' : grant.why;
          evidence.push({p,types,kind,why,note:[why,assignment?.note].filter(Boolean).join(' ')});
        }
      }
      for (const client of Object.keys(clients)) {
        if (uncertain || (!inventory.complete && !confirmed(results[client]))) results[client] = 'unknown';
      }
      return {results,evidence,uncertain};
    }
    return evaluate;
  }
  function reason(record,client) {
    if (record.uncertain) return 'Membership in the selected assignment could not be verified.';
    const kind = record.results[client];
    const relevant = record.evidence.filter(r => r.types.includes(client) && r.kind === kind);
    const rule = relevant[0];
    if (kind === 'unknown' && !rule) return 'Policy data is incomplete.';
    if (!rule) return 'No matching block in the recorded policies.';
    if (confirmed(kind)) return rule.p.name+(kind === 'indirect' ? ' · '+rule.why : '');
    return rule.p.name+' · '+rule.note;
  }
  return {clients,labels,confirmed,prepare,reason,reviewOrder};
})();

// Many users share the same matching policies. Mount their full policy details
// only when requested, so large assignment lists are not copied into every row.
function CaAccountEvidence({evidence,inventory,navigate,showAudience}) {
  const [open,expand] = useState(false);
  return <details className="ca-help ca-impact-detail" onToggle={e => expand(e.currentTarget.open)}>
    <summary>Why this result?</summary>
    {open && evidence.map(({p,note}) => <CaPolicy key={p.id} {...{p,note,inventory,navigate,showAudience}}/>)}
  </details>;
}

function CaCoverageRoster({rows,groups,labels,initial='',describe,filterLabel,inventory,navigate,showAudience,showUser}) {
  const [query,search] = useState('');
  const [selection,filter] = useState(initial);
  const [page,go] = useState(0);
  const list = useMemo(() => {
    const all = selection ? groups.get(selection) : [...groups.values()].flat();
    const q = query.trim().toLowerCase();
    return q ? all.filter(r => CaUsers.search(r.user,q)) : all;
  },[groups,selection,query]);
  const start = page*20;
  return <>
    <div className="tabs" role="group" aria-label={filterLabel}>
      {[['',rows],...groups].map(([key,items]) => items.length > 0 && <button key={key}
        aria-pressed={key === selection} onClick={() => {filter(key);go(0);}}>
        {labels[key] || 'All accounts'} · {items.length.toLocaleString()}
      </button>)}
    </div>
    <div className="ca-filters">
      <label>Find an account<input type="search" autoComplete="off" value={query} placeholder="Name, sign-in address or object ID"
        onChange={e => {search(e.target.value);go(0);}}/></label>
      {list.length > 20 && <div className="flex">
        <span>{start+1}–{Math.min(start+20,list.length)} of {list.length.toLocaleString()}</span>
        <button className="btn" disabled={!page} onClick={() => go(page-1)}>Previous</button>
        <button className="btn" disabled={start+20 >= list.length} onClick={() => go(page+1)}>Next</button>
      </div>}
    </div>
    {list.slice(start,start+20).map(row => {
      const {user} = row;
      const {kind,title,reason,evidence} = describe(row);
      return <article className="ca-impact-row" key={user.id}>
        <div>
          <button className="shell-link" onClick={() => showUser(user.id)}>{user.name || user.upn || user.id} →</button>
          <small>{user.upn || user.id}</small>
          <CaAccountTags user={user}/>
        </div>
        <div>
          <b data-result={kind}>{title}</b>
          <p>{reason}</p>
          {!!evidence.length && <CaAccountEvidence {...{evidence,inventory,navigate,showAudience}}/>}
        </div>
      </article>;
    })}
    {!rows.length && <p>No accounts match this assignment in the directory snapshot.</p>}
    {!!rows.length && !list.length && <p>No matching accounts in this selection.</p>}
  </>;
}

function CaLegacyBreakdown({client,rows,explain,...props}) {
  const {labels,reviewOrder} = CaLegacy;
  const groups = useMemo(() => {
    const buckets = new Map(reviewOrder.map(k => [k,[]]));
    for (const row of rows) buckets.get(row.results[client]).push(row);
    return buckets;
  },[rows,client]);
  function describe({user,results}) {
    const record = explain(user), kind = results[client];
    return {kind,title:labels[kind],reason:CaLegacy.reason(record,client),
      evidence:record.evidence.filter(r => r.types.includes(client))};
  }
  return <CaCoverageRoster {...{...props,rows,groups,labels,describe}} filterLabel="Filter legacy sign-ins"/>;
}

function CaLegacySummary({client,rows,record,selected,choose,preview}) {
  const {labels,clients} = CaLegacy;
  const counts = {direct:0,indirect:0,conditional:0,unknown:0,gap:0};
  for (const row of rows || []) counts[row.results[client]]++;
  const single = counts.gap === 1 && rows.find(r => r.results[client] === 'gap').user;
  const legend = {direct:'Direct block',indirect:'Unmet requirement',conditional:'Conditional',unknown:'To verify',gap:'No block found'};
  const n = rows?.length, total = counts.direct+counts.indirect;
  const kind = record ? record.results[client] : counts.gap ? 'gap' : counts.unknown || !n ? 'unknown' :
    counts.conditional ? 'conditional' : 'direct';
  const summary = record ? labels[kind] : !n ? 'No matching accounts' :
    total.toLocaleString()+' of '+n.toLocaleString()+(preview ? ' would be blocked' : ' blocked');
  return <button type="button" className="ca-legacy-summary" data-client={client} data-result={kind}
    aria-pressed={selected} onClick={() => choose(client)}>
    <span className="ca-legacy-title">{clients[client]} <ShellIcon name="forward" size={17}/></span>
    <strong>{summary}</strong>
    {record ? <span>{CaLegacy.reason(record,client)}</span> : !!n && <>
      <span className="ca-legacy-bar" aria-hidden="true">
        {Object.entries(counts).map(([key,count]) => count > 0 &&
          <i key={key} style={{flex:count}} data-result={key}/>)}
      </span>
      <span className="ca-legacy-counts">
        {Object.entries(counts).map(([key,count]) => count > 0 &&
          <span key={key} data-result={key}>{legend[key]} · {count.toLocaleString()}</span>)}
      </span>
      {single && <span className="ca-legacy-gap">No block found for <b>{single.name || single.upn || single.id}</b>{single.enabled === 'False' && ' (disabled)'}</span>}
    </>}
  </button>;
}

function CaLegacyCoverage({directory,coverage,inventory,matches,preview,selected,choose,focus,navigate,showAudience,showUser}) {
  const {dir,src} = directory;
  const {hasDirectory,progress,rows:scoped,accountNote,record,explain} = coverage;
  const client = CaAnalysis.legacy(selected) ? selected : null;
  const evidence = record && record.evidence.filter(r => r.types.includes(client));
  return <>
    <section className="card ca-legacy">
      <div>
        <h2>Is basic authentication blocked?</h2>
        <p>Legacy clients can’t complete MFA or prove device compliance. Either requirement can stop a sign-in.</p>
      </div>
      {hasDirectory && !scoped ? <p role="status">Checking accounts · {progress.toLocaleString()} of {dir.users.length.toLocaleString()}</p> :
        <div className="ca-legacy-options">{Object.keys(CaLegacy.clients).map(key =>
          <CaLegacySummary key={key} client={key} rows={scoped} selected={key === client} {...{record,choose,preview}}/>)}</div>}
      <small>{hasDirectory ? <>{src.status !== 'Complete' && 'Partial directory. '}
        {accountNote}Select a client to see accounts and reasons.</> :
        matches ? 'Select a client to see which policies apply to this account.' : <>
          Policy scope only. <button className="shell-link" onClick={() => showUser('')}>Load user assignments →</button></>}
      </small>
    </section>
    {client && <section className="card ca-results ca-legacy-detail" key={client}>
      <div ref={focus} tabIndex="-1">
        <h2>{CaLegacy.clients[client]} · Basic authentication</h2>
        <p>Each account counts once. A block policy takes precedence. Otherwise, a mandatory check the client cannot satisfy can prevent access.
          “No block found” does not guarantee access.</p>
      </div>
      {hasDirectory ? scoped && <CaLegacyBreakdown key={coverage.scopeKey} {...{client,explain,inventory,navigate,showAudience,showUser}} rows={scoped}/> :
        <><b data-result={record.results[client]}>{CaLegacy.labels[record.results[client]]}</b>
          {evidence.map(({p,note}) => <CaPolicy key={p.id} {...{p,note,inventory,navigate,showAudience}}/>)}</>}
    </section>}
  </>;
}
