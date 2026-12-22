// An exposure joins facts from several collectors into one statement a reader
// can act on. Each rule needs every fact it names: a missing source lowers the
// certainty or drops the exposure, and never fills a gap with a guess.
// Names appear only in this private report, never in the public brief.
const ReportExposures = (() => {
  const lower = v => ReportAssessment.text(v).trim().toLowerCase();
  const yes = v => /^true$/i.test(ReportAssessment.text(v).trim());
  const split = v => ReportAssessment.text(v).split(/[;,]/).map(s => s.trim().toLowerCase()).filter(Boolean);
  const plural = (n, one, many = one + 's') => n + ' ' + (n === 1 ? one : many);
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
      ['outside', '11d-Outside-Activity.csv'],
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
  const inventory = (tab, rows, title) => ({tab, ordinals: rows.map(r => r.$ordinal), title});
  const person = row => row.DisplayName || row.UserDisplayName || row.UserPrincipalName;
  // One line per account, mailbox or device: its name, why it is listed and its own record.
  const entry = (name, reasons, tab, row) => ({name, reasons: reasons.filter(Boolean), records: row ? inventory(tab, [row], name) : null});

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
      const has = (list, value) => (list || []).some(x => lower(x) === value);
      const grouped = [a.includeGroups, a.includeRoles, a.excludeGroups, a.excludeRoles].some(l => (l || []).length);
      if (grouped && !members) { known = false; continue; }
      if (has(a.includeUsers, 'all') && !members) { known = false; continue; }
      const within = (row, direct, groups, roles) => has(direct, lower(row.ObjectId)) ||
        split(row.GroupIds).some(g => has(groups, g)) || split(row.RoleIds).some(r => has(roles, r));
      for (const row of users) {
        const included = has(a.includeUsers, 'all') || within(row, a.includeUsers, a.includeGroups, a.includeRoles);
        if (included && !within(row, a.excludeUsers, a.excludeGroups, a.excludeRoles)) ids.add(lower(row.ObjectId));
      }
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
    // Directory sync and Exchange health accounts are system accounts nobody signs in to.
    const system = r => /^excluded$/i.test(reg.get(lower(r.UserPrincipalName))?.MfaScope || '') || /^healthmailbox/i.test(r.UserPrincipalName || '');
    const people = enabled.filter(r => !system(r));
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
      enabled.length > people.length ? plural(enabled.length - people.length, 'system account') + ' left out.' : ''].filter(Boolean).join(' '),
    };
  }

  function administrators(f) {
    if (!f.roles.rows) return null;
    const admins = f.roles.rows.filter(r => /^global administrator$/i.test(r.RoleName) && /^user$/i.test(r.MemberType || 'User'));
    if (!admins.length) return null;
    const users = new Map((f.users.rows || []).map(r => [lower(r.UserPrincipalName), r]));
    const idle = r => {
      const row = users.get(lower(r.MemberUPN));
      if (!row || !yes(row.AccountEnabled) || /^unavailable$/i.test(row.SignInDataStatus)) return null;
      const last = ReportInventory.time(row.LastSignInDateTime);
      return last == null ? Infinity : Math.floor((f.asOf - last) / ReportInventory.day);
    };
    const synced = admins.filter(r => yes(r.OnPremisesSyncEnabled));
    const stale = admins.map(r => [r, idle(r)]).filter(([, days]) => days != null && days > staleDays);
    if (!synced.length && !stale.length) return null;
    const pim = f.check('ENTRA-PIM-001');
    const permanent = pim?.status === 'Fail';
    const name = r => r.MemberDisplayName || r.MemberUPN;
    const longest = stale.map(([, d]) => d).sort((a, b) => b - a)[0];
    const parts = [];
    if (synced.length) parts.push(plural(synced.length, 'is', 'are') + ' controlled by on-premises Active Directory');
    if (stale.length) parts.push(plural(stale.length, 'has', 'have') + ' not signed in ' +
      (longest === Infinity ? 'at all' : 'for ' + (stale.length > 1 ? 'more than ' + staleDays : longest) + ' days'));
    const chain = [fact(plural(admins.length, 'user account holds', 'user accounts hold') + ' Global Administrator' +
      (permanent ? ', all permanently.' : '.'), permanent ? pim : null, f.roles.src, inventory('roles', admins, 'Global Administrators'))];
    if (synced.length) chain.push(fact(plural(synced.length, 'is', 'are') + ' synced from on-premises Active Directory. Whoever controls that directory controls ' +
      (synced.length === 1 ? 'this account.' : 'these accounts.'), f.check('ENTRA-CLOUDADMIN-001'), f.roles.src,
      inventory('roles', synced, 'Global Administrators synced from on-premises Active Directory')));
    if (stale.length) chain.push(fact(plural(stale.length, 'has', 'have') + ' no interactive sign-in in the ' + staleDays + ' days before this assessment.', null, f.users.src,
      inventory('users', stale.map(([r]) => users.get(lower(r.MemberUPN))), 'Global Administrators with no interactive sign-in in over ' + staleDays + ' days')));
    const unused = new Map(stale);
    const reasons = r => [yes(r.OnPremisesSyncEnabled) && 'Controlled by on-premises Active Directory',
      unused.has(r) && (unused.get(r) === Infinity ? 'No interactive sign-in recorded' : 'Last interactive sign-in ' + unused.get(r) + ' days ago')];
    const who = admins.map(r => {
      const row = users.get(lower(r.MemberUPN));
      return entry(name(r), reasons(r), row ? 'users' : 'roles', row || r);
    }).sort((a, b) => b.reasons.length - a.reasons.length);
    return {
      id: 'administrators', area: 'admin', level: 'critical', count: new Set([...synced, ...stale.map(([r]) => r)]).size,
      sentence: 'Of ' + plural(admins.length, 'Global Administrator') + ', ' + parts.join(' and ') + '.',
      chain, who, whoLabel: 'Global Administrators', clear: 'No sync or sign-in issue found',
      fix: 'Keep Global Administrator on cloud-only accounts used for nothing else, make the role eligible through PIM, and remove it from accounts nobody uses.',
      certainty: 'Proven', note: '',
    };
  }

  function legacyMail(f) {
    const blocks = f.enabled.filter(({detail:d}) => (d.controls || []).includes('block') &&
      (d.clients || []).some(c => legacyClients.includes(c)) && (d.assignments?.excludeUsers || []).length);
    if (!blocks.length) return null;
    const users = new Map((f.users.rows || []).map(r => [lower(r.ObjectId), r]));
    const reg = new Map((f.mfa.rows || []).map(r => [lower(r.UserPrincipalName), r]));
    const exempt = new Map();
    for (const {detail:d} of blocks) for (const id of d.assignments.excludeUsers) {
      const row = users.get(lower(id));
      const label = (d.labels || []).find(l => lower(l.id) === lower(id))?.name;
      if (row ? yes(row.AccountEnabled) : !f.users.rows && label) exempt.set(lower(id), row || {DisplayName: label, UserPrincipalName: label});
    }
    if (!exempt.size) return null;
    const rows = [...exempt.values()];
    const bare = rows.filter(r => /^false$/i.test(reg.get(lower(r.UserPrincipalName))?.IsMfaRegistered || ''));
    const smtp = f.check('EXO-AUTH-002');
    const chain = [fact('The policy that blocks older sign-in methods excludes ' + plural(rows.length, 'enabled account') + ': ' +
      blocks.map(b => b.name).join(', ') + '.', f.check('CA-LEGACYAUTH-001'), f.policies.src)];
    if (f.mfa.rows) chain.push(fact(bare.length + ' of them ' + (bare.length === 1 ? 'has' : 'have') + ' no MFA method registered.', null, f.mfa.src,
      inventory('users', bare.filter(r => r.$ordinal), 'Exempt accounts with no MFA method registered')));
    if (smtp?.status === 'Fail') chain.push(fact('SMTP sign-in with a password is switched on for the whole organization.', smtp));
    return {
      id: 'legacy-mail', area: 'signin', level: bare.length ? 'high' : 'medium', count: rows.length,
      sentence: plural(rows.length, 'account is', 'accounts are') + ' exempt from the block on older mail sign-in' +
        (bare.length ? ', and ' + (bare.length === rows.length ? 'none' : 'only ' + (rows.length - bare.length)) + ' of them ' +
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

  function forwards(f) {
    const address = v => ReportAssessment.text(v).replace(/^smtp:/i, '').trim().toLowerCase();
    const domain = v => address(v).split('@')[1] || '';
    const own = new Set(split(f.tenant.rows?.[0]?.VerifiedDomains));
    // Without the tenant's domain list, the mailboxes' own domains stand in.
    if (!own.size) for (const m of f.mailboxes.rows || []) if (domain(m.PrimarySmtpAddress)) own.add(domain(m.PrimarySmtpAddress));
    const traced = new Map(outside(f, 'Forward').map(r => [address(r.OutsideParty), r]));
    // The mailbox inventory is optional. Without it, the activity report still
    // names each address that a mailbox forward sends to now.
    const boxes = f.mailboxes.rows ? f.mailboxes.rows.filter(m => domain(m.ForwardingSmtpAddress) && !own.has(domain(m.ForwardingSmtpAddress)))
      .map(m => ({to: address(m.ForwardingSmtpAddress), name: m.DisplayName || m.PrimarySmtpAddress, tab: 'mailboxes', row: m}))
      : [...traced].filter(([, r]) => /Mailbox forwarding, on now/.test(r.Item)).map(([to, r]) => ({to, name: to, from: r.Account, tab: 'outside', row: r}));
    if (!boxes.length) return null;
    const listed = !!f.mailboxes.rows, many = listed && boxes.length > 1;
    const domains = [...new Set(boxes.map(b => domain(b.to)))].sort();
    const mail = [...new Set(boxes.map(b => b.to))].map(to => traced.get(to));
    const known = mail.filter(Boolean);
    const sent = total(known, 'Delivered');
    // Only a full trace of every address can show that nothing left.
    const quiet = !sent && mail.every(r => r?.State === 'Recorded');
    const allowed = f.check('EXO-FORWARD-001');
    const chain = [fact(listed ? plural(boxes.length, 'mailbox forwards', 'mailboxes forward') + ' all mail to an outside address.'
      : 'Mailbox forwarding sends mail to ' + plural(boxes.length, 'outside address', 'outside addresses') + '.', null, listed ? f.mailboxes.src : f.outside.src,
    inventory(listed ? 'mailboxes' : 'outside', boxes.map(b => b.row), listed ? 'Mailboxes that forward outside the organization' : 'Outside addresses that mailboxes forward to'))];
    chain.push(fact('The mail goes to ' + plural(domains.length, 'outside domain') + ': ' + domains.join(', ') + '.'));
    if (sent || quiet) chain.push(fact(sent ? 'Exchange delivered ' + plural(sent, 'message') + ' to ' + (mail.length === 1 ? 'this address' : 'these addresses') +
      ' in the last ' + known[0].Days + ' days, including any that people sent there by hand.'
      : 'Exchange delivered no mail to ' + (mail.length === 1 ? 'this address' : 'these addresses') + ' in the last ' + known[0].Days + ' days.', null, f.outside.src,
    inventory('outside', known, 'Mail sent to the outside addresses that mailboxes forward to')));
    if (allowed?.status === 'Fail') chain.push(fact('Automatic forwarding to outside addresses is allowed by policy, so a new forward raises no block.', allowed));
    // The log names the mailbox its own way, so a date is shown only when one mailbox uses the address.
    const setFor = b => boxes.filter(o => o.to === b.to).length === 1 &&
      newest(outside(f, 'ForwardChange')).find(r => address(r.OutsideParty) === b.to && /^Mailbox forwarding/.test(r.Item));
    return {
      id: 'forwards', area: 'email', level: quiet ? 'medium' : 'high', count: boxes.length,
      sentence: (listed ? plural(boxes.length, 'mailbox', 'mailboxes') : 'Mailbox forwarding') +
        (quiet ? (many ? ' are' : ' is') + ' set to send' : many ? ' send' : ' sends') + ' a copy of all mail outside the organization' +
        (quiet ? ', but no mail was delivered there in the last ' + known[0].Days + ' days.' : '.'),
      chain, whoLabel: listed ? 'Mailboxes' : 'Outside addresses', who: boxes.map(b => {
        const change = setFor(b);
        return entry(b.name, [listed ? 'Forwards to ' + domain(b.to) : b.from && 'From ' + b.from, delivery(traced.get(b.to)),
          change && 'Set on ' + on(change.FirstSeen) + ' by ' + change.Account], b.tab, b.row);
      }),
      fix: 'Confirm each forward with its owner. Replace the ones still needed with a shared mailbox or connector, then block automatic forwarding to outside addresses.',
      certainty: f.tenant.rows || !listed ? 'Proven' : 'Likely',
      note: f.tenant.rows || !listed ? '' : 'The tenant domain list is not in this run, so outside domains are inferred from mailbox addresses.',
    };
  }

  // Forwarding that somebody set, by inbox rule, mailbox or mail flow rule.
  // Mailbox forwards that are still on belong to the exposure above.
  function forwardChanges(f) {
    const traced = new Map(outside(f, 'Forward').map(r => [lower(r.OutsideParty), r]));
    const current = r => /^Mailbox forwarding/.test(r.Item) && /Mailbox forwarding, on now/.test(traced.get(lower(r.OutsideParty))?.Item || '');
    const rows = newest(outside(f, 'ForwardChange')).filter(r => !current(r));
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

  // Outside apps with standing access to every mailbox or file that are in use.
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
      sentence: plural(active.length, 'outside app') + ' that can read all mail or files signed in during the last ' + days + ' days.',
      chain: [fact(plural(list.length, 'app') + ' from other organizations ' + (list.length === 1 ? 'has' : 'have') + ' permission to read every mailbox, file or site.', found),
        fact(active.length + ' of them ' + (active.length === 1 ? 'has' : 'have') + ' signed in during the last ' + days + ' days.', found)],
      whoLabel: 'Apps', clear: '', who: active.map(([a]) => entry(a.Name || a.AppId, [[].concat(a.Permissions || []).join(', '), 'Last sign-in ' + on(a.LastSignIn)], 'outside', null)),
      fix: 'Confirm that each vendor is still in use and needs access to everything. Limit the app to the mailboxes or sites it serves, or remove it.',
      certainty: 'Likely',
      note: 'This shows access and activity, not what an app read. Permissions on the older Exchange and SharePoint interfaces are not included.',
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

  const rules = [passwordOnly, administrators, legacyMail, forwards, forwardChanges, anonymousUse, exports, readerApps, compliance];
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
  const [all, setAll] = useState(false);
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
        {reasons.length ? <span>{reasons.join(' · ')}</span> : <span className="muted">{clear}</span>}
      </li>)}</ul>
      {who.length > shown && <button className="shell-link" aria-expanded={all} onClick={() => setAll(!all)}>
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
