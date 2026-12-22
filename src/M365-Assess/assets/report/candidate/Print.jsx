// Render a fresh print document, so page limits, collapsed sections, dialog
// visibility and the working screen never determine the printed population.
function technicalReport(doc, {model,plan = {},overrides}, items, full) {
  const el = (parent,tag,value) => {
    const node = doc.createElement(tag);
    if (value != null) node.textContent = String(value);
    parent.append(node);
    return node;
  };
  doc.title = full ? 'Technical assessment' : 'Selected assessment findings';
  el(doc.head,'style',[
    '@page {margin:16mm} body{font:10pt/1.45 system-ui;overflow-wrap:anywhere;color:#162638}',
    'article{border-top:1px solid #aab3be;margin:1rem 0} h1,h2,h3{break-after:avoid}',
    'h2{font-size:13pt} h3{font-size:11pt} p{margin:.4rem 0;white-space:pre-wrap}',
    'table{border-collapse:collapse;width:100%;table-layout:fixed} thead{display:table-header-group}',
    'th,td{border:1px solid #bac8d1;text-align:left;vertical-align:top;padding:.3rem;white-space:pre-wrap}',
    'tr{break-inside:avoid} small{color:#394b61}'
  ].join(''));
  const addTable = (parent, titles, rows) => {
    const table = el(parent,'table'), head = el(el(table,'thead'),'tr'), body = el(table,'tbody');
    for (const title of titles) el(head,'th',title);
    for (const values of rows) {
      const tr = el(body,'tr');
      for (const value of values) el(tr,'td',value ?? '—');
    }
  };
  const {body} = doc;
  el(body,'h1',doc.title);
  if (model.data.reportExtras?.run?.quickScan) el(body,'p','Quick Scan · Critical and high severity only.');
  if (model.collection.sections.label) el(body,'p',model.collection.sections.label + '.');
  el(body,'p', (model.data.tenant?.[0]?.OrgDisplayName || '') + ' · ' + (model.data.assessedAt || 'Date unavailable'));
  el(body,'p',items.length+' selected findings of '+model.findings.length+' collected. Coverage '+model.collection.state+'.');
  const hidden = model.findings.filter(row => row.hidden).length;
  if (hidden) el(body,'p',hidden+' hidden findings omitted. Counts still reflect collected results.');
  el(body,'small','Private technical detail. Includes observation values and evidence.');
  if (full) {
    el(body,'h2','Collection');
    addTable(body,['Section','Collector','Status','Details'],model.collection.collectors.map(c => [c.Section,c.Collector,c.Status,c.Error]));
  }
  function detail(row) {
    const a = el(body,'article');
    el(a,'h2',[row.checkId,row.setting].filter(Boolean).join(' · '));
    el(a,'small',[ReportModel.resultLabel(row),row.severity,row.section,row.domain,row.decision?.state].filter(Boolean).join(' · '));
    const {observed,expected,fields,raw,grants} = ReportEvidence.details(row);
    const pairs = [['Observed',observed],['Expected',expected],['Impact',row.impact],['Rationale',row.rationale],
      ['Recommendation',row.remediation],...fields,['Raw evidence',raw]];
    for (const [key,value] of pairs) {
      if (value == null) continue;
      el(a,'h3',key);
      if (key === 'Observed' && grants) {
        addTable(a,['Reported application','Permission'],grants.apps.flatMap(g => g.entries.map(token=>[g.names[0],token])));
      } else el(a,'p',ReportEvidence.text(value) || 'Empty value');
    }
    if (row.sourceRef) el(a,'small',row.sourceRef.fileName + ' · record ' + row.sourceRef.ordinal);
    for (const ref of row.references || []) if (/^https:\/\//i.test(ref.url)) el(a,'p',ref.url);
    if (Object.keys(row.fwMeta || {}).length) {
      el(a,'h3','Mappings');
      addTable(a,['Framework','Controls','Profiles'],Object.entries(row.fwMeta).map(([k,v]) =>
        [k,[v?.controlId].flat().join(', '),[v?.profiles].flat().join(', ')]));
    }
  }
  for (const item of items) detail(item.row);
  if (full && model.indicators.length) {
    el(body,'h2','Investigation results');
    for (const row of model.indicators) if (!row.hidden) detail(row);
  }
  const open = items.filter(e => e.row.actionable);
  const actions = open.filter(e => ReportBriefing.laneVisible(overrides,e.row.effectiveLane));
  const omitted = open.length - actions.length;
  if (omitted) el(body,'p',omitted + (omitted === 1 ? ' open check' : ' open checks') + ' omitted from the roadmap due to hidden lanes.');
  if (actions.length) {
    el(body,'h2','Remediation roadmap');
    addTable(body,['Sequence','Check','Finding','Owner','Ticket'],actions.map(({row:r}) => [
      ReportExplore.lanes[r.effectiveLane],r.checkId,r.setting,plan[r.instanceId]?.owner,plan[r.instanceId]?.ticket]));
  }
  if (full) {
    const {data} = model;
    const show = key => !overrides?.hiddenElements?.includes('appendix-' + key);
    const inventory = data.reportExtras?.schemaVersion === '1.0' ? data.reportExtras.inventory : null;
    const fields = (label, values) => {
      const rows = Object.entries(values || {}).filter(([,v]) => v != null && v !== '');
      if (!rows.length) return;
      el(body,'h3',label);
      addTable(body,['Field','Value'],rows.map(([k,v]) => [k,ReportEvidence.text(v)]));
    };
    el(body,'h2','Tenant inventory');
    if (show('tenant')) fields('Directory',data.tenant?.[0]);
    fields('Accounts',{...data.users?.[0],...inventory?.users});
    if (show('mfa-coverage')) {
      fields('MFA strength',data.mfaStats);
      fields('Registration and capability',inventory?.registration);
    }
    for (const [key,title,items,columns] of [
      ['licenses','Licenses',data.licenses,['License','Assigned','Total']],
      ['privileged-roles','Privileged role assignments',data['admin-roles'],['RoleName','MemberDisplayName']],
      ['ca-policies','Conditional Access policies',data.ca,['DisplayName','State']],
      ['email-auth','Email authentication',data.dns,['Domain','SPF','DKIM','DKIMStatus','DMARC','DMARCPolicy']]
    ]) {
      if (!show(key) || !Array.isArray(items) || !items.length) continue;
      el(body,'h3',title+' · '+items.length);
      addTable(body,columns,items.map(record => columns.map(k => record?.[k])));
    }
    fields('Mailbox summary',data.mailboxSummary);
    fields('Mail flow',data.mailflowStats);
    fields('Device compliance',data.deviceStats);
    if (show('hybrid-sync')) fields('Hybrid sync',data.adHybrid);
    el(body,'h2','Source appendix');
    addTable(body,['File','Status','Records'],model.sources.map(s=>[s.fileName,s.availability,s.rowCount]));
  }
}

function printTechnical(props,items,full = false) {
  const frame = document.createElement('iframe');
  frame.setAttribute('title','Technical print preview');
  frame.dataset.transient = 'true';
  frame.style.cssText = 'position:fixed;width:1px;height:1px;left:-20px;top:0;border:none';
  document.body.append(frame);
  try {
    const view = frame.contentWindow;
    technicalReport(view.document,props,items,full);
    view.addEventListener('afterprint',() => setTimeout(() => frame.remove(),0),{once:true});
    view.print();
  } catch {
    frame.remove();
    props.notify('Printing is unavailable in this browser.');
  }
}
