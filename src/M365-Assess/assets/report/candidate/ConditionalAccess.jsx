const caSymbols = {
  Broad:'checkCircle', Covered:'checkCircle', 'In scope':'checkCircle',
  Excluded:'ban', Exceptions:'warning', Limited:'settings', Optional:'choice', Partial:'partial',
  'No equivalent':'warning', 'Report-only':'preview', 'Needs verification':'verify', Unknown:'verify',
  'Not targeted':'minus', 'No match':'minus', 'Account disabled':'ban',
  'Loses coverage':'warning','Gains coverage':'shield',
  'Still covered':'checkCircle','Already covered':'checkCircle','No change':'minus',
};
const caLabels = {
  coverage:{Broad:'Required',Exceptions:'Has exclusions',Limited:'Conditional',Optional:'One option','Needs verification':'Verify scope'},
  assignment:{'In scope':'User in scope',Excluded:'User excluded','Needs verification':'Verify user assignment','Not targeted':'User not targeted'},
  projected:{'In scope':'Would include user',Excluded:'Would exclude user','Needs verification':'Verify user assignment','Not targeted':'User not targeted'},
  state:{Enabled:'Policy enabled',Disabled:'Policy disabled','Report-only':'Report-only policy'},
};
function caText(value,kind) {
  return Object.hasOwn(caLabels[kind] || {},value) ? caLabels[kind][value] : value;
}
function CaTag({children,kind}) {
  return <strong className="ca-tag" data-ca={children} data-kind={kind}>
    {kind === 'state' ? <i aria-hidden="true"/> :
      Object.hasOwn(caSymbols,children) && <ShellIcon name={caSymbols[children]} size={16}/>}
    {caText(children,kind)}
  </strong>;
}

function CaPolicy({p, inventory, navigate, note, status, assignment=false, showAudience, inventoryRow=false}) {
  const {d, included, excluded} = p;
  const {src,label} = inventory;
  const targets = list => list.map(({kind,id}) => kind === 'Users' && CaAnalysis.all([id]) ? 'All users' :
    kind.replace(/s$/,'')+' · '+label(id)).join(', ');
  const names = list => list.map(label).join(', ');
  const pairs = [
    ['Assigned to',targets(included)], ['Resources',names(d.includeApps)], ['User actions',names(d.userActions)],
    ['Authentication contexts',names(d.contexts)], ['Exclusions',targets(excluded)],
    ['Clients',d.clients.length ? d.clients.map(c => Object.hasOwn(CaAnalysis.clients,c) ? CaAnalysis.clients[c] : c).join(', ') : 'Unavailable'],
    ['Platforms',names(d.platforms)], ['Locations',names(d.locations)],
    ['Sign-in risk',names(d.signInRisk)], ['User risk',names(d.userRisk)],
    ...Object.entries(d.restrictions).map(([k,v]) => [ReportAssessment.label(k),v]),
    ['Guest inclusion',d.includeGuests], ['Guest exclusion',d.excludeGuests],
    ['Grant',p.grant], ['Session',p.session], ['Policy ID',p.id],
  ].filter(([,v]) => v);
  const showStatus = status && status !== CaAnalysis.states[p.state];
  const state = <CaTag kind="state">{CaAnalysis.states[p.state]}</CaTag>;
  return <details className="ca-policy">
    <summary>
      <span className="ca-policy-title">
        <ShellIcon name="down" size={17}/><b>{p.name}</b>
        {!inventoryRow && state}
      </span>
      <span className="ca-controls">
        {p.grant && <span><em>{p.block ? 'Action' : 'Requires'}</em> {p.grant}</span>}
        {p.session && <span><em>Session</em> {p.session.replaceAll('SignInFrequency:','Sign-in frequency ·').replaceAll('PersistentBrowser:','Persistent browser ·')}</span>}
        {!p.grant && !p.session && 'No controls recorded'}
      </span>
      {(showStatus || note) && <span className={'ca-reason'+(showStatus ? ' ca-decision' : '')}>
        {showStatus && <CaTag kind={!assignment ? 'coverage' : p.enabled ? 'assignment' : 'projected'}>{status}</CaTag>}
        {note && <span>{note}</span>}
      </span>}
      {inventoryRow && <>
        <span className="ca-exclusion-count" data-any={!!excluded.length}>{ReportAssessment.count(excluded.length,'exclusion')}</span>
        {state}
      </>}
    </summary>
    <EvidencePairs pairs={pairs}/>
    <div className="flex">
      {showAudience && <button className="shell-link" onClick={() => showAudience(p.id)}>View users for this policy →</button>}
      <button className="shell-link" onClick={() => navigate('assessment',{tab:'sources',sourceId:src.sourceId,ordinal:p.index+1})}>
        Source record {p.index+1} →</button>
    </div>
  </details>;
}

function CaSelect({title,value,options,change}) {
  return <label>{title}<select value={value || ''} onChange={e => change(e.target.value)}>
    {options.map(([id,label]) => <option key={id} value={id}>{label}</option>)}
  </select></label>;
}

function CaCoverage({directory={},accounts,inventory,preview,previewSwitch,navigate,initial,matches,showAudience,showUser,active,accountScope=caDefaultScope,setAccountScope}) {
  const {protections,cell} = CaAnalysis;
  const [filters,set] = useState(initial?.filters || {});
  const [selected,select] = useState(initial?.selected || []);
  const explanation = useRef(null);
  const requested = useRef(false);
  function inspect(c) {
    requested.current = true;
    select([c.key,c.client]);
  }
  useLayoutEffect(() => {
    if (!requested.current) return;
    requested.current = false;
    explanation.current?.focus({preventScroll:true});
    explanation.current?.scrollIntoView({block:'start'});
  },[selected]);
  const {policies,label} = inventory;
  const assignments = new Map(), apps = new Set(), platforms = new Set(), locations = new Set();
  for (const p of policies) {
    for (const {kind,id} of [...p.included,...p.excluded]) {
      if (['Users','Groups','Roles'].includes(kind) && !CaAnalysis.all([id]) && id !== 'GuestsOrExternalUsers')
        assignments.set(kind+'|'+id,kind.slice(0,-1)+' · '+label(id));
    }
    // All and Office 365 can target SharePoint without its ID appearing anywhere in the snapshot.
    if (p.appPolicy) apps.add(CaAnalysis.sharePointId);
    for (const id of [...p.d.includeApps,...p.d.excludeApps]) {
      if (!CaAnalysis.all([id]) && !CaAnalysis.has([CaAnalysis.sharePointId],id)) apps.add(id);
    }
    for (const id of [...p.d.platforms,...p.d.excludePlatforms]) if (!CaAnalysis.all([id])) platforms.add(id);
    for (const id of [...p.d.locations,...p.d.excludeLocations]) if (!CaAnalysis.all([id])) locations.add(id);
  }
  const options = list => [...list].map(x => [x,label(x)]).sort((a,b) => a[1].localeCompare(b[1]));
  const levels = [['','Any risk'],['high','High'],['medium','Medium'],['low','Low'],['none','None']];
  const matrix = useMemo(() => Object.keys(protections)
    .filter(key => !Object.hasOwn(CaAnalysis.extraControls,key) || policies.some(p => p.offers(key)))
    .map((key,i) => ['browser','mobileAppsAndDesktopClients'].map((c,j) =>
      ({...cell(policies,key,c,{...filters,matches,label},preview),slot:i*2+j}))),[policies,filters,matches,label,preview]);
  const context = !matches && <>{active.filter(p => p.appPolicy).length} of {active.length} {preview ? 'selected' : 'enabled'} policies target user sign-ins to apps.</>;
  const audience = accountScope.admin !== 'Both' ? 'All selected accounts' :
    !directory.dir?.users.length || accountScope.type === 'Both' ? 'All users' :
    accountScope.type === 'Guest' ? 'All guests' : 'All members';
  return <>
    {context && (directory.dir?.users.length ?
      <CaAccountFilters {...{accountScope,setAccountScope,previewSwitch}} count={accounts.rows.length} total={directory.dir.users.length}>
        {context}
      </CaAccountFilters> :
      <div className="ex-between"><p className="ca-context">{context}</p>{previewSwitch}</div>)}
    <div className={'ca-filters ca-scope'+(matches ? ' ca-person-scope' : '')}>
      {!matches && <CaSelect title="Identity assignment" options={[[ '', audience ],...assignments]}
        value={filters.subject && filters.kind+'|'+filters.subject} change={v => {
          const [kind,subject] = v.split('|'); set({...filters,kind,subject});
        }}/>}
      <CaSelect title="Resource" options={[['','All cloud apps'],...options(apps)]} value={filters.app} change={app => set({...filters,app})}/>
      <CaSelect title="Platform" options={[['','All platforms'],...options(platforms)]} value={filters.platform} change={platform => set({...filters,platform})}/>
      <CaSelect title="Sign-in risk" options={levels}
        value={filters.risk} change={risk => set({...filters,risk})}/>
      <CaSelect title="User risk" options={levels} value={filters.userRisk} change={userRisk => set({...filters,userRisk})}/>
      <CaSelect title="Location" options={[['','All locations'],...options(locations)]}
        value={filters.location} change={location => set({...filters,location})}/>
      <button className="shell-link" onClick={() => set({})}>Reset scope</button>
    </div>
    <CaCoverageResults key={JSON.stringify([filters,preview])}
      {...{directory,inventory,filters,matches,preview,matrix,selected,inspect,explanation,navigate,showAudience,showUser,accountScope}}/>
  </>;
}

function CaCoverageResults({directory,inventory,filters,matches,preview,matrix,selected,inspect,explanation,navigate,showAudience,showUser,accountScope}) {
  const {clients,protections} = CaAnalysis;
  const {label} = inventory;
  const coverage = useCaCoverageScan({directory,inventory,filters,matches,preview,matrix,accountScope});
  const {hasDirectory,rows,totals,disabled} = coverage;
  if (disabled && !rows.length) return <section className="card ca-results" role="status">
    <h2>{disabled === 1 ? 'The only matching account is disabled' : 'All matching accounts are disabled'}</h2>
    <p>Turn on <b>Include disabled accounts</b> to see modern and legacy coverage for {ReportAssessment.count(disabled,'account')} in this scope.</p>
  </section>;
  if (coverage.otherAdmin && !rows.length) return <section className="card ca-results" role="status">
    <h2>No confirmed {accountScope.admin === 'Admin' ? 'admins' : 'non-admins'} match this selection</h2>
    <p>Choose <b>Both</b> under Admin status to review all matching accounts. {coverage.accountNote}</p>
    {!!coverage.unverified && <p>Run a new Identity assessment with access to role assignments and group memberships to verify admin status.</p>}
  </section>;
  if (coverage.otherType && !rows.length) return <section className="card ca-results" role="status">
    <h2>No {accountScope.type === 'Guest' ? 'guests' : 'members'} match this assignment</h2>
    <p>Choose <b>Both</b> under Account type or change the identity assignment. {coverage.accountNote}</p>
  </section>;
  const current = matrix.flat().find(x => x.key === selected[0] && x.client === selected[1]);
  const blocks = matrix.at(-1).find(c => c.client === selected[1]);
  const outcome = c => c.status === 'No match' && !inventory.complete ? 'Unknown' : c.status;
  const explanations = {
    Broad:'At least one policy requires this control across the selected scope.',
    Exceptions:'A policy targets the selected scope with explicit exceptions. Check who or what remains outside it.',
    Limited:'Matches depend on narrower assignments or conditions. Compare the restrictions below.',
    Optional:'This control is one possible way to satisfy a grant. Another choice may satisfy it.',
    'Report-only':'Only report-only policies match. They do not enforce this control.',
    Excluded:'Matching policies explicitly exclude this selection.',
    'Needs verification':'The user’s assignment cannot be confirmed from this snapshot.',
    'No match':'No matching policy was found for this control. Other controls may still apply.',
    Unknown:'Policy details are incomplete for this assessment.'
  };
  const summary = c => CaModern.summary(c,totals[c.slot],rows.length,preview);
  const policies = current?.results.map(({p,status,reasons,exceptions,out,identity}) =>
    <CaPolicy {...{inventory,navigate,p,showAudience,status}} key={p.id} note={out ||
      [identity?.note,...reasons,exceptions.length ? 'Excludes '+exceptions.map(x => label(x.id)).join(', ') : ''].filter(Boolean).join(' · ')}/>);
  return <div className="ca-overview">
    <section className="ca-matrix card">
      <div className="ca-matrix-title">
        <h2>{hasDirectory ? 'Modern client coverage' : 'What do modern sign-ins require?'}</h2>
        <p>{hasDirectory ? 'Select a count to see who’s missing a requirement and why.' : 'Choose a control to see the policies behind it.'}</p>
      </div>
      <div className="table-wrap">
        <table aria-label="Modern client requirements">
          <thead>
            <tr><th scope="col">Control</th>{matrix[0].map(({client},i) => <th key={client} scope="col" data-current={current?.client === client}>
              <span><ShellIcon name={['browser','devices'][i]} size={17}/>{clients[client]}</span>
            </th>)}</tr>
          </thead>
          <tbody>{matrix.map(row => <tr key={row[0].key} data-current={current?.key === row[0].key}>
            <th scope="row">{protections[row[0].key]}</th>
            {row.map(c => {
              const status = outcome(c), title = caText(status,'coverage');
              const count = totals && summary(c);
              const text = count ? [count.headline,count.hint].filter(Boolean).join(' ') : hasDirectory ? 'Checking accounts' : title;
              const name = [protections[c.key],clients[c.client],text].join(' · ');
              return <td key={c.client} data-client={clients[c.client]}>
                <button type="button" data-ca={status} data-tone={count?.tone} aria-pressed={c === current} aria-label={name}
                  title={hasDirectory ? name : name+' — '+explanations[status]} onClick={() => inspect(c)}>
                  {count ? <>
                    <span>{count.tone === 'full' && <ShellIcon name="checkCircle" size={16}/>}{count.headline}</span>
                    {count.hint && <small> {count.hint}</small>}
                  </> : hasDirectory ? '…' : <>
                    <ShellIcon name={caSymbols[status]} size={17}/>
                    {status !== 'No match' && <span>{title}</span>}
                  </>}
                </button>
              </td>;
            })}</tr>)}</tbody></table>
      </div>
      {hasDirectory ? <small>{directory.src.status !== 'Complete' && 'Partial directory. '}
        {coverage.accountNote}
        Coverage requires a mandatory control across the selected scope.</small> :
        <small>{!matches && 'Policy scope only. '}<ShellIcon name="minus" size={17}/> No matching policy for this control</small>}
    </section>
    <CaLegacyCoverage {...{directory,coverage,inventory,matches,preview,navigate,showAudience,showUser}}
      selected={selected[1]} choose={client => inspect({key:'block',client})} focus={explanation}/>
    {current && <section className="card ca-results ca-modern-detail" key={current.slot}>
      <div aria-live="polite" ref={explanation} tabIndex="-1">
        <h2>{protections[current.key]} · {clients[current.client]} {hasDirectory ?
          <span className="ca-modern-total">{totals ? summary(current).headline : 'Checking accounts'}</span> :
          <CaTag kind="coverage">{outcome(current)}</CaTag>}</h2>
        <p>{!hasDirectory ? explanations[outcome(current)] : current.key === 'block' ?
          'A block must apply across the selected scope to count. Allowing modern sign-ins can be intentional.' :
          'Each account counts once. A second policy can cover an exclusion. Conditional or optional grants alone do not establish coverage.'}</p>
        {current.key !== 'block' && blocks.results.some(r => (r.p.enabled || preview) && !r.out) &&
          <button className="shell-link" onClick={() => inspect(blocks)}>A block may take precedence. Inspect blocks →</button>}
      </div>
      {hasDirectory && totals && <CaModernBreakdown key={coverage.scopeKey} cell={current} {...{coverage,preview,inventory,navigate,showAudience,showUser}}/>}
      {hasDirectory ? !!policies.length && <details className="ca-help ca-inactive">
        <summary>Review matching policies · {policies.length}</summary>{policies}
      </details> : policies}
    </section>}
  </div>;
}

function CaPolicyInventory({items,inventory,navigate,showAudience}) {
  return <div className="card ca-inventory">
    <div className="ca-inventory-head" aria-hidden="true">
      <span>Policy</span><span>Controls</span><span>Scope</span><span>Exclusions</span><span>State</span><span>Audience</span>
    </div>
    {items.map(({p}) => <article key={p.id}>
      <CaPolicy inventoryRow {...{p,navigate,inventory}} note={p.appPolicy ?
        (CaAnalysis.all(p.a.includeUsers) ? 'All users' : 'Selected identities')+' · '+
        (CaAnalysis.all(p.d.includeApps) ? 'All apps' : 'Selected apps') : 'Outside the user and app matrix'}/>
      <button className="shell-link" aria-label={'View users for '+p.name} onClick={() => showAudience(p.id)}>View users →</button>
    </article>)}
  </div>;
}

function CaReviewList({inventory,active,preview,navigate,view,showScope,showUser,showAudience,simulateChange,focus}) {
  const {policies,label} = inventory;
  const [query,search] = useState('');
  const [filter,choose] = useState('');
  const [limit,more] = useState(20);
  const [target,setTarget] = useState(focus || '');
  const {states,clients} = CaAnalysis;
  const pairView = view === 'overlap', exceptions = view === 'exclusions';
  const items = useMemo(() => {
    if (pairView) return CaAnalysis.pairs(policies,preview);
    if (exceptions) return active.flatMap(p => p.excluded.map((ex,index) => ({p,...ex,index,type:ex.kind})));
    return policies.map(p => ({p,type:states[p.state]}));
  },[view,active,preview,policies]);
  const filtered = items.filter(({p,q,type}) => (!target || p.id === target || q?.id === target) &&
    (!filter || filter === type) && (p.search.includes(query.toLowerCase()) || q?.search.includes(query.toLowerCase())));
  const descriptions = {
    overlap:'A block wins wherever both policies apply. Otherwise all applicable policies must be satisfied. Similar controls may serve different purposes.',
    exclusions:'An exclusion affects only its own policy. Compare other policies with a similar requirement before deciding whether an exception leaves a gap.',
    policies:'Expand a policy to review assignments, exclusions, grants and session conditions. Open its source record to inspect the collected values.',
  };
  function exception(item) {
    const {kind,id,p} = item;
    const alternatives = CaAnalysis.alternatives(item,active);
    return <>
      <h3>{label(id)} <CaTag>{kind}</CaTag></h3>
      {label(id) !== id && <small className="muted">{id}</small>}
      {kind === 'Users' && !CaAnalysis.all([id]) && <button className="shell-link" onClick={() => showUser(id)}>Review this user →</button>}
      {['Users','Groups','Roles','Guests'].includes(kind) &&
        <button className="shell-link" onClick={() => showAudience(p.id,true)}>Review all excluded users →</button>}
      <CaPolicy {...{p,navigate,inventory}} note="Excluded here"/>
      {p.enabled && <button className="shell-link" onClick={() => simulateChange(p.id,item.index)}>Simulate removing this exclusion →</button>}
      {alternatives.length ? alternatives.map(({key,client,candidates,filters}) =>
        <div className="ex-between ca-alternative" key={key+client}>
          <div><b>{CaAnalysis.protections[key]} · {clients[client]}</b>
            <p>{candidates.length ? 'Possible coverage · '+candidates.map(q => q.name).join(', ') :
              'No alternative requirement found in the analyzed policies.'}</p></div>
          <button className="shell-link" onClick={() => showScope({filters,selected:[key,client]})}>Trace this exception →</button>
        </div>) : <p>Check the full assignment and sign-in conditions in Entra.</p>}
    </>;
  }
  return <>
    <p>{descriptions[view]}</p>
    <div className="ca-filters">
      <label>Search policies<input type="search" placeholder="Policy, name or ID" value={query}
        onChange={e => { search(e.target.value); more(20); }}/></label>
      <CaSelect title={pairView ? 'Interaction' : exceptions ? 'Exclusion type' : 'State'} value={filter}
        options={[['','All'],...[...new Set(items.map(i => i.type))].map(t => [t,t])]} change={v => {choose(v);more(20);}}/>
      <CaSelect title="Focus policy" value={target} options={[['','All policies'],...policies.map(p => [p.id,p.name+' · #'+(p.index+1)])]}
        change={v => {setTarget(v);more(20);}}/>
      <button className="shell-link" onClick={() => {search(''); choose(''); setTarget('');more(20);}}>Reset filters</button>
    </div>
    <strong role="status">{filtered.length} of {items.length} {pairView ? 'potential overlaps' : exceptions ? 'exclusion entries' : 'policies'}</strong>
    {view === 'policies' ? !!filtered.length && <CaPolicyInventory items={filtered.slice(0,limit)} {...{inventory,navigate,showAudience}}/> :
      filtered.slice(0,limit).map((item,i) => {
      const {p,q,shared,type} = item;
      return <article className="card ca-results" key={JSON.stringify([p.id,q?.id,item.kind,item.id,i])}>
        {pairView ? <>
          <div className="flex"><CaTag>{type}</CaTag><span>{shared.map(k => clients[k]).join(' · ')}</span></div>
          <div className="ca-compare">{[p,q].map(policy => <CaPolicy key={policy.id} p={policy} {...{inventory,navigate}}/>)}</div>
          <p>{type === 'Block takes precedence' ? 'If both apply, '+(p.block ? p.name : q.name)+' blocks access even if the other requirements are met.' :
            type === 'Similar controls' ? 'Compare assignments and exclusions before treating these as duplicates.' :
            type === 'Different sessions' ? 'Compare reauthentication intervals and persistent browser settings for inconsistent session behavior.' :
            'If both apply, meet the requirements of both policies. OR choices apply within each policy.'}</p>
        </> : exception(item)}
      </article>;
    })}
    {filtered.length > limit && <button className="btn" onClick={() => more(limit+20)}>Show 20 more</button>}
    {!filtered.length && <p className="card">No matching entries in the available policy details.</p>}
  </>;
}

function CaSummary({inventory,directory,users}) {
  const {policies,complete} = inventory;
  // Each user belongs to two independent breakdowns. Never infer a negative
  // role result from a missing inventory or collapse an unknown type into Member.
  const counts = useMemo(() => {
    const totals = {Member:0,Guest:0,Admin:0,'Non-admin':0};
    for (const user of users || []) {
      if (user.type !== 'Unknown') totals[user.type]++;
      if (user.admin !== 'Unknown') totals[user.admin]++;
    }
    return totals;
  },[users]);
  const selected = users?.length ?? 0;
  const unknownType = selected - counts.Member - counts.Guest;
  const unknownAdmin = selected - counts.Admin - counts['Non-admin'];
  function metrics(items) {
    return <dl>{items.map(([label,value]) =>
      <div key={label}><dt>{label}</dt><dd>{value.toLocaleString()}</dd></div>)}</dl>;
  }
  return <div className="ca-stats card">
    <section className="ca-policy-stats">
      <header><h2><ShellIcon name="shield"/>Policy status</h2>
        <span>{policies.length.toLocaleString()} {!complete && 'readable '}{policies.length === 1 ? 'policy' : 'policies'}</span></header>
      {metrics([['Enabled',policies.filter(p => p.enabled).length],['Report-only',policies.filter(p => p.preview).length],
        ['Disabled',policies.filter(p => p.state === 'disabled').length],
        ['Enabled with exclusions',policies.filter(p => p.enabled && p.excluded.length).length]])}
    </section>
    <section className="ca-account-stats" aria-live="polite" aria-atomic="true">
      <header><h2><ShellIcon name="groups"/>Accounts matching filters</h2>
        {users && <span>{selected.toLocaleString()} of {directory.dir.users.length.toLocaleString()} selected</span>}</header>
      {users ? <>
        {metrics([['Members',counts.Member],['Guests',counts.Guest],['Admins',counts.Admin],['Non-admins',counts['Non-admin']]])}
        {(directory.src.status !== 'Complete' || unknownType > 0 || unknownAdmin > 0) &&
          <p>{[directory.src.status !== 'Complete' && 'Partial directory',
            unknownType > 0 && unknownType.toLocaleString()+' with unknown account type',
            unknownAdmin > 0 && unknownAdmin.toLocaleString()+' with unverified admin status'].filter(Boolean).join(' · ')}</p>}
      </> : <p>Account counts unavailable. {directory.src?.canAttach && !directory.table.rows ?
        'Open By user to load the directory CSV.' : 'Run an Identity assessment to collect user assignments.'}</p>}
    </section>
  </div>;
}

function ConditionalAccessPage({model,navigate,route}) {
  const [revision,refresh] = React.useReducer(n => n+1,0);
  const [message,tell] = useState('');
  const [preview,simulate] = useState(false);
  const [accountScope,setAccountScope] = useState(caDefaultScope);
  const [view,tab] = useState(route.caView || 'coverage');
  const [initial,selectScope] = useState(null);
  const inventory = useMemo(() => CaAnalysis.inventory(model),[model,revision]);
  const directory = useCaDirectory(model);
  const accounts = useCaAccountScope(directory.dir?.users.length ? directory.dir.users : undefined,accountScope);
  const {policies,src,table,complete} = inventory;
  const active = useMemo(() => policies.filter(p => p.enabled || (preview && p.preview)),[policies,preview]);
  const checks = model.findings.filter(r => /^CA-/.test(r.checkId) && !r.hidden);
  const states = Array.isArray(model.data.ca) ? model.data.ca : [];
  const empty = !states.length && !src?.rowCount && model.findings.some(r =>
    /^ENTRA-CA-002(?:\.\d+)?$/.test(r.checkId) && r.status === 'Info' && String(r.current) === '0');
  const tabs = {coverage:'Coverage',users:'By user',audience:'By policy',simulate:'Simulate',exclusions:'Exclusions',overlap:'Potential overlaps',policies:'Policies'};
  const canPreview = !['policies','audience','simulate'].includes(view);
  const previewSwitch = canPreview && <CaSwitch className="ca-preview" checked={preview} change={simulate}>
    Preview report-only as enabled
  </CaSwitch>;
  const directoryView = ['users','audience','simulate'].includes(view);
  const showAudience = (policyId,excluded=false) => {selectScope({policyId,excluded});tab('audience');};
  const simulateChange = (policyId,index) => {selectScope({policyId,index});tab('simulate');};
  const go = key => { tab(key); selectScope(null); };
  async function attach(e) {
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;
    try {
      const rows = await ReportAssessment.verify(src,file);
      ReportAssessment.attached(model).set(src.sourceId,rows);
      tell('Verified the original policy inventory.'); refresh();
    } catch (err) { tell(err.message); }
  }
  return <section className="ca-page">
    <div className="ex-between">
      <div><p className="eyebrow">Policy review</p><h1>Conditional Access</h1></div>
      <div className="flex">{!!checks.length && <button className="btn" onClick={() =>
        ReportAssessment.explore(navigate,checks,'Conditional Access')}>Review {ReportAssessment.count(checks.length,'finding')} →</button>}
        {src?.readable && <button className="shell-link" onClick={() => navigate('assessment',{tab:'sources',sourceId:src.sourceId})}>View policy source data →</button>}</div>
    </div>
    {table.local && <div className="flex">Verified local file · Reloading removes this data.
      <button className="shell-link" onClick={() => {ReportAssessment.attached(model).delete(src.sourceId); refresh();tell('');}}>Detach file</button></div>}
    {message && <p role="status">{message}</p>}
    {empty ? <p className="card">The Entra assessment recorded zero Conditional Access policies. Check Security Defaults and the related findings.</p> :
    !policies.length ? <div className="card ca-results">
      <h2>Policy details unavailable</h2>
      {src?.canAttach && !table.rows && src.headers.includes('PolicyDetails') ? <>
        <p>Choose this run’s 05-Conditional-Access.csv to analyze coverage locally. The report checks its hash before use.</p>
        <label>Choose policy CSV <input type="file" accept=".csv" onChange={attach}/></label>
      </> : <p>Run the Entra assessment with this version to collect policy assignments and controls. Names and states alone cannot establish coverage.</p>}
      {table.error && <p>{table.error}</p>}
      {!!states.length && <details><summary>Recorded inventory · {states.length}</summary>
        {states.map((p,i) => <p key={i}>{p.DisplayName} · {p.State}</p>)}</details>}
    </div> : <>
      {!complete && <p className="shell-warning" role="alert">Incomplete policy inventory. Showing {policies.length} readable records of {src.rowCount}. Missing matches are inconclusive.</p>}
      <CaSummary {...{inventory,directory}} users={accounts.rows}/>
      <div className="tabs" role="group" aria-label="Policy analysis">
        {Object.entries(tabs).map(([id,title]) => <button key={id} aria-pressed={view === id} onClick={() => go(id)}>{title}</button>)}
      </div>
      {view !== 'coverage' && !directoryView && previewSwitch}
      {preview && canPreview && <p role="status" className="shell-warning">Preview includes report-only policies. Recorded states and assessment scores are unchanged.</p>}
      {view === 'coverage' ? <CaCoverage {...{directory,accounts,inventory,preview,previewSwitch,navigate,initial,showAudience,active,accountScope,setAccountScope}}
        showUser={userId => {selectScope({userId});tab('users');}}/> :
        directoryView ? <CaDirectoryView key={view} {...{model,directory,accounts,refresh,inventory,navigate,preview,previewSwitch,initial,view,showAudience,simulateChange,accountScope,setAccountScope}}/> :
        <CaReviewList key={view} {...{view,inventory,active,preview,navigate,showAudience,simulateChange}} focus={route.caView === view ? route.policyId : ''}
          showUser={userId => {selectScope({userId});tab('users');}}
          showScope={s => {selectScope(s);tab('coverage');}}/>}
      <details className="card ca-help">
        <summary>How to interpret coverage and overlaps</summary>
        <p>Policy counts use recorded states. Enabled policies with exclusions are part of the enabled total.
          The account summary groups the same filtered accounts twice, by account type and by admin status.
          Identity assignments and sign-in conditions can narrow coverage further.</p>
        <p>Modern coverage counts accounts with at least one policy requiring that control across the selected scope.
          An exclusion from one policy can be covered by another. Select a count to see the accounts and reasons.
          Accounts blocked across the scope appear separately. A missing block for modern clients can be intentional.
          Without user assignments the grid shows the broadest policy scope for each control.</p>
        <p>These counts describe the recorded configuration. Conditional policies apply only in some circumstances.
          Optional grants allow another choice. Unresolved assignments need verification.
          Coverage, By user, By policy and Simulate share account type, admin status and disabled account filters.
          Account type comes from the directory. <b>Both</b> includes accounts whose type is unknown.
          Guest and external user policy conditions may still need verification.
          The report cannot confirm what happened during a sign-in.</p>
        <p>Admin status uses all recorded active tenant-wide Entra directory roles, including read-only roles and roles granted through groups.
          Eligible roles awaiting activation and assignments scoped to an app or administrative unit do not count.
          If the snapshot cannot verify admin status, the account appears only under <b>Both</b>. A new Identity assessment can refresh role data.</p>
        <p>For legacy clients, each account counts once per client. The report checks for an explicit block first, then for a mandatory requirement that basic authentication cannot satisfy.
          A limited or unresolved rule does not establish a block across the selection. <a href="https://learn.microsoft.com/en-us/entra/identity/conditional-access/concept-conditional-access-conditions#client-apps" target="_blank" rel="noopener noreferrer">Microsoft’s client app guidance</a> explains basic authentication.</p>
        <p>Each exclusion applies within one policy. The analysis checks common client types, app IDs, platform and risk selections, and direct assignments.
          It treats unresolved group, role, guest, location and device conditions as possible intersections.
          Office 365 includes SharePoint Online. The SharePoint resource filter checks both direct and suite assignments, including exclusions.
          Other suite members are compared by recorded identifier.
          Authentication strengths count toward MFA only for recognized built-in MFA strengths or an explicit MFA requirement.</p>
        <p>Use <a href="https://learn.microsoft.com/en-us/entra/identity/conditional-access/what-if-tool" target="_blank" rel="noopener noreferrer">Entra What If</a> for a specific sign-in.
          Review <a href="https://learn.microsoft.com/en-us/entra/identity/conditional-access/concept-conditional-access-policies" target="_blank" rel="noopener noreferrer">policy evaluation</a> before changing access.</p>
      </details>
    </>}
  </section>;
}
reportViews['conditional-access'] = ConditionalAccessPage;
