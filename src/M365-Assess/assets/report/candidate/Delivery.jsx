// A white label report with brand colors carries them into its summaries.
function brandColor(name, fallback) {
  const page = globalThis.getComputedStyle?.(document.documentElement);
  return /^#[0-9a-f]{6}$/.exec(page?.getPropertyValue(name).trim())?.[0] || fallback;
}

// Each delivery format has its own data boundary. In particular, the summary does
// not clone report HTML, scripts or user-supplied strings.
const ReportDelivery = (() => {
  function boundary(model) {
    const extra = model.data.reportExtras;
    const sourceMode = extra?.schemaVersion === '1.0' ? extra.run?.includeReportSources : undefined;
    const declared = sourceMode === true;
    const files = Array.isArray(extra?.artifacts) ? extra.artifacts : [];
    const embedded = Array.isArray(extra?.sources) && extra.sources.some(s => s?.rows != null);
    const invalid = !declared && (embedded || files.length > 0 || extra?.run?.includeReportSources === true);
    return {privateRun:declared, lightweight:!invalid && sourceMode === false,
      blocked:invalid, files:declared ? files : []};
  }

  function save(name, content, mime = 'text/html;charset=utf-8') {
    const link = document.createElement('a');
    link.href = URL.createObjectURL(new Blob([content], {type:mime}));
    link.download = name;
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 30000);
  }

  // Assessment logs have a local timestamp, while some reports use ISO.
  // Keep the recorded calendar day even when the reader is in another zone.
  function assessmentDay(model) {
    const raw = model.data.assessedAt;
    if (typeof raw !== 'string') return '';
    const match = /^(\d{4}-\d{2}-\d{2})(?:[T ](\d{2}:\d{2}:\d{2}(?:\.\d+)?)(Z|[+-]\d\d:\d\d)?)?$/.exec(raw);
    if (!match || match[1].startsWith('0000-')) return '';
    const [,day,time = '00:00:00',zone = 'Z'] = match;
    return Number.isFinite(ReportModel.decisionTime(day + 'T' + time + zone)) ? day : '';
  }
  // The summary carries no tenant details, so its name does not either.
  function summaryName(model, extension = '.html') {
    return ['Executive-Summary', assessmentDay(model)].filter(Boolean).join('-') + extension;
  }
  // Every other file identifies the tenant inside. Name it the same way, so the files of
  // two customers never look alike. Avoid "Assessment-Report" and "Compliance-Matrix":
  // the evidence package finds the original files in the assessment folder by those names.
  function fileName(model, content, extension) {
    const company = String(model.data.tenant?.[0]?.OrgDisplayName || '').normalize('NFC')
      .replace(/[^\p{L}\p{M}\p{N}]+/gu,'-').slice(0,40).replace(/^-+|-+$/g,'');
    return [company || 'Assessment', content, assessmentDay(model)].filter(Boolean).join('-') + extension;
  }

  function summary(model) {
    const day = assessmentDay(model);
    const {totals, collection} = model;
    const ratio = rate => rate.denominator
      ? rate.percent + '% <small>' + rate.numerator + ' of ' + rate.denominator + ' passed</small>' : 'Unavailable';
    const coverageNote = collection.state === 'Complete' ? 'Collection was complete for the selected scope.' :
      collection.state === 'Incomplete' ? 'Collection was incomplete. Scores reflect only the available evidence.' :
        'Collection coverage could not be confirmed. Verify which services were assessed.';
    const urgent = model.open.filter(row => row.severity === 'critical').length;
    const {hunt, priorities, more, collectorGaps} = ReportBriefing.project(model);
    const indicators = hunt.hits.length;
    const topics = priorities.map(group => {
      const topic = BriefPriorities.publicTopic(group);
      if (!topic) return '';
      const timing = BriefPriorities.timing(group.rows);
      return '<li><b>' + topic[0] + '</b> · ' + (group.rows.length ? briefCheckCount(group.rows.length) : briefExposureCount(group.exposures.length)) + (timing && ' · ' + timing) +
        '<br>' + topic[1] + '</li>';
    }).join('');
    // Topics that ranked below the list, by fixed category name only.
    const also = more.map(group => BriefPriorities.publicTopic(group)?.[0]).filter(Boolean).join(', ');
    const {counts, lanes} = totals;
    const open = BriefPriorities.breakdown(model.open);
    const coverage = ReportModel.unassessedReasons(totals).join(' · ');
    const accent = brandColor('--brand-accent', '#08605d');
    // Only a validated day, counts, computed rates and fixed copy. Never insert tenant or collector text.
    return '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' +
      '<title>Security assessment summary</title><style>' +
      printMargins(model,{company:false}) + 'body{font:16px/1.5 system-ui;margin:auto;max-width:46rem;padding:clamp(1rem,4vw,3rem);color:#243b51}' +
      'main{border-top:5px solid ' + brandColor('--brand-accent', '#106b68') + ';padding-top:1rem}h1,h2,b{color:#142e46}h1{font-size:2rem;line-height:1.15;margin:.5rem 0}' +
      'h2{font-size:1.15rem;margin:1.3rem 0 .25rem}p{margin:.4rem 0}strong{display:block;font-size:1.65rem;color:' + accent + '}' +
      'small{font-size:.88rem;font-weight:400;color:#425b70}main>small{letter-spacing:.1em;font-weight:700;color:' + accent + '}' +
      'section{margin-top:1rem;padding:1rem;background:' + brandColor('--brand-soft', '#edf6f5') + ';display:grid;gap:1rem;grid-template-columns:repeat(auto-fit,minmax(min(100%,16rem),1fr))}' +
      'ul{list-style:none;margin:0;padding:0}li{padding:.55rem 0;border-bottom:1px solid #d5e0e4}footer{margin-top:1rem}' +
      '@media print{html{font-size:12.5px}body{font-size:9.5pt;line-height:1.4;padding:0;max-width:none}main{padding-top:.6rem}h1{font-size:18pt;margin:.3rem 0}h2{margin:.7rem 0 .15rem;break-after:avoid}p{margin:.25rem 0}section{margin-top:.6rem;padding:.6rem 0;border-block:1px solid #98aeb7}li{padding:.35rem 0;break-inside:avoid}footer{margin-top:.6rem}}</style></head><body><main>' +
      '<small>EXECUTIVE SUMMARY · ' + (day ? 'Assessed on <time datetime="' + day + '">' + day + '</time>' : 'Assessment date unavailable') +
      '</small><h1>Microsoft 365 security assessment</h1>' +
      (model.data.reportExtras?.run?.quickScan ? '<p>Quick Scan · Critical and high severity only.</p>' : '') +
      (collection.sections.label ? '<p>' + collection.sections.label + '.</p>' : '') +
      '<p><b>' + totals.total + ' configuration ' + (totals.total === 1 ? 'check' : 'checks') + '</b><br>' +
      totals.scored + ' scored · ' + counts.Review + ' for manual review · ' + counts.Info + ' informational · ' +
      totals.unassessed + ' unassessed' + (totals.other ? ' · ' + totals.other + ' other' : '') + '</p>' +
      '<section><div>Observed pass rate<br><strong>' + ratio(totals.observed) +
      '</strong></div><div>Pass rate with reviews<br><strong>' + ratio(totals.readiness) + '</strong></div></section>' +
      '<p>The first rate counts passes, failures and warnings. The second includes manual reviews without counting them as passes.</p>' +
      '<h2>Collection coverage</h2><p>' + coverageNote + '</p>' +
      (collectorGaps ? '<p><b>Collectors</b> · ' + collectorGaps + '</p>' : '') +
      (coverage ? '<p><b>Unassessed checks</b> · ' + coverage + '</p>' : '') +
      '<h2>Open work</h2><p><b>' + briefCheckCount(totals.open) + ' open</b> · ' + urgent + ' rated critical' +
      (open ? '<br>' + open : '') + '</p><p>' +
      'Now ' + lanes.now + ' · Next ' + lanes.soon + ' · Later ' + lanes.later + '</p>' +
      (model.elsewhere.length ? '<p>' + briefCheckCount(model.elsewhere.length) + ' for frameworks that were not chosen for this assessment ' +
        (model.elsewhere.length === 1 ? 'is' : 'are') + ' left out here. The pass rates still count ' + (model.elsewhere.length === 1 ? 'it' : 'them') + '.</p>' : '') +
      (topics ? '<h2>Where to start</h2><ul>' + topics + '</ul>' : '') +
      (also ? '<p><b>Also found</b> · ' + also + '</p>' : '') +
      (hunt.state !== 'absent' ? '<h2>Compromise indicators</h2><p>' + (hunt.state === 'inconclusive' ? 'Investigation results were inconclusive. Check collection coverage.' :
        indicators + ' flagged results in ' + model.indicators.length + ' indicator checks. These are potential signs, not proof of compromise. Review collection limits in the full assessment.') + '</p>' : '') +
      (hunt.state === 'absent' ? '<p>No compromise investigation results were included.</p>' : '') +
      '<h2>Next steps</h2><p>' +
      (indicators ? 'Review flagged activity with the security team. ' : '') +
      (totals.open ? 'Assign an owner to each priority. Confirm the findings, agree on changes and repeat the affected checks.' :
        'Confirm the scope and review existing decisions.') + '</p><footer><small>These results reflect the selected scope at the time of assessment. They do not certify compliance.</small></footer></main></body></html>';
  }

  function copyDocument(doc, {overrides = {}, decisions, preferences, model}, finalized) {
    // Capture a fresh document with no live dialog, rendered table or injected form values.
    if (boundary(model).blocked) throw Error('Unexpected embedded data');
    const copy = doc.documentElement.cloneNode(true);
    const root = copy.querySelector('#root');
    const state = copy.querySelector('script#report-overrides');
    if (!root || !state || !copy.hasAttribute('data-report-candidate')) throw Error('Missing report template');
    root.replaceChildren();
    copy.querySelectorAll('iframe, [data-transient]').forEach(el => el.remove());
    const payload = finalized ? {
      hiddenElements:overrides.hiddenElements || [], hiddenFindings:overrides.hiddenFindings || [],
      roadmapOverrides:overrides.roadmapOverrides || {}
    } : {...overrides};
    delete payload.preferences;
    if (!finalized && preferences) payload.preferences = preferences;
    payload.copyKind = finalized ? 'finalized' : 'working';
    payload.sourceAssessedAt = model.data.assessedAt || null;
    if (decisions && (decisions.decisions?.length || model.data.assessmentDecisions)) payload.decisions = decisions;
    state.textContent = 'window.REPORT_OVERRIDES = ' +
      JSON.stringify(payload).replaceAll('<','\\u003c').replaceAll('>','\\u003e').replaceAll('&','\\u0026') + ';';
    if (finalized) {
      for (const name of ['mode','density','textScale','theme']) {
        const value = ReportDelivery.initial[name];
        if (value == null) delete copy.dataset[name];
        else copy.dataset[name] = value;
      }
    }
    const title = copy.querySelector('title');
    if (title) title.textContent = 'Security assessment';
    return '<!DOCTYPE html>\n' + copy.outerHTML;
  }

  function quote(v) {
    const val = String(v ?? '');
    return '"' + (/^\s*[-=+@]|^[\t\r\n]/.test(val) ? "'" : '') + val.replaceAll('"','""') + '"';
  }
  function actionCsv(rows, plan) {
    const lines = ['Instance,CheckID,Setting,Status,OriginalLane,EffectiveLane,Domain,Owner,Ticket,Notes,Verification,DecisionState'];
    for (const row of rows) {
      const task = plan[row.instanceId] || {};
      lines.push([row.instanceId,row.checkId,row.setting,row.status,row.lane,ReportExplore.sequence(row),row.domain,
        task.owner,task.ticket,task.notes,row.recommended || 'Reassess this check and attach the new evidence.',
        row.decision?.state].map(quote).join(','));
    }
    return '\uFEFF' + lines.join('\r\n');
  }
  function roadmap(model, plan = {}) {
    const preferred = ['cis-m365-v7','cis-m365-v6','nist-800-53','cmmc','nist-csf','iso-27001'];
    const lines = ['Lane,Setting,CheckID,Severity,Effort,Domain,Section,CurrentValue,RecommendedValue,Remediation,LearnMore,ControlRef,Owner,Ticket,Notes'];
    for (const [key,title] of [['now','Do Now'],['soon','Do Next'],['later','Later']]) {
      for (const row of model.open) {
        if (row.effectiveLane === key && !row.hidden) add(title,row);
      }
    }
    // Left out of the plan, but always listed.
    for (const row of model.elsewhere) if (!row.hidden) add('Other frameworks',row);
    function add(title, row) {
      const fw = preferred.find(k => row.fwMeta?.[k]?.controlId);
      const task = plan[row.instanceId] || {};
      lines.push([title,row.setting,row.checkId,row.severity,row.effort ?? 'medium',row.category,row.section,
        row.current,row.recommended,row.remediation,row.references?.[0]?.url,fw ? fw + ': ' + row.fwMeta[fw].controlId : '',
        task.owner,task.ticket,task.notes].map(quote).join(','));
    }
    return '\uFEFF' + lines.join('\r\n');
  }

  async function original(artifact) {
    const {kind, sha256, base64, fileName, size} = artifact;
    const book = kind === 'workbook';
    if (!['workbook','bridge'].includes(kind) || !/^[^\\/:*?"<>|\x00-\x1f]+$/.test(fileName) ||
        !(book ? /\.xlsx$/i : /\.json$/i).test(fileName) || artifact.availability !== 'Available') throw Error('Invalid attachment');
    const bytes = Uint8Array.from(atob(base64), ch => ch.charCodeAt(0));
    if (bytes.length !== size || !crypto.subtle) throw Error('Cannot verify original');
    const digest = new Uint8Array(await crypto.subtle.digest('SHA-256',bytes));
    const hex = Array.from(digest, b => b.toString(16).padStart(2,'0')).join('');
    if (hex !== String(sha256).toLowerCase()) throw Error('Attachment mismatch');
    save(fileName,bytes,book ? 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' : 'application/json');
  }
  return {boundary, save, assessmentDay, summary, summaryName, fileName, copyDocument, roadmap, actionCsv, original, initial:{theme:({dark:'neon',light:'saas',contrast:'high-contrast'})[appearance.defaults.mode] || 'neon',
    mode:appearance.defaults.mode, density:appearance.defaults.density}};
})();

// One row per thing a reader can take away, one button per format.
function ExportRow({icon, title, tag, children, actions}) {
  return <li className="export-row">
    <span className="export-icon"><ShellIcon name={icon} size={20}/></span>
    <div className="export-body">
      <h4>{title}</h4>
      {children}
      {tag}
    </div>
    <div className="export-actions">{actions}</div>
  </li>;
}

function ExportPanel(props) {
  const {model,plan,route,preferences,navigate,overrides,sections,dirty,markSaved} = props;
  const {files, privateRun, blocked} = ReportDelivery.boundary(model);
  const all = useMemo(() => ReportExplore.select(model,{},{filters:{}}),[model]);
  const matching = useMemo(() => route.view === 'explore' ? ReportExplore.select(model,route,preferences) : all,[all,model,route,preferences]);
  const filtered = matching.length > 0 && matching.length < all.length;
  const [wanted, setWanted] = useState('filtered');
  const [everyCheck, setEveryCheck] = useState(false);
  const [mappings, setMappings] = useState(false);
  const [result, setResult] = useState(null);
  const scope = filtered && wanted === 'filtered' ? matching : all;
  const full = scope === all;
  const hidden = model.findings.filter(row => row.hidden).length;
  const count = n => n.toLocaleString();

  const started = name => setResult({name});
  const failed = message => setResult({message});
  function save(name, content, mime) {
    ReportDelivery.save(name, content, mime);
    started(name);
  }
  function saveCopy(finalized) {
    try {
      const html = ReportDelivery.copyDocument(document, props, finalized);
      save(ReportDelivery.fileName(model, finalized ? 'Security-Report' : 'Working-Copy', '.html'), html);
      if (!finalized) markSaved();
    } catch { failed('Unable to assemble a safe copy. The original report is unchanged.'); }
  }
  const print = (name, fill) => { setResult(null); printDocument(name, fill, failed); };
  const printHtml = (name, html) => print(name, doc => { doc.open(); doc.write(html); doc.close(); });
  const button = (title, format, onClick, disabled) => <button key={format} className="btn" disabled={disabled}
    aria-label={format + ' · ' + title} onClick={onClick}>
    <ShellIcon name={format === 'Print / PDF' ? 'print' : 'download'} size={15}/>{format}</button>;
  const contents = notes => 'Private · Includes ' + (privateRun ? notes ? 'all findings, source records and your notes' : 'all findings and source records'
    : notes ? 'all findings and your notes' : 'all findings');
  const tag = (text, safe) => <p className={safe ? 'export-tag safe' : 'export-tag'}>
    <ShellIcon name={safe ? 'checkCircle' : 'lock'} size={14}/>{text}</p>;

  const workbook = files.find(file => file.kind === 'workbook');
  const bridge = files.find(file => file.kind === 'bridge' && file.availability === 'Available');
  const original = file => ReportDelivery.original(file).then(() => started(file.fileName))
    .catch(() => failed('Could not verify this original file. Use the assessment folder.'));
  const companion = !blocked && !privateRun && !files.length &&
    /^[^\\/:*?"<>|\x00-\x1f]+\.xlsx$/i.test(model.data.xlsxFileName) && model.data.xlsxFileName;
  const elsewhere = [['compliance','Framework mappings',{}],['changes','Changes since the baseline',{}],['assessment','Source tables',{tab:'sources'}]]
    .filter(([id]) => sections.pages[id]);

  return <div className="delivery">
    <h2 tabIndex={-1} data-initial-focus="">Export report</h2>
    {blocked && <p role="alert">Cannot save copies with unverified private content.</p>}
    <section aria-labelledby="export-share">
      <h3 id="export-share">Share the results</h3>
      <ul>
        <ExportRow icon="groups" title="Client summary" tag={tag('Private · Names the company and its main risks')}
          actions={<>
            {button('Client summary','Print / PDF',() => printHtml(ReportDelivery.fileName(model,'Client-Summary',''),clientSummary(props)))}
            {button('Client summary','HTML',() => save(ReportDelivery.fileName(model,'Client-Summary','.html'),clientSummary(props)))}
          </>}>
          <p>A short document to send with the full report: the top priorities, why each one matters, what to do and the next steps.</p>
        </ExportRow>
        <ExportRow icon="document" title="Executive summary" tag={tag('No company, account or finding names',true)}
          actions={<>
            {button('Executive summary','Print / PDF',() => printHtml(ReportDelivery.summaryName(model,''),ReportDelivery.summary(model)))}
            {button('Executive summary','HTML',() => save(ReportDelivery.summaryName(model),ReportDelivery.summary(model)))}
          </>}>
          <p>One page for leadership: pass rates, where to start and what the assessment could not see.</p>
        </ExportRow>
        <ExportRow icon="records" title="Full PDF report" tag={tag('Private · Names the company, accounts and evidence')}
          actions={button('Full PDF report','Print / PDF',() => print(ReportDelivery.fileName(model,'Full-Report',''),doc => fullDocument(doc,props)))}>
          <p>One long document for people who prefer to read from front to back: the priorities, every check with its evidence and how to fix it,
            the tenant details, results by framework and an explanation of the terms.</p>
        </ExportRow>
        <ExportRow icon="browser" title="Full report to share" tag={tag(contents())}
          actions={button('Full report to share','HTML',() => saveCopy(true),blocked)}>
          <p>This interactive report with your decisions, timing and hidden items. Owners, tickets, notes, account reviews and SharePoint tasks are left out.</p>
          {!model.data.redacted && <p>For people outside your organization, make a copy without names, values and records: run <code>Export-M365RedactedReport</code> in PowerShell.</p>}
          {hidden > 0 && <p>{hidden === 1 ? '1 hidden finding stays' : count(hidden) + ' hidden findings stay'} in the file, where a reader could recover {hidden === 1 ? 'it' : 'them'}.</p>}
        </ExportRow>
      </ul>
    </section>
    <section aria-labelledby="export-work">
      <h3 id="export-work">Keep working later</h3>
      <ul>
        <ExportRow icon="save" title={<>Working copy{dirty && <span className="export-unsaved">Unsaved changes</span>}</>} tag={tag(contents(true))}
          actions={<button className={dirty ? 'btn primary' : 'btn'} disabled={blocked} onClick={() => saveCopy(false)}>
            <ShellIcon name="download" size={15}/>Save working copy</button>}>
          <p>Everything, with owners, tickets, notes and display settings. Open the saved file to carry on.{dirty && ' Your changes are lost if you close this report without saving.'}</p>
        </ExportRow>
      </ul>
    </section>
    <section aria-labelledby="export-data">
      <h3 id="export-data">Findings and data</h3>
      <ul>
        <ExportRow icon="table" title="Findings" actions={<>
          {button('Findings','Print / PDF',() => print(ReportDelivery.fileName(model,full ? 'Findings' : 'Findings-Filtered',''),
            doc => technicalReport(doc,props,scope,{full,everyCheck,mappings})),!scope.length)}
          {button('Findings','CSV',() => started(ReportExplore.download(scope,model)),!scope.length)}
        </>}>
          <p>{count(scope.length)} {scope.length === 1 ? 'check' : 'checks'} with the result, severity, current and recommended values, and how to fix each one.
            {hidden > 0 && <> {count(hidden)} hidden {hidden === 1 ? 'finding is' : 'findings are'} left out. <button className="shell-link"
              onClick={() => navigate('actions',{mode:'hidden',layout:'list'})}>Review hidden findings</button></>}</p>
          {filtered && <fieldset className="export-scope"><legend className="sr">Findings to include</legend>
            {[['filtered','Current filter',matching],['all','All findings',all]].map(([id,label,list]) => <label key={id}>
              <input type="radio" name="export-scope" value={id} checked={wanted === id} onChange={() => setWanted(id)}/>{label} ({count(list.length)})</label>)}
          </fieldset>}
          <details className="export-options"><summary>PDF options</summary>
            <p>Open checks print in full. The rest are listed in a table.</p>
            <label><input type="checkbox" checked={everyCheck} onChange={e => setEveryCheck(e.target.checked)}/>Print every check in full</label>
            <label><input type="checkbox" checked={mappings} onChange={e => setMappings(e.target.checked)}/>Add framework controls (many more pages)</label>
          </details>
        </ExportRow>
        <ExportRow icon="calendar" title="Action plan" actions={button('Action plan','CSV',() => save(ReportDelivery.fileName(model,'Action-Plan','.csv'),
          ReportDelivery.roadmap(model,plan),'text/csv;charset=utf-8'))}>
          <p>Open checks in the order to fix them, with owners, tickets, notes and steps.</p>
        </ExportRow>
        {(workbook || companion) && <ExportRow icon="apps" title="Compliance workbook" actions={
          companion ? <a className="btn" aria-label="Excel · Compliance workbook" download={companion} href={'./' + encodeURIComponent(companion)}>
            <ShellIcon name="download" size={15}/>Excel</a>
            : workbook.availability === 'Available' && button('Compliance workbook','Excel',() => original(workbook))}>
          <p>{companion ? 'Results by framework, from the assessment folder. Keep the workbook next to this report for the download to work.'
            : workbook.availability === 'Available' ? 'Results by framework, as created by the run. Changes made in this report are not in it.'
              : 'Not available: this run did not create a workbook. It needs the ImportExcel PowerShell module. The assessment log has the reason.'}</p>
        </ExportRow>}
        {bridge && <ExportRow icon="code" title="Assessment data" actions={button('Assessment data','JSON',() => original(bridge))}>
          <p>All results as collected, for scripts and other tools.</p>
        </ExportRow>}
      </ul>
      {elsewhere.length > 0 && <p className="export-more"><span>Exports on other pages</span>
        {elsewhere.map(([id,label,state]) => <button key={id} className="shell-link" onClick={() => navigate(id,state)}>{label}</button>)}</p>}
    </section>
    <div className="export-status">
      <p role="status">{result?.name ? <><ShellIcon name="checkCircle" size={16}/><span>Download started: <strong>{result.name}</strong></span></>
        : !result && <span><strong>Print / PDF</strong> opens your browser’s print window. Choose <strong>Save as PDF</strong> there.</span>}</p>
      {result?.message && <p role="alert">{result.message}</p>}
    </div>
  </div>;
}
