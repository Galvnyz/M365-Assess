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
  function briefName(model) {
    const day = assessmentDay(model);
    return day ? 'Assessment-Brief-' + day + '.html' : 'Assessment-Brief.html';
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
    // A white label report with brand colors carries them into its summary.
    const page = globalThis.getComputedStyle?.(document.documentElement);
    const brand = (name, fallback) => /^#[0-9a-f]{6}$/.exec(page?.getPropertyValue(name).trim())?.[0] || fallback;
    const accent = brand('--brand-accent', '#08605d');
    // Only a validated day, counts, computed rates and fixed copy. Never insert tenant or collector text.
    return '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' +
      '<title>Security assessment summary</title><style>' +
      '@page{margin:16mm}body{font:16px/1.5 system-ui;margin:auto;max-width:46rem;padding:clamp(1rem,4vw,3rem);color:#243b51}' +
      'main{border-top:5px solid ' + brand('--brand-accent', '#106b68') + ';padding-top:1rem}h1,h2,b{color:#142e46}h1{font-size:2rem;line-height:1.15;margin:.5rem 0}' +
      'h2{font-size:1.15rem;margin:1.3rem 0 .25rem}p{margin:.4rem 0}strong{display:block;font-size:1.65rem;color:' + accent + '}' +
      'small{font-size:.88rem;font-weight:400;color:#425b70}main>small{letter-spacing:.1em;font-weight:700;color:' + accent + '}' +
      'section{margin-top:1rem;padding:1rem;background:' + brand('--brand-soft', '#edf6f5') + ';display:grid;gap:1rem;grid-template-columns:repeat(auto-fit,minmax(min(100%,16rem),1fr))}' +
      'ul{list-style:none;margin:0;padding:0}li{padding:.55rem 0;border-bottom:1px solid #d5e0e4}footer{margin-top:1rem}' +
      '@media print{html{font-size:13px}body{font-size:10pt;padding:0;max-width:none}h1{font-size:20pt}h2{margin-top:.8rem}section{border-block:1px solid #98aeb7}li{break-inside:avoid}}</style></head><body><main>' +
      '<small>EXECUTIVE BRIEF · ' + (day ? 'Assessed on <time datetime="' + day + '">' + day + '</time>' : 'Assessment date unavailable') +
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
  return {boundary, save, summary, briefName, copyDocument, roadmap, actionCsv, original, initial:{theme:({dark:'neon',light:'saas',contrast:'high-contrast'})[appearance.defaults.mode] || 'neon',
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
      <h3>Share a summary</h3>
      <p>One page of aggregate results, priority areas and coverage limits. It excludes source records, account names and notes.</p>
      <button className="btn" onClick={() => ReportDelivery.save(ReportDelivery.briefName(model), ReportDelivery.summary(model))}>Executive brief</button>
      <h3>Continue working</h3>
      <p>Working copies include your notes, assignments, decisions and preferences. Finalize keeps check decisions, visibility and lane changes. It removes private SharePoint tasks and approvals. Hidden content remains in the file.</p>
      {blocked && <p role="alert">Cannot save copies with unverified private content.</p>}
      <div className="flex"><button className="btn primary" disabled={blocked} onClick={() => saveCopy(false)}>Save working copy</button>
        <button className="btn" disabled={blocked} onClick={() => saveCopy(true)}>Finalize</button></div>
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
