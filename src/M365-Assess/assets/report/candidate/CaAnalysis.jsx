// Configuration analysis only. Never mutate findings, infer group membership,
// combine partial policies into universal coverage or use policy names as keys.
const CaAnalysis = (() => {
  const clients = {browser:'Browser', mobileAppsAndDesktopClients:'Mobile & desktop',
    exchangeActiveSync:'ActiveSync', other:'Other legacy'};
  const extraControls = {approvedApplication:'Approved client app', compliantApplication:'App protection',
    passwordChange:'Password change', terms:'Terms of use', custom:'Custom control'};
  const protections = {mfa:'MFA', strength:'Authentication strength', compliantDevice:'Compliant device',
    domainJoinedDevice:'Hybrid joined device', ...extraControls, session:'Session controls', block:'Block access'};
  const states = {enabled:'Enabled', enabledForReportingButNotEnforced:'Report-only', disabled:'Disabled'};
  const audiences = ['Users','Groups','Roles'];
  const text = x => typeof x === 'string' && !!x.trim();
  const array = x => Array.isArray(x) && x.every(text);
  const same = (a,b) => String(a).toLowerCase() === String(b).toLowerCase();
  const has = (xs,x) => xs.some(v => same(v,x));
  const all = xs => has(xs,'all');
  // Office 365 explicitly contains SharePoint Online. Avoid assuming that
  // selecting the whole suite is equivalent to selecting this one member.
  const sharePointId = '00000003-0000-0ff1-ce00-000000000000';
  const targetsApp = (ids,id) => all(ids) || has(ids,id) || (same(id,sharePointId) && has(ids,'Office365'));
  const unknownGroup = id => !has(['All','Office365','MicrosoftAdminPortals'],id) &&
    !/^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(id);
  function appsIntersect(a,b) {
    if (all(a.excludeApps) || all(b.excludeApps)) return false;
    if (all(a.includeApps) && all(b.includeApps)) return true;
    return [...a.includeApps,...b.includeApps].some(id => !same(id,'All') &&
      targetsApp(a.includeApps,id) && targetsApp(b.includeApps,id) &&
      !targetsApp(a.excludeApps,id) && !targetsApp(b.excludeApps,id));
  }
  const ids = ['includeApps','excludeApps','clients','platforms','excludePlatforms','locations','excludeLocations',
    'signInRisk','userRisk','controls','terms','custom','contexts','userActions'];
  const fields = audiences.flatMap(k => ['include'+k,'exclude'+k]);
  const clientKeys = Object.keys(clients);
  const legacy = client => client === 'exchangeActiveSync' || client === 'other';
  // Basic authentication cannot satisfy these checks. This is separate
  // from a policy whose actual grant is "block".
  const unsupported = (client,key) => legacy(client) &&
    ['mfa','strength','compliantDevice','domainJoinedDevice'].includes(key);
  const isObject = x => !!x && typeof x === 'object' && !Array.isArray(x);
  function decode(row, index) {
    let d;
    try { d = JSON.parse(row.PolicyDetails); } catch { return null; }
    if (d?.version !== 1 || !text(d.id) || !text(row.DisplayName) || !Object.hasOwn(states,row.State) ||
      !fields.every(k => array(d.assignments?.[k])) || !ids.every(k => array(d[k])) ||
      !isObject(d.restrictions) || !Array.isArray(d.labels) ||
      !d.labels.every(r => text(r?.id) && text(r?.name)) || (d.strength != null && !text(d.strength))) return null;
    const a = d.assignments;
    const included = audiences.flatMap(kind => a['include'+kind].filter(v => !same(v,'None')).map(id => ({kind,id})));
    const excluded = audiences.flatMap(kind => a['exclude'+kind].map(id => ({kind,id})));
    if (d.includeGuests) included.push({kind:'Guests',id:'Guest or external users'});
    if (d.excludeGuests) excluded.push({kind:'Guests',id:'Guest or external users'});
    for (const ref of [...included,...excluded]) {
      if (ref.kind === 'Users' && same(ref.id,'GuestsOrExternalUsers')) ref.kind = 'Guests';
    }
    for (const kind of ['Apps','Locations','Platforms']) {
      for (const id of d['exclude'+kind]) excluded.push({kind,id});
    }
    const controls = [...d.controls];
    if (d.strength) controls.push('strength');
    const choices = controls.length + d.terms.length + d.custom.length;
    const any = choices > 1 && !same(d.operator,'AND');
    const block = has(controls,'block');
    const knownMfa = /^00000000-0000-0000-0000-00000000000[234]$/.test(d.strengthId) || same(d.strengthRequirement,'mfa');
    const offers = key => key === 'session' ? !!row.SessionControls : key === 'terms' ? !!d.terms.length : key === 'custom' ? !!d.custom.length :
      has(controls,key) || (key === 'mfa' && knownMfa && !!d.strength);
    const optional = key => key !== 'session' && any && !(key === 'mfa' && knownMfa &&
      choices === 2 && has(controls,'mfa') && !!d.strength);
    const grant = [...controls.map(k => k === 'strength' ? d.strength :
      Object.hasOwn(protections,k) ? protections[k] : k),
      ...d.terms.map(() => 'Terms of use'),...d.custom.map(() => 'Custom control')].join(
        same(d.operator,'AND') ? ' AND ' : same(d.operator,'OR') ? ' OR ' : ' / ');
    const clientList = all(d.clients) || !d.clients.length ? clientKeys : clientKeys.filter(c => has(d.clients,c));
    return {d, a, included, excluded, block, grant, offers, optional, knownMfa, clientList, index,
      id:d.id, name:row.DisplayName, state:row.State, session:row.SessionControls || '',
      created:row.CreatedDateTime || '', modified:row.ModifiedDateTime || '',
      enabled:row.State === 'enabled', preview:row.State === 'enabledForReportingButNotEnforced',
      // User actions, authentication contexts and service principal policies
      // stay in the inventory. They cannot prove user-to-cloud-app coverage.
      appPolicy:!!included.length && !!d.includeApps.length && !d.contexts.length && !d.userActions.length,
      search:Object.values(row).join(' ').toLowerCase()};
  }

  function inventory(model) {
    const src = ReportAssessment.sources(model).find(s => s.fileName === '05-Conditional-Access.csv');
    const table = ReportAssessment.tableFor(model,src);
    const rows = table.rows;
    const names = new Map(), policies = [], seen = new Set();
    const label = id => same(id,sharePointId) ? 'SharePoint Online' :
      same(id,'Office365') ? 'Office 365' : names.get(id.toLowerCase()) || id;
    const result = {src,table,names,label,policies,complete:false};
    if (!rows?.length || !src.headers.includes('PolicyDetails') || new Set(src.headers).size !== src.headers.length) return result;
    rows.forEach((cells,i) => {
      const p = decode(Object.fromEntries(src.headers.map((h,j) => [h,cells[j]])),i);
      if (!p || seen.has(p.id.toLowerCase())) return;
      seen.add(p.id.toLowerCase());
      policies.push(p);
      for (const {id,name} of p.d.labels) names.set(id.toLowerCase(),name);
    });
    result.complete = src.status === 'Complete' && policies.length === rows.length;
    return result;
  }

  // A selected group or role represents the whole assignment, not a proven
  // list of members. Other memberships may still intersect that assignment.
  function scope(p, {kind,subject,app,platform,risk,userRisk,location,matches,assignment,
      label = id => id,describeMismatch = false} = {}) {
    const {a,d} = p;
    const reasons = [], exceptions = [];
    const names = ids => ids.slice(0,3).map(label).join(', ')+(ids.length > 3 ? ' and '+(ids.length-3)+' more' : '');
    if (!p.appPolicy) return null;
    const identity = assignment || matches?.get(p.id);
    if (identity?.status === 'Not targeted') return null;
    let out = subject && has(a['exclude'+kind],subject) ? 'Explicitly excluded from this policy' : '';
    if (identity?.status === 'Excluded') out = identity.note;
    if (!identity && !all(a.includeUsers) && !(subject && has(a['include'+kind],subject))) {
      if (kind === 'Users' && p.included.every(i => i.kind === 'Users' && !same(i.id,'GuestsOrExternalUsers'))) return null;
      reasons.push(subject ? 'Membership needs verification' : 'Selected identities');
    }
    for (const [name,include,exclude,value] of [
      ['apps',d.includeApps,d.excludeApps,app], ['platforms',d.platforms,d.excludePlatforms,platform],
    ]) {
      const matches = name === 'apps' ? targetsApp : has;
      if (value && matches(exclude,value)) out = 'Excluded '+name+' · '+label(value);
      if (name === 'apps' && same(value,sharePointId) && !out &&
          (exclude.some(unknownGroup) || (!matches(include,value) && include.some(unknownGroup)))) {
        reasons.push('Verify whether the resource grouping includes SharePoint Online');
        continue;
      }
      if (name === 'apps' && same(value,'Office365') && has(exclude,sharePointId))
        reasons.push('SharePoint Online excluded from the selected suite');
      if (include.length && !all(include)) {
        if (value && !matches(include,value)) return describeMismatch ?
          {outside:'Selected '+name.slice(0,-1)+' · '+label(value)+'. This policy targets '+names(include)+'.'} : null;
        if (!value) reasons.push('Selected '+name+' · '+names(include));
      }
    }
    for (const [levels,choice,name] of [[d.signInRisk,risk,'Sign-in risk'],[d.userRisk,userRisk,'User risk']]) {
      if (levels.length && !all(levels)) {
        if (choice && !has(levels,choice)) return describeMismatch ?
          {outside:name+' is set to '+choice+'. This policy targets '+levels.join(', ')+'.'} : null;
        if (!choice) reasons.push(name+' · '+levels.join(', '));
      }
    }
    // Different named locations may cover the same network.
    if (location && has(d.excludeLocations,location)) out = 'Excluded location · '+label(location);
    if (d.locations.length && !all(d.locations) && !has(d.locations,location))
      reasons.push((location ? 'Verify network overlap' : 'Selected locations')+' · '+names(d.locations));
    if (!d.clients.length) reasons.push('Client scope unavailable');
    reasons.push(...Object.keys(d.restrictions).map(ReportAssessment.label));
    for (const ex of p.excluded) {
      if (identity && (audiences.includes(ex.kind) || ex.kind === 'Guests')) continue;
      if ((ex.kind === 'Apps' && app) || (ex.kind === 'Platforms' && platform) ||
        (ex.kind === 'Users' && kind === 'Users' && !same(ex.id,'GuestsOrExternalUsers'))) continue;
      exceptions.push(ex);
    }
    return {reasons,exceptions,out,identity};
  }
  function cell(policies, key, client, filters, preview = false) {
    const results = [];
    for (const p of policies) {
      if ((!p.enabled && !p.preview) || !p.offers(key) || !p.clientList.includes(client)) continue;
      const match = scope(p,filters);
      if (!match) continue;
      const status = match.out ? 'Excluded' : p.preview && !preview ? 'Report-only' :
        match.identity?.status === 'Needs verification' ? 'Needs verification' :
        p.optional(key) ? 'Optional' : match.reasons.length ? 'Limited' :
        match.exceptions.length ? 'Exceptions' : 'Broad';
      results.push({p, ...match, status});
    }
    const order = ['Broad','Exceptions','Limited','Optional','Needs verification','Report-only','Excluded'];
    results.sort((a,b) => order.indexOf(a.status) - order.indexOf(b.status));
    return {key, client, results, status:results[0]?.status || 'No match'};
  }
  function intersect(a,b,x=[],y=[]) {
    const left = !a.length || all(a), right = !b.length || all(b);
    if (left && right) return true;
    return (left ? b : a).some(v => (left || right || has(b,v)) && !has(x,v) && !has(y,v));
  }
  function overlap(p,q) {
    if (!p.appPolicy || !q.appPolicy) return null;
    const a = p.d, b = q.d;
    const shared = p.clientList.filter(c => q.clientList.includes(c));
    if (!shared.length || !appsIntersect(a,b) ||
      !intersect(a.platforms,b.platforms,a.excludePlatforms,b.excludePlatforms) ||
      !intersect(a.signInRisk,b.signInRisk) || !intersect(a.userRisk,b.userRisk)) return null;
    for (const [one,two] of [[p,q],[q,p]]) {
      if (one.included.every(({kind,id}) => !same(id,'all') && kind !== 'Guests' &&
        (has(two.a['exclude'+kind],id) || has(one.a['exclude'+kind],id)))) return null;
    }
    const usersOnly = r => r.included.every(i => i.kind === 'Users' && !same(i.id,'GuestsOrExternalUsers'));
    if (usersOnly(p) && usersOnly(q) && !intersect(p.a.includeUsers,q.a.includeUsers,p.a.excludeUsers,q.a.excludeUsers)) return null;
    return shared;
  }
  // Compare the *excluded* slice. Testing the original policy intersection
  // would discard a second policy targeting exactly the excluded account.
  function alternatives({p,kind,id},active) {
    const identity = audiences.includes(kind);
    if (!p.appPolicy || (!identity && !['Apps','Platforms','Locations'].includes(kind))) return [];
    const filters = identity ? {kind,subject:id} : kind === 'Apps' ? {app:id} : kind === 'Locations' ? {location:id} : {platform:id};
    const field = 'exclude'+kind;
    const target = identity ? p.a : p.d;
    const revised = {...target,[field]:target[field].filter(value => !same(value,id))};
    const slice = identity ? {...p,a:revised} : {...p,d:revised};
    const matches = [];
    for (const q of active) {
      if (q === p) continue;
      const match = scope(q,filters);
      if (!match || match.out) continue;
      const shared = overlap(slice,q);
      if (shared) matches.push({q,shared});
    }
    return Object.keys(protections).filter(p.offers).flatMap(key => p.clientList.map(client => ({
      key,client,filters,
      candidates:matches.filter(({q,shared}) => shared.includes(client) && q.offers(key) && !q.optional(key)).map(({q}) => q),
    })));
  }
  function pairs(policies, preview) {
    const active = policies.filter(p => p.appPolicy && (p.enabled || (preview && p.preview)));
    const pairs = [];
    for (const [i,p] of active.entries()) for (const q of active.slice(i+1)) {
      const shared = overlap(p,q);
      if (!shared) continue;
      const type = p.block !== q.block ? 'Block takes precedence' :
        p.grant === q.grant && p.session === q.session ? 'Similar controls' :
        p.session && q.session && p.session !== q.session ? 'Different sessions' : 'Combined controls';
      pairs.push({p,q,shared,type});
    }
    return pairs.sort((a,b) => Number(b.p.block !== b.q.block) - Number(a.p.block !== a.q.block));
  }

  // Plain-language view of every recorded condition and control, in the order
  // Entra shows them, so a reviewer never has to read the raw snapshot.
  const words = {
    apps:{all:'All resources',none:'None',office365:'Office 365',microsoftadminportals:'Microsoft Admin Portals'},
    actions:{'urn:user:registersecurityinfo':'Register security information','urn:user:registerdevice':'Register or join devices'},
    platforms:{all:'Any device',android:'Android',ios:'iOS',windows:'Windows',windowsphone:'Windows Phone',macos:'macOS',linux:'Linux'},
    locations:{all:'Any network or location',alltrusted:'All trusted networks and locations'},
    clients:{all:'All client apps',...Object.fromEntries(Object.entries(clients).map(([k,v]) => [k.toLowerCase(),v]))},
    risk:{high:'High',medium:'Medium',low:'Low',none:'No risk',minor:'Minor',moderate:'Moderate',elevated:'Elevated'},
    flows:{devicecodeflow:'Device code flow',authenticationtransfer:'Authentication transfer'},
    guests:{internalguest:'Local guest users',b2bcollaborationguest:'B2B collaboration guest users',
      b2bcollaborationmember:'B2B collaboration member users',b2bdirectconnectuser:'B2B direct connect users',
      otherexternaluser:'Other external users',serviceprovider:'Service provider users'},
    session:{never:'Never persistent',always:'Always persistent',monitoronly:'Monitor only',blockdownloads:'Block downloads',
      mcasconfigured:'Use custom policy'},
  };
  const split = v => (Array.isArray(v) ? v : String(v ?? '').split(',')).map(x => String(x).trim()).filter(Boolean);
  const word = (map,id,label = x => x) => map[String(id).toLowerCase()] ?? label(id);
  const pick = (o,key) => isObject(o) ? o[Object.keys(o).find(k => same(k,key))] : undefined;
  const none = 'Not configured';
  const listOr = (items,empty = none) => items.length ? items : empty;
  // Unknown restriction shapes stay readable without guessing their meaning.
  function plain(v) {
    if (Array.isArray(v)) return v.map(plain).join(', ');
    if (isObject(v)) return Object.entries(v).filter(([,x]) => x != null && x !== '' && !(Array.isArray(x) && !x.length))
      .map(([k,x]) => ReportAssessment.label(k)+': '+plain(x)).join(' · ');
    return String(v);
  }
  function filter(o,noun) {
    const mode = pick(o,'mode'), rule = pick(o,'rule');
    if (!rule) return plain(o);
    return (same(mode,'exclude') ? 'Exclude ' : 'Include ')+noun+' matching · '+rule;
  }
  function guests(o) {
    if (!isObject(o)) return 'Guest or external users';
    const types = split(pick(o,'guestOrExternalUserTypes')).map(t => word(words.guests,t));
    const tenants = pick(o,'externalTenants');
    const members = split(pick(tenants,'members'));
    const orgs = !tenants || same(pick(tenants,'membershipKind'),'all') ? 'All external organizations' :
      members.length ? 'External organizations · '+members.join(', ') : 'Selected external organizations';
    return (types.length ? types.join(', ') : 'Guest or external users')+' · '+orgs;
  }
  function sessionText(value) {
    return split(String(value || '').split(';')).map(s => {
      const [key,...rest] = s.split(':'), v = rest.join(':').trim();
      if (same(key,'SignInFrequency')) return 'Sign-in frequency · every '+v;
      if (same(key,'PersistentBrowser')) return 'Persistent browser session · '+word(words.session,v);
      if (same(key,'CloudAppSecurity')) return 'Conditional Access App Control · '+word(words.session,v);
      if (same(s,'AppEnforcedRestrictions')) return 'App enforced restrictions';
      return s;
    });
  }
  function when(value) {
    const t = value ? new Date(value) : null;
    return !t || isNaN(t) ? value || 'Not recorded' : t.toISOString().slice(0,16).replace('T',' ')+' UTC';
  }
  function describe(p,label = x => x) {
    const {a,d} = p;
    const who = (kind,id) => kind === 'Users' && all([id]) ? 'All users' :
      kind === 'Users' && same(id,'GuestsOrExternalUsers') ? 'Guest or external users' :
      kind.replace(/s$/,'')+' · '+label(id);
    const people = side => [...audiences.flatMap(kind => a[side+kind].filter(v => !same(v,'None')).map(id => who(kind,id))),
      ...(d[side+'Guests'] ? ['Guests · '+guests(d[side+'Guests'])] : [])];
    const apps = ids => ids.map(id => word(words.apps,id,label));
    const restrictions = Object.entries(d.restrictions);
    const restriction = key => restrictions.find(([k]) => same(k,key))?.[1];
    const known = ['authenticationFlows','devices','applicationFilter','servicePrincipalRiskLevels','insiderRiskLevels'];
    const resources = d.userActions.length ? [['User actions',d.userActions.map(x => word(words.actions,x))]] :
      d.contexts.length ? [['Authentication contexts',d.contexts.map(label)]] :
      [['Include',listOr(apps(d.includeApps),'None')],['Exclude',listOr(apps(d.excludeApps),'None')]];
    const appFilter = restriction('applicationFilter');
    if (appFilter) resources.push(['Filter for apps',filter(appFilter,'apps')]);
    const devices = restriction('devices'), flows = restriction('authenticationFlows');
    const riskLevels = key => { const v = restriction(key); return v && split(v).map(x => word(words.risk,x)); };
    const platforms = d.platforms.length ? [['Device platforms',d.platforms.map(x => word(words.platforms,x))],
      ['Excluded platforms',listOr(d.excludePlatforms.map(x => word(words.platforms,x)),'None')]] : [['Device platforms',none]];
    const locations = d.locations.length ? [['Include',d.locations.map(x => word(words.locations,x,label))],
      ['Exclude',listOr(d.excludeLocations.map(x => word(words.locations,x,label)),'None')]] : [['Locations',none]];
    const controls = [...d.controls.filter(c => !same(c,'block')).map(c => Object.hasOwn(protections,c) ? protections[c] : c),
      ...(d.strength ? ['Authentication strength · '+d.strength] : []),
      ...d.terms.map(id => 'Terms of use · '+label(id)),...d.custom.map(id => 'Custom control · '+label(id))];
    const grant = p.block ? [['Access','Block access']] : controls.length ? [['Access','Grant access'],['Require',controls],
      ...(controls.length > 1 ? [['For multiple controls',same(d.operator,'AND') ? 'Require all the selected controls' :
        'Require one of the selected controls']] : [])] : [['Access',none]];
    const session = sessionText(p.session);
    const one = pairs => pairs.map(([k,v]) => [k,Array.isArray(v) && v.length === 1 ? v[0] : v]);
    return ([
      {title:'Users',pairs:[['Include',listOr(people('include'),'None')],['Exclude',listOr(people('exclude'),'None')]]},
      {title:'Target resources',pairs:resources},
      {title:'Network',pairs:locations},
      {title:'Conditions',pairs:[
        ['User risk',listOr(d.userRisk.map(x => word(words.risk,x)))],
        ['Sign-in risk',listOr(d.signInRisk.map(x => word(words.risk,x)))],
        ...[['Insider risk','insiderRiskLevels'],['Service principal risk','servicePrincipalRiskLevels']]
          .filter(([,k]) => riskLevels(k)).map(([t,k]) => [t,riskLevels(k)]),
        ...platforms,
        ['Client apps',d.clients.length ? d.clients.map(x => word(words.clients,x)) : 'Not recorded'],
        ['Filter for devices',devices ? filter(pick(devices,'deviceFilter') || devices,'devices') : none],
        ['Authentication flows',flows ? split(pick(flows,'transferMethods') ?? plain(flows)).map(x => word(words.flows,x)) : none],
        ...restrictions.filter(([k]) => !known.some(x => same(x,k))).map(([k,v]) => [ReportAssessment.label(k),plain(v)]),
      ]},
      {title:'Grant',pairs:grant},
      {title:'Session',pairs:[['Controls',listOr(session,'None')]]},
      {title:'Policy',pairs:[['State',states[p.state] || p.state],['Created',when(p.created)],['Modified',when(p.modified)],['Policy ID',p.id]]},
    ]).map(x => ({...x,pairs:one(x.pairs)}));
  }
  return {describe,sessionText,states,clients,protections,extraControls,inventory,scope,cell,alternatives,pairs,all,has,intersect,legacy,unsupported,sharePointId};
})();
