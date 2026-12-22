function planDate(value) {
  const date = new Date(value);
  return Number.isFinite(date.getTime()) ? date.toISOString().slice(0,19) : '';
}

function PlanEditor({model, row, plan, updateWork, overrides, decisions, navigate, notify, copyText, openFinding, back, canGoBack}) {
  const item = plan[row.instanceId] || {};
  const d = row.decision;
  const [error, setError] = useState('');
  const [decisionOpen,setDecisionOpen] = useState(false);
  const decisionButton = useRef(null);
  const firstField = useRef(null);
  const wasOpen = useRef(false);
  // The form replaces its trigger. Move focus only when switching between them.
  useLayoutEffect(() => {
    if (decisionOpen) firstField.current?.focus();
    else if (wasOpen.current) decisionButton.current?.focus();
    wasOpen.current = decisionOpen;
  }, [decisionOpen]);
  const eligible = ['Fail','Warning','Review'].includes(row.status) && !row.isIndicator;
  const type = row.status === 'Review' ? 'Manual attestation' : 'Accept risk';
  const renewing = !!d?.daysLeft || d?.state === 'Expired';
  function savePlan(e) {
    e.preventDefault();
    const form = new FormData(e.currentTarget);
    const details = {owner:form.get('owner').trim(),ticket:form.get('ticket').trim(),notes:form.get('notes').trim()};
    updateWork({overrides:ReportPlan.change(overrides,[row.instanceId],{details,lane:form.get('lane')})});
    notify('Saved to this plan');
  }
  function saveDecision(e) {
    e.preventDefault();
    const fields = Object.fromEntries(new FormData(e.currentTarget));
    try {
      const doc = ReportPlan.decide(model,decisions,row,{
        ...fields, approvedAt:new Date(fields.approvedAt + 'Z').toISOString(), expiresAt:new Date(fields.expiresAt + 'Z').toISOString(),
      });
      updateWork({decisions:doc});
      setDecisionOpen(false);
      setError('');
      notify('Decision recorded');
    } catch (err) { setError(err.message); }
  }
  return <section className="plan-editor">
    <h1>{row.setting || row.checkId}</h1>
    <p>{row.checkId} · {row.status} · {row.severity} severity · {row.effort || 'Unspecified'} effort</p>
    <div className="flex">
      <button className="shell-link" onClick={() => openFinding(row.instanceId,'evidence')}>Review evidence</button>
      <button className="shell-link" onClick={() => copyText(ReportPlan.ticket([row],plan))}>Copy ticket</button>
    </div>
    <div className="plan-columns">
      <form className="card plan-form" onSubmit={savePlan}>
        <h2>Local plan</h2>
        <p>{row.remediation || 'Review the recorded configuration.'}</p>
        <p>Verify · {row.recommended || 'Reassess this check and attach the new evidence.'}</p>
        <label>Timing<select name="lane" defaultValue={overrides.roadmapOverrides[row.instanceId] || 'reset'}>
          <option value="reset">Original · {ReportPlan.sequence[row.lane] || 'Unscheduled'}</option>
          {Object.entries(ReportPlan.sequence).map(([key,label]) => <option key={key} value={key}>{label}</option>)}
        </select></label>
        <label>Owner<input name="owner" defaultValue={item.owner} placeholder={'Suggested team · ' + ReportPlan.team(row)}/></label>
        <label>Ticket reference<input name="ticket" defaultValue={item.ticket}/></label>
        <label>Notes<textarea name="notes" defaultValue={item.notes} rows={3}/></label>
        <div className="flex">
          <button className="btn primary" type="submit">Save plan</button>
          <button className="shell-link" type="button" onClick={() => canGoBack ? back() : navigate('actions')}>Done</button>
        </div>
      </form>
      <div className="card plan-form">
        <h2>Assessor decision</h2>
        <p>Decisions can remove matching work from the open queue. The observation, verdict and scores remain unchanged.</p>
        {d && <DecisionNote row={row}/>}
        {eligible ? <>
          {/* A changed accepted risk already shows both values above. */}
          {!(d?.type === 'AcceptedRisk' && d.observedValue !== String(row.current ?? '')) && <p>Observed value · {String(row.current ?? '')}</p>}
          {!decisionOpen ? <button ref={decisionButton} className="btn" onClick={() => setDecisionOpen(true)}>{d?.state === 'EvidenceChanged' ? 'Review and approve again' : renewing ? 'Renew decision' : d ? 'Replace decision' : type}</button>
          : <form className="plan-form" onSubmit={saveDecision}>
            <strong>{type} · {ptBaseId(row.checkId)}</strong>
            <label>Approved by<input ref={firstField} required name="approvedBy" defaultValue={d?.approvedBy}/></label>
            <label>Justification<textarea required name="justification" defaultValue={d?.justification}/></label>
            <label>Evidence reference<input required name="evidence" defaultValue={d?.evidence}/></label>
            {row.status !== 'Review' && <fieldset>
              <legend>Keep this risk accepted while</legend>
              <label><input type="radio" name="match" value="ExactValue" defaultChecked={!ReportModel.byResult(d)}/>
                <span>The value stays exactly the same<small>Any change brings the finding back.</small></span></label>
              <label><input type="radio" name="match" value="SameResult" defaultChecked={ReportModel.byResult(d)}/>
                <span>The result does not get worse<small>The value can change, for example when another account or domain is affected. Renew within 12 months.</small></span></label>
            </fieldset>}
            <label>Approved at (UTC)<input required type="datetime-local" step="1" name="approvedAt" defaultValue={planDate(Date.now())}/></label>
            <label>Expires at (UTC)<input required type="datetime-local" step="1" name="expiresAt" defaultValue={renewing ? '' : planDate(d?.expiresAt)}/></label>
            {error && <p role="alert">{error}</p>}
            <div className="flex">
              <button className="btn primary" type="submit">Record decision</button>
              <button className="shell-link" type="button" onClick={() => { setError(''); setDecisionOpen(false); }}>Cancel</button>
            </div>
          </form>}
        </> : <p>Only Fail, Warning and Review observations support a decision.</p>}
      </div>
    </div>
  </section>;
}

function PlanDecisions({model, decisions, updateWork, navigate}) {
  const [error,setError] = useState('');
  function download() {
    try {
      const doc = ReportPlan.validate(decisions,model);
      const href = URL.createObjectURL(new Blob([JSON.stringify(doc,null,2)], {type:'application/json'}));
      const a = document.createElement('a');
      a.href = href;
      a.download = '_Assessment-Decisions.json';
      a.click();
      setTimeout(() => URL.revokeObjectURL(href), 30000);
      setError('');
    } catch (err) { setError(err.message); }
  }
  const lapsing = model.decisions.filter(d => d.daysLeft);
  return <section className="plan-form">
    <div className="flex">
      <h2>Assessor decisions ({model.decisions.length})</h2>
      <button className="btn" onClick={download}>Download decisions</button>
    </div>
    <p>Use this JSON file with <code>-AssessmentDecisionsPath</code> when regenerating the assessment. Only active matches affect open work.</p>
    {error && <p role="alert">{error}</p>}
    {!!lapsing.length && <p className="ex-note" role="note">{lapsing.length === 1 ? '1 decision expires' : lapsing.length + ' decisions expire'} soon,
      the first in {ReportModel.dayCount(Math.min(...lapsing.map(d => d.daysLeft)))}. Renew {lapsing.length === 1 ? 'it' : 'them'} here, then download the file for the next assessment.</p>}
    {model.decisions.map((d,index) => {
      const matches = model.findings.filter(r => ReportPlan.key(r) === ReportPlan.key(d));
      return <details className="card" key={ReportPlan.key(d) + index}>
        <summary>{d.setting} · {ReportModel.decisionNames(d).join(' · ')}</summary>
        <p>{d.checkId} · Approved by {d.approvedBy} on {d.approvedAt}. Expires {d.expiresAt}.</p>
        <p>{d.justification}</p><p>Evidence · {d.evidence}</p><p>Original observation · {d.observedValue}</p>
        {d.type === 'AcceptedRisk' && <p>Accepted while · {ReportModel.decisionRule(d)}</p>}
        <div className="flex">
          {matches.length === 1 && <button className="btn" onClick={() => navigate('actions',{edit:matches[0].instanceId})}>Review decision</button>}
          <button className="shell-link" onClick={() => {
            if (window.confirm('Remove the assessor decision for ' + d.setting + '?')) {
              updateWork({decisions:{...decisions,decisions:decisions.decisions.filter((_,i) => i !== index)}});
            }
          }}>Remove decision</button>
        </div>
      </details>;
    })}
  </section>;
}
