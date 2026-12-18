// Compare the requirement the excluded account would have faced, independently
// of the original identity scope. A second policy must actually target that user.
const CaPolicyAudience = (() => {
  function scope(p,q) {
    const {has,all,intersect} = CaAnalysis;
    const a = p.d, b = q.d;
    const narrow = [], verify = [];
    for (const [name,left,right,x = [],y = []] of [
      ['resources',a.includeApps,b.includeApps,a.excludeApps,b.excludeApps],
      ['platforms',a.platforms,b.platforms,a.excludePlatforms,b.excludePlatforms],
      ['sign-in risk',a.signInRisk,b.signInRisk],
      ['user risk',a.userRisk,b.userRisk],
    ]) {
      if (all(x) || all(y) || !intersect(left,right,x,y)) return null;
      // The other policy must include every selected value that survives
      // the original exclusions, including when the selection is open-ended.
      if (!left.length || all(left)) {
        if ((right.length && !all(right)) || y.some(id => !has(x,id))) narrow.push(name);
      } else if (left.some(id => !has(x,id) && (has(y,id) || (right.length && !all(right) && !has(right,id))))) {
        narrow.push(name);
      }
    }
    // Two named locations can describe overlapping networks. An extra
    // device filter, authentication flow, etc. needs separate verification.
    if ((b.locations.length && !all(b.locations) && (!a.locations.length || all(a.locations) ||
        a.locations.some(id => !has(b.locations,id)))) ||
        b.excludeLocations.some(id => !has(a.excludeLocations,id))) verify.push('locations');
    for (const [key,value] of Object.entries(b.restrictions)) {
      if (JSON.stringify(a.restrictions[key]) !== JSON.stringify(value)) verify.push(ReportAssessment.label(key));
    }
    if (!b.clients.length) verify.push('client types');
    return {narrow,verify};
  }

  function grants(p) {
    const d = p.d;
    const tokens = [...d.controls,
      ...d.terms.map(id => 'terms:'+id.toLowerCase()),...d.custom.map(id => 'custom:'+id.toLowerCase())];
    if (d.strength) tokens.push('strength:'+(d.strengthId || '').toLowerCase());
    const operator = String(d.operator).toUpperCase();
    const unknown = tokens.length > 1 && !['AND','OR'].includes(operator);
    const groups = tokens.length && operator === 'OR' ? [tokens] : tokens.map(t => [t]);
    if (p.session) groups.push(['session']);
    return {groups,unknown};
  }

  // Each group is an OR choice. All groups are required. A candidate choice
  // only guarantees the original requirement if every way to satisfy it does.
  function satisfies(q,token,choices) {
    return choices.includes(token) || (token.startsWith('strength:') && choices.includes('mfa') && q.knownMfa);
  }
  function names(choices,p) {
    return choices.map(t => {
      const key = t.split(':')[0];
      if (key === 'strength') return p.d.strength;
      return Object.hasOwn(CaAnalysis.protections,key) ? CaAnalysis.protections[key] : key;
    }).join(' OR ');
  }
  function denial(client,token) {
    return token === 'block' || CaAnalysis.unsupported(client,token.split(':')[0]);
  }
  function mechanism(choices,p) {
    return choices.includes('block') ? 'explicit block' : names(choices,p)+' required';
  }
  function basicBlock(groups,client) {
    return groups.find(g => g.every(token => denial(client,token)));
  }
  function legacyGrant(p,client) {
    const {groups,unknown} = grants(p);
    const blocking = basicBlock(groups,client);
    if (unknown || !p.d.clients.length) return {kind:'unknown',why:'Check the client types and grant settings.'};
    if (blocking) return blocking.includes('block') ?
      {kind:'direct',why:'This policy blocks access directly.'} :
      {kind:'indirect',why:'Basic authentication cannot satisfy the requirement for '+names(blocking,p)+'.'};
    if (groups.some(g => g.some(token => denial(client,token)))) {
      return {kind:'unknown',why:'The grant offers another option. Verify whether this client can use it.'};
    }
    // A session setting alone is not a block. Do not infer client support for
    // unmodeled grants such as custom controls.
    if (groups.some(g => !g.includes('session'))) return {kind:'unknown',why:'Verify client support for this grant.'};
    return null;
  }
  function plan(p,inventory,{legacyEffects=false}={}) {
    const {groups,unknown} = grants(p);
    if (!p.appPolicy || !p.d.clients.length || !p.clientList.length ||
        p.d.clients.some(id => id.toLowerCase() !== 'all' && !Object.hasOwn(CaAnalysis.clients,id)) ||
        !groups.length || unknown || groups.flat().some(t => t === 'strength:' ||
          !Object.hasOwn(CaAnalysis.protections,t.split(':')[0]))) {
      return {error:'Verify the resource, clients and controls in Entra. This policy cannot be compared automatically.'};
    }
    const slots = [];
    for (const client of p.clientList) {
      // For a simulation model the basic-auth outcome once, even if more
      // than one mandatory control would prevent the sign-in. By policy
      // still compares the configured controls themselves.
      const blocking = legacyEffects && CaAnalysis.legacy(client) && basicBlock(groups,client);
      if (blocking) {
        slots.push({client,choices:blocking,basic:true,mechanism:mechanism(blocking,p),
          label:'Basic auth block · '+CaAnalysis.clients[client]});
      } else for (const choices of groups) {
        slots.push({choices,client,label:names(choices,p)+' · '+CaAnalysis.clients[client]});
      }
    }
    const candidates = [];
    for (const q of inventory.policies) {
      if (p.id === q.id || !q.appPolicy || !q.clientList.some(c => p.clientList.includes(c))) continue;
      const conditions = scope(p,q);
      if (!conditions) continue;
      const other = grants(q);
      const hits = [];
      for (const [i,{choices,client,basic}] of slots.entries()) {
        if (!q.clientList.includes(client)) continue;
        const matches = token => basic ? denial(client,token) : satisfies(q,token,choices);
        const guarantee = other.groups.find(g => g.every(matches));
        const required = !!guarantee;
        if (!required && !other.groups.some(g => g.some(matches))) continue;
        const verify = [...conditions.verify];
        if (other.unknown) verify.push('grant operator');
        // The flattened session description omits configuration details.
        if (choices.includes('session')) verify.push('session settings');
        const name = basic && guarantee ? q.name+' ('+mechanism(guarantee,q)+')' : q.name;
        hits.push({i,required,verify,name});
      }
      if (hits.length) candidates.push({q,hits,narrow:conditions.narrow});
    }
    return {slots,candidates,complete:inventory.complete};
  }

  function compare(plan,person,details) {
    if (plan.error) return {status:'Needs verification',summary:plan.error,policies:[]};
    const results = plan.slots.map(() => ({covered:[],partial:[],verify:[]}));
    const policies = [];
    for (const {q,hits,narrow} of plan.candidates) {
      const assignment = person.match(q);
      if (assignment.status === 'Not targeted') continue;
      const notes = [];
      if (!q.enabled) notes.push('Does not enforce');
      if (assignment.status === 'Excluded') notes.push('Also excluded');
      const eligible = !notes.length;
      if (hits.some(h => !h.required)) notes.push('Optional grant');
      if (narrow.length) notes.push('Narrower '+narrow.join(', '));
      const checks = [...new Set(hits.flatMap(h => h.verify))];
      if (checks.length) notes.push('Verify '+checks.join(', '));
      for (const {i,required,verify,name} of hits) {
        if (!eligible || !required) continue;
        const result = results[i];
        if (assignment.status === 'Needs verification' || verify.length) result.verify.push(name);
        else if (narrow.length) result.partial.push(name);
        else result.covered.push(name);
      }
      if (details) policies.push({p:q,note:[...notes,assignment.note].join(' · '),status:assignment.status});
    }
    const missing = results.filter(r => !r.covered.length);
    const status = !missing.length ? 'Covered' :
      !plan.complete || missing.some(r => r.verify.length) ? 'Needs verification' :
      missing.length !== results.length || missing.some(r => r.partial.length) ? 'Partial' : 'No equivalent';
    const gap = plan.complete && missing.some(r => !r.partial.length && !r.verify.length);
    if (!details) return {status,gap};
    const lines = results.map((r,i) => ({
      label:plan.slots[i].label,
      mechanism:plan.slots[i].mechanism,
      match:r.covered.length ? 'Covered' : r.verify.length || !plan.complete ? 'Needs verification' :
        r.partial.length ? 'Narrower scope' : 'No equivalent',
      text:r.covered.length ? r.covered.join(', ') : [
        r.partial.length ? 'Narrower scope · '+r.partial.join(', ') : '',
        r.verify.length ? 'Verify · '+r.verify.join(', ') : '',
        !plan.complete ? 'Incomplete policy inventory' : '',
      ].filter(Boolean).join(' / ') || 'No matching requirement found',
    }));
    return {status,lines,policies,gap};
  }

  function review(user,dir,inventory,p,plan,details=false) {
    const person = CaUsers.identity(user,dir,inventory.label);
    const {status,note} = person.match(p);
    const other = status === 'Excluded' ? compare(plan,person,details) : null;
    return {user,status,note,other};
  }
  return {plan,compare,review,grants,legacyGrant};
})();

function CaOtherPolicies({other,inventory,navigate}) {
  return <div className="ca-other">
    <CaTag>{other.status}</CaTag>
    {other.summary && <p>{other.summary}</p>}
    {other.lines?.map(({label,text},i) => <div key={i}><b>{label}</b> · {text}</div>)}
    {!!other.policies.length && <details className="ca-help">
      <summary>Compare {other.policies.length} {other.policies.length === 1 ? 'policy' : 'policies'}</summary>
      {other.policies.map(({p,note,status}) => <CaPolicy key={p.id} {...{p,note,status,inventory,navigate}} assignment/>)}
    </details>}
  </div>;
}

function useCaDirectoryScan(dir,review) {
  const [rows,setRows] = useState(null);
  const [progress,setProgress] = useState(0);
  useEffect(() => {
    // Yield between chunks on large directories. Store only the verdict per
    // account and expand the evidence for the current page on demand.
    const list = [];
    let timer;
    function scan() {
      const end = Math.min(list.length+500,dir.users.length);
      for (let i = list.length; i < end; i++) {
        const user = dir.users[i];
        list.push({user,...review(user)});
      }
      if (end === dir.users.length) setRows(list);
      else { setProgress(end); timer = setTimeout(scan,0); }
    }
    scan();
    return () => clearTimeout(timer);
  },[dir,review]);
  return {rows,progress};
}

// Keep the chosen policy, scenario, search and result filters when the
// account scope changes. The previous page or person can fall out of scope.
function useCaReviewList(dir,review,accountScope) {
  const {rows:all,progress} = useCaDirectoryScan(dir,review);
  const {rows} = useCaAccountScope(all,accountScope);
  const [page,setPage] = useState(0);
  const [user,inspect] = useState(null);
  useLayoutEffect(() => {
    setPage(0);
    inspect(current => current && caInScope(current,accountScope) ? current : null);
  },[accountScope]);
  return {rows,progress,page,setPage,user,inspect};
}

function CaAudienceResults({p,dir,inventory,navigate,excluded,accountScope}) {
  const [filter,setFilter] = useState(excluded ? 'Excluded' : '');
  const [coverage,setCoverage] = useState('');
  const [query,search] = useState('');
  const plan = useMemo(() => CaPolicyAudience.plan(p,inventory),[p,inventory]);
  const review = useCallback(user => {
    const {status,other} = CaPolicyAudience.review(user,dir,inventory,p,plan);
    return {status,coverage:other?.status};
  },[dir,inventory,p,plan]);
  const {rows,progress,page,setPage,user,inspect} = useCaReviewList(dir,review,accountScope);
  const statuses = ['In scope','Excluded','Needs verification','Not targeted'];
  const outcomes = ['Covered','Partial','No equivalent','Needs verification'];
  const counts = useMemo(() => {
    const byStatus = new Map(), alternatives = new Map();
    for (const row of rows || []) {
      byStatus.set(row.status,(byStatus.get(row.status) || 0)+1);
      if (row.coverage) alternatives.set(row.coverage,(alternatives.get(row.coverage) || 0)+1);
    }
    return {byStatus,alternatives};
  },[rows]);
  const filtered = useMemo(() => {
    if (!rows) return [];
    const q = query.trim().toLowerCase();
    const list = rows.filter(row => (!filter || row.status === filter) &&
      (!coverage || row.coverage === coverage) && (!q || CaUsers.search(row.user,q)));
    if (!filter) {
      const order = ['Excluded','Needs verification','In scope','Not targeted'];
      list.sort((a,b) => order.indexOf(a.status)-order.indexOf(b.status));
    }
    return list;
  },[rows,filter,coverage,query]);
  const size = 20, first = page*size;
  const visible = useMemo(() => filtered.slice(first,first+size).map(row =>
    CaPolicyAudience.review(row.user,dir,inventory,p,plan,true)),[filtered,first,dir,inventory,p,plan]);
  if (!rows) return <p role="status">Checking assignments · {progress.toLocaleString()} of {dir.users.length.toLocaleString()} users</p>;
  if (user) return <>
    <button className="shell-link" onClick={() => inspect(null)}>← Back to users for {p.name}</button>
    <CaUserReview {...{user,dir,inventory,navigate}} preview={false}/>
  </>;
  function change(status,other='') {
    setFilter(status); setCoverage(other); setPage(0);
  }
  return <section className="card ca-results ca-audience">
    <div className="tabs" role="group" aria-label="Filter policy users">
      {['',...statuses].map(status => <button key={status} aria-pressed={filter === status}
        onClick={() => change(status)}>{status || 'All users'} · {(status ? counts.byStatus.get(status) || 0 : rows.length).toLocaleString()}</button>)}
    </div>
    {(!!counts.byStatus.get('Excluded') || !!coverage) && <div className="ca-breakdown">
      <b>Other coverage for excluded users</b>
      <div className="flex" role="group" aria-label="Filter other coverage">
        {outcomes.map(status => <button className="btn" key={status} aria-pressed={coverage === status}
          onClick={() => change('Excluded',coverage === status ? '' : status)}>{status} · {(counts.alternatives.get(status) || 0).toLocaleString()}</button>)}
      </div>
    </div>}
    <div className="ca-filters">
      <label>Search users<input type="search" placeholder="Name, sign-in address or object ID" value={query} autoComplete="off" spellCheck="false"
        onChange={e => {search(e.target.value);setPage(0);}}/></label>
      <button className="shell-link" onClick={() => {search('');change('');}}>Reset filters</button>
    </div>
    <div className="ex-between">
      <strong role="status">{filtered.length > size && (first+1).toLocaleString()+'–'+(first+visible.length).toLocaleString()+' of '}{filtered.length.toLocaleString()} {filtered.length === 1 ? 'user' : 'users'}</strong>
      {filtered.length > size && <div className="flex">
        <button className="btn" disabled={!page} onClick={() => setPage(page-1)}>Previous</button>
        <button className="btn" disabled={first+size >= filtered.length} onClick={() => setPage(page+1)}>Next</button>
      </div>}
    </div>
    {visible.length ? <div className="ca-roster">
      <div className="ca-roster-head"><b>User</b><b>Assignment and reason</b><b>Other coverage for exclusions</b></div>
      {visible.map(({user:u,status,note,other}) => <article key={u.id}>
        <div><button className="shell-link" onClick={() => inspect(u)}>{u.name || u.upn || u.id} →</button>
          <small>{u.upn || u.id}</small>
          <CaAccountTags user={u}/></div>
        <div><CaTag kind={p.enabled ? 'assignment' : 'projected'}>{status}</CaTag><p>{note}</p></div>
        {other ? <CaOtherPolicies {...{other,inventory,navigate}}/> :
          <span className="muted">{status === 'Needs verification' ? 'Verify assignment first' : '—'}</span>}
      </article>)}
    </div> : <p>No users match these filters.</p>}
  </section>;
}

function CaByPolicy({dir,inventory,navigate,initial,simulateChange,accountScope}) {
  const {policies} = inventory;
  const [id,select] = useState(() => initial?.policyId ||
    policies.find(p => p.enabled && p.excluded.some(e => ['Users','Groups','Roles','Guests'].includes(e.kind)))?.id ||
    policies.find(p => p.enabled)?.id || policies[0].id);
  const p = policies.find(item => item.id === id) || policies[0];
  return <>
    <section className="ca-results card ca-policy-select">
      <div className="ca-filters">
        <CaSelect title="Choose a policy" value={p.id} change={select}
          options={policies.map(q => [q.id,q.name+' · '+CaAnalysis.states[q.state]+' · #'+(q.index+1)])}/>
      </div>
      <CaPolicy {...{p,inventory,navigate}} note={[
        CaAnalysis.all(p.d.includeApps) ? 'All apps' : p.d.includeApps.map(inventory.label).join(', '),
        p.clientList.map(c => CaAnalysis.clients[c]).join(', '),
      ].filter(Boolean).join(' · ')}/>
      {!p.enabled && <p className="shell-warning">Assignment preview only. This policy is {p.preview ? 'report-only' : 'disabled'} and does not enforce access.</p>}
      <div className="ex-between">
        <p>In scope means the user matches the identity assignment. Sign-in conditions still apply.</p>
        {p.enabled && <button className="btn" onClick={() => simulateChange(p.id)}>Simulate a change →</button>}
      </div>
      <details className="ca-help">
        <summary>How other coverage is checked</summary>
        <p>For each excluded user, the report checks whether other enabled policies require the same controls for the same clients and scope.
          Each control and client needs a match across the full scope. Separate policies can cover different clients or controls.</p>
        <p>Partial means a control, client or part of the scope is missing. No equivalent means no matching requirement was found.
          Report-only, disabled, optional and separately excluded grants do not count.
          Needs verification flags unresolved assignments, settings or missing evidence.</p>
        <p>Comparisons use recorded app IDs. They do not combine narrower app or network scopes, expand app suites or predict a specific sign-in.
          Turn on <b>Include disabled accounts</b> to review their assignments before reactivation.</p>
      </details>
    </section>
    <CaAudienceResults key={p.id} {...{dir,inventory,navigate,p,accountScope}} excluded={initial?.excluded && initial.policyId === p.id}/>
  </>;
}
