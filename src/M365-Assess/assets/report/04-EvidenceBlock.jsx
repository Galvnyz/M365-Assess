// D1 #785 -- structured evidence schema renderer.
// Accepts either the new object shape ({ observedValue, expectedValue, ..., raw }) or
// the legacy JSON-string shape (pre-v2.9 reports). Renders a structured table for
// typed fields and a collapsible <pre> for the legacy raw blob when present.
function EvidenceBlock({ evidence }) {
  if (!evidence) return null;
  // Defensive: legacy reports stored evidence as a JSON string. Try to parse.
  let ev = evidence;
  if (typeof ev === 'string') {
    try { ev = { raw: ev }; } catch { return null; }
  }
  const fields = [
    ['observedValue',      'Observed value'],
    ['expectedValue',      'Expected value'],
    ['evidenceSource',     'Source'],
    ['evidenceTimestamp',  'Collected at (UTC)'],
    ['collectionMethod',   'Collection method'],
    ['permissionRequired', 'Permission used'],
    ['confidence',         'Confidence'],
    ['limitations',        'Limitations'],
  ];
  const rows = fields.filter(([k]) => ev[k] !== undefined && ev[k] !== null && ev[k] !== '');
  let rawPretty = null;
  if (ev.raw) {
    try { rawPretty = JSON.stringify(JSON.parse(ev.raw), null, 2); }
    catch { rawPretty = String(ev.raw); }
  }
  if (rows.length === 0 && !rawPretty) return null;
  return (
    <details className="finding-evidence">
      <summary>Evidence</summary>
      {rows.length > 0 && (
        <table className="evidence-table">
          <tbody>
            {rows.map(([k, label]) => (
              <tr key={k}>
                <th>{label}</th>
                <td>{k === 'confidence' ? `${Math.round(ev[k] * 100)}%` : String(ev[k])}</td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
      {rawPretty && (
        <details className="finding-evidence-raw">
          <summary>Raw evidence</summary>
          <pre>{rawPretty}</pre>
        </details>
      )}
    </details>
  );
}

function renderRemediation(text) {
  if (!text) return <span style={{color:'var(--muted)'}}>No remediation guidance provided.</span>;
  // Split into ordered blocks: portal-text segments and Run: PowerShell commands.
  // Each block renders on its own line so a consultant can scan by action type.
  const parts = text.split(/(Run:[^.]*\.)/);
  const blocks = [];
  let portalBuf = '';
  parts.forEach(p => {
    if (!p) return;
    if (p.startsWith('Run:')) {
      const trimmed = portalBuf.trim();
      if (trimmed) blocks.push({ type: 'portal', text: trimmed });
      portalBuf = '';
      const cmd = p.replace(/^Run:\s*/, '').replace(/\.$/, '');
      blocks.push({ type: 'ps', cmd });
    } else {
      portalBuf += p;
    }
  });
  const tail = portalBuf.trim();
  if (tail) blocks.push({ type: 'portal', text: tail });
  if (blocks.length === 0) return <span style={{color:'var(--muted)'}}>No remediation guidance provided.</span>;
  return (
    <div className="remediation-blocks">
      {blocks.map((b, i) => b.type === 'ps'
        ? <div key={i} className="remediation-block remediation-ps">
            <span className="remediation-label">PowerShell</span>
            <pre><code>{b.cmd}</code></pre>
          </div>
        : <div key={i} className="remediation-block remediation-portal">
            <span className="remediation-label">Portal</span>
            <p>{b.text}</p>
          </div>
      )}
    </div>
  );
}

// Issue #674 (partial cherry-pick from PR #853): map a finding's status to a
// CSS-class tier so the Current value card's left-border color reflects
// pass/fail/warn/etc. — was always red, which incorrectly visually flagged
// passing values as failing.
function statusTier(status) {
  if (status === 'Pass') return 'pass';
  if (status === 'Fail') return 'fail';
  if (status === 'Warning') return 'warn';
  if (status === 'Review') return 'review';
  if (status === 'Info') return 'info';
  return 'neutral';
}

// =====================================================================
// Issue #863 Phase 2 — Finding-detail Direction D shell components
// =====================================================================
// State strip (Row 1), Risk narrative (Row 2), Provenance footer.
// Phase 2 ships the structural shell; later phases add typed observed/
// expected (Phase 3), side rail (Phase 4), owner/ticket assignment
// (Phase 5). Empty / null-data fields render as muted placeholders so
// the shell degrades gracefully — see docs/design/finding-detail/.

// Phase 2 sequence column: matches the XLSX matrix's "Sequence" terminology
// from #840. Pass-status findings show "Done" (consistent with the matrix's
// green Done cell). Findings without a lane AND not Pass render as muted
// plain text — no pill — since the chip-style rendering reads as
// "actionable item with a state" which is wrong for non-remediable rows.
const LANE_LABELS = { now: 'Do Now', soon: 'Do Next', later: 'Later' };
const LANE_CSS    = { now: 'now', soon: 'next', later: 'later' };

function FindingStateStrip({ f }) {
  const isPass = f.status === 'Pass';
  // Sequence cell content + chip-vs-text decision:
  //  - lane present (now/soon/later) → coloured pill
  //  - status === Pass               → "Done" success pill
  //  - everything else               → muted plain text (no pill)
  let sequenceNode;
  if (f.lane && LANE_LABELS[f.lane]) {
    sequenceNode = <span className={'fdc-pill ' + LANE_CSS[f.lane]}>{LANE_LABELS[f.lane]}</span>;
  } else if (isPass) {
    sequenceNode = <span className="fdc-pill done">Done</span>;
  } else {
    sequenceNode = <span className="val muted">—</span>;
  }
  const effort = f.effort ? f.effort[0].toUpperCase() + f.effort.slice(1) : '—';

  // Phase 2 affected count: derive from evidence.observedValue if it has a
  // numeric prefix (e.g. "3 admins without MFA"), otherwise fall back to a
  // muted dash. Real per-collector affectedObjects field arrives in Phase 3.
  let affectedText = null;
  let affectedClass = '';
  const observed = f.evidence?.observedValue || f.current || '';
  const numMatch = String(observed).match(/^(\d+)\s+([a-z][\w\s\-]*?)(?:[.,;]|$)/i);
  if (numMatch) {
    affectedText = numMatch[1] + ' ' + numMatch[2].trim();
    affectedClass = f.severity === 'critical' ? 'danger' : (f.severity === 'high' ? 'warn' : '');
  }

  return (
    <div className="fdd-strip">
      <div className="fdd-strip-cell">
        <span className="label">Sequence</span>
        {sequenceNode}
      </div>
      <div className="fdd-strip-cell">
        <span className="label">Effort</span>
        <span className={'val' + (f.effort ? '' : ' muted')}>{effort}</span>
      </div>
      <div className="fdd-strip-cell">
        <span className="label">Affected</span>
        {affectedText
          ? <span className={'val ' + affectedClass}>{affectedText}</span>
          : <span className="val muted">—</span>}
      </div>
      <div className="fdd-strip-cell">
        <span className="label">Owner</span>
        <span className="val muted">Unassigned</span>
      </div>
      <div className="fdd-strip-cell">
        <span className="label">Ticket</span>
        <span className="val muted">—</span>
      </div>
    </div>
  );
}

function FindingRiskNarrative({ f }) {
  // Phase 2: use existing whyItMatters() output as the Risk paragraph.
  // The "Why it matters" subsection is intentionally empty until per-check
  // narrative authoring lands (Option C from the v2.11.0 plan).
  const risk = whyItMatters(f);
  const { shown: mitre, total: mitreTotal } = mitreTechniques(f);
  return (
    <div className="fdd-risk">
      <div className="fdd-risk-icon" aria-hidden="true">!</div>
      <div className="fdd-risk-body">
        <div className="fdd-risk-section">
          <div className="fdd-risk-head danger">Risk</div>
          <p>{risk}</p>
        </div>
      </div>
      {mitreTotal > 0 && (
        <div className="fdd-risk-meta">
          <span className="fdd-risk-meta-label">MITRE ATT&amp;CK</span>
          <div className="fdd-mitre">
            {mitre.length > 0
              ? mitre.map(m => <code key={m} title={m}>{m}</code>)
              : <span className="fdd-mitre-more" title="Full list under the MITRE ATT&amp;CK framework mapping">{mitreTotal} techniques</span>}
          </div>
        </div>
      )}
    </div>
  );
}

// #1052: MITRE ATT&CK techniques come from the finding's framework mapping
// (fwMeta['mitre-attack'].controlId, semicolon-separated). Some checks map
// hundreds of sub-techniques, so list parent techniques only, and only when
// there are few enough to be specific; a broad mapping shows its count.
const MITRE_SHOWN_MAX = 8;
function mitreTechniques(f) {
  const raw = f?.fwMeta?.['mitre-attack']?.controlId;
  if (!raw) return { shown: [], total: 0 };
  const parents = [...new Set(String(raw).split(/[;,]/)
    .map(s => s.trim().split('.')[0])
    .filter(s => /^T\d{4}$/.test(s)))];
  return { shown: parents.length <= MITRE_SHOWN_MAX ? parents : [], total: parents.length };
}

// Direction D collapsible provenance footer. Reuses the evidence schema
// from D1 #785; visually re-frames the existing EvidenceBlock as a footer
// at the bottom of the expanded row with an inline summary of the most
// useful provenance keys.
function FindingProvenanceFooter({ evidence }) {
  if (!evidence) return null;
  let ev = evidence;
  if (typeof ev === 'string') {
    try { ev = { raw: ev }; } catch { return null; }
  }
  const fields = [
    ['evidenceSource',     'Source'],
    ['evidenceTimestamp',  'Collected'],
    ['collectionMethod',   'Method'],
    ['permissionRequired', 'Permission'],
    ['confidence',         'Confidence'],
    ['observedValue',      'Observed'],
    ['expectedValue',      'Expected'],
    ['limitations',        'Limitations'],
  ];
  const present = fields.filter(([k]) => ev[k] !== undefined && ev[k] !== null && ev[k] !== '');
  let rawPretty = null;
  if (ev.raw) {
    try { rawPretty = JSON.stringify(JSON.parse(ev.raw), null, 2); }
    catch { rawPretty = String(ev.raw); }
  }
  if (present.length === 0 && !rawPretty) return null;

  // Inline summary pulls 2-3 most-useful keys (source + collected + confidence).
  const summaryKeys = ['evidenceSource', 'evidenceTimestamp', 'confidence'];
  const summaryEntries = summaryKeys
    .map(k => [k, ev[k]])
    .filter(([, v]) => v !== undefined && v !== null && v !== '');

  return (
    <details className="fdd-prov">
      <summary>
        <span className="prov-summary">
          <span className="prov-key">Provenance</span>
          {summaryEntries.length === 0 && <span className="prov-sep">·</span>}
          {summaryEntries.map(([k, v], i) => (
            <React.Fragment key={k}>
              {i > 0 && <span className="prov-sep">·</span>}
              <code>{k === 'confidence' ? `${Math.round(v * 100)}%` : String(v)}</code>
            </React.Fragment>
          ))}
        </span>
        <span className="prov-toggle">View details</span>
      </summary>
      <div className="fdd-prov-body">
        {ev.limitations && (
          <p className="fdd-limit"><b>Limitations:</b> {ev.limitations}</p>
        )}
        {present.length > 0 && (
          <div className="fdd-prov-meta">
            {present.filter(([k]) => k !== 'limitations').map(([k, label]) => (
              <div key={k}>
                <span className="k">{label}</span>
                <span className="v">{k === 'confidence' ? `${Math.round(ev[k] * 100)}%` : String(ev[k])}</span>
              </div>
            ))}
          </div>
        )}
        {rawPretty && (
          <details className="finding-evidence-raw" style={{marginTop: 10}}>
            <summary>Raw evidence</summary>
            <pre>{rawPretty}</pre>
          </details>
        )}
      </div>
    </details>
  );
}

// Issue #901: per-finding Copy button. Emits a markdown summary that's
// paste-friendly into ticketing systems / Slack / email when triaging.
// Visual feedback: button text flips to "Copied ✓" for 2 seconds after
// successful clipboard write.
function FindingCopyButton({ f }) {
  const [copied, setCopied] = React.useState(false);
  const onClick = (e) => {
    e.stopPropagation();
    const sev = f.severity ? f.severity[0].toUpperCase() + f.severity.slice(1) : '—';
    const seq = f.lane ? (LANE_LABELS[f.lane] || f.lane)
              : (f.status === 'Pass' ? 'Done' : '—');
    const fwLines = (f.frameworks || []).map(fw => {
      const meta = f.fwMeta?.[fw];
      const cid = meta?.controlId ? ` ${meta.controlId}` : '';
      return `${fw}${cid}`;
    }).join(' · ');
    const refUrl = f.references?.[0]?.url ? `\nReference: ${f.references[0].url}` : '';
    const md = [
      `**[${f.status}]** ${f.setting} (${f.checkId})`,
      `${f.domain || '—'} · ${sev} · ${seq}`,
      fwLines ? `Frameworks: ${fwLines}` : null,
      '',
      `Risk: ${whyItMatters(f)}`,
      '',
      `Current: ${f.current || '—'}`,
      `Recommended: ${f.recommended || '—'}`,
      '',
      `Remediation: ${f.remediation || '—'}` + refUrl,
    ].filter(x => x !== null).join('\n');
    const writeFn = navigator.clipboard?.writeText
      ? navigator.clipboard.writeText.bind(navigator.clipboard)
      : (text) => {
          // Fallback for older browsers: temporary textarea + execCommand
          const ta = document.createElement('textarea');
          ta.value = text; ta.style.position = 'fixed'; ta.style.opacity = '0';
          document.body.appendChild(ta); ta.select();
          try { document.execCommand('copy'); } finally { document.body.removeChild(ta); }
          return Promise.resolve();
        };
    writeFn(md).then(() => {
      setCopied(true);
      setTimeout(() => setCopied(false), 2000);
    });
  };
  return (
    <button className="fdd-copy-btn" onClick={onClick}
            title={copied ? 'Copied to clipboard' : 'Copy finding as markdown'}>
      {copied ? '✓ Copied' : '⧉ Copy'}
    </button>
  );
}
