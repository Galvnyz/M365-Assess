// Both directions of the review use the same snapshot and assignment rules.
const CaUsers = (() => {
  const guid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;
  const fields = ['RecordType','ObjectId','DisplayName','UserPrincipalName','UserType',
    'AccountEnabled','GroupIds','RoleIds','LookupStatus'];
  const ids = s => s ? [...new Set(s.toLowerCase().split(';'))] : [];

  function directory(src,rows) {
    if (!rows || !fields.every(h => src.headers.includes(h)) || new Set(src.headers).size !== src.headers.length) return null;
    const columns = fields.map(h => src.headers.indexOf(h));
    const inventoryColumn = src.headers.indexOf('RoleInventory');
    const users = [], groups = new Map(), roles = new Map(), seen = new Set();
    for (const row of rows) {
      const [kind,key,name,upn,rawType,enabled,groupIds,roleIds,state] = columns.map(i => row[i] ?? '');
      const id = key.toLowerCase();
      if (!guid.test(id) || seen.has(id) || !['User','Group','Role'].includes(kind)) return null;
      seen.add(id);
      const complete = state === 'Complete';
      // An empty account state is unknown. Only an explicit false marks a disabled account.
      if (kind === 'User') {
        const value = String(rawType).trim().toLowerCase();
        const type = value === 'member' ? 'Member' : value === 'guest' ? 'Guest' : 'Unknown';
        users.push({id,name,upn,type,enabled:/^false$/i.test(enabled) ? 'False' : enabled,groupIds,roleIds,complete,
          rolesComplete:row[inventoryColumn] === 'Complete'});
      }
      // A partner's group holds roles here, but its members are accounts in the
      // partner's tenant. Nobody in this directory can belong to it.
      const external = state === 'ExternalPrincipal';
      if (kind === 'Group') groups.set(id,{name,complete:complete || external,external});
      if (kind === 'Role') roles.set(id,{name,groups:ids(groupIds),complete});
    }
    // Index the groups granting a role once. A confirmed grant survives a
    // partial lookup elsewhere. An absent grant needs a complete inventory.
    const roleGroups = new Set();
    let complete = true;
    for (const role of roles.values()) {
      if (!role.complete) complete = false;
      for (const group of role.groups) {
        roleGroups.add(group);
        if (!groups.get(group)?.complete) complete = false;
      }
    }
    for (const user of users) {
      const direct = ids(user.roleIds), memberships = ids(user.groupIds);
      const valid = user.complete && [...direct,...memberships].every(id => guid.test(id));
      const viaGroup = memberships.some(id => roleGroups.has(id));
      user.admin = !valid ? 'Unknown' : direct.length || viaGroup ? 'Admin' :
        complete && user.rolesComplete ? 'Non-admin' : 'Unknown';
      user.path = viaGroup ? direct.length ? 'direct and group' : 'via group' : 'direct';
    }
    users.sort((a,b) => (a.name || a.upn || a.id).localeCompare(b.name || b.upn || b.id));
    return {users,groups,roles};
  }

  // A policy can list thousands of direct IDs. Index them once so reversing
  // the review does not scan every direct assignment for every account.
  const targetIndex = new WeakMap();
  function index(targets) {
    if (!targetIndex.has(targets)) {
      const users = new Set(), others = [];
      for (const ref of targets) {
        if (ref.kind === 'Users' && guid.test(ref.id)) users.add(ref.id.toLowerCase());
        else if (['Users','Groups','Roles','Guests'].includes(ref.kind)) others.push(ref);
      }
      targetIndex.set(targets,{users,others});
    }
    return targetIndex.get(targets);
  }

  function identity(user,dir,label) {
    const groupIds = ids(user.groupIds), roleIds = ids(user.roleIds);
    const valid = user.complete && [...groupIds,...roleIds].every(id => guid.test(id));
    const groupName = id => dir.groups.get(id)?.name || label(id);
    const roles = new Map();
    function resolveRole(id) {
      if (roles.has(id)) return roles.get(id);
      const role = dir.roles.get(id);
      const paths = roleIds.includes(id) ? ['direct assignment'] : [];
      const pendingGroups = [];
      for (const group of role?.groups || []) {
        if (groupIds.includes(group)) paths.push('via '+groupName(group));
        else if (!dir.groups.get(group)?.complete) pendingGroups.push(groupName(group));
      }
      roles.set(id,{unknown:!role?.complete || pendingGroups.length > 0,pendingGroups,
        reason:paths.length ? (role?.name || label(id))+' ('+paths.join(', ')+')' : ''});
      return roles.get(id);
    }
    function evaluate(targets) {
      const yes = [], pending = [], no = [];
      const {users,others} = index(targets);
      if (users.has(user.id)) yes.push('Direct user assignment');
      else if (users.size) no.push('the listed users');
      for (const ref of others) {
        const id = ref.id.toLowerCase();
        if (ref.kind === 'Users') {
          if (id === 'all') yes.push('All users');
          else if (id !== 'none') pending.push('unrecognized user target '+ref.id);
        } else if (ref.kind === 'Groups') {
          const reason = 'Group · '+groupName(id);
          if (valid && groupIds.includes(id)) yes.push(reason);
          else if (!valid || !dir.groups.get(id)?.complete) pending.push(reason);
          else no.push(reason);
        } else if (ref.kind === 'Roles') {
          const role = resolveRole(id);
          if (valid && role?.reason) yes.push('Role · '+role.reason);
          else if (!valid || !role || role.unknown) pending.push('Role · '+label(id)+
            (role?.pendingGroups.length ? ' (check membership in '+role.pendingGroups.join(', ')+')' : ''));
          else no.push('Role · '+label(id));
        } else if (ref.kind === 'Guests') {
          // UserType alone cannot resolve B2B member, home tenant or external subtype.
          pending.push('guest or external user criteria');
        }
      }
      return {yes,pending,no:[...new Set(no)]};
    }
    function match(p) {
      const inc = evaluate(p.included), ex = evaluate(p.excluded);
      const notes = [];
      if (inc.yes.length) notes.push('Included by '+inc.yes.join(' + '));
      else if (inc.pending.length) notes.push('Verify inclusion by '+inc.pending.join(', '));
      else notes.push(inc.no.length ? 'Outside the assigned audience · '+inc.no.join(', ') : 'No user assignment');
      if (ex.yes.length) notes.push('Excluded by '+ex.yes.join(' + '));
      else if (ex.pending.length && (inc.yes.length || inc.pending.length))
        notes.push('Verify exclusion by '+ex.pending.join(', '));
      const status = ex.yes.length ? 'Excluded' : !inc.yes.length && !inc.pending.length ? 'Not targeted' :
        !inc.yes.length || ex.pending.length ? 'Needs verification' : 'In scope';
      return {status,note:notes.join('. ')};
    }
    return {match,evaluate,valid,groups:() => valid ? groupIds.map(groupName) : [],
      roles:() => valid ? [...new Set([...dir.roles.keys(),...roleIds])].map(id => resolveRole(id).reason).filter(Boolean) : []};
  }
  function analyze(user,dir,{policies,label}) {
    const person = identity(user,dir,label);
    return {matches:new Map(policies.map(p => [p.id,person.match(p)])),
      groups:person.groups(),roles:person.roles(),valid:person.valid};
  }
  const search = (u,q) => u.id.includes(q) || u.upn.toLowerCase().includes(q) || u.name.toLowerCase().includes(q);
  return {directory,identity,analyze,search};
})();

// Directory type is a report filter. It cannot resolve a policy's external
// tenant or guest subtype criteria, which still require verification.
const caDefaultScope = {type:'Both',admin:'Both',includeDisabled:false};
const caMatchesType = (user,scope) => scope.type === 'Both' || user.type === scope.type;
const caMatchesAdmin = (user,scope) => scope.admin === 'Both' || user.admin === scope.admin;
const caInScope = (user,scope) => caMatchesType(user,scope) && caMatchesAdmin(user,scope) &&
  (scope.includeDisabled || user.enabled !== 'False');

function useCaAccountScope(items,scope) {
  return useMemo(() => {
    let disabled = 0, unknown = 0, otherType = 0, otherAdmin = 0, unverified = 0;
    const rows = items?.filter(item => {
      const user = item.user ?? item;
      const counted = scope.includeDisabled || user.enabled !== 'False';
      if (user.type === 'Unknown' && counted && caMatchesAdmin(user,scope)) unknown++;
      if (!caMatchesType(user,scope)) { otherType++; return false; }
      if (user.admin === 'Unknown' && counted) unverified++;
      if (!caMatchesAdmin(user,scope)) { otherAdmin++; return false; }
      if (user.enabled === 'False') disabled++;
      return counted;
    });
    const accountNote = (disabled ? ReportAssessment.count(disabled,'disabled account')+
      (scope.includeDisabled ? ' included. ' : ' omitted. ') : '')+
      (unknown ? ReportAssessment.count(unknown,'account')+' with unknown type '+
        (scope.type === 'Both' ? 'included. ' : 'omitted. ') : '')+
      (unverified ? ReportAssessment.count(unverified,'account')+' with unverified admin status '+
        (scope.admin === 'Both' ? 'included. ' : 'omitted. ') : '');
    return {rows,disabled,otherType,otherAdmin,unverified,accountNote};
  },[items,scope]);
}

function CaSwitch({className,checked,change,children}) {
  return <label className={'ca-switch '+className}>
    <input type="checkbox" checked={checked} onChange={e => change(e.target.checked)}/>
    {children}
  </label>;
}

function CaAccountFilters({accountScope,setAccountScope,previewSwitch,count,total,children}) {
  function options(key,title,icon,choices) {
    return <div className="ca-filter-group">
      <b><ShellIcon name={icon} size={16}/>{title}</b>
      <div className={'ca-segments '+(key === 'type' ? 'ca-account-types' : 'ca-admin-types')} role="group" aria-label={title}>
        {[...choices,['Both','Both']].map(([value,text]) =>
          <button type="button" key={value} aria-pressed={accountScope[key] === value}
            onClick={() => {if (value !== accountScope[key]) setAccountScope({...accountScope,[key]:value});}}>{text}</button>)}
      </div>
    </div>;
  }
  return <div className="card ca-coverage-context">
    <div className="ca-filter-bar">
      {options('type','Account type','groups',[['Member','Members only'],['Guest','Guests only']])}
      {options('admin','Admin status','shield',[['Admin','Admins only'],['Non-admin','Non-admins only']])}
      <div className="ca-switches">
        {previewSwitch}
        <CaSwitch className="ca-include-disabled" checked={accountScope.includeDisabled}
          change={includeDisabled => setAccountScope({...accountScope,includeDisabled})}>Include disabled accounts</CaSwitch>
      </div>
    </div>
    <div className="ca-filter-note">
      <p className="ca-context" role="status">
        <b>{count.toLocaleString()} of {total.toLocaleString()} directory accounts</b>{children && <> · {children}</>}
      </p>
      <p>Admins hold an active tenant-wide role directly or through a group.</p>
    </div>
  </div>;
}

function CaAccountTags({user}) {
  return <>
    {user.admin === 'Admin' && <CaTag>{'Admin · '+user.path}</CaTag>}
    {user.admin === 'Unknown' && <CaTag>Admin status unknown</CaTag>}
    {user.type !== 'Member' && <CaTag>{user.type === 'Guest' ? 'Guest' : 'Type unknown'}</CaTag>}
    {user.enabled === 'False' && <CaTag>Account disabled</CaTag>}
  </>;
}

function CaHiddenAccount({user,accountScope,exclusion=false}) {
  if (!user || caInScope(user,accountScope)) return null;
  const wrongType = !caMatchesType(user,accountScope);
  const wrongAdmin = !caMatchesAdmin(user,accountScope);
  const disabled = user.enabled === 'False' && !accountScope.includeDisabled;
  const type = user.type === 'Unknown' ? 'has an unknown account type' : 'is a '+user.type.toLowerCase();
  if (wrongAdmin) return <p role="status" className="shell-warning">
    The {exclusion ? 'excluded' : 'selected'} account {user.admin === 'Unknown' ? 'has unverified admin status' :
      user.admin === 'Admin' ? 'holds an active directory role' : 'has no active tenant-wide directory role'}.
    Choose <b>Both</b> under Admin status{wrongType && ' and Account type'}{disabled && <> and turn on <b>Include disabled accounts</b></>} to review it.
  </p>;
  return <p role="status" className="shell-warning">
    The {exclusion ? 'excluded' : 'selected'} account {wrongType ? type+(disabled ? ' and is disabled' : '') : 'is disabled'}.
    {wrongType ? <> Choose <b>Both</b> under Account type{disabled && <> and turn on <b>Include disabled accounts</b></>} to review it.</> :
      <> Turn on <b>Include disabled accounts</b> to review it.</>}
  </p>;
}

function CaUserPicker({users,choose,missing,selected,accountScope}) {
  const [query,search] = useState('');
  const [limit,more] = useState(8);
  const results = useMemo(() => {
    const q = query.trim().toLowerCase();
    return q ? users.filter(u => CaUsers.search(u,q)) : users;
  },[users,query]);
  return <section className="ca-results card">
    <h2>Choose a user</h2>
    {missing && <p role="status">The excluded account was not found in this directory snapshot.</p>}
    <CaHiddenAccount user={selected} accountScope={accountScope}/>
    <div className="ca-filters">
      <label>Search by name, sign-in address or object ID
        <input type="search" autoComplete="off" spellCheck="false" value={query}
          onChange={e => {search(e.target.value);more(8);}}/>
      </label>
      <p role="status">{results.length.toLocaleString()} of {users.length.toLocaleString()} {users.length === 1 ? 'user' : 'users'}</p>
    </div>
    <div className="ca-people">
      {results.slice(0,limit).map(u => <button className="btn" key={u.id} onClick={() => choose(u.id)}>
        <span><b>{u.name || u.upn || u.id}</b><small>{u.upn || u.id}</small></span>
        <CaAccountTags user={u}/><span aria-hidden="true">→</span>
      </button>)}
    </div>
    {!results.length && <p>No users match the current filters.</p>}
    {results.length > limit && <button className="shell-link" onClick={() => more(limit+20)}>Show 20 more</button>}
  </section>;
}

function CaUserReview({user,dir,inventory,navigate,preview,choose,showAudience}) {
  const heading = useRef(null);
  useEffect(() => { heading.current?.focus(); },[]);
  const [filter,setFilter] = useState('');
  const [matrix,showMatrix] = useState(false);
  const {matches,groups,roles,valid} = useMemo(() => CaUsers.analyze(user,dir,inventory),[user,dir,inventory]);
  const enabled = inventory.policies.filter(p => p.enabled || (preview && p.preview));
  const statuses = ['In scope','Excluded','Needs verification','Not targeted'];
  const byStatus = statuses.map(status => [status,enabled.filter(p => matches.get(p.id).status === status)]);
  const visible = byStatus.filter(([status]) => !filter || filter === status).flatMap(([,items]) => items);
  const other = inventory.policies.filter(p => !p.enabled && !(preview && p.preview));
  const render = p => <CaPolicy {...{inventory,navigate,p,showAudience,...matches.get(p.id)}} key={p.id} assignment/>;
  return <>
    <section className="card ca-person ca-results">
      <div className="ex-between">
        <div className="ca-profile"><span><ShellIcon name="person" size={24}/></span>
          <div><h2 tabIndex="-1" ref={heading}>{user.name || user.upn || user.id} {user.enabled === 'False' && <CaTag>Account disabled</CaTag>}</h2>
            <p>{[user.upn,user.type === 'Unknown' ? 'Type unknown' : user.type].filter(Boolean).join(' · ')}</p></div></div>
        <div className="flex"><button className="btn" onClick={() => showMatrix(!matrix)}>{matrix ? 'Policy assignments' : 'View control coverage'}</button>
          {choose && <button className="shell-link" onClick={() => choose('')}>Change user</button>}</div>
      </div>
      <div className="ca-compare">
        <div><b><ShellIcon name="groups"/> Policy and role groups</b><p>{groups.join(', ') || 'None confirmed'}</p></div>
        <div><b><ShellIcon name="shield"/> Active tenant-wide roles</b><p>{roles.join(', ') ||
          (user.admin === 'Unknown' ? 'Admin status needs verification' : 'None assigned')}</p></div>
      </div>
      <small className="muted">Object ID · {user.id}</small>
      {user.enabled === 'False' && <p>This account is disabled. Assignments show which policies would target the account if enabled.</p>}
      {!valid && <p className="shell-warning">Membership data is incomplete for this account.</p>}
    </section>
    {matrix ? <CaCoverage {...{inventory,preview,navigate,matches,showAudience}}/> :
      <section className="card ca-results ca-user-policies">
        <h2>{preview ? 'Enabled and report-only policies' : 'Enabled policies'}</h2>
        <div className="tabs" role="group" aria-label="Filter user assignments">
          {[['',enabled],...byStatus].map(([status,items]) => <button key={status} aria-pressed={filter === status}
            onClick={() => setFilter(status)}>{status || 'All'} · {items.length}</button>)}
        </div>
        {visible.map(render)}
        {!visible.length && <p>No policies in this selection.</p>}
        {!!other.length && <details className="ca-help ca-inactive"><summary>Not enforcing access · {other.length} {preview ? 'disabled' : 'report-only or disabled'}</summary>
          {other.map(render)}</details>}
      </section>}
  </>;
}

function useCaDirectory(model) {
  const src = model && ReportAssessment.sources(model).find(s => s.fileName === '05b-CA-User-Assignments.csv');
  const table = ReportAssessment.tableFor(model,src);
  const dir = useMemo(() => CaUsers.directory(src,table.rows),[src,table.rows]);
  return {src,table,dir};
}

function CaDirectoryView({model,directory,accounts,refresh,inventory,navigate,preview,previewSwitch,initial,view,showAudience,simulateChange,accountScope,setAccountScope}) {
  const {src,table,dir} = directory;
  const [id,choose] = useState(initial?.userId?.toLowerCase() || '');
  const [message,tell] = useState('');
  const {rows:users,accountNote} = accounts;
  const selected = id && dir?.users.find(u => u.id === id);
  const partners = [...dir?.groups.values() || []].filter(g => g.external);
  const user = selected && caInScope(selected,accountScope) && selected;
  async function attach(e) {
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;
    try {
      const rows = await ReportAssessment.verify(src,file);
      ReportAssessment.attached(model).set(src.sourceId,rows);
      tell('Verified the directory snapshot.'); refresh();
    } catch (err) { tell(err.message); }
  }
  return <>
    {message && <p role="status">{message}</p>}
    {table.local && <button className="shell-link" onClick={() => {
      ReportAssessment.attached(model).delete(src.sourceId); choose(''); tell(''); refresh();
    }}>Detach user CSV</button>}
    {!dir?.users.length ? <div className="card ca-results">
      <h2>User assignments unavailable</h2>
      {src?.canAttach && !table.rows ? <>
        <p>Choose this assessment’s 05b-CA-User-Assignments.csv. The report verifies the original file locally and forgets it on reload.</p>
        <label>Choose user CSV <input type="file" accept=".csv" onChange={attach}/></label>
      </> : <p>Run a new Identity assessment to collect the user directory and policy-related memberships.</p>}
      {table.error && <p>{table.error}</p>}
    </div> : <>
      <CaAccountFilters {...{accountScope,setAccountScope,previewSwitch}} count={users.length} total={dir.users.length}>
        {accountNote}
      </CaAccountFilters>
      {src.status !== 'Complete' && <p className="shell-warning">Partial directory snapshot. Unresolved assignments need verification.</p>}
      {!!partners.length && <p className="ca-context ca-partner-groups">{partners.length === 1 ? 'A partner group holds' : partners.length+' partner groups hold'} directory
        roles here: {partners.map(g => g.name || 'unnamed group').join(', ')}. {partners.length === 1 ? 'Its' : 'Their'} members are accounts in another tenant and are not listed.</p>}
      {view === 'users' && <p className="ca-context">{user ?
        'In scope means the user matches the assignment. Apps, devices and other sign-in conditions still apply.' :
        'Check direct assignments, nested groups and active tenant-wide roles. An exclusion overrides inclusion within the same policy.'}</p>}
      {view === 'simulate' ? <CaSimulation {...{dir,inventory,navigate,initial,showAudience,accountScope}}/> :
        view === 'audience' ? <CaByPolicy {...{dir,inventory,navigate,initial,simulateChange,accountScope}}/> :
        user ? <CaUserReview {...{user,dir,inventory,navigate,preview,choose,showAudience}} key={user.id}/> :
        <CaUserPicker {...{users,choose,selected,accountScope}} missing={!!id && !selected}/>}
    </>}
  </>;
}
