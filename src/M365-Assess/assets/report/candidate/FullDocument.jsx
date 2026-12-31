// The whole report as one document, for people who read a PDF from front to back. It says
// what the pages of this report say, in the same order of urgency, and spells out every check.
// Lists that grow with the tenant are cut at fullDocumentLimit, and the document says so.
const fullDocumentLimit = 100;

function fullDocumentStyle(model) {
  const accent = brandColor('--brand-accent','#08605d'), soft = brandColor('--brand-soft','#edf6f5');
  return [printMargins(model),
    // The cover has the same facts in large type.
    '@page :first{' + ['top-left','top-right','bottom-left','bottom-right'].map(box => '@' + box + '{content:none}').join('') + '}',
    'body,table{font:9.5pt/1.5 "Segoe UI",system-ui,sans-serif;overflow-wrap:anywhere;color:#162638} body{margin:0} a{color:' + accent + '} small,.muted{color:#394b61;font-size:8.5pt}',
    'section,nav{break-before:page} h1,h2,h3,h4,h5{color:#142e46;break-after:avoid;margin:0} h2{font-size:20pt;line-height:1.2;padding-bottom:.35rem;margin-bottom:.8rem;border-bottom:3px solid ' + accent + '}',
    // Letters that reach above the top of a page make the browser write the heading twice in the bookmarks.
    'h2,h4{padding-top:.12em} h3{font-size:14pt;margin:1.6rem 0 .4rem} h2+h3{margin-top:.6rem} section>h3:first-child{margin-top:0} h4{font-size:11.5pt;line-height:1.3} section>h4{margin-top:1.1rem} section>h4+p{break-after:avoid} h5{font-size:9.5pt;margin:.7rem 0 .1rem} p{margin:.3rem 0;white-space:pre-wrap;orphans:3;widows:3}',
    'ul,ol{margin:.3rem 0;padding-left:1.3rem} li{margin:.15rem 0} pre{font:8.5pt/1.45 Consolas,"Liberation Mono",monospace;white-space:pre-wrap;background:#f1f4f6;padding:.45rem .6rem;margin:.2rem 0}',
    'table{border-collapse:collapse;width:100%;table-layout:fixed;margin:.5rem 0} thead{display:table-header-group} th,td{box-sizing:border-box;border:1px solid #bac8d1;text-align:left;vertical-align:top;padding:.28rem .45rem;white-space:pre-wrap} th{background:#eef3f5;font-size:8.5pt;overflow-wrap:normal} th.see{width:9%} td.see{overflow-wrap:normal}',
    'td p,td ul{margin-block:0} tr{break-inside:avoid} .long tr{break-inside:auto} .evidence{font-size:8.5pt}',
    'article{border-top:1px solid #aab3be;margin:1.1rem 0 0;padding-top:calc(.7rem - 1.4pt)} .meta{color:#394b61;break-after:avoid} .steps{border-left:3px solid ' + accent + ';padding-left:.7rem} .controls{font-size:8pt;color:#394b61}',
    '.fail,.critical{color:#a12d22} .warning,.high{color:#80480a} .review{color:#5d35a0} .pass{color:#1b6440} .meta b,td b{font-weight:700}',
    '.note{background:' + soft + ';padding:.55rem .8rem;margin:.7rem 0;break-inside:avoid} .note p:first-child{margin-top:0} .note p:last-child{margin-bottom:0}',
    '.facts{display:grid;grid-template-columns:repeat(4,1fr);gap:.8rem;background:' + soft + ';padding:.8rem;margin:.8rem 0;break-inside:avoid} .facts strong{display:block;font-size:19pt;line-height:1.25;color:' + accent + '} .facts small{display:block}',
    '.cover{display:flex;flex-direction:column;min-height:225mm;border-top:8px solid ' + accent + ';padding-top:45mm;box-sizing:border-box} .cover img{align-self:flex-start;max-width:65mm;max-height:22mm;margin-bottom:14mm}',
    '.cover h1{font-size:31pt;line-height:1.12;margin:.2rem 0 .5rem} .cover>p{font-size:13pt} .cover dl{display:grid;grid-template-columns:42mm 1fr;gap:.35rem 0;margin:14mm 0;font-size:11pt} .cover dt{font-weight:600} .cover dd{margin:0} .cover .note{margin-top:auto}',
    'nav div{columns:2;column-gap:9mm;margin-top:.8rem} nav ul{list-style:none;margin:0 0 .7rem;padding:0;break-inside:avoid} nav a{display:flex;gap:.5rem;color:inherit;text-decoration:none} nav li:first-child{font-weight:700} nav b{flex:0 0 2.3rem;font-weight:inherit;color:' + accent + '}',
  ].join('');
}

// Builds the document. Chapters, their parts and the checks number themselves. A browser does
// not say on which page something lands, so the text refers to these numbers, and the top of
// every page shows the number and the name of the chapter or product that it belongs to.
function fullDocumentWriter(doc, model) {
  const {el, table} = printWriter(doc);
  const main = el(doc.body,'main'), entries = [], numbers = new Map(), references = [];
  const {label} = CaAnalysis.inventory(model);
  const w = {doc, entries, el, table, main};
  const add = w.add = (tag, value, className) => el(w.main,tag,value,className);
  const text = w.text = value => add('p',value);
  let chapters = 0, parts = 0, checks = 0;
  const number = (id, value) => { numbers.set(id,value); return value; };
  const header = (name, title) => el(doc.head,'style','@page ' + name + '{@top-right{content:' + printText(title) + '}}');
  function sheet(name, title) {
    w.main = el(main,'section');
    w.main.style.setProperty('page',name);
    header(name,title);
  }
  w.chapter = (title, intro) => {
    const id = 'chapter-' + ++chapters, name = number(id,String(chapters)) + ' ' + title;
    parts = checks = 0;
    sheet(id,name);
    add('h2',name).id = id;
    entries.push({id, title, parts:[]});
    if (intro) text(intro);
    return id;
  };
  w.part = (title, {id = 'part-' + chapters + '-' + (parts + 1), own = false} = {}) => {
    const name = number(id,chapters + '.' + ++parts) + ' ' + title;
    checks = 0;
    if (own && parts > 1) sheet(id,name); else if (own) header('chapter-' + chapters,name);
    add('h3',name).id = id;
    entries.at(-1).parts.push({id, title});
    return id;
  };
  w.check = (parent, id, title) => {
    el(parent,'h4',number(id,[chapters,parts,++checks].filter(Boolean).join('.')) + ' ' + title);
    parent.id = id;
  };
  const link = w.link = (parent, id, value) => { const a = el(parent,'a',value); a.setAttribute('href','#' + id); return a; };
  // Most tables point forward, so the numbers are filled in at the end.
  w.see = id => td => { td.className = 'see'; references.push([link(td,id),id]); };
  w.finish = () => { for (const [a,id] of references) a.textContent = numbers.get(id) || '—'; };
  w.number = id => numbers.get(id);
  // A table whose last column says where to read about each row.
  w.pointing = (parent, titles, rows, options) => {
    const node = table(parent,[...titles,'See'],rows.map(([id,...cells]) => [...cells,w.see(id)]),options);
    node.querySelector('thead th:last-child').className = 'see';
    return node;
  };
  const more = w.more = (parent, total, name = 'more', shown = fullDocumentLimit) => {
    if (total > shown) el(parent,'p',(total - shown).toLocaleString() + ' ' + name + ' left out here. The interactive report has all of them.','muted');
  };
  w.listed = (parent, titles, rows, options) => { table(parent,titles,rows.slice(0,fullDocumentLimit),options); more(parent,rows.length); };
  w.facts = (parent, pairs) => {
    const rows = pairs.filter(([,value]) => value != null && value !== '');
    if (rows.length) table(parent,['What','Value'],rows,{widths:['38%']});
    return rows.length;
  };

  // A long list can name the same thing many times, such as one app with a grant for each person.
  const repeated = w.repeated = list => {
    const counts = new Map();
    for (const item of list) counts.set(item,(counts.get(item) || 0) + 1);
    return [...counts].map(([item,n]) => n > 1 ? item + ' (' + n + ' times)' : item);
  };
  const caption = key => /^(upn|userPrincipalName)$/i.test(key) ? 'Account' : ReportAssessment.label(key);
  // Recorded evidence can have any shape. Records become a table, lists a line, and an ID gets the name the run knows for it.
  const guid = /^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i;
  const empty = value => value == null || value === '' || typeof value === 'object' && !Object.keys(value).length;
  const record = value => value && typeof value === 'object' && !Array.isArray(value);
  const inline = w.inline = value => {
    if (empty(value)) return '—';
    if (Array.isArray(value)) {
      const items = repeated(value.map(inline));
      return items.slice(0,fullDocumentLimit).join(', ') + (items.length > fullDocumentLimit ? ' and ' + (items.length - fullDocumentLimit).toLocaleString() + ' more' : '');
    }
    if (record(value)) return Object.entries(value).filter(([,v]) => !empty(v)).map(([k,v]) => caption(k) + ': ' + inline(v)).join('; ');
    const name = typeof value === 'string' && guid.test(value) ? label(value) : value;
    return name === value ? String(value) : name + ' (' + value + ')';
  };
  const evidence = w.evidence = (parent, value) => {
    if (Array.isArray(value) && value.length && value.every(record)) {
      const shown = value.slice(0,fullDocumentLimit);
      const filled = [...new Set(shown.flatMap(Object.keys))].filter(key => shown.some(item => !empty(item[key])));
      // Next to a name, a column of IDs only takes the space that the name needs.
      const named = filled.some(key => /name|upn|mail/i.test(key) && shown.every(item => !empty(item[key])));
      const keys = filled.filter(key => !named || !shown.every(item => empty(item[key]) || guid.test(item[key])));
      if (keys.length && keys.length < 7) table(parent,keys.map(caption),shown.map(item => keys.map(key => inline(item[key]))),{className:'long'});
      else for (const item of shown) el(parent,'p',inline(item));
      more(parent,value.length);
    } else if (record(value)) {
      const nested = ([,v]) => Array.isArray(v) && v.length > 0 && v.every(record);
      const pairs = Object.entries(value).filter(([,v]) => !empty(v));
      const flat = pairs.filter(pair => !nested(pair));
      if (flat.length) table(parent,['Recorded','Value'],flat.map(([k,v]) => [caption(k),inline(v)]),{widths:['32%'],className:'long'});
      for (const [k,v] of pairs.filter(nested)) { el(parent,'p',caption(k) + ' · ' + v.length.toLocaleString()); evidence(parent,v); }
    } else el(parent,'p',inline(value));
  };
  return w;
}

// An empty table cell reads better than a word that does not fit.
const rate = stats => stats.observed.denominator ? briefPercent(stats.observed) : null;
const capital = value => value?.replace(/^./,c => c.toUpperCase());

// Everything the report knows about one check, in the same parts and order every time.
function fullDocumentCheck(w, model, row) {
  const {el, table} = w;
  const a = el(w.main,'article');
  w.check(a,'check-' + row.instanceId,row.setting || row.checkId);
  const open = ['Fail','Warning','Review'].includes(row.status);
  const meta = el(a,'p',null,'meta');
  el(meta,'b',ReportModel.resultLabel(row),String(row.status).toLowerCase());
  const timing = row.actionable && ReportExplore.lanes[ReportExplore.sequence(row)];
  meta.append([row.severity && ' · ' + capital(row.severity) + ' severity',
    timing && ' · Timing: ' + timing, row.actionable && row.effort && ' · Effort: ' + row.effort,
    row.decision && ' · ' + ReportModel.decisionLabel(row.decision), ' · ' + row.checkId].filter(Boolean).join(''));

  const missing = ReportEvidence.notCollected(row);
  if (missing) {
    el(a,'h5','Why it was not collected');
    el(a,'p',missing.full + (missing.permission ? '\nAccess needed: ' + missing.permission : ''));
  }
  const {observed, expected, fields, raw, grants, list} = ReportEvidence.details(row);
  const value = v => {
    if (v == null || v === '') return v === '' ? 'Empty value' : 'Nothing recorded';
    const [, count = '', rest] = typeof v === 'string' && /^(\d+ [^:;]+: )?(.*)$/s.exec(v) || [], items = rest ? rest.split('; ') : [];
    return items.length > 5 ? count + w.repeated(items).join('; ') : w.inline(v);
  };
  if (!missing && (observed != null || expected != null)) table(a,['What was found','What is recommended'],[[
    grants ? grants.count + ' permissions held by ' + grants.apps.length + (grants.apps.length === 1 ? ' app' : ' apps') + ', listed below'
      : list ? td => { td.append(list.heading); const ul = el(td,'ul'); for (const item of list.items) el(ul,'li',item); }
      : value(observed), value(expected)]],{className:'long'});
  if (grants) {
    const items = grants.apps.flatMap(app => ReportPermissions.list(app.entries).map(p => [app.names[0],p.name,p.effect ? 'Can ' + p.effect : null]));
    w.listed(a,['App','Permission','What it allows'],items,{widths:['30%','32%']});
    if (grants.note) el(a,'p',grants.note + '.','muted');
  }
  if (row.intentDesign) { el(a,'h5','Configured by design'); if (row.intentRationale) el(a,'p',row.intentRationale); }

  // General guidance for a family of checks says little about one that needs no action.
  const [kind, impact] = open || ReportEvidence.present(row.impact) ? ReportFinding.risk(row) : [];
  const general = kind && kind !== 'Risk', own = ReportEvidence.present(row.rationale);
  const why = [...new Set((general ? [row.rationale,impact] : [impact,row.rationale]).filter(ReportEvidence.present))];
  if (why.length) {
    el(a,'h5',general && !own ? 'Why it matters (general guidance)' : 'Why it matters');
    for (const reason of why) el(a,'p',ReportEvidence.text(reason));
  }
  if (row.remediation) {
    el(a,'h5',row.isIndicator ? open ? 'What to do' : 'Next step' : row.status === 'Review' ? 'What to verify' : open ? 'How to fix it' : ReportModel.unassessedOutcomes.includes(row.outcome) ? 'Next step' : 'How to configure it');
    const steps = el(a,'div',null,'steps');
    for (const {kind:type, text} of ReportFinding.guidance(row.remediation)) {
      if (type === 'command') el(steps,'p','Run this in PowerShell:');
      el(steps,type === 'command' || type === 'code' ? 'pre' : 'p',(missing ? text.replace('described under Limitations','described above') : text).replaceAll('\x60',''));
    }
    const first = row.fixFirst && model.findings.find(item => !item.hidden && ptBaseId(item.checkId) === row.fixFirst.checkId);
    if (first) { const p = el(steps,'p','Do this one first: '); w.link(p,'check-' + first.instanceId,first.setting || first.checkId); }
  }
  const microsoft = ReportSecureScore.note(row);
  if (microsoft) { el(a,'h5',microsoft.heading); el(a,'p',microsoft.title + '\n' + microsoft.said + '\n' + microsoft.text); }
  if (row.decision) { el(a,'h5','Assessor decision'); el(a,'p',printDecision(row.decision)); }

  const events = row.isIndicator ? huntTable(ReportBriefing.events(row).samples) : null;
  if (events?.columns.length) {
    el(a,'h5','Events');
    if (events.same.length) el(a,'p','Every event · ' + events.same.map(([k,v]) => k + ': ' + v).join(' · '));
    w.listed(a,events.columns.map(k => HUNT_LABELS[k] || k),events.rows,{className:'long evidence'});
  } else {
    // Some evidence repeats, item by item, what was found.
    const told = v => Array.isArray(v) && v.length > 0 && v.every(item => typeof item === 'string' && String(observed).includes(item));
    const rest = raw && typeof raw === 'object' && !Array.isArray(raw) ? Object.fromEntries(Object.entries(raw).filter(([,v]) => !told(v))) : told(raw) ? null : raw;
    // Lists that are all empty would leave a heading with nothing under it.
    const filled = v => v != null && v !== '' && (typeof v !== 'object' || Object.values(v).some(filled));
    if (filled(rest)) {
      el(a,'h5','Evidence');
      w.evidence(el(a,'div',null,'evidence'),rest);
    }
  }
  const refs = ReportFinding.references(row);
  if (refs.length) {
    el(a,'h5','Learn more');
    for (const ref of refs) {
      const p = el(a,'p'), link = el(p,'a',ref.title || ref.url);
      link.setAttribute('href',ref.url);
    }
  }
  const {defs, order} = ReportCompliance.catalog(model);
  const most = 5;
  const controls = ReportCompliance.memberships(row).sort((x,y) => (order.get(x) ?? order.size) - (order.get(y) ?? order.size))
    .map(id => [defs.get(id)?.full || id,ReportCompliance.controls(row,id)]).filter(([,codes]) => codes.length)
    .map(([name,codes]) => name + ': ' + codes.slice(0,most).join(', ') + (codes.length > most ? ' and ' + (codes.length - most) + ' more' : ''));
  if (controls.length) { el(a,'h5','Framework controls'); el(a,'p',controls.join(' · '),'controls'); }
  const source = [...fields.map(([key,v]) => key + ': ' + ReportEvidence.text(v)),
    row.sourceRef && 'File: ' + row.sourceRef.fileName + ', record ' + row.sourceRef.ordinal].filter(Boolean);
  if (source.length) el(a,'p',source.join(' · '),'controls');
}

// One priority of the Briefing with everything behind it.
function fullDocumentPriority(w, group) {
  const {el} = w, box = el(w.main,'article');
  el(box,'h4',group.headline);
  const meta = el(box,'p',null,'meta');
  el(meta,'b',capital(group.level),group.level);
  const timing = BriefPriorities.timing(group.rows);
  meta.append(' severity' + (group.breakdown && ' · ' + group.breakdown) + (timing && ' · Timing: ' + timing));
  if (group.exposures.length) {
    el(box,'h5','What was found');
    for (const item of group.exposures) el(box,'p',item.sentence);
  }
  const impact = group.impact || group.rows[0]?.impact || group.rows[0]?.rationale;
  if (impact) { el(box,'h5','Why it matters'); el(box,'p',impact); }
  el(box,'h5','What to do');
  const steps = el(box,'div',null,'steps');
  for (const text of new Set([group.guidance,...group.exposures.map(item => item.fix)])) if (text) el(steps,'p',text);
  if (group.credit) el(box,'p',group.credit);
  for (const item of group.exposures) {
    el(box,'h5',group.exposures.length > 1 ? 'How we know: ' + item.sentence : 'How we know');
    const facts = el(box,'ul');
    for (const step of item.chain) el(facts,'li',step.text);
    el(box,'p',[item.certainty === 'Proven' ? 'Proven by this run.' : 'Likely. Some data is missing.',item.note].filter(Boolean).join(' '),'muted');
    if (item.who.length) w.listed(box,[item.whoLabel,'Why they are listed'],item.who.map(({name, reasons}) => [name,reasons.join(' · ') || item.clear || null]),{widths:['42%']});
  }
  if (group.rows.length) {
    el(box,'h5',group.exposures.length ? 'Related checks' : 'Checks');
    w.pointing(box,['Check','Result','Severity'],group.rows.map(row => ['check-' + row.instanceId,row.setting || row.checkId,ReportModel.resultLabel(row),capital(row.severity)]),{widths:['58%','18%','15%']});
  }
}

function fullDocument(doc, props) {
  const {model, overrides} = props;
  const {data, totals, collection} = model;
  const company = data.tenant?.[0]?.OrgDisplayName, day = ReportDelivery.assessmentDay(model);
  doc.documentElement.lang = 'en';
  doc.title = 'Microsoft 365 security assessment: full report';
  const w = fullDocumentWriter(doc,model);
  const {el} = w, body = w.main;
  el(doc.head,'style',fullDocumentStyle(model));
  const visible = key => !overrides?.hiddenElements?.includes(key);
  const rows = model.findings.filter(row => !row.hidden), hidden = model.findings.length - rows.length;
  const rank = row => PT_SEV_RANK[row.severity] ?? 9;
  const results = ['Fail','Warning','Review','Pass','Info',...ReportModel.unassessedOutcomes];
  const sorted = list => [...list].sort((x,y) => rank(x) - rank(y) || results.indexOf(x.outcome) - results.indexOf(y.outcome));
  const attention = row => ['Fail','Warning','Review'].includes(row.status) && row.actionable;

  // A product area is a chapter part. Most urgent first, like the Domains cards.
  const byDomain = new Map();
  for (const row of rows) {
    const name = row.domain || row.section || 'Other checks';
    byDomain.set(name,[...(byDomain.get(name) || []),row]);
  }
  const {entries} = ReportExplore.index(model);
  const urgency = ExploreAreas.project(model,entries,'domain').map(tile => tile.label);
  const domains = [...byDomain].sort(([x],[y]) => (urgency.indexOf(x) + 1 || 99) - (urgency.indexOf(y) + 1 || 99))
    .map(([name,list],i) => ({name, list, id:'domain-' + (i + 1), stats:ReportModel.summarize(list)}));

  w.chapter('How to read this report');
  const goals = [];
  w.text('This document has the whole assessment written out: every check, what was found and how to fix it. You do not have to read all of it. The first chapters say what matters most and what to do. The others are there to look things up. A very long list stops after ' + fullDocumentLimit + ' rows and says so.');
  const table = el(w.main,'div');
  w.add('h3','What each check tells you');
  w.table(w.main,['Part','What it says'],[
    ['What was found','The setting as it was on the day of the assessment.'],
    ['What is recommended','The setting that the check expects.'],
    ['Why it matters','What can go wrong when the setting stays as it is.'],
    ['How to fix it','The steps for an administrator. For a result that needs a review, this part says what to verify.'],
    ['Evidence','The accounts, policies or values behind the result, when they were recorded.'],
    ['Framework controls','The requirements in CIS, NIST and other standards that the check relates to, five of each at most. The compliance workbook has them all.'],
  ],{widths:['28%']});
  w.add('h3','What the results mean');
  w.table(w.main,['Result','Meaning'],resultMeanings,{widths:['28%']});
  w.text('Severity says how important a check is, even when it passes. Timing suggests when to act: now, next or later.');
  w.add('h3','If something is not clear');
  const help = w.add('ol');
  for (const text of ['Look for the word in “Words used in this report” near the end.',
    'Follow the links under “Learn more”. They open Microsoft’s own explanation.',
    'Ask the person who sent you this report. Give them the ID of the check, such as ' + (rows[0]?.checkId || 'ENTRA-ADMIN-001.1') + '. It stands next to the result, and it leads them to the same place.']) el(help,'li',text);

  const glance = w.chapter('Results at a glance');
  goals.push(['See the results in numbers',glance]);
  if (data.reportExtras?.run?.quickScan) w.text('Quick Scan · Critical and high severity only.');
  if (collection.sections.label) w.text(collection.sections.label + '.');
  if (totals.total) {
    const facts = w.add('div',null,'facts');
    const fact = (label, value, text) => { const box = el(facts,'div',label); el(box,'strong',value); el(box,'small',text); };
    fact('Checks',totals.total,totals.scored + ' passed, failed or raised a warning');
    fact('Observed pass rate',briefPercent(totals.observed),totals.observed.numerator + ' of ' + totals.observed.denominator + ' scored checks passed');
    fact('Open checks',totals.open,'Failures, warnings and reviews that wait for you');
    fact('Not assessed',totals.unassessed,ReportModel.unassessedReasons(totals).join(', ') || 'Every check has a result');
    w.text('With manual reviews counted as not passed, the pass rate is ' + briefPercent(totals.readiness) + '. Neither rate measures compliance.');
  } else w.text('This run recorded no configuration checks.');
  if (hidden) w.text(briefCheckCount(hidden) + ' left out by the assessor. The totals still count ' + (hidden === 1 ? 'it' : 'them') + '.');
  if (model.elsewhere.length) w.text('The priorities and the action plan cover ' + model.applicable.join(', ') + '. ' + briefCheckCount(model.elsewhere.length) + ' for other frameworks ' + (model.elsewhere.length === 1 ? 'has its' : 'have their') + ' own list at the end of the plan.');
  const open = model.open.filter(row => !row.hidden);
  if (open.length) {
    w.part('Open checks by severity');
    const count = (level, status) => open.filter(row => (level ? row.severity === level : !Object.hasOwn(PT_SEV_RANK,row.severity)) && (!status || row.status === status)).length;
    w.table(w.main,['Severity','Failed','Warning','To review','Total'],[...Object.keys(PT_SEV_RANK),''].filter(level => count(level)).map(level =>
      [capital(level) || 'Not rated',count(level,'Fail'),count(level,'Warning'),count(level,'Review'),count(level)]));
  }
  const areas = ExploreAreas.project(model,entries,'area').filter(tile => tile.total);
  if (areas.length) {
    w.part('Security areas');
    w.table(w.main,['Area','What it covers','Result','Open'],areas.map(tile => [tile.label,tile.about,tile.verdict,tile.open + ' of ' + tile.total]),{widths:['22%','43%','20%','15%']});
  }
  if (domains.length) {
    w.part('Results by product');
    w.pointing(w.main,['Product','Checks','Passed','Failed','Warning','Review','Other','Pass rate'],domains.map(({name, id, stats}) => [id,name,stats.total,stats.counts.Pass,
      stats.counts.Fail,stats.counts.Warning,stats.counts.Review,stats.counts.Info + stats.unassessed + stats.other,rate(stats)]),{widths:['22%']});
  }

  const {priorities, more} = ReportBriefing.project(model,{showIndicators:visible('briefing-indicators'), showExposures:visible('briefing-exposures')});
  if (priorities.length) {
    const id = w.chapter('Top priorities','Start here. These subjects carry the most risk, the most urgent one first.');
    goals.unshift(['Know what to do first',id]);
    for (const group of priorities) fullDocumentPriority(w,group);
    if (more.length) {
      w.part('Also found');
      for (const group of more) fullDocumentPriority(w,group);
    }
  }
  const dates = visible('briefing-coming-up') ? ReportComingUp.project(model) : [];
  if (dates.length) {
    goals.push(['See what Microsoft switches off, and when',w.chapter('Coming up','Microsoft switches these off. What uses them stops working, even if nothing is wrong today. The dates do not change a score.')]);
    for (const entry of dates) {
      w.part(entry.when + ' · ' + entry.title);
      w.text(entry.text + ' ' + entry.stops);
      w.text('What to do: ' + entry.action);
      if (entry.items.length) w.listed(w.main,entry.headers,entry.items);
      w.text('Source: ' + entry.source.title + ', ' + entry.source.url + '. The date was last checked on ' + entry.checkedDay + '.');
    }
  }
  const planned = [...['now','soon','later'].filter(lane => ReportBriefing.laneVisible(overrides,lane)).map(lane =>
    [briefLanes[lane],sorted(open.filter(row => row.effectiveLane === lane))]),
  ['For other frameworks',sorted(model.elsewhere.filter(row => !row.hidden))]].filter(([,list]) => list.length);
  if (planned.length) {
    goals.splice(1,0,['See every open check in the order to fix it',w.chapter('Action plan','Every open check in the order to work on it. The last column has the number of the check. Look it up there for the steps.')]);
    for (const [title, list] of planned) {
      w.part(title + ' · ' + briefCheckCount(list.length));
      w.pointing(w.main,['Check','Result','Severity','Effort'],list.map(row => ['check-' + row.instanceId,row.setting || row.checkId,ReportModel.resultLabel(row),capital(row.severity),capital(row.effort)]),{widths:['48%','18%','13%','12%']});
    }
    const left = open.length - planned.filter(([title]) => title !== 'For other frameworks').reduce((n,[,list]) => n + list.length,0);
    if (left) w.text(briefCheckCount(left) + ' left out of the plan, because their timing is hidden in this report.');
  }

  if (domains.length) {
    goals.push(['Read about one check or product',w.chapter('Every check in detail','Grouped by product, the most urgent product first. In each group, the checks that need attention come before the others.')]);
    for (const {name, list, id, stats} of domains) {
      w.part(name,{id, own:true});
      w.text(briefCheckCount(stats.total) + (stats.scored ? ' · ' + stats.counts.Pass + ' of ' + stats.scored + ' scored checks passed' : '') + (stats.open ? ' · ' + stats.open + ' open' : ''));
      for (const row of [...sorted(list.filter(attention)),...sorted(list.filter(row => !attention(row)))]) fullDocumentCheck(w,model,row);
    }
  }
  fullDocumentTenant(w,props,goals);

  // The terms are looked up in the finished text, so only words that a reader meets are explained.
  const words = fullDocumentTerms.filter(([,pattern]) => pattern.test(body.textContent));
  if (words.length) {
    goals.push(['Look up a word',w.chapter('Words used in this report')]);
    w.table(w.main,['Word','What it means'],words.map(([term,,text]) => [term,text]),{widths:['28%']});
  }
  if (rows.length) {
    goals.push(['Find a check by its name',w.chapter('Index of checks')]);
    w.pointing(w.main,['Check','ID','Result'],[...rows].sort((x,y) => ReportInventory.compare()(x.setting,y.setting)).map(row =>
      ['check-' + row.instanceId,row.setting || row.checkId,row.checkId,ReportModel.resultLabel(row)]),{widths:['43%','30%','18%']});
  }
  w.pointing(table,['If you want to'],goals.map(([goal,id]) => [id,goal]));

  const cover = doc.createElement('header'), nav = doc.createElement('nav');
  cover.className = 'cover';
  body.before(cover,nav);
  const logo = data.whiteLabel && (data.reportLogo || data.tenantLogo);
  if (/^data:image\//.test(logo)) { const img = el(cover,'img'); img.src = logo; img.alt = ''; }
  el(cover,'p','Microsoft 365 security assessment');
  el(cover,'h1',company || 'Full report');
  if (company) el(cover,'p','Full report');
  const about = el(cover,'dl');
  const {assessed} = collection.sections;
  for (const [label, value] of [['Assessed on',day || 'Date unavailable'],['Checks',totals.total],['Services',assessed.join(', ')],['Focus',model.applicable.join(', ')]])
    if (value) { el(about,'dt',label); el(about,'dd',value); }
  const note = el(cover,'div',null,'note');
  el(note,'p',data.redacted ? 'Names, values and records are left out of this copy.' : 'Private. This document names accounts, settings and evidence. Share it only with people who need it.');
  el(note,'p','It describes the tenant on the day of the assessment. It does not certify compliance.');
  el(nav,'h2','Contents');
  const list = el(nav,'div');
  for (const entry of w.entries) {
    const ul = el(list,'ul');
    for (const {id, title} of [entry,...entry.parts]) {
      const a = w.link(el(ul,'li'),id);
      el(a,'b',w.number(id));
      el(a,'span',title);
    }
  }
  el(nav,'p','The top of every page shows the number and the name of the part that you are in.','muted');
  w.finish();
}
