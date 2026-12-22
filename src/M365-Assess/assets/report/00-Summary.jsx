// ======================== Scoring views (D2 #786) ========================
// Six named views for the executive summary -- the headline strict-rule Pass%
// stays in the score card; these views are secondary perspectives consultants
// toggle between. See docs/SCORING.md for the per-view denominator math.
//
// 3 score views (return a number/percentage):
const computeSecurityRiskScore = arr => {
  // Same as the headline: Pass / (Pass + Fail + Warning).
  const denom = scoreDenom(arr);
  if (denom === 0) return null;
  const pass = (arr || []).filter(f => f.status === 'Pass').length;
  return Math.round((pass / denom) * 100);
};
const computeComplianceReadinessScore = arr => {
  // Review is outstanding evidence, never a confirmed pass.
  // Excludes Skipped/Unknown/NotApplicable/NotLicensed -- you can't be ready for
  // a control you literally cannot assess.
  const items = (arr || []).filter(f => ['Pass', 'Fail', 'Warning', 'Review'].includes(f.status));
  if (items.length === 0) return null;
  const ready = items.filter(f => f.status === 'Pass').length;
  return Math.round((ready / items.length) * 100);
};
// 3 list views (return an array of findings, sorted/filtered for the workflow):
const getQuickWins = arr => {
  // Fail status × low effort, sorted by severity (critical > high > medium > low > none).
  const sevOrder = { critical: 0, high: 1, medium: 2, low: 3, none: 4, info: 5 };
  return (arr || [])
    .filter(f => isActionableFinding(f) && f.status === 'Fail' && (f.effort === 'small' || f.effort === 'low'))
    .sort((a, b) => (sevOrder[a.severity] ?? 99) - (sevOrder[b.severity] ?? 99));
};
const getRequiresLicensing = arr => (arr || []).filter(f => f.status === 'NotLicensed');
const getManualValidation  = arr => (arr || []).filter(f => f.status === 'Review' && isActionableFinding(f));

const SCORING_VIEWS = [
  { id: 'security-risk',     label: 'Security Risk',           kind: 'score', compute: computeSecurityRiskScore,
    blurb: 'The strict rule: passes divided by everything that could pass or fail, across every finding in this report. The headline applies the same rule to one framework, so the two can differ.' },
  { id: 'compliance',        label: 'Compliance Readiness',    kind: 'score', compute: computeComplianceReadinessScore,
    blurb: 'Confirmed passes among findings requiring a conclusion. Unverified review items remain outstanding.' },
{ id: 'quick-wins',        label: 'Quick Wins',              kind: 'list',  collect: getQuickWins,
    blurb: 'Failing checks that take little effort to fix. The fastest score improvements.' },
  { id: 'requires-licensing',label: 'Requires Licensing',      kind: 'list',  collect: getRequiresLicensing,
    blurb: 'Checks that cannot be enabled on current licensing. Input for a license upgrade conversation.' },
  { id: 'manual-validation', label: 'Manual Validation',       kind: 'list',  collect: getManualValidation,
    blurb: 'Findings a person must verify (evidence collection, log review) before they can pass.' },
];

// #963: tab state lives in App so the Briefing's "Quick wins" tile can
// deep-link straight to the quick-wins view (plain useState, no persistence).
function ScoringViews({ view: activeId, setView }) {
  const view = SCORING_VIEWS.find(v => v.id === activeId) || SCORING_VIEWS[0];
  let body;
  if (view.kind === 'score') {
    const value = view.compute(FINDINGS);
    const tier = value === null ? '' : value >= 80 ? ' tier-good' : value >= 60 ? ' tier-warn' : ' tier-bad';
    body = (
      <div className="scoring-view-body">
        <div className={'scoring-view-num' + tier}>
          {value === null ? '—' : `${value}%`}
        </div>
        <div className="scoring-view-blurb">{view.blurb}</div>
      </div>
    );
  } else {
    const items = view.collect(FINDINGS);
    body = (
      <div className="scoring-view-body">
        <div className="scoring-view-blurb">{view.blurb}</div>
        {items.length === 0 ? (
          <div className="scoring-view-empty">No findings match this view.</div>
        ) : (
          <ul className="scoring-view-list">
            {items.slice(0, 8).map(f => (
              <li key={f.checkId}>
                <span className={'sev-pill sev-' + (f.severity || 'medium')}>{f.severity || 'medium'}</span>
                <a href="#findings-anchor" onClick={e => {
                  e.preventDefault();
                  document.getElementById('findings-anchor')?.scrollIntoView({behavior:'smooth',block:'start'});
                }}>{f.setting}</a>
                <span className="scoring-view-domain">{f.domain}</span>
              </li>
            ))}
            {items.length > 8 && (
              <li className="scoring-view-more">+ {items.length - 8} more — see <a href="#findings-anchor" onClick={e => {
                e.preventDefault();
                document.getElementById('findings-anchor')?.scrollIntoView({behavior:'smooth',block:'start'});
              }}>findings table</a></li>
            )}
          </ul>
        )}
      </div>
    );
  }
  return (
    <section className="block" id="scoring">
      <div className="section-head">
        <span className="eyebrow">01c · Scoring</span>
        <h2>Posture views by audience</h2>
        <div className="hr"/>
      </div>
      <div className="scoring-views">
        <div className="scoring-views-tabs" role="tablist">
          {SCORING_VIEWS.map(v => (
            <button key={v.id} role="tab" aria-selected={v.id === view.id}
              className={'scoring-views-tab' + (v.id === view.id ? ' active' : '')}
              onClick={() => setView(v.id)}>
              {v.label}
            </button>
          ))}
        </div>
        {body}
      </div>
    </section>
  );
}

// ======================== Permissions panel (#812 B2 followup) ========================
// Renders the deficit map written by Test-GraphPermissions / Test-GraphAppRolePermissions.
// Source: window.REPORT_DATA.permissions; null when the assessment ran without
// the deficit-write seam (older runs, SkipConnection mode, etc.).
function PermissionsPanel() {
  const p = D.permissions;
  if (!p || !p.sections) return null;
  // ConvertTo-Json round-trips empty arrays as null and single-element arrays
  // as bare scalars. Coerce defensively so .join() / .length / .map() always work.
  const asArray = v => Array.isArray(v) ? v : (v == null ? [] : [v]);
  const sections = Object.entries(p.sections);
  const allOk = sections.every(([, s]) => s.ok);
  const access = s => {
    const missing = [...asArray(s.missing), ...asArray(s.roles?.missing)];
    const unverified = [...asArray(s.unverified), ...asArray(s.roles?.unverified)];
    for (const grant of asArray(s.servicePermissions)) {
      if (grant.status !== 'Granted') (grant.status === 'Missing' ? missing : unverified).push(grant.resource + ' / ' + grant.permission);
    }
    for (const service of asArray(s.services)) {
      if (['Failed','NotInstalled'].includes(service.status)) missing.push(service.name + ' sign-in');
      if (service.status === 'NotAttempted' || service.commands?.status === 'Unverified') unverified.push(service.name);
      missing.push(...asArray(service.commands?.missing));
    }
    return {missing,unverified};
  };
  const labelStyle = {fontSize:12,color:'var(--muted)',textTransform:'uppercase',letterSpacing:'.08em',fontWeight:600,marginBottom:6};
  return (
    <div className="card" id="permissions" style={{marginTop:14}}>
      <div style={labelStyle}>Permissions used by this run</div>
      <div style={{fontSize:12,color:'var(--text-soft)',marginBottom:10}}>
        {p.authMode} auth · {sections.length} section{sections.length===1?'':'s'} checked · {allOk ? 'no reported gaps' : 'review access by section'}
      </div>
      {p.authMode === 'AppOnly' && !p.directoryRoles && p.servicePermissions == null && <p>Only Microsoft Graph permissions were recorded. Check the setup log for Exchange, Purview and Entra role warnings.</p>}
      <table className="permissions-table">
        <thead>
          <tr><th>Section</th><th>Required Graph permissions</th><th>Missing or unavailable</th><th>Unverified</th><th>Status</th></tr>
        </thead>
        <tbody>
          {sections.map(([name, s]) => {
            const req = asArray(s.required);
            const {missing:miss,unverified} = access(s);
            return (
              <tr key={name}>
                <td><strong>{name}</strong></td>
                <td>{req.length ? req.join(', ') : <span className="muted">none</span>}</td>
                <td>
                  {miss.length
                    ? miss.map((m, i) => <span key={i} className="status-badge unknown">{m}</span>)
                    : <span className="muted">&mdash;</span>}
                </td>
                <td>{unverified.join(', ') || '—'}</td>
                <td>{miss.length ? <span className="status-badge fail">deficit</span>
                  : unverified.length || !s.ok ? <span className="status-badge unknown">unverified</span>
                  : <span className="status-badge pass">OK</span>}</td>
              </tr>
            );
          })}
        </tbody>
      </table>
    </div>
  );
}

// ======================== Executive briefing (#963) ========================
// Compliance-led first screen: a verdict for the headline framework, three
// plain-language stat tiles, and the top "do first" actions. Language policy:
// no CheckIds, no status vocabulary, no unexpanded acronyms on this screen.
// The technical layers below keep full fidelity.
const EFFORT_HUMAN = { small: 'under an hour', low: 'under an hour', medium: 'a few hours', large: 'a longer project' };
const BRIEF_SEV_ORDER = { critical: 0, high: 1, medium: 2, low: 3, none: 4, info: 5 };
const BRIEF_EFFORT_ORDER = { small: 0, low: 0, medium: 1, large: 2 };

function BriefingVerdictCard({ fwId, setFwId }) {
  const [showAllFw, setShowAllFw] = useState(false);
  const data = useMemo(() => buildFrameworkData(fwId, []), [fwId]);
  if (!data) return null;
  const pctVal = fwCoveragePct(data.counts);
  const readiness = fwReadinessLabel(pctVal);
  // "Applicable" excludes the not-assessed bucket; the donut % keeps the
  // standard fwCoveragePct formula so Briefing and FrameworkQuilt always agree.
  const applicable = data.counts.pass + data.counts.fail + data.counts.warn;
  // Nothing scored (for example a Compromise-only run): a 0% "needs attention"
  // verdict would be false. Say plainly that the run has no posture score.
  if (applicable === 0) {
    return (
      <div className="brief-verdict brief-verdict-empty">
        <div className="brief-verdict-info">
          <div className="brief-verdict-line">No configuration score for this run</div>
          <div className="brief-verdict-sub">
            {FINDINGS.length === 0
              ? 'This run did not include any configuration checks, so there is no pass rate to report. Run the standard sections to score the tenant against a framework.'
              : 'None of the configuration checks in this run could be scored for the selected framework.'}
          </div>
        </div>
      </div>
    );
  }
  const qwInFw = getQuickWins(FINDINGS).filter(f => (f.frameworks || []).includes(fwId));
  const projected = qwInFw.length > 0
    ? fwCoveragePct({ ...data.counts, pass: data.counts.pass + qwInFw.length, fail: Math.max(0, data.counts.fail - qwInFw.length) })
    : pctVal;
  const meta = FRAMEWORKS.find(fw => fw.id === fwId);
  const chipIds = showAllFw
    ? FRAMEWORKS.map(fw => fw.id)
    : HEADLINE_FWS.concat(HEADLINE_FWS.includes(fwId) ? [] : [fwId]);
  return (
    <div className="brief-verdict">
      <ScoreDonut counts={data.counts} animKey={fwId} size={120} stroke={14}/>
      <div className="brief-verdict-info">
        <div className="brief-fw-chips">
          {chipIds.map(id => {
            const fw = FRAMEWORKS.find(x => x.id === id);
            return fw ? (
              <button key={id} className={'brief-fw-chip' + (id === fwId ? ' selected' : '')} onClick={() => setFwId(id)}>
                {fw.full}
              </button>
            ) : null;
          })}
          {!showAllFw && FRAMEWORKS.length > chipIds.length && (
            <button className="brief-fw-chip brief-fw-more" onClick={() => setShowAllFw(true)}>
              + {FRAMEWORKS.length - chipIds.length} more
            </button>
          )}
        </div>
        <div className={'brief-verdict-line ' + readiness.tone}>{readiness.label}</div>
        <div className="brief-verdict-sub">
          {data.counts.pass} of {applicable} assessed {meta ? meta.full : fwId} findings pass. This is configuration evidence, not an audit conclusion. {data.counts.na || 0} not assessed; {data.counts.review || 0} require review.
          {qwInFw.length > 0 && projected > pctVal &&
            ` Fixing the ${qwInFw.length} quick win${qwInFw.length === 1 ? '' : 's'} below would bring the observed pass rate to ${projected}%.`}
        </div>
      </div>
    </div>
  );
}

function BriefingStatRow({ onShowCritical, onShowQuickWins }) {
  // Actionable criticals only: critical-severity findings that still need
  // remediation. The Posture KPI counts ALL critical-severity findings
  // (including passing ones), so these two numbers can legitimately differ.
  const critical = FINDINGS.filter(f => f.severity === 'critical' && !NON_REMEDIATION_STATUSES.has(f.status)).length;
  const quickWins = getQuickWins(FINDINGS).length;
  const score = parseFloat(SCORE.Percentage);
  const avg = parseFloat(SCORE.AverageComparativeScore);
  // No configuration checks ran: these tiles would only show zeros.
  if (FINDINGS.length === 0 && !Number.isFinite(score)) return null;
  return (
    <div className="brief-stat-row">
      <button className={'brief-stat ' + (critical > 0 ? 'bad' : 'good')} onClick={onShowCritical}>
        <div className="brief-stat-label">Needs attention now</div>
        <div className="brief-stat-value">{critical}</div>
        <div className="brief-stat-hint">{critical > 0 ? (critical === 1 ? 'configuration issue to fix this week' : 'configuration issues to fix this week') : 'no critical configuration issues open'}</div>
      </button>
      <button className="brief-stat" onClick={onShowQuickWins}>
        <div className="brief-stat-label">Quick wins</div>
        <div className="brief-stat-value">{quickWins}</div>
        <div className="brief-stat-hint">{quickWins === 1 ? 'fix takes under an hour' : 'fixes take under an hour each'}</div>
      </button>
      {Number.isFinite(score) && (
        <div className="brief-stat">
          <div className="brief-stat-label">Microsoft secure score</div>
          <div className="brief-stat-value">{score.toFixed(1)}%</div>
          <div className="brief-stat-hint">
            {Number.isFinite(avg) && avg > 0
              ? (score >= avg ? `above the peer average of ${avg.toFixed(1)}%` : `below the peer average of ${avg.toFixed(1)}%`)
              : 'as last published by Microsoft'}
          </div>
        </div>
      )}
    </div>
  );
}

// Compromise hunt result on the first screen. Indicators stay out of every
// score, but a found indicator must never be hidden behind a "nothing open"
// tile, so the briefing leads with it. Same language policy as the rest of
// the briefing: no CheckIds, no status vocabulary.
function BriefingIndicatorAlert() {
  if (!INDICATORS.length) return null;
  const hits = INDICATORS.filter(f => f.status === 'Fail' || f.status === 'Warning');
  const strong = hits.filter(f => f.status === 'Fail');
  const unchecked = INDICATORS.filter(f => f.status !== 'Pass' && f.status !== 'Fail' && f.status !== 'Warning');
  const goTo = e => {
    e.preventDefault();
    document.getElementById('compromise-indicators')?.scrollIntoView({ behavior: 'smooth', block: 'start' });
  };
  const eventCount = f => {
    const ev = parseIndicatorEvidence(f);
    return ev && Number.isFinite(ev.total) ? ev.total : null;
  };

  if (hits.length > 0) {
    return (
      <div className="brief-ioc warn">
        <div className="brief-ioc-title">Potential signs of compromise</div>
        <div className="brief-ioc-sub">
          {strong.length > 0
            ? 'Some activity matches patterns used in account takeovers. It can also be legitimate, so confirm it with the owner first.'
            : 'Some activity needs a person to confirm it was expected.'}
          {' '}These results are not part of the configuration score below.
          {unchecked.length > 0 && ` ${unchecked.length} other compromise check${unchecked.length === 1 ? '' : 's'} could not be completed.`}
        </div>
        <ul className="brief-ioc-list">
          {hits.map(f => {
            const n = eventCount(f);
            return (
              <li key={f.checkId}>
                <span className={'brief-action-dot ' + (f.status === 'Fail' ? 'critical' : 'high')}/>
                <span className="brief-ioc-name">{f.setting}</span>
                {n !== null && <span className="brief-ioc-count">{n} found</span>}
              </li>
            );
          })}
        </ul>
        <a className="brief-actions-more" href="#compromise-indicators" onClick={goTo}>Review the evidence</a>
      </div>
    );
  }

  if (unchecked.length > 0) {
    return (
      <div className="brief-ioc warn">
        <div className="brief-ioc-title">Compromise check incomplete</div>
        <div className="brief-ioc-sub">
          Nothing suspicious was found, but {unchecked.length} of {INDICATORS.length} compromise checks could not be completed, so no conclusion can be drawn from them.
        </div>
        <a className="brief-actions-more" href="#compromise-indicators" onClick={goTo}>See what was not checked</a>
      </div>
    );
  }

  return (
    <div className="brief-ioc good">
      <div className="brief-ioc-title">No signs of compromise found</div>
      <div className="brief-ioc-sub">
        All {INDICATORS.length} compromise checks completed with nothing found. This covers only what those checks look at; it is not proof that the tenant is uncompromised.
      </div>
    </div>
  );
}

function BriefingActions({ onViewFinding }) {
  const actions = FINDINGS
    .filter(f => f.lane === 'now' && !NON_REMEDIATION_STATUSES.has(f.status))
    .sort((a, b) =>
      ((BRIEF_SEV_ORDER[a.severity] ?? 9) - (BRIEF_SEV_ORDER[b.severity] ?? 9)) ||
      ((BRIEF_EFFORT_ORDER[a.effort] ?? 3) - (BRIEF_EFFORT_ORDER[b.effort] ?? 3)))
    .slice(0, 5);
  if (actions.length === 0) return null;
  return (
    <div className="brief-actions">
      <div className="brief-actions-title">What to do first</div>
      {actions.map(f => (
        <button key={f.checkId} className="brief-action" onClick={() => onViewFinding(f.checkId)}>
          <span className={'brief-action-dot ' + (f.severity || 'medium')}/>
          <span className="brief-action-name">{f.setting}</span>
          {EFFORT_HUMAN[f.effort] && <span className="brief-action-effort">{EFFORT_HUMAN[f.effort]}</span>}
        </button>
      ))}
      <a className="brief-actions-more" href="#roadmap" onClick={e => { e.preventDefault(); document.getElementById('roadmap')?.scrollIntoView({ behavior: 'smooth', block: 'start' }); }}>
        See the full remediation plan
      </a>
    </div>
  );
}
