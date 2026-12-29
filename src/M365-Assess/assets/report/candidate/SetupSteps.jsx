// Checks that could not be read, grouped by what they wait on (#1465). The run finds
// the setup step for each check from its recorded reason. Checks without a known step
// are grouped here when they recorded the same reason. A group never changes a result.
const ReportSetup = (() => {
  function groups(model, rows) {
    const extras = model.data.reportExtras;
    const steps = new Map((Array.isArray(extras?.setupSteps) ? extras.setupSteps : []).filter(Boolean).map(step => [step.id, step]));
    const unread = rows.filter(row => row.status === 'Unknown');
    const byStep = new Map(), byReason = new Map(), single = [];
    const add = (map, key, row) => map.set(key, [...(map.get(key) || []), row]);
    for (const row of unread) {
      if (steps.has(row.setupStep)) add(byStep, row.setupStep, row);
      else {
        const reason = String(row.evidence?.limitations || '').trim();
        if (reason) add(byReason, ReportEvidence.notCollected(row)?.full || reason, row); else single.push(row);
      }
    }
    const largest = (a, b) => b.rows.length - a.rows.length;
    const shared = [...byReason].filter(([, list]) => list.length > 1).map(([reason, list]) => ({reason, rows:list})).sort(largest);
    return {
      steps: [...byStep].map(([id, list]) => ({step:steps.get(id), rows:list})).sort(largest), shared,
      other: [...single, ...[...byReason.values()].filter(list => list.length === 1).flat()], total: unread.length,
    };
  }
  return {groups};
})();

function SetupSteps({model, rows, navigate, copyText, open = false}) {
  const {steps, shared, other, total} = React.useMemo(() => ReportSetup.groups(model, rows), [model, rows]);
  if (!steps.length && !shared.length) return null;
  const waiting = steps.reduce((n, group) => n + group.rows.length, 0);
  const checks = n => ReportAssessment.count(n, 'check');
  const show = (list, title) => <button className="shell-link" onClick={() => ReportAssessment.explore(navigate, list, title)}>
    View {list.length === 1 ? 'the check' : 'the ' + checks(list.length)}<span className="sr">: {title}</span></button>;
  return <details className="card setup-steps" open={open}>
    <summary><strong>{waiting ? checks(waiting) + (waiting === 1 ? ' waits on ' : ' wait on ') + (steps.length === 1 ? 'one step' : steps.length + ' steps')
      : checks(total) + ' could not be read'}</strong>
      <span className="muted">{waiting ? 'They have no result yet. Each step gives them one.' : 'Some have the same cause.'}</span></summary>
    <ul>{steps.map(({step, rows:list}) => <li key={step.id}>
      <h3>{step.title} <small>{checks(list.length)}</small></h3>
      <p>{step.action}</p>
      <p className="setup-command"><code>{step.command}</code>
        {copyText && <button className="shell-link" onClick={() => copyText(step.command)}>Copy<span className="sr"> the command: {step.title}</span></button>}</p>
      <p><span className="muted">Who can do it:</span> {step.role} · {show(list, step.title)}</p>
    </li>)}
    {shared.map(({reason, rows:list}) => <li key={reason}>
      <h3>Same cause <small>{checks(list.length)}</small></h3>
      <p className="setup-reason">{reason}</p>
      <p>{show(list, 'Checks with the same cause')}</p>
    </li>)}
    {other.length > 0 && <li><p>{checks(other.length)} {other.length === 1 ? 'has its' : 'have their'} own cause. {show(other, 'Unread checks with their own cause')}</p></li>}</ul>
    <p className="muted">Checks without a result do not count in the pass rate, so grouping them changes no number.</p>
  </details>;
}
