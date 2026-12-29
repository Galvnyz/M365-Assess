// An exposure joins facts from several collectors into one statement a reader
// can act on. Each rule needs every fact it names: a missing source lowers the
// certainty or drops the exposure, and never fills a gap with a guess.
// Names appear only in this private report, never in the public brief.
const ReportExposures = (() => {
  const lower = v => ReportAssessment.text(v).trim().toLowerCase();
  const yes = v => /^true$/i.test(ReportAssessment.text(v).trim());
  const split = v => ReportAssessment.text(v).split(/[;,]/).map(s => s.trim().toLowerCase()).filter(Boolean);
  const plural = (n, one, many = one + 's') => n + ' ' + (n === 1 ? one : many);
  const joined = parts => parts.length < 3 ? parts.join(' and ') : parts.slice(0, -1).join(', ') + ' and ' + parts.at(-1);
  const levels = ['critical', 'high', 'medium', 'low'];
  const legacyClients = ['other', 'exchangeActiveSync'];
  const staleDays = 90;

  function json(value) {
    for (let i = 0; i < 2 && typeof value === 'string'; i++) {
      try { value = JSON.parse(value); } catch { return null; }
    }
    return value && typeof value === 'object' ? value : null;
  }
  // One read of everything the rules join. Absent sources stay undefined.
  function facts(model) {
    const read = file => {
      const src = ReportInventory.source(model, file);
      return {src, rows: ReportInventory.records(model, src).rows};
    };
    const byBase = new Map();
    for (const row of model.findings) {
      const id = ptBaseId(row.checkId);
      if (id && !byBase.has(id)) byBase.set(id, row);
    }
    const table = Object.fromEntries([['users', '27-User-Inventory.csv'], ['mfa', '03-MFA-Report.csv'],
      ['roles', '04-Admin-Roles.csv'], ['policies', '05-Conditional-Access.csv'], ['audience', '05b-CA-User-Assignments.csv'],
      ['mailboxes', '28-Mailbox-Inventory.csv'], ['devices', '13-Device-Summary.csv'], ['tenant', '01-Tenant-Info.csv'],
      ['outside', '11d-Outside-Activity.csv'], ['access', '11c-Mailbox-Permissions.csv'], ['groups', '29-Group-Inventory.csv'],
    ].map(([key, file]) => [key, read(file)]));
    const policies = (table.policies.rows || []).filter(p => /^enabled$/i.test(p.State))
      .map(p => ({name: p.DisplayName, detail: json(p.PolicyDetails)})).filter(p => p.detail);
    return {model, ...table, enabled: policies, check: id => byBase.get(id) || null,
      status: id => byBase.get(id)?.status || null, asOf: ReportInventory.asOf(model)};
  }
  // A fact opens its finding, or else exactly the inventory records it counts.
  // The source table is the last resort: it shows every row, not the ones that matter.
  const fact = (text, row, src, records) => ({text, findingId: row?.instanceId || null,
    sourceId: !row && src ? src.sourceId : null, records: !row && records?.ordinals.length ? records : null});
  const inventory = (tab, rows, title) => ({tab, ordinals: rows.map(r => r.$ordinal).filter(Boolean), title});
  const person = row => row.DisplayName || row.UserDisplayName || row.UserPrincipalName;
  // One line per account, mailbox or device: its name, why it is listed and its own record.
  const entry = (name, reasons, tab, row) => {
    const rows = [].concat(row || []).filter(Boolean);
    const records = inventory(tab, rows, name);
    return {name, reasons: reasons.filter(Boolean), records: records.ordinals.length ? records : null};
  };

  const has = (list, value) => (list || []).some(x => lower(x) === value);
  // Whether a policy applies to an account, or leaves it out. The row lists the account's groups and roles.
  const listed = (row, direct, groups, roles) => has(direct, lower(row.ObjectId)) ||
    split(row.GroupIds).some(g => has(groups, g)) || split(row.RoleIds).some(r => has(roles, r));
  const included = (a, row) => has(a.includeUsers, 'all') || listed(row, a.includeUsers, a.includeGroups, a.includeRoles);
  const excluded = (a, row) => listed(row, a.excludeUsers, a.excludeGroups, a.excludeRoles);

  // Accounts that an enabled policy asks for MFA, whatever its other conditions.
  // Risk-only policies are left out: they act on a flagged sign-in, not on every one.
  function policyCovered(f) {
    const members = f.audience.rows;
    // Without the policy list, a group-scoped MFA policy cannot be ruled out.
    if (!f.policies.rows) return {ids: new Set(), known: false};
    const mfa = f.enabled.filter(({detail:d}) => ((d.controls || []).includes('mfa') || d.strengthRequirement) &&
      !(d.signInRisk || []).length && !(d.userRisk || []).length);
    if (!mfa.length) return {ids: new Set(), known: true};
    const users = (members || []).filter(r => /^user$/i.test(r.RecordType));
    const ids = new Set();
    let known = true;
    for (const {detail:d} of mfa) {
      const a = d.assignments || {};
      const grouped = [a.includeGroups, a.includeRoles, a.excludeGroups, a.excludeRoles].some(l => (l || []).length);
      if (grouped && !members) { known = false; continue; }
      if (has(a.includeUsers, 'all') && !members) { known = false; continue; }
      for (const row of users) if (included(a, row) && !excluded(a, row)) ids.add(lower(row.ObjectId));
      for (const id of a.includeUsers || []) if (!members) ids.add(lower(id));
    }
    return {ids, known};
  }

  function passwordOnly(f) {
    const all = f.check('CA-MFA-ALL-001');
    if (!all || all.status !== 'Fail') return null;
    if (/^true/i.test(lower(f.check('ENTRA-SECDEFAULT-001')?.current))) return null;
    const enabled = f.users.rows ? f.users.rows.filter(r => yes(r.AccountEnabled)) : null;
    const reg = new Map((f.mfa.rows || []).map(r => [lower(r.UserPrincipalName), r]));
    if (!enabled || !f.mfa.rows) return null;
    const perUser = f.check('ENTRA-PERUSER-001');
    const saved = json(perUser?.evidence?.raw);
    const listed = perUser?.status === 'Pass' ? [] : Array.isArray(saved?.accounts) ? saved.accounts : null;
    const complete = !!listed && (perUser.status === 'Pass' || (saved.unread === 0 && saved.total === listed.length));
    const enforced = new Set((listed || []).map(a => lower(a.upn)));
    const covered = policyCovered(f);
    const unregistered = r => /^false$/i.test(reg.get(lower(r.UserPrincipalName))?.IsMfaRegistered || '');
    // Directory sync, Exchange health and Bookings accounts belong to nobody.
    const system = ReportInventory.systemAccounts(f.model);
    // Another organization signs a guest in, so this tenant cannot tell whether a password is enough.
    const guest = r => /^guest$/i.test(r.UserType) || /#ext#/i.test(r.UserPrincipalName);
    const owned = enabled.filter(r => !system(r.UserPrincipalName));
    const people = owned.filter(r => !guest(r));
    const open = people.filter(r => !covered.ids.has(lower(r.ObjectId)) && !enforced.has(lower(r.UserPrincipalName)));
    // Without the full per-user list, only accounts with no method are certain.
    const who = complete ? open : open.filter(unregistered);
    if (!who.length) return null;
    const roles = new Set((f.roles.rows || []).map(r => lower(r.MemberUPN)).filter(Boolean));
    const admins = who.filter(r => roles.has(lower(r.UserPrincipalName)));
    const rank = r => [roles.has(lower(r.UserPrincipalName)) ? 0 : 1, ReportInventory.num(r.LicenseCount) > 0 ? 0 : 1];
    who.sort((a, b) => rank(a)[0] - rank(b)[0] || rank(a)[1] - rank(b)[1] || ReportInventory.collator.compare(person(a), person(b)));
    const proven = complete && covered.known;
    const chain = [fact('No Conditional Access policy requires MFA for all users.', all)];
    if (perUser) chain.push(fact(perUser.status === 'Pass' ? 'Legacy per-user MFA is off for every account.'
      : listed ? 'Legacy per-user MFA covers ' + enforced.size + ' of ' + plural(people.length, 'enabled account') + '.'
      : 'Legacy per-user MFA is on for some accounts, and this run did not save the full list.', perUser));
    const bare = who.filter(unregistered);
    chain.push(fact(bare.length + ' of these accounts ' + (bare.length === 1 ? 'has' : 'have') + ' no MFA method registered.', null, f.mfa.src,
      inventory('users', bare, 'Accounts with no MFA method registered')));
    if (admins.length) chain.push(fact(plural(admins.length, 'holds', 'hold') + ' an administrator role.', null, f.roles.src,
      inventory('users', admins, 'Administrators who can sign in with only a password')));
    return {
      id: 'password-only', area: 'signin', level: admins.length ? 'critical' : 'high', count: who.length,
      sentence: (proven ? '' : 'At least ') + plural(who.length, 'enabled account') + ' can sign in with only a password.',
      chain, whoLabel: 'Accounts', clear: 'MFA not required at sign-in', who: who.map(r => entry(person(r), [roles.has(lower(r.UserPrincipalName)) && 'Administrator',
        unregistered(r) && 'No MFA method registered'], 'users', r)),
      fix: 'Require MFA for all users with one Conditional Access policy, excluding two emergency access accounts. Then turn off per-user MFA.',
      certainty: proven ? 'Proven' : 'Likely',
      note: [proven ? '' : !complete ? 'The full per-user MFA list is not in this run, so only accounts with no MFA method are counted.'
        : 'Conditional Access policies or their group membership are not in this run, so coverage may differ.',
      enabled.length > owned.length ? plural(enabled.length - owned.length, 'system account') + ' left out.' : '',
      owned.length > people.length ? plural(owned.length - people.length, 'guest') + ' left out, because another organization signs them in.' : ''].filter(Boolean).join(' '),
    };
  }

  function administrators(f) {
    if (!f.roles.rows) return null;
    const admins = f.roles.rows.filter(r => /^global administrator$/i.test(r.RoleName) && /^user$/i.test(r.MemberType || 'User') &&
      !/^eligible$/i.test(r.AssignmentType || ''));
    if (!admins.length) return null;
    const users = new Map((f.users.rows || []).map(r => [lower(r.UserPrincipalName), r]));
    const idle = r => {
      const row = users.get(lower(r.MemberUPN));
      if (!row || !yes(row.AccountEnabled) || /^unavailable$/i.test(row.SignInDataStatus)) return null;
      const last = ReportInventory.time(row.LastSignInDateTime);
      return last == null ? Infinity : Math.floor((f.asOf - last) / ReportInventory.day);
    };
    const unseen = r => ReportInventory.time(users.get(lower(r.MemberUPN)).LastActivityDateTime) == null;
    // An emergency account is meant to stay unused, so a quiet one is no finding.
    const saved = ReportReach.json(f.check('ENTRA-BREAKGLASS-001')?.evidence?.raw);
    const emergency = new Set([].concat(saved?.Accounts || []).filter(Boolean).map(a => lower(a.UserPrincipalName)));
    const spare = r => emergency.has(lower(r.MemberUPN));
    const synced = admins.filter(r => yes(r.OnPremisesSyncEnabled));
    const stale = admins.filter(r => !spare(r)).map(r => [r, idle(r)]).filter(([, days]) => days != null && days > staleDays);
    const never = stale.filter(([r, days]) => days === Infinity && unseen(r)), lapsed = stale.filter(s => !never.includes(s));
    // Text messages and phone calls can be intercepted, and a missing method leaves only the password.
    const reg = new Map((f.mfa.rows || []).map(r => [lower(r.UserPrincipalName), r]));
    const method = r => {
      const row = reg.get(lower(r.MemberUPN));
      return !row || /^false$/i.test(users.get(lower(r.MemberUPN))?.AccountEnabled || '') ? '' : /^false$/i.test(row.IsMfaRegistered) ? 'none' : /^weak$/i.test(row.MfaStrength) ? 'weak' : '';
    };
    const weak = admins.filter(method);
    if (!synced.length && !stale.length && !weak.length) return null;
    const pim = f.check('ENTRA-PIM-001');
    const permanent = pim?.status === 'Fail';
    const name = r => r.MemberDisplayName || r.MemberUPN;
    const parts = [];
    if (synced.length) parts.push(plural(synced.length, 'is', 'are') + ' controlled by on-premises Active Directory');
    if (never.length) parts.push(plural(never.length, 'has', 'have') + ' never signed in');
    if (lapsed.length) parts.push(plural(lapsed.length, 'has', 'have') + ' not signed in interactively for ' +
      (lapsed.length > 1 || lapsed[0][1] === Infinity ? 'more than ' + staleDays : lapsed[0][1]) + ' days');
    if (weak.length) parts.push(plural(weak.length, 'has', 'have') + ' no MFA method stronger than a text message or phone call');
    const chain = [fact(plural(admins.length, 'user account holds', 'user accounts hold') + ' Global Administrator' +
      (permanent ? ', all permanently.' : '.'), permanent ? pim : null, f.roles.src, inventory('roles', admins, 'Global Administrators'))];
    if (synced.length) chain.push(fact(plural(synced.length, 'is', 'are') + ' synced from on-premises Active Directory. Whoever controls that directory controls ' +
      (synced.length === 1 ? 'this account.' : 'these accounts.'), f.check('ENTRA-CLOUDADMIN-001'), f.roles.src,
      inventory('roles', synced, 'Global Administrators synced from on-premises Active Directory')));
    if (stale.length) chain.push(fact(plural(stale.length, 'has', 'have') + (lapsed.length ? ' no interactive sign-in in the ' + staleDays + ' days before this assessment' +
      (never.length ? '. Of these, ' + never.length + ' never signed in.' : '.') : ' never signed in.'), null, f.users.src,
      inventory('users', stale.map(([r]) => users.get(lower(r.MemberUPN))), 'Global Administrators with no interactive sign-in in over ' + staleDays + ' days')));
    if (weak.length) chain.push(fact(plural(weak.length, 'has', 'have') + ' no MFA method, or only text message, phone call or email codes.', null, f.mfa.src,
      users.size ? inventory('users', weak.map(r => users.get(lower(r.MemberUPN))).filter(Boolean), 'Global Administrators with weak or no MFA methods') : null));
    const unused = new Map(stale);
    const reasons = r => [yes(r.OnPremisesSyncEnabled) && 'Controlled by on-premises Active Directory',
      spare(r) && 'Emergency access account',
      unused.has(r) && (never.some(([a]) => a === r) ? 'Never signed in' : unused.get(r) === Infinity ? 'No interactive sign-in recorded' : 'Last interactive sign-in ' + unused.get(r) + ' days ago'),
      method(r) === 'none' ? 'No MFA method registered' : method(r) === 'weak' && 'Only text message, phone call or email codes'];
    const who = admins.map(r => {
      const row = users.get(lower(r.MemberUPN));
      return entry(name(r), reasons(r), row ? 'users' : 'roles', row || r);
    }).sort((a, b) => b.reasons.length - a.reasons.length);
    return {
      id: 'administrators', area: 'admin', level: 'critical', count: new Set([...synced, ...stale.map(([r]) => r), ...weak]).size,
      sentence: 'Of ' + plural(admins.length, 'Global Administrator') + ', ' + joined(parts) + '.',
      chain, who, whoLabel: 'Global Administrators', clear: 'No sync, sign-in or MFA method issue found',
      fix: 'Keep Global Administrator on cloud-only accounts used for nothing else, sign in to them with a passkey or security key, make the role eligible through PIM, and remove it from accounts nobody uses.',
      certainty: 'Proven', note: admins.some(spare) ? 'Emergency access accounts are not counted as unused, because they are for emergencies only.' : '',
    };
  }

  // Exchange Online, by itself or as part of Office 365 or of every app.
  const mailApps = ['all', 'office365', '00000002-0000-0ff1-ce00-000000000000'];
  // A block that also needs a place, a risk level, a device type or another condition leaves older sign-in open the rest of the time.
  const blocksMail = d => has(d.controls, 'block') && ![d.locations, d.excludeLocations, d.signInRisk, d.userRisk, d.platforms, d.excludePlatforms].some(l => l?.length) &&
    !Object.keys(d.restrictions || {}).length && mailApps.some(app => has(d.includeApps, app)) && !mailApps.some(app => has(d.excludeApps, app));
  function legacyMail(f) {
    const general = f.enabled.filter(({detail:d}) => blocksMail(d));
    const members = new Map((f.audience.rows || []).filter(r => /^user$/i.test(r.RecordType)).map(r => [lower(r.ObjectId), r]));
    const users = new Map((f.users.rows || []).map(r => [lower(r.ObjectId), r]));
    const reg = new Map((f.mfa.rows || []).map(r => [lower(r.UserPrincipalName), r]));
    const exempt = new Map(), blocks = [];
    // An account is exempt only when no other policy blocks the same kind of client for it.
    for (const client of legacyClients) {
      const covering = general.filter(({detail:d}) => has(d.clients, client.toLowerCase()) || has(d.clients, 'all'));
      for (const policy of covering.filter(({detail:d}) => has(d.clients, client.toLowerCase()))) {
        const a = policy.detail.assignments || {};
        const named = (a.excludeUsers || []).map(id => members.get(lower(id)) || {ObjectId:id});
        for (const account of new Set([...members.values(), ...named])) {
          const id = lower(account.ObjectId);
          if (!included(a, account) && !named.includes(account) || !excluded(a, account)) continue;
          if (covering.some(({detail:d}) => included(d.assignments || {}, account) && !excluded(d.assignments || {}, account))) continue;
          const row = users.get(id);
          const label = (policy.detail.labels || []).find(l => lower(l.id) === id)?.name;
          // A guest has no mailbox here to sign in to.
          if (row ? !yes(row.AccountEnabled) || /^guest$/i.test(row.UserType) : f.users.rows || !label) continue;
          exempt.set(id, row || {DisplayName: label, UserPrincipalName: label});
          if (!blocks.includes(policy)) blocks.push(policy);
        }
      }
    }
    if (!exempt.size) return null;
    const rows = [...exempt.values()];
    const bare = rows.filter(r => /^false$/i.test(reg.get(lower(r.UserPrincipalName))?.IsMfaRegistered || ''));
    const smtp = f.check('EXO-AUTH-002');
    const chain = [fact((blocks.length === 1 ? 'The policy that blocks older sign-in methods excludes ' : 'The policies that block older sign-in methods exclude ') + plural(rows.length, 'enabled account') + ': ' +
      blocks.map(b => b.name).join(', ') + '.', f.check('CA-LEGACYAUTH-001'), f.policies.src)];
    if (f.mfa.rows && bare.length) chain.push(fact((rows.length === 1 ? 'This account has' : bare.length + ' of them ' + (bare.length === 1 ? 'has' : 'have')) + ' no MFA method registered.', null, f.mfa.src,
      inventory('users', bare.filter(r => r.$ordinal), 'Exempt accounts with no MFA method registered')));
    if (smtp?.status === 'Fail') chain.push(fact('SMTP sign-in with a password is switched on for the whole organization.', smtp));
    return {
      id: 'legacy-mail', area: 'signin', level: bare.length ? 'high' : 'medium', count: rows.length,
      sentence: plural(rows.length, 'account is', 'accounts are') + ' exempt from the block on older mail sign-in' +
        (bare.length && rows.length === 1 ? ' and has no MFA.' : bare.length ? ', and ' + (bare.length === rows.length ? 'none' : 'only ' + (rows.length - bare.length)) + ' of them ' +
          (rows.length - bare.length === 1 ? 'has' : 'have') + ' MFA.' : '.'),
      chain, whoLabel: 'Exempt accounts', clear: 'Can use older sign-in methods', who: rows.map(r => entry(person(r),
        [bare.includes(r) && 'No MFA method registered'], 'users', r.$ordinal && r)),
      fix: 'Move the devices and apps that send mail to modern authentication or a mail relay connector, remove the exclusions, then turn off SMTP sign-in for the organization.',
      certainty: f.users.rows && f.mfa.rows ? 'Proven' : 'Likely',
      note: f.users.rows ? '' : 'The user inventory is not in this run, so disabled accounts cannot be told apart.',
    };
  }

  // What the message trace and the audit log recorded as leaving. A Coverage row
  // says how much of the period was read, so partial data is never called complete.
  const outside = (f, type) => (f.outside.rows || []).filter(r => r.RecordType === type);
  const amount = (row, key) => ReportInventory.num(row[key]) || 0;
  const total = (rows, key) => rows.reduce((n, r) => n + amount(r, key), 0);
  const partial = (f, activity) => outside(f, 'Coverage').some(r => r.Activity === activity && r.State !== 'Complete')
    ? 'Part of this activity could not be read, so there may be more.' : '';
  const on = value => ReportInventory.date(value);
  const newest = rows => [...rows].sort((a, b) => (ReportInventory.time(b.LastSeen) ?? 0) - (ReportInventory.time(a.LastSeen) ?? 0));
  const delivery = row => !row || !['Recorded', 'Partial'].includes(row.State) ? ''
    : amount(row, 'Delivered') ? plural(amount(row, 'Delivered'), 'message') + ' delivered in ' + row.Days + ' days, the last on ' + on(row.LastSeen)
    : row.State === 'Partial' ? '' : amount(row, 'NotDelivered') ? 'Mail blocked or not delivered in the last ' + row.Days + ' days'
    : 'No mail sent there in the last ' + row.Days + ' days';

  // One entry per mailbox or rule. A rule that sends to several addresses is still one rule.
  const byRule = list => {
    const all = new Map();
    for (const item of list) {
      const key = [item.kind, lower(item.account), lower(item.rule)].join('|');
      all.set(key, {...item, ...all.get(key), targets: [...(all.get(key)?.targets || []), item.to]});
    }
    return [...all.values()];
  };
  // What Exchange delivered to all addresses of one rule together.
  const delivered = rows => delivery(rows.length < 2 ? rows[0] : {...rows[0], LastSeen: newest(rows)[0].LastSeen, Delivered: total(rows, 'Delivered'), NotDelivered: total(rows, 'NotDelivered'),
    State: rows.every(r => r?.State === 'Recorded') ? 'Recorded' : 'Partial'});

  // The activity report lists each address it traced. The compromise check keeps the counts of the other rules in its finding.
  const mailFact = (f, text, rows, title, finding) => rows.every(r => r.$ordinal) ? fact(text, null, f.outside.src, inventory('outside', rows, title)) : fact(text, finding);

  // Business mail that goes to a consumer mail service has its own exposure, so it is left out here.
  function forwards(f) {
    const {address, domain} = ReportReach;
    const all = ReportReach.forwards(f.model);
    const {traced} = all;
    // The mailbox inventory is optional. Without it, the activity report still
    // names each address that a mailbox forward sends to now.
    const boxes = f.mailboxes.rows ? all.list.filter(i => i.box && !all.isPersonal(i.to))
      .map(i => ({to: i.to, name: i.box.DisplayName || i.box.PrimarySmtpAddress, tab: 'mailboxes', row: i.box}))
      : [...traced].filter(([to, r]) => /Mailbox forwarding, on now/.test(r.Item) && !all.isPersonal(to)).map(([to, r]) => ({to, name: to, from: r.Account, tab: 'outside', row: r}));
    // The compromise checks read every current inbox rule. The mailbox forwards come first: they send everything.
    const rules = byRule(all.list.filter(i => i.kind === 'rule' && !all.isPersonal(i.to)));
    if (!boxes.length && !rules.length) return null;
    const listed = !!f.mailboxes.rows, many = listed && boxes.length > 1;
    const targets = [...new Set([...boxes.map(b => b.to), ...rules.flatMap(r => r.targets)])];
    const domains = [...new Set(targets.map(domain))].sort();
    const mail = targets.map(to => traced.get(to));
    const known = mail.filter(Boolean);
    const sent = total(known, 'Delivered');
    // Only a full trace of every address can show that nothing left.
    const quiet = !sent && mail.every(r => r?.State === 'Recorded');
    const allowed = f.check('EXO-FORWARD-001');
    const chain = [];
    if (boxes.length) chain.push(fact(listed ? plural(boxes.length, 'mailbox forwards', 'mailboxes forward') + ' all mail to an outside address.'
      : 'Mailbox forwarding sends mail to ' + plural(boxes.length, 'outside address', 'outside addresses') + '.', null, listed ? f.mailboxes.src : f.outside.src,
    inventory(listed ? 'mailboxes' : 'outside', boxes.map(b => b.row), listed ? 'Mailboxes that forward outside the organization' : 'Outside addresses that mailboxes forward to')));
    if (rules.length) chain.push(fact(plural(rules.length, 'inbox rule sends', 'inbox rules send') + ' matching mail to an outside address.', rules[0].finding));
    chain.push(fact('The mail goes to ' + plural(domains.length, 'outside domain') + ': ' + domains.join(', ') + '.'));
    if (sent || quiet) chain.push(mailFact(f, sent ? 'Exchange delivered ' + plural(sent, 'message') + ' to ' + (mail.length === 1 ? 'this address' : 'these addresses') +
      ' in the last ' + known[0].Days + ' days, including any that people sent there by hand.'
      : 'Exchange delivered no mail to ' + (mail.length === 1 ? 'this address' : 'these addresses') + ' in the last ' + known[0].Days + ' days.', known, 'Mail sent to the outside addresses that mailboxes and rules forward to', rules[0]?.finding));
    if (allowed?.status === 'Fail') chain.push(fact('Automatic forwarding to outside addresses is allowed by policy, so a new forward raises no block.', allowed));
    // The log names the mailbox its own way, so a date is shown only when one mailbox uses the address.
    const setFor = b => boxes.filter(o => o.to === b.to).length === 1 &&
      newest(outside(f, 'ForwardChange')).find(r => address(r.OutsideParty) === b.to && /^Mailbox forwarding/.test(r.Item));
    const never = quiet ? ', but no mail was delivered there in the last ' + known[0].Days + ' days.' : '.';
    const ruled = plural(rules.length, 'inbox rule');
    const sentBy = r => r.targets.map(to => traced.get(to)).filter(Boolean);
    return {
      id: 'forwards', area: 'email', level: quiet ? 'medium' : 'high', count: boxes.length + rules.length,
      sentence: (!boxes.length ? ruled + (rules.length === 1 ? (quiet ? ' is set to send' : ' sends') : (quiet ? ' are set to send' : ' send')) + ' mail outside the organization'
        : rules.length ? (listed ? plural(boxes.length, 'mailbox', 'mailboxes') : 'Mailbox forwarding') + ' and ' + ruled + (quiet ? ' are set to send' : ' send') + ' mail outside the organization'
        : (listed ? plural(boxes.length, 'mailbox', 'mailboxes') : 'Mailbox forwarding') +
          (quiet ? (many ? ' are' : ' is') + ' set to send' : many ? ' send' : ' sends') + ' a copy of all mail outside the organization') + never,
      chain, whoLabel: !rules.length ? listed ? 'Mailboxes' : 'Outside addresses' : boxes.length ? 'Mailboxes and rules' : 'Inbox rules', who: [...boxes.map(b => {
        const change = setFor(b);
        return entry(b.name, [listed ? 'Forwards to ' + domain(b.to) : b.from && 'From ' + b.from, delivery(traced.get(b.to)),
          change && 'Set on ' + on(change.FirstSeen) + ' by ' + change.Account], b.tab, b.row);
      }), ...rules.map(r => entry("Rule '" + r.rule + "'", ['In the mailbox of ' + r.account, 'Sends to ' + r.targets.join(', '), delivered(sentBy(r))], 'outside', sentBy(r)))],
      fix: 'Confirm each forward with its owner. Replace the ones still needed with a shared mailbox or connector, then block automatic forwarding to outside addresses.',
      certainty: f.tenant.rows || !listed ? 'Proven' : 'Likely',
      note: [f.tenant.rows || !listed ? '' : 'The tenant domain list is not in this run, so outside domains are inferred from mailbox addresses.',
        all.rulesRead ? '' : 'Current inbox rules are not in this run. The Compromise section reads them.'].filter(Boolean).join(' '),
    };
  }

  // A personal account is outside the organization's retention, access and breach controls,
  // whoever set up the forward and why.
  function personalMail(f) {
    const {address} = ReportReach;
    const all = ReportReach.forwards(f.model);
    const {traced} = all;
    const now = byRule(all.list.filter(i => all.isPersonal(i.to)));
    const sentBy = r => r.targets.map(to => traced.get(to)).filter(Boolean);
    // A change in the audit log counts when no collector saw the same forward switched on.
    const past = newest(outside(f, 'ForwardChange')).filter(r => all.isPersonal(r.OutsideParty) && !now.some(i => i.targets.includes(address(r.OutsideParty))));
    if (!now.length && !past.length) return null;
    const what = i => i.kind === 'rule' ? "Inbox rule '" + i.rule + "'" : i.kind === 'flow' ? "Mail flow rule '" + i.rule + "'" : 'Mailbox forwarding';
    const mail = [...new Set([...now.flatMap(i => i.targets), ...past.map(r => address(r.OutsideParty))])].map(to => traced.get(to)).filter(Boolean);
    const sent = total(mail, 'Delivered');
    const check = f.check('EXO-PERSONALMAIL-001');
    const rules = now.filter(i => i.kind === 'rule');
    const chain = [];
    if (now.length > rules.length) chain.push(fact(plural(now.length - rules.length, 'mailbox or mail flow rule forwards', 'mailboxes and mail flow rules forward') +
      ' mail to a personal mail service.', check?.status === 'Fail' ? check : null, f.mailboxes.src));
    if (rules.length) chain.push(fact(plural(rules.length, 'inbox rule does', 'inbox rules do') + ' the same for matching mail.', rules[0].finding));
    if (past.length) chain.push(fact('The audit log records ' + plural(past.length, 'other change') + ' that set up such a forward. It may have been removed since.', null, f.outside.src,
      inventory('outside', past, 'Forwarding set to a personal mail service')));
    if (sent) chain.push(mailFact(f, 'Exchange delivered ' + plural(sent, 'message') + ' to ' + (mail.length === 1 ? 'this address' : 'these addresses') + ' in the last ' +
      mail[0].Days + ' days, including any that people sent there by hand.', mail, 'Mail sent to personal mail services', rules[0]?.finding));
    const n = now.length || past.length;
    return {
      id: 'personal-mail', area: 'email', level: now.length || sent ? 'high' : 'medium', count: now.length + past.length,
      sentence: now.length ? plural(n, 'forward or rule sends', 'forwards and rules send') + ' business mail to personal mail accounts.'
        : 'A forward to a personal mail account was set ' + (n === 1 ? 'once' : n + ' times') + ' in the last ' + past[0].Days + ' days.',
      chain, whoLabel: 'Forwards and rules', clear: '', who: [
        ...now.map(i => entry(i.box?.DisplayName || i.account || i.rule, [what(i), 'Sends to ' + i.targets.join(', '), delivered(sentBy(i))],
          i.box ? 'mailboxes' : 'outside', i.box || sentBy(i))),
        ...past.map(r => entry(r.Account, [r.Item, 'To ' + r.OutsideParty, 'Set on ' + on(r.FirstSeen), delivery(traced.get(address(r.OutsideParty)))], 'outside', r))],
      fix: 'Ask each owner why the forward exists and remove it. Offer Outlook on their phone or on the web instead, then block automatic forwarding to outside addresses.',
      certainty: 'Proven',
      note: all.rulesRead ? '' : 'Current inbox rules are not in this run. The Compromise section reads them.',
    };
  }

  // Forwarding that somebody set, by inbox rule, mailbox or mail flow rule.
  // Mailbox forwards that are still on belong to the exposure above.
  function forwardChanges(f) {
    const traced = new Map(outside(f, 'Forward').map(r => [lower(r.OutsideParty), r]));
    const current = r => /^Mailbox forwarding/.test(r.Item) && /Mailbox forwarding, on now/.test(traced.get(lower(r.OutsideParty))?.Item || '');
    // An inbox rule that is still there, or a personal address, is named by its own exposure.
    const all = ReportReach.forwards(f.model);
    const ruled = new Set(all.list.filter(i => i.kind === 'rule').map(i => i.to));
    const rows = newest(outside(f, 'ForwardChange')).filter(r => !current(r) && !all.isPersonal(r.OutsideParty) &&
      !(/^Inbox rule/.test(r.Item) && ruled.has(ReportReach.address(r.OutsideParty))));
    if (!rows.length) return null;
    const parties = [...new Set(rows.map(r => lower(r.OutsideParty)))];
    const mail = parties.map(p => traced.get(p)).filter(Boolean);
    const sent = total(mail, 'Delivered');
    const chain = [fact('The audit log records ' + plural(rows.length, 'change') + ' that sent mail to ' + plural(parties.length, 'outside address', 'outside addresses') + '.',
      null, f.outside.src, inventory('outside', rows, 'Forwarding set to an outside address'))];
    if (sent) chain.push(fact('Exchange delivered ' + plural(sent, 'message') + ' to ' + (parties.length === 1 ? 'this address' : 'these addresses') + ' in the last ' +
      mail[0].Days + ' days, including any that people sent there by hand.', null, f.outside.src, inventory('outside', mail, 'Mail sent to these outside addresses')));
    return {
      id: 'forward-changes', area: 'email', level: sent ? 'high' : 'medium', count: rows.length,
      sentence: 'Rules or settings that forward mail outside the organization were set ' + (rows.length === 1 ? 'once' : rows.length + ' times') + ' in the last ' + rows[0].Days + ' days.',
      chain, whoLabel: 'Changes', clear: '', who: rows.map(r => entry(r.OutsideParty, ['Set on ' + on(r.FirstSeen) + ' by ' + r.Account, r.Item,
        delivery(traced.get(lower(r.OutsideParty)))], 'outside', r)),
      fix: 'Ask each account owner whether they set the forward. If they did not, treat the account as compromised: remove the rule, reset the password and revoke its sessions.',
      certainty: 'Proven',
      note: ['The log shows that the forward was set, not whether it is still there.', partial(f, 'Outside forwarding set')].filter(Boolean).join(' '),
    };
  }

  function anonymousUse(f) {
    const rows = newest(outside(f, 'FileAccess').filter(r => r.OutsideParty === 'Anyone with the link'));
    if (!rows.length) return null;
    const opened = total(rows, 'Opened'), downloaded = total(rows, 'Downloaded');
    const name = path => {
      const last = ReportAssessment.text(path).split('?')[0].split('/').filter(Boolean).pop() || 'Unnamed item';
      try { return decodeURIComponent(last); } catch { return last; }
    };
    const chain = [fact('The audit log records ' + plural(opened, 'link opening') + ' and ' + plural(downloaded, 'download') + ' without a sign-in.', null, f.outside.src,
      inventory('outside', rows, 'Files used through links that work for anyone'))];
    const allowed = f.check('SPO-SHARING-001');
    if (allowed?.status === 'Fail') chain.push(fact('SharePoint sharing settings allow links that work for anyone.', allowed));
    return {
      id: 'anonymous-use', area: 'external', level: 'medium', count: rows.length,
      sentence: plural(rows.length, 'item was', 'items were') + ' opened or downloaded in the last ' + rows[0].Days + ' days through links that work for anyone.',
      chain, whoLabel: 'Files and folders', clear: '', who: rows.map(r => entry(name(r.Item), [amount(r, 'Opened') && 'Opened ' + plural(amount(r, 'Opened'), 'time'),
        amount(r, 'Downloaded') && 'Downloaded ' + plural(amount(r, 'Downloaded'), 'time'), 'Last used ' + on(r.LastSeen), r.Account && 'Link made by ' + r.Account], 'outside', r)),
      fix: 'Remove the links that are no longer needed. Share with named people instead, and set links for anyone to expire.',
      certainty: 'Proven', note: partial(f, 'Files opened or downloaded by outsiders'),
    };
  }

  function exports(f) {
    const rows = newest(outside(f, 'Export'));
    if (!rows.length) return null;
    const people = [...new Set(rows.map(r => r.Account).filter(Boolean))];
    return {
      id: 'ediscovery-exports', area: 'external', level: 'medium', count: rows.length,
      sentence: plural(rows.length, 'eDiscovery export was', 'eDiscovery exports were') + ' started in the last ' + rows[0].Days + ' days.',
      chain: [fact('The audit log records ' + plural(rows.length, 'export') + ' by ' + plural(people.length, 'account') + '.', null, f.outside.src,
        inventory('outside', rows, 'eDiscovery exports'))],
      whoLabel: 'Exports', clear: '', who: rows.map(r => entry(r.Item || 'Unnamed export', ['Started on ' + on(r.FirstSeen) + ' by ' + r.Account], 'outside', r)),
      fix: 'Match each export to a legal or investigation request. Remove eDiscovery roles from accounts that do not need them.',
      certainty: 'Proven',
      note: ['One export can hold whole mailboxes and sites. The log does not show where the files went.', partial(f, 'eDiscovery export started')].filter(Boolean).join(' '),
    };
  }

  // Outside apps with standing access to everyone's mail, chats or files that are in use.
  function readerApps(f) {
    const found = f.check('ENTRA-ENTAPP-011');
    const saved = json(found?.evidence?.raw);
    const list = [].concat(saved?.DataReaders || []).filter(a => a && !a.IsAssessmentApp);
    const days = 30;
    const active = list.map(a => [a, ReportInventory.time(a.LastSignIn)]).filter(([, t]) => t != null && f.asOf - t <= days * ReportInventory.day)
      .sort((a, b) => b[1] - a[1]);
    if (!active.length) return null;
    return {
      id: 'reader-apps', area: 'apps', level: 'medium', count: active.length,
      sentence: plural(active.length, 'outside app') + ' that can read everyone’s mail, chats or files signed in during the last ' + days + ' days.',
      chain: [fact(plural(list.length, 'app') + ' from other organizations ' + (list.length === 1 ? 'has' : 'have') + ' permission to read everyone’s mail, chats or files.', found),
        fact(active.length + ' of them ' + (active.length === 1 ? 'has' : 'have') + ' signed in during the last ' + days + ' days.', found)],
      whoLabel: 'Apps', clear: '', who: active.map(([a]) => entry(a.Name || a.AppId, [...ReportPermissions.list(a.Permissions).map(p => 'Can ' + (p.effect ? ReportPermissions.say(p) : 'use ' + p.name)), 'Last sign-in ' + on(a.LastSignIn)], 'outside', null)),
      fix: 'Confirm that each vendor is still in use and needs access to everything. Limit the app to the mailboxes or sites it serves, or remove it.',
      certainty: 'Likely',
      note: 'This shows access and activity, not what an app read. Permissions on the older Exchange and SharePoint interfaces are not included.',
    };
  }

  // Outside companies that can change the tenant itself. The Outside access tab joins every way in.
  function outsideAdmins(f) {
    const list = ReportOutside.build(f.model).filter(r => r.$level === 0);
    if (!list.length) return null;
    const top = r => r.paths.filter(p => p.level === 0);
    const old = r => top(r).some(p => /^Legacy delegated admin/.test(p.detail));
    const quiet = list.filter(r => r.$quiet), legacy = list.filter(old), guess = list.filter(r => r.$guess), eligible = list.filter(r => r.$eligible);
    const one = l => l.length === 1;
    const some = l => one(list) ? 'It ' : l.length + ' of them ';
    const show = (l, title) => ({tab: 'outside-access', ordinals: l.map(r => r.$ordinal), title});
    const src = f.users.src || f.roles.src;
    const could = list.filter(r => r.$could);
    const act = !could.length ? ' can administer the tenant' : could.length === list.length ? ' could take control of the tenant' : ' can administer the tenant or could take control of it';
    const chain = [fact(plural(list.length, 'outside party', 'outside parties') + act + ' through roles, partner groups or apps.', null, src, show(list, 'Outside parties that can administer the tenant'))];
    if (could.length) chain.push(fact(some(could) + (one(could) ? 'holds' : 'hold') + ' no admin role today, but an app of theirs has a permission that is a known way to take control.', null, src, show(could, 'Outside parties whose apps could take control')));
    if (quiet.length) chain.push(fact(some(quiet) + (one(quiet) ? 'shows' : 'show') + ' no use in the last ' + staleDays + ' days.', null, src, show(quiet, 'Outside administrators with no use in ' + staleDays + ' days')));
    if (legacy.length) chain.push(fact(some(legacy) + (one(legacy) ? 'holds' : 'hold') + ' legacy delegated admin access, which has no end date.', null, src, show(legacy, 'Outside parties with legacy delegated admin access')));
    if (eligible.length) chain.push(fact(some(eligible) + (one(eligible) ? 'has' : 'have') + ' to activate an eligible role first.', null, src, show(eligible, 'Outside parties with only eligible administrator roles')));
    if (guess.length) chain.push(fact(some(guess) + (one(guess) ? 'is' : 'are') + ' listed only because an administrator account carries the name.', null, src, show(guess, 'Outside parties matched by account name')));
    return {
      id: 'outside-admins', area: 'external', level: quiet.length || legacy.length ? 'high' : 'medium', count: list.length,
      sentence: plural(list.length, 'outside party', 'outside parties') + act + (quiet.length ? (one(list) ? ' and' : ', and ' + quiet.length) + (one(quiet) ? ' shows' : ' show') + ' no use in ' + staleDays + ' days.' : '.'),
      chain, whoLabel: 'Outside parties', clear: '', who: [...list].sort((a, b) => (b.$quiet - a.$quiet) || top(b).length - top(a).length)
        .map(r => entry(r.name, [[...new Set(top(r).map(p => p.hint ? 'Account with this name' : p.type))].join(', '), old(r) && 'No end date', r.$could && r.$why.replace(/\.$/, ''), r.$eligible && 'Has to activate a role first', r.$quiet && 'No use in ' + staleDays + ' days'], 'outside-access', r)),
      fix: 'Confirm which of these companies still work for you. Mark the others Former under Inventory, Outside access to get a removal list, and give current partners only the roles they need for a fixed time.',
      certainty: guess.length === list.length ? 'Likely' : 'Proven',
      note: [guess.length && 'A name match is a hint, not proof.', !f.users.rows && 'The user inventory is not in this run, so guests are missing.'].filter(Boolean).join(' '),
    };
  }

  // Mailing lists that take mail from anyone. Spoofed mail makes the same list easier to abuse.
  function openLists(f) {
    const check = f.check('EXO-GROUPSENDER-001');
    const saved = ReportReach.json(check?.evidence?.raw);
    const broad = new Set([].concat(saved?.Broad || []).map(lower));
    const lists = [].concat(saved?.OpenLists || []).filter(l => l && broad.has(lower(l.Address)));
    if (check?.status !== 'Fail' || !lists.length) return null;
    const weak = [['DNS-SPF-001', 'SPF'], ['DNS-DMARC-001', 'DMARC']].map(([id, name]) => [f.check(id), name]).filter(([row]) => row?.status === 'Fail');
    const groups = new Map((f.groups.rows || []).map(g => [lower(g.PrimarySmtpAddress), g]));
    const size = l => ReportInventory.num(l.Members);
    const biggest = Math.max(...lists.map(l => size(l) || 0));
    return {
      id: 'open-lists', area: 'email', level: weak.length ? 'high' : 'medium', count: lists.length,
      sentence: 'Anyone outside the organization can write to ' + plural(lists.length, 'large or all-staff mailing list') + '.',
      chain: [fact(plural(lists.length, 'list accepts', 'lists accept') + ' mail from outside senders without approval' +
        (biggest ? '. The largest reaches ' + plural(biggest, 'person', 'people') + '.' : '.'), check),
      ...weak.map(([row, name]) => fact('The ' + name + ' check fails, so outsiders can more easily send mail that looks like yours.', row))],
      whoLabel: 'Mailing lists', clear: '', who: lists.map(l => entry(l.Name || l.Address, [size(l) != null && plural(size(l), 'member'),
        l.Use === 'Everyone' ? 'Named like an all-staff list' : l.Use === 'Finance' && 'Named like a finance list'], 'groups', groups.get(lower(l.Address)))),
      fix: 'Let these lists accept mail only from inside the organization. Keep a list open only when customers or vendors write to it, and hold those messages for approval.',
      certainty: 'Proven', note: '',
    };
  }

  const activity = (f, row) => {
    const last = ReportInventory.time(row.LastActivityDateTime) ?? ReportInventory.time(row.LastSignInDateTime);
    const age = ReportInventory.time(row.CreatedDateTime);
    const days = t => Math.floor((f.asOf - t) / ReportInventory.day);
    if (/^unavailable$/i.test(row.SignInDataStatus)) return null;
    // A new account has had no time to sign in yet.
    return last != null ? days(last) : age != null && days(age) <= 30 ? null : Infinity;
  };

  // Accounts that open or send from other people's mailboxes and deserve a second look.
  const manyMailboxes = 5;
  function mailboxAccess(f) {
    const all = ReportReach.delegates(f.model);
    if (!all?.length) return null;
    const roleOf = ReportReach.roles(f.model), system = ReportInventory.systemAccounts(f.model);
    const reg = new Map((f.mfa.rows || []).map(r => [lower(r.UserPrincipalName), r]));
    const found = all.map(d => {
      const user = d.kind === 'user' ? d.principal : null;
      const enabled = user && yes(user.AccountEnabled);
      // Send on behalf shows the reader who really sent the message, so it raises no question by itself.
      const strong = d.opens.size > 0 || d.sendAs;
      const idle = enabled ? activity(f, user) : null;
      return {d, user, many: d.opens.size >= manyMailboxes, deleted: d.kind === 'deleted',
        admin: strong && user && roleOf(user).admin, bare: strong && enabled && !system(user.UserPrincipalName) && /^false$/i.test(reg.get(lower(user.UserPrincipalName))?.IsMfaRegistered || ''),
        unused: strong && user && (!enabled ? 'Disabled account' : idle === Infinity && 'Never signed in'),
        service: strong && enabled && /^member$/i.test(user.UserType) && ReportInventory.num(user.LicenseCount) === 0};
    });
    const flagged = found.filter(x => x.many || x.deleted || x.admin || x.bare || x.unused || x.service);
    if (!flagged.length) return null;
    const group = key => flagged.filter(x => x[key]);
    const grants = list => inventory('mailbox-access', list.flatMap(x => x.d.rows), '');
    const people = (list, title) => inventory('users', list.map(x => x.user), title);
    const step = (key, text, title, records) => {
      const list = group(key);
      return list.length ? [fact(text(list), null, records ? f.access.src : f.users.src, {...(records ? grants(list) : people(list)), title})] : [];
    };
    const n = list => list.length, one = list => n(list) === 1;
    const chain = [fact(plural(found.length, 'account or group has', 'accounts and groups have') + ' direct access to someone else’s mailbox.', null, f.access.src,
      {...grants(found), title: 'Direct access to other people’s mailboxes'}),
    ...step('many', l => n(l) + (one(l) ? ' opens ' : ' open ') + manyMailboxes + ' or more mailboxes.', 'Access of accounts that open ' + manyMailboxes + ' or more mailboxes', true),
    ...step('bare', l => n(l) + (one(l) ? ' has' : ' have') + ' no MFA method registered, so a stolen password also opens those mailboxes.', 'Mailbox delegates with no MFA method registered'),
    ...step('admin', l => n(l) + (one(l) ? ' holds' : ' hold') + ' an administrator role.', 'Administrators who can open or send from other mailboxes'),
    ...step('unused', l => n(l) + (one(l) ? ' is' : ' are') + ' disabled or ' + (one(l) ? 'has' : 'have') + ' never signed in.', 'Unused accounts with access to other mailboxes'),
    ...step('service', l => n(l) + (one(l) ? ' has' : ' have') + ' no license, which often means a service account.', 'Unlicensed accounts with access to other mailboxes'),
    ...step('deleted', l => n(l) + ' no longer ' + (one(l) ? 'exists' : 'exist') + ', but the access was never removed.', 'Access left behind by deleted accounts', true)];
    const parts = [['many', l => n(l) + ' can open ' + manyMailboxes + ' or more'], ['bare', l => n(l) + (one(l) ? ' has' : ' have') + ' no MFA method'],
      ['admin', l => n(l) + (one(l) ? ' is an administrator' : ' are administrators')], ['unused', l => n(l) + (one(l) ? ' is' : ' are') + ' unused'],
      ['deleted', l => n(l) + ' no longer ' + (one(l) ? 'exists' : 'exist')]].map(([key, text]) => [group(key), text]).filter(([l]) => n(l)).map(([l, text]) => text(l));
    if (!parts.length) parts.push(n(group('service')) + (one(group('service')) ? ' has' : ' have') + ' no license');
    const rank = x => [x.bare, x.many, x.admin, x.unused, x.deleted, x.service].findIndex(Boolean);
    return {
      id: 'mailbox-access', area: 'email', level: group('bare').length ? 'high' : 'medium', count: flagged.length,
      sentence: 'Of ' + plural(found.length, 'account') + ' with access to other people’s mailboxes, ' + joined(parts.slice(0, 3)) + '.',
      chain, whoLabel: 'Delegates', clear: '', who: [...flagged].sort((a, b) => rank(a) - rank(b) || b.d.opens.size - a.d.opens.size).map(x => entry(x.deleted ? 'Deleted account' : x.d.name,
        [x.d.opens.size ? 'Opens ' + plural(x.d.opens.size, 'mailbox', 'mailboxes') : x.d.sends.size && 'Sends from ' + plural(x.d.sends.size, 'mailbox', 'mailboxes'), x.d.kind === 'group' && 'Group',
          x.bare && 'No MFA method registered', x.admin, x.unused, x.service && 'No license', x.deleted && x.d.name], x.user ? 'users' : 'mailbox-access', x.user || x.d.rows[0])),
      fix: 'Remove access that nobody needs, starting with deleted and unused accounts. Give administrators and service accounts only the mailboxes they work with, and require MFA for every delegate.',
      certainty: f.users.rows && f.mfa.rows ? 'Proven' : 'Likely',
      note: [!f.users.rows && 'The user inventory is not in this run, so accounts could not be looked up.', !f.mfa.rows && 'MFA registration is not in this run.',
        'Only access to user mailboxes is read, not to shared mailboxes.'].filter(Boolean).join(' '),
    };
  }

  // The person a device is assigned to decides which policies and apps it gets.
  function deviceUsers(f) {
    if (!f.devices.rows?.length || !f.users.rows) return null;
    const users = new Map(f.users.rows.map(r => [lower(r.UserPrincipalName), r]));
    const roleOf = ReportReach.roles(f.model);
    const found = f.devices.rows.map(d => {
      const user = users.get(lower(d.UserPrincipalName));
      if (!d.UserPrincipalName) return {d, nobody: !d.UserDisplayName};
      if (!user) return {d, gone: true};
      if (!yes(user.AccountEnabled)) return {d, user, off: true};
      const idle = activity(f, user);
      return {d, user, idle: idle > staleDays && idle, admin: roleOf(user).admin, unlicensed: ReportInventory.num(user.LicenseCount) === 0};
    });
    const reasons = [['admin', 'to an administrator account', x => 'Administrator: ' + x.admin], ['off', 'to a disabled account', () => 'Disabled account'],
      ['gone', 'to an account that no longer exists', () => 'Account no longer exists'],
      ['idle', 'to an account with no sign-in in ' + staleDays + ' days', x => x.idle === Infinity ? 'Never signed in' : 'Last sign-in ' + x.idle + ' days ago'],
      ['unlicensed', 'to an account with no license', () => 'No license'], ['nobody', 'to nobody', () => 'No user recorded']];
    const flagged = found.filter(x => reasons.some(([key]) => x[key]));
    if (!flagged.length) return null;
    const parts = reasons.map(([key, text]) => [found.filter(x => x[key]), text]).filter(([list]) => list.length);
    const serious = flagged.some(x => x.admin || x.off || x.gone || x.idle);
    return {
      id: 'device-users', area: 'devices', level: serious ? 'medium' : 'low', count: flagged.length,
      sentence: flagged.length + ' of ' + plural(found.length, 'managed device') + (flagged.length === 1 ? ' is' : ' are') + ' assigned to an account that needs a second look, or to nobody.',
      chain: parts.map(([list, text]) => fact(plural(list.length, 'device is', 'devices are') + ' assigned ' + text + '.', null, f.devices.src,
        inventory('devices', list.map(x => x.d), 'Devices assigned ' + text))),
      whoLabel: 'Devices', clear: '', who: reasons.flatMap(([key]) => flagged.filter(x => reasons.find(([k]) => x[k])[0] === key))
        .map(x => entry(x.d.DeviceName || 'Unnamed device', [x.d.UserDisplayName || x.d.UserPrincipalName, ...reasons.filter(([key]) => x[key]).map(([, , text]) => text(x))], 'devices', x.d)),
      fix: 'Retire devices that nobody uses and reassign the others to the person who has them. Administrators should use a separate everyday account on their own device.',
      certainty: f.roles.rows ? 'Proven' : 'Likely',
      note: [!f.roles.rows && 'Admin roles are not in this run, so administrator accounts cannot be told apart.',
        parts.some(([, text]) => text === 'to nobody') && 'Shared and kiosk devices often have no user by design.'].filter(Boolean).join(' '),
    };
  }

  function compliance(f) {
    const required = f.check('CA-DEVICE-001');
    if (!f.devices.rows?.length || required?.status !== 'Fail') return null;
    const failing = f.devices.rows.filter(d => /^noncompliant$/i.test(d.ComplianceState));
    if (failing.length * 2 < f.devices.rows.length) return null;
    return {
      id: 'compliance', area: 'devices', level: 'medium', count: failing.length,
      sentence: failing.length + ' of ' + plural(f.devices.rows.length, 'managed device') +
        (failing.length === 1 ? ' is' : ' are') + ' not compliant, and no sign-in policy depends on compliance.',
      chain: [fact(failing.length + ' of ' + f.devices.rows.length + ' devices report as not compliant.', null, f.devices.src,
        inventory('devices', failing, 'Devices that are not compliant')),
        fact('No Conditional Access policy requires a compliant device.', required)],
      who: failing.filter(d => d.DeviceName).map(d => entry(d.DeviceName, [d.UserDisplayName && 'Used by ' + d.UserDisplayName], 'devices', d)), whoLabel: 'Devices', clear: 'No user recorded',
      fix: 'Correct the compliance policy until healthy devices pass. Then require a compliant device at sign-in, starting in report-only mode.',
      certainty: 'Proven', note: '',
    };
  }

  const rules = [passwordOnly, administrators, legacyMail, personalMail, forwards, forwardChanges, mailboxAccess, openLists, outsideAdmins, anonymousUse, exports, readerApps, compliance, deviceUsers];
  function build(model) {
    if (!ReportAssessment.sources(model).length) return [];
    const f = facts(model);
    return rules.map(rule => rule(f)).filter(Boolean)
      .sort((a, b) => levels.indexOf(a.level) - levels.indexOf(b.level) || b.count - a.count);
  }
  return {build, facts, policyCovered};
})();

// One labelled part of an expanded priority, with its label beside the content.
function BriefSection({title, note, children}) {
  return <section className="brief-section">
    <div><h3>{title}</h3>{note && <small>{note}</small>}</div>
    <div>{children}</div>
  </section>;
}

// One exposure inside the priority it belongs to: who is affected and the facts behind it.
function BriefExposure({item, named, openFinding, navigate}) {
  const shown = 8;
  const [opened, setAll] = useState(false);
  const printing = usePrinting();
  const all = opened || printing;
  const {who, clear} = item;
  const view = ({tab, ...focus}) => navigate('inventory', {tab, focus});
  const target = step => step.findingId ? ['Open finding', () => openFinding(step.findingId, 'finding', [step.findingId])]
    : step.records ? ['View ' + (step.records.ordinals.length === 1 ? 'record' : step.records.ordinals.length + ' records'), () => view(step.records)]
    : step.sourceId ? ['View source table', () => navigate('assessment', {tab:'sources', sourceId:step.sourceId})] : null;
  return <div className="brief-exposure">
    {named && <p className="brief-exposure-name"><strong>{item.sentence}</strong> <b data-severity={item.level}>{item.level}</b></p>}
    {who.length > 0 && <BriefSection title={item.whoLabel} note={who.length + ' in total'}>
      <ul className="brief-who">{(all ? who : who.slice(0, shown)).map(({name, reasons, records}, i) => <li key={i}>
        {records ? <button className="shell-link" onClick={() => view(records)}><span className="sr">View record for </span>{name}</button> : <span>{name}</span>}
        {reasons.length ? <span><PermissionText text={reasons.join(' · ')}/></span> : <span className="muted">{clear}</span>}
      </li>)}</ul>
      {who.length > shown && <button className="shell-link" aria-expanded={all} onClick={() => setAll(!opened)}>
        {all ? 'Show fewer' : 'Show ' + (who.length - shown) + ' more'}</button>}
    </BriefSection>}
    <BriefSection title="How we know" note={item.certainty === 'Proven' ? 'Proven by this run' : 'Likely, some data is missing'}>
      <ul className="brief-facts">{item.chain.map((step, i) => {
        const link = target(step);
        return <li key={i}><span>{step.text}</span>
          {link && <button className="shell-link" onClick={link[1]}>{link[0]}<span className="sr">: {step.text}</span> <ShellIcon name="forward" size={14}/></button>}</li>;
      })}</ul>
      {item.note && <p className="muted">{item.note}</p>}
    </BriefSection>
  </div>;
}
