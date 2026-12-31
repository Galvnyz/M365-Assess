// What an app permission lets the app do, in plain words. The two strongest groups follow
// controls/tier0-permissions.json (Tier 0 and Tier 1), and a test keeps the names in step.
// Each effect completes the sentence "The app can ...", strongest first within its group.
const ReportPermissions = (() => {
  const kinds = {
    role:     {level:'critical', label:'Administers the tenant'},
    takeover: {level:'critical', label:'Could take over the tenant'},
    lockout:  {level:'critical', label:'Could lock everyone out'},
    data:     {level:'high', label:'Can change anyone’s mail, chats or files'},
    send:     {level:'high', label:'Can send mail as anyone'},
    read:     {level:'medium', label:'Can read anyone’s mail, chats or files'},
    write:    {level:'low', label:'Can change other data'},
    other:    {level:'info', label:'Other permissions'},
    user:     {level:'info', label:'Acts for signed-in users'},
    none:     {level:'info', label:'No permissions'},
  };
  const order = Object.keys(kinds);
  const known = new Map();
  const add = (kind, effect, names) => names.split(' ').forEach(name => known.set(name.toLowerCase(), {kind, effect, rank:known.size}));
  add('takeover', 'give any account any admin role', 'RoleManagement.ReadWrite.Directory RoleAssignmentSchedule.ReadWrite.Directory');
  add('takeover', 'make any account eligible for any admin role', 'RoleEligibilitySchedule.ReadWrite.Directory');
  add('takeover', 'give itself any other permission', 'AppRoleAssignment.ReadWrite.All');
  add('takeover', 'sign in as any other app and use its permissions', 'Application.ReadWrite.All Application.ReadUpdate.All');
  add('takeover', 'loosen the consent rules to get more permissions', 'Policy.ReadWrite.PermissionGrant');
  add('takeover', 'add a sign-in method to any account and sign in as that person',
    'UserAuthenticationMethod.ReadWrite.All UserAuthMethod-TAP.ReadWrite.All UserAuthMethod-Phone.ReadWrite.All UserAuthMethod-QR.ReadWrite.All UserAuthMethod-HardwareOATH.ReadWrite.All');
  add('takeover', 'add a sign-in service it controls and sign in as anyone', 'Domain.ReadWrite.All');
  add('takeover', 'add anyone to groups that hold admin roles', 'PrivilegedAccess.ReadWrite.AzureADGroup PrivilegedAssignmentSchedule.ReadWrite.AzureADGroup PrivilegedEligibilitySchedule.ReadWrite.AzureADGroup');
  add('takeover', 'change admin role assignments through an older interface', 'PrivilegedAccess.ReadWrite.AzureAD PrivilegedAccess.ReadWrite.AzureResources');
  add('takeover', 'change users, groups and most other directory data', 'Directory.ReadWrite.All');
  add('takeover', 'add anyone to groups, and so to the access that groups give', 'Group.ReadWrite.All GroupMember.ReadWrite.All');
  add('takeover', 'run scripts on managed devices, including those of administrators', 'DeviceManagementScripts.ReadWrite.All DeviceManagementConfiguration.ReadWrite.All');
  add('takeover', 'give anyone control of managed devices', 'DeviceManagementRBAC.ReadWrite.All');
  add('takeover', 'reset passwords', 'User-PasswordProfile.ReadWrite.All');
  add('takeover', 'sign in as the apps it owns and use their permissions', 'Application.ReadWrite.OwnedBy');
  add('takeover', 'change access packages so that they give access without approval', 'EntitlementManagement.ReadWrite.All');
  add('takeover', 'remove MFA and approval from activating admin roles', 'RoleManagementPolicy.ReadWrite.Directory RoleManagementPolicy.ReadWrite.AzureADGroup');
  add('takeover', 'add a trusted certificate and sign in as anyone, where certificate sign-in is on', 'Organization.ReadWrite.All');
  add('takeover', 'turn on weaker sign-in methods', 'Policy.ReadWrite.AuthenticationMethod');
  add('takeover', 'change user accounts, which can also put them into groups that fill by rule', 'User.ReadWrite.All SignInIdentifier.ReadWrite.All');
  add('takeover', 'lift the protection of restricted admin accounts', 'AdministrativeUnit.ReadWrite.All');
  add('takeover', 'change partner access to customer tenants', 'DelegatedAdminRelationship.ReadWrite.All');
  add('takeover', 'hand control of cloud groups to on-premises Active Directory', 'Group-OnPremisesSyncBehavior.ReadWrite.All');
  add('takeover', 'change how accounts are synced', 'Synchronization.ReadWrite.All');
  add('lockout', 'turn off Conditional Access, or block everyone with it', 'Policy.ReadWrite.ConditionalAccess');
  add('lockout', 'turn off every account', 'User.EnableDisableAccount.All');
  add('lockout', 'delete every account', 'User.DeleteRestore.All');
  add('lockout', 'mark every account as compromised, which can block sign-in', 'SecurityIdentitiesActions.ReadWrite.All');
  add('data', 'open and change every mailbox', 'full_access_as_app');
  add('data', 'read, change and delete mail in every mailbox', 'Mail.ReadWrite Mail-Advanced.ReadWrite.All');
  add('data', 'read, change and delete everything in every mailbox', 'MailboxItem.ReadWrite.All');
  add('data', 'export everything from every mailbox and import items into it', 'MailboxItem.ImportExport.All');
  add('data', 'control every SharePoint site and its files', 'Sites.FullControl.All AllSites.FullControl');
  add('data', 'read, change and delete every file', 'Files.ReadWrite.All');
  add('data', 'read and change everything in every SharePoint site', 'Sites.ReadWrite.All Sites.Manage.All AllSites.Manage AllSites.Write');
  add('data', 'read and change every Teams chat', 'Chat.ReadWrite.All');
  add('data', 'read and change every OneNote notebook', 'Notes.ReadWrite.All');
  add('data', 'change the settings and mail rules of every mailbox', 'MailboxSettings.ReadWrite');
  add('data', 'read and change every calendar', 'Calendars.ReadWrite');
  add('data', 'read and change the contacts in every mailbox', 'Contacts.ReadWrite');
  add('send', 'send mail as anyone', 'Mail.Send');
  add('read', 'read mail in every mailbox', 'Mail.Read');
  add('read', 'read everything in every mailbox', 'MailboxItem.Read.All');
  add('read', 'export everything from every mailbox', 'MailboxItem.Export.All');
  add('read', 'read every file', 'Files.Read.All');
  add('read', 'read everything in every SharePoint site', 'Sites.Read.All');
  add('read', 'read every Teams chat', 'Chat.Read.All ChatMessage.Read.All');
  add('read', 'read the messages in every Teams channel', 'ChannelMessage.Read.All');
  add('read', 'read the transcripts of every Teams meeting', 'OnlineMeetingTranscript.Read.All');
  add('read', 'open the recordings of every Teams meeting', 'OnlineMeetingRecording.Read.All');
  add('read', 'read what everyone asked Microsoft 365 Copilot, with the answers', 'AiEnterpriseInteraction.Read.All');
  add('read', 'read every OneNote notebook', 'Notes.Read.All');

  const text = v => String(v ?? '').trim();
  const split = v => text(v).split(';').map(text).filter(Boolean);
  const plural = (n, one, many = one + 's') => n.toLocaleString() + ' ' + (n === 1 ? one : many);
  const joined = parts => parts.length < 3 ? parts.join(' and ') : parts.slice(0, -1).join(', ') + ' and ' + parts.at(-1);
  // The inventory marks permissions of the older Exchange and SharePoint interfaces. They reach
  // mail and files too, but nothing in the directory: SharePoint's User.ReadWrite.All is about profiles.
  const older = / \((Exchange|SharePoint) Online\)$/;
  function read(name) {
    const hit = known.get(name.replace(older, '').toLowerCase());
    const {kind, effect = '', rank = known.size} = hit && !(older.test(name) && ['takeover', 'lockout'].includes(hit.kind)) ? hit
      : {kind:/ReadWrite|FullControl|\.(Manage|Write|Create|Delete|Send)\b/i.test(name) ? 'write' : 'other'};
    return {name, kind, effect, rank, level:kinds[kind].level};
  }
  const list = names => [].concat(names || []).map(read).sort((a, b) => order.indexOf(a.kind) - order.indexOf(b.kind) || a.rank - b.rank || (a.name < b.name ? -1 : 1));
  const groups = names => order.map(kind => ({kind, ...kinds[kind], items:list(names).filter(p => p.kind === kind)})).filter(g => g.items.length);
  const say = p => p.effect + ' (' + p.name + ')';

  // The strongest thing an app can do, and why. A role is held today. A permission is a way to get there.
  const cache = new WeakMap();
  function app(row) {
    if (cache.has(row)) return cache.get(row);
    const roles = split(row.DirectoryRoles), admin = roles.filter(role => !ReportReach.reader(role));
    const items = list(split(row.ApplicationPermissions)), top = items[0];
    // Without the names, the tier that the collector recorded still says how strong they are.
    const tier = {'tier 0':'takeover', 'tier 1':'data', other:'other', 'delegated only':'user', none:'none'}[text(row.PermissionTier).toLowerCase()];
    const kind = admin.length ? 'role' : top?.kind || tier;
    const same = items.filter(p => p.kind === kind).length - 1;
    // A role is held today, and a permission may lead further than the role does, so both are said (#1410).
    const further = kind === 'role' && ['takeover', 'lockout'].includes(top?.kind) ? top : null;
    const why = !kind ? '' : kind === 'role' ? 'holds ' + joined(admin) + (further ? ', and can ' + say(further) : '')
      : top?.effect ? 'can ' + say(top) + (same ? ', and has ' + plural(same, 'more permission') + ' like it' : '')
      : kind === 'takeover' ? 'has an app permission that is a known way to take over a tenant'
      : kind === 'data' ? 'has an app permission that reaches everyone’s mail, chats or files'
      : roles.length ? 'holds only ' + joined(roles)
      : kind === 'user' ? 'acts only for people who signed in to it, within their own rights'
      : kind === 'none' ? 'has no permissions' : 'has no permission that this report knows as dangerous';
    const result = {kind:kind || '', ...(kinds[kind] || {level:'info', label:''}), why, roles, admin, high:['role', 'takeover', 'lockout', 'data', 'send', 'read'].includes(kind),
      off:!!text(row.Enabled) && !ReportInventory.yes(row.Enabled)};
    cache.set(row, result);
    return result;
  }
  return {kinds, known, read, list, groups, say, app, split, plural};
})();

// A permission name breaks after a dot when it does not fit.
function PermissionName({name, level}) {
  return <code className="perm" data-level={level}>{name.split(/(?<=\.)/).map((part, i) => <React.Fragment key={i}>{i > 0 && <wbr/>}{part}</React.Fragment>)}</code>;
}

// Text that names permissions, with each dangerous one in the color of its level. The words around it say why.
function PermissionText({text}) {
  return String(text ?? '').split(/([\w-]+(?:[._][\w-]+)+)/).map((part, i) => i % 2 && ReportPermissions.known.has(part.toLowerCase())
    ? <PermissionName key={i} name={part} level={ReportPermissions.read(part).level}/> : part);
}

function PermissionLevel({level, children}) {
  return <strong className="perm-level" data-level={level}>{children}</strong>;
}

// Permissions of one level, each with what it allows. The rest are names only.
function PermissionGroup({level, label, items, children}) {
  return <section>
    <PermissionLevel level={level}>{label}</PermissionLevel>
    {items[0].effect ? <ul className="perm-effects">{items.map(p => <li key={p.name}><PermissionName name={p.name} level={level}/><span>Can {p.effect}</span></li>)}</ul>
      : <ul className="perm-names">{items.map(p => <li key={p.name}><PermissionName name={p.name}/></li>)}</ul>}
    {children}
  </section>;
}

// Everything an app may do, strongest first: roles, its own permissions, then what it does for people who sign in.
// The brief form folds away what is neither dangerous nor needed to understand the access.
function AppAccess({row, heading, brief}) {
  const {admin, roles, off, kind, why} = ReportPermissions.app(row);
  const groups = ReportPermissions.groups(ReportPermissions.split(row.ApplicationPermissions));
  const told = groups.filter(g => g.items[0].effect), rest = groups.filter(g => !g.items[0].effect);
  const scopes = ReportPermissions.list(ReportPermissions.split(row.DelegatedPermissions));
  const strong = scopes.filter(p => ['takeover', 'lockout'].includes(p.kind));
  const users = Number(row.UserConsents) || 0;
  const {plural} = ReportPermissions;
  const people = plural(users, 'person', 'people');
  const names = <ul className="perm-names">{scopes.map(p => <li key={p.name}><PermissionName name={p.name} level={strong.includes(p) ? 'medium' : undefined}/></li>)}</ul>;
  const more = rest.reduce((n, g) => n + g.items.length, 0);
  const others = rest.map(g => <PermissionGroup key={g.kind} {...g}/>);
  const fold = (count, content) => brief ? <details><summary>{plural(count, 'other permission')}</summary>{content}</details> : content;
  return <div className="perm-access">
    {heading && <h3>{heading}</h3>}
    {off && <p><strong>Turned off.</strong> The app can’t sign in until someone turns it on again.</p>}
    {admin.length > 0 && <section><PermissionLevel level="critical">{ReportPermissions.kinds.role.label}</PermissionLevel><p>It holds {admin.length === 1 ? 'this role' : 'these roles'} today: {admin.join(', ')}.</p></section>}
    {roles.length > admin.length && <p>Reader roles: {roles.filter(role => !admin.includes(role)).join(', ')}.</p>}
    {told.map(g => <PermissionGroup key={g.kind} {...g}>{g.kind === 'takeover' && <small>These are known ways to gain control. Some also need a certain setting or group.</small>}</PermissionGroup>)}
    {told.some(g => g.items.some(p => /mail|calendar|contact|full_access/i.test(p.name))) && <p><small>Exchange can limit an app to some mailboxes. This report does not read that limit.</small></p>}
    {!groups.length && !admin.length && why && kind !== 'user' && <p>It {why}.</p>}
    {more > 0 && fold(more, others)}
    {(scopes.length > 0 || users > 0) && <section>
      <PermissionLevel level={strong.length ? 'medium' : 'info'}>{ReportPermissions.kinds.user.label}</PermissionLevel>
      <p>Only for people who signed in to it, and never beyond their own rights.
        {strong.length > 0 && <> If an administrator signs in, <PermissionText text={strong.map(p => p.name).join(' and ')}/> {strong.length === 1 ? 'lets' : 'let'} it change the tenant as that administrator.</>}
        {' '}{scopes.length ? 'Allowed for everyone' + (users ? ', and ' + people + ' allowed more for themselves' : '') + (brief ? '.' : ':') : people + ' allowed it for themselves.'}</p>
      {scopes.length > 0 && (brief ? <details><summary>{plural(scopes.length, 'permission')} for signed-in users</summary>{names}</details> : names)}
    </section>}
  </div>;
}

// The strongest access of an app with the reason under it, so that nobody has to open the record to understand it.
function AppHighest({row}) {
  const {level, label, why, off} = ReportPermissions.app(row);
  if (!label) return <span className="muted">—</span>;
  return <div className="perm-cell"><PermissionLevel level={off ? 'info' : level}>{label}</PermissionLevel>{off && <small> turned off</small>}
    <small className="perm-why"><PermissionText text={why.charAt(0).toUpperCase() + why.slice(1)}/>.</small></div>;
}
