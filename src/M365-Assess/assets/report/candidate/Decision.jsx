// Assessor decisions on a finding. The observed status always stays beside them.
function DecisionBadge({decision}) {
  if (!decision) return null;
  return <span className="ex-decision" data-state={decision.daysLeft ? 'Expiring' : decision.state}>{ReportModel.decisionLabel(decision)}</span>;
}

// Why a decision does not remove the finding from open work.
function decisionReason({decision:d, status}) {
  if (d.type === 'AcceptedRisk' && !['Fail','Warning'].includes(status) && ['Expired','EvidenceChanged'].includes(d.state)) {
    return 'The check no longer reports a risk, so this decision is not needed.';
  }
  return {
    Expired:'This decision has expired, so the finding is open again.',
    EvidenceChanged:ReportModel.byResult(d) ? 'The result got worse after this risk was accepted, so the finding is open again.'
      : 'The value changed after this risk was accepted, so the finding is open again.',
    Ambiguous:'More than one result matches this decision, so it is not applied.',
    Future:'This decision has not taken effect yet.',
    Ineligible:'This decision does not apply to the current result.',
  }[d.state];
}

function DecisionNote({row}) {
  const d = row.decision;
  const day = value => String(value ?? '').slice(0,10) || '—';
  const observed = String(row.current ?? '');
  const changed = d.type === 'AcceptedRisk' && observed !== d.observedValue;
  return <section className="ex-note ex-decision-note" data-state={d.daysLeft ? 'Expiring' : d.state}>
    <strong>{ReportModel.decisionNames(d).join(' · ')}</strong>
    {decisionReason(row) && <p>{decisionReason(row)}</p>}
    {d.daysLeft && <p>This decision expires in {ReportModel.dayCount(d.daysLeft)}. Renew it before then, or the finding opens again.</p>}
    {d.state === 'Active' && changed && <p>The value has changed since this risk was accepted, but the result is no worse.</p>}
    <EvidencePairs pairs={[
      ['Justification',d.justification], ['Approved by',d.approvedBy], ['Evidence',d.evidence],
      ['Approved',day(d.approvedAt)], ['Expires',day(d.expiresAt)],
      ...(d.type === 'AcceptedRisk' ? [['Accepted while',ReportModel.decisionRule(d)]] : []),
      ...(changed ? [['Value when accepted',d.observedValue || 'Empty value'],['Value now',observed || 'Empty value']] : []),
    ]}/>
  </section>;
}
