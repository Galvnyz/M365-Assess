// State stays in the report navigation stack. No filters, IDs or notes in the URL.
const spoLanes=['Now','Next','Verify','Review'];
const spoDate = row=>row.ObservedAtUtc?.slice(0,10) || (row.GeneratedUtc?'Generated '+row.GeneratedUtc.slice(0,10):
  row.ReportRefreshDate?.slice(0,10) || 'Date unknown');
function SpoRecord({row,navigate}) {
  return <button className="shell-link" onClick={()=>navigate('assessment',{tab:'sources',...row.ref})}>
    Record {row.ref.ordinal}<span className="sr"> · {row.Source || row.Kind}</span> →</button>;
}
const isSpoScanSummary=row=>row.Kind==='Coverage' && row.Source==='Site scan';
function SpoSources({model,review,refresh,navigate}) {
  const [message,tell]=useState('');
  const {tables,notes,unmatched,excluded}=review;
  const scan=notes.find(isSpoScanSummary);
  const notices=scan ? notes.filter(row=>!isSpoScanSummary(row)) : notes;
  const summary=useMemo(()=>{
    const counts=new Map();
    const table=tables.find(t=>t.src.fileName===SharePointReview.names[1]);
    if (!table?.rows) return [];
    const index=Object.fromEntries(table.src.headers.map((k,i)=>[k,i]));
    for (const row of table.rows) {
      const status=row[index.Status] || 'Unspecified';
      const kind=row[index.ReportType] || row[index.Kind] || 'Review';
      const key=kind+' · '+status;
      counts.set(key,(counts.get(key) || 0)+1);
    }
    return [...counts].sort(([a],[b])=>a.localeCompare(b));
  },[tables]);
  async function attach(event,src){
    const file=event.target.files?.[0];
    event.target.value='';
    if (!file) return;
    try {
      const rows=await ReportAssessment.verify(src,file);
      ReportAssessment.attached(model).set(src.sourceId,rows);
      tell('Original CSV verified locally. Reloading clears attached records.');refresh();
    } catch(e) {tell(e.message);}
  }
  return <>
    {scan && <div className="spo-note">
      <h3>Site scan · {scan.Status}</h3>
      <p>{scan.Reason} {scan.NextStep} <SpoRecord row={scan} navigate={navigate}/></p>
    </div>}
    {tables.map(({src,local,rows,error})=><div key={src.sourceId} className="spo-source">
      <strong>{src.fileName}</strong>
      {rows ? <>{rows.length} records · {src.status}
        <button className="shell-link" onClick={()=>navigate('assessment',{tab:'sources',sourceId:src.sourceId})}>View original records →</button></> :
        error || (src.canAttach ? 'Choose the original CSV for local hash verification.' : src.exclusionReason || src.state)}
      {local ? <button className="btn" onClick={()=>{ReportAssessment.attached(model).delete(src.sourceId);tell('File detached.');refresh();}}>Detach file</button> :
        !rows && !error && src.canAttach && <input type="file" accept=".csv" aria-label={'Choose '+src.fileName} onChange={e=>attach(e,src)}/>}
    </div>)}
    {message && <p role="status">{message}</p>}
    {!!summary.length && <details><summary>Review records by source and status</summary>
      <p>These are normalized records. Several records may describe one site, person or permission.</p>
      {summary.map(([key,n])=><p key={key}><b>{n.toLocaleString()}</b> · {key}</p>)}
    </details>}
    {!!(unmatched || excluded) && <p>{unmatched} unmatched or concealed records · {excluded} deleted or personal records excluded.</p>}
    {notices.slice(0,20).map((row,i)=><div key={i} className="spo-source"><b>{row.Status}</b>{row.Reason} {row.NextStep}
      <SpoRecord {...{row,navigate}}/></div>)}
    {notices.length>20 && <p>{notices.length-20} additional notices in the original review records.</p>}
  </>;
}
// Scope decisions to a single permission. A new role, audience, grant or
// granting group gets its own review even when the site and reason match.
function spoTaskKey(site,reason,row) {
  return JSON.stringify([site.id,reason.code,...(row ? [row.ReportType || row.Source,row.WebId,row.LibraryId,row.ScopeId,row.ScopeType,
    row.GrantId,row.PrincipalType,row.PrincipalId,row.ParentId,row.ParentScopeId,row.Role,row.LinkScope,row.LinkType,row.ExpiresUtc,row.Inheritance] : [])]);
}
// Match saved work to current, available evidence before showing a task.
// Avoid exposing details from stale overrides or a detached Lightweight file.
function SpoSavedWork({model,overrides,navigate}) {
  const [limit,more]=useState(10);
  const reviews=overrides.siteReviews;
  const tasks=useMemo(()=>{
    if (!reviews || !Object.keys(reviews).length) return [];
    const found=new Map();
    const sites=SharePointReview.build(model).sites;
    sites.forEach((site,i)=>{
      for (const reason of site.reason) {
        const grants=reason.evidence.filter(r=>r.Kind==='Grant');
        for (const row of grants.length?grants:[null]) {
          const id=spoTaskKey(site,reason,row);
          const item=reviews[id];
          if (!item || found.has(id)) continue;
          const target={spoSite:site.id,spoReason:reason.code,spoIndex:Math.floor(i/20),spoTask:id};
          found.set(id,{id,item,target,title:site.title,reason:reason.title,role:row?.Role});
        }
      }
    });
    return [...found.values()];
  },[model,reviews]);
  if (!tasks.length) return null;
  return <details className="spo-saved">
    <summary>Saved SharePoint tasks ({tasks.length})</summary>
    <p>Based on the available site evidence. Task status does not verify a permission change.</p>
    {tasks.slice(0,limit).map(({id,item,target,title,reason,role})=>
      <div key={id}><button className="shell-link" onClick={()=>navigate('sharepoint',target)}>
        {[title,reason,role,item.owner,item.ticket,item.status || 'Open'].filter(Boolean).join(' · ')} →
      </button></div>)}
    {tasks.length>limit && <button className="shell-link" onClick={()=>more(limit+10)}>More site tasks</button>}
  </details>;
}

function spoInstructions(site,reason,row) {
  const admin=site.access.owners.channel?'Teams administrator':'SharePoint administrator';
  const group=row && SpoAccess.isGroup(row);
  const role=['owner','backup','ownerGap'].includes(reason.code)?admin:
    reason.code==='overlap'?'Site owner and compliance team':reason.code==='membership' || group?'Group owner and site owner':
    site.access.owners.channel?'Channel owner':'Site owner';
  const question={
    wide:'Which group needs to edit this scope, and who only needs Read?',
    broad:'Is this permission intended for everyone in the recorded audience?',
    external:'Who sponsors this partner, and which of the recorded access paths are still required?',
    anyone:'Who needs this link, and can named recipients replace anonymous access?',
    overlap:'Do the links and sensitivity labels apply to the same items?',
    owner:'Who can accept responsibility for this workspace and act as backup?',
    ownerGap:'Can you verify the current owners and their account states?',
    backup:'Who can act if the current owner is unavailable?',
    stale:'Is the workspace still in use, and what retention requirements apply?',
    membership:'Can you provide the dated membership list for this group and its nested groups?'
  }[reason.code] || 'Can you confirm the intended audience and supply recent evidence for this scope?';
  const location=site.access.owners.channel?'Check this channel in Teams and its site in SharePoint.':
    group?'Check the granting scope in SharePoint, then verify the group in Entra or SharePoint.':
    'Review the granting scope in SharePoint and the group membership in Entra or Teams.';
  const impact='Changing a group can affect other resources. Record the original role, test with an intended user and be ready to restore approved access.';
  return {role,question,location,impact};
}
// Graph can report the same write role for edit and create-only links.
function spoAssignment(row) {
  if (!row.LinkType) return row.Role || 'Role unknown';
  if (row.LinkType==='createOnly') return 'Create-only link';
  return row.LinkType[0].toUpperCase()+row.LinkType.slice(1)+' link';
}
function SpoPlan({site,reason,...props}) {
  const paths=reason.evidence.filter(r=>r.Kind==='Grant');
  const [index,select]=useState(()=>Math.max(0,paths.findIndex(r=>spoTaskKey(site,reason,r)===props.route.spoTask)));
  const row=paths[index] || paths[0];
  const taskKey=spoTaskKey(site,reason,row);
  const saved=props.overrides.siteReviews?.[taskKey];
  return <details className="spo-block" open={props.route.spoTask===taskKey || undefined}>
    <summary>Owner and ticket · {saved?.owner || site.owner || (site.access.owners.channel?'Teams administrator':'SharePoint administrator')}
      {saved?.profile && <span> · {saved.profile} · {saved.expires>new Date().toISOString().slice(0,10)?'review due ':'review expired '}{saved.expires}</span>}</summary>
    {paths.length>1 && <label>Assignment for this task<select value={index} onChange={e=>select(+e.target.value)}>
      {paths.map((r,i)=><option key={i} value={i}>{SharePointReview.audience(r)} · {spoAssignment(r)} · {r.ScopeType} · Record {r.ref.ordinal}</option>)}
    </select></label>}
    <SpoTask key={taskKey} {...props} {...{site,reason,taskKey,row}}/>
  </details>;
}
function SpoTask({site,reason,taskKey,row,overrides,updateWork,copyText,notify}) {
  const plans=overrides.siteReviews || {};
  const [item,set]=useState(()=>plans[taskKey] || {});
  const owner=item.owner || site.owner || (site.access.owners.channel?'Teams administrator':'SharePoint administrator');
  const eligible=!!(row?.ScopeId && !row.verification && row.Role &&
    (row.GrantId || row.PrincipalId || /^(EEEU|Everyone)$/i.test(row.PrincipalType)) &&
    (!row.ParentName && !row.ParentType && row.Inheritance!=='Indirect' || row.ParentId));
  const today=new Date().toISOString().slice(0,10);
  const decision=eligible && item.profile;
  const valid=decision && item.approver?.trim() && item.rationale?.trim() && item.expires>today;
  const disposition=!decision?'Needs review':valid?'Intended access · review due '+item.expires+' (UTC)':
    item.expires && item.expires<=today?'Review due or expired':'Incomplete decision';
  const path=row && [SharePointReview.audience(row),spoAssignment(row),row.ScopeType,row.ScopeId].filter(Boolean).join(' · ');
  const how=spoInstructions(site,reason,row);
  const columns=['Site','Site ID','Task','Priority','Owner','Ticket','Evidence date','Assignment','Reason','Action','Verify','Notes',
    'Review','Intended use','Approved by','Rationale','Review date','Task status','Required role','Owner question','Where to check','Impact and recovery','Assignment reference'];
  // Free text is private. Strip links even when pasted into notes and apply
  // the common spreadsheet safeguards on download.
  const values=[site.title,site.id,reason.title,item.lane || spoLanes[reason.lane],owner,item.ticket,row && reason.evidence.length>1?spoDate(row):reason.dateLabel,
    path,reason.why,reason.task,reason.verify,item.notes,disposition,decision,decision&&item.approver,decision&&item.rationale,decision&&item.expires,
    item.status || 'Open',how.role,how.question,how.location,how.impact,row?.GrantId]
    .map(v=>String(v || '').replace(/https?:\/\/\S+/gi,'[link omitted]'));
  const preview=columns.map((k,i)=>values[i]?k+' · '+values[i]:'').filter(Boolean).join('\n');
  function save(e) {
    e.preventDefault();
    if (decision && !valid) { notify('Enter the approver, reason and a future review date, or clear the intended use.');return; }
    const saved=decision ? item : {owner:item.owner,ticket:item.ticket,lane:item.lane,notes:item.notes,status:item.status};
    updateWork({overrides:{...overrides,siteReviews:{...plans,[taskKey]:saved}}});
    notify('Site task updated. Save a working copy to keep it.');
  }
  function field(name,title=name[0].toUpperCase()+name.slice(1),type='text'){
    return <label key={name}>{title}<input type={type} name={name} maxLength={['notes','rationale'].includes(name)?1000:120}
      value={item[name] || ''} placeholder={name==='owner'?owner:''} onChange={e=>set({...item,[name]:e.target.value})}/></label>;
  }
  return <form onSubmit={save}>
    {path && <p>{path}</p>}
    {!site.owner && <p>Ask the {site.access.owners.channel?'Teams':'SharePoint'} administrator to identify the responsible owner before changing access.</p>}
    <div className="spo-fields">
      {['owner','ticket','notes'].map(k=>field(k))}
      <label>Task status<select name="status" value={item.status || 'Open'} onChange={e=>set({...item,status:e.target.value})}>
        {['Open','Assigned','Waiting for owner','Ready to verify','Closed by owner'].map(label=><option key={label}>{label}</option>)}
      </select></label>
      <label>Timing<select value={item.lane || ''} onChange={e=>set({...item,lane:e.target.value})}>
        <option value="">Suggested · {spoLanes[reason.lane]}</option>
        {['Now','Next','Later'].map(label=><option key={label}>{label}</option>)}
      </select></label>
    </div>
    {eligible && <>
      <label>Intended use for this assignment<select name="profile" value={item.profile || ''} onChange={e=>set({...item,profile:e.target.value})}>
        <option value="">Needs review</option>
        {['Internal only','Approved partner','Published resource'].map(label=><option key={label}>{label}</option>)}
      </select></label>
      {decision && <><div className="spo-fields">{field('approver','Approved by')}{field('rationale')}{field('expires','Review date','date')}</div>
        <p role="status">{disposition}. This records intent for this path only. Evidence and priorities stay visible.</p></>}
    </>}
    <p>{how.role} · {how.question}</p>
    <p>Task status does not verify a permission change. Private site task only. Save a working copy to retain edits. Verify the audience before sharing this site name, ID and notes.</p>
    <details><summary>Preview ticket</summary><p className="spo-preview">{preview}</p></details>
    <div className="flex">
      <button className="btn primary">Save task</button>
      <button type="button" className="btn" onClick={()=>copyText(preview)}>Copy ticket</button>
      <button type="button" className="shell-link" onClick={()=>ReportAssessment.download(ReportAssessment.csv(columns,[values]),'SharePoint-task.csv')}>Export this task</button>
    </div>
  </form>;
}
function SpoRoute({row,site,navigate}) {
  const expire=Date.parse(row.ExpiresUtc);
  const expired=Number.isFinite(expire) && expire<=Date.parse(SharePointReview.dates(row));
  return <div className="spo-route">
    <div className="spo-path">{[SharePointReview.audience(row),row.ParentType,spoAssignment(row),row.ScopeType || 'Scope unknown']
      .filter(Boolean).map((part,i)=><React.Fragment key={i}>{i>0 && <span aria-hidden="true"> → </span>}<strong>{part}</strong></React.Fragment>)}</div>
    <div>{[row.Inheritance && 'Inheritance · '+row.Inheritance,row.ExpiresUtc && 'Expires '+row.ExpiresUtc.slice(0,10),spoDate(row)].filter(Boolean).join(' · ')} · <SpoRecord {...{row,navigate}}/></div>
    {row.verification && <p>{row.verification}</p>}
    {!!row.children?.length && <details><summary>{row.children.length} inherited records</summary>
      {row.children.slice(0,20).map((r,i)=><SpoRecord key={i} row={r} navigate={navigate}/>)}
      {row.children.length>20 && <p>First 20 shown. Review all matching parent scope IDs in the source table.</p>}</details>}
    {row.LinkScope && <p>{SpoSharing.link(row.LinkScope,site.settings,{expired})}</p>}
    {(row.SourceRow || row.ScopeId || row.PrincipalId) && <details>
      <summary>Locate this assignment</summary>
      {row.SourceRow && <p>{row.Source} · Original data row {row.SourceRow}</p>}
      {row.ScopeId && <p>Scope reference · {row.ScopeId}</p>}
      {row.PrincipalId && <p>Principal reference · {row.PrincipalId}</p>}
      {row.LibraryId && <p>Library · {row.LibraryId}</p>}
      {row.Source==='GraphDrivePermissions' && <p>Opaque references identify repeat observations. Use the original library in SharePoint to verify the assignment.</p>}
    </details>}
  </div>;
}
function SpoSite({site,props,view}) {
  const [code,select]=useState(props.route.spoFilter || (site.id===props.route.spoSite && props.route.spoReason) || '');
  const [limit,more]=useState(5);
  const {navigate}=props;
  const reason=site.reason.find(r=>r.code===code) || site.reason[0];
  const settings=site.settings;
  const instructions=spoInstructions(site,reason,reason.evidence.find(r=>r.Kind==='Grant'));
  const onOff=v=>/^(true|enabled)$/i.test(v)?'On':/^(false|disabled)$/i.test(v)?'Off':'Unverified';
  const metrics=Object.entries(SharePointReview.counts).filter(([k])=>site.flags[k]!=null);
  const show=site.rows.filter(row=>row.Kind!=='Change');
  const scan=site.coverage.find(row=>row.ScopeType==='Site' && row.ReviewPriority && row.ReviewReason);
  return <section className="card spo-detail" aria-label="Site review">
    <div className="ex-between"><h2>{site.title}</h2><span className="spo-priority" data-level={reason.lane}>{spoLanes[reason.lane]}</span></div>
    <p>{[site.type,site.privacy,site.label,site.owner || site.access.owners.title,reason.dateLabel].filter(Boolean).join(' · ')}</p>
    {scan && <div className="spo-note">
      <strong>Scan priority · {scan.ReviewPriority}</strong>
      {scan.BatchNumber && <> · Batch {scan.BatchNumber}</>}
      {scan.ScanOrder && <> · Scan order {scan.ScanOrder}</>}
      <p>{scan.ReviewReason} Priority determines the inspection order. It does not confirm oversharing. <SpoRecord row={scan} navigate={navigate}/></p>
    </div>}
    <SpoOwnerPanel {...{site,navigate}}/>
    {view==='changes' && <div className="spo-block"><h3>Changes in recorded access</h3>
      {site.changes.slice(0,limit).map((row,i)=><div key={i}><b>{({ContextChanged:'Context changed',CoverageChanged:'Coverage changed',NotComparable:'Not comparable'})[row.Status] || row.Status}</b> · {row.Dimension || 'Grant'} · {row.Reason} {row.NextStep}
        <p>{row.PreviousUtc?.slice(0,10) || 'Unknown'} {row.PreviousRole} {row.PreviousLinkScope} → {spoDate(row)} {row.Role} {row.LinkScope} · <SpoRecord {...{row,navigate}}/></p>
        {Number(row.OtherRoutes)>0 && <p>{ReportAssessment.count(Number(row.OtherRoutes),'other recorded path')} for this subject. Verify them before closing.</p>}</div>)}
      {site.changes.length>limit && <button className="shell-link" onClick={()=>more(limit+10)}>More changes</button>}</div>}
    {view==='coverage' && <div className="spo-block"><h3>Evidence in this run</h3>
      {show.slice(0,limit).map((row,i)=><div key={i}><b>{row.ReportType || row.Source || row.Kind}</b> · {spoDate(row)} · <SpoRecord {...{row,navigate}}/>
        {row.Kind==='Inventory' && <p>{row.InventorySource} {row.InventoryStatus} · {row.OwnerSource || 'Owner source unknown'} · Last activity {row.LastActivityDate || 'unavailable'} · {row.FileCount || 'Unknown'} files · {row.StorageUsedMB || 'Unknown'} MB</p>}
        {row.Kind==='Label' && <p>{row.LabelName || 'Label unspecified'} · {row.LabelCount ?? 'Unknown'} files</p>}
        {row.Kind==='Activity' && <p>{row.ActivityCount} events · {row.LinkScope || row.PrincipalType || 'Audience unavailable'} · {row.WindowDays || 'Unknown'} days</p>}
        {row.Kind==='Coverage' && row.Inspected != null && <p>{row.Inspected} libraries, folders and files inspected · {row.Skipped || 0} skipped · {row.Failed || 0} failed · {row.Capped || 0} capped</p>}
        {row.IngestedUtc && <p>Imported {row.IngestedUtc.slice(0,10)}{row.Filters?' · Filtered scope':''}
          {row.RowLimit?' · Source limit '+row.RowLimit+' rows':''}{row.RosterStatus?' · Roster '+row.RosterStatus+' · '+row.ExpectedCount+' expected':''}</p>}
        {row.verification && <p>{row.verification}</p>}
        {row.Reason && <p>{row.Reason} {row.NextStep}</p>}</div>)}
      {show.length>limit && <button className="shell-link" onClick={()=>more(limit+10)}>More records</button>}
    </div>}
    {site.reason.length>1 && <label>Review reason
      <select value={reason.code} onChange={e=>select(e.target.value)}>{site.reason.map(r=><option value={r.code} key={r.code}>{r.title}</option>)}</select>
    </label>}
    <div className="spo-block"><h3>{reason.title}</h3><p>{reason.why}</p>
      {!!reason.evidence.length && <div className="flex"><strong>Supporting evidence</strong>
        {reason.evidence.slice(0,limit).map((row,i)=><SpoRecord key={i} {...{row,navigate}}/>)}
        {reason.evidence.length>limit && <button className="shell-link" onClick={()=>more(limit+10)}>More evidence</button>}</div>}
      {!!metrics.length && <div className="spo-metrics">{metrics.map(([k,label])=><span key={k}><b>{site.flags[k]}</b> {label}</span>)}</div>}
      {site.principals.slice(0,limit).map((row,i)=><p key={i}>{row.ReportType} · {row.PrincipalId} · Whole site {row.SiteShared || 'unknown'} · {row.DirectItems ?? 'Unknown'} direct items · {row.IndirectItems ?? 'Unknown'} indirect · <SpoRecord {...{row,navigate}}/></p>)}
      {site.routes.slice(0,limit).map((row,i)=><SpoRoute key={i} {...{site,row,navigate}}/>)}
      {site.routes.length>limit && <button className="shell-link" onClick={()=>more(limit+10)}>More access paths ({site.routes.length-limit})</button>}
      {onOff(site.policy.RestrictedContentDiscovery)==='On' && <p className="spo-note">Restricted Content Discovery is on. Existing permissions still apply.</p>}
      {onOff(site.policy.RestrictedAccessControl)==='On' && <p className="spo-note">Restricted Access Control is on. Verify group eligibility before concluding that an assigned permission is usable.</p>}
      {!site.known && !site.outside && reason.code!=='gap' && <p className="spo-note">No permission evidence for this site. Review coverage before drawing an access conclusion.</p>}
      {site.coverage.slice(0,5).map((row,i)=><div key={i} className="spo-note"><b>{row.Status}</b> · {row.Reason} {row.NextStep} <SpoRecord {...{row,navigate}}/></div>)}
    </div>
    <SpoReach {...{site,navigate}} query={props.route.search}/>
    <div className="spo-block"><h3>Owner action</h3><p>{reason.task}</p>
      <p><b>{instructions.role}</b> · {instructions.question}</p>
      <p>{instructions.location} {instructions.impact}</p>
    </div>
    <div className="spo-block"><h3>How to verify</h3><p>{reason.verify}</p></div>
    <SpoPlan key={reason.code} {...props} {...{site,reason}}/>
    <details className="spo-block">
      <summary>Sharing and Copilot discovery</summary>
      <dl>{Object.entries({'Organization limit':settings.organization,'Site setting':settings.configured,
        'External sharing limit':settings.effective,'Default link':settings.defaultLink,
        'Restricted Content Discovery':onOff(site.policy.RestrictedContentDiscovery),
        'Restricted Access Control':onOff(site.policy.RestrictedAccessControl),
        'Site classification':site.label || 'Unknown','Site collection ID':site.id}).map(([name,v])=>
          <div key={name}><dt>{name}</dt><dd>{v}</dd></div>)}</dl>
      <SpoProtection {...{site,navigate}} model={props.model}/>
      <p>{SpoSharing.limits}</p><p>{SpoSharing.guidance}</p>
      <p>Restricted Content Discovery and Restricted SharePoint Search limit discovery while permissions remain in place. Restricted Access Control also requires eligibility in the allowed groups. Verify memberships, channel sites, DLP scope and exceptions independently.</p>
    </details>
  </section>;
}

// The comparison also records every path that stayed the same and every one it could not compare. Only
// a new, wider, narrower or removed path is a change (#1416). Null when the rows are not in the report.
function spoChanged(model,source) {
  const rows=source && ReportAssessment.tableFor(model,source).rows, at=source?.headers?.indexOf('Status');
  return rows && at>=0 ? rows.filter(cells=>['New','Expanded','Narrowed','Removed'].includes(cells[at])).length : null;
}

function SpoEntry({model,navigate,view='sites'}) {
  const {spo, spoChanges} = reportSections(model);
  if (!spo.length || (view==='changes' && !spoChanges)) return null;
  const source=spo.find(({src})=>src.fileName===SharePointReview.names[view==='changes'?2:0])?.src;
  const n=view==='changes'?spoChanged(model,source):source?.rowCount;
  const count=view!=='changes'?n>0 && n.toLocaleString()+' inventory records':n==null?'':n?n.toLocaleString()+(n===1?' change':' changes'):'no permission changes found';
  return <button className="shell-link" onClick={()=>navigate('sharepoint',{spoView:view})}>
    {view==='changes'?'Review SharePoint permission changes':'Review SharePoint sites'}
    {count?' · '+count:''} →</button>;
}
// Microsoft hides these names by default. Only the inventory listed by an
// application is certain: a delegated account can also lack the reporting role.
function SpoPrivacyNotice({privacy,listed}) {
  const app=/^Sites/.test(privacy.source);
  return <section className="card spo-privacy" aria-labelledby="spo-privacy-title">
    <h2 id="spo-privacy-title">Microsoft 365 is hiding names in usage reports</h2>
    <p>The tenant’s report privacy setting {app?'is':'appears to be'} on, so {privacy.records?privacy.records.toLocaleString()+' usage record'+(privacy.records===1?'':'s'):'usage records'} could
      not be matched to a site. {listed?
        'Reported owners, last activity, file counts and site types are missing on this page. Site names and permissions come from other sources and are not affected.':
        'The site list came only from those records, so no sites can be shown. A run with an app registration lists sites directly.'}</p>
    <p><b>To include them:</b> in the <a href="https://admin.microsoft.com" target="_blank" rel="noopener noreferrer">Microsoft 365 admin center ↗</a>,
      open <b>Settings → Org settings → Services → Reports</b>, clear <b>Conceal user, group, and site names in all reports</b> and save.
      Wait a few minutes, then run the assessment again. A Global Administrator has to make the change.
      The change shows real names to everyone who can read usage reports, so check your privacy requirements first. You can turn it back on after the run.</p>
    {!app && <p>If the setting is already off, the signed-in account may need the Reports Reader role.</p>}
  </section>;
}
function SharePointPage(props) {
  const {model,route,navigate}=props;
  const [revision,refresh]=React.useReducer(n=>n+1,0);
  const {spoView:view='sites',spoScope:scope='all',search='',spoAudience='',spoDay=180,spoIndex=0,spoFilter=''}=route;
  const review=useMemo(()=>SharePointReview.build(model,spoDay),[model,revision,spoDay]);
  const {sites,tables,notes}=review;
  const checks=model.findings.filter(r=>/^SPO-/.test(r.checkId) && !r.hidden);
  const config=model.data.sharepointConfig || {};
  const update=patch=>navigate('sharepoint',{...route,spoIndex:0,...patch},true);
  const pilot=new Set(route.spoPilot || []);
  const kinds=[...new Set(sites.map(s=>s.type || 'Unknown'))].sort();
  const labels=[...new Set(sites.map(s=>s.label || 'Unverified'))].sort();
  const matches=sites.filter(site=>(!route.spoLabel || (site.label || 'Unverified')===route.spoLabel) &&(!route.spoType || (site.type || 'Unknown')===route.spoType) &&
    (!route.spoOwner || site.access.owners.status===route.spoOwner) &&
    (!pilot.size || pilot.has(site.id) || site.access.search.some(s=>pilot.has(s.toLowerCase())) ||
      site.principals.some(r=>pilot.has(r.PrincipalId?.toLowerCase()) || pilot.has(r.SubjectKey?.toLowerCase()))) &&
    (view!=='changes' || site.changes.length) &&
    (!spoAudience || site.tags.includes(spoAudience)) && (!spoFilter || site.reason.some(r=>r.code===spoFilter)) &&
    (!search || [site.title,site.id,site.owner,site.reportedOwner,site.label,site.type,site.privacy,...site.tags,...site.access.search,
      ...site.reason.map(r=>r.title),...site.routes.map(r=>r.PrincipalId),...site.principals.map(r=>r.PrincipalId)].some(v=>v?.toLowerCase().includes(search.toLowerCase()))));
  const changes=view==='changes';
  const withChanges=(...states)=>matches.filter(s=>s.changes.some(r=>states.includes(r.Status)));
  const groups=changes ? {all:matches,more:withChanges('New','Expanded'),less:withChanges('Removed','Narrowed'),
    same:withChanges('Persistent'),context:withChanges('ContextChanged'),unclear:withChanges('CoverageChanged','NotComparable')} :
    {all:matches,known:matches.filter(s=>s.known),detail:matches.filter(s=>s.detail),
      ...(sites.some(s=>!s.known && s.outside)?{outside:matches.filter(s=>!s.known && s.outside)}:{}),gap:matches.filter(s=>!s.known && !s.outside)};
  const countLabels=changes?{all:'sites compared',more:'new or expanded',less:'narrowed or removed',same:'paths persist',context:'policy or owner changes',unclear:'comparison gaps'}:
    {all:'sites in scope',known:'with permission data',detail:'with recorded paths',
      ...(groups.outside?{outside:'with data outside the report'}:{}),gap:'without permission data'};
  const visible=groups[scope] || matches;
  const page=Math.min(spoIndex,Math.max(0,Math.ceil(visible.length/20)-1));
  const shown=visible.slice(page*20,page*20+20);
  const selected=shown.find(s=>s.id===route.spoSite) || shown[0];
  const tags=[...new Set(sites.flatMap(s=>s.tags))].sort();
  const reasons=new Map(sites.flatMap(s=>s.reason.map(r=>[r.code,r.title])));
  const usageOnly=sites.some(s=>s.inventory?.InventoryStatus==='UsageOnly');
  const partial=review.unmatched || notes.some(row=>!isSpoScanSummary(row) || row.Status!=='Complete') ||
    tables.some(t=>t.src.status!=='Complete' || !t.rows) ||
    sites.some(s=>s.inventory?.InventoryStatus==='Partial' || s.coverage.length>0);
  const views={sites:'Sites',audience:'By audience',coverage:'Coverage'};
  if (reportSections(model).spoChanges) views.changes='Changes';
  const choose=key=>update({spoView:key,spoIndex:page,spoScope:(changes!==(key==='changes'))?'all':scope});
  return <section className="spo-page">
    <div className="ex-between">
      <div><p className="eyebrow">Access review</p><h1>SharePoint Online</h1></div>
      <div className="flex">
        {!!checks.length && <button className="btn" onClick={()=>ReportAssessment.explore(navigate,checks,'SharePoint')}>
          Review {ReportAssessment.count(checks.length,'tenant check')} →</button>}
        <button className="shell-link" onClick={()=>navigate('assessment',{tab:'collection'})}>Collection details →</button>
      </div>
    </div>
    {review.privacy && <SpoPrivacyNotice privacy={review.privacy} listed={sites.length>0}/>}
    <div className="flex spo-policy"><span>External sharing · <b>{config.SharingLevel || 'Unknown'}</b></span>
      <span>Default link · <b>{config.DefaultLinkType || 'Unknown'}</b></span></div>
    {(!sites.length || view==='coverage' || tables.some(t=>t.local || !t.rows)) && <div className="card spo-sources">
      <h2>{sites.length?'Review sources':'Site permissions need separate evidence'}</h2>
      <SpoSources {...{model,review,refresh,navigate}}/>
      <p>Organization-wide settings describe how sharing is allowed. To see who has access, review permissions for individual sites.</p>
      <details><summary>How to collect site permissions</summary>
        <p>Run <code>-Section Collaboration -SharePointReview</code> for site inventory. Use <code>-SharePointInspectAll</code> to inspect all eligible sites in batches or <code>-SharePointInspectSites 5</code> for up to five sites. Both start with the strongest signs of oversharing.</p>
        <p>Use <code>-SharePointSelectSites</code> to pick sites by number, specify <code>-SharePointSiteUrl</code> or import local exports with <code>-SharePointReportPath</code>. Add <code>-SharePointResolveAccess</code> to verify owner accounts and expand observed groups.</p>
        <p>{SpoSharing.guidance}</p>
      </details>
    </div>}
    {!!sites.length && <>
      {sites.some(s=>s.inventory?.ActivitySource==='UnsupportedCloud') &&
        <p className="spo-note">Site usage reports are unavailable in this Graph cloud. Verify activity and owners independently.</p>}
      {sites.some(s=>s.inventory?.InventorySource==='Search') &&
        <p className="spo-note">Site search returned sites visible to the signed-in account. Other sites may be missing. Concealed usage records were kept separate.</p>}
      {usageOnly && <p className="spo-note">The inventory comes from usage reports. It can omit sites and conceal identities. Counts cover matched sites in this run.</p>}
      {!!partial && <p className="shell-warning">Some records are unavailable or outside this review. <button className="shell-link" onClick={()=>choose('coverage')}>Check coverage →</button></p>}
      <div className="tabs" role="group" aria-label="SharePoint review">
        {Object.entries(views).map(([key,label])=><button key={key} aria-pressed={view===key} onClick={()=>choose(key)}>{label}</button>)}
      </div>
      {view==='changes' && <p>Each count covers distinct sites. A site can appear in several groups. Only comparable, newer evidence can verify a change. A removed path can leave other access in place. Use <code>-AutoBaseline</code> on both runs.</p>}
      <div className="spo-filters">
        <label>Search sites, owners and IDs<input type="search" value={search} onChange={e=>update({search:e.target.value})}/></label>
        <label>Audience<select value={spoAudience} onChange={e=>update({spoAudience:e.target.value})}>
          <option value="">All audiences</option>{tags.map(x=><option key={x}>{x}</option>)}</select></label>
        <label>Reason<select value={spoFilter} onChange={e=>update({spoFilter:e.target.value})}>
          <option value="">All reasons</option>{[...reasons].map(([id,label])=><option key={id} value={id}>{label}</option>)}</select></label>
        <label>Ownership<select value={route.spoOwner || ''} onChange={e=>update({spoOwner:e.target.value})}>
          <option value="">All ownership states</option>
          <option value="NoActiveOwner">No active owner</option>
          <option value="SingleOwner">One enabled owner</option>
          <option value="MultipleOwners">Multiple owners</option>
          <option value="Unverified">Unverified</option>
        </select></label>
        <label>Site type<select value={route.spoType || ''} onChange={e=>update({spoType:e.target.value})}>
          <option value="">All site types</option>{kinds.map(k=><option key={k}>{k}</option>)}</select></label>
        {labels.some(label=>label!=='Unverified') && <label>Site label<select value={route.spoLabel || ''} onChange={e=>update({spoLabel:e.target.value})}>
          <option value="">All labels</option>{labels.map(label=><option key={label}>{label}</option>)}</select></label>}
        <button className="shell-link" onClick={()=>navigate('sharepoint',{spoView:view},true)}>Reset filters</button>
      </div>
      {(view==='audience' || pilot.size>0) && <SpoPilot {...{model,route,update}}/>}
      {view==='coverage' && <div className="flex"><label>Inactivity threshold<select value={spoDay} onChange={e=>update({spoDay:+e.target.value,spoFilter:''})}>
        {[30,90,180,365].map(n=><option value={n} key={n}>{n} days</option>)}</select></label>
        <p>Counts cover matched site IDs. An item-level grant does not imply a complete scan.</p></div>}
      <div className="spo-counts" role="group" aria-label={changes?'Changes by site':'Permission evidence'}>
        {Object.entries(countLabels).map(([id,label])=>
          <button key={id} aria-pressed={scope===id} onClick={()=>update({spoScope:id})}><b>{groups[id].length}</b> {label}</button>)}
      </div>
      {selected ? <div className="spo-layout">
        <div>
          <div className="spo-list" role="group" aria-label="Prioritized sites">
            {shown.map(s=><button key={s.id} aria-pressed={s===selected} onClick={()=>update({spoSite:s.id,spoIndex:page})}>
              <strong>{s.title}</strong><span className="spo-priority" data-level={s.reason[0].lane}>{spoLanes[s.reason[0].lane]}</span>
              <span>{view==='coverage' ? s.detail?'Recorded paths':s.known?'Site summary':s.outside?'Data outside the report':'Unverified permissions' :
                view==='audience'?s.tags.join(' · ') || 'Audience unknown':view==='changes'?s.changes[0]?.Status:s.reason[0].title}</span>
              <small>{s.owner || (s.reportedOwner && !s.access.owners.observed.length?'Reported · '+s.reportedOwner:s.access.owners.title)}{s.dateLabel?' · '+s.dateLabel:''}</small>
            </button>)}
          </div>
          {visible.length>20 && <div className="flex">
            <button className="btn" disabled={!page} onClick={()=>update({spoIndex:page-1})}>Previous</button>
            {page+1} / {Math.ceil(visible.length/20)}
            <button className="btn" disabled={(page+1)*20>=visible.length} onClick={()=>update({spoIndex:page+1})}>Next</button>
          </div>}
        </div>
        <SpoSite key={selected.id+'|'+spoFilter} site={selected} {...{view,props}}/>
      </div> : <p className="card" role="status">{view==='changes' && !sites.some(s=>s.changes.length)?
        'No comparison records are available. Check the earlier baseline and review sources.':'No sites match this selection.'}</p>}
    </>}
  </section>;
}
reportViews.sharepoint=SharePointPage;
