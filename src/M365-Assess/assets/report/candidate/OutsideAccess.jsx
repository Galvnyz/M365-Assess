// Who outside the organization has a way in, and is it still used. Every path is
// grouped by the outside party behind it: a mail domain, a publisher tenant, or both
// when an app or partner group ties them together. The reviewer marks each party.
// Marks are private working-copy state: finalized copies drop them.
const outsideMarks = ['Current', 'Former', 'Unknown'];

const ReportOutside = (() => {
  const lower = v => ReportAssessment.text(v).trim().toLowerCase();
  const split = v => ReportAssessment.text(v).split(/[;,]/).map(s => s.trim()).filter(Boolean);
  const plural = (n, word) => n.toLocaleString() + ' ' + word + (n === 1 ? '' : 's');
  // Unrelated people share these domains, so each one is grouped and named as personal mail.
  const consumer = /^(gmail|googlemail|outlook|hotmail|live|msn|yahoo|ymail|icloud|me|mac|aol|proton|protonmail|gmx)\.(com|me|net|de|[a-z]{2,3}(\.[a-z]{2})?)$/;
  // Entra's name for a tenant that nobody named.
  const unnamed = /^default directory$/i;
  // The owner tenant of every app that someone registered with a personal Microsoft account. Its apps have nothing else in common.
  const personalApps = '9188040d-6c67-4c5b-b112-36a304b66dad';
  const levels = ['Administers the tenant', 'Reads mail or files', 'Limited access', 'Contact only'];
  const removal = {
    'Guest account': 'Delete the guest account, or block sign-in first if you are not sure.',
    'Account': 'Confirm who uses this account, then disable it and remove its roles.',
    'Enterprise app': 'Delete the enterprise app, or turn off sign-in for it first and watch for a week.',
    'Partner group': 'Remove the partner’s roles in the Microsoft 365 admin center, under Settings, Partner relationships.',
    'Mail forward': 'Remove the forward or rule.',
    'Mail connector': 'Turn the connector off, then delete it once mail still flows.',
    'Notification address': 'Replace the address with one inside the organization.',
    'Spam filter exception': 'Remove the entry from the allowed senders of the anti-spam policy.',
    'Cross-tenant setting': 'Delete the organization from the cross-tenant access settings.',
    'File sharing': 'Remove the person from the shared files and sites.',
  };

  // Whether a domain is one of these names, or starts one: vendor.com and vendor.co.uk both carry the name of Vendor Ltd.
  const squeeze = v => lower(v).replace(/[^a-z0-9]/g, '');
  const carries = (d, names) => {
    const labels = d.split('.'), word = squeeze(labels.at(labels.length > 2 && labels.at(-1).length === 2 ? -3 : -2));
    return names.some(name => lower(name) === d || word.length > 2 && squeeze(name).startsWith(word));
  };

  function paths(model) {
    const {json, address, domain} = ReportReach;
    const read = file => {
      const {rows} = ReportInventory.records(model, ReportInventory.source(model, file));
      return rows || [];
    };
    const checks = id => model.findings.filter(row => ptBaseId(row.checkId) === id);
    const list = v => [].concat(v || []).filter(Boolean);
    const own = ReportReach.ownDomains(model);
    const homeTenant = lower(read('01-Tenant-Info.csv')[0]?.TenantId);
    const out = [];
    const add = (keys, type, name, detail, more = {}) => {
      const known = keys.map(lower).filter(k => k && !own.has(k) && k !== homeTenant);
      if (known.length) out.push({keys:known, type, name:ReportAssessment.text(name), detail, level:2, added:null, used:null, ...more});
    };
    const at = ReportInventory.time;
    const record = (tab, row) => ({tab, ordinals:[row.$ordinal]});

    const partners = read('04-Admin-Roles.csv').filter(r => /^partnergroup$/i.test(r.MemberType));
    const roleOf = ReportReach.roles(model);
    // A reader role changes nothing. An eligible role counts, with a note, because its holder can activate it.
    const administers = names => names.some(role => role && !ReportReach.reader(role));
    const standing = (held, on) => held.admin && on ? {level:0} : held.eligible && on ? {level:0, eligible:true} : {level:2};
    const members = [];
    for (const r of read('27-User-Inventory.csv')) {
      const held = roleOf(r);
      const outside = /#ext#/i.test(r.UserPrincipalName);
      if (!outside && !/^guest$/i.test(r.UserType)) { members.push([r, held.names, standing(held, ReportInventory.yes(r.AccountEnabled))]); continue; }
      const home = ReportAccounts.guestOrg({...r, UserType:'Guest'});
      const off = !ReportInventory.yes(r.AccountEnabled);
      add([home], 'Guest account', r.DisplayName || r.UserPrincipalName, [held.names.join(', '), off && 'Sign-in blocked', /^member$/i.test(r.UserType) && 'Counted as a member',
        /^pendingacceptance$/i.test(r.ExternalUserState) && 'Invitation not accepted'].filter(Boolean).join(' · '),
      {...standing(held, !off), added:at(r.CreatedDateTime), used:at(r.LastActivityDateTime) ?? at(r.LastSignInDateTime), dated:!/^unavailable$/i.test(r.SignInDataStatus), records:record('users', r)});
    }
    const apps = read('06b-Enterprise-Apps.csv').filter(r => /^outside publisher$/i.test(r.Origin) && !ReportInventory.yes(r.IsAssessmentApp)).map(r => {
      const hobby = lower(r.PublisherTenantId) === personalApps;
      return {r, hobby, id:hobby ? r.AppId : r.PublisherTenantId, home:!hobby && r.PublisherName && split(r.Domains)[0],
        publisher:r.VerifiedPublisher || (unnamed.test(r.PublisherName) ? '' : r.PublisherName)};
    });
    // The addresses of an app are only a claim, and unrelated vendors list the same developer, tunnel or hosting
    // service. A domain that several publishers list links the ones whose name it carries and nobody else.
    const listed = new Map(), names = new Map();
    for (const {r, hobby, id, home, publisher} of apps) {
      if (!names.has(id)) names.set(id, new Set());
      if (!hobby) for (const name of [home, publisher]) if (name) names.get(id).add(name);
      for (const d of split(r.Domains).map(lower)) listed.set(d, (listed.get(d) || new Set()).add(id));
    }
    for (const {r, hobby, id, home, publisher} of apps) {
      const access = [r.DirectoryRoles, /^tier 0$/i.test(r.PermissionTier) && 'Can take over the tenant', /^tier 1$/i.test(r.PermissionTier) && 'Can read mail or files',
        /^delegated only$/i.test(r.PermissionTier) && 'Acts for signed-in users', !ReportInventory.yes(r.Enabled) && r.Enabled && 'Turned off'].filter(Boolean).join(' · ');
      const domains = split(r.Domains).map(lower).filter(d => listed.get(d).size === 1 || carries(d, [...names.get(id)]));
      add([id, ...domains], 'Enterprise app', r.DisplayName || r.AppId, access, {label:hobby ? (r.DisplayName || r.AppId) + ', published from a personal account' : publisher, home,
        level:administers(split(r.DirectoryRoles)) || /^tier 0$/i.test(r.PermissionTier) ? 0 : /^tier 1$/i.test(r.PermissionTier) ? 1 : 2,
        added:at(r.CreatedDateTime) ?? at(r.FirstGrantDateTime), used:at(r.LastSignInDateTime), dated:/^available$/i.test(r.SignInDataStatus), records:record('enterprise-apps', r)});
    }
    const partner = checks('ENTRA-GDAP-001')[0];
    const groups = list(json(partner?.evidence?.raw)?.PartnerGroups);
    for (const g of groups) add([g.PartnerTenantId, g.PartnerDomain], 'Partner group', g.Name, (g.LegacyDap ? 'Legacy delegated admin, no end date · ' : '') + list(g.Roles).join(', '),
      {level:g.LegacyDap || !list(g.Roles).length || administers(list(g.Roles)) ? 0 : 2, findingId:partner.instanceId});
    if (!groups.length) for (const r of partners) add([r.HomeTenantId], 'Partner group', r.MemberDisplayName, r.RoleName, {level:administers([r.RoleName]) ? 0 : 2, records:record('roles', r)});

    const activity = read('11d-Outside-Activity.csv');
    const {list:forwards, traced} = ReportReach.forwards(model);
    const set = new Map(activity.filter(r => r.RecordType === 'ForwardChange').map(r => [address(r.OutsideParty), r]));
    for (const f of forwards) {
      const mail = traced.get(f.to);
      add([domain(f.to)], 'Mail forward', f.to, f.kind === 'flow' ? "Mail flow rule '" + f.rule + "'" : (f.kind === 'rule' ? "Inbox rule '" + f.rule + "'" : 'All mail') + ' of ' + f.account,
        {level:1, added:at(set.get(f.to)?.FirstSeen), used:at(mail?.LastSeen), dated:mail?.State === 'Recorded', records:f.box ? record('mailboxes', f.box) : null, findingId:f.finding?.instanceId});
    }
    const shared = new Map();
    for (const r of activity) if (['FileAccess', 'Sharing'].includes(r.RecordType) && domain(r.OutsideParty)) {
      const item = shared.get(address(r.OutsideParty)) || {rows:[]};
      item.rows.push(r);
      shared.set(address(r.OutsideParty), item);
    }
    for (const [who, {rows}] of shared) add([domain(who)], 'File sharing', who, plural(rows.length, 'recorded item') + ' in the last ' + rows[0].Days + ' days',
      {used:Math.max(...rows.map(r => at(r.LastSeen) ?? 0)) || null, dated:true, records:{tab:'outside', ordinals:rows.map(r => r.$ordinal)}});
    for (const r of read('10-Mail-Flow.csv')) {
      if (!/connector$/i.test(r.ItemType)) continue;
      const found = [...ReportAssessment.text(r.Details).matchAll(/(?:SenderDomains|RecipientDomains|SmartHosts|TlsSenderCertificateName)=([^;]*)/g)].flatMap(m => m[1].split(','))
        .map(d => lower(d).replace(/^smtp:/, '').replace(/^\*\.?/, '')).filter(d => /^[a-z0-9-]+(\.[a-z0-9-]+)+$/.test(d) && !/^[\d.]+$/.test(d));
      // A connector for one recipient domain only carries mail addressed to it. One for every domain passes all outgoing mail.
      const everything = /^outbound/i.test(r.ItemType) && /RecipientDomains=[^;]*\*(?!\.)/.test(r.Details);
      for (const d of new Set(found)) add([d], 'Mail connector', r.Name, (/^inbound/i.test(r.ItemType) ? 'Sends mail in' : everything ? 'Carries all outgoing mail' : 'Receives mail addressed to it') + (/^disabled$/i.test(r.Status) ? ' · Turned off' : ''), {level:everything ? 1 : 2});
    }
    const tenant = read('01-Tenant-Info.csv')[0] || {};
    for (const [key, what] of [['TechnicalNotificationMails', 'Technical notices from Microsoft'], ['SecurityNotificationMails', 'Security notices from Microsoft']])
      for (const mail of split(tenant[key])) add([domain(mail)], 'Notification address', mail, what, {level:3});
    for (const row of checks('DEFENDER-OUTBOUND-001')) for (const mail of list(json(row.evidence?.raw)?.Recipients))
      add([domain(mail)], 'Notification address', mail, /^BCC/i.test(row.setting) ? 'Gets a copy of suspicious outbound mail' : 'Outbound spam notices', {level:/^BCC/i.test(row.setting) ? 1 : 3, findingId:row.instanceId});
    for (const row of checks('COMPLIANCE-ALERTPOLICY-001')) for (const item of list(json(row.evidence?.raw)?.Recipients))
      add([domain(item.Address)], 'Notification address', item.Address, "Alerts from the policy '" + item.Policy + "'", {level:3, findingId:row.instanceId});
    for (const row of checks('DEFENDER-ANTISPAM-002')) {
      const saved = json(row.evidence?.raw);
      for (const item of [...list(saved?.Domains), ...list(saved?.Senders)]) add([domain(item) || lower(item)], 'Spam filter exception', item, 'Mail skips spam filtering, ' + saved.Policy, {level:3, findingId:row.instanceId});
    }
    for (const row of checks('ENTRA-XTAP-002')) for (const item of list(json(row.evidence?.raw)?.Partners))
      add([item.TenantId], 'Cross-tenant setting', item.TenantId, list(item.Grants).join(', ') || 'Has its own access settings', {level:2, findingId:row.instanceId});
    return {out, members};
  }

  // Paths that share a domain or a tenant belong to one party. An app's domains join its publisher to its guests.
  function build(model) {
    const {out, members} = paths(model);
    const parent = new Map();
    const root = k => {
      if (!parent.has(k)) parent.set(k, k);
      while (parent.get(k) !== k) k = parent.get(k);
      return k;
    };
    for (const p of out) for (const k of p.keys.slice(1)) parent.set(root(k), root(p.keys[0]));
    // A guest from mail.vendor.example belongs to vendor.example when another path already names that domain.
    const known = new Set(out.flatMap(p => p.keys).filter(k => k.includes('.')));
    for (const d of known) for (let rest = d.slice(d.indexOf('.') + 1); rest.includes('.'); rest = rest.slice(rest.indexOf('.') + 1)) if (known.has(rest)) parent.set(root(d), root(rest));
    const parties = new Map();
    for (const p of out) {
      const key = root(p.keys[0]);
      if (!parties.has(key)) parties.set(key, {keys:new Set(), paths:[]});
      const party = parties.get(key);
      p.keys.forEach(k => party.keys.add(k));
      party.paths.push(p);
    }
    const asOf = ReportInventory.asOf(model);
    const rows = [...parties.values()].map(party => {
      const keys = [...party.keys].sort();
      const domains = keys.filter(k => k.includes('.'));
      // The domain that most paths use names the party, then the publisher's own domain, then its name, then the tenant ID.
      const uses = d => party.paths.filter(p => p.keys.includes(d) && p.type !== 'Enterprise app').length;
      const home = new Set(party.paths.map(p => p.home).filter(Boolean)), prefix = d => /\.onmicrosoft\.(com|us)$/.test(d), country = d => /\.[a-z]{2}$/.test(d);
      const label = party.paths.find(p => p.label)?.label;
      // A publisher often lists many domains. The one that carries its name says most, and vendor.com says more than vendor.de.
      const own = d => carries(d, [label, ...home].filter(Boolean));
      const main = domains.sort((a, b) => uses(b) - uses(a) || prefix(a) - prefix(b) || home.has(b) - home.has(a) || own(b) - own(a) || country(a) - country(b) || a.length - b.length || (a < b ? -1 : 1))[0];
      const personal = !!main && consumer.test(main);
      return {keys, personal, domains, paths:party.paths, name:personal ? 'Personal mail accounts (' + main + ')' : main ? main + (label ? ' (' + label + ')' : '') : label || 'Tenant ' + keys[0]};
    });
    // A former provider often leaves ordinary accounts behind that carry its name. A name match is
    // only a hint, so the row says when nothing but a name supports its highest access.
    for (const row of rows) {
      if (row.personal) continue;
      const words = [...new Set(row.domains.map(d => d.split('.').at(/\.(co|com|org|net)\.[a-z]{2}$/.test(d) ? -3 : -2)))].filter(w => w && w.length > 3);
      for (const [r, held, access] of members) {
        const text = lower(r.DisplayName) + ' ' + lower(r.UserPrincipalName).split('@')[0];
        if (!words.some(w => new RegExp('(^|[^a-z0-9])' + w.replace(/[^a-z0-9]/g, '\\$&') + '([^a-z0-9]|$)').test(text))) continue;
        row.paths.push({type:'Account', name:r.DisplayName || r.UserPrincipalName, detail:['Name matches this party', held.join(', '), !ReportInventory.yes(r.AccountEnabled) && 'Sign-in blocked'].filter(Boolean).join(' · '),
          ...access, hint:true, added:ReportInventory.time(r.CreatedDateTime), used:ReportInventory.time(r.LastActivityDateTime) ?? ReportInventory.time(r.LastSignInDateTime),
          dated:!/^unavailable$/i.test(r.SignInDataStatus), records:{tab:'users', ordinals:[r.$ordinal]}});
      }
    }
    const day = ReportInventory.day;
    for (const row of rows) {
      row.paths.sort((a, b) => a.level - b.level || (b.used ?? 0) - (a.used ?? 0) || ReportInventory.collator.compare(a.name, b.name));
      row.$level = Math.min(...row.paths.map(p => p.level));
      row.$guess = row.paths.every(p => p.hint || p.level > row.$level);
      row.$eligible = row.$level === 0 && row.paths.every(p => p.eligible || p.level > 0);
      const times = row.paths.flatMap(p => [p.added, p.used]).filter(t => t != null);
      const used = row.paths.map(p => p.used).filter(t => t != null);
      row.$first = times.length ? Math.min(...times) : null;
      row.$last = used.length ? Math.max(...used) : null;
      // Quiet needs a source that would have shown use. A path without dates proves nothing.
      row.$quiet = row.paths.some(p => p.dated) && (row.$last == null ? row.$first == null || asOf - row.$first > 90 * day : asOf - row.$last > 90 * day);
      const types = new Map();
      for (const p of row.paths) types.set(p.type, (types.get(p.type) || 0) + 1);
      row.$types = [...types].map(([type, n]) => n > 1 ? type + ' × ' + n : type);
    }
    rows.sort((a, b) => a.$level - b.$level || b.paths.length - a.paths.length || ReportInventory.collator.compare(a.name, b.name));
    rows.forEach((row, i) => { row.$ordinal = i + 1; });
    return rows;
  }

  // A mark is found by any domain or tenant of the party, so it survives a newly discovered link between two of them.
  function marks(overrides) {
    const saved = overrides?.outsideParties || {};
    const clean = item => item && typeof item === 'object' && (outsideMarks.includes(item.mark) || typeof item.note === 'string') ? {
      mark:outsideMarks.includes(item.mark) ? item.mark : '', note:typeof item.note === 'string' ? item.note.slice(0, 1000) : '',
      reviewedOn:typeof item.reviewedOn === 'string' ? item.reviewedOn.slice(0, 10) : ''} : null;
    return row => {
      for (const key of row.keys) if (Object.hasOwn(saved, key)) { const item = clean(saved[key]); if (item) return item; }
      return {mark:'', note:'', reviewedOn:''};
    };
  }
  const cache = new WeakMap();
  function cached(model) {
    const loaded = [...ReportAssessment.attached(model).keys()].join();
    const hit = cache.get(model);
    if (hit?.loaded === loaded) return hit.rows;
    const rows = build(model);
    cache.set(model, {loaded, rows});
    return rows;
  }
  return {build:cached, marks, levels, removal};
})();

// Added to last use on one axis for all parties, so the times a provider was active stand out.
function OutsideTimeline({row, from, to}) {
  if (row.$first == null) return <span className="muted">No dates</span>;
  const pos = t => Math.max(0, Math.min(100, (t - from) / Math.max(1, to - from) * 100));
  const start = pos(row.$first), end = pos(row.$last ?? row.$first);
  const text = ReportInventory.date(new Date(row.$first).toISOString()) + ' to ' + (row.$last == null ? 'no recorded use' : ReportInventory.date(new Date(row.$last).toISOString()));
  return <span className="out-line" role="img" aria-label={text} title={text}>
    <span style={{left:start + '%', width:Math.max(1.5, end - start) + '%'}} data-quiet={row.$quiet || undefined}/></span>;
}

function OutsideDetail({row, mark, save, navigate, openFinding}) {
  const [note, setNote] = useState(mark.note);
  const date = t => t == null ? null : new Date(t).toISOString().slice(0, 10);
  return <div className="out-detail">
    <TableWrap className="assess-table" role="region" tabIndex={0} aria-label={'Ways in for ' + row.name}>
      <table><thead><tr><th scope="col">Way in</th><th scope="col">Name</th><th scope="col">What it allows</th><th scope="col">Added</th><th scope="col">Last used</th><th scope="col">Source</th></tr></thead>
        <tbody>{row.paths.map((p, i) => <tr key={i}><td>{p.type}</td><td>{p.name}</td><td>{p.detail || <span className="muted">—</span>}</td>
          <td>{date(p.added) || <span className="muted">Not recorded</span>}</td><td>{date(p.used) || <span className="muted">{p.dated ? 'None recorded' : 'Not recorded'}</span>}</td>
          <td>{p.records ? <button className="shell-link" onClick={() => navigate('inventory', {tab:p.records.tab, focus:{ordinals:p.records.ordinals, title:p.type + ' of ' + row.name, from:'From Outside access'}})}>View record<span className="sr"> of {p.name}</span></button>
            : p.findingId ? <button className="shell-link" onClick={() => openFinding(p.findingId, 'finding', [p.findingId])}>Open finding<span className="sr"> for {p.name}</span></button> : <span className="muted">—</span>}</td></tr>)}</tbody></table>
    </TableWrap>
    <form className="inv-note" onSubmit={e => { e.preventDefault(); save(row, {mark:mark.mark, note}); }}>
      <label>Review note<textarea value={note} maxLength={1000} rows={2} onChange={e => setNote(e.target.value)} placeholder="Contract, contact or end date"/></label>
      <button className="btn">Save note</button>
    </form>
  </div>;
}

// Everything a party marked Former still holds, with what to do about each path.
function OutsideRemoval({rows}) {
  const items = rows.flatMap(row => row.paths.map(p => [row.name, p.type, p.name, p.detail, ReportOutside.removal[p.type] + (p.hint ? ' It is listed only because of its name.' : '')]));
  const headers = ['Outside party', 'Way in', 'Name', 'What it allows', 'What to do'];
  return <section className="card out-removal" aria-label="Removal list">
    <div className="inv-review-head"><div><h2>Removal list: {items.length.toLocaleString()} {items.length === 1 ? 'item' : 'items'}</h2>
      <p>Everything that parties marked Former still hold. Check each one with its owner before you remove it.</p></div>
    <button className="btn" onClick={() => ReportAssessment.download(ReportAssessment.csv(headers, items), 'Outside-access-removal-list.csv')}>Export removal list</button></div>
    <TableWrap className="assess-table" role="region" tabIndex={0} aria-label="Removal list"><table>
      <thead><tr>{headers.map(h => <th key={h} scope="col">{h}</th>)}</tr></thead>
      <tbody>{items.map((cells, i) => <tr key={i}>{cells.map((c, j) => <td key={j}>{c || <span className="muted">—</span>}</td>)}</tr>)}</tbody></table></TableWrap>
  </section>;
}

function OutsideAccess({model, route, navigate, openFinding, set, overrides, updateWork, notify, preferences, setPreferences}) {
  const rows = useMemo(() => ReportOutside.build(model), [model.data]);
  const markOf = useMemo(() => ReportOutside.marks(overrides), [overrides]);
  const save = (row, {mark, note}) => {
    const next = {...(overrides?.outsideParties || {})};
    row.keys.forEach(key => delete next[key]);
    if (mark || note.trim()) next[row.keys[0]] = {mark, note:note.trim(), reviewedOn:new Date().toISOString().slice(0, 10)};
    updateWork({overrides:{...overrides, outsideParties:next}});
    notify('Outside access review updated. Save a working copy to keep it.');
  };
  const to = ReportInventory.asOf(model);
  const from = Math.min(to - 365 * ReportInventory.day, ...rows.map(r => r.$first).filter(t => t != null));
  const month = t => new Date(t).toLocaleDateString('en', {month:'short', year:'numeric', timeZone:'UTC'});
  const iso = t => t == null ? '' : new Date(t).toISOString();
  const columns = useMemo(() => [
    {key:'name', label:'Outside party'},
    {key:'$mark', label:'Relationship', value:r => markOf(r).mark || 'Not reviewed', render:r => <select className="inv-decision" aria-label={'Relationship with ' + r.name}
      value={markOf(r).mark} data-decision={{Current:'Keep', Former:'Remove', Unknown:'Investigate'}[markOf(r).mark]} onChange={e => save(r, {mark:e.target.value, note:markOf(r).note})}>
      <option value="">Not reviewed</option>{outsideMarks.map(m => <option key={m}>{m}</option>)}</select>},
    {key:'$level', label:'Highest access', value:r => ReportOutside.levels[r.$level], sortValue:r => -r.$level, type:'number',
      render:r => <><span className="inv-tier" data-level={['critical', 'high', 'low', 'info'][r.$level]}>{ReportOutside.levels[r.$level]}</span>{r.$guess ? <small> by account name only</small> : r.$eligible && <small> after activating a role</small>}</>},
    {key:'$types', label:'Ways in', type:'number', value:r => r.$types, sortValue:r => r.paths.length},
    {key:'$line', label:'Active from ' + month(from) + ' to ' + month(to), type:'number', sortValue:r => r.$first, value:r => r.$first == null ? 'No dates' : ReportInventory.date(iso(r.$first)) + ' to ' + (r.$last == null ? 'no recorded use' : ReportInventory.date(iso(r.$last))),
      render:r => <OutsideTimeline {...{row:r, from, to}}/>},
    {key:'$first', label:'First seen', type:'date', value:r => iso(r.$first)},
    {key:'$last', label:'Last used', type:'date', value:r => iso(r.$last), render:r => r.$last == null ? <span className="muted">{r.paths.some(p => p.dated) ? 'None recorded' : 'Not recorded'}</span> : ReportInventory.date(iso(r.$last))},
    {key:'$domains', label:'Domains', value:r => r.domains, hidden:true},
  ], [markOf, overrides, from, to]);
  const facets = useMemo(() => columns.filter(c => ['$level', '$mark'].includes(c.key)), [columns]);
  const signals = useMemo(() => [
    ['admin', 'Can administer the tenant', r => r.$level === 0, 'critical'],
    ['data', 'Can read mail or files', r => r.$level === 1, 'high'],
    ['quiet', 'Not used in 90 days', r => r.$quiet, 'medium'],
    ['former', 'Marked Former', r => markOf(r).mark === 'Former', 'medium'],
    ['open', 'Not reviewed', r => !markOf(r).mark],
  ], [markOf]);
  const missing = [['27-User-Inventory.csv', 'guests', 'User Inventory'], ['06b-Enterprise-Apps.csv', 'enterprise apps', 'Enterprise Apps'], ['04-Admin-Roles.csv', 'partner roles', 'Admin Roles'],
    ['11d-Outside-Activity.csv', 'mail and file activity', 'Outside Activity'], ['10-Mail-Flow.csv', 'mail connectors', 'Mail Flow']]
    .filter(([file, , collector]) => !ReportInventory.records(model, ReportInventory.source(model, file)).rows && !ReportReach.empty(model, collector)).map(([, label]) => label);
  const table = {id:set.id, title:set.label, preferences, setPreferences, columns, navigate, facets, signals,
    exportExtra:{headers:['Review note', 'Reviewed on', 'Every way in'], cells:r => [markOf(r).note, markOf(r).reviewedOn, r.paths.map(p => p.type + ': ' + p.name).join('; ')]},
    detail:row => <OutsideDetail key={row.keys[0]} {...{row, mark:markOf(row), save, navigate, openFinding}}/>};
  const former = rows.filter(r => markOf(r).mark === 'Former');
  if (route.focus) return <InventoryFocus {...{focus:route.focus, rows, set, navigate}}>{focused => <InventoryTable {...table} {...focused}/>}</InventoryFocus>;
  return <>
    <p className="assess-note">Every outside organization with a way into this tenant, with all the ways grouped together. Mark each one Current, Former or Unknown.
      Parties marked Former fill a removal list at the bottom. Marks stay in this browser until you save a working copy from Export.</p>
    {missing.length > 0 && <p className="shell-warning">This list is incomplete. Not in this report: {missing.join(', ')}.</p>}
    <InventoryTable {...table} rows={rows}/>
    {former.length > 0 && <OutsideRemoval rows={former}/>}
    <p className="muted">Partner groups, connectors and allow-list entries carry no dates in Microsoft 365. Sign-in dates are as of collection.</p>
  </>;
}
