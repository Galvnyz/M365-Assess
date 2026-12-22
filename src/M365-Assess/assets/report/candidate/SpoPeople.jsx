function SpoOwnerPanel({site,navigate}) {
  const {owners}=site.access;
  const [limit,more]=useState(6);
  return <details className="spo-block spo-owners">
    <summary>Ownership · {owners.title}</summary>
    <p>Responsible role · {SpoAccess.roles[owners.primary]}. {owners.channel?'Verify membership in Teams for this channel independently of its parent Team.':''}</p>
    {site.reportedOwner && <p>Reported contact · {site.reportedOwner}. The usage report does not establish current ownership.</p>}
    {[...owners.lists].map(([key,list])=><div key={key} className="spo-route">
      <b>{SpoAccess.roles[key] || 'Other role'}</b> · {list.complete?'Complete dated list':'Verification needed'}
      {list.head && <> · {spoDate(list.head)} · <SpoRecord row={list.head} navigate={navigate}/></>}
      {list.entries.slice(0,limit).map((r,i)=><p key={i}>{SpoAccess.label(r)} · {r.AccountState || 'State unknown'} · {spoDate(r)}
        {' '}<SpoRecord row={r} navigate={navigate}/>{r.verification && ' · '+r.verification}</p>)}
      {list.entries.length>limit && <button className="shell-link" onClick={()=>more(limit+10)}>More owners</button>}
    </div>)}
    {!owners.verified && <p>Confirm the responsible role and current account states with the administrator. An incomplete lookup leaves ownership unknown.</p>}
    <p>Enabled describes account state. Confirm business responsibility and an alternate owner before changing access.</p>
  </details>;
}
function SpoReach({site,navigate,query}) {
  const {paths,people,gaps}=site.access;
  const [limit,more]=useState(3);
  if (!paths.length && !gaps.length) return null;
  const text=(query || '').trim().toLowerCase();
  const subset=text?paths.filter(p=>[p.name,p.id,...p.chain.flatMap(c=>[c.id,c.name])].some(v=>v.toLowerCase().includes(text))):[];
  const visible=subset.length?subset:paths;
  return <div className="spo-block spo-reach">
    <h3>Who has an assignment</h3>
    {paths.length>0 && <p>{ReportAssessment.count(people.size,'distinct account')} · {ReportAssessment.count(paths.length,'observed path')}
      {subset.length>0?' · '+subset.length+' matching the search':''}. Verify effective access separately.</p>}
    {visible.slice(0,limit).map((p,i)=><div className="spo-route" key={i}>
      <div className="spo-path"><strong>{p.name}</strong>
        {[...p.chain].reverse().map(g=><span key={g.id}>→ {g.name}{g.kind==='DynamicGroup'?' (dynamic)':''}</span>)}
        <b>→ {p.grant.Role} · {p.grant.ScopeType || 'Scope unknown'}</b></div>
      <p>{[SharePointReview.audience(p.user), p.user.AccountState || 'Account state unknown',
        p.chain.length?ReportAssessment.count(p.chain.length,'group step'):p.grant.Inheritance==='Direct'?'Direct assignment':'Individual assignment',
        p.owner?'Also on an owner list':''].filter(Boolean).join(' · ')}</p>
      {p.allowed && <p>{p.allowed==='Ineligible'?'The recorded restricted access check blocks this account despite the grant. Confirm policy exceptions.':
        p.allowed==='Eligible'?'The account meets the reported group restriction. Verify the grant and other controls.':'Restricted access eligibility unknown. Check the allowed groups.'}</p>}
      <details><summary>Trace this path</summary>
        <p>Account reference · {p.id}</p>
        {p.evidence.map((r,j)=><p key={j}>{r.Kind} · {spoDate(r)} · <SpoRecord row={r} navigate={navigate}/></p>)}
      </details>
    </div>)}
    {visible.length>limit && <button className="shell-link" onClick={()=>more(limit+10)}>More people and paths ({visible.length-limit})</button>}
    {gaps.slice(0,4).map(g=><p key={g} className="spo-note">{g}</p>)}
    {!!gaps.length && <p>Reach is incomplete. Check the group owner’s dated membership export and the remaining direct assignments.</p>}
  </div>;
}
function SpoProtection({site,model,navigate}) {
  const policy=site.policy;
  const dlp=model.findings.filter(r=>/^COPILOT-DLP-001(?:\.|$)/.test(r.checkId) && !r.hidden);
  const term=(override,value)=>override==='False'?'Organization default':!value?'Unverified':value+' days'+(override==='True'?' · site override':' · inheritance unverified');
  return <>
    <dl>{Object.entries({
      'Restricted SharePoint Search':policy.RestrictedSharePointSearch,
      'Default permission':policy.DefaultLinkPermission,
      'Member sharing':policy.MembersCanShare,
      'Domain restrictions':policy.DomainRestriction,
      'Guest expiration':term(policy.OverrideGuestExpiry,policy.GuestExpiryDays),
      'Anyone link expiry':term(policy.OverrideLinkExpiry,policy.LinkExpiryDays),
      'Lock state':policy.LockState || site.inventory?.LockState,
      'Archive state':policy.ArchiveStatus || site.inventory?.ArchiveStatus,
      'Purview DLP scope':policy.DlpScope,'DLP mode':policy.DlpMode
    }).map(([k,v])=><div key={k}><dt>{k}</dt><dd>{v || 'Unverified'}</dd></div>)}</dl>
    {site.policies.map((r,i)=><p key={i}>{r.Source || 'Site policy'} · {spoDate(r)} · <SpoRecord row={r} navigate={navigate}/>{r.verification && ' · '+r.verification}</p>)}
    {policy.DlpMode==='Simulation' && <p>Simulation records possible matches. It does not enforce a block.</p>}
    {policy.DlpScope==='Excluded' && <p>This site is excluded from the reported policy. Check for other applicable policies.</p>}
    {!!dlp.length && <button className="shell-link" onClick={()=>ReportAssessment.explore(navigate,dlp,'Copilot DLP')}>Inspect the tenant Copilot DLP check →</button>}
    <p>Check the site in SharePoint administration, then verify included locations, exceptions, mode and the specific file label in Purview. A site label or tenant policy cannot establish item-level protection.</p>
    <p>Verify the search allowlist, prior interactions and access exceptions. Search restrictions are temporary discovery controls and do not revoke permissions.</p>
  </>;
}
function SpoPilot({model,route,update}) {
  const [input,setInput]=useState('');
  const [message,tell]=useState('');
  async function scope() {
    const ids=[...new Set(input.toLowerCase().trim().split(/[\s,;]+/).filter(Boolean))];
    const tenant=model.data.tenant?.[0]?.TenantId?.toLowerCase();
    const guid=/^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/;
    if (!ids.length || ids.length>100 || ids.some(id=>!guid.test(id))) { tell('Enter 1–100 site collection or directory object GUIDs.');return; }
    const keys=new Set(ids);
    try {
      // A group can be granted access as a whole or through its owners only.
      if (guid.test(tenant)) for (const id of ids.flatMap(id=>[id,id+'|owners'])) {
        const hash=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(tenant+'|directory|'+id));
        keys.add(Array.from(new Uint8Array(hash),b=>b.toString(16).padStart(2,'0')).join(''));
      }
      const matches=model.data.tenant?.[0]?.TenantId && guid.test(tenant);
      tell(matches?'Only observed IDs can match. Check gaps for unevaluated sites.':'Tenant GUID unavailable. Only exact site and source IDs can match.');
      update({spoPilot:[...keys],spoSite:''});
    } catch {tell('Directory ID matching is unavailable in this browser. Search using the private account reference.');}
  }
  return <details className="spo-pilot">
    <summary>Pilot scope{route.spoPilot?.length?' · filtered':''}</summary>
    <label>Site collection, user or group IDs<input value={input} onChange={e=>setInput(e.target.value)} placeholder="Paste up to 100 GUIDs"/></label>
    <div className="flex">
      <button className="btn" onClick={scope}>Apply pilot scope</button>
      <button className="shell-link" onClick={()=>{setInput('');tell('');update({spoPilot:[],spoSite:''});}}>Clear pilot</button>
    </div>
    <p role="status">{message}</p>
    <p>Only matching observations are shown. A missing match can mean the account, group or site was never evaluated. No tenant requests are made.</p>
  </details>;
}
