// Keep the drawer, plain-text ticket and Markdown summary on the same evidence
// and references. A family-level narrative is never a measured impact.
const ReportFinding = (() => {
  function references(row) {
    return (Array.isArray(row.references) ? row.references : []).filter(ref => {
      if (typeof ref?.url !== 'string' || !/^https:\/\/[^\s\\<>]+$/i.test(ref.url)) return false;
      try {
        const url = new URL(ref.url);
        return url.protocol === 'https:' && !url.username && !url.password;
      } catch { return false; }
    });
  }
  function risk(row) {
    if (ReportEvidence.present(row.impact)) return ['Risk', row.impact];
    const guidance = !row.isIndicator && typeof row.checkId === 'string' && whyItMatters(row, null);
    return guidance ? ['Risk (general guidance)', guidance] : [];
  }
  function ticket(row) {
    const {observed, expected} = ReportEvidence.details(row);
    return [row.checkId + ' · ' + row.setting, ReportModel.resultLabel(row) + ' · ' + row.severity,
      ReportEvidence.notCollected(row)?.full && 'Not collected because: ' + ReportEvidence.notCollected(row).full,
      'Observed: ' + ReportEvidence.text(observed), 'Expected: ' + ReportEvidence.text(expected),
      row.remediation, ...references(row).map(ref => ref.url)].filter(Boolean).join('\n');
  }
  function summary(row) {
    const {observed, expected} = ReportEvidence.details(row);
    const [label, impact] = risk(row);
    const sequence = ReportExplore.sequence(row);
    const lane = ({now:'Do Now',soon:'Do Next'})[sequence] || ReportExplore.lanes[sequence];
    const severity = row.severity?.replace(/^./, c => c.toUpperCase());
    // Escape link delimiters and raw HTML from collector text in pasted Markdown.
    const md = v => v == null ? '—' : v === '' ? 'Empty value' : ReportEvidence.text(v).replace(/[\\[\]<>]/g, '\\$&');
    const controls = ReportCompliance.memberships(row).map(id => {
      const codes = ReportCompliance.controls(row, id);
      return md(id) + (codes.length ? ' ' + codes.map(md).join(', ') : '');
    });
    return [
      '**[' + md(ReportModel.resultLabel(row)) + ']** ' + md(row.setting) + ' (' + md(row.checkId) + ')',
      [md(row.domain || row.section), md(severity), lane].join(' · '),
      controls.length ? 'Frameworks: ' + controls.join(' · ') : null,
      label ? '\n' + label + ': ' + md(impact) : null,
      row.rationale ? 'Rationale: ' + md(row.rationale) : null,
      row.intentDesign ? 'Configured by design' + (row.intentRationale ? ': ' + md(row.intentRationale) : '') : null,
      '\nCurrent: ' + md(observed), 'Recommended: ' + md(expected),
      '\nRemediation: ' + md(row.remediation), ...references(row).map(ref => 'Reference: ' + ref.url)
    ].filter(line => line !== null).join('\n');
  }
  // Commands, portal paths and plain sentences of one fix, in their recorded order.
  // A period ends a Run instruction only before whitespace or the end of a
  // line. Keep URLs, version numbers, email addresses and $_.Property intact.
  function guidance(text) {
    return String(text).split(/(\x60{3}[\s\S]*?\x60{3}|\bRun:[ \t]+[^\r\n]+?(?:\.(?=\s|$)|(?=\r?\n|$)))/).map(part => part.trim()).filter(Boolean).map(line => {
      if (line.startsWith('\x60\x60\x60') && line.endsWith('\x60\x60\x60')) return {kind:'code', text:line.slice(3,-3)};
      if (/^Run:[ \t]+\S/.test(line)) return {kind:'command', text:line.replace(/^Run:[ \t]+/,'').replace(/\.$/,'').replace(/^\x60([^\x60]+)\x60$/,'$1')};
      return {kind:/\s[>→]\s/.test(line) ? 'portal' : 'text', text:line};
    });
  }
  return {references, risk, ticket, summary, guidance};
})();

function FindingGuidance({text}) {
  return <div className="ex-guidance">{ReportFinding.guidance(text).map(({kind, text:line},i) => {
    if (kind === 'code') return <pre key={i}><code>{line}</code></pre>;
    if (kind === 'command') return <div key={i}><strong className="eyebrow">PowerShell</strong><pre><code>{line}</code></pre></div>;
    return <div key={i}>{kind === 'portal' && <strong className="eyebrow">Portal</strong>}
      <p>{line.split(/(\x60[^\x60\n]+\x60)/).map((token,j) =>
        j % 2 ? <code key={j}>{token.slice(1,-1)}</code> : token)}</p></div>;
  })}</div>;
}

function FindingOverview({row, selectTab, plan, navigate, model, openFinding}) {
  const first = row.fixFirst && model.findings.find(item => ptBaseId(item.checkId) === row.fixFirst.checkId);
  const {grants, observed, expected, list} = ReportEvidence.details(row);
  const refs = ReportFinding.references(row);
  const note = row.decision;
  const review = ReportEvidence.caReview(row);
  const planning = plan?.[row.instanceId] || {};
  const missing = ReportEvidence.notCollected(row);
  const [riskLabel, impact] = ReportFinding.risk(row);
  const needsAction = row.actionable || (row.isIndicator && ['Fail','Warning','Review'].includes(row.status));
  const context = !row.isIndicator && ({
    Pass:'This check passed. No action is required for this result.',
    Review:'Verify the setting and any exceptions before deciding whether a change is needed.',
    Warning:'Review the potential issue before deciding what to change.',
    NotCollected:'The data for this check could not be read, so it neither passed nor failed. It is excluded from scores.',
    Unknown:'Data was read, but it was not enough to determine a result.',
    Skipped:'This check was skipped and is excluded from scores.',
    NotLicensed:'This check requires a license that was unavailable.',
    NotApplicable:'This check does not apply to the assessed environment.',
    Info:'This result is for information only.',
  })[row.outcome];
  const pairs = [
    ['Current', grants ? grants.count+' grants across '+grants.apps.length+' apps' :
        list?.heading || (observed === '' ? 'Empty value' : observed ?? 'No observation recorded')],
    ['Recommended', expected], ['Owner',planning.owner || row.owner], ['Ticket',planning.ticket || row.ticket],
  ].filter(([,v]) => ReportEvidence.present(v));
  const background = [
    [!needsAction && riskLabel,impact], ['Rationale',row.rationale], ['Category',row.category],
    ['Effort',row.effort], ['Section',row.section],
  ].filter(([key,v]) => key && ReportEvidence.present(v));
  return <div className="ex-detail">
    {context && !review && note?.state !== 'Active' && <p className="ex-meaning">{context}</p>}
    {missing && <section className="ex-note"><h3>Why it was not collected</h3>
      <p>{missing.full}</p>
      {missing.permission && <p><strong>Access needed</strong> · {missing.permission}</p>}
      <p>Resolve the problem and run the assessment again to get a result.</p>
      <button className="shell-link" onClick={() => navigate('assessment',{tab:'collection'})}>View collection details →</button>
    </section>}
    {row.intentDesign && <section className="ex-note"><strong>Configured by design</strong><p>{row.intentRationale}</p></section>}
    {note && <DecisionNote row={row}/>}
    <MicrosoftAnswer row={row}/>
    {review && <section className="ex-note"><h3>Policy enabled</h3>
      <p>{observed}</p>
      <button className="shell-link" onClick={() => selectTab('evidence')}>See exclusions by policy →</button>
    </section>}
    <EvidencePairs pairs={review ? pairs.slice(1) : pairs}/>
    {(grants || list) && <button className="shell-link" onClick={() => selectTab('evidence')}>{grants ? 'Compare permissions' : 'Show list'} →</button>}
    {needsAction && impact && <section><h3>{riskLabel === 'Risk' ? 'Why it matters' : riskLabel}</h3>
      <p>{ReportEvidence.text(impact)}</p></section>}
    {needsAction && row.remediation && <section><h3>{row.status === 'Review' ? 'What to verify' : 'Recommended steps'}</h3>
      <FindingGuidance text={row.remediation}/>
      {first && <button className="shell-link" onClick={() => openFinding(first.instanceId,'finding')}>
        Open the fix that comes first: {first.setting} →</button>}</section>}
    {/^CA-/.test(row.checkId) && reportSections(model).pages['conditional-access'] && <button className="shell-link" onClick={() => navigate('conditional-access')}>
      Review Conditional Access coverage and overlaps →</button>}
    {/^INTUNE-BASELINE-/.test(row.checkId) && !model.data.redacted && reportSections(model).pages.compliance && <button className="shell-link" onClick={() =>
      navigate('compliance', {scope:{mode:'baselines', check:row.checkId.replace(/\.\d+$/, '')}})}>
      See each setting in this baseline →</button>}
    {(background.length > 0 || (!needsAction && row.remediation)) && <details className="ex-background">
      <summary>About this check</summary>
      <EvidencePairs pairs={background}/>
      {!needsAction && row.remediation && <section><h3>Configuration guidance</h3><FindingGuidance text={row.remediation}/></section>}
    </details>}
    {!!refs.length && <section><h3>References</h3>
      {refs.map((ref,i) => <p key={i}><a href={ref.url} rel="noopener noreferrer" target="_blank">{ref.title || ref.url} ↗</a></p>)}</section>}
  </div>;
}

function ExploreFinding(props) {
  const {row, selectTab, tab, ids, openFinding, copyLink, copyText, model, navigate} = props;
  const position = ids.indexOf(row.instanceId);
  const review = ReportEvidence.caReview(row);
  const tabs = {finding:'Finding',evidence:'Evidence',mappings:'Mappings',history:'History'};
  const Mapping = reportViews.mappings, History = reportViews.history;
  const body = useRef(null);
  useLayoutEffect(() => {
    const dialog = body.current?.closest('dialog');
    if (dialog) dialog.scrollTop = 0;
  },[row.instanceId,tab]);
  return <article className="ex-drawer" ref={body}>
    <header><p className="eyebrow">{row.domain || row.section} · {row.checkId}</p>
      <h2>{row.setting}</h2>
      <div className="flex"><strong className={review && 'ca-review'} data-result={row.status}>{review?.label || ReportModel.resultLabel(row)}</strong>
        <DecisionBadge decision={row.decision}/>
        {row.severity && <span className="ex-level">{row.severity} {row.isIndicator ? 'severity' : 'control'}</span>}
        {ReportExplore.sequence(row) !== 'none' && <span>{review && !row.otherFrameworksOnly ? 'Verify ' + ReportExplore.lanes[ReportExplore.sequence(row)].toLowerCase() :
          ReportExplore.lanes[ReportExplore.sequence(row)]}
          {!review && row.actionable && row.effort && ' · ' + row.effort + ' effort'}</span>}</div>
      <div className="flex">
        {!row.isIndicator && reportViews.actions && <button className="btn primary"
          onClick={() => navigate('actions',{ids:[row.instanceId],edit:row.instanceId})}>Plan or record decision</button>}
        <button className="btn" onClick={() => copyText(ReportFinding.ticket(row))}>Copy ticket</button>
        <button className="btn" aria-label="Copy summary as Markdown"
          onClick={() => copyText(ReportFinding.summary(row))}>Copy summary</button>
        <button className="btn" onClick={() => copyLink()}>Copy link</button>
      </div>
    </header>
    <div className="tabs">{Object.entries(tabs).map(([key,label]) =>
      <button key={key} aria-pressed={key === tab} onClick={() => selectTab(key)}>{label}</button>)}</div>
    <div key={row.instanceId + ':' + tab}>
      {tab === 'finding' && <FindingOverview {...props}/>}
      {tab === 'evidence' && <RecordedEvidence {...props}/>}
      {tab === 'mappings' && (Mapping ? <Mapping {...props}/> : <EvidencePairs pairs={Object.entries(row.fwMeta || {})}/>)}
      {tab === 'history' && (History ? <History {...props}/> :
        <p>{model.data.assessedAt} · {ReportModel.resultLabel(row)}. No linked baseline for this observation.</p>)}
    </div>
    {position >= 0 && ids.length > 1 && <footer className="ex-between">
      <button className="btn" disabled={!position} onClick={() => openFinding(ids[position-1],tab,ids)}>← Previous</button>
      <span role="status">{position+1} of {ids.length}</span>
      <button className="btn" disabled={position === ids.length-1} onClick={() => openFinding(ids[position+1],tab,ids)}>Next →</button>
    </footer>}
  </article>;
}
reportViews.finding = ExploreFinding;
