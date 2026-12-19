// Reconstruct observed paths within a single site, using only typed keys.
// Membership does not imply the user can sign in, redeem a link or use Copilot.
const SpoAccess = (() => {
  const roles={GroupOwner:'Microsoft 365 group owners',ChannelOwner:'Channel owners',SiteAdmin:'Site collection administrators',
    BusinessContact:'Business contact',PrimaryAdmin:'Primary administrator',Reported:'Usage report contact'};
  const isGroup=r=>/^(Group|SharePointGroup|Security group|Microsoft 365 group|SharePoint group)$/i.test(r.PrincipalType);
  const tag=key=>String(key || '').slice(0,10);
  const label=row=>row.PrincipalLabel || (row.PrincipalType==='Guest'?'Guest ':'Account ')+tag(row.SubjectKey);
  const stamp=row=>Date.parse(row.ObservedAtUtc);
  const latest=rows=>{
    const last=rows.reduce((t,r)=>stamp(r)>t?stamp(r):t,-Infinity);
    return rows.filter(r=>!Number.isFinite(stamp(r)) || stamp(r)===last);
  };
  function index(rows,field) {
    const map=new Map();
    for (const row of rows) {
      const key=row[field];
      if (!key) continue;
      if (!map.has(key)) map.set(key,[]);
      map.get(key).push(row);
    }
    return map;
  }
  // A missing row count, truncated upload, reused old roster, conflicting
  // account state or hidden source can never establish absence.
  function roster(records,kind) {
    const summaries=latest(records.filter(r=>r.Kind===(kind==='Member'?'GroupRoster':'OwnerRoster')));
    const head=summaries[0];
    const all=records.filter(r=>r.Kind===kind);
    const rows=head?all.filter(r=>stamp(r)===stamp(head) && r.Source===head.Source):latest(all);
    const people=index(rows,'SubjectKey');
    const entries=[];
    let complete=!!head && summaries.length===1 && head.RosterStatus==='Complete' && !head.verification &&
      /^\d+$/.test(head.ExpectedCount) && Number(head.ExpectedCount)===people.size &&
      !all.some(r=>!(stamp(r)<=stamp(head)) || (r.Source!==head.Source && stamp(r)===stamp(head))) &&
      !rows.some(r=>!r.SubjectKey || r.verification);
    for (const list of people.values()) {
      const first=list[0];
      if (list.some(r=>r.AccountState!==first.AccountState || r.PrincipalType!==first.PrincipalType)) {
        complete=false;
        continue;
      }
      if (!isGroup(first) && !['Enabled','Disabled','Deleted'].includes(first.AccountState)) complete=false;
      entries.push(first);
    }
    return {head,entries,complete,records:[...summaries,...rows]};
  }
  function ownership(rows,inventory,policy) {
    const rosters=index(rows.filter(r=>r.Kind==='OwnerRoster' || r.Kind==='Owner'),'OwnerRole');
    const lists=new Map([...rosters].map(([role,records])=>[role,roster(records,'Owner')]));
    const channel=/channel/i.test(policy.SiteKind || '') || /^TEAMCHANNEL/i.test(inventory?.SiteType || '') || lists.has('ChannelOwner');
    const primary=channel?'ChannelOwner':policy.SiteKind==='Group'||inventory?.GroupId||lists.has('GroupOwner')?'GroupOwner':'SiteAdmin';
    const main=lists.get(primary);
    const observed=[...lists.values()].flatMap(list=>list.records);
    const active=main?.entries.filter(r=>!r.verification && r.AccountState==='Enabled') || [];
    const disabled=main?.entries.filter(r=>!r.verification && ['Disabled','Deleted'].includes(r.AccountState)) || [];
    const conflict=primary==='SiteAdmin' && lists.get('PrimaryAdmin')?.entries.some(r=>!r.verification && r.AccountState==='Enabled' &&
      !active.some(u=>u.SubjectKey===r.SubjectKey));
    const verified=!!main?.complete && !conflict;
    const status=!verified?'Unverified':!active.length?'NoActiveOwner':active.length===1?'SingleOwner':'MultipleOwners';
    const title=!verified?'Owner verification incomplete':!active.length?'No active '+(channel?'channel owner':primary==='GroupOwner'?'group owner':'site administrator'):
      active.length===1?'One enabled owner':active.length+' enabled owners';
    const business=lists.get('BusinessContact')?.entries.find(r=>!r.verification && r.AccountState==='Enabled');
    const contact=business || active[0];
    return {channel,primary,main,lists,observed,active,disabled,status,title,verified,
      contact:contact?.PrincipalLabel || '',ids:new Set(observed.filter(r=>r.Kind==='Owner').map(r=>r.SubjectKey))};
  }
  function collapse(routes) {
    const parents=new Map(), result=[];
    const key=(r,id)=>JSON.stringify([r.ReportType||r.Source,r.WebId,r.LibraryId,id,r.PrincipalType,r.SubjectKey || r.PrincipalId,r.Role,r.ObservedAtUtc,r.GeneratedUtc]);
    for (const r of routes) {
      if (r.Inheritance==='Inherited' || !r.ScopeId || !(r.SubjectKey || r.PrincipalId) || r.verification) continue;
      const k=key(r,r.ScopeId);
      parents.set(k,parents.has(k)?null:r);
    }
    for (const r of routes) {
      const parent=r.Inheritance==='Inherited' && r.ParentScopeId && !r.verification && parents.get(key(r,r.ParentScopeId));
      if (parent && r.GrantId && r.GrantId===parent.GrantId) (parent.children ||= []).push(r);
      else result.push(r);
    }
    return result;
  }
  function resolve(rows,inventory,policy,routes,budget) {
    const owners=ownership(rows,inventory,policy);
    const groupRows=index(rows.filter(r=>['GroupRoster','Member'].includes(r.Kind)),'GroupKey');
    const groups=new Map([...groupRows].map(([id,entries])=>[id,roster(entries,'Member')]));
    const accounts=index(rows.filter(r=>r.Kind==='Person'),'SubjectKey');
    const eligibility=index(rows.filter(r=>r.Kind==='Eligibility'),'SubjectKey');
    const paths=[], people=new Set(), gaps=new Set(), search=new Set(), aliases=new Map(),tags=new Set();
    const eligible=/^true$/i.test(policy.RestrictedAccessControl);
    for (const row of owners.observed) if (row.PrincipalLabel) search.add(row.PrincipalLabel);
    for (const list of groups.values()) {
      for (const entry of list.entries) if (entry.PrincipalLabel) aliases.set(entry.SubjectKey,entry.PrincipalLabel);
    }
    function accountFor(r) {
      const direct=latest(accounts.get(r.SubjectKey) || []);
      return direct.length===1 && !direct[0].verification?direct[0]:r;
    }
    function trace(grant,node,chain,refs) {
      if (++budget.steps>100000 || paths.length>=5000) { gaps.add('Path limit reached. Review a smaller selection.');return false; }
      const id=node.SubjectKey;
      if (id) search.add(id);
      if (node.PrincipalLabel) search.add(node.PrincipalLabel);
      if (isGroup(node)) {
        if (!id) {gaps.add('Missing group identifier. Obtain a roster and assignment with matching IDs.');return;}
        const group=groups.get(id);
        const name=group?.head?.GroupLabel || node.PrincipalLabel || (node.PrincipalType==='SharePointGroup'?'SharePoint group ':'Group ')+tag(id);
        search.add(name);
        if (chain.some(g=>g.id===id)) {gaps.add('Membership cycle at '+name+'. The repeated branch was stopped.');return;}
        if (chain.length>=8) {gaps.add('Nested groups exceed eight levels. Verify the remaining branch.');return;}
        if (!group) {gaps.add(name+' has no matching membership evidence.');return;}
        const head=group.head;
        if (!group.complete) gaps.add(name+' · '+(head?.RosterStatus==='Hidden'?'hidden membership':'incomplete or conflicting membership'));
        if ((head?.verification && head.verification!=='Source coverage is limited.') || head?.RosterStatus==='Hidden') return;
        const next=[...chain,{id,name,kind:head?.GroupKind || node.PrincipalType}];
        for (const child of group.entries) {
          if (child.verification) {gaps.add('An outdated or limited member record needs verification.');continue;}
          if (trace(grant,child,next,[...refs,...(head?[head]:[]),child])===false) return false;
        }
        return;
      }
      if (!id || !['User','Guest','Unclassified','ExternalParticipant'].includes(node.PrincipalType)) return;
      const user=accountFor(node);
      const rights=latest(eligibility.get(id)||[]);
      const eligibilityRow=rights.length===1 && !rights[0].verification?rights[0]:null;
      const allowed=eligible?eligibilityRow?.Eligibility || 'Unknown':null;
      const evidence=[...refs,...(node!==user?[user]:[]),...(eligible && eligibilityRow?[eligibilityRow]:[])];
      const guest=user.PrincipalType==='Guest', external=user.PrincipalType==='ExternalParticipant';
      const name=aliases.get(id) || label(user);
      if (guest) tags.add('Guest');
      if (external) tags.add('External participant');
      if (chain.length>1) tags.add('Nested group');
      if (owners.ids.has(id) && chain.length) tags.add('Owner and member');
      if (!user.AccountState || user.AccountState==='Unknown' || user.PrincipalType==='Unclassified') gaps.add('Some account states or user types are unknown.');
      search.add(name);
      people.add(id);
      paths.push({grant,id,user,name,chain,evidence,allowed,guest,external,owner:owners.ids.has(id)});
    }
    for (const grant of routes) {
      if (grant.verification) continue;
      if (trace(grant,grant,[],[grant])===false) break;
    }
    return {paths,people,owners,groups,gaps:[...gaps],search:[...search],tags:[...tags]};
  }
  return {resolve,collapse,roles,label,isGroup,tag};
})();
