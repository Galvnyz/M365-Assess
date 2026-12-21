// Each delivery format has its own data boundary. In particular, the brief does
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

  function summary(model) {
    const {totals, collection} = model;
    const ratio = rate => rate.denominator
      ? rate.percent + '% <small>' + rate.numerator + ' of ' + rate.denominator + '</small>' : 'Unavailable';
    const limited = collection.state !== 'Complete';
    const urgent = model.open.filter(row => row.severity === 'critical').length;
    const hunt = ReportBriefing.hunt(model);
    const indicators = hunt.hits.length;
    // Only counts, computed rates and fixed copy. Never insert tenant or collector text.
    return '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' +
      '<title>Security assessment summary</title><style>' +
      '@page{margin:16mm}body{font:16px/1.5 system-ui;margin:auto;max-width:44rem;padding:2rem;color:#18293b}' +
      'h1{line-height:1.15}h2{font-size:1.1rem;margin:1.4rem 0 .4rem}p{margin:.5rem 0}strong{font-size:1.5rem}' +
      'small{font-size:.9rem;font-weight:400}section{padding:1rem 0;border-block:1px solid #b6c4cc;display:flex;gap:2rem;flex-wrap:wrap}' +
      '@media print{body{font-size:11pt;padding:0}h1{font-size:20pt}section{break-inside:avoid}}</style></head><body>' +
      '<small>EXECUTIVE BRIEF</small><h1>Security assessment summary</h1>' +
      (model.data.reportExtras?.run?.quickScan ? '<p>Quick Scan · Critical and high severity only.</p>' : '') +
      (collection.sections.label ? '<p>' + collection.sections.label + '.</p>' : '') +
      '<p>' + totals.total + ' configuration observations · ' + totals.unavailable + ' unavailable · ' +
      totals.counts.NotApplicable + ' outside applicability</p>' +
      '<section><div>Observed pass rate<br><strong>' + ratio(totals.observed) +
      '</strong></div><div>Readiness<br><strong>' + ratio(totals.readiness) + '</strong></div></section>' +
      '<p>Pass rates cover measured checks. Readiness also includes checks requiring manual review.</p>' +
      '<h2>Open work</h2><p>' + totals.open + ' items after active decisions, including ' + urgent + ' rated critical.</p>' +
      '<p>Now ' + totals.lanes.now + ' · Next ' + totals.lanes.soon + ' · Later ' + totals.lanes.later + '</p>' +
      '<h2>Separate investigation</h2><p>' + (hunt.state === 'inconclusive' ? 'Investigation results were inconclusive. Check collection coverage.' : model.indicators.length ?
        indicators + ' flagged results in ' + model.indicators.length + ' indicator checks. Review collection limits in the full assessment.' :
        'No investigation results were provided.') + '</p><h2>Collection coverage</h2><p>' +
      (limited ? 'Collection was incomplete or could not be confirmed. Review the collection details in the full assessment.' :
        'Collection was reported complete for the selected scope.') + '</p><h2>Next review</h2><p>' +
      (indicators ? 'Review flagged activity with the security team. ' : '') +
      (limited ? 'Verify missing evidence. ' : '') + (totals.open ? 'Assign the highest-priority open work and verify remediation.' :
        'Confirm the scope and review existing decisions.') + '</p><p><small>Point-in-time assessment of the selected scope. This summary does not certify compliance.</small></p></body></html>';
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
  function roadmap(model) {
    const preferred = ['cis-m365-v7','cis-m365-v6','nist-800-53','cmmc','nist-csf','iso-27001'];
    const lines = ['Lane,Setting,CheckID,Severity,Effort,Domain,Section,CurrentValue,RecommendedValue,Remediation,LearnMore,ControlRef'];
    for (const [key,title] of [['now','Do Now'],['soon','Do Next'],['later','Later']]) {
      for (const row of model.open) {
        if (row.effectiveLane !== key || row.hidden) continue;
        const fw = preferred.find(k => row.fwMeta?.[k]?.controlId);
        lines.push([title,row.setting,row.checkId,row.severity,row.effort ?? 'medium',row.category,row.section,
          row.current,row.recommended,row.remediation,row.references?.[0]?.url,fw ? fw + ': ' + row.fwMeta[fw].controlId : ''
        ].map(quote).join(','));
      }
    }
    return lines.join('\r\n');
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
  return {boundary, save, summary, copyDocument, roadmap, actionCsv, original, initial:{theme:({dark:'neon',light:'saas',contrast:'high-contrast'})[appearance.defaults.mode] || 'neon',
    mode:appearance.defaults.mode, density:appearance.defaults.density}};
})();

function DeliveryMenu(props) {
  const {model,route,preferences,notify,overrides,decisions} = props;
  const [open, setOpen] = useState(false);
  const [error, setError] = useState('');
  const launch = useRef(null);
  const snapshot = useRef();
  const signature = JSON.stringify({overrides,decisions});
  if (snapshot.current === undefined) snapshot.current = signature;
  const {files, privateRun, lightweight, blocked} = ReportDelivery.boundary(model);
  useEffect(() => {
    function warn(e) {
      if (signature === snapshot.current) return;
      e.preventDefault();
      e.returnValue = '';
    }
    window.addEventListener('beforeunload',warn);
    return () => window.removeEventListener('beforeunload',warn);
  },[signature]);
  function close() { setOpen(false); launch.current?.focus(); }
  function saveCopy(finalized) {
    try {
      const html = ReportDelivery.copyDocument(document, props, finalized);
      ReportDelivery.save(finalized ? 'Assessment-Finalized.html' : 'Assessment-Working.html',html);
      if (!finalized) {
        snapshot.current = signature;
        props.markSaved?.();
      }
      close();
      notify('Download started');
    } catch { setError('Unable to assemble a safe copy. The original report is unchanged.'); }
  }
  const all = () => ReportExplore.select(model,{},{filters:{}});
  const scope = () => ReportExplore.select(model,route,preferences);
  return <>
    <button className="btn primary" ref={launch} onClick={() => { setError(''); setOpen(true); }}>
      <ShellIcon name="forward" size={16}/> Export</button>
    {open && <ReportDialog name="Export report" close={close}><div className="delivery">
      <h2>Export report</h2>
      {privateRun && <strong className="shell-warning">Full copies retain embedded source records and exports. Keep these files private.</strong>}
      {lightweight && <p>Lightweight copies include all findings. Source files and exports stay separate. Keep these files private.</p>}
      <h3>Continue working</h3>
      <p>Working copies include your notes, assignments, decisions and preferences. Finalize keeps check decisions, visibility and lane changes. It removes private SharePoint tasks and approvals. Hidden content remains in the file.</p>
      {blocked && <p role="alert">Cannot save copies with unverified private content.</p>}
      <div className="flex"><button className="btn primary" disabled={blocked} onClick={() => saveCopy(false)}>Save working copy</button>
        <button className="btn" disabled={blocked} onClick={() => saveCopy(true)}>Finalize</button></div>
      <h3>Share a summary</h3>
      <p>One page of aggregate results and coverage warnings, without source records or account names.</p>
      <button className="btn" onClick={() => ReportDelivery.save('Assessment-Brief.html', ReportDelivery.summary(model))}>Executive brief</button>
      <h3>Download data</h3>
      <div className="flex">
        {route.view === 'explore' && <button className="btn" onClick={() => ReportExplore.download(scope())}>Filtered CSV</button>}
        <button className="btn" onClick={() => ReportExplore.download(all())}>All visible findings CSV</button>
        <button className="btn" onClick={() => ReportDelivery.save('Assessment-Roadmap.csv',ReportDelivery.roadmap(model),'text/csv;charset=utf-8')}>Roadmap CSV</button>
        {files.map(file => <button key={file.kind} className="btn" disabled={file.availability !== 'Available'}
          onClick={() => ReportDelivery.original(file).catch(() => setError('Could not verify this original file. Use the assessment folder.'))}>
          Original {file.kind}{file.availability !== 'Available' && ' unavailable'}</button>)}
        {!blocked && !privateRun && !files.length && model.data.xlsxFileName && /^[^\\/:*?"<>|\x00-\x1f]+\.xlsx$/i.test(model.data.xlsxFileName) &&
          <a className="btn" download={model.data.xlsxFileName} href={'./'+encodeURIComponent(model.data.xlsxFileName)}>Companion workbook</a>}
      </div>
      <p>Mappings, changes, the action plan and individual tables have additional exports in their respective views.</p>
      <h3>Technical print</h3>
      {model.findings.some(r=>r.hidden) && <p>{model.findings.filter(r=>r.hidden).length} hidden findings omitted. Restore them in Actions to include them.</p>}
      <div className="flex"><button className="btn" onClick={() => printTechnical(props,all(),true)}>Full visible report</button>
        {route.view === 'explore' && <button className="btn" onClick={() => printTechnical(props,scope())}>Filtered results</button>}</div>
      {error && <p role="alert">{error}</p>}
    </div></ReportDialog>}
  </>;
}
reportViews.exports = DeliveryMenu;
