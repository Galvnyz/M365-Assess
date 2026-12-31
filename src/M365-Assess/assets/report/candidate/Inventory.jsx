// Inventory reads the run's source CSVs. A Full report embeds them; a
// Lightweight report needs the original file, verified against its hash.
// Filters and sorting live in component state, never in the address.
const ReportInventory = (() => {
  const day = 86400000;
  const collator = new Intl.Collator('en', {numeric:true, sensitivity:'base'});
  const time = value => {
    const t = Date.parse(value);
    return Number.isFinite(t) ? t : null;
  };
  const date = value => {
    const t = time(value);
    return t == null ? ReportAssessment.text(value) : new Date(t).toISOString().slice(0,10);
  };
  const yes = value => /^true$/i.test(ReportAssessment.text(value));
  const num = value => {
    const n = Number(value);
    return value === '' || value == null || !Number.isFinite(n) ? null : n;
  };
  // Microsoft records which sign-ins succeeded since 1 December 2023. An older account with only
  // failed attempts since then has not been used for at least that long, so it counts as used
  // before that day (#1486). A file without attempts comes from an older version.
  const recordedSince = Date.UTC(2023, 11, 1);
  function used(row) {
    const last = time(row.LastActivityDateTime), attempt = time(row.LastAttemptDateTime), created = time(row.CreatedDateTime);
    if (last != null) return {at:last, text:date(row.LastActivityDateTime)};
    if (attempt != null && (created == null || created < recordedSince)) return {at:recordedSince - 1, before:true, text:'Before December 2023'};
    const old = 'LastAttemptDateTime' in row ? null : time(row.LastSignInDateTime);
    return {at:old, text:old == null ? '' : date(row.LastSignInDateTime)};
  }
  function asOf(model) {
    return time(model.data.assessedAt) ?? Date.now();
  }
  function source(model, fileName) {
    return ReportAssessment.sources(model).find(s => s.fileName.toLowerCase() === fileName.toLowerCase() && s.state !== 'Blocked') || null;
  }
  // Records keep their source ordinal so each row links back to the original CSV.
  function records(model, src) {
    if (!src) return {};
    const {rows, local, error} = ReportAssessment.tableFor(model, src);
    if (!rows) return {local, error};
    return {local, rows: rows.map((cells, i) => {
      const row = Object.create(null);
      src.headers.forEach((h, j) => { if (!(h in row)) row[h] = cells[j] ?? ''; });
      row.$ordinal = i + 1;
      return row;
    })};
  }
  // Why an account belongs to no person: directory sync, an Exchange system mailbox or a
  // Bookings calendar. Entra can't identify a Bookings account, so that needs the mailbox list.
  function systemAccounts(model) {
    const lower = v => ReportAssessment.text(v).trim().toLowerCase();
    const read = file => records(model, source(model, file)).rows || [];
    const known = new Map();
    for (const r of read('28-Mailbox-Inventory.csv')) if (/^schedulingmailbox$/i.test(r.RecipientTypeDetails))
      for (const name of [r.UserPrincipalName, r.PrimarySmtpAddress]) if (name) known.set(lower(name), 'Bookings scheduling mailbox');
    for (const r of read('03-MFA-Report.csv')) if (/^excluded$/i.test(r.MfaScope)) known.set(lower(r.UserPrincipalName), r.MfaScopeReason || 'Cannot do MFA');
    return upn => known.get(lower(upn)) || (/^healthmailbox/i.test(upn || '') ? 'Exchange health mailbox' : '');
  }
  // The number of records, or null when the file has other rows and is not loaded.
  function count(model, src, keep) {
    if (!src?.readable) return null;
    return keep ? records(model, src).rows?.filter(keep).length ?? null : src.rowCount;
  }
  function compare(type) {
    if (type === 'date') return (a, b) => (time(a) ?? -Infinity) - (time(b) ?? -Infinity);
    if (type === 'number') return (a, b) => (num(a) ?? -Infinity) - (num(b) ?? -Infinity);
    return (a, b) => collator.compare(ReportAssessment.text(a), ReportAssessment.text(b));
  }
  // A label inside a sentence. Names such as SharePoint and AI keep their capitals.
  const lower = label => label.replace(/^[A-Z][a-z]+\b/, word => word.toLowerCase());
  const value = (column, row) => column.value ? column.value(row) : row[column.key];
  const shown = (column, row) => {
    const v = value(column, row);
    if (Array.isArray(v)) return v.join(', ');
    return column.type === 'date' ? date(v) : ReportAssessment.text(v);
  };
  return {day, time, date, used, yes, num, asOf, source, records, systemAccounts, count, compare, lower, value, shown, collator};
})();

const inventoryDays = (model, days) => row => {
  const t = ReportInventory.time(row);
  return t != null && ReportInventory.asOf(model) - t > days * ReportInventory.day;
};

// The outside activity file holds one Coverage row per activity, which says how
// much of the period was read. Those rows label the tiles and never count as activity.
const outsideActivity = [['Forward','Mail sent to a forwarding address'],['ForwardChange','Outside forwarding set'],
  ['FileAccess','Files opened or downloaded by outsiders'],['Sharing','Files and sites shared outside'],['Export','eDiscovery export started']];
const outsideRead = (rows, activity) => rows.find(r => r.RecordType === 'Coverage' && r.Activity === activity);
// Each activity counts something else, so one column says what the number means.
const outsideAmount = r => {
  const parts = [['Delivered','delivered'],['NotDelivered','not delivered'],['Opened','opened'],['Downloaded','downloaded']]
    .filter(([key]) => ReportInventory.num(r[key]) > 0).map(([key, label]) => Number(r[key]).toLocaleString() + ' ' + label);
  if (parts.length) return parts.join(', ');
  if (r.RecordType === 'Forward') return r.State === 'Recorded' ? 'No mail' : r.State;
  const n = ReportInventory.num(r.Events);
  return r.RecordType === 'Sharing' && n ? n.toLocaleString() + ' shared' : '';
};
const outsideItem = r => { try { return decodeURI(r.Item); } catch { return r.Item; } };

// An app with no recorded sign-in differs from one whose sign-ins were not read.
const inventorySignIn = {key:'LastSignInDateTime', label:'Last sign-in', type:'date', sortValue: r => r.LastSignInDateTime,
  value: r => r.LastSignInDateTime ? ReportInventory.date(r.LastSignInDateTime) : /^available$/i.test(r.SignInDataStatus) ? 'None recorded' : 'Not collected'};

// Each dataset names its source file, the section that collects it and its
// quick filters. Columns missing from a source are dropped at render. A dataset
// with rows that are not records names the ones to keep. One that lists a part of a
// file can ask to stay away while the run has no such rows.
const inventoryDatasets = [
  {id:'users', label:'Users', file:'27-User-Inventory.csv', section:'Inventory'},
  // Outside access joins many files, so it is offered when any of them can name an outside party.
  {id:'outside-access', label:'Outside access', files:['27-User-Inventory.csv','06b-Enterprise-Apps.csv','11d-Outside-Activity.csv'], section:'Identity', joined:true},
  {id:'groups', label:'Groups', file:'29-Group-Inventory.csv', section:'Inventory',
    columns:[['DisplayName','Group'],['GroupType','Type'],['PrimarySmtpAddress','Address'],['MemberCount','Members','number'],
      ['ExternalMemberCount','External members','number'],['ManagedBy','Managed by'],['WhenCreated','Created','date']],
    facets:['GroupType'],
    signals: () => [
      ['empty','No members', r => ReportInventory.num(r.MemberCount) === 0],
      ['unmanaged','No manager', r => !r.ManagedBy],
      ['external','External members', r => ReportInventory.num(r.ExternalMemberCount) > 0],
    ]},
  {id:'teams', label:'Teams', file:'30-Teams-Inventory.csv', section:'Inventory',
    columns:[['DisplayName','Team'],['Visibility','Visibility'],['OwnerCount','Owners','number'],['Owners','Owner accounts'],
      ['MemberCount','Members','number'],['ChannelCount','Channels','number'],['SharedChannels','Shared channels','number'],
      ['IsArchived','Archived'],['CreatedDateTime','Created','date']],
    facets:['Visibility','IsArchived'],
    signals: () => [
      ['ownerless','No owner', r => ReportInventory.num(r.OwnerCount) === 0],
      ['single','One owner', r => ReportInventory.num(r.OwnerCount) === 1],
      ['public','Public', r => /^public$/i.test(r.Visibility)],
      ['shared','Shared channels', r => ReportInventory.num(r.SharedChannels) > 0],
    ]},
  {id:'devices', label:'Devices', file:'13-Device-Summary.csv', section:'Intune',
    columns:[['DeviceName','Device'],['UserDisplayName','User'],['OperatingSystem','OS'],['OsVersion','Version'],
      ['ComplianceState','Compliance'],['ManagementAgent','Management'],['LastSyncDateTime','Last sync','date'],
      ['EnrolledDateTime','Enrolled','date','hidden'],['Manufacturer','Manufacturer','text','hidden'],['Model','Model'],['SerialNumber','Serial','text','hidden']],
    facets:['OperatingSystem','ComplianceState','ManagementAgent'],
    signals: model => [
      ['noncompliant','Not compliant', r => r.ComplianceState && !/^compliant$/i.test(r.ComplianceState)],
      ['stale','No sync in 30 days', r => inventoryDays(model, 30)(r.LastSyncDateTime)],
      ['unassigned','No user', r => !r.UserPrincipalName && !r.UserDisplayName],
    ]},
  {id:'mailboxes', label:'Mailboxes', file:'28-Mailbox-Inventory.csv', section:'Inventory',
    columns:[['DisplayName','Mailbox'],['PrimarySmtpAddress','Address'],['RecipientTypeDetails','Type'],['TotalItemSizeMB','Size (MB)','number'],
      ['ItemCount','Items','number','hidden'],['ArchiveStatus','Archive'],['ForwardingSmtpAddress','Forwards to'],
      ['LitigationHoldEnabled','Litigation hold'],['HiddenFromAddressLists','Hidden','text','hidden'],['WhenCreated','Created','date']],
    facets:['RecipientTypeDetails','ArchiveStatus','LitigationHoldEnabled'],
    signals: () => [
      ['forwarding','Forwarding', r => !!(r.ForwardingSmtpAddress || r.ForwardingAddress)],
      ['shared','Shared mailbox', r => /shared/i.test(r.RecipientTypeDetails)],
      ['hidden','Hidden from address lists', r => ReportInventory.yes(r.HiddenFromAddressLists)],
    ]},
  {id:'mailbox-access', label:'Mailbox access', file:'11c-Mailbox-Permissions.csv', section:'Inventory',
    columns:[['Mailbox','Mailbox'],['MailboxAddress','Address'],
      {key:'MailboxType', label:'Mailbox type', value: r => ReportAssessment.text(r.MailboxType).replace(/Mailbox$/, '')},
      {key:'PermissionType', label:'Access', value: r => ({FullAccess:'Open the mailbox', SendAs:'Send as', SendOnBehalf:'Send on behalf'})[r.PermissionType] || r.PermissionType},
      {key:'GrantedTo', label:'Given to', value: r => /^S-1-5-21-/i.test(r.GrantedTo) ? 'Deleted account (' + r.GrantedTo + ')' : r.GrantedTo}],
    facets:['PermissionType','MailboxType'],
    signals: () => [
      ['open','Open the mailbox', r => /^fullaccess$/i.test(r.PermissionType)],
      ['sendas','Send as the owner', r => /^sendas$/i.test(r.PermissionType)],
      ['deleted','Given to a deleted account', r => /^S-1-5-21-/i.test(r.GrantedTo), 'medium'],
    ]},
  {id:'sites', label:'SharePoint sites', file:'31-SharePoint-Inventory.csv', section:'Inventory',
    columns:[['SiteName','Site'],['SiteUrl','URL'],['SiteType','Type'],['SitePrivacy','Privacy'],['OwnerDisplayName','Owner'],
      ['StorageUsedMB','Storage (MB)','number'],['FileCount','Files','number'],['LastActivityDate','Last activity','date'],
      ['SiteSensitivity','Sensitivity']],
    facets:['SiteType','SitePrivacy'],
    signals: model => [
      ['inactive','No activity in 90 days', r => inventoryDays(model, 90)(r.LastActivityDate)],
      ['ownerless','No owner recorded', r => !r.OwnerDisplayName && !r.OwnerPrincipalName],
    ]},
  {id:'onedrive', label:'OneDrive', file:'32-OneDrive-Inventory.csv', section:'Inventory',
    columns:[['OwnerDisplayName','Owner'],['OwnerPrincipalName','Account'],['StorageUsedMB','Storage (MB)','number'],
      ['FileCount','Files','number'],['LastActivityDate','Last activity','date'],['LockState','Lock state'],['IsDeleted','Deleted']],
    facets:['LockState','IsDeleted'],
    signals: model => [
      ['inactive','No activity in 90 days', r => inventoryDays(model, 90)(r.LastActivityDate)],
      ['locked','Locked', r => /^locked$/i.test(r.LockState)],
    ]},
  {id:'apps', label:'App registrations', file:'06-App-Registrations.csv', section:'Identity',
    columns:[['DisplayName','Application'],['AppId','Application ID'],['SignInAudience','Audience'],['PasswordCredentialCount','Secrets','number'],
      ['KeyCredentialCount','Certificates','number'],['EarliestExpiry','Earliest expiry','date'],['ExpiredCredentials','Expired','number'],
      ['CreatedDateTime','Created','date']],
    facets:['SignInAudience'],
    signals: () => [
      ['expired','Expired credentials', r => ReportInventory.num(r.ExpiredCredentials) > 0],
      ['secrets','Uses client secrets', r => ReportInventory.num(r.PasswordCredentialCount) > 0],
      ['multitenant','Multitenant', r => r.SignInAudience && !/^AzureADMyOrg$/i.test(r.SignInAudience)],
    ]},
  {id:'enterprise-apps', label:'Enterprise apps', file:'06b-Enterprise-Apps.csv', section:'Identity',
    columns:[['DisplayName','Application'],['Origin','Published by'],['PublisherName','Publisher'],['VerifiedPublisher','Verified publisher'],
      {key:'PermissionTier', label:'Highest access', value: r => ReportPermissions.app(r).label, sortValue: r => ReportPermissions.app(r).label, render: r => <AppHighest row={r}/>},
      {key:'$permissions', label:'App permissions', type:'number', value: r => String((r.ApplicationPermissions || '').split(';').filter(p => p.trim()).length)},
      {key:'ApplicationPermissions', label:'Permission names', hidden:true, render: r => <PermissionText text={r.ApplicationPermissions}/>},
      ['DirectoryRoles','Directory roles'],['DelegatedPermissions','Delegated permissions','text','hidden'],
      ['UserConsents','User consents','number','hidden'],['UserConsentPermissions','Permissions users allowed','text','hidden'],['CreatedDateTime','Added','date'],['FirstGrantDateTime','First permission','date'],
      inventorySignIn,
      ['Enabled','Enabled'],['AppId','Application ID','text','hidden'],['PublisherTenantId','Publisher tenant ID','text','hidden']],
    facets:['Origin','PermissionTier','Enabled'],
    detail: r => <AppAccess row={r} heading="What this app can do"/>, told:['PermissionTier','ApplicationPermissions','DelegatedPermissions','DirectoryRoles'],
    signals: model => {
      const outside = r => /^outside publisher$/i.test(r.Origin) && !ReportInventory.yes(r.IsAssessmentApp);
      const strong = r => ReportPermissions.app(r).high;
      return [
        ['outside','From outside publishers', outside],
        ['strong','Outside, with high access', r => outside(r) && strong(r), 'high'],
        ['unverified','Outside, not verified', r => outside(r) && !r.VerifiedPublisher],
        ['unused','High access, no sign-in in 90 days', r => !/^microsoft$/i.test(r.Origin) && strong(r) && /^available$/i.test(r.SignInDataStatus) &&
          (!r.LastSignInDateTime || inventoryDays(model, 90)(r.LastSignInDateTime))],
      ];
    }},
  {id:'ai-agents', label:'AI agents', file:'06b-Enterprise-Apps.csv', section:'Identity', keep: r => ReportAgents.is(r), onlyWithRows:true,
    columns:[['DisplayName','Agent'],
      {key:'PermissionTier', label:'Highest access', value: r => ReportPermissions.app(r).label, render: r => <AgentHighest row={r}/>},
      {key:'$responsible', label:'Responsible', value: r => ReportAgents.responsible(r)},
      {key:'AgentBlueprint', label:'Blueprint', value: r => r.AgentBlueprint || 'Not recorded'},
      ['AgentBlueprintOrigin','Blueprint published by','text','hidden'],['AgentCreatedBy','Created by','text','hidden'],
      ['DirectoryRoles','Directory roles','text','hidden'],['ApplicationPermissions','App permissions','text','hidden'],['DelegatedPermissions','Delegated permissions','text','hidden'],
      ['AgentBlueprintAccess','Blueprint permissions','text','hidden'],['CreatedDateTime','Created','date'],inventorySignIn,
      {key:'$state', label:'Status', value: r => ReportAgents.state(r)},
      ['AgentSponsors','Sponsors','text','hidden'],['AgentOwners','Owners','text','hidden'],['AppId','Application ID','text','hidden'],['ObjectId','Object ID','text','hidden']],
    facets:['AgentBlueprint','PermissionTier','$state'],
    detail: r => <AgentRecord row={r}/>, told:['PermissionTier','ApplicationPermissions','DelegatedPermissions','DirectoryRoles','AgentBlueprintAccess'],
    signals: (model, all) => ReportAgents.signals(model, all),
    notice: props => <AgentsNotice {...props}/>, about: () => <AgentsAbout/>},
  {id:'roles', label:'Admin roles', file:'04-Admin-Roles.csv', section:'Identity',
    columns:[['RoleName','Role'],['MemberDisplayName','Member'],['MemberUPN','Account'],['MemberType','Member type'],['AssignmentType','Assignment'],['Scope','Scope'],
      ['OnPremisesSyncEnabled','Synced'],['HomeTenantId','Partner tenant ID']],
    facets:['RoleName','MemberType','AssignmentType'],
    signals: () => [
      ['synced','Synced from on-premises', r => ReportInventory.yes(r.OnPremisesSyncEnabled)],
      ['nonuser','Group or service principal', r => r.MemberType && !/^user$/i.test(r.MemberType)],
      ['partner','Partner in another tenant', r => /^partnergroup$/i.test(r.MemberType)],
    ]},
  {id:'licenses', label:'Licenses', file:'08-License-Summary.csv', section:'Licensing',
    columns:[['License','SKU'],['Assigned','Assigned','number'],['Total','Total','number'],
      {key:'$free', label:'Unassigned', type:'number', value:r => {
        const a = ReportInventory.num(r.Assigned), t = ReportInventory.num(r.Total);
        return a == null || t == null ? '' : String(t - a);
      }}],
    signals: () => [['unused','Unassigned seats', r => ReportInventory.num(r.Total) > ReportInventory.num(r.Assigned)]]},
  {id:'outside', label:'Outside activity', file:'11d-Outside-Activity.csv', section:'Email', keep: r => r.RecordType !== 'Coverage',
    columns:[{key:'OutsideParty', label:'Outside party', value: r => r.OutsideParty || 'Not recorded'},['Activity','Activity'],['Account','Account'],
      {key:'$item', label:'What', value:outsideItem},{key:'$amount', label:'Amount', type:'number', value:outsideAmount, sortValue: r => r.Events},
      ['LastSeen','Last seen','date'],['FirstSeen','First seen','date','hidden'],['Files','Files','number','hidden'],['Detail','Detail','text','hidden']],
    facets:['Activity'],
    signals: (model, all) => outsideActivity.map(([type, activity]) => {
      const read = outsideRead(all, activity);
      const days = read ? 'Last ' + read.Days + ' days' : '';
      return [type, activity, r => r.RecordType === type, undefined, false, !read || read.State === 'Not collected' ? {missing:'Not collected'}
        : {note: days + (read.State !== 'Complete' ? ', partly read' : type === 'Forward' ? ', without older inbox rules' : '')}];
    }),
    notice: OutsideRules, about: OutsideCoverage},
];

const inventoryPageSizes = [25, 50, 100, 250];
const inventoryColumn = c => Array.isArray(c) ? {key:c[0], label:c[1], type:c[2] || 'text', hidden:c[3] === 'hidden'} : {type:'text', ...c};

// Inbox rules older than the audit log are known only to the compromise check, so its result is linked.
function OutsideRules({model, navigate}) {
  const found = model.indicators.find(row => /^IOC-INBOXRULE-001\b/i.test(row.checkId) && row.status === 'Fail');
  return found ? <p>The compromise checks found inbox rules that send mail outside. Some may be too old for this list.{' '}
    <button className="shell-link" onClick={() => navigate('briefing', {brief:'hunt'})}>See each rule and the mail delivered</button></p> : null;
}
// Zero means nothing only where the period was read in full, so each activity says what was read.
function OutsideCoverage({rows}) {
  const read = outsideActivity.map(([, activity]) => outsideRead(rows, activity)).filter(Boolean);
  return <details className="inv-coverage" open={read.some(r => r.State !== 'Complete')}>
    <summary>What was read</summary>
    <dl className="assess-fields">{read.map(r => <div key={r.Activity}><dt>{r.Activity}</dt>
      <dd>{r.State === 'Complete' ? 'Read in full, last ' + r.Days + ' days.' : r.State === 'Partial' ? 'Partly read, last ' + r.Days + ' days.' : r.State + '.'} {r.Detail}</dd></div>)}</dl>
    <p className="muted">Files copied after a normal download, and what an app read, are not in these records.</p>
  </details>;
}

// A count that filters the table. A null count means its source was not loaded, which is not the same as zero.
function InventoryTile({label, count, level, note, missing:reason = 'Not loaded', active, onClick}) {
  const missing = count == null;
  return <button className="inv-tile" data-level={count ? level : undefined} aria-pressed={active} disabled={!count && !active} onClick={onClick}>
    <strong>{missing ? '—' : count.toLocaleString()}</strong><span>{label}</span>{(missing || note) && <small>{missing ? reason : note}</small>}</button>;
}

// One table for every dataset. Quick filters combine with OR, facets with AND.
function InventoryTable({id, title, preferences, setPreferences, rows, columns, facets = [], signals = [], navigate, src, detail, told = [], toolbar, exportExtra, initial, picked: shared, onPick}) {
  const [query, setQuery] = useState('');
  // A parent can own the quick filters so its summary tiles and the table stay in step.
  const [own, setOwn] = useState(() => initial?.signals || []);
  const picked = shared ?? own;
  const setPicked = onPick ?? setOwn;
  const [filters, setFilters] = useState({});
  const [sort, setSort] = useState(null);
  const [page, setPage] = useState(0);
  const [size, setSize] = useState(inventoryPageSizes[0]);
  const [open, setOpen] = useState(initial?.open ?? null);
  const [hidden, setHidden] = useState(() => columns.filter(c => c.hidden).map(c => c.key));
  const visibleColumns = columns.filter((c, i) => i === 0 || !hidden.includes(c.key));
  const [dragWidths, setDragWidths] = useState(null);
  const widths = dragWidths || preferences.inventoryWidths[id] || {};
  const setWidths = next => setPreferences(p => ({inventoryWidths:{...p.inventoryWidths, [id]:next}}));
  // The browser sizes the columns until the first resize fixes them.
  const sized = visibleColumns.some(c => widths[c.key]);
  const width = c => widths[c.key] || ExploreColumn.width(c.key);
  // Signals marked as summary-only filter the table but are offered by the parent, not repeated here.
  const counts = useMemo(() => signals.filter(sig => !sig[4]).map(([id, label, test, level, , extra]) =>
    ({id, label, count:extra?.missing ? null : rows.filter(test).length, level, ...extra})), [rows, signals]);
  const choices = useMemo(() => Object.fromEntries(facets.map(f => {
    const values = new Map();
    for (const row of rows) {
      const v = ReportInventory.shown(f, row) || '(blank)';
      values.set(v, (values.get(v) || 0) + 1);
    }
    return [f.key, [...values].sort(([a],[b]) => ReportInventory.collator.compare(a, b))];
  })), [rows, facets]);
  const results = useMemo(() => {
    const search = query.trim().toLowerCase();
    const tests = signals.filter(([id]) => picked.includes(id)).map(s => s[2]);
    const out = rows.filter(row => (!tests.length || tests.some(t => t(row))) &&
      facets.every(f => !filters[f.key] || (ReportInventory.shown(f, row) || '(blank)') === filters[f.key]) &&
      (!search || columns.some(c => ReportInventory.shown(c, row).toLowerCase().includes(search))));
    if (sort) {
      const column = columns.find(c => c.key === sort.key);
      const cmp = ReportInventory.compare(column?.type);
      const key = column?.sortValue || (row => ReportInventory.value(column, row));
      if (column) out.sort((a, b) => cmp(key(a), key(b)) * (sort.desc ? -1 : 1));
    }
    return out;
  }, [rows, query, picked, filters, sort, columns, facets, signals]);
  const pages = size ? Math.ceil(results.length / size) : 1;
  const at = Math.min(page, Math.max(0, pages - 1));
  const shown = usePrintPage(at,size);
  const visible = shown.size ? results.slice(shown.page * shown.size, (shown.page + 1) * shown.size) : results;
  const reset = fn => (...args) => { setPage(0); fn(...args); };
  const toggle = reset(id => setPicked(p => p.includes(id) ? p.filter(x => x !== id) : [...p, id]));
  function exportRows() {
    const extra = exportExtra || {headers:[], cells:() => []};
    ReportAssessment.download(ReportAssessment.csv([...columns.map(c => c.label), ...extra.headers],
      results.map(row => [...columns.map(c => ReportInventory.shown(c, row)), ...extra.cells(row)])),
      'Inventory-' + title.replace(/[^A-Za-z0-9]+/g, '-') + '.csv');
  }
  const filtered = query || picked.length || Object.values(filters).some(Boolean);
  return <>
    {!!counts.length && <div className="inv-tiles inv-quick" role="group" aria-label={title + ' quick filters'}>
      {counts.map(({id, ...tile}) => <InventoryTile key={id} {...tile} active={picked.includes(id)} onClick={() => toggle(id)}/>)}
    </div>}
    <div className="flex assess-tools inv-tools">
      <input type="search" value={query} placeholder={'Search ' + ReportInventory.lower(title)} aria-label={'Search ' + title}
        onChange={e => reset(setQuery)(e.target.value)}/>
      {facets.map(f => <label key={f.key}><span className="sr">{f.label}</span>
        <select aria-label={f.label} value={filters[f.key] || ''} onChange={e => reset(setFilters)({...filters, [f.key]:e.target.value})}>
          <option value="">{f.label} · All</option>
          {choices[f.key].map(([v, n]) => <option key={v} value={v}>{v} ({n})</option>)}
        </select></label>)}
      {toolbar}
      <button className="btn" disabled={!results.length} onClick={exportRows}>Export {filtered ? 'matching' : 'all'} rows</button>
      {filtered && <button className="shell-link" onClick={() => {
        setQuery(''); setPicked([]); setFilters({}); setPage(0);
      }}>Clear filters</button>}
    </div>
    <div className="flex inv-meta">
      <p className="muted" aria-live="polite">{results.length.toLocaleString()} of {rows.length.toLocaleString()} records</p>
      {columns.length > 4 && <details className="inv-columns">
        <summary>Columns · {visibleColumns.length} of {columns.length}</summary>
        <div className="assess-options">{columns.slice(1).map(c => <label key={c.key}>
          <input type="checkbox" checked={!hidden.includes(c.key)}
            onChange={() => setHidden(h => h.includes(c.key) ? h.filter(k => k !== c.key) : [...h, c.key])}/>{c.label}
        </label>)}</div>
        <p className="muted">Exports include every column. {sized && <button className="shell-link" onClick={() => setWidths({})}>Reset column widths</button>}</p>
      </details>}
    </div>
    <TableWrap className="assess-table inv-table" tabIndex={0} role="region" aria-label={title}>
      <table data-sized={sized || undefined} style={sized ? {width:visibleColumns.reduce((n, c) => n + width(c), 0)} : undefined}>
        {sized && <colgroup>{visibleColumns.map(c => <col key={c.key} style={{width:width(c)}}/>)}</colgroup>}
        <thead><tr>{visibleColumns.map(c => <th key={c.key} scope="col"
          aria-sort={sort?.key === c.key ? sort.desc ? 'descending' : 'ascending' : 'none'}>
          {c.sortable === false ? c.label : <button className="shell-link" onClick={() =>
            setSort(sort?.key === c.key && !sort.desc ? {key:c.key, desc:true} : sort?.key === c.key ? null : {key:c.key, desc:false})}>
            {c.label} <span aria-hidden="true">{sort?.key === c.key ? sort.desc ? '↓' : '↑' : '↕'}</span></button>}
          <ExploreResizer auto field={c.key} fields={visibleColumns.map(v => v.key)} label={c.label} widths={widths}
            setWidths={setDragWidths} commit={setWidths}/>
        </th>)}</tr></thead>
        <tbody>{visible.map(row => {
          const expanded = open === row.$ordinal;
          return <React.Fragment key={row.$ordinal}>
            <tr aria-current={expanded || undefined}>{visibleColumns.map((c, i) => <td key={c.key} data-type={c.type}>
              {i === 0 ? <button className="shell-link" aria-expanded={expanded} onClick={() => setOpen(expanded ? null : row.$ordinal)}>
                {ReportInventory.shown(c, row) || '(no name)'}</button>
                : c.render ? c.render(row) : ReportInventory.shown(c, row) || <span className="muted">—</span>}
            </td>)}</tr>
            {expanded && <tr className="inv-detail"><td colSpan={visibleColumns.length}><div className="inv-record">
              {detail?.(row)}
              {src && <><AssessmentFields values={Object.fromEntries(Object.entries(row).filter(([k]) => !k.startsWith('$') && !told.includes(k)))}
                labels={Object.fromEntries(src.headers.map(h => [h, h]))}/>
              <button className="shell-link" onClick={() => navigate('assessment', {tab:'sources', sourceId:src.sourceId, ordinal:row.$ordinal})}>
                View source record {row.$ordinal} · {src.fileName} →</button></>}
            </div></td></tr>}
          </React.Fragment>;
        })}</tbody>
      </table>
    </TableWrap>
    <PrintLimit total={results.length}/>
    <AssessmentPager page={at} size={size} length={results.length} onPage={setPage} sizes={inventoryPageSizes}
      onSize={n => { setPage(0); setSize(n); }}/>
  </>;
}

function InventorySource({model, set, src, local, error, refresh}) {
  const [message, setMessage] = useState('');
  async function attach(e) {
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;
    try {
      ReportAssessment.attached(model).set(src.sourceId, await ReportAssessment.verify(src, file));
      setMessage('Verified against this run’s SHA-256 hash.');
      refresh();
    } catch (err) { setMessage(err.message); }
  }
  if (!src) return <div className="card"><h2>{set.label} not collected</h2>
    <p>This run has no {set.file} source. Include <code>-Section {set.section}</code> in the next assessment
      {set.section === 'Inventory' ? ' (opt-in, not part of the default sections)' : ''} and generate a Full report to browse it here.</p></div>;
  if (['Missing','Unreadable'].includes(src.state)) return <div className="card"><h2>{set.label} unavailable</h2>
    <p>The run lists {src.fileName}, but the file was {src.state.toLowerCase()} when this report was generated. Check the collection status.</p></div>;
  if (src.state === 'Empty') return <div className="card"><h2>No {ReportInventory.lower(set.label)} recorded</h2><p>{src.fileName} has no records.</p></div>;
  return <div className="card">
    <h2>{set.label} · original records are not embedded in this copy</h2>
    {error && <p className="shell-warning">{error}</p>}
    {src.state === 'Excluded' ? <p>{src.exclusionReason || 'This source was excluded from the report.'}</p> :
      src.canAttach ? <label>Choose the original {src.fileName} to verify it locally. Nothing is uploaded.
        <input type="file" accept=".csv" onChange={attach}/></label> :
        <p>A Full report or a source with a recorded hash is required. Current state: {src.state}.</p>}
    {message && <p role="status">{message}</p>}
    {local && <p className="muted">Verified local file. Reloading discards it.</p>}
  </div>;
}

// A link can name the exact records it is about. Only those are listed, under the
// statement that led here, and a single record opens straight away.
function InventoryFocus({focus, rows, set, navigate, children}) {
  const wanted = useMemo(() => {
    const ids = new Set(focus.ordinals);
    return rows.filter(row => ids.has(row.$ordinal));
  }, [rows, focus]);
  return <>
    <div className="card inv-focus">
      <div><div className="eyebrow">{focus.from || 'From the Briefing'}</div><h2>{focus.title}</h2>
        <p>Showing {wanted.length.toLocaleString()} of {rows.length.toLocaleString()} records in {set.label}.</p></div>
      <button className="btn" onClick={() => navigate('inventory', {tab:set.id})}>Show all {ReportInventory.lower(set.label)}</button>
    </div>
    {children({rows:wanted, initial:{open:wanted.length === 1 ? wanted[0].$ordinal : null}})}
  </>;
}
// Bring the columns that explain the link next to the name and tuck the rest away.
function inventoryFocusColumns(columns, focus, keys) {
  if (!focus) return columns;
  const at = c => keys.includes(c.key) ? keys.indexOf(c.key) : keys.length;
  return [columns[0], ...columns.slice(1).map(c => ({...c, hidden:!keys.includes(c.key)})).sort((a, b) => at(a) - at(b))];
}

function InventoryDataset({model, route, navigate, set, preferences, setPreferences}) {
  const [revision, refresh] = React.useReducer(n => n + 1, 0);
  const src = ReportInventory.source(model, set.file);
  const {rows:all, local, error} = useMemo(() => ReportInventory.records(model, src), [model.data, src?.sourceId, revision]);
  const rows = useMemo(() => set.keep ? all?.filter(set.keep) : all, [all, set]);
  const columns = useMemo(() => rows ? set.columns.map(inventoryColumn)
    .filter(c => c.value || src.headers.includes(c.key)) : [], [rows, set]);
  const facets = useMemo(() => columns.filter(c => set.facets?.includes(c.key)), [columns, set]);
  const signals = useMemo(() => set.signals && all ? set.signals(model, all) : [], [set, model.data, all]);
  if (!rows) return <InventorySource {...{model, set, src, local, error, refresh}}/>;
  return <>
    {local && <p className="muted">Verified local file. Reloading discards its contents. <button className="shell-link" onClick={() => {
      ReportAssessment.attached(model).delete(src.sourceId); refresh();
    }}>Detach file</button></p>}
    {!route.focus && set.notice && <set.notice {...{model, navigate, rows}}/>}
    {route.focus ? <InventoryFocus {...{focus:route.focus, rows, set, navigate}}>
      {focused => <InventoryTable id={set.id} title={set.label} {...{preferences, setPreferences, columns, facets, navigate, src, detail:set.detail, told:set.told}} {...focused}/>}
    </InventoryFocus> : <InventoryTable key={set.id} id={set.id} title={set.label} {...{preferences, setPreferences, rows, columns, facets, signals, navigate, src, detail:set.detail, told:set.told}}/>}
    {!route.focus && set.about && <set.about rows={all}/>}
  </>;
}

function InventoryPage(props) {
  const {model, route, navigate} = props;
  const {inventory:available} = reportSections(model);
  const {set} = available.find(item => item.set.id === route.tab) || available[0];
  const tab = set.id;
  // A focused list starts fresh, so no filter from an earlier visit can hide it.
  const key = tab + (route.focus ? ':' + route.focus.ordinals.join() : '');
  return <section className="assess inv" aria-label="Inventory">
    <div className="inv-head">
      <h1>Inventory</h1>
      <p className="assess-note">Browse the accounts, groups, devices and resources this assessment collected. Every row links to its source record.
        Counts reflect the tenant at collection time.</p>
    </div>
    <div className="flex assess-tabs" role="group" aria-label="Inventory type">
      {available.map(({set, src}) => <button key={set.id} className="shell-link" aria-pressed={set.id === tab}
        onClick={() => navigate('inventory', {tab:set.id})}>
        {set.label}<span className="inv-count">{(set.joined ? ReportOutside.build(model).length : ReportInventory.count(model, src, set.keep))?.toLocaleString() ?? '—'}</span>
      </button>)}
    </div>
    {set.id === 'users' ? <InventoryAccounts key={key} {...props} set={set}/> : set.joined ? <OutsideAccess key={key} {...props} set={set}/> : <InventoryDataset key={key} {...props} set={set}/>}
  </section>;
}

reportViews.inventory = InventoryPage;
