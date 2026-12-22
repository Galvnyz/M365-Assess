// Assessor decisions on a finding. The observed status always stays beside them.
function DecisionBadge({decision}) {
  if (!decision) return null;
  return <span className="ex-decision" data-state={decision.state}>{ReportModel.decisionLabel(decision)}</span>;
}

// Why a decision no longer removes the finding from open work.
const decisionReasons = {
  Expired:'This decision has expired, so the finding is open again.',
  EvidenceChanged:'The result changed after this risk was accepted, so the finding is open again.',
  Ambiguous:'More than one result matches this decision, so it is not applied.',
  Future:'This decision has not taken effect yet.',
  Ineligible:'This decision does not apply to the current result.',
};

function DecisionNote({row}) {
  const d = row.decision;
  const day = value => String(value ?? '').slice(0,10) || '—';
  const observed = String(row.current ?? '');
  const changed = d.type === 'AcceptedRisk' && observed !== d.observedValue;
  return <section className="ex-note ex-decision-note" data-state={d.state}>
    <strong>{ReportModel.decisionNames(d).join(' · ')}</strong>
    {decisionReasons[d.state] && <p>{decisionReasons[d.state]}</p>}
    <EvidencePairs pairs={[
      ['Justification',d.justification], ['Approved by',d.approvedBy], ['Evidence',d.evidence],
      ['Approved',day(d.approvedAt)], ['Expires',day(d.expiresAt)],
      ...(changed ? [['Value when accepted',d.observedValue || 'Empty value'],['Value now',observed || 'Empty value']] : []),
    ]}/>
  </section>;
}
