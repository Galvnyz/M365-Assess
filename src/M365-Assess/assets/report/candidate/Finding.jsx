function FindingOverview({row, selectTab, plan}) {
  const {grants, observed, expected, list} = ReportEvidence.details(row);
  const refs = (row.references || []).filter(ref => {
    try { return new URL(ref.url).protocol === 'https:'; } catch { return false; }
  });
  const lines = String(row.remediation || '').split(/(\x60\x60\x60[\s\S]*?\x60\x60\x60|\x60[^\x60\n]+\x60)/);
  const note = row.decision;
  const planning = plan?.[row.instanceId] || {};
  const pairs = [
    ['Current', grants ? grants.count+' grants across '+grants.apps.length+' apps' :
        list?.heading || (observed === '' ? 'Empty value' : observed ?? 'No observation recorded')],
    ['Recommended', expected], ['Owner',planning.owner || row.owner], ['Ticket',planning.ticket || row.ticket],
    ['Risk',row.impact], ['Rationale',row.rationale], ['Category',row.category],
    ['Effort',row.effort], ['Section',row.section],
  ].filter(([,v]) => ReportEvidence.present(v));
  return <div className="ex-detail">
    {row.intentDesign && <section className="ex-note"><strong>Configured by design</strong><p>{row.intentRationale}</p></section>}
    {note && <section className="ex-note"><strong>{note.type} · {note.state}</strong>
      <p>{note.justification}</p><small>{note.approvedBy} {note.expiresAt && ' · Expires ' + note.expiresAt}</small></section>}
    <EvidencePairs pairs={pairs}/>
    {(grants || list) && <button className="shell-link" onClick={() => selectTab('evidence')}>{grants ? 'Compare permissions' : 'Show list'} →</button>}
    {row.remediation && <section><h3>Recommended steps</h3>
      <div className="ex-guidance">{lines.map((line,i) => line.startsWith('\x60\x60\x60') ? <pre key={i}>{line.slice(3,-3)}</pre>
        : line.startsWith('\x60') ? <code key={i}>{line.slice(1,-1)}</code> : line)}</div></section>}
    {!!refs.length && <section><h3>References</h3>
      {refs.map((ref,i) => <p key={i}><a href={ref.url} rel="noopener noreferrer" target="_blank">{ref.title || ref.url} ↗</a></p>)}</section>}
  </div>;
}

function ExploreFinding(props) {
  const {row, selectTab, tab, ids, openFinding, copyLink, copyText, model, navigate} = props;
  const position = ids.indexOf(row.instanceId);
  const tabs = {finding:'Finding',evidence:'Evidence',mappings:'Mappings',history:'History'};
  const Mapping = reportViews.mappings, History = reportViews.history;
  const ticket = [row.checkId + ' · ' + row.setting, row.status + ' · ' + row.severity,
    'Observed: ' + ReportEvidence.text(row.current), 'Expected: ' + ReportEvidence.text(row.recommended),
    row.remediation, ...(row.references || []).map(ref => ref.url).filter(url => /^https:\/\//i.test(url))].filter(Boolean).join('\n');
  const body = useRef(null);
  useLayoutEffect(() => {
    const dialog = body.current?.closest('dialog');
    if (dialog) dialog.scrollTop = 0;
  },[row.instanceId,tab]);
  return <article className="ex-drawer" ref={body}>
    <header><p className="eyebrow">{row.domain || row.section} · {row.checkId}</p>
      <h2>{row.setting}</h2>
      <div className="flex"><strong data-result={row.status}>{row.status}</strong><span>{row.severity}</span>
        <span>{ReportExplore.lanes[row.effectiveLane]} · {row.effort} effort</span></div>
      <div className="flex">
        {!row.isIndicator && reportViews.actions && <button className="btn primary"
          onClick={() => navigate('actions',{ids:[row.instanceId],edit:row.instanceId})}>Plan or record decision</button>}
        <button className="btn" onClick={() => copyText(ticket)}>Copy ticket</button>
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
        <p>{model.data.assessedAt} · {row.status}. No linked baseline for this observation.</p>)}
    </div>
    {position >= 0 && ids.length > 1 && <footer className="ex-between">
      <button className="btn" disabled={!position} onClick={() => openFinding(ids[position-1],tab,ids)}>← Previous</button>
      <span role="status">{position+1} of {ids.length}</span>
      <button className="btn" disabled={position === ids.length-1} onClick={() => openFinding(ids[position+1],tab,ids)}>Next →</button>
    </footer>}
  </article>;
}
reportViews.finding = ExploreFinding;
