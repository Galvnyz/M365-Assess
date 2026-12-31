// Display adapters only. Always retain the recorded values and conservative fallbacks.
const ReportEvidence = (() => {
  const present = v => v != null && (typeof v !== 'string' || v.trim() !== '');
  const text = v => typeof v === 'string' ? v : JSON.stringify(v, null, 2) ?? '';
  function decode(input) {
    let value = input;
    if (typeof value === 'string') {
      try { value = JSON.parse(value); } catch { /* Plain text from an older producer */ }
      if (typeof value === 'string' && /^[\[{]/.test(value.trim())) {
        try { value = JSON.parse(value); } catch { /* Preserve the string */ }
      }
    }
    return present(value) && !(typeof value === 'object' && !Object.keys(value).length) ? value : null;
  }
  function grants(row, value) {
    if (!/^ENTRA-ENTAPP-0(03|08|10|11)(?:\.\d+)?$/.test(row.checkId) || typeof value !== 'string') return;
    // Microsoft's own apps are counted after a bar and named nowhere.
    const m = /^(\d+) finding\(s\): ([^|]+?)(?: \| ([^|]+))?$/.exec(value);
    if (!m) return;
    const entries = m[2].split('; ');
    if (entries.length !== Number(m[1])) return;
    const apps = new Map(), rights = new Map();
    for (const entry of entries) {
      const parts = /^([^;:\r\n]+): ([\w-]+(?:\.[\w-]+)+)$/.exec(entry);
      if (!parts || !parts[1].trim() || parts[1].trim() !== parts[1]) return;
      const [,app,right] = parts;
      if (!apps.has(app)) apps.set(app, new Set());
      if (apps.get(app).has(right)) return;
      apps.get(app).add(right);
      if (!rights.has(right)) rights.set(right, []);
      rights.get(right).push(app);
    }
    const groups = new Map();
    let shared = 0;
    for (const [right, names] of rights) {
      if (names.length > 1) shared++;
      names.sort();
      const key = JSON.stringify(names);
      if (!groups.has(key)) groups.set(key, {names, entries: []});
      groups.get(key).entries.push(right);
    }
    return {apps: [...apps].map(([app, list]) => ({names: [app], entries: [...list]})),
      groups: [...groups.values()].sort((a, b) => b.names.length - a.names.length),
      shared, count: entries.length, distinct: rights.size, note: m[3] || ''};
  }

  // Why a check was not collected, or null when it was. The full reason keeps the
  // collector's wording; the short one names what could not be read and why.
  function notCollected(row) {
    if (row.outcome !== 'NotCollected') return null;
    const limits = String(row.evidence?.limitations || '').trim();
    const current = String(row.current || '').trim();
    const problem = /First problem: ([\s\S]+)$/.exec(limits)?.[1];
    const full = problem || limits.replace(/^Evidence unavailable: /,'')
      // One source reads as a sentence; several keep the recorded list.
      .replace(/^([^(;]+) \(((?:(?!\); )[\s\S])+)\)\.$/,'$1: $2') || current || 'No reason was recorded.';
    const cause = /\b40[13]\b|access denied|forbidden|unauthorized|insufficient privileges/i.test(full) ? 'access was denied'
      : /timed? out|timeout|\b429\b|throttl/i.test(full) ? 'the request timed out or was rate limited'
      : /not connected|connection failed/i.test(full) ? 'the service was not connected' : '';
    const what = /^Not evaluated: (?!collection error)(.+)$/s.exec(current)?.[1];
    let short = what ? what + (cause && ': ' + cause) : problem || (/^(Not collected|Collection failed|Not evaluated)/.test(current) || !current ? full : current);
    short = short.charAt(0).toUpperCase() + short.slice(1);
    if (short.length > 140) short = short.slice(0,140).replace(/\s+\S*$/,'') + '…';
    return {short, full, permission: row.evidence?.permissionRequired};
  }

  const normalize = v => typeof v === 'string' ? v.trim().toLowerCase() : '';
  function records(sources, name) {
    const tables = sources.filter(s => s.fileName === name && s.availability === 'Available');
    if (tables.length !== 1) return [];
    const [table] = tables, headers = table.columns || table.headers;
    if (!Array.isArray(headers) || new Set(headers).size !== headers.length ||
        !Array.isArray(table.rows) || table.rows.length !== table.rowCount) return [];
    return table.rows.flatMap((cells, i) => Array.isArray(cells) && cells.length === headers.length
      ? [{data: Object.fromEntries(headers.map((key, j) => [key, cells[j]])), sourceId: table.sourceId, ordinal: i + 1}]
      : []);
  }
  function related(sources) {
    const roles = records(sources, '04-Admin-Roles.csv').filter(r => r.data.RoleName === 'Global Administrator' && r.data.AssignmentType !== 'Eligible');
    const mfa = records(sources, '03-MFA-Report.csv');
    const id = r => normalize(r.data.MemberId || r.data.UserId || r.data.ObjectId || r.data.Id);
    const upn = r => normalize(r.data.UserPrincipalName || r.data.MemberUPN);
    function index(rows, key) {
      const result = new Map();
      for (const row of rows) {
        const k = key(row);
        if (k) result.set(k, result.has(k) ? null : row);
      }
      return result;
    }
    const identities = index(mfa, id), names = index(mfa, upn);
    const roleIds = index(roles, id), roleNames = index(roles, upn);
    return roles.flatMap(role => {
      const byId = identities.has(id(role));
      const reg = byId ? identities.get(id(role)) : names.get(upn(role));
      if (!reg || (byId ? roleIds.get(id(role)) !== role : roleNames.get(upn(role)) !== role)) return [];
      if (id(role) && id(reg) && id(reg) !== id(role)) return [];
      return [{role, reg}];
    });
  }
  function caReview(row) {
    if (row.status !== 'Review' || !/^CA-(MFA-ADMIN|MFA-ALL|LEGACYAUTH)-001(?:\.\d+)?$/.test(row.checkId)) return;
    const raw = decode(row.evidence?.raw);
    if (!Array.isArray(raw?.PolicyScopes)) return;
    const scopes = raw.PolicyScopes.filter(s => typeof s?.PolicyName === 'string' &&
      s.Exclusions && Object.values(s.Exclusions).some(ids => Array.isArray(ids) && ids.length));
    if (!scopes.length) return;
    return {scopes,label:raw.ReviewReason === 'Exclusions' ? 'Review exclusions' : 'Review scope and exclusions'};
  }
  function details(row) {
    const e = row.evidence || {};
    const observed = present(e.observedValue) ? e.observedValue : row.current;
    const expected = present(e.expectedValue) ? e.expectedValue : row.recommended;
    const fields = [['Source', e.evidenceSource], ['Method', e.collectionMethod],
      ['Collected', e.evidenceTimestamp], ['Permission', e.permissionRequired],
      ['Confidence', e.confidence], ['Limitations', e.limitations],
      ['Microsoft Secure Score', row.microsoft?.title && row.microsoft.title + ': ' + ReportSecureScore.said(row.microsoft)],
      ['Microsoft switches it off', typeof ReportComingUp !== 'undefined' && ReportComingUp.note(row)]].filter(([,v]) => v !== false && present(v));
    const list = /^(CA-REPORTONLY|ENTRA-STALEADMIN)-001(?:\.\d+)?$/.test(row.checkId) &&
      typeof observed === 'string' && /^((\d+) [^:]+): (.+)$/.exec(observed);
    const items = list ? list[3].split('; ') : [];
    const verified = items.length > 1 && items.length === Number(list[2]) &&
      items.every(v => v.trim() && !v.includes(';')) && new Set(items).size === items.length;
    return {observed, expected, fields, raw: decode(e.raw), grants: grants(row, observed),
      list: verified ? {heading: list[1], items} : null};
  }
  // The inventory records of the apps an app check names. Matched on application ID, never on the name.
  function apps(row, model) {
    if (typeof ReportInventory === 'undefined' || !/^(ENTRA-ENTAPP-|EXO-EWS-)/.test(row.checkId)) return null;
    // EWS apps come from the allow list or from the permissions, so the Coming up list finds them.
    if (/^EXO-EWS-/.test(row.checkId)) {
      const link = typeof ReportComingUp !== 'undefined' && ReportComingUp.project(model).find(entry => entry.row === row)?.inventory;
      return link ? {...link, focus:{...link.focus, from:'From a finding'}} : null;
    }
    const ids = new Set([].concat(decode(row.evidence?.raw)?.AppIds || []).map(normalize).filter(Boolean));
    if (!ids.size) return null;
    const rows = ReportInventory.records(model, ReportInventory.source(model, '06b-Enterprise-Apps.csv')).rows || [];
    const ordinals = rows.filter(r => ids.has(normalize(r.AppId))).map(r => r.$ordinal);
    return ordinals.length ? {tab:'enterprise-apps', focus:{ordinals, title:row.setting, from:'From a finding'}} : null;
  }
  return {details, grants, text, present, related, caReview, notCollected, apps};
})();

function CaExclusionEvidence({review,model,navigate}) {
  const {label,policies} = useMemo(() => CaAnalysis.inventory(model),[model]);
  return <section className="ex-note"><h3>Policy exclusions</h3>
    {review.scopes.map((s,i) => {
      const match = policies.find(p => p.id === s.PolicyId);
      const pairs = Object.entries(s.Exclusions).filter(([,ids]) => Array.isArray(ids) && ids.length)
        .map(([kind,ids]) => [kind,ids.map(id => typeof id === 'string' && label(id) !== id ? label(id)+' · '+id : id)]);
      if (s.OtherGaps?.length) pairs.push(['Other scope limits',s.OtherGaps]);
      return <div key={i}><strong>{s.PolicyName}</strong><EvidencePairs pairs={pairs}/>
        {match && <button className="shell-link" onClick={() => navigate('conditional-access',{caView:'exclusions',policyId:match.id})}>
          Check other policies for coverage →</button>}
      </div>;
    })}
  </section>;
}

function GrantComparison({grants}) {
  const [byApp, select] = useState(false);
  const multi = grants.apps.length > 1;
  return <section aria-label="Observed permissions" className="observed-grants">
    <div className="ex-between"><div><h3>{grants.count} {grants.count === 1 ? 'grant' : 'grants'} across {grants.apps.length} {multi ? 'apps' : 'app'}</h3>
      <span className="muted">{grants.distinct} distinct permissions{multi && ' · ' + grants.shared + ' shared'}</span></div>
      {multi && <div className="flex">{['Compare','By app'].map((name,i) =>
        <button key={name} type="button" className="btn" aria-pressed={byApp === !!i} onClick={() => select(!!i)}>{name}</button>)}</div>}</div>
    {(byApp ? grants.apps : grants.groups).map(({names, entries}) =>
      <section className="grant-set" key={JSON.stringify(names)}>
        <div><strong>{names.length === 1 ? names[0] + (!byApp && multi ? ' only' : '')
          : names.length === grants.apps.length ? names.length === 2 ? 'Shared by both apps' : 'Shared by all apps'
          : 'Shared by ' + names.length + ' apps'}</strong><span>{entries.length}</span>
          {names.length > 1 && <small>{names.join(' · ')}</small>}</div>
        {ReportPermissions.groups(entries).map(g => <PermissionGroup key={g.kind} {...g}/>)}
      </section>)}
    {grants.note && <p className="muted">{grants.note}.</p>}
    <p className="muted">Grouped by recorded display name. Check the original observation if apps share a name.</p>
  </section>;
}

function EvidencePairs({pairs}) {
  return <dl className="ex-pairs">{pairs.map(([label,v]) => <div key={label}><dt>{label}</dt>
    <dd>{Array.isArray(v) && v.length ? <ul>{v.map((item,i) => <li key={i}>{ReportEvidence.text(item)}</li>)}</ul>
       : ReportEvidence.text(v)}</dd></div>)}</dl>;
}

function RecordedEvidence({row, model, navigate, route, copyText}) {
  const {observed, expected, fields, raw, grants, list} = ReportEvidence.details(row);
  const review = ReportEvidence.caReview(row);
  const apps = useMemo(() => ReportEvidence.apps(row, model), [row, model]);
  const admin = /^ENTRA-ADMIN-004(?:\.\d+)?$/.test(row.checkId);
  const related = useMemo(() => {
    if (!admin) return [];
    if (typeof ReportAssessment === 'undefined') return ReportEvidence.related(model.sources);
    const sources = ReportAssessment.sources(model).filter(s => ['04-Admin-Roles.csv','03-MFA-Report.csv'].includes(s.fileName));
    return ReportEvidence.related(sources.map(s => ({...s, availability:s.state, rows:ReportAssessment.tableFor(model,s)?.rows})));
  }, [admin, model]);
  const source = row.sourceRef;
  const go = ref => navigate('assessment', {tab:'sources', sourceId:ref.sourceId, ordinal:ref.ordinal});
  const hasGuide = (admin || /^ENTRA-ENTAPP-010(?:\.\d+)?$/.test(row.checkId)) &&
    !fields.some(([label]) => ['Source','Method'].includes(label));
  const summary = observed === '' ? 'Empty value' : observed ?? 'No observation recorded';
  return <div className="ex-detail">
    {grants ? <GrantComparison grants={grants}/> : list ? <section><h3>{list.heading}</h3>
      <ul>{list.items.map(item => <li key={item}>{item}</li>)}</ul></section> : null}
    <EvidencePairs pairs={[...(!grants && !list ? [['Observed value',summary]] : []),
      ...(ReportEvidence.present(expected) ? [['Expected value', expected]] : [])]}/>
    {review && <CaExclusionEvidence {...{review,model,navigate}}/>}
    {fields.length > 0 && <section><h3>Recorded details</h3><EvidencePairs pairs={fields}/></section>}
    {hasGuide && <section className="ex-note"><h3>How this check works</h3>
      <p>{admin ? 'The collector checks Global Administrators against Microsoft Graph registration records for MFA and phishing-resistant methods.'
        : 'The collector checks service principals owned by the tenant, excluding managed identities. It resolves app role assignments and compares them with the Tier 0 permission list.'}</p>
      <small>Check design from {admin ? 'EntraAdminRoleChecks.ps1' : 'Get-EntAppSecurityConfig.ps1'} at 95c3f19. This run omitted the source and method.</small>
    </section>}
    {apps && <section><h3>Apps in this result</h3><button type="button" className="shell-link" onClick={() => navigate('inventory', apps)}>
      Show {apps.focus.ordinals.length === 1 ? 'this app' : 'these ' + apps.focus.ordinals.length + ' apps'} in Inventory →</button></section>}
    {source && <section><h3>Source record</h3><button type="button" className="shell-link" onClick={() => go(source)}>
      {source.fileName} · record {source.ordinal} →</button></section>}
    {!!related.length && <details open={!!route.showRelated}
      onToggle={e => { if (!!route.showRelated !== e.currentTarget.open) navigate(route.view,{...route,showRelated:e.currentTarget.open},true); }}>
      <summary>Related administrator records ({related.length})</summary>
      <p>Unique matches in this assessment by object ID or user principal name. Includes registered administrators.</p>
      <TableWrap><table><thead><tr><th>Global Administrator</th><th>Registered</th><th>Method strength</th></tr></thead>
        <tbody>{related.map(({role,reg}) => <tr key={role.ordinal}>
          <th scope="row"><button className="shell-link" onClick={() => go(role)}>{role.data.MemberDisplayName || role.data.MemberUPN || 'View role'}</button></th>
          <td>{String(reg.data.IsMfaRegistered ?? 'Unavailable')}</td>
          <td><button className="shell-link" onClick={() => go(reg)}>{reg.data.MfaStrength || 'View registration'}</button></td>
        </tr>)}</tbody></table></TableWrap>
    </details>}
    {raw !== null && <details><summary>Raw evidence</summary><pre>{ReportEvidence.text(raw)}</pre></details>}
    <details><summary>Original observation</summary><pre>{ReportEvidence.text(observed)}</pre></details>
    <button className="btn" onClick={() => copyText(JSON.stringify({checkId:row.checkId,source,observed,expected,
      ...row.evidence},null,2))}>Copy evidence</button>
  </div>;
}
