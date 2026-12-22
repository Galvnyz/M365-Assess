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
    ].map(([key, file]) => [key, read(file)]));
    const policies = (table.policies.rows || []).filter(p => /^enabled$/i.test(p.State))
      .map(p => ({name: p.DisplayName, detail: json(p.PolicyDetails)})).filter(p => p.detail);
    return {model, ...table, enabled: policies, check: id => byBase.get(id) || null,
      status: id => byBase.get(id)?.status || null, asOf: ReportInventory.asOf(model)};
  }
  const fact = (text, row, src) => ({text, findingId: row?.instanceId || null, sourceId: !row && src ? src.sourceId : null});
  const person = row => row.DisplayName || row.UserDisplayName || row.UserPrincipalName;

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
    chain.push(fact(who.filter(unregistered).length + ' of these accounts have no MFA method registered.', null, f.mfa.src));
    if (admins.length) chain.push(fact(plural(admins.length, 'holds', 'hold') + ' an administrator role.', null, f.roles.src));
    return {
      id: 'password-only', level: admins.length ? 'critical' : 'high', count: who.length,
      sentence: (proven ? '' : 'At least ') + plural(who.length, 'enabled account') + ' can sign in with only a password.',
      chain, who: who.map(person), whoLabel: 'Accounts',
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
      (permanent ? ', all permanently.' : '.'), permanent ? pim : null, f.roles.src)];
    if (synced.length) chain.push(fact('Synced: ' + synced.map(name).join(', ') +
      '. Whoever controls on-premises Active Directory controls these accounts.', f.check('ENTRA-CLOUDADMIN-001'), f.roles.src));
    if (stale.length) chain.push(fact('No interactive sign-in in over ' + staleDays + ' days: ' +
      stale.map(([r, d]) => name(r) + (d === Infinity ? ' (never)' : ' (' + d + ' days)')).join(', ') + '.', null, f.users.src));
    return {
      id: 'administrators', level: 'critical', count: new Set([...synced, ...stale.map(([r]) => r)]).size,
      sentence: 'Of ' + plural(admins.length, 'Global Administrator') + ', ' + parts.join(' and ') + '.',
      chain, who: admins.map(name), whoLabel: 'Global Administrators',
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
    if (f.mfa.rows) chain.push(fact(bare.length + ' of them ' + (bare.length === 1 ? 'has' : 'have') + ' no MFA method registered.', null, f.mfa.src));
    if (smtp?.status === 'Fail') chain.push(fact('SMTP sign-in with a password is switched on for the whole organization.', smtp));
    return {
      id: 'legacy-mail', level: bare.length ? 'high' : 'medium', count: rows.length,
      sentence: plural(rows.length, 'account is', 'accounts are') + ' exempt from the block on older mail sign-in' +
        (bare.length ? ', and ' + (bare.length === rows.length ? 'none' : 'only ' + (rows.length - bare.length)) + ' of them ' +
          (rows.length - bare.length === 1 ? 'has' : 'have') + ' MFA.' : '.'),
      chain, who: rows.map(person), whoLabel: 'Exempt accounts',
      fix: 'Move the devices and apps that send mail to modern authentication or a mail relay connector, remove the exclusions, then turn off SMTP sign-in for the organization.',
      certainty: f.users.rows && f.mfa.rows ? 'Proven' : 'Likely',
      note: f.users.rows ? '' : 'The user inventory is not in this run, so disabled accounts cannot be told apart.',
    };
  }

  function forwards(f) {
    if (!f.mailboxes.rows) return null;
    const address = v => ReportAssessment.text(v).replace(/^smtp:/i, '').trim().toLowerCase();
    const domain = v => address(v).split('@')[1] || '';
    const own = new Set(split(f.tenant.rows?.[0]?.VerifiedDomains));
    // Without the tenant's domain list, the mailboxes' own domains stand in.
    if (!own.size) for (const m of f.mailboxes.rows) if (domain(m.PrimarySmtpAddress)) own.add(domain(m.PrimarySmtpAddress));
    const out = f.mailboxes.rows.filter(m => domain(m.ForwardingSmtpAddress) && !own.has(domain(m.ForwardingSmtpAddress)));
    if (!out.length) return null;
    const domains = [...new Set(out.map(m => domain(m.ForwardingSmtpAddress)))].sort();
    const allowed = f.check('EXO-FORWARD-001');
    const chain = [fact(plural(out.length, 'mailbox forwards', 'mailboxes forward') + ' all mail to an outside address.', null, f.mailboxes.src)];
    chain.push(fact('The mail goes to ' + plural(domains.length, 'outside domain') + ': ' + domains.join(', ') + '.', null, f.mailboxes.src));
    if (allowed?.status === 'Fail') chain.push(fact('Automatic forwarding to outside addresses is allowed by policy, so a new forward raises no block.', allowed));
    return {
      id: 'forwards', level: 'high', count: out.length,
      sentence: plural(out.length, 'mailbox sends', 'mailboxes send') + ' a copy of all mail outside the organization.',
      chain, who: out.map(m => (m.DisplayName || m.PrimarySmtpAddress) + ' → ' + domain(m.ForwardingSmtpAddress)), whoLabel: 'Mailboxes',
      fix: 'Confirm each forward with its owner. Replace the ones still needed with a shared mailbox or connector, then block automatic forwarding to outside addresses.',
      certainty: f.tenant.rows ? 'Proven' : 'Likely',
      note: f.tenant.rows ? '' : 'The tenant domain list is not in this run, so outside domains are inferred from mailbox addresses.',
    };
  }

  function compliance(f) {
    const required = f.check('CA-DEVICE-001');
    if (!f.devices.rows?.length || required?.status !== 'Fail') return null;
    const failing = f.devices.rows.filter(d => /^noncompliant$/i.test(d.ComplianceState));
    if (failing.length * 2 < f.devices.rows.length) return null;
    return {
      id: 'compliance', level: 'medium', count: failing.length,
      sentence: failing.length + ' of ' + plural(f.devices.rows.length, 'managed device') +
        (failing.length === 1 ? ' is' : ' are') + ' not compliant, and no sign-in policy depends on compliance.',
      chain: [fact(failing.length + ' of ' + f.devices.rows.length + ' devices report as not compliant.', null, f.devices.src),
        fact('No Conditional Access policy requires a compliant device.', required)],
      who: failing.map(d => d.DeviceName).filter(Boolean), whoLabel: 'Devices',
      fix: 'Correct the compliance policy until healthy devices pass. Then require a compliant device at sign-in, starting in report-only mode.',
      certainty: 'Proven', note: '',
    };
  }

  const rules = [passwordOnly, administrators, legacyMail, forwards, compliance];
  function build(model) {
    if (!ReportAssessment.sources(model).length) return [];
    const f = facts(model);
    return rules.map(rule => rule(f)).filter(Boolean)
      .sort((a, b) => levels.indexOf(a.level) - levels.indexOf(b.level) || b.count - a.count);
  }
  return {build, facts, policyCovered};
})();

function BriefExposure({item, index, openFinding, navigate}) {
  const shown = 8;
  const [all, setAll] = useState(false);
  const names = all ? item.who : item.who.slice(0, shown);
  const open = step => step.findingId ? openFinding(step.findingId, 'finding', [step.findingId])
    : navigate('assessment', {tab:'sources', sourceId:step.sourceId});
  return <article className="brief-risk brief-exposure">
    <details>
      <summary className="brief-priority">
        <b className="brief-rank">{String(index + 1).padStart(2, '0')}</b>
        <span className="brief-name">
          <strong>{item.sentence}</strong>
          <small><b data-severity={item.level}>{item.level}</b> · {item.certainty}
            {' · '}{item.chain.length} linked facts</small>
        </span>
        <span className="brief-expand">How we know <ShellIcon name="down"/></span>
      </summary>
      <div className="brief-reason">
        <ol className="brief-chain">
          {item.chain.map((step, i) => <li key={i}>
            {step.findingId || step.sourceId ? <button className="shell-link" onClick={() => open(step)}>
              {step.text} <ShellIcon name="forward" size={14}/></button> : step.text}
          </li>)}
        </ol>
        {item.note && <p className="muted">{item.certainty}: {item.note}</p>}
        {item.who.length > 0 && <p><strong>{item.whoLabel} ({item.who.length}):</strong> {names.join(', ')}
          {item.who.length > shown && <>{' '}<button className="shell-link" aria-expanded={all} onClick={() => setAll(!all)}>
            {all ? 'Show fewer' : 'and ' + (item.who.length - shown) + ' more'}</button></>}</p>}
        <p><strong>Break the chain:</strong> {item.fix}</p>
      </div>
    </details>
  </article>;
}

function BriefExposures({model, openFinding, navigate}) {
  const top = 3;
  const [all, setAll] = useState(false);
  const list = useMemo(() => ReportExposures.build(model), [model]);
  if (!list.length) return null;
  return <section className="brief-exposures" aria-labelledby="brief-exposures-title">
    <div className="brief-heading"><h2 id="brief-exposures-title">Exposures</h2>
      <span className="muted">Risks that appear only when several results are read together</span>
    </div>
    <div className="brief-priorities">
      {(all ? list : list.slice(0, top)).map((item, i) => <BriefExposure key={item.id} {...{item, index:i, openFinding, navigate}}/>)}
    </div>
    {list.length > top && <button className="shell-link" aria-expanded={all} onClick={() => setAll(!all)}>
      {all ? 'Show the top ' + top : 'Show all ' + list.length + ' exposures'} <ShellIcon name="down" size={15}/>
    </button>}
  </section>;
}
