// A simulation changes one policy in memory. The only possible difference is
// the scope that loses or gains that policy. Compare each requirement there
// against the unchanged policies using the same rules as the policy audience.
const CaSimulationModel = (() => {
  const identityKinds = ['Users','Groups','Roles','Guests'];
  function describe(ex,label) {
    return ex.kind.replace(/s$/,'')+' · '+label(ex.id);
  }

  function prepare(p,ex,inventory) {
    const removing = !!ex;
    const identity = removing && identityKinds.includes(ex.kind);
    const changed = removing ? {...p,excluded:p.excluded.filter(item => item !== ex)} : null;
    let target = changed || p, check = '', outside = false;
    const scope = removing ? describe(ex,inventory.label) : 'Entire policy';
    // For a resource or condition change, compare only the newly added
    // slice. Never credit a policy covering unrelated apps or platforms.
    if (removing && !identity) {
      const d = p.d, {all,has} = CaAnalysis;
      const field = ex.kind === 'Apps' ? 'includeApps' : ex.kind.toLowerCase();
      const include = d[field], exclude = 'exclude'+ex.kind;
      const other = d[exclude].filter(id => id.toLowerCase() !== ex.id.toLowerCase());
      const scoped = include.length && !all(include) && !has(include,ex.id);
      if (ex.kind === 'Platforms' && scoped) outside = true;
      if (ex.kind === 'Apps' && (scoped || other.length && !other.every(id => /^[a-f0-9-]{36}$/i.test(id))))
        check = 'Verify resource and app suite membership in Entra.';
      if (ex.kind === 'Locations' && (scoped || other.length))
        check = 'Named locations may overlap. Verify which networks remain excluded.';
      target = {...changed,d:{...d,[field]:[ex.id],[exclude]:[]}};
    }
    const plan = CaPolicyAudience.plan(target,inventory,{legacyEffects:true});
    const action = removing ? 'Gains coverage' : 'Loses coverage';
    const retained = removing ? 'Already covered' : 'Still covered';
    const review = 'Needs verification', same = 'No change';
    function evaluate(person,details) {
      const before = person.match(p);
      const after = identity ? person.match(changed) : before;
      const unchanged = note => ({status:same,note,changed:false});
      const uncertain = note => ({status:review,note,changed:false});
      if (before.status === 'Not targeted') return unchanged(before.note);
      if (outside) return unchanged('This platform is outside the policy’s included platforms.');
      if (identity) {
        const removed = person.evaluate([ex]);
        if (!removed.yes.length && !removed.pending.length) return unchanged('This exclusion does not match the user. '+before.note);
        if (after.status === 'Excluded') return unchanged('Still excluded. '+after.note);
        if (after.status === 'Not targeted') return unchanged(after.note);
        if (before.status === 'Needs verification' || after.status === 'Needs verification')
          return uncertain(before.status === 'Needs verification' ? before.note : after.note);
        if (before.status !== 'Excluded' || after.status !== 'In scope') return unchanged(before.note);
      } else if (before.status === 'Excluded') return unchanged(before.note);
      else if (before.status === 'Needs verification') return uncertain(before.note);
      if (check) return uncertain(check);
      const other = CaPolicyAudience.compare(plan,person,details);
      // Several individually narrower policies might together cover the
      // entire slice. Count a gain/loss only when a requirement has no match.
      const status = other.status === 'Covered' ? retained : other.gap ? action : review;
      const note = identity ? before.note+'. After removal · '+after.note :
        before.note+(removing ? '. Newly included for '+scope : '. This policy would stop enforcing its controls.');
      return {status,note,changed:true,other};
    }
    return {removing,action,retained,review,same,plan,evaluate};
  }
  return {prepare,describe};
})();

function CaImpactEvidence({row,scenario,p,inventory,navigate}) {
  const {other} = row;
  if (!other) return null;
  if (other.summary) return <p>{other.summary}</p>;
  const lostOrGained = other.lines.filter(line => line.match === 'No equivalent');
  const original = scenario.removing ? 'After' : 'Before';
  function cell(line,side) {
    if (side === original) return <span>{p.name}{line.mechanism && ' ('+line.mechanism+')'}
      {line.match === 'Covered' && <small>Also covered by {line.text}</small>}</span>;
    return <span className={line.match === 'No equivalent' ? 'ca-missing' : ''}>{line.text}</span>;
  }
  return <>
    {lostOrGained.length > 0 && <p className="ca-impact-controls">
      {lostOrGained.map(({label},i) => <span key={i}>{scenario.removing ? 'Added' : 'Removed'} · {label}</span>)}
    </p>}
    {row.status === scenario.retained && <p>Coverage retained through {[...new Set(other.lines.map(line => line.text))].join(' · ')}</p>}
    {row.status === scenario.review && <p>Check the assignment or narrower scope before assuming coverage changes.</p>}
    <details className="ca-help ca-impact-detail">
      <summary>Compare before and after</summary>
      <div className="ca-diff">
        <div className="ca-diff-head"><b>Requirement and client</b><b>Before</b><b>After</b></div>
        {other.lines.map((line,i) => <div key={i}>
          <b>{line.label}</b>{cell(line,'Before')}{cell(line,'After')}
        </div>)}
      </div>
      {!!other.policies.length && <div className="ca-results">
        <h3>Other policies considered</h3>
        {other.policies.map(({p:q,note,status}) => <CaPolicy key={q.id} p={q} {...{note,status,inventory,navigate}} assignment/>)}
      </div>}
    </details>
  </>;
}

function CaImpactResults({p,ex,dir,inventory,navigate,accountScope}) {
  const scenario = useMemo(() => CaSimulationModel.prepare(p,ex,inventory),[p,ex,inventory]);
  const {action,retained,review,same} = scenario;
  const evaluate = useCallback((user,details) => scenario.evaluate(CaUsers.identity(user,dir,inventory.label),details),
    [scenario,dir,inventory]);
  const scan = useCallback(user => {
    const {status,changed} = evaluate(user,false);
    return {status,changed};
  },[evaluate]);
  const {rows,progress,page,setPage:go,user,inspect} = useCaReviewList(dir,scan,accountScope);
  const [filter,select] = useState('');
  const [query,search] = useState('');
  const groups = useMemo(() => {
    if (!rows) return null;
    const grouped = new Map([action,review,retained,same].map(key => [key,[]]));
    for (const row of rows) grouped.get(row.status).push(row);
    return grouped;
  },[rows,action,review,retained,same]);
  const filtered = useMemo(() => {
    if (!groups) return [];
    const list = filter ? groups.get(filter) : [...groups.values()].flat();
    const q = query.trim().toLowerCase();
    return q ? list.filter(r => CaUsers.search(r.user,q)) : list;
  },[groups,filter,query]);
  const first = page*20;
  const visible = useMemo(() => filtered.slice(first,first+20).map(({user}) =>
    ({user,...evaluate(user,true)})),[filtered,first,evaluate]);
  if (!rows) return <p role="status">Comparing coverage · {progress.toLocaleString()} of {dir.users.length.toLocaleString()} users</p>;
  if (user) return <>
    <button className="shell-link" onClick={() => inspect(null)}>← Back to simulated changes</button>
    <p>Recorded assignments before the simulated change</p>
    <CaUserReview {...{user,dir,inventory,navigate}} preview={false}/>
  </>;
  const affected = rows.filter(r => r.changed);
  const disabled = affected.filter(r => r.user.enabled === 'False').length;
  const targetUser = ex?.kind === 'Users' && dir.users.find(u => u.id === ex.id.toLowerCase());
  const count = n => n.toLocaleString()+(n === 1 ? ' user' : ' users');
  return <section className="card ca-results ca-impact">
    <div className="ex-between">
      <h2>Coverage impact</h2>
      <span className="muted">{count(rows.length)} checked</span>
    </div>
    <CaHiddenAccount user={targetUser} accountScope={accountScope} exclusion/>
    <p><b>{count(affected.length)}</b> would
      {scenario.removing ? ' enter this policy’s scope' : ' leave this policy’s scope'} for the modeled sign-ins.
      {disabled > 0 && ' Includes '+ReportAssessment.count(disabled,'disabled account')+' shown as if reactivated.'}
      {' '}Select a result below to see the users and compare their requirements.</p>
    {scenario.plan.slots?.some(slot => slot.basic) && <p className="ca-legacy-note"><ShellIcon name="ban" size={17}/>
      <span>For legacy clients, the preview models basic authentication. An explicit block or a mandatory MFA or device check can keep it blocked.</span></p>}
    <div className="ca-impact-stats" role="group" aria-label="Filter by coverage impact">
      {[...groups].map(([key,list]) => <button key={key} data-impact={key} aria-pressed={filter === key}
        onClick={() => {select(filter === key ? '' : key);go(0);}}>
        <strong>{list.length.toLocaleString()}</strong><span>{key}</span>
      </button>)}
    </div>
    <div className="ca-filters">
      <label>Search users<input type="search" placeholder="Name, sign-in address or object ID" value={query} autoComplete="off" spellCheck="false"
        onChange={e => {search(e.target.value);go(0);}}/></label>
      <button className="shell-link" onClick={() => {select('');search('');go(0);}}>Show all users</button>
    </div>
    <div className="ex-between">
      <strong role="status">{filtered.length > 20 && (first+1).toLocaleString()+'–'+(first+visible.length).toLocaleString()+' of '}{count(filtered.length)}</strong>
      {filtered.length > 20 && <div className="flex">
        <button className="btn" disabled={!page} onClick={() => go(page-1)}>Previous</button>
        <button className="btn" disabled={first+20 >= filtered.length} onClick={() => go(page+1)}>Next</button>
      </div>}
    </div>
    {!visible.length && <p>No users match the current filters.</p>}
    {visible.map(row => <article className="ca-impact-row" key={row.user.id}>
      <div>
        <button className="shell-link" onClick={() => inspect(row.user)}>{row.user.name || row.user.upn || row.user.id} →</button>
        <small>{row.user.upn || row.user.id}</small>
        <CaAccountTags user={row.user}/>
      </div>
      <div>
        <CaTag>{row.status}</CaTag>
        <p>{row.note}</p>
        <CaImpactEvidence {...{row,scenario,p,inventory,navigate}}/>
      </div>
    </article>)}
  </section>;
}

function CaSimulation({dir,inventory,initial,navigate,showAudience,accountScope}) {
  const enabled = inventory.policies.filter(p => p.enabled);
  const [id,select] = useState(initial?.policyId || enabled.find(p => p.excluded.length)?.id || enabled[0]?.id);
  const [index,remove] = useState(initial?.index ?? -1);
  const p = enabled.find(q => q.id === id);
  if (!p) return <p className="card">There are no enabled policies available for this simulation.</p>;
  const ex = p.excluded[index];
  const name = entry => CaSimulationModel.describe(entry,inventory.label);
  return <>
    <section className="card ca-results ca-simulation">
      <div className="ex-between">
        <h2>Simulate a change</h2>
        <span className="ca-local"><ShellIcon name="lock" size={16}/> Local preview only</span>
      </div>
      <div className="ca-filters">
        <CaSelect title="Enabled policy" value={p.id}
          options={enabled.map(q => [q.id,q.name+' · #'+(q.index+1)])}
          change={value => {select(value);remove(-1);}}/>
        <CaSelect title="Change" value={ex ? 'remove' : 'disable'} change={value => remove(value === 'remove' ? 0 : -1)}
          options={[['disable','Disable policy'],...(p.excluded.length ? [['remove','Remove an exclusion']] : [])]}/>
        {ex && <CaSelect title="Exclusion to remove" value={String(index)} change={value => remove(Number(value))}
          options={p.excluded.map((entry,i) => [String(i),name(entry)+' · #'+(i+1)])}/>}
      </div>
      <CaPolicy key={p.id} {...{p,inventory,navigate}} note={ex ?
        'Preview without '+name(ex)+(inventory.label(ex.id) === ex.id ? '' : ' · '+ex.id) : 'Preview with this policy disabled'}/>
      <div className="ex-between">
        <p>Only this preview changes. Tenant settings, recorded policies and scores stay intact.</p>
        <button className="shell-link" onClick={() => showAudience(p.id)}>View recorded assignments →</button>
      </div>
      <details className="ca-help">
        <summary>What counts as a coverage change?</summary>
        <p>Each user is checked against the recorded policy and a copy with one change. Other enabled policies must require the same control for the same client and scope.
          A gain or loss means at least one requirement has no equivalent. A narrower policy, unreadable membership or unknown condition may need verification.</p>
        <p>Changes describe requirements for matching sign-ins. A new block can prevent access. Removing a requirement does not guarantee access.
          For basic authentication, compare the blocking outcome and inspect which grant causes it. Other client types are compared by requirement.</p>
        <p>Verify critical scenarios, including emergency accounts, with <a href="https://learn.microsoft.com/en-us/entra/identity/conditional-access/what-if-tool" target="_blank" rel="noopener noreferrer">Entra What If</a> and check current memberships before changing policies.</p>
      </details>
    </section>
    <CaImpactResults key={JSON.stringify([p.id,index])} {...{p,ex,dir,inventory,navigate,accountScope}}/>
  </>;
}
