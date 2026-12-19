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
  return {states,clients,protections,extraControls,inventory,scope,cell,alternatives,pairs,all,has,intersect,legacy,unsupported,sharePointId};
})();
