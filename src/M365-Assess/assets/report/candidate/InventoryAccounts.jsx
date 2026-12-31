// Account review joins the user inventory with the MFA, admin role and device
// sources. Signals are prompts for a person to check, never a verdict.
// Decisions are private working-copy state: finalized copies drop them.
const accountDecisions = ['Keep', 'Disable', 'Remove', 'Investigate'];
const accountDayChoices = [30, 60, 90, 180, 365];
// Inactivity bands, longest first. Severity rises with time since the last sign-in.
const accountTiers = [
  {days:365, label:'365+ days', level:'critical'},
  {days:180, label:'180–364 days', level:'high'},
  {days:90, label:'90–179 days', level:'medium'},
  {days:60, label:'60–89 days', level:'low'},
  {days:30, label:'30–59 days', level:'info'},
];

const ReportAccounts = (() => {
  const lower = v => ReportAssessment.text(v).trim().toLowerCase();
  // Guest UPNs look like name_home.example#EXT#@tenant; the home domain follows the last underscore.
  function guestOrg(row) {
    if (!/^guest$/i.test(row.UserType)) return '';
    const local = lower(row.UserPrincipalName).split('#ext#')[0];
    const at = local.lastIndexOf('_');
    return local.includes('#') || at < 0 ? '' : local.slice(at + 1);
  }
  function tier(row) {
    if (!row.$enabled || !row.$known) return null;
    if (row.$last == null) return row.$age == null || row.$age > 30 ? {days:Infinity, label:'Never signed in', level:'high', never:true} : null;
    return accountTiers.find(t => row.$idle >= t.days) || null;
  }
  const keyOf = row => row.ObjectId ? 'id:' + lower(row.ObjectId) : 'upn:' + lower(row.UserPrincipalName);
  function reviews(overrides) {
    const out = {};
    for (const [key, item] of Object.entries(overrides?.accountReviews || {})) {
      if (typeof key !== 'string' || !item || typeof item !== 'object') continue;
      const decision = accountDecisions.includes(item.decision) ? item.decision : '';
      const note = typeof item.note === 'string' ? item.note.slice(0, 1000) : '';
      if (decision || note) out[key] = {decision, note, reviewedOn: typeof item.reviewedOn === 'string' ? item.reviewedOn.slice(0, 10) : ''};
    }
    return out;
  }
  function index(rows, keys, pick) {
    const map = new Map();
    for (const row of rows || []) for (const key of keys(row).filter(Boolean)) {
      if (!map.has(key)) map.set(key, []);
      map.get(key).push(pick(row));
    }
    return map;
  }
  // The few facts that make one account matter more than another. Ordinary access, such as
  // owning a team or a device, stays in the detail so the tags keep their meaning.
  function tags(row) {
    const {access, forwards, synced, passwordOnly} = row.$reach;
    const active = row.$roles.filter(role => !/\(eligible\)$/.test(role));
    const personal = forwards.some(f => f.personal);
    return [
      active.length && [active.includes('Global Administrator') ? 'Global Admin' : 'Admin role', 'critical'],
      row.$enabled && passwordOnly && ['Password only', 'high'],
      access?.opens.size && ['Opens ' + access.opens.size + (access.opens.size === 1 ? ' mailbox' : ' mailboxes'), 'medium'],
      !access?.opens.size && access?.sendAs && ['Sends as others', 'medium'],
      forwards.length && [personal ? 'Forwards to personal mail' : 'Forwards outside', 'medium'],
      active.length && synced && ['Admin controlled by AD', 'high'],
    ].filter(Boolean);
  }
  // Build once per source set; the inactivity window is applied by the signals.
  function build(model) {
    const reach = ReportReach.build(model);
    const read = file => ReportInventory.records(model, ReportInventory.source(model, file)).rows;
    const mfa = index(read('03-MFA-Report.csv'), r => [lower(r.UserPrincipalName)], r => r);
    const roles = index(read('04-Admin-Roles.csv'), r => ['id:' + lower(r.MemberId), 'upn:' + lower(r.MemberUPN)],
      r => r.RoleName && r.RoleName + (/^eligible$/i.test(r.AssignmentType || '') ? ' (eligible)' : ''));
    const devices = index(read('13-Device-Summary.csv'), r => [lower(r.UserPrincipalName)], r => r);
    const mfaKnown = mfa.size > 0;
    const system = ReportInventory.systemAccounts(model);
    const asOf = ReportInventory.asOf(model);
    return rows => rows.map(row => {
      const upn = lower(row.UserPrincipalName);
      const m = mfa.get(upn)?.[0];
      const assigned = [...new Set([...(roles.get('id:' + lower(row.ObjectId)) || []), ...(roles.get('upn:' + upn) || [])])].filter(Boolean).sort();
      const use = ReportInventory.used(row), last = use.at;
      const attempt = ReportInventory.time(row.LastAttemptDateTime);
      const created = ReportInventory.time(row.CreatedDateTime);
      const known = !/^unavailable$/i.test(row.SignInDataStatus);
      return Object.assign(row, {
        $key: keyOf(row),
        $enabled: ReportInventory.yes(row.AccountEnabled),
        $known: known,
        $last: last,
        $use: use,
        // A later attempt that failed can be someone else trying to get in.
        $failed: attempt != null && (last == null || attempt - last > ReportInventory.day) ? row.LastAttemptDateTime : '',
        $idle: last == null ? null : Math.max(0, Math.floor((asOf - last) / ReportInventory.day)),
        $age: created == null ? null : Math.max(0, Math.floor((asOf - created) / ReportInventory.day)),
        $mfa: !mfaKnown ? 'Not loaded' : !m ? 'No record' :
          /^true$/i.test(m.IsMfaRegistered) ? 'Registered' : /^false$/i.test(m.IsMfaRegistered) ? 'Not registered' : 'Unknown',
        $mfaRow: m || null,
        $system: ReportInventory.yes(row.AccountEnabled) ? system(row.UserPrincipalName) : '',
        $roles: assigned,
        $devices: devices.get(upn) || [],
        $guestOrg: guestOrg(row),
        $reach: reach(row),
      });
    }).map(row => {
      row.$tier = tier(row);
      row.$tags = tags(row);
      return row;
    });
  }
  // [id, label, test, explanation, needs review, level]
  function signals(days) {
    const member = r => /^member$/i.test(r.UserType);
    const older = (r, n) => r.$age == null || r.$age > n;
    return [
      ...accountTiers.map(t => ['idle' + t.days, 'No sign-in ' + t.label, r => r.$tier === t,
        'Enabled account whose latest successful sign-in, interactive or not, was ' + t.label.replace('+', ' or more') + ' before collection.',
        t.days >= days, t.level]),
      ['never', 'Never signed in', r => !!r.$tier?.never,
        'Enabled account created more than 30 days before collection with no successful sign-in recorded.', true, 'high'],
      ['adminNoMfa', 'Admin without MFA', r => r.$roles.length > 0 && r.$mfa === 'Not registered',
        'Account with a directory role and no registered MFA method.', true, 'critical'],
      ['disabledAdmin', 'Disabled with admin roles', r => !r.$enabled && r.$roles.length > 0,
        'Disabled account that still holds a directory role. Remove the role even though sign-in is blocked.', true, 'high'],
      ['disabledLicensed', 'Disabled with licenses', r => !r.$enabled && ReportInventory.num(r.LicenseCount) > 0,
        'Disabled account that still consumes licenses.', true, 'medium'],
      ['disabledDevices', 'Disabled with managed devices', r => !r.$enabled && r.$devices.length > 0,
        'Disabled account that still owns Intune-managed devices. Retire or reassign them.', true, 'medium'],
      ['pending', 'Invitation not accepted', r => /^pendingacceptance$/i.test(r.ExternalUserState) && older(r, 30),
        'Guest invited more than 30 days before collection who has not redeemed the invitation.', true, 'low'],
      ['disabledClean', 'Disabled, fully cleaned up', r => !r.$enabled && !r.$roles.length && !r.$devices.length &&
        !(ReportInventory.num(r.LicenseCount) > 0), 'Disabled account with no licenses, admin roles or managed devices.', false, 'info'],
      ['admins', 'Admin roles', r => r.$roles.length > 0, 'Account with at least one directory role.', false],
      ['noMfa', 'Member without MFA', r => r.$enabled && member(r) && !r.$system && r.$mfa === 'Not registered',
        'Enabled member account with no registered MFA method.', false],
      ['system', 'System account', r => !!r.$system,
        'Enabled account that belongs to no person: directory sync, an Exchange system mailbox or a Bookings calendar. It cannot register MFA, so check that nobody can sign in with it.', false],
      ['unlicensed', 'Unlicensed member', r => r.$enabled && member(r) && ReportInventory.num(r.LicenseCount) === 0,
        'Often a service, shared or resource account. Confirm it has an owner.', false],
      ['guests', 'Guests', r => /^guest$/i.test(r.UserType), 'External guest account.', false],
    ];
  }
  return {keyOf, reviews, build, signals, guestOrg};
})();

function AccountDecision({row, reviews, save}) {
  const item = reviews[row.$key] || {};
  return <select className="inv-decision" aria-label={'Decision for ' + (row.DisplayName || row.UserPrincipalName)}
    value={item.decision || ''} data-decision={item.decision || undefined}
    onChange={e => save(row, {decision:e.target.value, note:item.note || ''})}>
    <option value="">Not reviewed</option>
    {accountDecisions.map(d => <option key={d}>{d}</option>)}
  </select>;
}

// Everything the account reaches, each with a link to exactly those records.
function AccountReach({row, navigate}) {
  const {access, forwards, groups, teams, synced, passwordOnly, missing} = row.$reach;
  const name = row.DisplayName || row.UserPrincipalName;
  const list = items => items.length > 6 ? items.slice(0, 6).join(', ') + ' and ' + (items.length - 6) + ' more' : items.join(', ');
  const link = (tab, rows, title) => rows.length > 0 && <button className="shell-link" onClick={() =>
    navigate('inventory', {tab, focus:{ordinals:rows.map(r => r.$ordinal), title:title + ' ' + name, from:'From ' + name}})}>
    View {rows.length === 1 ? 'record' : rows.length + ' records'}<span className="sr">: {title} {name}</span></button>;
  const boxes = map => list([...map.values()].map(r => r.Mailbox || r.MailboxAddress));
  const lines = [
    ['Admin roles', row.$roles.length > 0 && list(row.$roles)],
    ['Opens mailboxes', access?.opens.size > 0 && boxes(access.opens), access && link('mailbox-access', access.rows, 'Mailbox access of')],
    ['Sends from mailboxes', access?.sends.size > 0 && boxes(access.sends), !access?.opens.size && access && link('mailbox-access', access.rows, 'Mailbox access of')],
    ['Uses shared mailboxes', access?.shared.size > 0 && boxes(access.shared), !access?.opens.size && !access?.sends.size && access && link('mailbox-access', access.rows, 'Mailbox access of')],
    ['Forwards mail', forwards.length > 0 && list([...new Set(forwards.map(f => (f.kind === 'rule' ? "Rule '" + f.rule + "' to " : 'To ') + f.to + (f.personal ? ' (personal mail)' : '')))])],
    ['Manages groups', groups.length > 0 && list(groups.map(g => g.DisplayName)), link('groups', groups, 'Groups managed by')],
    ['Owns teams', teams.length > 0 && list(teams.map(t => t.DisplayName)), link('teams', teams, 'Teams owned by')],
    ['Uses devices', row.$devices.length > 0 && list(row.$devices.map(d => d.DeviceName || 'Unnamed device')), link('devices', row.$devices, 'Devices assigned to')],
    ['Controlled by', synced ? 'On-premises Active Directory. Whoever controls that directory controls this account.' : 'Microsoft Entra ID only'],
    ['Sign-in strength', row.$enabled && (row.$guestOrg ? 'Set by the organization the guest belongs to' : passwordOnly ? 'A password is enough: no policy asks this account for MFA'
      : row.$mfa === 'Registered' ? 'MFA registered' + (row.$mfaRow?.MfaStrength ? ', strongest method: ' + row.$mfaRow.MfaStrength.toLowerCase() : '') : row.$mfa === 'Not registered' && 'No MFA method registered')],
  ].filter(([, text]) => text);
  return <section className="inv-reach" aria-label={'What ' + name + ' reaches'}>
    <h3>What this account reaches</h3>
    <dl>{lines.map(([label, text, action]) => <div key={label}><dt>{label}</dt><dd>{text} {action}</dd></div>)}</dl>
    {missing.length > 0 && <p className="muted">Not in this run: {missing.join(', ')}. The brackets name the section that collects {missing.length === 1 ? 'it' : 'each one'}.</p>}
  </section>;
}

function AccountDetail({row, reviews, save, flags, navigate}) {
  const item = reviews[row.$key] || {};
  const [note, setNote] = useState(item.note || '');
  const m = row.$mfaRow;
  const hits = flags.filter(([,, test]) => test(row));
  return <div className="inv-account">
    {!!hits.length && <ul className="inv-reasons">{hits.map(([id, label,, why]) => <li key={id}><strong>{label}.</strong> {why}</li>)}</ul>}
    <AccountReach {...{row, navigate}}/>
    <AssessmentFields values={{
      'System account': row.$system || undefined,
      'MFA': row.$mfa + (m?.MfaStrength ? ' · ' + m.MfaStrength : ''),
      'Registered methods': m?.MethodsRegistered,
      'Default method': m?.DefaultMfaMethod,
      'Days since sign-in': row.$use.before ? 'No success since December 2023' : row.$idle ?? (row.$known ? 'Never' : 'Unavailable'),
      'Last failed attempt': row.$failed ? ReportInventory.date(row.$failed) : undefined,
    }}/>
    <form className="inv-note" onSubmit={e => { e.preventDefault(); save(row, {decision:item.decision || '', note}); }}>
      <label>Review note<textarea value={note} maxLength={1000} rows={2} onChange={e => setNote(e.target.value)}
        placeholder="Owner, ticket or reason"/></label>
      <button className="btn">Save note</button>
    </form>
  </div>;
}

function InventoryAccounts({model, route, navigate, set, overrides, updateWork, notify, preferences, setPreferences}) {
  const [revision, refresh] = React.useReducer(n => n + 1, 0);
  const [days, setDays] = useState(90);
  const [picked, setPicked] = useState(null);
  const src = ReportInventory.source(model, set.file);
  const loaded = useMemo(() => ReportInventory.records(model, src), [model.data, src?.sourceId, revision]);
  const rows = useMemo(() => loaded.rows && ReportAccounts.build(model)(loaded.rows), [loaded, model.data]);
  const reviews = useMemo(() => ReportAccounts.reviews(overrides), [overrides]);
  const flags = useMemo(() => ReportAccounts.signals(days), [days]);
  const needs = useMemo(() => flags.filter(f => f[4]), [flags]);
  const signals = useMemo(() => [['review', 'Needs review', r => needs.some(([,, t]) => t(r))],
    ['active', 'Signed in within 30 days', r => r.$enabled && r.$known && r.$idle != null && r.$idle < 30],
    ...flags].map(([id, label, test]) => [id, label, test, undefined, true]), [flags, needs]);
  function save(row, {decision, note}) {
    const next = {...reviews};
    if (decision || note.trim()) next[row.$key] = {decision, note:note.trim(), reviewedOn:new Date().toISOString().slice(0, 10)};
    else delete next[row.$key];
    updateWork({overrides:{...overrides, accountReviews:next}});
    notify('Account review updated. Save a working copy to keep it.');
  }
  const {focus} = route;
  const columns = useMemo(() => inventoryFocusColumns([
    {key:'DisplayName', label:'Account'},
    {key:'UserPrincipalName', label:'Sign-in name'},
    {key:'$signals', label:'Review signals', value:r => needs.filter(([,, t]) => t(r)).map(f => f[1]),
      render:r => needs.filter(([,, t]) => t(r)).map(([id, label]) => <span key={id} className="inv-flag">{label}</span>)},
    {key:'$reach', label:'Reach', type:'number', value:r => r.$tags.map(t => t[0]), sortValue:r => r.$tags.length,
      render:r => r.$tags.length ? r.$tags.map(([label, level]) => <span key={label} className="inv-tier inv-tag" data-level={level}>{label}</span>) : <span className="muted">—</span>},
    {key:'$decision', label:'Decision', value:r => reviews[r.$key]?.decision || 'Not reviewed',
      render:r => <AccountDecision {...{row:r, reviews, save}}/>},
    {key:'UserType', label:'Type'},
    {key:'$tier', label:'Inactivity', value:r => r.$tier ? r.$tier.never ? 'Never signed in' : 'No sign-in ' + r.$tier.label :
      !r.$enabled ? 'Disabled' : !r.$known ? 'Unknown' : r.$idle == null ? 'New account' : 'Active',
      sortValue:r => r.$tier ? r.$tier.days : r.$enabled && r.$known ? (r.$idle ?? 0) : -1, type:'number',
      render:r => r.$tier ? <span className="inv-tier" data-level={r.$tier.level}>{r.$tier.never ? 'Never signed in' : r.$tier.label}</span> :
        <span className="muted">{!r.$enabled ? 'Disabled' : !r.$known ? 'Unknown' : r.$idle == null ? 'New account' : 'Active'}</span>},
    {key:'$state', label:'State', value:r => r.$enabled ? 'Enabled' : 'Disabled'},
    {key:'$last', label:'Last sign-in', type:'date', value:r => r.$last != null ? r.$use.text : r.$known ? 'Never' : 'Unavailable', sortValue:r => r.$last == null ? '' : new Date(r.$last).toISOString()},
    {key:'LastSignInDateTime', label:'Last interactive attempt', type:'date', hidden:true,
      render:r => {
        const at = ReportInventory.time(r.LastSignInDateTime);
        if (at == null) return r.$known ? 'None recorded' : 'Unavailable';
        const ago = Math.max(0, Math.floor((ReportInventory.asOf(model) - at) / ReportInventory.day));
        return ReportInventory.date(r.LastSignInDateTime) + ' (' + ago + (ago === 1 ? ' day' : ' days') + ' earlier)';
      }},
    {key:'$failed', label:'Last failed attempt', type:'date', hidden:true, value:r => r.$failed},
    {key:'$idle', label:'Days idle', type:'number', value:r => r.$idle == null ? '' : String(r.$idle)},
    {key:'$mfa', label:'MFA', value:r => r.$mfa},
    {key:'$roles', label:'Admin roles', value:r => r.$roles},
    {key:'LicenseCount', label:'Licenses', type:'number'},
    {key:'$devices', label:'Devices', type:'number', value:r => String(r.$devices.length), hidden:true},
    {key:'Source', label:'Source', hidden:true},
    {key:'Department', label:'Department', hidden:true},
    {key:'JobTitle', label:'Job title', hidden:true},
    {key:'CreatedDateTime', label:'Created', type:'date', hidden:true},
    {key:'ExternalUserState', label:'Invitation', hidden:true},
    {key:'$guestOrg', label:'Guest organization', value:r => r.$guestOrg, hidden:true},
  ].filter(c => c.key.startsWith('$') || src?.headers.includes(c.key)), focus,
    ['UserPrincipalName', 'LastSignInDateTime', '$last', '$roles', '$reach', '$mfa', '$state', '$decision']), [src, needs, reviews, overrides, focus]);
  const facets = useMemo(() => columns.filter(c => ['UserType', '$state', 'Source', '$mfa', '$decision', '$guestOrg'].includes(c.key)), [columns]);
  if (!rows) return <InventorySource {...{model, set, src, local:loaded.local, error:loaded.error, refresh}}/>;
  const table = {id:'users', title:'Users', preferences, setPreferences, columns, facets, signals, navigate, src,
    exportExtra:{headers:['Review note', 'Reviewed on', 'Object ID'],
      cells:r => [reviews[r.$key]?.note || '', reviews[r.$key]?.reviewedOn || '', r.ObjectId || '']},
    detail:row => <AccountDetail key={row.$key} {...{row, reviews, save, flags, navigate}}/>};
  // The Briefing asked for specific accounts, so show those and not the whole review.
  if (focus) return <InventoryFocus {...{focus, rows, set, navigate}}>
    {focused => <InventoryTable {...table} rows={focused.rows} initial={focused.initial}/>}
  </InventoryFocus>;
  const flagged = rows.filter(r => needs.some(([,, t]) => t(r)));
  const decided = Object.fromEntries(accountDecisions.map(d => [d, 0]));
  let reviewed = 0;
  for (const r of rows) {
    const d = reviews[r.$key]?.decision;
    if (d) decided[d]++;
  }
  for (const r of flagged) if (reviews[r.$key]?.decision) reviewed++;
  const noSignIns = rows.some(r => !r.$known);
  const active = picked ?? (flagged.length ? ['review'] : []);
  const pick = id => setPicked(p => {
    const now = p ?? active;
    return now.includes(id) ? now.filter(x => x !== id) : [id];
  });
  const tally = id => {
    const test = signals.find(s => s[0] === id)?.[2];
    return test ? rows.filter(test).length : 0;
  };
  const enabled = rows.filter(r => r.$enabled && r.$known).length;
  const disabled = rows.filter(r => !r.$enabled).length;
  const orgs = new Map();
  for (const r of rows) if (r.$guestOrg) {
    const o = orgs.get(r.$guestOrg) || {n:0, stale:0};
    o.n++;
    if (r.$tier && (r.$tier.never || r.$tier.days >= 90)) o.stale++;
    orgs.set(r.$guestOrg, o);
  }
  const guestOrgs = [...orgs].sort((a, b) => b[1].n - a[1].n || a[0].localeCompare(b[0]));
  const companions = [['03-MFA-Report.csv','MFA'],['04-Admin-Roles.csv','admin role'],['13-Device-Summary.csv','device']]
    .map(([file, label]) => ({file, label, src:ReportInventory.source(model, file)}))
    .filter(c => !c.src?.readable || !ReportAssessment.tableFor(model, c.src).rows);
  const missing = file => companions.some(c => c.file === file);
  // needs lists the companion sources a count depends on.
  const tile = (id, label, level, {note, needs:files = []} = {}) => <InventoryTile key={id} {...{label, level, note}}
    count={files.some(missing) ? null : tally(id)} active={active.includes(id)} onClick={() => pick(id)}/>;
  const band = (title, scope, tiles) => <div className="inv-band" role="group" aria-label={title + ', ' + scope}>
    <div className="inv-band-head"><h3>{title}</h3><p>{scope}</p></div>
    <div className="inv-tiles">{tiles}</div>
  </div>;
  const chosen = signals.filter(([id]) => id !== 'review' && active.includes(id));
  const count = (n, word) => n.toLocaleString() + ' ' + word + (n === 1 ? '' : 's');
  return <>
    <div className="card inv-review">
      <div className="inv-review-head">
        <div>
          <div className="eyebrow">Account review</div>
          <h2>{flagged.length.toLocaleString()} of {rows.length.toLocaleString()} accounts need review</h2>
          <p>{reviewed.toLocaleString()} of {flagged.length.toLocaleString()} flagged accounts have a decision.
            {' '}{accountDecisions.filter(d => decided[d]).map(d => decided[d] + ' ' + d.toLowerCase()).join(' · ')}</p>
        </div>
        <label>Flag inactivity from<select value={days} onChange={e => setDays(Number(e.target.value))}>
          {accountDayChoices.map(n => <option key={n} value={n}>{n} days</option>)}</select></label>
      </div>
      {flagged.length > 0 && <progress max={flagged.length} value={reviewed} aria-label="Flagged accounts reviewed"/>}
      <div className="inv-bands">
        {!noSignIns && band('Last sign-in', count(enabled, 'enabled account'), <>
          {tile('active', 'Within 30 days', 'ok')}
          {[...accountTiers].reverse().map(t => tile('idle' + t.days, t.label, t.level))}
          {tile('never', 'Never signed in', 'high', {note:'Created 30+ days ago'})}
        </>)}
        {band('Access', count(rows.length, 'account'), <>
          {tile('adminNoMfa', 'Admins without MFA', 'critical', {needs:['03-MFA-Report.csv', '04-Admin-Roles.csv']})}
          {tile('noMfa', 'Members without MFA', undefined, {needs:['03-MFA-Report.csv']})}
          {tile('system', 'System accounts', undefined, {note:'Sync, Exchange health, Bookings'})}
          {tile('admins', 'Hold admin roles', undefined, {needs:['04-Admin-Roles.csv']})}
          {tile('unlicensed', 'Unlicensed members')}
          {tile('guests', 'Guests')}
          {tile('pending', 'Invitation not accepted', 'low', {note:'Invited 30+ days ago'})}
        </>)}
        {band('Clean-up', count(disabled, 'disabled account'), <>
          {tile('disabledClean', 'Fully cleaned up', 'ok', {note:'No licenses, roles or devices', needs:['04-Admin-Roles.csv', '13-Device-Summary.csv']})}
          {tile('disabledLicensed', 'Still licensed', 'medium')}
          {tile('disabledAdmin', 'Still hold admin roles', 'high', {needs:['04-Admin-Roles.csv']})}
          {tile('disabledDevices', 'Still own managed devices', 'medium', {needs:['13-Device-Summary.csv']})}
        </>)}
      </div>
      {!!guestOrgs.length && <details className="inv-orgs">
        <summary>Guests from {guestOrgs.length.toLocaleString()} outside organizations</summary>
        <p className="muted">Look for a former provider or partner. Filter by <b>Guest organization</b> below to list its accounts.</p>
        <ul>{guestOrgs.slice(0, 30).map(([org, o]) => <li key={org}><b>{org}</b> · {o.n} guest{o.n === 1 ? '' : 's'}
          {o.stale ? ' · ' + o.stale + ' inactive 90+ days or never signed in' : ''}</li>)}</ul>
        {guestOrgs.length > 30 && <p className="muted">{guestOrgs.length - 30} more in the Guest organization filter.</p>}
      </details>}
      {noSignIns && <p className="shell-warning">Sign-in activity was unavailable for this run (it needs AuditLog.Read.All and
        Microsoft Entra ID P1), so inactivity signals are not shown.</p>}
      {companions.map(({file, label, src: s}) => <p key={file} className="muted">{s?.canAttach
        ? <>Choose the original {file} under <button className="shell-link" onClick={() =>
            navigate('assessment', {tab:'sources', sourceId:s.sourceId})}>Source tables</button> to add {label} signals.</>
        : <>{file} is not available in this report, so {label} signals are not shown.</>}</p>)}
      <p className="muted">Signals are prompts, not verdicts. Break-glass, service, shared and resource accounts often look inactive
        by design. Confirm with the account owner before you disable or remove anything. Sign-in dates are as of collection.
        Decisions stay in this browser until you save a working copy from Export. The full report to share leaves them out.</p>
    </div>
    <div className="inv-view">
      <div className="inv-segments" role="group" aria-label="Accounts shown">
        <button aria-pressed={active.includes('review')} disabled={!flagged.length} onClick={() => setPicked(['review'])}>
          Needs review<strong>{flagged.length.toLocaleString()}</strong></button>
        <button aria-pressed={!active.length} onClick={() => setPicked([])}>All accounts<strong>{rows.length.toLocaleString()}</strong></button>
      </div>
      {chosen.map(([id, label, test]) => <button key={id} className="inv-chosen" aria-label={'Remove filter: ' + label} onClick={() => pick(id)}>
        {label}<strong>{rows.filter(test).length.toLocaleString()}</strong><span aria-hidden="true">✕</span></button>)}
    </div>
    <InventoryTable key="users" {...table} rows={rows} picked={active}
      onPick={next => setPicked(typeof next === 'function' ? next(active) : next)}/>
  </>;
}
