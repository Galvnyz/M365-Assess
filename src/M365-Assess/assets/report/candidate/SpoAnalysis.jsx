// A site review is operational evidence. It never creates scored findings.
// Use run-local source references for drilldowns, stable IDs for site joins.
const SharePointReview = (() => {
  const names = ['31-SharePoint-Inventory.csv','31b-SharePoint-Review.csv','31c-SharePoint-Changes.csv'];
  const guid = value => /^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(value) &&
    value !== '00000000-0000-0000-0000-000000000000';
  const value = (row,key) => String(row[key] ?? '').trim();
  const count = text => /^\d+$/.test(text) && Number.isSafeInteger(+text) ? Number(text) : null;
  const yes = text => /^(true|yes|enabled|1)$/i.test(text);
  function identity(row) {
    const parts = value(row,'SiteId').toLowerCase().split(',');
    const id = value(row,'SiteCollectionId').toLowerCase();
    const key = parts.length === 3 && guid(parts[2]) ? parts[1] : parts.length === 1 ? parts[0] : null;
    if (key === null || (id && key && id !== key) || !guid(id || key)) return null;
    return id || key;
  }
  function sources(model) {
    if (ReportDelivery.boundary(model).blocked) return [];
    return ReportAssessment.sources(model).filter(s=>names.includes(s.fileName)).map(src=>{
      const table = ReportAssessment.tableFor(model,src);
      const keys = src.headers.map(h=>h.toLowerCase());
      if (new Set(keys).size!==keys.length || !keys.includes('siteid') ||
          (src.fileName!==names[0] && !keys.includes('kind'))) {
        return {src,error:'The original columns are unavailable or ambiguous.'};
      }
      return {src,...table};
    });
  }
  const dates = row => row.ObservedAtUtc || row.GeneratedUtc || row.ReportRefreshDate || '';
  const roleNames = {eeeu:'Everyone except external users',everyone:'Everyone',anonymous:'Anyone with the link',
    organization:'People with an organization link',users:'Specific recipients',existingaccess:'Existing access',
    externalparticipant:'External participant',sharepointgroup:'SharePoint group',group:'Directory group',guest:'Guest',user:'Individual',application:'Application'};
  const audience = r => {
    const key = (r.LinkScope || r.PrincipalType || '').toLowerCase();
    return Object.hasOwn(roleNames,key) ? roleNames[key] : r.PrincipalType || 'Unresolved audience';
  };
  const strong = role=>/^(edit|write|contribute|contributor|owner|full ?control)$/i.test(role);
  const broad = r=>/^(EEEU|Everyone|Everyone except external users)$/i.test(r.PrincipalType);
  const links = r=>/^(anonymous|anyone)$/i.test(r.LinkScope);
  const issues = {
    wide:['Broad edit permission','Confirm that the intended group can still edit. Narrow the broad assignment at its granting scope, preserving approved access.','Recheck the scope, parent groups and independent links. Confirm an approved editor still works and an unrelated test user cannot edit.'],
    anyone:['Anyone links need review','Identify the linked items and expiry. Confirm the intended recipients before replacing unnecessary anonymous links with named access.','Recheck each link and any independent grants. Confirm intended recipients can still open the items.'],
    overlap:['Check for sensitive sharing','The label and sharing counts could concern different items. Match individual item IDs and confirm the approved audience before changing access.','Reinspect matching items and confirm the remaining grants and link settings.'],
    broad:['Confirm the intended internal audience','Check whether the owner intended organization-wide access. Keep approved publishing access and narrow unexpected assignments at their source.','Compare read and edit audiences separately and record when the owner will review them again.'],
    external:['Review external access','Confirm current sponsorship and business need. Check guest membership, shared channels and direct assignments separately before removing access.','Recheck each path and verify active partners retain only the access they need.'],
    links:['Review organization links','Check recipients, redemption and expiry on each reported link. Replace unnecessary broad links with named access.','Verify remaining links and direct grants using current evidence.'],
    activity:['Check recent sharing','Use a current permission snapshot or inspect the affected sites. Recent sharing events cannot establish that a link still works.','Match the relevant grants and confirm their current audience.'],
    complex:['Review unique permissions','Inspect unexpected breaks in inheritance with the site owner. Preserve intentional exceptions.','Compare each affected scope with its parent before restoring inheritance.'],
    backup:['Confirm a backup owner','Ask the responsible administrator and business lead to nominate an additional enabled owner before the current owner leaves.','Recheck the dated owner list and confirm both owners can administer the workspace.'],
    ownerGap:['Verify who is responsible','Request the current owner roster and account state. Use Teams for channel owners, the Microsoft 365 group for a connected site, and SharePoint for site admins.','Match site and owner IDs, confirm the appropriate owner role and check the complete list.'],
    membership:['Trace unresolved membership','Ask the group owner for a dated direct membership export for the missing branch. Check nested groups and separate grants.','Repeat the same selection and compare the subject, groups, scope and role.'],
    owner:['Confirm site ownership','Ask the SharePoint administrator to confirm an active business owner and backup. A missing drive owner alone is inconclusive.','Record the accountable owner from a current group or site administration view.'],
    stale:['Check whether the site is still needed','Ask the owner to confirm current use, partner access and retention requirements before considering archive.','Verify the business decision and inspect any retained guest or broad grants.'],
    gap:['Collect permission evidence','Supply a current site permissions report or run a targeted read on this site. Inventory alone cannot establish access.','Verify the site ID, observation date and which libraries were included.'],
    outside:['Open the extra review file','The permissions were read, but the records did not fit in this report. Open the private file named in the coverage note, or review this site on its own.','Filter the file by this site ID and check who has access.'],
    verify:['Verify the source records','Check the original dates, roles and filters. Ask the owner for a fresh export of the same scope.','Compare the item, recipient and active permissions before deciding what to change.'],
    limited:['Confirm the inspection scope','Review additional libraries and membership where access was limited. A targeted read can show only permissions visible to the caller.','Check unresolved groups, independent grants and excluded scopes before clearing the site.'],
    review:['Confirm access with the owner','Compare the recorded permissions with the intended audience and document any approved exceptions.','Confirm source coverage, current roles and any additional access paths.'],
  };
  const counts = {AnyoneLinks:'Anyone links',OrganizationLinks:'organization links',GuestPermissions:'guest permissions',
    ExternalPermissions:'external participant permissions',EeeuPermissions:'EEEU grants',EveryonePermissions:'Everyone grants',
    UniqueItems:'items with unique permissions',UserCount:'users with access',LabelCount:'labelled files',ActivityCount:'reported sharing events'};
  const isOutside = row=>row.Source==='Report limit';
  const stamp = row=>Date.parse(dates(row));
  function verification(row,asOf) {
    const at=stamp(row);
    if (!Number.isFinite(at)) return 'Evidence date unknown.';
    if (!Number.isFinite(asOf) || at>asOf) return 'Evidence date could not be verified against the assessment.';
    if (asOf-at>30*86400000 || /\bstale\b/i.test(row.Reason)) return 'Evidence was over 30 days old at assessment.';
    if (yes(row.Capped) || /^(Capped|Partial|Failed|Skipped)$/i.test(row.Status)) return 'Source coverage is limited.';
    if (row.ExpiresUtc && !(Date.parse(row.ExpiresUtc)>asOf)) return 'The assignment expired or its expiry needs verification.';
    if (broad(row) && !strong(row.Role) && !/^(read|view|viewer|view only|read only|restricted read)$/i.test(row.Role))
      return 'Verify the broad assignment’s permission level.';
    return '';
  }
  function dateLabel(rows) {
    const labels=new Set(rows.map(row=>Number.isFinite(stamp(row))
      ? (row.ObservedAtUtc?'Observed ':row.GeneratedUtc?'Generated ':'Refreshed ')+dates(row).slice(0,10)
      : 'Date unknown'));
    if (!labels.size) return 'Date unknown';
    return labels.size>3 ? 'Multiple evidence dates' : [...labels].sort().join(' · ');
  }
  // Unknown dates cannot establish order. Keep those rows available for verification.
  function latest(rows) {
    const newest=rows.reduce((max,r)=>stamp(r)>max?stamp(r):max,-Infinity);
    return rows.filter(r=>!Number.isFinite(stamp(r)) || stamp(r)===newest);
  }
  function consensus(rows,fields) {
    const result={};
    const conflicts=[];
    for (const key of fields) {
      const values=new Set(rows.map(r=>r[key]));
      if (values.size>1) conflicts.push(key);
      else if (rows.length) result[key]=rows[0][key];
    }
    if (conflicts.length) for (const r of rows) r.verification='Conflicting '+r.Kind.toLowerCase()+' records. Check '+conflicts.join(', ')+'.';
    return result;
  }
  function currentGrants(records) {
    const groups=new Map();
    for (const r of records) {
      // Role and link audience can change on one route. Separate simultaneous
      // roles only after selecting the newest evidence for that route.
      const comparable=r.ScopeId && (r.GrantId || r.PrincipalId || broad(r)) && (r.Inheritance!=='Indirect' || r.ParentId);
      const key=comparable ? JSON.stringify([r.ReportType||r.Source,r.Filters,r.WebId,r.LibraryId,r.ScopeId,
        r.GrantId,r.PrincipalId,r.PrincipalType,r.ParentId,r.Inheritance]) : r.ref.sourceId+'-'+r.ref.ordinal;
      if (!groups.has(key)) groups.set(key,[]);
      groups.get(key).push(r);
    }
    const routes=[];
    for (const group of groups.values()) {
      const seen=new Set();
      for (const row of latest(group)) {
        const key=JSON.stringify([dates(row),row.Role,row.LinkScope,row.LinkType,row.ExpiresUtc,row.verification]);
        if (!seen.has(key)) routes.push(row);
        seen.add(key);
      }
    }
    return routes;
  }
  function analyze(site,config,days,asOf,budget) {
    const rows = site.rows;
    const evidence = rows.filter(r=>r.Kind!=='Change' && r.Kind!=='Coverage');
    const inventory = rows.find(r=>r.Kind==='Inventory');
    for (const row of evidence) if (row!==inventory) row.verification=verification(row,asOf);
    const snapshots=latest(evidence.filter(r=>r.Kind==='Snapshot'));
    const policies=latest(evidence.filter(r=>r.Kind==='Policy'));
    const snapshot=consensus(snapshots,[...Object.keys(counts),'SitePrivacy','SiteSensitivity']);
    const recordedPolicy=consensus(policies,['SharingCapability','DefaultLinkType','RestrictedContentDiscovery',
      'RestrictedAccessControl','SitePrivacy','SiteSensitivity','SiteKind','GroupId','DefaultLinkPermission',
      'MembersCanShare','DomainRestriction','GuestExpiryDays','OverrideGuestExpiry','LinkExpiryDays','OverrideLinkExpiry',
      'RestrictedSharePointSearch','DlpMode','DlpScope','ArchiveStatus','LockState']);
    const policy=policies.some(r=>r.verification) ? {} : recordedPolicy;
    const routes=SpoAccess.collapse(currentGrants(evidence.filter(r=>r.Kind==='Grant')));
    const access=SpoAccess.resolve(evidence,inventory,policy,routes,budget);
    const owners=access.owners;
    // A site can be fully read and still have records in a private extra file.
    const coverage = rows.filter(r=>r.Kind==='Coverage').sort((a,b)=>isOutside(b)-isOutside(a));
    const outside = coverage.some(isOutside);
    const changes = rows.filter(r=>r.Kind==='Change');
    const principals=evidence.filter(r=>r.Kind==='Principal');
    const detail = routes.length > 0;
    const known = !!(snapshots.length || detail || principals.length);
    const flags = Object.fromEntries(Object.keys(counts).map(k=>[k,count(snapshot[k])]));
    // Label filters and time windows can overlap. Retain each source separately.
    const labels=evidence.filter(r=>r.Kind==='Label');
    const activities=evidence.filter(r=>r.Kind==='Activity');
    flags.LabelCount = labels.length===1 ? count(labels[0].LabelCount) : null;
    flags.ActivityCount = activities.length===1 ? count(activities[0].ActivityCount) : null;
    const get = key=>policy[key] || snapshot[key] || inventory?.[key] || evidence.find(r=>!r.verification && r[key])?.[key] || '';
    const title = get('SiteName') || get('SiteUrl').split(/[?#]/)[0].split('/').filter(Boolean).pop() || site.id;
    const reportedOwner = inventory?.OwnerStatus==='Reported' ? inventory.OwnerDisplayName : '';
    const owner = owners.contact || '';
    const settings = SpoSharing.site(config,policy.SharingCapability,policy.DefaultLinkType);
    const reason = [];
    function add(code,lane,why,records) {
      const evidence=[...new Set(records)];
      const datesSeen=new Set(evidence.map(dates));
      reason.push({code,lane,why,title:issues[code][0],task:issues[code][1],verify:issues[code][2],
        evidence,dateLabel:dateLabel(evidence),date:datesSeen.size===1 && Number.isFinite(stamp(evidence[0])) ? dates(evidence[0]) : ''});
    }
    const selected=[...snapshots,...policies,...routes,...principals,...labels,...activities];
    const verify=selected.filter(r=>r.verification);
    const current=records=>records.filter(r=>!r.verification);
    const reported=(...fields)=>fields.some(k=>flags[k]>0) ? snapshots : [];
    const wide=routes.filter(r=>!r.verification && broad(r) && strong(r.Role));
    const broadRead=[...reported('EeeuPermissions','EveryonePermissions'),...routes.filter(broad)];
    const anonymous=[...reported('AnyoneLinks'),...routes.filter(links)];
    const external=[...reported('GuestPermissions','ExternalPermissions'),...routes.filter(r=>/guest|external ?participant/i.test(r.PrincipalType)),
      ...access.paths.filter(p=>p.guest||p.external).flatMap(p=>p.evidence)];
    const organization=[...reported('OrganizationLinks'),...routes.filter(r=>/^organization$/i.test(r.LinkScope))];
    const sharing=[...external,...anonymous,...broadRead,...organization];
    const labelled=labels.filter(r=>count(r.LabelCount)>0);
    const addCurrent=(code,why,records)=>{
      const ready=current(records);
      if (ready.length) add(code,1,why,ready);
    };
    if (wide.length) add('wide',0,'A broad internal write assignment was recorded. Confirm its purpose, even on a private site.',wide);
    if (labelled.length && sharing.length) {
      const verified=current(labelled).length && current(sharing).length;
      const records=[...labelled,...sharing];
      add('overlap',verified?1:2,'Separate site totals may refer to different files. No specific exposure is established.'+
        (verified?'':' Verify the source dates and scope first.'),verified?current(records):records);
    }
    addCurrent('anyone','An anonymous link was recorded. Its presence alone does not prove use or current access.',anonymous);
    addCurrent('external','A guest or external participant permission was recorded. Permission counts can overlap.',external);
    if (!wide.length) addCurrent('broad','A broad internal group has a recorded permission. Published resources may intentionally allow broad Read access.',broadRead);
    addCurrent('links','A link audience and the people who redeemed it are different measures.',organization);
    const events=current(activities).filter(r=>count(r.ActivityCount)>0);
    if (events.length) add('activity',1,'Events observed in the reporting window are historical evidence.',events);
    if (owners.status==='NoActiveOwner') add('owner',1,owners.title+' in the complete dated roster. Escalate to the '+(owners.channel?'Teams':'SharePoint')+' administrator.',owners.main.records);
    else if (owners.status==='SingleOwner') add('backup',1,'Only one account in the responsible owner roster was enabled.',owners.main.records);
    if (access.gaps.length) add('membership',2,access.gaps.slice(0,3).join(' '),[...routes.filter(SpoAccess.isGroup),...evidence.filter(r=>r.Kind==='GroupRoster')]);
    const lastUse = Date.parse(inventory?.LastActivityDate);
    const refresh = Date.parse(inventory?.ReportRefreshDate);
    if (/usage/i.test(inventory?.ActivitySource) && refresh-lastUse>=days*86400000) {
      const usage={...inventory,ObservedAtUtc:'',GeneratedUtc:''};
      const warning=verification(usage,asOf);
      if (warning) verify.push({...usage,verification:warning});
      else add('stale',1,'The reported last activity was at least '+days+' days before the usage report date.',[usage]);
    }
    if (verify.length) add('verify',2,[...new Set(verify.map(r=>r.verification))].join(' '),verify);
    if (!known && outside) add('outside',2,'Permissions were collected for this site, but none of the records fit in this report.',coverage.filter(isOutside));
    else if (!known) add('gap',2,'Permissions are unverified. This is an evidence gap, not a clean result.',coverage);
    if (flags.UniqueItems) add('complex',2,'Unique permissions can reflect deliberate access boundaries.',snapshots);
    if (coverage.length || (!snapshots.length && (detail || principals.length))) add('limited',2,'The available paths may be incomplete.',[...coverage,...routes,...principals]);
    if (!owners.verified && (owners.observed.length || owners.channel || inventory)) {
      add('ownerGap',2,'A reported contact alone cannot establish active ownership. Check '+SpoAccess.roles[owners.primary].toLowerCase()+'.',
        [...owners.observed,...coverage,...(inventory?[inventory]:[])]);
    }
    if (!reason.length) add('review',3,'No priority rule was triggered by the supplied records. Other permissions may exist.',selected);
    reason.sort((a,b)=>a.lane-b.lane);
    const tags = [...access.tags,...new Set([...routes,...principals].map(audience))];
    if (flags.AnyoneLinks) tags.push('Anyone with the link');
    if (flags.GuestPermissions) tags.push('Guest');
    if (flags.ExternalPermissions) tags.push('External participant');
    if (flags.OrganizationLinks) tags.push('People with an organization link');
    if (flags.EeeuPermissions) tags.push(roleNames.eeeu);
    if (flags.EveryonePermissions) tags.push('Everyone');
    return {...site,title,owner,reportedOwner,access,policies,settings,inventory,flags,policy,coverage,routes,principals,labels,activities,changes,reason,known,detail,outside,
      type:policy.SiteKind || get('SiteType'),privacy:get('SitePrivacy'),label:get('SiteSensitivity'),tags:[...new Set(tags)],
      date:reason[0].date,dateLabel:reason[0].dateLabel};
  }
  function collectionTime(data) {
    // Live reads follow the start time. A later HTML export must not age the evidence.
    const end=data.reportExtras?.schemaVersion==='1.0' && data.reportExtras.run?.collectedAtUtc;
    if (typeof end==='string' && /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{1,7})?Z$/.test(end)) {
      const at=Date.parse(end);
      if (Number.isFinite(at) && new Date(at).toISOString().slice(0,19)===end.slice(0,19)) return at;
    }
    return Date.parse(data.assessedAt);
  }
  function build(model,days=180) {
    const tables=sources(model), sites=new Map(), notes=[];
    let unmatched=0,excluded=0,privacy=null;
    const tenant = model.data.tenant?.[0]?.TenantId;
    for (const {src,rows} of tables) {
      if (!rows) continue;
      rows.forEach((cells,i)=>{
        const row=Object.fromEntries(src.headers.map((h,j)=>[h,cells[j]||'']).filter(pair=>pair[1]));
        row.ref={sourceId:src.sourceId,ordinal:i+1};
        if (src.fileName===names[0]) row.Kind='Inventory';
        if (row.TenantId && guid(tenant) && tenant.toLowerCase()!==row.TenantId.toLowerCase()) {unmatched++; return;}
        // Read the tenant's report privacy state before concealed rows are set aside.
        if (row.Kind==='Inventory' && row.UsageNameStatus==='Concealed') {
          privacy ??= {records:count(value(row,'ConcealedUsageRows')) || 0,source:row.InventorySource};
        }
        if (yes(row.IsDeleted)||yes(row.IsPersonalSite)||row.Reason==='PersonalSite'||/onedrive|personal|SPSPERS/i.test([row.Workload,row.SiteType].join(' '))) {excluded++;return;}
        if (row.EvidenceVersion && !['1','2'].includes(row.EvidenceVersion)) {unmatched++; return;}
        const id=identity(row);
        if ((row.Kind==='Coverage' || row.Kind==='Change') && (!id || !row.SiteId)) {notes.push(row);return;}
        if (!id || /concealed|conflict|unknown/i.test(row.IdentityStatus) ||
            !['Inventory','Policy','Snapshot','Label','Activity','Grant','Coverage','Principal','Change','Member','GroupRoster','Owner','OwnerRoster','Person','Eligibility'].includes(row.Kind)) {
          unmatched++;return;
        }
        if (!sites.has(id)) sites.set(id,{id,rows:[]});
        sites.get(id).rows.push(row);
      });
    }
    const asOf=collectionTime(model.data);
    const budget={steps:0};
    const list=[...sites.values()].map(s=>analyze(s,model.data.sharepointConfig,days,asOf,budget))
      .sort((a,b)=>a.reason[0].lane-b.reason[0].lane ||
        Number(!!b.flags.AnyoneLinks || !!b.flags.GuestPermissions)-Number(!!a.flags.AnyoneLinks || !!a.flags.GuestPermissions) ||
        a.title.localeCompare(b.title) || a.id.localeCompare(b.id));
    return {tables,sites:list,unmatched,excluded,notes,privacy};
  }
  return {build,sources,dates,audience,counts,names};
})();
