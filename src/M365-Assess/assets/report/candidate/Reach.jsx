// What one account can reach: roles, other people's mailboxes, groups, teams,
// devices and mail it sends outside. Each fact comes from a source file of this
// run. A file that is missing leaves its part out and is named, so a short list
// is never mistaken for little access.
const ReportReach = (() => {
  const lower = v => ReportAssessment.text(v).trim().toLowerCase();
  const address = v => lower(v).replace(/^smtp:/, '');
  const domain = v => address(v).split('@')[1] || '';
  const read = (model, file) => ReportInventory.records(model, ReportInventory.source(model, file)).rows || null;
  function json(value) {
    for (let i = 0; i < 2 && typeof value === 'string'; i++) {
      try { value = JSON.parse(value); } catch { return null; }
    }
    return value && typeof value === 'object' ? value : null;
  }
  const add = (map, key, item) => {
    if (!key) return;
    if (!map.has(key)) map.set(key, []);
    map.get(key).push(item);
  };

  // Exchange names a delegate by sign-in name, address, object ID or display name.
  // A display name counts only when one account or group uses it.
  function directory(model) {
    const users = read(model, '27-User-Inventory.csv') || [];
    const groups = read(model, '29-Group-Inventory.csv') || [];
    const exact = new Map(), named = new Map();
    const byId = new Map();
    for (const row of users) {
      const found = {kind:'user', key:lower(row.UserPrincipalName), row, name:row.DisplayName || row.UserPrincipalName};
      for (const key of [lower(row.UserPrincipalName), lower(row.ObjectId)]) if (key) exact.set(key, found);
      byId.set(found.key, found);
      add(named, lower(row.DisplayName), found);
    }
    for (const row of groups) {
      const found = {kind:'group', key:'group:' + address(row.PrimarySmtpAddress), row, name:row.DisplayName || row.PrimarySmtpAddress};
      if (row.PrimarySmtpAddress && !exact.has(address(row.PrimarySmtpAddress))) exact.set(address(row.PrimarySmtpAddress), found);
      add(named, lower(row.DisplayName), found);
    }
    for (const row of read(model, '28-Mailbox-Inventory.csv') || []) {
      const owner = exact.get(lower(row.ObjectId)) || byId.get(lower(row.UserPrincipalName));
      if (owner && row.PrimarySmtpAddress) exact.set(address(row.PrimarySmtpAddress), owner);
    }
    return value => {
      const key = address(value);
      // Exchange shows a bare security ID when the account behind it was deleted.
      if (/^s-1-5-21-/.test(key)) return {kind:'deleted', key, name:ReportAssessment.text(value)};
      const matches = named.get(key) || [];
      return exact.get(key) || (matches.length === 1 ? matches[0] : {kind:'unknown', key, name:ReportAssessment.text(value)});
    };
  }

  // A reader role looks and changes nothing, so it does not administer the tenant.
  const reader = role => /\breaders?$/i.test(ReportAssessment.text(role).trim());
  const highest = ['Global', 'Privileged Role', 'Privileged Authentication', 'Security', 'Conditional Access', 'Application', 'Cloud Application', 'Hybrid Identity',
    'Exchange', 'SharePoint', 'Intune', 'User', 'Authentication', 'Helpdesk'].map(name => name + ' Administrator');
  // Roles without duplicates, the most powerful first.
  const rank = role => reader(role) ? 99 : highest.indexOf(role) < 0 ? 50 : highest.indexOf(role);
  const order = names => [...new Set(names)].sort((a, b) => rank(a) - rank(b) || ReportInventory.collator.compare(a, b));
  // The directory roles of an account, the most powerful first. An eligible role has to be activated before it works.
  function roles(model) {
    const all = new Map();
    for (const r of read(model, '04-Admin-Roles.csv') || []) for (const key of new Set([lower(r.MemberUPN), lower(r.MemberId)])) if (r.RoleName) add(all, key, r);
    return row => {
      const held = all.get(lower(row.UserPrincipalName)) || all.get(lower(row.ObjectId)) || [];
      const later = r => /^eligible$/i.test(r.AssignmentType || '');
      const active = order(held.filter(r => !later(r)).map(r => r.RoleName));
      const eligible = order(held.filter(later).map(r => r.RoleName)).filter(role => !active.includes(role));
      return {names:[...active, ...eligible.map(role => role + ' (eligible)')], admin:active.find(role => !reader(role)) || '', eligible:eligible.some(role => !reader(role))};
    };
  }

  // A collector that found nothing writes no file. The run record tells that apart from one that did not run.
  const empty = (model, collector) => model.collection.collectors.some(c => c?.Collector === collector && c.Status === 'Complete' && !c.Error && Number(c.Items) === 0);

  const isShared = row => !!row.MailboxType && !/^usermailbox$/i.test(row.MailboxType);
  // Who can open or send from someone else's mailbox, one entry per delegate. A shared, room or
  // equipment mailbox is made to be used by others, so those are kept apart. A file without the
  // type comes from an older version, which read only user mailboxes.
  function delegates(model) {
    const rows = read(model, '11c-Mailbox-Permissions.csv');
    if (!rows) return null;
    const find = directory(model);
    const all = new Map();
    for (const row of rows) {
      if (!row.GrantedTo) continue;
      const who = find(row.GrantedTo), box = address(row.MailboxAddress) || lower(row.Mailbox);
      if (who.kind === 'user' && find(box).key === who.key) continue;
      const item = all.get(who.key) || {...who, principal:who.row || null, rows:[], opens:new Map(), sends:new Map(), shared:new Map()};
      item.rows.push(row);
      const full = /^fullaccess$/i.test(row.PermissionType), sendAs = /^sendas$/i.test(row.PermissionType);
      if (isShared(row)) {
        if (full || !item.shared.has(box)) item.shared.set(box, row);
        item.sharedUse = item.sharedUse || full || sendAs;
      } else {
        (full ? item.opens : item.sends).set(box, row);
        item.sendAs = item.sendAs || sendAs;
      }
      all.set(who.key, item);
    }
    return [...all.values()].sort((a, b) => b.opens.size - a.opens.size || b.shared.size - a.shared.size || ReportInventory.collator.compare(a.name, b.name));
  }

  // The tenant's own mail domains. Without the tenant file, mailbox addresses stand in.
  function ownDomains(model) {
    const own = new Set(ReportAssessment.text(read(model, '01-Tenant-Info.csv')?.[0]?.VerifiedDomains).split(/[;,]/).map(lower).filter(Boolean));
    if (!own.size) for (const row of read(model, '28-Mailbox-Inventory.csv') || []) if (domain(row.PrimarySmtpAddress)) own.add(domain(row.PrimarySmtpAddress));
    return own;
  }

  // Every automatic forward to an outside address that this run saw switched on.
  // Several collectors can see the same one, so each is kept once.
  function forwards(model) {
    const own = ownDomains(model), found = new Map();
    const personal = new Set();
    // What Exchange delivered to each address. The activity report knows only rules set lately; the compromise checks trace the rest.
    const activity = read(model, '11d-Outside-Activity.csv') || [];
    const traced = new Map(activity.filter(r => r.RecordType === 'Forward').map(r => [address(r.OutsideParty), r]));
    const note = (kind, account, rule, to, extra) => {
      const target = address(to);
      if (!target || own.has(domain(target))) return;
      const key = [kind, kind === 'flow' ? '' : lower(account), lower(rule), target].join('|');
      found.set(key, {...found.get(key), kind, account:ReportAssessment.text(account), rule, to:target, ...extra});
    };
    const check = id => model.findings.find(row => ptBaseId(row.checkId) === id);
    const boxes = read(model, '28-Mailbox-Inventory.csv');
    for (const row of boxes || []) if (domain(row.ForwardingSmtpAddress)) note('mailbox', row.UserPrincipalName || row.PrimarySmtpAddress, '', row.ForwardingSmtpAddress, {box:row});
    const saved = check('EXO-PERSONALMAIL-001');
    for (const item of [].concat(json(saved?.evidence?.raw)?.Forwards || []).filter(Boolean)) {
      personal.add(address(item.Address));
      if (/rule/i.test(item.Kind)) note('flow', '', item.Name, item.Address, {finding:saved});
      else note('mailbox', item.Name, '', item.Address, {finding:saved});
    }
    const events = id => {
      const row = (model.indicators || []).find(r => ptBaseId(r.checkId) === id);
      return [row, [].concat(json(row?.evidence?.raw)?.events || []).filter(Boolean)];
    };
    const [rules, list] = events('IOC-INBOXRULE-001');
    for (const event of list) {
      for (const row of [].concat(event.Deliveries || []).filter(Boolean)) if (!traced.has(address(row.Address))) traced.set(address(row.Address), row);
      // Reports made before the destination was saved name the addresses only in the sentence.
      const targets = event.Addresses != null ? ReportAssessment.text(event.Addresses).split(/;\s*/)
        : ReportAssessment.text(event.Detail).match(/[^\s,;:]+@[^\s,;]+\w/g) || [];
      if (/\(disabled\)/.test(event.Detail)) continue;
      for (const to of targets) note('rule', event.Actor, ReportAssessment.text(event.Target) || '(no name)', to, {finding:rules});
      if (/^personal mail$/i.test(event.Destination) && targets.length === 1) personal.add(address(targets[0]));
    }
    for (const row of activity) if (/^personal mail$/i.test(row.PartyType)) personal.add(address(row.OutsideParty));
    return {list:[...found.values()], traced, isPersonal:to => personal.has(address(to)), rulesRead:!!rules && ['Pass','Warning','Fail'].includes(rules.status)};
  }

  // One entry per account with everything it reaches. Used by the account list and its detail.
  function build(model) {
    const mailboxes = delegates(model), mail = forwards(model);
    const find = directory(model);
    const groups = read(model, '29-Group-Inventory.csv'), teams = read(model, '30-Teams-Inventory.csv');
    const opens = new Map((mailboxes || []).map(item => [item.key, item]));
    const sent = new Map(), owned = new Map(), led = new Map();
    for (const item of mail.list) if (item.account) add(sent, find(item.account).key, {...item, personal:mail.isPersonal(item.to)});
    const names = value => ReportAssessment.text(value).split(/[;,]/).map(s => s.trim()).filter(Boolean);
    for (const row of groups || []) for (const name of names(row.ManagedBy)) add(owned, find(name).key, row);
    for (const row of teams || []) for (const name of names(row.Owners)) add(led, find(name).key, row);
    const exposed = ReportExposures.build(model).find(item => item.id === 'password-only');
    const bare = new Set((exposed?.who || []).filter(w => w.records?.tab === 'users').flatMap(w => w.records.ordinals));
    const missing = [['mailbox access (Email)', mailboxes, 'Mailbox Permissions'], ['groups (Inventory)', groups, 'Group Inventory'], ['Teams (Inventory)', teams, 'Teams Inventory']]
      .filter(([, rows, collector]) => !rows && !empty(model, collector)).map(([label]) => label);
    return row => {
      const key = lower(row.UserPrincipalName);
      return {access:opens.get(key) || null, forwards:sent.get(key) || [], groups:owned.get(key) || [], teams:led.get(key) || [],
        synced:/^synced$/i.test(row.Source), passwordOnly:bare.has(row.$ordinal), missing};
    };
  }
  return {build, delegates, isShared, forwards, ownDomains, directory, roles, order, reader, empty, json, address, domain};
})();
