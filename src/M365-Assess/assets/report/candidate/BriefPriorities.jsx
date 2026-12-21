// Executive priorities use the same open observations and lane as Actions.
// Keep work groups (one base check per domain) independent of this roll-up.
const BriefPriorities = (() => {
  const areas = {
    methods: ['Phishing-resistant sign-in', 'Make sign-in resistant to phishing',
      'Phishing sites can relay a password and MFA code in real time, and text or phone-call codes can also be intercepted. Only phishing-resistant methods stop both.'],
    admin: ['Administrator access', 'Protect administrator access',
      'An attacker with an administrator account can change security settings and grant access to other accounts.'],
    signin: ['Sign-in protection', 'Strengthen sign-in protection',
      'Gaps in sign-in policies can let an attacker use a stolen password to access Microsoft 365.'],
    apps: ['Application permissions and consent', 'Review application access',
      'Apps can retain access to Microsoft 365 data or directory settings independently of a user session.'],
    email: ['Email security', 'Review email protections',
      'Weak mail controls can expose users to impersonation and phishing.'],
    external: ['External access', 'Review external access',
      'Guest and sharing settings determine who outside the organization can reach its data.'],
    audit: ['Audit and investigation', 'Check audit coverage',
      'Gaps in audit records can make suspicious changes harder to investigate.'],
  };
  // Supplement the shared posture families with specific cross-workload checks.
  // Avoid classifying unrelated checks from the same workload by keyword.
  const additional = new Map([
    // One story: which MFA methods an attacker with a phished password can get past.
    ['CA-PHISHRES-001','methods'], ['ENTRA-AUTHMETHOD-001','methods'], ['ENTRA-AUTHMETHOD-002','methods'],
    ['ENTRA-AUTHMETHOD-003','methods'], ['ENTRA-AUTHMETHOD-004','methods'],
    ['ENTRA-PERUSER-001','signin'], ['SPO-AUTH-001','signin'],
    ['POWERBI-AUTH-002','apps'], ['POWERBI-AUTH-003','apps'],
    ['ENTRA-ADMINROLE-SEPARATION-001','admin'], ['ENTRA-SOD-001','admin'],
    ['ENTRA-SSPR-002','admin'], ['CA-SIGNIN-FREQ-001','admin'],
    ['FORMS-CONFIG-001','external'], ['FORMS-CONFIG-002','external'],
    ['SPO-CUIACCESS-001','external'],
  ]);
  const areaIds = Object.keys(areas);
  // Foreign and internal apps with permissions that can grant administrator access.
  const tierZeroApps = new Set(['ENTRA-ENTAPP-003','ENTRA-ENTAPP-010']);
  const severity = row => Object.hasOwn(PT_SEV_RANK,row.severity) ? PT_SEV_RANK[row.severity] : 9;
  const status = row => ['Fail','Warning','Review'].indexOf(row.status);
  const compare = (a = '',b = '') => a === b ? 0 : a < b ? -1 : 1;
  const base = row => ptBaseId(row.checkId) || row.setting || row.instanceId;
  // Risk-based Conditional Access that passed, credited when the method gaps remain open.
  const riskPolicies = [['CA-SIGNINRISK-001','risky sign-in'], ['CA-SIGNINRISK-002','risky sign-in'],
    ['CA-USERRISK-001','risky user']];
  const weakMethods = [[/sms|text/i,'text-message'], [/voice|phone/i,'phone-call'], [/email/i,'email']];
  const list = items => items.length < 3 ? items.join(' and ') : items.slice(0,-1).join(', ') + ' and ' + items.at(-1);
  function methods(rows, passing) {
    const on = rows.filter(row => row.status === 'Fail' &&
      ['ENTRA-AUTHMETHOD-001','ENTRA-AUTHMETHOD-002'].includes(base(row)));
    const names = weakMethods.filter(([pattern]) => on.some(row => pattern.test(row.setting || '') ||
      (pattern.source === 'email' && base(row) === 'ENTRA-AUTHMETHOD-002'))).map(([,name]) => name);
    const weak = on.length ? 'Turn off ' + (names.length ? list(names) + ' codes' : 'weak sign-in methods') + '. ' : '';
    const needsResistantMfa = rows.some(row => base(row) === 'CA-PHISHRES-001' && row.status === 'Fail');
    const guidance = weak + (needsResistantMfa || weak
      ? 'Require phishing-resistant methods such as passkeys, Windows Hello or security keys, starting with administrators.'
      : 'Review how users approve sign-ins and which methods Microsoft Entra recommends first.');
    const policy = riskPolicies.find(([id]) => passing.has(id));
    const credit = policy && 'Your ' + policy[1] + ' policy is a good layer of protection. It challenges or blocks sign-ins that Microsoft flags as unusual. ' +
      'It cannot stop a sign-in that looks normal, such as one made with a phished password and code. These settings close that gap.';
    return {guidance, credit};
  }
  const byRisk = (a,b) => severity(a) - severity(b) || status(a) - status(b) ||
    Number(b.criticalExposure === true) - Number(a.criticalExposure === true) ||
    compare(a.checkId,b.checkId) || compare(a.setting,b.setting) || compare(a.instanceId,b.instanceId);

  // Only fixed text can be shared with the aggregate executive brief.
  function commonGuidance(rows, tierZero) {
    const has = code => rows.some(row => base(row) === code && row.status === 'Fail');
    if (has('ENTRA-ADMIN-004') && has('CA-MFA-ADMIN-001')) {
      return 'Check how administrators sign in and require multifactor authentication (MFA) for every administrator role.';
    }
    if (base(rows[0]) === 'ENTRA-BREAKGLASS-001') return 'Check that administrators can use emergency accounts to regain access if normal sign-in fails.';
    if (tierZero) return 'Review apps with the most powerful permissions. Confirm who owns each app and which permissions it still needs.';
    if (has('CA-LEGACYAUTH-001') && has('CA-MFA-ALL-001')) return 'Review older sign-in methods and check whether multifactor authentication (MFA) policies cover all users.';
    return null;
  }

  function breakdown(rows) {
    return [['Fail','failure'], ['Warning','warning'], ['Review','manual review']].map(([status,label]) => {
      const count = rows.filter(r => r.status === status).length;
      return count && count + ' ' + label + (count === 1 ? '' : 's');
    }).filter(Boolean).join(' · ');
  }
  function timing(rows) {
    return Object.keys(briefLanes).filter(key => rows.some(r => r.effectiveLane === key))
      .map(key => briefLanes[key]).join(' / ');
  }
  function describe(key, rows, passing = new Set()) {
    rows.sort(byRisk);
    const first = rows[0];
    const peak = rows.filter(row => severity(row) === severity(first));
    const measured = peak.filter(row => row.status !== 'Review');
    const distinct = new Set(measured.map(base)).size;
    const flagged = measured.find(row => row.criticalExposure === true);
    const tierZero = measured.some(row => tierZeroApps.has(base(row)));
    const area = areas[key];
    const grouped = !!area && rows.length > 1;
    const label = grouped ? area[0] : first.setting || first.checkId;
    const advice = key === 'methods' ? methods(rows, passing) : null;
    const common = advice?.guidance || commonGuidance(rows,tierZero);
    const guidance = common || 'Start with “' + (first.setting || first.checkId) + '”. Compare the current setting with the recommendation.';
    return {key, label, guidance, credit:advice?.credit, rows, ids:rows.map(r => r.instanceId), breakdown:breakdown(rows), distinct, flagged,
      grouped, headline: grouped ? area[1] : label, impact:area?.[2], common,
      level: first.severity || 'unrated',
      rank:[severity(first), Number(!distinct), Number(!flagged), -distinct, Number(!tierZero), status(first)]};
  }

  // A repeated observation never increases breadth. The stable key resolves
  // identical risk signals independently of collector and CSV ordering.
  function difference(a,b) {
    return a.rank.findIndex((value,i) => value !== b.rank[i]);
  }
  // All findings supply the passing controls that a group can credit.
  function rank(rows, all = []) {
    const open = new Set(all.filter(row => row.status !== 'Pass').map(base));
    const passing = new Set(all.filter(row => row.status === 'Pass').map(base).filter(id => !open.has(id)));
    const buckets = new Map();
    for (const row of rows) {
      const id = base(row);
      const key = additional.get(id) || areaIds.find(area => ptTileHasCheck(area,id)) ||
        JSON.stringify([row.domain, id]);
      if (!buckets.has(key)) buckets.set(key,[]);
      buckets.get(key).push(row);
    }
    return [...buckets].map(([key,list]) => describe(key,list,passing)).sort((a,b) => {
      const index = difference(a,b);
      return index < 0 ? compare(a.key,b.key) : a.rank[index] - b.rank[index];
    });
  }
  function reason(group, next) {
    // Explain the risk, not the ranking arithmetic, for this one-story group.
    if (group.key === 'methods') return 'Phishing kits that relay MFA codes in real time are widely used against Microsoft 365. ' +
      'These settings decide whether a stolen password and a relayed code are enough to get in.';
    if (group.pinned) return (group.email === 'major'
      ? 'The briefing highlights email earlier when sender authentication fails or several records need attention.'
      : 'The briefing highlights email settings because one review can cover several domains.') +
      ' The action plan keeps the original timing for each check.';
    if (!next) return group.distinct
      ? 'The highest severity comes from ' + briefCheckCount(group.distinct) + ' with a failure or warning.'
      : 'The highest severity comes from a check awaiting manual review.';
    const index = difference(group,next);
    if (index === 0) return 'The highest severity here is ' + group.level + ', compared with ' + next.level + ' for the next priority.';
    if (index === 1) return 'A failure or warning ranks ahead of a manual review at the same severity.';
    if (index === 2) return '“' + (group.flagged.setting || group.flagged.checkId) +
      '” is on the critical exposure list, which takes priority when severity is tied.';
    if (index === 3) return group.distinct + ' distinct checks at this severity failed or raised warnings, compared with ' +
      next.distinct + ' for “' + next.label + '”. Each check counts once, and manual reviews are excluded.';
    if (index === 4) return 'This group ranks above “' + next.label +
      '” because Tier 0 app permissions can provide a path to Global Administrator.';
    if (index === 5) return 'A failure takes precedence over a warning when the other risk factors match.';
    return 'These priorities have the same risk rating. Either can be addressed first.';
  }
  // Email DNS gaps are one grouped priority from every lane: they are usually
  // quick DNS changes with a good return. Placement rule (agreed Dec 2026):
  // never above the most severe group; second when a sending domain can be
  // spoofed (SPF or DMARC open) or several checks are open; otherwise third.
  const emailDns = {
    key: 'email-dns', match: id => /^DNS-/i.test(id),
    // SPF-001 fails only when a record is missing; SPF-002 fails on +all, ?all,
    // no all, duplicate records or too many lookups. DMARC fails when missing or
    // at p=none; its Warning means some domains are at quarantine, which enforces.
    spoofing: row => row.status === 'Fail' && ['DNS-SPF-001','DNS-SPF-002','DNS-DMARC-001'].includes(base(row)),
    // Few tenants publish MTA-STS, so it never counts toward several open checks.
    counted: row => base(row) !== 'DNS-MTASTS-001',
    several: 2, slots: {major: 1, minor: 2},
  };
  // Only describe the types of records that actually need attention.
  function emailText(rows) {
    const auth = rows.some(r => /^DNS-(SPF|DKIM|DMARC)-/.test(base(r)));
    const transport = rows.some(r => base(r) === 'DNS-MTASTS-001');
    const routing = rows.some(r => base(r) === 'DNS-MX-001');
    if (transport && rows.every(r => !emailDns.counted(r))) return {
      label:'Email transport security', headline:'Review encryption for incoming mail',
      impact:'An MTA-STS policy tells supporting mail servers to use an encrypted connection when delivering mail to your domain.',
      guidance:'Ask your email administrator to verify the incoming mail encryption policy (MTA-STS) for each affected domain.',
    };
    if (auth) return {
      label:transport || routing ? 'Email authentication and delivery' : 'Email authentication',
      headline:'Review how your domains send and receive email',
      impact:'Email authentication helps recipients recognize messages that impersonate your organization.',
      guidance:'Confirm which services send mail for each affected domain before changing its records.' +
        (routing || transport ? ' Review the flagged delivery settings separately.' : ''),
    };
    return {
      label:'Email delivery', headline:'Review email delivery settings',
      impact:'Mail servers use these records to deliver messages to your domains.',
      guidance:'Check the delivery settings for each affected domain with your email administrator.',
    };
  }
  function email(rows) {
    if (!rows.length) return null;
    const group = describe(emailDns.key, [...rows]);
    const major = rows.some(emailDns.spoofing) ||
      new Set(rows.filter(emailDns.counted).map(base)).size >= emailDns.several;
    return {...group, ...emailText(rows), grouped: true, email: major ? 'major' : 'minor', showCurrent: true};
  }
  // Insert the email group into ranked groups. It keeps its natural place
  // when that is at or above the rule's slot, and is first only on merit.
  function place(groups, group) {
    if (!group) return groups;
    const natural = groups.findIndex(other => {
      const index = difference(group,other);
      return index < 0 ? compare(group.key,other.key) < 0 : group.rank[index] < other.rank[index];
    });
    const rule = Math.min(groups.length, emailDns.slots[group.email]);
    const slot = natural >= 0 && natural <= rule ? natural : rule;
    const placed = {...group, pinned: slot !== natural && slot > 0, slot};
    return [...groups.slice(0,slot), placed, ...groups.slice(slot)];
  }
  // The downloadable brief can use these fixed categories, never a setting,
  // domain, or guidance interpolated from the underlying record.
  function publicTopic(group) {
    if (group.key === emailDns.key) {
      const {label, guidance} = emailText(group.rows);
      return [label,guidance];
    }
    if (!areaIds.includes(group.key)) return null;
    const [label,,impact] = areas[group.key];
    return [label,group.common || impact];
  }
  return {rank, reason, email, place, publicTopic, breakdown, timing, isEmail: emailDns.match};
})();

function BriefChecks({rows, openFinding, showDomain = false, showCurrent = false}) {
  const batch = 25;
  const [limit, setLimit] = useState(batch);
  const list = useRef(null);
  const more = Math.min(batch, rows.length - limit);
  useLayoutEffect(() => {
    if (limit > batch) list.current.children[limit - batch]?.focus();
  }, [limit]);
  const inspect = row => openFinding(row.instanceId, 'finding', rows.map(item => item.instanceId));
  return <>
    <div className="brief-evidence" ref={list}>
      {rows.slice(0,limit).map(row => <button key={row.instanceId} onClick={() => inspect(row)}>
        <span className={'brief-' + row.status}>{row.status}</span>
        <span><span className="sr">View finding for </span>{row.setting || row.checkId}{row.criticalExposure === true && <small>Critical exposure</small>}
          {showCurrent && row.current && <small>{row.current}</small>}</span>
        {showDomain ? <span>{row.domain || row.section}</span> : <span className="brief-level">{row.severity || 'Unrated'}</span>}
        <ShellIcon name="forward" size={14}/>
      </button>)}
    </div>
    {more > 0 && <button className="shell-link" onClick={() => setLimit(limit + batch)}>
      Show {more} more {more === 1 ? 'check' : 'checks'} <ShellIcon name="down" size={15}/>
    </button>}
  </>;
}

function BriefPriority({id, group, next, index, openFinding, navigate, leadShown}) {
  const {rows, label, level} = group;
  const inHeadline = leadShown && index === 0;
  return <article className="brief-risk">
    <details id={id}>
      <summary className="brief-priority">
        <b className="brief-rank">{String(index + 1).padStart(2,'0')}</b>
        <span className="brief-name">
          <strong>{label}</strong>
          <small><b data-severity={level}>{level}</b> · {group.breakdown}
            <span className="brief-timing">{BriefPriorities.timing(rows)}</span></small>
        </span>
        {group.impact && <span className="brief-impact">{group.impact}</span>}
        <span className="brief-expand">{briefCheckCount(rows.length)} <ShellIcon name="down"/></span>
      </summary>
      <div className="brief-reason">
        {group.credit && !inHeadline && <p>{group.credit}</p>}
        {group.grouped && !inHeadline && <p>{group.guidance}</p>}
        <BriefChecks {...{rows, openFinding}} showCurrent={!!group.showCurrent}/>
        <div className="brief-followup">
          <button className="shell-link" onClick={() => navigate('actions',{layout:'list',ids:group.ids,title:label})}>
            {rows.length === 1 ? 'Plan this check' : 'Plan these checks'} <ShellIcon name="forward" size={15}/>
          </button>
          <details><summary>How was this ranked?</summary><p>{BriefPriorities.reason(group,next)}</p></details>
        </div>
      </div>
    </details>
  </article>;
}

function BriefCritical({rows, priorities, lane, openFinding}) {
  const [expanded, setExpanded] = useState(false);
  const included = priorities.flatMap(group => group.rows).filter(row => row.severity === 'critical' && row.effectiveLane === lane).length;
  const count = rows.length === 1 ? '1 critical check' : rows.length + ' critical checks';
  return <div className="brief-critical">
    <div className="flex">
      <button className="shell-link" aria-expanded={expanded} aria-controls="brief-critical-list" onClick={() => setExpanded(!expanded)}>
        {expanded ? 'Hide' : rows.length === 1 ? 'Show' : 'Show all'} {count} · {briefLanes[lane]}
        <ShellIcon name="down" size={16}/>
      </button>
      {included < rows.length && <span className="muted">{included} in the priorities above · {rows.length - included} more</span>}
    </div>
    <div id="brief-critical-list" hidden={!expanded}>
      {expanded && <BriefChecks {...{rows, openFinding}} showDomain/>}
    </div>
  </div>;
}
