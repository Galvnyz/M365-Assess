// ======================== Domain rollup ========================
// Keep older embedded report data usable when the per-status counts are absent.
function domainNotAssessed(d) {
  const count = Math.max(0, d.total - d.pass - d.warn - d.fail - d.review - d.info);
  const statuses = [
    ['skipped', 'skipped'], ['unknown', 'could not be collected'],
    ['notApplicable', 'not applicable'], ['notLicensed', 'not licensed'],
  ];
  const complete = statuses.every(([key]) => Number.isInteger(d[key]) && d[key] >= 0)
    && statuses.reduce((sum, [key]) => sum + d[key], 0) === count;
  const detail = complete && count > 0
    ? statuses.filter(([key]) => d[key] > 0).map(([key, label]) => `${d[key]} ${label}`).join(', ')
    : '';
  return { count, tip: detail ? `${detail}. Never counted in any score.` : NOT_ASSESSED_TIP };
}

function DomainRollup({ onJump }) {
  const [open, setOpen] = useState(true);

  function toggleOpen(e) {
    e.stopPropagation();
    setOpen(o => !o);
  }

  return (
    <section className="block" id="identity">
      <div className="section-head" style={{cursor:'pointer'}} onClick={toggleOpen}>
        <span className="eyebrow">02 · Domains</span>
        <h2>Security posture by domain <span className="section-chevron" aria-hidden="true">{open ? '\u25be' : '\u25b8'}</span></h2>
        <div className="hr"/>
      </div>
      {open && (
        <>
          <p className="section-sub">One card per Microsoft 365 service area.</p>
          <div className="domain-grid">
            {DOMAIN_ORDER.map(name => {
              const d = DOMAIN_STATS[name];
              if (!d) return null;
              // #802: strict denominator -- removed previous (pass + info*0.5) / total
              // weighting in favor of the doc's Pass / (Pass + Fail + Warning).
              const denom = d.pass + d.fail + d.warn;
              const score = denom > 0 ? Math.round((d.pass / denom) * 100) : 0;
              const notAssessed = domainNotAssessed(d);
              return (
                <div key={name} className="domain-card" onClick={()=>onJump(name)}>
                  <div className="dc-head">
                    <div className="dc-name">{name}</div>
                    <div className="dc-score">{score}%</div>
                  </div>
                  <div className="dc-bar">
                    {d.pass>0 && <i className="pass-seg" style={{flex: d.pass}}/>}
                    {d.warn>0 && <i className="warn-seg" style={{flex: d.warn}}/>}
                    {d.fail>0 && <i className="fail-seg" style={{flex: d.fail}}/>}
                    {d.review>0 && <i className="review-seg" style={{flex: d.review}}/>}
                    {d.info>0 && <i className="info-seg" style={{flex: d.info}}/>}
                    {notAssessed.count > 0 && <i className="skipped-seg" style={{flex: notAssessed.count}} title={notAssessed.tip}/>}
                  </div>
                  <div className="dc-meta">
                    <span className="dc-pass"><b>{d.pass}</b> pass</span>
                    <span className="dc-warn"><b>{d.warn}</b> warn</span>
                    <span className="dc-fail"><b>{d.fail}</b> fail</span>
                    {d.review>0 && <span className="dc-review"><b>{d.review}</b> review</span>}
                    {notAssessed.count > 0 && <span className="dc-skipped" title={notAssessed.tip}><b>{notAssessed.count}</b> not assessed</span>}
                  </div>
                </div>
              );
            })}
          </div>
          {FINDINGS.some(f => f.domain === 'Intune') && (
            <div id="identity-intune">
              <IntuneCategoryGrid />
            </div>
          )}
          {D.mailboxSummary && (
            <div id="identity-mailbox">
              <MailboxSummaryPanel />
            </div>
          )}
          {FINDINGS.some(f => f.domain === 'SharePoint & OneDrive') && (
            <div id="identity-sharepoint">
              <SharePointSummaryPanel />
            </div>
          )}
          {D.adHybrid && (
            <div id="identity-ad">
              <AdHybridPanel />
            </div>
          )}
          {(D.dns || []).length > 0 && (
            <div id="identity-email">
              <DnsAuthPanel />
            </div>
          )}
        </>
      )}
    </section>
  );
}

// Token semantics shared by the findings filter and the framework-panel chart:
// 'E3' matches profiles starting with E3; 'E5only' matches CIS profiles with E5 but no E3
// variant; bare 'L1'/'L2'/'L3' substring-match handles bare CMMC values and CIS suffixes alike.
// Issue #844: level/profile chip counts and filters use the registry's
// per-check designations EXACTLY as authored. We do NOT synthesize
// inheritance (e.g., "L2 must include L1") in code — that assumption is
// wrong in practice: CMMC L2 isn't always a strict superset of L1; CIS
// Profile Level 2 sometimes replaces L1 controls with stricter alternatives;
// NIST 800-53 Mod and High baselines select different control sets, not
// just additions. If a check should appear at multiple levels, the
// REGISTRY must tag it with each — code does not infer inheritance.
//
// 'E5only' is the one designed-exclusive case: checks that DON'T carry
// any 'E3-' prefixed profile (i.e., they require E5). All others match
// the literal token via substring. See docs/LEVELS.md.
const matchProfileToken = (profilesArr, token) => {
  if (token === 'E5only') return profilesArr.length > 0 && !profilesArr.some(p => p.startsWith('E3'));
  if (token === 'E3')      return profilesArr.some(p => p.startsWith('E3'));
  return profilesArr.some(p => p.includes(token));
};

// Issue #751 / #845: extraction strategies that derive a "group key" (section
// number, family code, function letter, service prefix, etc.) from a framework's
// native controlId. Each framework's JSON file declares its `groupBy` strategy
// + `groups` map (key → display name); the strategies are enumerated here.
const GROUP_EXTRACTORS = {
  // CIS M365 v6, CIS Controls v8, PCI DSS v4: leading numeric section (e.g. '5.2.2.5' → '5')
  'section-prefix': (cid) => {
    const m = String(cid).match(/^(\d+)/);
    return m ? m[1] : null;
  },
  // CMMC, NIST 800-53, FedRAMP: letter family before first non-letter (e.g. 'AC.L2-3.1.1' → 'AC', 'AC-1' → 'AC')
  'family-letter-prefix': (cid) => {
    const m = String(cid).match(/^([A-Z]{2,3})/);
    return m ? m[1] : null;
  },
  // NIST CSF: function letters before the first dot (e.g. 'ID.AM-1' → 'ID', 'PR.AC-1' → 'PR')
  'dot-prefix': (cid) => {
    const m = String(cid).match(/^([A-Z]+)\./);
    return m ? m[1] : null;
  },
  // ISO 27001:2022: 'A.5.1.1' → 'A.5'; ISO 27001:2013 also uses A.X.Y form
  'iso-clause-prefix': (cid) => {
    const m = String(cid).match(/^(A\.\d+)/);
    return m ? m[1] : null;
  },
  // HIPAA Security Rule: '164.308(a)(1)(ii)(A)' → '308'
  'hipaa-section': (cid) => {
    const m = String(cid).match(/^164\.(\d+)/);
    return m ? m[1] : null;
  },
  // SOC 2 Trust Services Criteria: 'CC1.1' → 'CC', 'PI1.2-POF1' → 'PI', 'A1.2' → 'A'
  // PI must be tested before P (longest-match). C is single-letter and ambiguous
  // with CC prefix; check CC first then C.
  'soc2-tsc-prefix': (cid) => {
    const s = String(cid);
    if (s.startsWith('CC')) return 'CC';
    if (s.startsWith('PI')) return 'PI';
    const m = s.match(/^([ACP])\d/);
    return m ? m[1] : null;
  },
  // Essential Eight: 'ML1-P3' → '3' (group by practice number, not maturity level)
  'essential-eight-practice': (cid) => {
    const m = String(cid).match(/-P(\d+)/);
    return m ? m[1] : null;
  },
  // CISA SCUBA: 'MS.AAD.1.1v1' → 'MS.AAD'
  'scuba-service': (cid) => {
    const m = String(cid).match(/^(MS\.[A-Z]+)/);
    return m ? m[1] : null;
  },
  // NIS2, GDPR: 'Article 21.2(b)' → '21'
  'article-prefix': (cid) => {
    const m = String(cid).match(/^Article\s+(\d+)/);
    return m ? m[1] : null;
  },
  // NIST 800-171 Rev 2: '3.1.2' → '3.1' (family); 'NFO …' → 'NFO'
  // DISA STIG and other frameworks with opaque IDs: the framework JSON maps each
  // controlId to its group (e.g. 'V-270233' → 'CAT I') in controlGroups.
  'control-lookup': (cid, meta) => {
    const map = (meta && meta.controlGroups) || {};
    return map[String(cid)] || null;
  },
  'nist-800-171-family': (cid) => {
    const s = String(cid);
    if (s.toUpperCase().startsWith('NFO')) return 'NFO';
    const m = s.match(/^(\d+\.\d+)\./);
    return m ? m[1] : null;
  },
};

// Default: most groups sort alphanumerically; numeric-only keys sort numerically.
function compareGroupKeys(a, b) {
  const na = parseFloat(a);
  const nb = parseFloat(b);
  if (!isNaN(na) && !isNaN(nb)) return na - nb;
  return String(a).localeCompare(String(b));
}
