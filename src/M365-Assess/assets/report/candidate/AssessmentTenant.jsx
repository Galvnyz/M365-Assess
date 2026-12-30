const inventorySizes = [12, 25, 50, 100];
// Names of the recorded values, for the page and the full PDF report.
const tenantLabels = {
  directory:{OrgDisplayName:'Organization',TenantId:'Tenant ID',DefaultDomain:'Default domain',
    CreatedDateTime:'Created',tenantAgeYears:'Tenant age (years)',SecurityDefaultsEnabled:'Security Defaults'},
  accounts:{TotalUsers:'Total users',Licensed:'Licensed',GuestUsers:'Guest users',CloudOnly:'Cloud only',SyncedFromOnPrem:'On-premises sync',
    DisabledUsers:'Disabled users',SignedIn:'Signed in',NeverSignedIn:'Never signed in',StaleMember:'Stale members'},
  strength:{phishResistant:'Phishing-resistant',standard:'Standard',weak:'Weak',none:'None or unrecorded'},
  registration:{IsMfaRegistered:'MFA registered',IsMfaCapable:'MFA capable',
    IsSsprRegistered:'SSPR registered',IsSsprCapable:'SSPR capable',IsPasswordlessCapable:'Passwordless capable'},
  mailFlow:{transportRules:'Enabled transport rules'},
  sharepoint:{SharingLevel:'SharePoint external sharing limit', OneDriveSharingLevel:'OneDrive external sharing limit', DefaultLinkType:'Default link type'},
  sync:{pwHashSync:'Password hash sync',entraOnly:'Entra only'},
};

// cell can return an element for one value. Search still uses the text.
function TenantInventory({title, rows, columns, note, cell, open}) {
  const [query, setQuery] = React.useState('');
  const [page, setPage] = React.useState(0);
  const [size, setSize] = React.useState(inventorySizes[0]);
  const keys = Object.keys(columns);
  const results = rows.filter(row => keys.some(k => ReportAssessment.text(row[k]).toLowerCase().includes(query.toLowerCase())));
  const at = usePrintPage(page,size);
  const shown = at.size ? results.slice(at.page * at.size, (at.page + 1) * at.size) : results;
  return <details className="card assess-inventory" open={open}>
    <summary>{title} · {rows.length || 'Unavailable'}</summary>
    {note && <p>{note}</p>}
    {!rows.length ? <p className="muted">No records provided for this inventory.</p> : <>
      <input type="search" value={query} placeholder={'Search ' + title.toLowerCase()} aria-label={'Search ' + title}
        onChange={e => {setPage(0); setQuery(e.target.value);}}/>
      <p aria-live="polite">{results.length} matching {results.length === 1 ? 'record' : 'records'}</p>
      <TableWrap className="assess-table" tabIndex={0} role="region" aria-label={title}>
        <table>
          <thead><tr>{Object.entries(columns).map(([key,value]) => <th scope="col" key={key}>{value}</th>)}</tr></thead>
          <tbody>{shown.map((row,i) => <tr key={i}>
            {keys.map(key => <td key={key}>{cell?.(row, key) ?? (ReportAssessment.text(row[key]) || '—')}</td>)}
          </tr>)}</tbody>
        </table>
      </TableWrap>
      <PrintLimit total={results.length}/>
      <AssessmentPager page={page} size={size} length={results.length} onPage={setPage}
        sizes={inventorySizes} onSize={n => {setPage(0); setSize(n);}}/>
    </>}
  </details>;
}

function TenantCard({title, icon, source, children, note}) {
  return <div className="card tenant-card">
    <div className="flex tenant-heading">
      <h2><ShellIcon name={icon} size={21}/>{title}</h2>
      {source}
    </div>
    {children}
    {note && <p className="tenant-note">{note}</p>}
  </div>;
}

function tenantCount(value) {
  return /^\d+$/.test(value) && Number.isSafeInteger(Number(value)) ? Number(value).toLocaleString() : ReportAssessment.text(value);
}

function TenantRates({rates, labels}) {
  const rows = Object.entries(rates || {});
  if (!rows.length) return <p className="muted">No data recorded in this report.</p>;
  return <dl className="tenant-rates">{rows.map(([key, rate]) => {
    const {yes, known, unknown} = rate || {};
    const percent = known > 0 && ReportAssessment.defined(yes) ? 100 * yes / known : null;
    return <div key={key}>
      <dt>{Object.hasOwn(labels,key) ? labels[key] : ReportAssessment.label(key)}</dt>
      <dd>
        {Number.isFinite(percent) ? <>
          <span className="tenant-track" aria-hidden="true"><span style={{width: percent + '%'}}/></span>
          <strong>{percent > 0 && percent < 1 ? '<1' : percent > 99 && percent < 100 ? '>99' : Math.round(percent)}%</strong>
          <span className="tenant-base">{tenantCount(yes)} of {tenantCount(known)}</span>
        </> : <span className="tenant-unavailable">Unavailable</span>}
        {unknown > 0 && <small>{tenantCount(unknown)} unknown</small>}
      </dd>
    </div>;
  })}</dl>;
}

function AssessmentTenant({model, navigate, overrides, sections}) {
  // Lists whose records the Inventory page already shows are left out here. A Lightweight
  // report keeps them until the original file is attached, as Inventory has no rows before that.
  const inventoryTabs = {licenses:'licenses', 'privileged-roles':'roles'};
  const inInventory = key => sections?.inventory.some(({set, src}) =>
    set.id === inventoryTabs[key] && !!ReportAssessment.tableFor(model, src).rows);
  const show = key => !overrides?.hiddenElements?.includes('appendix-' + key) && !inInventory(key);
  const data = model.data;
  const extras = data.reportExtras?.schemaVersion === '1.0' ? data.reportExtras.inventory : null;
  const {list, sources, defined} = ReportAssessment;
  const directory = data.tenant?.[0];
  const defaults = model.findings.filter(row => /^ENTRA-SECDEFAULT-001(?:\.|$)/.test(row.checkId));
  const mfa = data.mfaStats;
  const hybrid = data.adHybrid;
  const {securityFindings,highRiskFindings,...sync} = hybrid || {};
  // No rows are not a clean result. Older reports list no source files, so they keep their numbers (#1404).
  const adSource = sources(model).find(src => src.fileName === '26-AD-Security.csv');
  const adRead = !hybrid?.entraOnly && (!sources(model).length || ['Complete','Partial'].includes(adSource?.status));
  const adItems = ReportSecureScore.read(model)?.find(area => area.id === 'Active Directory');
  const dns = list(data.dns);
  const categories = new Map();
  const intune = [
    [/^COMPLIANCE/,'Device compliance'], [/^DEVICE/,'Device configuration'], [/^CONFIG/,'Configuration profiles'],
    [/^APP/,'App protection'], [/^SECURITY/,'Security baselines'], [/^(VPN|WIFI|REMOTE)/,'VPN and network'],
    [/^REMOVABLEMEDIA/,'Removable media'], [/^(ENROLLMENT|ENROLL|INVENTORY|AUTODISC)/,'Enrollment'],
    [/^(ENCRYPTION|MOBILEENCRYPT|FIPS)/,'Encryption'], [/^(RBAC|MAA|WIPEAUDIT|UPDATE|MOBILECODE|PORTSTORAGE)/,'Administration and updates'],
  ];
  for (const row of model.findings.filter(row => row.domain === 'Intune')) {
    const id = String(row.checkId).replace(/^INTUNE-/, '');
    const name = intune.find(([pattern]) => pattern.test(id))?.[1] || 'Other';
    if (!categories.has(name)) categories.set(name, []);
    categories.get(name).push(row);
  }
  function link(fileName, compact = false) {
    const src = sources(model).find(s => s.fileName === fileName && s.state !== 'Blocked');
    const label = 'View source · ' + fileName;
    return src && <button className="shell-link" title={compact ? fileName : undefined} aria-label={label} onClick={() =>
      navigate('assessment', {tab:'sources',sourceId:src.sourceId})}>
      {compact ? 'View source' : label}
      {compact && <ShellIcon name="forward" size={15}/>}
    </button>;
  }
  const facts = (title, values, file, labels, note) => <div className="card">
    <h2>{title}</h2>
    <AssessmentFields values={values} labels={labels}/>
    {note && <p className="muted">{note}</p>}
    {file && link(file)}
  </div>;
  const securityDefaults = extras?.securityDefaultsEnabled ?? directory?.SecurityDefaultsEnabled ??
    (defaults.length === 1 ? defaults[0].current : null);
  const defaultsLabel = /^true$/i.test(securityDefaults) ? 'Enabled' : /^false$/i.test(securityDefaults) ? 'Disabled' : securityDefaults;
  const users = {...data.users?.[0],...extras?.users};
  const strength = {};
  if (mfa?.total > 0) {
    for (const key of Object.keys(tenantLabels.strength)) {
      if (defined(mfa[key])) strength[key] = {yes:mfa[key], known:mfa.total};
    }
  }
  const dnsNote = dns.length ? [
    dns.filter(r => r.SPF && !r.SPF.includes('Not')).length + ' SPF records',
    dns.filter(r => r.DKIMStatus === 'OK').length + ' DKIM OK',
    dns.filter(r => ['reject','quarantine'].includes(r.DMARCPolicy)).length + ' enforcing DMARC',
  ].join(' · ') : '';
  const strengthCard = <TenantCard title="MFA strength" icon="shield" source={link('03-MFA-Report.csv',true)}
    note={mfa?.total > 0 && (mfa.excluded > 0
      ? `Only MFA-capable users count as having MFA. ${tenantCount(mfa.excluded)} accounts that cannot do MFA are left out (${mfa.excludedReasons}).`
      : 'Only MFA-capable users count as having MFA: a method the authentication methods policy blocks counts as none.')}>
    <TenantRates rates={strength} labels={tenantLabels.strength}/>
    {mfa?.total > 0 && <AssessmentFields className="tenant-admins" format={tenantCount}
      values={{'Accounts in MFA scope':mfa.total,Administrators:mfa.admins,'Admins without MFA':mfa.adminsWithoutMfa,
        'Registered but not MFA capable':mfa.registeredNotCapable,'Excluded (cannot do MFA)':mfa.excluded}}/>}
  </TenantCard>;
  const intuneCoverage = <>
    <h2>Intune coverage by category</h2>
    {!categories.size ? <p className="muted">No Intune observations were supplied.</p>
      : <div className="card assess-list">{[...categories].map(([name,rows]) => {
        const {counts, observed} = ReportModel.summarize(rows);
        return <button key={name} className="assess-line" onClick={() => ReportAssessment.explore(navigate, rows, 'Intune · ' + name)}>
          <span>{name}<small>{rows.length} checks · {counts.Fail} failed · {counts.Warning} warning</small></span>
          <span>{observed.denominator ? observed.numerator + ' of ' + observed.denominator + ' passed' : 'No scored checks'}</span>
        </button>;
      })}</div>}
  </>;
  if (data.redacted) return <>
    <p className="muted">Directory, account, license, role, mail, SharePoint and device records are left out of this copy.</p>
    {mfa?.total > 0 && strengthCard}
    {intuneCoverage}
  </>;
  return <>
    <div className="tenant-pair">
      {show('tenant') && <TenantCard title="Directory" icon="building" source={link('01-Tenant-Info.csv',true)}>
        <AssessmentFields values={{...directory, SecurityDefaultsEnabled:defaultsLabel}}
          labels={tenantLabels.directory}/>
      </TenantCard>}
      <TenantCard title="Accounts" icon="groups" source={link('02-User-Summary.csv',true)}
        note={<>{defined(users.StaleMember) && 'Stale members are enabled non-guests who haven’t signed in for 90 days or have never signed in. '}
          {sections?.inventory.some(({set}) => set.id === 'users') &&
            <button className="shell-link" onClick={() => navigate('inventory',{tab:'users'})}>Review accounts in Inventory →</button>}</>}>
        <AssessmentFields className="tenant-counts" format={tenantCount} labels={tenantLabels.accounts}
          values={Object.fromEntries(Object.keys(tenantLabels.accounts).map(key => [key,users[key]]))}/>
      </TenantCard>
    </div>
    {show('mfa-coverage') && <div className="tenant-pair">
      {strengthCard}
      <TenantCard title="Registration and capability" icon="lock" source={link('03-MFA-Report.csv',true)}
        note={extras?.registration && 'Each rate excludes unknown values. SSPR means self-service password reset.'}>
        <TenantRates rates={extras?.registration} labels={tenantLabels.registration}/>
      </TenantCard>
    </div>}
    {['licenses','privileged-roles','email-auth'].some(show) && <div className="flex tenant-heading">
      <h2>Directory and email</h2>
      {sections?.pages.inventory && <button className="shell-link" onClick={() => navigate('inventory')}>Browse the full inventory →</button>}
    </div>}
    {show('licenses') && <TenantInventory title="Licenses" rows={list(data.licenses)} columns={{License:'SKU',Assigned:'Assigned',Total:'Total'}}
      note={link('08-License-Summary.csv')}/>}
    {show('privileged-roles') && <TenantInventory title="Privileged role assignments" rows={list(data['admin-roles'])} columns={{RoleName:'Role',MemberDisplayName:'Member'}}
      note={link('04-Admin-Roles.csv')}/>}
    {show('email-auth') && <TenantInventory title="Email authentication" rows={dns}
      columns={{Domain:'Domain',SPF:'SPF',DKIM:'DKIM',DKIMStatus:'DKIM status',DMARC:'DMARC',DMARCPolicy:'DMARC policy'}}
      note={<>{dnsNote} {link('12-DNS-Email-Authentication.csv')}</>}/>}
    <h2>Workloads and hybrid identity</h2>
    <div className="assess-grid">
      {facts('Mailbox summary',data.mailboxSummary,'09-Mailbox-Summary.csv')}
      {facts('Mail flow',data.mailflowStats,'10-Mail-Flow.csv',tenantLabels.mailFlow)}
      {facts('SharePoint and OneDrive',data.sharepointConfig,'20b-SharePoint-Security-Config.csv',tenantLabels.sharepoint,
        data.sharepointConfig && 'The more restrictive organization or site limit applies. A default link type describes a sharing choice. Check actual permissions for access.') }
      {facts('Device compliance',data.deviceStats,'13-Device-Summary.csv')}
      {show('hybrid-sync') && facts('Hybrid sync',sync,hybrid?.entraOnly ? '01-Tenant-Info.csv' : '23-Hybrid-Sync.csv',
        tenantLabels.sync,hybrid?.entraOnly && 'Only Entra-side synchronization data was supplied.')}
      {adRead ? facts('Active Directory security',{securityFindings,highRiskFindings},'26-AD-Security.csv') : <div className="card">
        <h2>Active Directory security</h2>
        <p className="muted">Not collected in this run. It needs the optional Active Directory section and access to a domain controller.</p>
        {adItems && <button className="shell-link" onClick={() => navigate('secure-score')}>See what Defender for Identity reports ({adItems.items.length} items)</button>}
      </div>}
    </div>
    {intuneCoverage}
  </>;
}
