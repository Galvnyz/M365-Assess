const printText = value => '"' + String(value).replace(/[^\w .,:·-]/gu, c => '\\' + c.codePointAt(0).toString(16) + ' ') + '"';
// Header and footer of every printed page. Browsers without margin boxes leave them out,
// so the same facts also stand at the start of the page.
function printMargins(model, {company = true} = {}) {
  const {data} = model;
  const date = /^\d{4}-\d\d-\d\d/.exec(data.assessedAt || '')?.[0];
  const version = data.reportExtras?.run?.toolVersion;
  // The page names the product only when the report is not white label.
  const product = globalThis.document?.querySelector('link[data-brand]')?.dataset.brand;
  const tool = [product, version && 'v' + version].filter(Boolean).join(' ');
  const boxes = {
    'top-left':[company && data.tenant?.[0]?.OrgDisplayName, 'Microsoft 365 security assessment'].filter(Boolean).join(' · '),
    'top-right':date && 'Assessed ' + date,
    'bottom-left':tool,
  };
  return '@page {margin:16mm 13mm;' + Object.entries(boxes).filter(([,value]) => value).map(([box,value]) =>
    '@' + box + '{content:' + printText(value) + ';font:8pt "Segoe UI",system-ui,sans-serif;color:#394b61}').join('') +
    '@bottom-right{content:"Page " counter(page) " of " counter(pages);font:8pt "Segoe UI",system-ui,sans-serif;color:#394b61}}';
}

// What every printed document is made of. A table cell can be text, or a function that fills it.
function printWriter(doc) {
  const el = (parent,tag,value,className) => {
    const node = doc.createElement(tag);
    if (value != null) node.textContent = String(value);
    if (className) node.className = className;
    parent.append(node);
    return node;
  };
  const table = (parent, titles, rows, {widths = [], className} = {}) => {
    const node = el(parent,'table',null,className), head = el(el(node,'thead'),'tr'), body = el(node,'tbody');
    titles.forEach((title,i) => { const th = el(head,'th',title); if (widths[i]) th.style.width = widths[i]; });
    for (const values of rows) {
      const tr = el(body,'tr');
      for (const value of values) {
        if (typeof value === 'function') value(el(tr,'td')); else el(tr,'td',value ?? '—');
      }
    }
    return node;
  };
  return {el, table};
}
function printDecision(signed) {
  return [ReportModel.decisionNames(signed).join(' · '),signed.justification,'Evidence: ' + (signed.evidence || '—'),
    signed.type === 'AcceptedRisk' && 'Accepted while: ' + ReportModel.decisionRule(signed),
    'Approved by ' + signed.approvedBy + ' on ' + signed.approvedAt + '. Expires ' + signed.expiresAt + '.'].filter(Boolean).join('\n');
}

// Render a fresh print document, so page limits, collapsed sections, dialog
// visibility and the working screen never determine the printed population.
// Open checks print in full, in the order to fix them. Everything else is a table row
// and framework codes stay out unless asked for: printing both in full for every check
// turned 111 checks into 455 pages.
function technicalReport(doc, {model,plan = {},overrides}, items, {full = false, everyCheck = false, mappings = false} = {}) {
  const {el, table:addTable} = printWriter(doc);
  doc.title = full ? 'Security assessment findings' : 'Selected assessment findings';
  el(doc.head,'style',[
    printMargins(model),'body{font:9.5pt/1.45 "Segoe UI",system-ui,sans-serif;overflow-wrap:anywhere;color:#162638;margin:0}',
    'article{border-top:1px solid #aab3be;margin:0 0 .9rem;padding-top:.6rem} h1,h2,h3,h4,article>small{break-after:avoid}',
    'h1{font-size:19pt;line-height:1.15;margin:0 0 .3rem} h2{font-size:13.5pt;margin:1.5rem 0 .5rem} h3{font-size:11pt;margin:0}',
    'h4{font-size:9.5pt;margin:.6rem 0 0} p{margin:.3rem 0;white-space:pre-wrap}',
    'table{border-collapse:collapse;width:100%;table-layout:fixed;margin:.4rem 0} thead{display:table-header-group}',
    'th,td{border:1px solid #bac8d1;text-align:left;vertical-align:top;padding:.25rem .4rem;white-space:pre-wrap} th{background:#eef3f5}',
    'tr{break-inside:avoid} .long tr{break-inside:auto} small{color:#394b61} .totals{font-size:11pt} .fail{color:#a12d22} .warning{color:#80480a} .review{color:#5d35a0}'
  ].join(''));
  const {body} = doc;
  const names = new Map((model.data.frameworks || []).map(def => [def.frameworkId || def.id, def.label || def.full]));
  const severities = ['critical','high','medium','low'];
  const rank = row => severities.includes(row.severity) ? severities.indexOf(row.severity) : severities.length;
  const rows = items.map(item => item.row);
  const needsWork = rows.filter(row => ['Fail','Warning','Review'].includes(row.status)).sort((a,b) => rank(a) - rank(b));
  const open = needsWork.filter(row => row.actionable && !row.otherFrameworksOnly), decided = needsWork.filter(row => !row.actionable);
  const rest = rows.filter(row => !needsWork.includes(row));

  el(body,'h1',doc.title);
  el(body,'p', [model.data.tenant?.[0]?.OrgDisplayName, model.data.assessedAt || 'Date unavailable'].filter(Boolean).join(' · '));
  if (model.data.reportExtras?.run?.quickScan) el(body,'p','Quick Scan · Critical and high severity only.');
  if (model.collection.sections.label) el(body,'p',model.collection.sections.label + '.');
  const order = ['Fail','Warning','Review','Pass','Info'].concat(ReportModel.unassessedOutcomes);
  const counts = new Map();
  for (const row of [...needsWork,...rest].sort((a,b) => order.indexOf(a.status) - order.indexOf(b.status))) {
    const label = ReportModel.resultLabel(row);
    counts.set(label,(counts.get(label) || 0) + 1);
  }
  el(body,'p',[...counts].map(([label,n]) => n + ' ' + label).join(' · '),'totals');
  el(body,'p',(full ? items.length + ' checks' : items.length + ' selected findings of ' + model.findings.length + ' collected') + '. Coverage ' + model.collection.state + '.');
  const hidden = model.findings.filter(row => row.hidden).length;
  if (hidden) el(body,'p',hidden+' hidden findings omitted. Counts still reflect collected results.');
  el(body,'small','Private technical detail. Includes observation values and evidence.');

  function detail(row) {
    const a = el(body,'article');
    el(a,'h3',row.setting || row.checkId);
    const line = el(a,'small');
    el(line,'b',ReportModel.resultLabel(row),String(row.status).toLowerCase());
    line.append(' · ' + [row.severity,row.checkId,row.section,row.domain,ReportModel.decisionLabel(row.decision)].filter(Boolean).join(' · '));
    const {observed,expected,fields,raw,grants} = ReportEvidence.details(row);
    const text = value => ReportEvidence.text(value) || 'Empty value';
    if (grants) {
      el(a,'h4','Observed');
      addTable(a,['Reported application','Permission'],grants.apps.flatMap(g => g.entries.map(token=>[g.names[0],token])));
      if (expected != null) { el(a,'h4','Expected'); el(a,'p',text(expected)); }
    } else if (observed != null || expected != null) {
      addTable(a,['Observed','Expected'],[[observed == null ? null : text(observed),expected == null ? null : text(expected)]],{className:'long'});
    }
    for (const [key,value] of [['Impact',row.impact],['Rationale',row.rationale],['How to fix',row.remediation]]) {
      if (value == null) continue;
      el(a,'h4',key);
      el(a,'p',text(value));
    }
    if (row.decision) {
      el(a,'h4','Assessor decision');
      el(a,'p',printDecision(row.decision));
    }
    const links = (row.references || []).map(ref => ref.url).filter(url => /^https:\/\//i.test(url));
    if (links.length) el(a,'p',links.join('\n'));
    if (raw != null) { el(a,'h4','Raw evidence'); el(a,'p',text(raw)); }
    const source = [...fields.map(([key,value]) => key + ': ' + ReportEvidence.text(value)),
      row.sourceRef && row.sourceRef.fileName + ' record ' + row.sourceRef.ordinal].filter(Boolean);
    if (source.length) el(a,'small',source.join(' · '));
    const controls = mappings ? Object.entries(row.fwMeta || {}) : [];
    if (controls.length) {
      el(a,'h4','Framework controls');
      for (const [id,meta] of controls) {
        const profiles = [meta?.profiles].flat().filter(Boolean).join(', ');
        el(a,'p',(names.get(id) || id) + ': ' + [meta?.controlId].flat().join(', ').replaceAll(';',', ') + (profiles && ' (' + profiles + ')'));
      }
    }
  }

  const planned = open.filter(row => ReportBriefing.laneVisible(overrides,row.effectiveLane));
  const omitted = open.length - planned.length;
  const lanes = ['now','soon','later'].map(id => [id,open.filter(row => row.effectiveLane === id)]).filter(([,list]) => list.length);
  if (planned.length) {
    el(body,'h2','Action plan');
    addTable(body,['Timing','Severity','Finding','Check','Owner','Ticket'],lanes.flatMap(([id,list]) => list.filter(row => planned.includes(row)).map(row =>
      [ReportExplore.lanes[id],row.severity,row.setting,row.checkId,plan[row.instanceId]?.owner,plan[row.instanceId]?.ticket])),
    {widths:['10%','11%','33%','22%','13%','11%']});
  }
  if (omitted) el(body,'p',omitted + (omitted === 1 ? ' open check' : ' open checks') + ' omitted from the action plan due to hidden lanes.');
  const section = (title,list) => {
    if (!list.length) return;
    el(body,'h2',title + ' · ' + list.length);
    for (const row of list) detail(row);
  };
  for (const [id,list] of lanes) section('Open checks · ' + ReportExplore.lanes[id],list);
  section('Open checks for other frameworks',needsWork.filter(row => row.actionable && row.otherFrameworksOnly));
  section('Checks with a recorded decision',decided);
  if (everyCheck) section('Passed and other checks',rest);
  else if (rest.length) {
    el(body,'h2','Passed and other checks · ' + rest.length);
    addTable(body,['Result','Finding','Check','Observed'],rest.map(row => [ReportModel.resultLabel(row),row.setting,row.checkId,
      ReportEvidence.text(ReportEvidence.details(row).observed ?? '—')]),{widths:['12%','32%','22%','34%'],className:'long'});
  }
  if (full && model.indicators.length) section('Investigation results',model.indicators.filter(row => !row.hidden));
  if (full) {
    el(body,'h2','Collection');
    addTable(body,['Section','Collector','Status','Details'],model.collection.collectors.map(c => [c.Section,c.Collector,c.Status,c.Error]));
  }
  if (full) {
    const {data} = model;
    const show = key => !overrides?.hiddenElements?.includes('appendix-' + key);
    const inventory = data.reportExtras?.schemaVersion === '1.0' ? data.reportExtras.inventory : null;
    const fields = (label, values) => {
      const rows = Object.entries(values || {}).filter(([,v]) => v != null && v !== '');
      if (!rows.length) return;
      el(body,'h3',label);
      const text = v => Number.isFinite(v.yes) && Number.isFinite(v.known) ? v.yes + ' of ' + v.known + (v.unknown ? ' · ' + v.unknown + ' unknown' : '') : ReportEvidence.text(v);
      addTable(body,['Field','Value'],rows.map(([k,v]) => [k,text(v)]));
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

// Print a separate document from a hidden frame. Browsers suggest the page title as the
// PDF file name, so lend it the export's name while the print window opens.
function printDocument(name, fill, notify) {
  const frame = document.createElement('iframe');
  frame.setAttribute('title','Print preview');
  frame.dataset.transient = 'true';
  // As wide as paper: the browser also lays the document out for the frame, and a narrow
  // frame gives every letter its own line. That took seconds for a large tenant.
  frame.style.cssText = 'position:fixed;width:800px;height:1px;left:-820px;top:0;border:none';
  document.body.append(frame);
  const title = document.title;
  try {
    const view = frame.contentWindow;
    fill(view.document);
    view.addEventListener('afterprint',() => setTimeout(() => frame.remove(),0),{once:true});
    document.title = name;
    view.print();
  } catch {
    frame.remove();
    notify('Printing is unavailable in this browser.');
  } finally { document.title = title; }
}
