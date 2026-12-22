// ======================== Roadmap ========================
function Roadmap({ onViewFinding, editMode, hiddenFindings, roadmapOverrides, onRoadmapChange }) {
  const { open: sectionOpen, headProps } = useCollapsibleSection();
  const [open, setOpen] = useState(null);

  const moveTo = (checkId, lane) => {
    onRoadmapChange({ ...roadmapOverrides, [checkId]: lane });
    if (open === checkId) setOpen(null);
  };

  const resetCard = checkId => {
    const next = { ...roadmapOverrides };
    delete next[checkId];
    onRoadmapChange(next);
  };

  const resetLane = laneItems => {
    const next = { ...roadmapOverrides };
    laneItems.forEach(t => { delete next[t.checkId]; });
    onRoadmapChange(next);
  };

  const tasks = FINDINGS.filter(f => isActionableFinding(f) && !hiddenFindings?.has(f.checkId)).map(f => ({ ...f }));
  const score = f => {
    const sev = { critical:100, high:60, medium:30, low:10, none:0, info:5 }[f.severity];
    const eff = { small:3, medium:2, large:1 }[f.effort];
    return sev * eff;
  };
  tasks.sort((a,b) => score(b) - score(a));

  const FW_PREF_RM = ['cis-m365-v7','cis-m365-v6','nist-800-53','cmmc','nist-csf','iso-27001'];
  const buildRoadmapCsv = (n, s, l) => {
    const cols = ['Lane','Setting','CheckID','Severity','Effort','Domain','Section',
                  'CurrentValue','RecommendedValue','Remediation','LearnMore','ControlRef'];
    // Tenant-controlled text reaches this CSV; prefix an apostrophe to any
    // value a spreadsheet would evaluate as a formula (=, +, -, @, tab, CR).
    const esc = v => {
      const s = String(v ?? '');
      const safe = /^[=+\-@\t\r]/.test(s) ? `'${s}` : s;
      return `"${safe.replace(/"/g, '""')}"`;
    };
    const rows = [cols.join(',')];
    [['Do Now', n], ['Do Next', s], ['Later', l]].forEach(([label, items]) => {
      items.forEach(t => {
        const fw = FW_PREF_RM.find(k => t.fwMeta?.[k]?.controlId);
        const ref = fw ? `${fw}: ${t.fwMeta[fw].controlId}` : '';
        rows.push([label, t.setting, t.checkId, t.severity, t.effort ?? 'medium',
                   t.category, t.section, t.currentValue, t.recommendedValue,
                   t.remediation, (t.references && t.references.length > 0 ? t.references[0].url : ''), ref].map(esc).join(','));
      });
    });
    return rows.join('\r\n');
  };

  const downloadCsv = () => {
    const csv = buildRoadmapCsv(now, soon, later);
    const blob = new Blob([csv], { type: 'text/csv' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a'); a.href = url;
    a.download = 'Assessment-Roadmap.csv'; a.click();
    URL.revokeObjectURL(url);
  };

  // Issue #715: lane bucketing now lives in Get-RemediationLane.ps1 (the single
  // source of truth shared by HTML + XLSX). Build-ReportData precomputes t.lane;
  // we just read it here. Falls back to 'later' for any unexpected missing value.
  const getNaturalLane = t => t.lane || 'later';
  const getEffectiveLane = t => roadmapOverrides[t.checkId] || getNaturalLane(t);
  const LANE_LABEL = { now: 'Now', soon: 'Next', later: 'Later' };

  const now   = tasks.filter(t => getEffectiveLane(t) === 'now');
  const soon  = tasks.filter(t => getEffectiveLane(t) === 'soon');
  const later = tasks.filter(t => getEffectiveLane(t) === 'later');

  const priorityReason = (t, lane) => {
    if (roadmapOverrides[t.checkId]) {
      const natural = LANE_LABEL[getNaturalLane(t)];
      return `Manually moved to ${LANE_LABEL[lane]}. Default lane was ${natural}. Click Reset to restore.`;
    }
    if (lane === 'now') {
      if (t.severity === 'critical') return `Critical severity — exposes the tenant to identity takeover, data exfiltration, or privilege escalation. Fix immediately regardless of effort.`;
      return `High severity with small remediation effort — a config toggle or policy tweak that removes material risk in minutes. Low-hanging fruit; do it first.`;
    }
    if (lane === 'soon') {
      if (t.severity === 'high') return `High severity but non-trivial effort (${t.effort}). Risk is real but remediation requires coordination — schedule within the first month.`;
      return `Medium severity, tractable effort. Won't stop a breach on its own but closes a common lateral-movement path. Batch with other ${t.effort}-effort work this sprint.`;
    }
    if (t.severity === 'low') return `Low severity — defence-in-depth hardening. Worth doing, but only after the Now and Next lanes are clear.`;
    return `Medium severity + large effort. High design cost (policy rollout, user comms, license review). Slot into the quarterly plan, not the weekly one.`;
  };

  const renderTask = (t, lane) => {
    const key = t.checkId;
    const isOpen = open === key;
    const isCustom = !!roadmapOverrides[key];
    return (
      <div className={'task'+(isOpen?' task-open':'')+(isCustom?' task-custom':'')} key={key}>
        <button className="task-head-btn" onClick={()=>setOpen(isOpen?null:key)} aria-expanded={isOpen}>
          <div className="task-head">
            <span>{t.setting}{isCustom && <span className="task-custom-badge">custom</span>}</span>
            <span className={'status-badge ' + STATUS_COLORS[t.status]} title={STATUS_TIP[t.status]}><span className="dot"/>{statusLabel(t.status)}</span>
          </div>
          <div className="task-id">{t.checkId} · {t.domain}</div>
          <div className="task-tags">
            <span className={'task-tag task-tag-sev sev-' + t.severity}>{SEV_LABEL[t.severity]}</span>
            {t.effort && <span className="task-tag task-tag-effort">{t.effort} effort</span>}
            {t.frameworks.slice(0,3).map(fw => <span key={fw} className="task-tag" style={{fontFamily:'var(--font-mono)'}}>{fw}</span>)}
            <span className="task-chev" aria-hidden="true">{isOpen ? '−' : '+'}</span>
          </div>
        </button>
        <div className="task-move-row">
          {lane === 'now'   && <button className="task-move-btn" onClick={e=>{e.stopPropagation();moveTo(key,'soon');}}>Next →</button>}
          {lane === 'soon'  && <button className="task-move-btn" onClick={e=>{e.stopPropagation();moveTo(key,'now');}}>← Now</button>}
          {lane === 'soon'  && <button className="task-move-btn" onClick={e=>{e.stopPropagation();moveTo(key,'later');}}>Later →</button>}
          {lane === 'later' && <button className="task-move-btn" onClick={e=>{e.stopPropagation();moveTo(key,'soon');}}>← Next</button>}
          {isCustom && <button className="task-move-btn task-move-reset" onClick={e=>{e.stopPropagation();resetCard(key);}}>Reset</button>}
        </div>
        {isOpen && (
          <div className="task-body">
            <div className="task-why">
              <div className="task-why-label">Why this is in {lane==='now'?'"Now"':lane==='soon'?'"Next"':'"Later"'}</div>
              <div className="task-why-text">{priorityReason(t, lane)}</div>
            </div>
            <div className="task-grid">
              <div className="task-field">
                <div className="task-field-label">Current</div>
                <div className="task-field-value">{t.current || <span style={{color:'var(--muted)'}}>—</span>}</div>
              </div>
              <div className="task-field">
                <div className="task-field-label">Recommended</div>
                <div className="task-field-value">{t.recommended || <span style={{color:'var(--muted)'}}>—</span>}</div>
              </div>
            </div>
            {t.remediation && (
              <div className="task-field">
                <div className="task-field-label">Remediation</div>
                <div className="task-field-value task-remediation">{t.remediation}</div>
              </div>
            )}
            {t.rationale && (
              <div className="task-field">
                <div className="task-field-label">Business rationale</div>
                <div className="task-field-value">{t.rationale}</div>
              </div>
            )}
            {t.references && t.references.length > 0 && (
              <div className="task-field task-field-learn-more">
                <div className="task-field-label">Learn more</div>
                <div className="task-field-value" style={{display:'flex',flexDirection:'column',gap:'4px'}}>
                  {t.references.map((r, i) => (
                    <a key={i} href={r.url} target="_blank" rel="noreferrer noopener" style={{color:'var(--accent-text)',textDecoration:'none'}}>
                      📖 {r.title} ↗
                    </a>
                  ))}
                </div>
              </div>
            )}
            <div className="task-meta-row">
              <span><b>Section:</b> {t.section}</span>
              <span><b>Severity:</b> {SEV_LABEL[t.severity]}</span>
              {t.effort && <span><b>Effort:</b> {t.effort}</span>}
              <span><b>Frameworks:</b> {t.frameworks.join(', ') || '—'}</span>
            </div>
            <div className="task-actions">
              <a href="#findings-anchor" onClick={(e)=>{
                e.preventDefault();
                onViewFinding?.(t.checkId);
              }}>View in findings table →</a>
            </div>
          </div>
        )}
      </div>
    );
  };

  const LaneReset = ({ laneItems }) => {
    const hasCustom = laneItems.some(t => roadmapOverrides[t.checkId]);
    if (!hasCustom) return null;
    return (
      <button className="lane-reset-btn" onClick={() => resetLane(laneItems)}>Reset lane</button>
    );
  };

  return (
    <section className="block" id="roadmap">
      <div {...headProps}>
        <span className="eyebrow">04 · Action plan</span>
        <h2>Remediation roadmap</h2>
        <span className="section-chevron" aria-hidden="true">{sectionOpen ? '▾' : '▸'}</span>
        <div className="hr"/>
        <button className="lane-reset-btn" style={{marginTop:'8px'}} onClick={e => {e.stopPropagation(); downloadCsv();}}>Download CSV</button>
      </div>
      {sectionOpen && <><div className="roadmap-intro">
        <div className="roadmap-intro-head">How we prioritized</div>
        <div className="roadmap-intro-body">
          Findings are bucketed by severity. Critical findings — identity takeover, data exfiltration, privilege escalation paths — always go in <b>Now</b>. High-severity findings land in <b>Next</b>: risk is real but remediation typically requires coordination or scheduling. Medium-severity items also join <b>Next</b> when tractable, or <b>Later</b> for larger hardening work. <br/>
          <span style={{color:'var(--muted)'}}>Click any task to expand it, or use the move buttons on each card to reprioritize. Use Finalize (✎) to bake lane changes into the report.</span>
        </div>
      </div>
      <div className="roadmap">
        <HideableBlock hideKey="roadmap-lane-now" label="Now lane">
        <div className="lane">
          <div className="lane-head">
            <div className="lane-title" id="roadmap-now"><span className="lane-dot crit"/>Now <span style={{color:'var(--muted)', fontWeight:400}}>· {now.length}</span></div>
            <div style={{display:'flex',alignItems:'center',gap:'12px'}}>
              <LaneReset laneItems={now}/>
              <div className="lane-eta">&lt; 1 week</div>
            </div>
          </div>
          {now.map(t => renderTask(t, 'now'))}
        </div>
        </HideableBlock>
        <HideableBlock hideKey="roadmap-lane-next" label="Next lane">
        <div className="lane">
          <div className="lane-head">
            <div className="lane-title" id="roadmap-next"><span className="lane-dot soon"/>Next <span style={{color:'var(--muted)', fontWeight:400}}>· {soon.length}</span></div>
            <div style={{display:'flex',alignItems:'center',gap:'12px'}}>
              <LaneReset laneItems={soon}/>
              <div className="lane-eta">1 – 4 weeks</div>
            </div>
          </div>
          {soon.map(t => renderTask(t, 'soon'))}
        </div>
        </HideableBlock>
        <HideableBlock hideKey="roadmap-lane-later" label="Later lane">
        <div className="lane">
          <div className="lane-head">
            <div className="lane-title" id="roadmap-later"><span className="lane-dot later"/>Later <span style={{color:'var(--muted)', fontWeight:400}}>· {later.length}</span></div>
            <div style={{display:'flex',alignItems:'center',gap:'12px'}}>
              <LaneReset laneItems={later}/>
              <div className="lane-eta">1 – 3 months</div>
            </div>
          </div>
          {later.map(t => renderTask(t, 'later'))}
        </div>
        </HideableBlock>
      </div></>}
    </section>
  );
}

// ======================== Critical Exposure section ========================
// #968: curated attack-path checks flagged by REPORT_DATA (criticalExposure).
// These checks also appear under their natural domains (Entra ID, Conditional
// Access, Intune); this section is a cross-cutting prioritized view, distinct
// from the severity-based "critical findings" briefing tile.
function CriticalExposureBlock() {
  const { open, headProps } = useCollapsibleSection();
  const items = FINDINGS.filter(f => f.criticalExposure);
  if (!items.length) return null;
  const fail = items.filter(f => f.status==='Fail').length;
  const pass = items.filter(f => f.status==='Pass').length;
  return (
    <section className="block" id="critical-exposure">
      <div {...headProps}>
        <span className="eyebrow">01b · Critical exposure</span>
        <h2>Critical exposure analysis</h2>
        <span className="section-chevron" aria-hidden="true">{open ? '▾' : '▸'}</span>
        <div className="hr"/>
      </div>
      {open && <><div className="card" style={{marginBottom:12, display:'flex', gap:24, alignItems:'center', flexWrap:'wrap'}}>
        <div>
          <div style={{fontSize:12, color:'var(--muted)', textTransform:'uppercase', letterSpacing:'.1em', fontWeight:600}}>Coverage</div>
          <div style={{fontSize:34, fontWeight:700, fontFamily:'var(--font-display)', letterSpacing:'-.02em'}}>
            {pct(pass, scoreDenom(items))}<span style={{fontSize:18, color:'var(--muted)'}}>%</span>
          </div>
        </div>
        <div style={{flex:1, minWidth:200, fontSize:13, color:'var(--text-soft)', lineHeight:1.55}}>
          Mapped to MITRE ATT&amp;CK Enterprise techniques and CISA Known Exploited Vulnerabilities (KEV). Prioritized by CIS Critical Security Controls v8 — covers privileged account exposure, CA exclusions, dangerous Graph permissions, and audit trail gaps.
        </div>
        <div style={{display:'flex', gap:18, fontVariantNumeric:'tabular-nums'}}>
          <div><div style={{fontSize:12,color:'var(--muted)'}}>Pass</div><div style={{fontWeight:700, color:'var(--success-text)'}}>{pass}</div></div>
          <div><div style={{fontSize:12,color:'var(--muted)'}}>Fail</div><div style={{fontWeight:700, color:'var(--danger-text)'}}>{fail}</div></div>
          <div><div style={{fontSize:12,color:'var(--muted)'}}>Total</div><div style={{fontWeight:700}}>{items.length}</div></div>
        </div>
      </div>
      <div className="findings ce-findings">
        <div className="findings-head">
          <div>Status</div><div>Check</div><div>Check ID</div><div>Severity</div><div/>
        </div>
        {items.map((f,i) => (
          <div key={i} className="finding-row" style={{cursor:'default'}}>
            <div><span className={'status-badge '+STATUS_COLORS[f.status]} title={STATUS_TIP[f.status]}><span className="dot"/>{statusLabel(f.status)}</span></div>
            <div className="finding-title"><div className="t">{f.setting}</div><div className="sub">{f.section}</div></div>
            <div className="check-id">{f.checkId}</div>
            <div><span className={'sev-badge '+f.severity}><span className="bar"><i/><i/><i/><i/></span><span>{SEV_LABEL[f.severity]}</span></span></div>
            <div/>
          </div>
        ))}
      </div></>}
    </section>
  );
}

// ======================== Overview (tenant + summary) ========================
function Overview() {
  // D.summary is built from posture findings only; add the compromise
  // indicator sections so a hunt-only run does not report "0 collectors".
  const indicatorSections = new Set(INDICATORS.map(i => i.section)).size;
  const totalChecks = D.summary.reduce((a,r)=>a+parseInt(r.Items||0),0) + INDICATORS.length;
  // #1083: D.summary has one row per report section, not per collector. Count
  // collectors that actually ran; older data without collection status falls
  // back to sections, labelled as such.
  const ranCollectors = (D.collection?.collectors || []).filter(c => c.Status === 'Complete' || c.Status === 'Partial').length;
  const ranLabel = ranCollectors > 0
    ? `${ranCollectors} collectors executed`
    : `${D.summary.length + indicatorSections} sections assessed`;
  const runAt = D.assessedAt ? new Date(String(D.assessedAt).replace(' ', 'T')) : null;
  return (
    <section className="block" id="overview">
      <div className="tenant-line">
        <span><b>{TENANT.OrgDisplayName}</b></span>
        <span className="sep">│</span>
        <span>Tenant <b>{TENANT.TenantId}</b></span>
        <span className="sep">│</span>
        <span>Default domain <b>{TENANT.DefaultDomain}</b></span>
        <span className="sep">│</span>
        <span>Users <b>{USERS.TotalUsers}</b> · licensed <b>{USERS.Licensed}</b></span>
        <span className="sep">│</span>
        <span>Run <b>{runAt && !isNaN(runAt) ? runAt.toLocaleString() : 'Unknown'}</b></span>
      </div>
      <div className="overview-meta">
        <span>› {ranLabel}</span>
        <span>› {fmt(totalChecks)} data points inventoried</span>
        <span>› {FINDINGS.length} controls evaluated</span>
        {INDICATORS.length > 0 && <span>› {INDICATORS.length} compromise checks</span>}
        <span>› {FRAMEWORKS.length} frameworks mapped</span>
      </div>
    </section>
  );
}

// ======================== Compromise indicators section ========================
// Results of the opt-in Compromise section (IOC-* checks). These answer "are
// there signs this tenant is already compromised?", which is a different
// question from posture, so they live in D.indicators and never feed a score.
// The collector stores its event list as a JSON string in Evidence; after the
// CSV round trip and Build-ReportData it arrives JSON-encoded once or twice.
function parseIndicatorEvidence(f) {
  let value = f && f.evidence ? f.evidence.raw : null;
  for (let i = 0; i < 2 && typeof value === 'string'; i++) {
    try { value = JSON.parse(value); } catch (e) { return null; }
  }
  return value && typeof value === 'object' ? value : null;
}

const INDICATOR_EVENT_COLUMNS = [
  ['Time', 'Time (UTC)'], ['Actor', 'Account / actor'], ['Target', 'Target'], ['Detail', 'What was found'], ['IpAddress', 'IP address'],
];

function IndicatorEvents({ evidence }) {
  const events = evidence && Array.isArray(evidence.events) ? evidence.events : [];
  if (!events.length) return null;
  const columns = INDICATOR_EVENT_COLUMNS.filter(([key]) => events.some(e => e && e[key]));
  return (
    <div className="indicator-events">
      <table className="evidence-table indicator-events-table">
        <thead><tr>{columns.map(([key, label]) => <th key={key}>{label}</th>)}</tr></thead>
        <tbody>
          {events.map((e, i) => (
            <tr key={i}>{columns.map(([key]) => <td key={key}>{e && e[key] ? String(e[key]) : ''}</td>)}</tr>
          ))}
        </tbody>
      </table>
      {evidence.total > events.length &&
        <div className="indicator-note">Showing {events.length} of {evidence.total}. The full list is in the collector CSV in the assessment folder.</div>}
    </div>
  );
}

function IndicatorBlock() {
  const { open, headProps } = useCollapsibleSection();
  const [expanded, setExpanded] = useState(() => {
    // Open anything that needs attention; leave clean results collapsed.
    const initial = {};
    INDICATORS.forEach((f, i) => { if (f.status !== 'Pass') initial[i] = true; });
    return initial;
  });
  if (!INDICATORS.length) return null;
  const found = INDICATORS.filter(f => f.status === 'Fail' || f.status === 'Warning').length;
  const clean = INDICATORS.filter(f => f.status === 'Pass').length;
  const notEvaluated = INDICATORS.length - found - clean;
  const toggle = i => setExpanded(prev => ({ ...prev, [i]: !prev[i] }));
  return (
    <section className="block" id="compromise-indicators">
      <div {...headProps}>
        <span className="eyebrow">Hunt · Compromise indicators</span>
        <h2>Signs of compromise</h2>
        <span className="section-chevron" aria-hidden="true">{open ? '▾' : '▸'}</span>
        <div className="hr"/>
      </div>
      {open && <><div className="card" style={{marginBottom:12, display:'flex', gap:24, alignItems:'center', flexWrap:'wrap'}}>
        <div style={{flex:1, minWidth:240, fontSize:13, color:'var(--text-soft)', lineHeight:1.55}}>
          These checks look for artefacts an intruder leaves behind: mail rules that forward or hide messages, new application credentials, permission grants and privileged role changes.
          They are not part of the posture score. <b>A clean result covers only what each check examined; it is not proof that the tenant is uncompromised.</b> Anything marked not evaluated could not be examined completely and supports no conclusion.
        </div>
        <div style={{display:'flex', gap:18, fontVariantNumeric:'tabular-nums'}}>
          <div><div style={{fontSize:12,color:'var(--muted)'}}>Indicators found</div><div style={{fontWeight:700, color: found ? 'var(--danger-text)' : 'var(--text)'}}>{found}</div></div>
          <div><div style={{fontSize:12,color:'var(--muted)'}}>Clean</div><div style={{fontWeight:700, color:'var(--success-text)'}}>{clean}</div></div>
          <div><div style={{fontSize:12,color:'var(--muted)'}}>Not evaluated</div><div style={{fontWeight:700, color: notEvaluated ? 'var(--warn-text)' : 'var(--text)'}}>{notEvaluated}</div></div>
        </div>
      </div>
      <div className="findings ce-findings">
        <div className="findings-head">
          <div>Status</div><div>Indicator</div><div>Check ID</div><div>Severity</div><div/>
        </div>
        {INDICATORS.map((f, i) => {
          const evidence = parseIndicatorEvidence(f);
          const isOpen = !!expanded[i];
          const limitations = f.evidence && f.evidence.limitations;
          return (
            <React.Fragment key={i}>
              <div className={'finding-row' + (isOpen ? ' open' : '')} role="button" tabIndex={0} aria-expanded={isOpen}
                   onClick={() => toggle(i)}
                   onKeyDown={e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); toggle(i); } }}>
                <div><span className={'status-badge '+STATUS_COLORS[f.status]} title={STATUS_TIP[f.status]}><span className="dot"/>{statusLabel(f.status)}</span></div>
                <div className="finding-title"><div className="t">{f.setting}</div><div className="sub">{f.current}</div></div>
                <div className="check-id">{f.checkId}</div>
                <div><span className={'sev-badge '+f.severity}><span className="bar"><i/><i/><i/><i/></span><span>{SEV_LABEL[f.severity]}</span></span></div>
                <div className="caret" aria-hidden="true">›</div>
              </div>
              {isOpen && (
                <div className="finding-detail indicator-detail">
                  <IndicatorEvents evidence={evidence}/>
                  {f.status !== 'Pass' && f.remediation &&
                    <div className="indicator-field"><div className="indicator-label">What to do</div><div>{f.remediation}</div></div>}
                  {limitations &&
                    <div className="indicator-field"><div className="indicator-label">Limits of this check</div><div>{limitations}</div></div>}
                  {f.evidence && f.evidence.evidenceSource &&
                    <div className="indicator-note">Source: {f.evidence.evidenceSource}{f.evidence.evidenceTimestamp ? ' · collected ' + f.evidence.evidenceTimestamp : ''}</div>}
                </div>
              )}
            </React.Fragment>
          );
        })}
      </div></>}
    </section>
  );
}
