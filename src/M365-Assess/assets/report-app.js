/* global React, ReactDOM */
const {
  useState,
  useEffect,
  useMemo,
  useRef,
  useCallback
} = React;

// --------------------- Data shape from bundle.js ---------------------
const D = window.REPORT_DATA;
// -CompactReport (and -QuickScan by default): a lean, findings-focused report.
const COMPACT = D.compactReport === true;
const QUICK_SCAN = D.quickScan === true;
const TENANT = D.tenant[0] || {};
const FILTER_KEY = 'm365-filters-' + (TENANT.TenantId || 'default');
const USERS = D.users[0] || {};
const SCORE = D.score[0] || {};
const MFA_STATS = D.mfaStats;
const FINDINGS = D.findings;
// Compromise indicators (IOC-*) are hunt results from the opt-in Compromise
// section. They are deliberately NOT part of FINDINGS, so no score, rollup,
// filter or roadmap counts them. Older report data has no such key.
const INDICATORS = D.indicators || [];
const DOMAIN_STATS = D.domainStats;
const LS = key => `${key}-${TENANT.TenantId || 'anon'}`;
const RO = window.REPORT_OVERRIDES || null;
function finalizeReport({
  hiddenFindings,
  hiddenElements,
  roadmapOverrides
}) {
  const overridesEl = document.getElementById('report-overrides');
  if (!overridesEl) {
    alert('This report is missing the overrides injection point. Regenerate it with the latest template.');
    return;
  }
  const overrides = {
    hiddenFindings: [...(hiddenFindings || [])],
    hiddenElements: [...(hiddenElements || [])],
    roadmapOverrides: roadmapOverrides || {}
  };
  const clone = document.documentElement.cloneNode(true);
  clone.querySelector('#report-overrides').textContent = `window.REPORT_OVERRIDES = ${JSON.stringify(overrides).replace(/</g, '\\u003c')};`;
  const dataScript = [...clone.querySelectorAll('script')].find(x => x.textContent.trim().startsWith('window.REPORT_DATA ='));
  if (dataScript) dataScript.textContent = `window.REPORT_DATA = ${JSON.stringify({
    ...D,
    assessmentDecisions: assessmentDecisionDocument
  }).replace(/</g, '\\u003c')};`;
  clone.querySelector('#root').replaceChildren();
  const blob = new Blob(['<!DOCTYPE html>\n' + clone.outerHTML], {
    type: 'text/html'
  });
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = (TENANT.OrgDisplayName || 'Assessment').replace(/[^a-z0-9 ]/gi, '').trim().replace(/\s+/g, '-') + '-M365-Report.html';
  a.click();
  URL.revokeObjectURL(url);
}

// Issue #712: edit-mode generic hide capability for any card or section.
// Context lets HideableBlock read editMode + hiddenElements without prop
// drilling through every parent component (App > Posture > KPI cards, etc.).
const EditModeContext = React.createContext({
  editMode: false,
  hiddenElements: new Set(),
  toggleHideElement: () => {}
});

// HideableBlock wraps any element to make it hideable in edit mode.
//  - In production view (editMode=false) and the key is hidden → renders nothing
//  - In production view and not hidden → renders children with a transparent wrapper (display:contents)
//  - In edit mode → renders a positioning wrapper with a ✕ overlay (or ↩ Restore when hidden)
function HideableBlock({
  hideKey,
  children,
  label
}) {
  const {
    editMode,
    hiddenElements,
    toggleHideElement
  } = React.useContext(EditModeContext);
  const isHidden = hiddenElements?.has(hideKey);
  if (!editMode && isHidden) return null;
  if (!editMode) return /*#__PURE__*/React.createElement(React.Fragment, null, children);
  return /*#__PURE__*/React.createElement("div", {
    className: 'hideable-block' + (isHidden ? ' hideable-block-hidden' : ''),
    "data-hide-key": hideKey
  }, children, /*#__PURE__*/React.createElement("button", {
    className: 'hideable-btn' + (isHidden ? ' restore' : ''),
    title: isHidden ? `Restore ${label || 'this section'}` : `Hide ${label || 'this section'}`,
    onClick: e => {
      e.stopPropagation();
      toggleHideElement(hideKey);
    }
  }, isHidden ? '↩' : '✕'));
}

// Issue #715: roadmap lane counts now read from t.lane (precomputed by
// Get-RemediationLane.ps1 in the data bridge) so sidebar nav, Roadmap, and
// XLSX export all agree on bucketing without parallel JS rules.
// Statuses that should NOT become remediation tasks. See docs/CHECK-STATUS-MODEL.md
//   Pass / Info       — no remediation needed
//   Skipped           — user intentionally didn't run this check
//   Unknown           — data couldn't be collected; remediation is "fix permissions", not the check itself
//   NotApplicable     — service not in use in this tenant
//   NotLicensed       — surfaced separately as "Requires Licensing", not as a Now/Next/Later task
const NON_REMEDIATION_STATUSES = new Set(['Pass', 'Info', 'Skipped', 'Unknown', 'NotApplicable', 'NotLicensed']);
const _RM = FINDINGS.filter(f => !NON_REMEDIATION_STATUSES.has(f.status));
const ROADMAP_COUNTS = {
  now: _RM.filter(t => t.lane === 'now').length,
  soon: _RM.filter(t => t.lane === 'soon').length,
  later: _RM.filter(t => t.lane === 'later' || !t.lane).length
};
const FRAMEWORKS = D.frameworks && D.frameworks.length ? D.frameworks : [{
  id: 'cis-m365-v7',
  full: 'CIS Microsoft 365 v7.0.0'
}, {
  id: 'cis-m365-v6',
  full: 'CIS Microsoft 365 v6.0.1'
}, {
  id: 'nist-800-53',
  full: 'NIST SP 800-53 Rev 5'
}, {
  id: 'cmmc',
  full: 'CMMC 2.0'
}, {
  id: 'cisa-scuba',
  full: 'CISA SCuBA'
}, {
  id: 'iso-27001',
  full: 'ISO 27001:2022'
}, {
  id: 'cis-controls-v8',
  full: 'CIS Controls v8.1'
}, {
  id: 'essential-eight',
  full: 'ASD Essential Eight'
}, {
  id: 'fedramp',
  full: 'FedRAMP Rev 5'
}, {
  id: 'hipaa',
  full: 'HIPAA'
}, {
  id: 'mitre-attack',
  full: 'MITRE ATT&CK'
}, {
  id: 'nist-csf',
  full: 'NIST CSF 2.0'
}, {
  id: 'pci-dss',
  full: 'PCI DSS v4.0.1'
}, {
  id: 'soc2',
  full: 'SOC 2 Trust Services Criteria'
}, {
  id: 'stig',
  full: 'DISA STIG'
}];

// #963: headline framework id(s) for the Executive Briefing. Honors the
// -HeadlineFramework run-time parameter when present, else the newest CIS M365
// benchmark in the data (v7.0.0, then v6.0.1; #1096). Always filtered to
// frameworks that exist in this report's data so a stale id can never blank
// the verdict card.
const HEADLINE_FWS = (() => {
  const ids = [].concat(D.headlineFrameworks || []).filter(id => FRAMEWORKS.some(fw => fw.id === id));
  if (ids.length > 0) return ids;
  const cis = ['cis-m365-v7', 'cis-m365-v6'].find(id => FRAMEWORKS.some(fw => fw.id === id));
  return cis ? [cis] : [FRAMEWORKS[0].id];
})();
const FW_BLURB = {
  'cis-m365-v7': {
    desc: 'Prescriptive configuration recommendations for Microsoft 365 services, organized into L1/L2 profiles and E3/E5 licensing tiers. Version 7.0.0, the current release from the Center for Internet Security.',
    url: 'https://www.cisecurity.org/benchmark/microsoft_365'
  },
  'cis-m365-v6': {
    desc: 'Prescriptive configuration recommendations for Microsoft 365 services, organized into L1/L2 profiles and E3/E5 licensing tiers. Version 6.0.1, superseded by v7.0.0. Maintained by the Center for Internet Security.',
    url: 'https://www.cisecurity.org/benchmark/microsoft_365'
  },
  'cis-controls-v8': {
    desc: 'Prioritized set of 18 critical security controls defending against the most pervasive attacks, organized into three Implementation Groups (IG1–IG3) by organizational maturity.',
    url: 'https://www.cisecurity.org/controls'
  },
  'cisa-scuba': {
    desc: 'Federal cloud security baselines from CISA covering M365 configurations. Required for US federal agencies and widely adopted by state/local government.',
    url: 'https://www.cisa.gov/resources-tools/services/secure-cloud-business-applications-scuba-project'
  },
  'cmmc': {
    desc: 'DoD supply chain cybersecurity standard with three maturity levels. Required for contractors handling Federal Contract Information (FCI) or Controlled Unclassified Information (CUI).',
    url: 'https://dodcio.defense.gov/CMMC/'
  },
  'essential-eight': {
    desc: 'Eight foundational mitigation strategies from the Australian Signals Directorate, rated across four maturity levels. Mandatory for Australian government agencies.',
    url: 'https://www.cyber.gov.au/resources-business-and-government/essential-cyber-security/essential-eight'
  },
  'fedramp': {
    desc: 'US government standardized authorization program for cloud services. FedRAMP Moderate covers the majority of federal workloads with 325 security controls.',
    url: 'https://www.fedramp.gov/'
  },
  'hipaa': {
    desc: 'US federal law establishing security and privacy standards for protected health information (PHI). Applies to covered entities and their business associates.',
    url: 'https://www.hhs.gov/hipaa/index.html'
  },
  'iso-27001': {
    desc: 'International standard for information security management systems (ISMS). Specifies requirements for establishing, maintaining, and continually improving an ISMS. Widely used for third-party certification.',
    url: 'https://www.iso.org/standard/27001'
  },
  'mitre-attack': {
    desc: 'Globally-accessible knowledge base of adversary tactics and techniques based on real-world threat intelligence. Used for threat modeling, detection engineering, and red team exercises.',
    url: 'https://attack.mitre.org/'
  },
  'nist-800-53': {
    desc: 'Comprehensive catalog of security and privacy controls for US federal information systems (FISMA). Widely adopted beyond government as a baseline security framework.',
    url: 'https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final'
  },
  'nist-csf': {
    desc: 'Voluntary framework for managing cybersecurity risk, organized around six core functions: Govern, Identify, Protect, Detect, Respond, Recover. Version 2.0 adds supply chain guidance.',
    url: 'https://www.nist.gov/cyberframework'
  },
  'pci-dss': {
    desc: 'Security requirements for organizations that store, process, or transmit cardholder data. v4.0.1 introduced customized implementation options and expanded multi-factor authentication requirements.',
    url: 'https://www.pcisecuritystandards.org/'
  },
  'soc2': {
    desc: 'AICPA attestation framework for service organizations covering five Trust Services Criteria: security, availability, processing integrity, confidentiality, and privacy.',
    url: 'https://www.aicpa-cima.com/resources/landing/system-and-organization-controls-soc-suite-of-services'
  },
  'stig': {
    desc: 'DISA Security Technical Implementation Guides provide prescriptive hardening requirements for information systems. The M365 STIG covers configurations required for DoD cloud deployments.',
    url: 'https://public.cyber.mil/stigs/'
  }
};
const DOMAIN_ORDER = ['Entra ID', 'Conditional Access', 'Enterprise Apps', 'Exchange Online', 'Intune', 'Defender', 'Purview / Compliance', 'SharePoint & OneDrive', 'Teams', 'Forms', 'Power BI', 'Power Platform', 'Active Directory', 'SOC 2', 'Value Opportunity', 'Other'];

// --------------------- SVG icons ---------------------
const Icon = {
  search: () => /*#__PURE__*/React.createElement("svg", {
    viewBox: "0 0 16 16",
    fill: "none",
    stroke: "currentColor",
    strokeWidth: "1.5"
  }, /*#__PURE__*/React.createElement("circle", {
    cx: "7",
    cy: "7",
    r: "5"
  }), /*#__PURE__*/React.createElement("path", {
    d: "M11 11l3 3"
  })),
  moon: () => /*#__PURE__*/React.createElement("svg", {
    viewBox: "0 0 16 16",
    fill: "currentColor"
  }, /*#__PURE__*/React.createElement("defs", null, /*#__PURE__*/React.createElement("mask", {
    id: "mm"
  }, /*#__PURE__*/React.createElement("rect", {
    width: "16",
    height: "16",
    fill: "white"
  }), /*#__PURE__*/React.createElement("circle", {
    cx: "10",
    cy: "5",
    r: "4.5",
    fill: "black"
  }))), /*#__PURE__*/React.createElement("circle", {
    cx: "7.5",
    cy: "8",
    r: "5.5",
    mask: "url(#mm)"
  }), /*#__PURE__*/React.createElement("circle", {
    cx: "12.5",
    cy: "3.5",
    r: "1",
    opacity: ".5"
  }), /*#__PURE__*/React.createElement("circle", {
    cx: "14",
    cy: "7",
    r: ".6",
    opacity: ".35"
  })),
  sun: () => /*#__PURE__*/React.createElement("svg", {
    viewBox: "0 0 16 16",
    fill: "currentColor"
  }, /*#__PURE__*/React.createElement("circle", {
    cx: "8",
    cy: "8",
    r: "3.2"
  }), /*#__PURE__*/React.createElement("g", {
    stroke: "currentColor",
    strokeWidth: "1.4",
    strokeLinecap: "round",
    fill: "none"
  }, /*#__PURE__*/React.createElement("path", {
    d: "M8 1.5v1.8M8 12.7v1.8M1.5 8h1.8M12.7 8h1.8M3.6 3.6l1.3 1.3M11.1 11.1l1.3 1.3M12.4 3.6l-1.3 1.3M4.9 11.1l-1.3 1.3"
  }))),
  print: () => /*#__PURE__*/React.createElement("svg", {
    viewBox: "0 0 16 16",
    fill: "none",
    stroke: "currentColor",
    strokeWidth: "1.5"
  }, /*#__PURE__*/React.createElement("path", {
    d: "M4 5V2h8v3"
  }), /*#__PURE__*/React.createElement("path", {
    d: "M4 13H2V7a2 2 0 0 1 2-2h8a2 2 0 0 1 2 2v6h-2"
  }), /*#__PURE__*/React.createElement("rect", {
    x: "4",
    y: "10",
    width: "8",
    height: "4"
  })),
  xlsx: () => /*#__PURE__*/React.createElement("svg", {
    viewBox: "0 0 16 16",
    fill: "none",
    stroke: "currentColor",
    strokeWidth: "1.5"
  }, /*#__PURE__*/React.createElement("rect", {
    x: "2.5",
    y: "2.5",
    width: "11",
    height: "11",
    rx: "1.5"
  }), /*#__PURE__*/React.createElement("path", {
    d: "M5 6l2.5 4M7.5 6L5 10M9.5 6v4M11 9h-1.5"
  })),
  sliders: () => /*#__PURE__*/React.createElement("svg", {
    viewBox: "0 0 16 16",
    fill: "none",
    stroke: "currentColor",
    strokeWidth: "1.5"
  }, /*#__PURE__*/React.createElement("path", {
    d: "M3 5h10M3 11h10"
  }), /*#__PURE__*/React.createElement("circle", {
    cx: "6",
    cy: "5",
    r: "1.5",
    fill: "currentColor",
    stroke: "none"
  }), /*#__PURE__*/React.createElement("circle", {
    cx: "10",
    cy: "11",
    r: "1.5",
    fill: "currentColor",
    stroke: "none"
  })),
  chevron: () => /*#__PURE__*/React.createElement("svg", {
    viewBox: "0 0 16 16",
    fill: "none",
    stroke: "currentColor",
    strokeWidth: "1.5"
  }, /*#__PURE__*/React.createElement("path", {
    d: "M6 4l4 4-4 4"
  })),
  download: () => /*#__PURE__*/React.createElement("svg", {
    viewBox: "0 0 16 16",
    fill: "none",
    stroke: "currentColor",
    strokeWidth: "1.5"
  }, /*#__PURE__*/React.createElement("path", {
    d: "M8 2v8M5 7l3 3 3-3M2 12v1a1 1 0 0 0 1 1h10a1 1 0 0 0 1-1v-1"
  })),
  menu: () => /*#__PURE__*/React.createElement("svg", {
    viewBox: "0 0 16 16",
    fill: "none",
    stroke: "currentColor",
    strokeWidth: "1.5"
  }, /*#__PURE__*/React.createElement("path", {
    d: "M2 4h12M2 8h12M2 12h12"
  })),
  close: () => /*#__PURE__*/React.createElement("svg", {
    viewBox: "0 0 16 16",
    fill: "none",
    stroke: "currentColor",
    strokeWidth: "1.5"
  }, /*#__PURE__*/React.createElement("path", {
    d: "M3 3l10 10M13 3L3 13"
  }))
};

// Status -> CSS chip class name. See docs/CHECK-STATUS-MODEL.md for semantics.
const STATUS_COLORS = {
  Fail: 'fail',
  Warning: 'warn',
  Pass: 'pass',
  Review: 'review',
  Info: 'info',
  Skipped: 'skipped',
  Unknown: 'unknown',
  NotApplicable: 'notapplicable',
  NotLicensed: 'notlicensed'
};

// Short display label for the inline status-badge in narrow table columns.
// The data value (status key) is unchanged; only the rendered text differs.
// Filter chips use longer friendly labels via the statusChips array's third
// element (see FilterBar).
const STATUS_LABEL = {
  NotApplicable: 'N/A',
  NotLicensed: 'No License'
};
const statusLabel = s => STATUS_LABEL[s] || s;
const SEV_LABEL = {
  critical: 'Critical',
  high: 'High',
  medium: 'Medium',
  low: 'Low',
  none: '—',
  info: 'Info'
};

// --------------------- Status grouping for summary visuals (#962) ---------------------
// Summary charts collapse the four "not assessed" statuses into ONE muted bucket so
// non-expert readers see a single honest category. The FindingsTable, FilterBar chips,
// Roadmap, and Appendix keep the full nine-status vocabulary (technical layer).
const NOT_ASSESSED_STATUSES = new Set(['Skipped', 'Unknown', 'NotApplicable', 'NotLicensed']);
const NOT_ASSESSED_LABEL = 'Not assessed';
const NOT_ASSESSED_TIP = 'Skipped, could not be collected, not applicable, or not licensed. Never counted in any score.';

// Summary bucket for a status: 'pass' | 'warn' | 'fail' | 'review' | 'info' | 'na'
const summaryBucket = s => NOT_ASSESSED_STATUSES.has(s) ? 'na' : STATUS_COLORS[s] || 'na';

// One-sentence explanation per status (legend + badge tooltips).
// Copy aligned with docs/reference/CHECK-STATUS-MODEL.md.
const STATUS_TIP = {
  Pass: 'Verified secure. The tenant setting matches the recommendation.',
  Fail: 'Verified insecure. This setting needs remediation.',
  Warning: 'Configured, but in a way that raises a concern worth reviewing.',
  Review: 'Data was collected; a person must judge whether it is acceptable.',
  Info: 'Background information only, not a pass/fail judgment.',
  Skipped: 'Not assessed. This check was intentionally excluded from the run.',
  Unknown: 'Not assessed. Data could not be collected (often a missing permission).',
  NotApplicable: 'Not assessed. The tenant does not use the service this check covers.',
  NotLicensed: 'Not assessed. The tenant lacks the license this feature requires.'
};
const SEV_TIP = {
  critical: 'Exploitable path to tenant takeover or data loss. Fix first, regardless of effort.',
  high: 'Material risk. Schedule remediation within the month.',
  medium: 'Closes a common attack path. Batch into planned work.',
  low: 'Defense-in-depth hardening. Address after higher tiers are clear.'
};

// --------------------- Helpers ---------------------
const pct = (n, d) => d ? Math.round(n / d * 100) : 0;

// Pass% denominator per docs/CHECK-STATUS-MODEL.md (#802):
//   Pass% = Pass / (Pass + Fail + Warning)
// All other statuses (Review, Info, Skipped, Unknown, NotApplicable, NotLicensed)
// are excluded from BOTH numerator and denominator -- not-collected results
// can never inflate or deflate the score.
const SCORED_STATUSES = new Set(['Pass', 'Fail', 'Warning']);
const scoreDenom = arr => (arr || []).filter(f => SCORED_STATUSES.has(f.status)).length;
const fmt = n => Number(n).toLocaleString();

// ======================== Sidebar ========================
function Sidebar({
  active,
  activeSubsection,
  counts,
  domainCounts,
  activeDomain,
  onDomainJump,
  onBriefingClick,
  navOpen,
  onClose
}) {
  const [roadmapOpen, setRoadmapOpen] = useState(false);
  const [domainNavOpen, setDomainNavOpen] = useState(false);
  const [domainsCollapsed, setDomainsCollapsed] = useState(true);
  function toggleRoadmap(e) {
    e.preventDefault();
    e.stopPropagation();
    setRoadmapOpen(o => !o);
  }
  function toggleDomainNav(e) {
    e.preventDefault();
    e.stopPropagation();
    setDomainNavOpen(o => !o);
  }
  const DOM_ORDER = ['Entra ID', 'Conditional Access', 'Enterprise Apps', 'Exchange Online', 'Intune', 'Defender', 'Purview / Compliance', 'SharePoint & OneDrive', 'Teams', 'Forms', 'Power BI', 'Power Platform', 'Active Directory', 'SOC 2', 'Value Opportunity'];
  const domains = DOM_ORDER.filter(d => domainCounts.total[d]).concat(Object.keys(domainCounts.total).filter(d => !DOM_ORDER.includes(d)).sort());
  const exec = [{
    id: 'briefing',
    label: 'Executive briefing'
  }, ...(COMPACT ? [] : [{
    id: 'overview',
    label: 'Overview'
  }]), ...(FINDINGS.some(f => f.criticalExposure) ? [{
    id: 'critical-exposure',
    label: 'Critical exposure'
  }] : []), ...(INDICATORS.length ? [{
    id: 'compromise-indicators',
    label: 'Compromise indicators'
  }] : []), ...(COMPACT ? [] : [{
    id: 'posture',
    label: 'Posture score'
  }, {
    id: 'frameworks',
    label: 'Frameworks'
  }, {
    id: 'identity',
    label: 'Domain posture'
  }])];
  const details = [{
    id: 'findings',
    label: 'All findings',
    count: counts.total
  }, {
    id: 'roadmap',
    label: 'Remediation roadmap'
  }, ...(COMPACT ? [] : [{
    id: 'appendix',
    label: 'Appendix · tenant'
  }])];
  const isMobile = () => window.matchMedia('(max-width: 720px)').matches;
  const closeIfMobile = () => {
    if (isMobile()) onClose();
  };
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: 'sidebar-overlay' + (navOpen ? ' open' : ''),
    onClick: onClose
  }), /*#__PURE__*/React.createElement("aside", {
    className: 'sidebar' + (navOpen ? ' open' : '')
  }, /*#__PURE__*/React.createElement("div", {
    className: "brand"
  }, /*#__PURE__*/React.createElement("div", {
    className: "brand-mark"
  }, "M"), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("div", {
    className: "brand-name"
  }, "M365 Assess"), /*#__PURE__*/React.createElement("div", {
    className: "brand-sub"
  }, "Security Report")), /*#__PURE__*/React.createElement("button", {
    className: "sidebar-close",
    onClick: onClose,
    "aria-label": "Close navigation"
  }, /*#__PURE__*/React.createElement(Icon.close, null))), /*#__PURE__*/React.createElement("nav", {
    style: {
      flex: 1
    }
  }, /*#__PURE__*/React.createElement("div", {
    className: "nav-label"
  }, "Executive"), exec.map(it => /*#__PURE__*/React.createElement(React.Fragment, {
    key: it.id
  }, /*#__PURE__*/React.createElement("a", {
    href: `#${it.id}`,
    onClick: e => {
      if (it.id === 'briefing') {
        e.preventDefault();
        onBriefingClick();
      }
      closeIfMobile();
    },
    className: 'nav-item' + (active === it.id ? ' active' : '')
  }, /*#__PURE__*/React.createElement("span", null, it.label), it.id === 'identity' && /*#__PURE__*/React.createElement("span", {
    className: "nav-expand-icon",
    onClick: toggleDomainNav
  }, domainNavOpen || active === 'identity' ? '\u2212' : '+')), it.id === 'identity' && (domainNavOpen || active === 'identity') && /*#__PURE__*/React.createElement("div", {
    className: "nav-subitems"
  }, FINDINGS.some(f => f.domain === 'Intune') && /*#__PURE__*/React.createElement("a", {
    href: "#identity-intune",
    className: 'nav-subitem' + (activeSubsection === 'identity-intune' ? ' active' : ''),
    onClick: closeIfMobile
  }, "Intune coverage"), FINDINGS.some(f => f.domain === 'SharePoint & OneDrive') && /*#__PURE__*/React.createElement("a", {
    href: "#identity-sharepoint",
    className: 'nav-subitem' + (activeSubsection === 'identity-sharepoint' ? ' active' : ''),
    onClick: closeIfMobile
  }, "SharePoint & OneDrive"), D.adHybrid && /*#__PURE__*/React.createElement("a", {
    href: "#identity-ad",
    className: 'nav-subitem' + (activeSubsection === 'identity-ad' ? ' active' : ''),
    onClick: closeIfMobile
  }, "AD & hybrid"), (D.dns || []).length > 0 && /*#__PURE__*/React.createElement("a", {
    href: "#identity-email",
    className: 'nav-subitem' + (activeSubsection === 'identity-email' ? ' active' : ''),
    onClick: closeIfMobile
  }, "Email auth")))), /*#__PURE__*/React.createElement("div", {
    className: "nav-label nav-label-emphasis",
    style: {
      marginTop: 14
    }
  }, "Findings & action"), details.map(it => /*#__PURE__*/React.createElement(React.Fragment, {
    key: it.id
  }, /*#__PURE__*/React.createElement("a", {
    href: `#${it.id}`,
    onClick: e => {
      if (it.id === 'findings') onDomainJump(null);
      closeIfMobile();
    },
    className: 'nav-item' + (active === it.id && !(it.id === 'findings' && activeDomain) ? ' active' : '')
  }, /*#__PURE__*/React.createElement("span", null, it.label), it.id === 'roadmap' ? /*#__PURE__*/React.createElement("span", {
    className: "nav-expand-icon",
    onClick: toggleRoadmap
  }, roadmapOpen || active === 'roadmap' ? '\u2212' : '+') : it.count !== undefined && /*#__PURE__*/React.createElement("span", {
    className: "count"
  }, it.count)), it.id === 'roadmap' && (roadmapOpen || active === 'roadmap') && /*#__PURE__*/React.createElement("div", {
    className: "nav-subitems"
  }, /*#__PURE__*/React.createElement("a", {
    href: "#roadmap-now",
    className: "nav-subitem"
  }, "Now   ", /*#__PURE__*/React.createElement("span", {
    className: "count"
  }, ROADMAP_COUNTS.now)), /*#__PURE__*/React.createElement("a", {
    href: "#roadmap-next",
    className: "nav-subitem"
  }, "Next  ", /*#__PURE__*/React.createElement("span", {
    className: "count"
  }, ROADMAP_COUNTS.soon)), /*#__PURE__*/React.createElement("a", {
    href: "#roadmap-later",
    className: "nav-subitem"
  }, "Later ", /*#__PURE__*/React.createElement("span", {
    className: "count"
  }, ROADMAP_COUNTS.later))), it.id === 'findings' && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("a", {
    href: "#findings-anchor",
    onClick: e => {
      e.preventDefault();
      setDomainsCollapsed(c => !c);
    },
    className: "nav-item"
  }, /*#__PURE__*/React.createElement("span", null, "Domains"), /*#__PURE__*/React.createElement("span", {
    className: "nav-expand-icon"
  }, domainsCollapsed ? '+' : '−')), !domainsCollapsed && /*#__PURE__*/React.createElement("div", {
    className: "nav-subitems"
  }, domains.map(d => {
    const fails = domainCounts.fail[d] || 0;
    const total = domainCounts.total[d] || 0;
    return /*#__PURE__*/React.createElement("a", {
      href: "#findings-anchor",
      key: d,
      onClick: e => {
        e.preventDefault();
        onDomainJump(d);
        closeIfMobile();
      },
      className: 'nav-subitem' + (activeDomain === d ? ' active' : ''),
      title: fails ? `${fails} failing of ${total} checks` : `${total} checks, none failing`
    }, /*#__PURE__*/React.createElement("span", null, d), /*#__PURE__*/React.createElement("span", {
      className: 'count' + (fails ? ' pill-fail' : '')
    }, fails || total));
  })))))), /*#__PURE__*/React.createElement("div", {
    className: "sidebar-cards"
  }, /*#__PURE__*/React.createElement("div", {
    className: "sc-card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "sc-header"
  }, /*#__PURE__*/React.createElement("span", {
    className: "sc-dot",
    style: {
      background: 'var(--success)'
    }
  }), /*#__PURE__*/React.createElement("span", {
    className: "sc-title"
  }, "TENANT"), /*#__PURE__*/React.createElement("span", {
    className: "sc-sub"
  }, "· SNAPSHOT")), /*#__PURE__*/React.createElement("div", {
    className: "sc-row"
  }, /*#__PURE__*/React.createElement("span", null, "org"), /*#__PURE__*/React.createElement("span", null, TENANT.DefaultDomain || TENANT.OrgDisplayName)), /*#__PURE__*/React.createElement("div", {
    className: "sc-row"
  }, /*#__PURE__*/React.createElement("span", null, "tenant"), /*#__PURE__*/React.createElement("span", null, (TENANT.TenantId || '').slice(0, 8) + '…')), TENANT.tenantAgeYears != null && /*#__PURE__*/React.createElement("div", {
    className: "sc-row"
  }, /*#__PURE__*/React.createElement("span", null, "age"), /*#__PURE__*/React.createElement("span", null, TENANT.tenantAgeYears, " yrs")), /*#__PURE__*/React.createElement("div", {
    className: "sc-row"
  }, /*#__PURE__*/React.createElement("span", null, "users"), /*#__PURE__*/React.createElement("span", null, fmt(USERS.TotalUsers))), /*#__PURE__*/React.createElement("div", {
    className: "sc-row sc-row-indent"
  }, /*#__PURE__*/React.createElement("span", null, "licensed"), /*#__PURE__*/React.createElement("span", null, fmt(USERS.Licensed))), /*#__PURE__*/React.createElement("div", {
    className: "sc-row sc-row-indent"
  }, /*#__PURE__*/React.createElement("span", null, "guests"), /*#__PURE__*/React.createElement("span", null, fmt(USERS.GuestUsers))), USERS.SyncedFromOnPrem > 0 && /*#__PURE__*/React.createElement("div", {
    className: "sc-row sc-row-indent"
  }, /*#__PURE__*/React.createElement("span", null, "synced"), /*#__PURE__*/React.createElement("span", null, fmt(USERS.SyncedFromOnPrem))), USERS.DisabledUsers > 0 && /*#__PURE__*/React.createElement("div", {
    className: "sc-row sc-row-indent"
  }, /*#__PURE__*/React.createElement("span", null, "disabled"), /*#__PURE__*/React.createElement("span", {
    className: "sc-warn"
  }, fmt(USERS.DisabledUsers))), USERS.NeverSignedIn > 0 && /*#__PURE__*/React.createElement("div", {
    className: "sc-row sc-row-indent"
  }, /*#__PURE__*/React.createElement("span", null, "never signed in"), /*#__PURE__*/React.createElement("span", {
    className: "sc-warn"
  }, fmt(USERS.NeverSignedIn))), USERS.StaleMember > 0 && /*#__PURE__*/React.createElement("div", {
    className: "sc-row sc-row-indent"
  }, /*#__PURE__*/React.createElement("span", null, "stale"), /*#__PURE__*/React.createElement("span", {
    className: "sc-warn"
  }, fmt(USERS.StaleMember))), D.deviceStats != null && (() => {
    const ds = D.deviceStats;
    const other = Math.max(0, ds.total - ds.compliant - ds.nonCompliant);
    return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
      className: "sc-row"
    }, /*#__PURE__*/React.createElement("span", null, "devices"), /*#__PURE__*/React.createElement("span", null, fmt(ds.total))), ds.compliant > 0 && /*#__PURE__*/React.createElement("div", {
      className: "sc-row sc-row-indent"
    }, /*#__PURE__*/React.createElement("span", null, "compliant"), /*#__PURE__*/React.createElement("span", {
      className: "sc-good"
    }, fmt(ds.compliant))), ds.nonCompliant > 0 && /*#__PURE__*/React.createElement("div", {
      className: "sc-row sc-row-indent"
    }, /*#__PURE__*/React.createElement("span", null, "non-compliant"), /*#__PURE__*/React.createElement("span", {
      className: "sc-danger"
    }, fmt(ds.nonCompliant))), other > 0 && /*#__PURE__*/React.createElement("div", {
      className: "sc-row sc-row-indent",
      title: "Grace period, error, unknown, or not-applicable states"
    }, /*#__PURE__*/React.createElement("span", null, "other state"), /*#__PURE__*/React.createElement("span", {
      className: "sc-warn"
    }, fmt(other))));
  })()), /*#__PURE__*/React.createElement("div", {
    className: "sc-card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "sc-header"
  }, /*#__PURE__*/React.createElement("span", {
    className: "sc-dot",
    style: {
      background: MFA_STATS.adminsWithoutMfa > 0 ? 'var(--warn)' : 'var(--success)'
    }
  }), /*#__PURE__*/React.createElement("span", {
    className: "sc-title"
  }, "MFA"), /*#__PURE__*/React.createElement("span", {
    className: "sc-sub"
  }, "· COVERAGE")), MFA_STATS.phishResistant > 0 && /*#__PURE__*/React.createElement("div", {
    className: "sc-row"
  }, /*#__PURE__*/React.createElement("span", {
    title: "Phishing-resistant MFA (FIDO2 keys, Windows Hello, certificates)"
  }, "phish-res"), /*#__PURE__*/React.createElement("span", null, fmt(MFA_STATS.phishResistant))), MFA_STATS.standard > 0 && /*#__PURE__*/React.createElement("div", {
    className: "sc-row"
  }, /*#__PURE__*/React.createElement("span", null, "standard"), /*#__PURE__*/React.createElement("span", null, fmt(MFA_STATS.standard))), MFA_STATS.weak > 0 && /*#__PURE__*/React.createElement("div", {
    className: "sc-row"
  }, /*#__PURE__*/React.createElement("span", null, "weak"), /*#__PURE__*/React.createElement("span", {
    className: "sc-warn"
  }, fmt(MFA_STATS.weak))), /*#__PURE__*/React.createElement("div", {
    className: "sc-row"
  }, /*#__PURE__*/React.createElement("span", null, "none"), /*#__PURE__*/React.createElement("span", {
    className: MFA_STATS.none > 0 ? 'sc-danger' : ''
  }, fmt(MFA_STATS.none))), MFA_STATS.adminsWithoutMfa > 0 && /*#__PURE__*/React.createElement("div", {
    className: "sc-row"
  }, /*#__PURE__*/React.createElement("span", {
    title: "Admin accounts not enrolled in MFA"
  }, "adm gap"), /*#__PURE__*/React.createElement("span", {
    className: "sc-danger"
  }, fmt(MFA_STATS.adminsWithoutMfa)))))));
}

// Issue #737: shared collapsible-section hook. Each top-level section's
// .section-head spreads `headProps` to gain click + keyboard toggle. The
// `beforeprint` listener auto-expands so PDF/print exports never lose
// content that happens to be collapsed in-screen.
function useCollapsibleSection(defaultOpen = true) {
  const [open, setOpen] = useState(defaultOpen);
  useEffect(() => {
    const expand = () => setOpen(true);
    window.addEventListener('beforeprint', expand);
    return () => window.removeEventListener('beforeprint', expand);
  }, []);
  const headProps = {
    role: 'button',
    tabIndex: 0,
    'aria-expanded': open,
    className: 'section-head section-head-toggle' + (open ? '' : ' is-closed'),
    onClick: () => setOpen(o => !o),
    onKeyDown: e => {
      if (e.key === 'Enter' || e.key === ' ') {
        e.preventDefault();
        setOpen(o => !o);
      }
    }
  };
  return {
    open,
    headProps
  };
}

// ======================== Topbar ========================
function Topbar({
  search,
  setSearch,
  searchMatches,
  matchIdx,
  onAdvanceMatch,
  onRetreatMatch,
  mode,
  setMode,
  theme,
  setTheme,
  textScale,
  setTextScale,
  onPrint,
  onTweaks,
  onHamburger,
  editMode,
  onEditToggle,
  onFinalize,
  onReset,
  hiddenCount
}) {
  // Issue #852: split the single cycling A/A+/A++ button into separate
  // A− (decrement) and A+ (increment) controls. Each disables at the
  // boundary (normal/xlarge) instead of wrapping around.
  const SCALE_CYCLE = ['normal', 'large', 'xlarge'];
  const scaleIdx = SCALE_CYCLE.indexOf(textScale);
  const safeIdx = scaleIdx === -1 ? 0 : scaleIdx;
  const canIncrement = safeIdx < SCALE_CYCLE.length - 1;
  const canDecrement = safeIdx > 0;
  const incScale = () => {
    if (canIncrement) setTextScale(SCALE_CYCLE[safeIdx + 1]);
  };
  const decScale = () => {
    if (canDecrement) setTextScale(SCALE_CYCLE[safeIdx - 1]);
  };
  const scaleNames = {
    normal: 'normal',
    large: 'large',
    xlarge: 'extra large'
  };
  const incTitle = canIncrement ? `Increase text size (currently ${scaleNames[textScale] || textScale})` : 'Already at max text size';
  const decTitle = canDecrement ? `Decrease text size (currently ${scaleNames[textScale] || textScale})` : 'Already at default text size';
  return /*#__PURE__*/React.createElement(React.Fragment, null, editMode && /*#__PURE__*/React.createElement("div", {
    className: "edit-toolbar"
  }, /*#__PURE__*/React.createElement("span", {
    className: "edit-toolbar-badge"
  }, "✎ Edit Mode"), hiddenCount > 0 && /*#__PURE__*/React.createElement("span", {
    className: "edit-toolbar-info"
  }, hiddenCount, " finding", hiddenCount === 1 ? '' : 's', " hidden"), /*#__PURE__*/React.createElement("button", {
    className: "edit-toolbar-reset",
    onClick: onReset
  }, "↺ Reset all"), /*#__PURE__*/React.createElement("button", {
    className: "edit-toolbar-finalize",
    onClick: onFinalize
  }, "↓ Finalize report"), /*#__PURE__*/React.createElement("button", {
    className: "edit-toolbar-exit",
    onClick: onEditToggle
  }, "✕ Exit edit mode")), /*#__PURE__*/React.createElement("div", {
    className: "topbar"
  }, /*#__PURE__*/React.createElement("button", {
    className: "hamburger-btn",
    onClick: onHamburger,
    "aria-label": "Open navigation"
  }, /*#__PURE__*/React.createElement(Icon.menu, null)), /*#__PURE__*/React.createElement("div", {
    className: "title"
  }, "Security posture report", /*#__PURE__*/React.createElement("span", {
    className: "title-sub"
  }, "· ", TENANT.OrgDisplayName)), /*#__PURE__*/React.createElement("div", {
    className: "spacer"
  }), /*#__PURE__*/React.createElement("div", {
    className: "search"
  }, /*#__PURE__*/React.createElement(Icon.search, null), /*#__PURE__*/React.createElement("input", {
    value: search,
    onChange: e => setSearch(e.target.value),
    onKeyDown: e => {
      if (e.key === 'Enter') {
        e.preventDefault();
        if (e.shiftKey) onRetreatMatch?.();else onAdvanceMatch?.();
      } else if (e.key === 'Escape') {
        setSearch('');
      }
    },
    placeholder: "Search findings, check IDs, remediation… (Enter to cycle)"
  }), search && /*#__PURE__*/React.createElement("span", {
    className: 'search-counter' + ((searchMatches || []).length === 0 ? ' is-empty' : '')
  }, (searchMatches || []).length === 0 ? '0/0' : matchIdx + 1 + '/' + searchMatches.length), /*#__PURE__*/React.createElement("kbd", null, "/")), /*#__PURE__*/React.createElement("div", {
    className: "palette-switch"
  }, /*#__PURE__*/React.createElement("button", {
    className: theme === 'neon' ? 'active' : '',
    onClick: () => setTheme('neon')
  }, "Neon"), /*#__PURE__*/React.createElement("button", {
    className: theme === 'console' ? 'active' : '',
    onClick: () => setTheme('console')
  }, "Console"), /*#__PURE__*/React.createElement("button", {
    className: theme === 'saas' ? 'active' : '',
    onClick: () => setTheme('saas')
  }, "Vibe"), /*#__PURE__*/React.createElement("button", {
    className: theme === 'high-contrast' ? 'active' : '',
    onClick: () => setTheme('high-contrast')
  }, "High Contrast")), /*#__PURE__*/React.createElement("div", {
    className: "icon-btn-group"
  }, /*#__PURE__*/React.createElement("div", {
    className: "text-scale-group",
    role: "group",
    "aria-label": "Text size"
  }, /*#__PURE__*/React.createElement("button", {
    className: 'icon-btn text-scale-step text-scale-step-dec' + (!canDecrement ? ' disabled' : ''),
    title: decTitle,
    "aria-disabled": !canDecrement,
    onClick: decScale
  }, /*#__PURE__*/React.createElement("span", {
    style: {
      fontWeight: 600,
      fontSize: 13,
      letterSpacing: '-0.02em'
    }
  }, "A−")), /*#__PURE__*/React.createElement("button", {
    className: 'icon-btn text-scale-step text-scale-step-inc' + (!canIncrement ? ' disabled' : ''),
    title: incTitle,
    "aria-disabled": !canIncrement,
    onClick: incScale
  }, /*#__PURE__*/React.createElement("span", {
    style: {
      fontWeight: 600,
      fontSize: 13,
      letterSpacing: '-0.02em'
    }
  }, "A+"))), /*#__PURE__*/React.createElement("button", {
    className: "icon-btn",
    title: mode === 'dark' ? 'Light mode' : 'Dark mode',
    onClick: () => setMode(mode === 'dark' ? 'light' : 'dark')
  }, mode === 'dark' ? /*#__PURE__*/React.createElement(Icon.sun, null) : /*#__PURE__*/React.createElement(Icon.moon, null)), D.xlsxFileName && /*#__PURE__*/React.createElement("a", {
    className: "icon-btn",
    href: D.xlsxFileName,
    download: true,
    title: `Download compliance matrix — ${D.xlsxFileName}`
  }, /*#__PURE__*/React.createElement(Icon.xlsx, null)), /*#__PURE__*/React.createElement("button", {
    className: "icon-btn",
    title: "Print / PDF",
    onClick: onPrint
  }, /*#__PURE__*/React.createElement(Icon.print, null)), /*#__PURE__*/React.createElement("button", {
    className: "icon-btn",
    title: "Tweaks",
    onClick: onTweaks
  }, /*#__PURE__*/React.createElement(Icon.sliders, null)))));
}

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
  return Math.round(pass / denom * 100);
};
const computeComplianceReadinessScore = arr => {
  // Review is outstanding evidence, never a confirmed pass.
  // Excludes Skipped/Unknown/NotApplicable/NotLicensed -- you can't be ready for
  // a control you literally cannot assess.
  const items = (arr || []).filter(f => ['Pass', 'Fail', 'Warning', 'Review'].includes(f.status));
  if (items.length === 0) return null;
  const ready = items.filter(f => f.status === 'Pass').length;
  return Math.round(ready / items.length * 100);
};
// 3 list views (return an array of findings, sorted/filtered for the workflow):
const getQuickWins = arr => {
  // Fail status × low effort, sorted by severity (critical > high > medium > low > none).
  const sevOrder = {
    critical: 0,
    high: 1,
    medium: 2,
    low: 3,
    none: 4,
    info: 5
  };
  return (arr || []).filter(f => isActionableFinding(f) && f.status === 'Fail' && (f.effort === 'small' || f.effort === 'low')).sort((a, b) => (sevOrder[a.severity] ?? 99) - (sevOrder[b.severity] ?? 99));
};
const getRequiresLicensing = arr => (arr || []).filter(f => f.status === 'NotLicensed');
const getManualValidation = arr => (arr || []).filter(f => f.status === 'Review' && isActionableFinding(f));
const SCORING_VIEWS = [{
  id: 'security-risk',
  label: 'Security Risk',
  kind: 'score',
  compute: computeSecurityRiskScore,
  blurb: 'The strict rule: passes divided by everything that could pass or fail, across every finding in this report. The headline applies the same rule to one framework, so the two can differ.'
}, {
  id: 'compliance',
  label: 'Compliance Readiness',
  kind: 'score',
  compute: computeComplianceReadinessScore,
  blurb: 'Confirmed passes among findings requiring a conclusion. Unverified review items remain outstanding.'
}, {
  id: 'quick-wins',
  label: 'Quick Wins',
  kind: 'list',
  collect: getQuickWins,
  blurb: 'Failing checks that take little effort to fix. The fastest score improvements.'
}, {
  id: 'requires-licensing',
  label: 'Requires Licensing',
  kind: 'list',
  collect: getRequiresLicensing,
  blurb: 'Checks that cannot be enabled on current licensing. Input for a license upgrade conversation.'
}, {
  id: 'manual-validation',
  label: 'Manual Validation',
  kind: 'list',
  collect: getManualValidation,
  blurb: 'Findings a person must verify (evidence collection, log review) before they can pass.'
}];

// #963: tab state lives in App so the Briefing's "Quick wins" tile can
// deep-link straight to the quick-wins view (plain useState, no persistence).
function ScoringViews({
  view: activeId,
  setView
}) {
  const view = SCORING_VIEWS.find(v => v.id === activeId) || SCORING_VIEWS[0];
  let body;
  if (view.kind === 'score') {
    const value = view.compute(FINDINGS);
    const tier = value === null ? '' : value >= 80 ? ' tier-good' : value >= 60 ? ' tier-warn' : ' tier-bad';
    body = /*#__PURE__*/React.createElement("div", {
      className: "scoring-view-body"
    }, /*#__PURE__*/React.createElement("div", {
      className: 'scoring-view-num' + tier
    }, value === null ? '—' : `${value}%`), /*#__PURE__*/React.createElement("div", {
      className: "scoring-view-blurb"
    }, view.blurb));
  } else {
    const items = view.collect(FINDINGS);
    body = /*#__PURE__*/React.createElement("div", {
      className: "scoring-view-body"
    }, /*#__PURE__*/React.createElement("div", {
      className: "scoring-view-blurb"
    }, view.blurb), items.length === 0 ? /*#__PURE__*/React.createElement("div", {
      className: "scoring-view-empty"
    }, "No findings match this view.") : /*#__PURE__*/React.createElement("ul", {
      className: "scoring-view-list"
    }, items.slice(0, 8).map(f => /*#__PURE__*/React.createElement("li", {
      key: f.checkId
    }, /*#__PURE__*/React.createElement("span", {
      className: 'sev-pill sev-' + (f.severity || 'medium')
    }, f.severity || 'medium'), /*#__PURE__*/React.createElement("a", {
      href: "#findings-anchor",
      onClick: e => {
        e.preventDefault();
        document.getElementById('findings-anchor')?.scrollIntoView({
          behavior: 'smooth',
          block: 'start'
        });
      }
    }, f.setting), /*#__PURE__*/React.createElement("span", {
      className: "scoring-view-domain"
    }, f.domain))), items.length > 8 && /*#__PURE__*/React.createElement("li", {
      className: "scoring-view-more"
    }, "+ ", items.length - 8, " more — see ", /*#__PURE__*/React.createElement("a", {
      href: "#findings-anchor",
      onClick: e => {
        e.preventDefault();
        document.getElementById('findings-anchor')?.scrollIntoView({
          behavior: 'smooth',
          block: 'start'
        });
      }
    }, "findings table"))));
  }
  return /*#__PURE__*/React.createElement("section", {
    className: "block",
    id: "scoring"
  }, /*#__PURE__*/React.createElement("div", {
    className: "section-head"
  }, /*#__PURE__*/React.createElement("span", {
    className: "eyebrow"
  }, "01c · Scoring"), /*#__PURE__*/React.createElement("h2", null, "Posture views by audience"), /*#__PURE__*/React.createElement("div", {
    className: "hr"
  })), /*#__PURE__*/React.createElement("div", {
    className: "scoring-views"
  }, /*#__PURE__*/React.createElement("div", {
    className: "scoring-views-tabs",
    role: "tablist"
  }, SCORING_VIEWS.map(v => /*#__PURE__*/React.createElement("button", {
    key: v.id,
    role: "tab",
    "aria-selected": v.id === view.id,
    className: 'scoring-views-tab' + (v.id === view.id ? ' active' : ''),
    onClick: () => setView(v.id)
  }, v.label))), body));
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
  const asArray = v => Array.isArray(v) ? v : v == null ? [] : [v];
  const sections = Object.entries(p.sections);
  const allOk = sections.every(([, s]) => s.ok);
  const access = s => {
    const missing = [...asArray(s.missing), ...asArray(s.roles?.missing)];
    const unverified = [...asArray(s.unverified), ...asArray(s.roles?.unverified)];
    for (const grant of asArray(s.servicePermissions)) {
      if (grant.status !== 'Granted') (grant.status === 'Missing' ? missing : unverified).push(grant.resource + ' / ' + grant.permission);
    }
    for (const service of asArray(s.services)) {
      if (['Failed', 'NotInstalled'].includes(service.status)) missing.push(service.name + ' sign-in');
      if (service.status === 'NotAttempted' || service.commands?.status === 'Unverified') unverified.push(service.name);
      missing.push(...asArray(service.commands?.missing));
    }
    return {
      missing,
      unverified
    };
  };
  const labelStyle = {
    fontSize: 12,
    color: 'var(--muted)',
    textTransform: 'uppercase',
    letterSpacing: '.08em',
    fontWeight: 600,
    marginBottom: 6
  };
  return /*#__PURE__*/React.createElement("div", {
    className: "card",
    id: "permissions",
    style: {
      marginTop: 14
    }
  }, /*#__PURE__*/React.createElement("div", {
    style: labelStyle
  }, "Permissions used by this run"), /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 12,
      color: 'var(--text-soft)',
      marginBottom: 10
    }
  }, p.authMode, " auth · ", sections.length, " section", sections.length === 1 ? '' : 's', " checked · ", allOk ? 'no reported gaps' : 'review access by section'), p.authMode === 'AppOnly' && !p.directoryRoles && p.servicePermissions == null && /*#__PURE__*/React.createElement("p", null, "Only Microsoft Graph permissions were recorded. Check the setup log for Exchange, Purview and Entra role warnings."), /*#__PURE__*/React.createElement("table", {
    className: "permissions-table"
  }, /*#__PURE__*/React.createElement("thead", null, /*#__PURE__*/React.createElement("tr", null, /*#__PURE__*/React.createElement("th", null, "Section"), /*#__PURE__*/React.createElement("th", null, "Required Graph permissions"), /*#__PURE__*/React.createElement("th", null, "Missing or unavailable"), /*#__PURE__*/React.createElement("th", null, "Unverified"), /*#__PURE__*/React.createElement("th", null, "Status"))), /*#__PURE__*/React.createElement("tbody", null, sections.map(([name, s]) => {
    const req = asArray(s.required);
    const {
      missing: miss,
      unverified
    } = access(s);
    return /*#__PURE__*/React.createElement("tr", {
      key: name
    }, /*#__PURE__*/React.createElement("td", null, /*#__PURE__*/React.createElement("strong", null, name)), /*#__PURE__*/React.createElement("td", null, req.length ? req.join(', ') : /*#__PURE__*/React.createElement("span", {
      className: "muted"
    }, "none")), /*#__PURE__*/React.createElement("td", null, miss.length ? miss.map((m, i) => /*#__PURE__*/React.createElement("span", {
      key: i,
      className: "status-badge unknown"
    }, m)) : /*#__PURE__*/React.createElement("span", {
      className: "muted"
    }, "—")), /*#__PURE__*/React.createElement("td", null, unverified.join(', ') || '—'), /*#__PURE__*/React.createElement("td", null, miss.length ? /*#__PURE__*/React.createElement("span", {
      className: "status-badge fail"
    }, "deficit") : unverified.length || !s.ok ? /*#__PURE__*/React.createElement("span", {
      className: "status-badge unknown"
    }, "unverified") : /*#__PURE__*/React.createElement("span", {
      className: "status-badge pass"
    }, "OK")));
  }))));
}

// ======================== Executive briefing (#963) ========================
// Compliance-led first screen: a verdict for the headline framework, three
// plain-language stat tiles, and the top "do first" actions. Language policy:
// no CheckIds, no status vocabulary, no unexpanded acronyms on this screen.
// The technical layers below keep full fidelity.
const EFFORT_HUMAN = {
  small: 'under an hour',
  low: 'under an hour',
  medium: 'a few hours',
  large: 'a longer project'
};
const BRIEF_SEV_ORDER = {
  critical: 0,
  high: 1,
  medium: 2,
  low: 3,
  none: 4,
  info: 5
};
const BRIEF_EFFORT_ORDER = {
  small: 0,
  low: 0,
  medium: 1,
  large: 2
};
function BriefingVerdictCard({
  fwId,
  setFwId
}) {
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
    return /*#__PURE__*/React.createElement("div", {
      className: "brief-verdict brief-verdict-empty"
    }, /*#__PURE__*/React.createElement("div", {
      className: "brief-verdict-info"
    }, /*#__PURE__*/React.createElement("div", {
      className: "brief-verdict-line"
    }, "No configuration score for this run"), /*#__PURE__*/React.createElement("div", {
      className: "brief-verdict-sub"
    }, FINDINGS.length === 0 ? 'This run did not include any configuration checks, so there is no pass rate to report. Run the standard sections to score the tenant against a framework.' : 'None of the configuration checks in this run could be scored for the selected framework.')));
  }
  const qwInFw = getQuickWins(FINDINGS).filter(f => (f.frameworks || []).includes(fwId));
  const projected = qwInFw.length > 0 ? fwCoveragePct({
    ...data.counts,
    pass: data.counts.pass + qwInFw.length,
    fail: Math.max(0, data.counts.fail - qwInFw.length)
  }) : pctVal;
  const meta = FRAMEWORKS.find(fw => fw.id === fwId);
  const chipIds = showAllFw ? FRAMEWORKS.map(fw => fw.id) : HEADLINE_FWS.concat(HEADLINE_FWS.includes(fwId) ? [] : [fwId]);
  return /*#__PURE__*/React.createElement("div", {
    className: "brief-verdict"
  }, /*#__PURE__*/React.createElement(ScoreDonut, {
    counts: data.counts,
    animKey: fwId,
    size: 120,
    stroke: 14
  }), /*#__PURE__*/React.createElement("div", {
    className: "brief-verdict-info"
  }, /*#__PURE__*/React.createElement("div", {
    className: "brief-fw-chips"
  }, chipIds.map(id => {
    const fw = FRAMEWORKS.find(x => x.id === id);
    return fw ? /*#__PURE__*/React.createElement("button", {
      key: id,
      className: 'brief-fw-chip' + (id === fwId ? ' selected' : ''),
      onClick: () => setFwId(id)
    }, fw.full) : null;
  }), !showAllFw && FRAMEWORKS.length > chipIds.length && /*#__PURE__*/React.createElement("button", {
    className: "brief-fw-chip brief-fw-more",
    onClick: () => setShowAllFw(true)
  }, "+ ", FRAMEWORKS.length - chipIds.length, " more")), /*#__PURE__*/React.createElement("div", {
    className: 'brief-verdict-line ' + readiness.tone
  }, readiness.label), /*#__PURE__*/React.createElement("div", {
    className: "brief-verdict-sub"
  }, data.counts.pass, " of ", applicable, " assessed ", meta ? meta.full : fwId, " findings pass. This is configuration evidence, not an audit conclusion. ", data.counts.na || 0, " not assessed; ", data.counts.review || 0, " require review.", qwInFw.length > 0 && projected > pctVal && ` Fixing the ${qwInFw.length} quick win${qwInFw.length === 1 ? '' : 's'} below would bring the observed pass rate to ${projected}%.`)));
}
function BriefingStatRow({
  onShowCritical,
  onShowQuickWins
}) {
  // Actionable criticals only: critical-severity findings that still need
  // remediation. The Posture KPI counts ALL critical-severity findings
  // (including passing ones), so these two numbers can legitimately differ.
  const critical = FINDINGS.filter(f => f.severity === 'critical' && !NON_REMEDIATION_STATUSES.has(f.status)).length;
  const quickWins = getQuickWins(FINDINGS).length;
  const score = parseFloat(SCORE.Percentage);
  const avg = parseFloat(SCORE.AverageComparativeScore);
  // No configuration checks ran: these tiles would only show zeros.
  if (FINDINGS.length === 0 && !Number.isFinite(score)) return null;
  return /*#__PURE__*/React.createElement("div", {
    className: "brief-stat-row"
  }, /*#__PURE__*/React.createElement("button", {
    className: 'brief-stat ' + (critical > 0 ? 'bad' : 'good'),
    onClick: onShowCritical
  }, /*#__PURE__*/React.createElement("div", {
    className: "brief-stat-label"
  }, "Needs attention now"), /*#__PURE__*/React.createElement("div", {
    className: "brief-stat-value"
  }, critical), /*#__PURE__*/React.createElement("div", {
    className: "brief-stat-hint"
  }, critical > 0 ? critical === 1 ? 'configuration issue to fix this week' : 'configuration issues to fix this week' : 'no critical configuration issues open')), /*#__PURE__*/React.createElement("button", {
    className: "brief-stat",
    onClick: onShowQuickWins
  }, /*#__PURE__*/React.createElement("div", {
    className: "brief-stat-label"
  }, "Quick wins"), /*#__PURE__*/React.createElement("div", {
    className: "brief-stat-value"
  }, quickWins), /*#__PURE__*/React.createElement("div", {
    className: "brief-stat-hint"
  }, quickWins === 1 ? 'fix takes under an hour' : 'fixes take under an hour each')), Number.isFinite(score) && /*#__PURE__*/React.createElement("div", {
    className: "brief-stat"
  }, /*#__PURE__*/React.createElement("div", {
    className: "brief-stat-label"
  }, "Microsoft secure score"), /*#__PURE__*/React.createElement("div", {
    className: "brief-stat-value"
  }, score.toFixed(1), "%"), /*#__PURE__*/React.createElement("div", {
    className: "brief-stat-hint"
  }, Number.isFinite(avg) && avg > 0 ? score >= avg ? `above the peer average of ${avg.toFixed(1)}%` : `below the peer average of ${avg.toFixed(1)}%` : 'as last published by Microsoft')));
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
    document.getElementById('compromise-indicators')?.scrollIntoView({
      behavior: 'smooth',
      block: 'start'
    });
  };
  const eventCount = f => {
    const ev = parseIndicatorEvidence(f);
    return ev && Number.isFinite(ev.total) ? ev.total : null;
  };
  if (hits.length > 0) {
    return /*#__PURE__*/React.createElement("div", {
      className: "brief-ioc warn"
    }, /*#__PURE__*/React.createElement("div", {
      className: "brief-ioc-title"
    }, "Potential signs of compromise"), /*#__PURE__*/React.createElement("div", {
      className: "brief-ioc-sub"
    }, strong.length > 0 ? 'Some activity matches patterns used in account takeovers. It can also be legitimate, so confirm it with the owner first.' : 'Some activity needs a person to confirm it was expected.', ' ', "These results are not part of the configuration score below.", unchecked.length > 0 && ` ${unchecked.length} other compromise check${unchecked.length === 1 ? '' : 's'} could not be completed.`), /*#__PURE__*/React.createElement("ul", {
      className: "brief-ioc-list"
    }, hits.map(f => {
      const n = eventCount(f);
      return /*#__PURE__*/React.createElement("li", {
        key: f.checkId
      }, /*#__PURE__*/React.createElement("span", {
        className: 'brief-action-dot ' + (f.status === 'Fail' ? 'critical' : 'high')
      }), /*#__PURE__*/React.createElement("span", {
        className: "brief-ioc-name"
      }, f.setting), n !== null && /*#__PURE__*/React.createElement("span", {
        className: "brief-ioc-count"
      }, n, " found"));
    })), /*#__PURE__*/React.createElement("a", {
      className: "brief-actions-more",
      href: "#compromise-indicators",
      onClick: goTo
    }, "Review the evidence"));
  }
  if (unchecked.length > 0) {
    return /*#__PURE__*/React.createElement("div", {
      className: "brief-ioc warn"
    }, /*#__PURE__*/React.createElement("div", {
      className: "brief-ioc-title"
    }, "Compromise check incomplete"), /*#__PURE__*/React.createElement("div", {
      className: "brief-ioc-sub"
    }, "Nothing suspicious was found, but ", unchecked.length, " of ", INDICATORS.length, " compromise checks could not be completed, so no conclusion can be drawn from them."), /*#__PURE__*/React.createElement("a", {
      className: "brief-actions-more",
      href: "#compromise-indicators",
      onClick: goTo
    }, "See what was not checked"));
  }
  return /*#__PURE__*/React.createElement("div", {
    className: "brief-ioc good"
  }, /*#__PURE__*/React.createElement("div", {
    className: "brief-ioc-title"
  }, "No signs of compromise found"), /*#__PURE__*/React.createElement("div", {
    className: "brief-ioc-sub"
  }, "All ", INDICATORS.length, " compromise checks completed with nothing found. This covers only what those checks look at; it is not proof that the tenant is uncompromised."));
}
function BriefingActions({
  onViewFinding
}) {
  const actions = FINDINGS.filter(f => f.lane === 'now' && !NON_REMEDIATION_STATUSES.has(f.status)).sort((a, b) => (BRIEF_SEV_ORDER[a.severity] ?? 9) - (BRIEF_SEV_ORDER[b.severity] ?? 9) || (BRIEF_EFFORT_ORDER[a.effort] ?? 3) - (BRIEF_EFFORT_ORDER[b.effort] ?? 3)).slice(0, 5);
  if (actions.length === 0) return null;
  return /*#__PURE__*/React.createElement("div", {
    className: "brief-actions"
  }, /*#__PURE__*/React.createElement("div", {
    className: "brief-actions-title"
  }, "What to do first"), actions.map(f => /*#__PURE__*/React.createElement("button", {
    key: f.checkId,
    className: "brief-action",
    onClick: () => onViewFinding(f.checkId)
  }, /*#__PURE__*/React.createElement("span", {
    className: 'brief-action-dot ' + (f.severity || 'medium')
  }), /*#__PURE__*/React.createElement("span", {
    className: "brief-action-name"
  }, f.setting), EFFORT_HUMAN[f.effort] && /*#__PURE__*/React.createElement("span", {
    className: "brief-action-effort"
  }, EFFORT_HUMAN[f.effort]))), /*#__PURE__*/React.createElement("a", {
    className: "brief-actions-more",
    href: "#roadmap",
    onClick: e => {
      e.preventDefault();
      document.getElementById('roadmap')?.scrollIntoView({
        behavior: 'smooth',
        block: 'start'
      });
    }
  }, "See the full remediation plan"));
}
function Briefing({
  onViewFinding,
  onShowCritical,
  onShowQuickWins
}) {
  const [fwId, setFwId] = useState(HEADLINE_FWS[0]);
  const assessedRaw = D.assessedAt || SCORE.CreatedDateTime;
  const assessedDate = assessedRaw ? new Date(assessedRaw) : null;
  const assessedOk = assessedDate && !isNaN(assessedDate.getTime());
  return /*#__PURE__*/React.createElement("section", {
    className: "block",
    id: "briefing"
  }, /*#__PURE__*/React.createElement("div", {
    className: "briefing-header"
  }, /*#__PURE__*/React.createElement("span", {
    className: "briefing-header-org"
  }, TENANT.OrgDisplayName || 'Microsoft 365 tenant'), /*#__PURE__*/React.createElement("span", {
    className: "briefing-header-meta"
  }, assessedOk ? `Assessed ${assessedDate.toLocaleDateString(undefined, {
    year: 'numeric',
    month: 'long',
    day: 'numeric'
  })} · ` : '', FINDINGS.length > 0 || INDICATORS.length === 0 ? `${FINDINGS.length} settings checked` : '', FINDINGS.length > 0 && INDICATORS.length > 0 ? ' · ' : '', INDICATORS.length > 0 ? `${INDICATORS.length} compromise checks` : '')), /*#__PURE__*/React.createElement(HideableBlock, {
    hideKey: "briefing-indicators",
    label: "Compromise check summary"
  }, /*#__PURE__*/React.createElement(BriefingIndicatorAlert, null)), /*#__PURE__*/React.createElement(HideableBlock, {
    hideKey: "briefing-verdict",
    label: "Briefing verdict card"
  }, /*#__PURE__*/React.createElement(BriefingVerdictCard, {
    fwId: fwId,
    setFwId: setFwId
  })), /*#__PURE__*/React.createElement(HideableBlock, {
    hideKey: "briefing-stats",
    label: "Briefing stat tiles"
  }, /*#__PURE__*/React.createElement(BriefingStatRow, {
    onShowCritical: onShowCritical,
    onShowQuickWins: onShowQuickWins
  })), /*#__PURE__*/React.createElement("p", {
    className: "score-disclaimer"
  }, /*#__PURE__*/React.createElement("strong", null, "Assessment scope:"), " Results reflect observed settings against M365-Assess's baseline and best-effort framework mappings. Scores support security improvement and audit preparation; they do not establish overall security or compliance. Validate applicability and alternative implementations against your system's scope, policies, and required evidence."), /*#__PURE__*/React.createElement(HideableBlock, {
    hideKey: "briefing-actions",
    label: "Briefing action list"
  }, /*#__PURE__*/React.createElement(BriefingActions, {
    onViewFinding: onViewFinding
  })));
}

// ======================== Posture hero ========================
function Posture({
  onAreaSelect
}) {
  const score = parseFloat(SCORE.Percentage);
  const avg = parseFloat(SCORE.AverageComparativeScore);
  const scoreAvailable = Number.isFinite(score);
  const avgAvailable = Number.isFinite(avg) && avg > 0;
  const delta = scoreAvailable && avgAvailable ? (score - avg).toFixed(1) : null;
  const deltaPos = delta !== null && parseFloat(delta) >= 0;
  const fail = FINDINGS.filter(f => f.status === 'Fail').length;
  const warn = FINDINGS.filter(f => f.status === 'Warning').length;
  const pass = FINDINGS.filter(f => f.status === 'Pass').length;
  // #1081: only critical findings that still need action. Passed checks and
  // findings with an active assessor decision are not "open".
  const critical = FINDINGS.filter(f => f.severity === 'critical' && isActionableFinding(f)).length;
  const notAssessed = FINDINGS.filter(f => NOT_ASSESSED_STATUSES.has(f.status)).length;

  // A run with no configuration checks and no Secure Score (for example a
  // Compromise-only run) would show only zeros and a misleading permissions note.
  if (FINDINGS.length === 0 && !scoreAvailable) return null;
  return /*#__PURE__*/React.createElement("section", {
    className: "block",
    id: "posture"
  }, /*#__PURE__*/React.createElement("div", {
    className: "posture-grid"
  }, /*#__PURE__*/React.createElement(HideableBlock, {
    hideKey: "posture-score-card",
    label: "Microsoft Secure Score card"
  }, scoreAvailable ? /*#__PURE__*/React.createElement("div", {
    className: "score-card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "score-eyebrow"
  }, "Microsoft Secure Score"), /*#__PURE__*/React.createElement("div", {
    className: "score-headline"
  }, /*#__PURE__*/React.createElement("span", {
    className: "score-num"
  }, score.toFixed(1)), /*#__PURE__*/React.createElement("span", {
    className: "score-denom"
  }, "/ 100%"), delta !== null && /*#__PURE__*/React.createElement("span", {
    className: 'score-delta ' + (deltaPos ? '' : 'neg')
  }, deltaPos ? '▲' : '▼', " ", Math.abs(parseFloat(delta)), " pts vs peers")), /*#__PURE__*/React.createElement("div", {
    className: "score-label"
  }, fmt(SCORE.CurrentScore), " of ", fmt(SCORE.MaxScore), " points achieved.", avgAvailable && ` Peer average is ${avg.toFixed(1)}%.`), /*#__PURE__*/React.createElement("div", {
    className: "score-bar"
  }, /*#__PURE__*/React.createElement("span", {
    style: {
      width: score + '%'
    }
  }), avgAvailable && /*#__PURE__*/React.createElement("div", {
    className: "bench",
    style: {
      left: avg + '%'
    },
    title: `Peer avg ${avg}%`
  })), /*#__PURE__*/React.createElement("div", {
    className: "score-footnote"
  }, /*#__PURE__*/React.createElement("span", null, "0"), avgAvailable && /*#__PURE__*/React.createElement("span", null, "Peer avg · ", avg.toFixed(1), "%"), /*#__PURE__*/React.createElement("span", null, "100")), /*#__PURE__*/React.createElement(Sparkline, {
    scores: D.score,
    avg: avg
  }), SCORE.MicrosoftScore != null && SCORE.CustomerScore != null && SCORE.MicrosoftScore > 0 && /*#__PURE__*/React.createElement("div", {
    className: "score-split"
  }, /*#__PURE__*/React.createElement("div", {
    className: "score-split-item"
  }, /*#__PURE__*/React.createElement("div", {
    className: "score-split-label"
  }, "Microsoft-managed"), /*#__PURE__*/React.createElement("div", {
    className: "score-split-value"
  }, fmt(SCORE.MicrosoftScore), " pts")), /*#__PURE__*/React.createElement("div", {
    className: "score-split-item"
  }, /*#__PURE__*/React.createElement("div", {
    className: "score-split-label"
  }, "Customer-earned"), /*#__PURE__*/React.createElement("div", {
    className: "score-split-value"
  }, fmt(SCORE.CustomerScore), " pts"))), /*#__PURE__*/React.createElement("div", {
    className: "score-disclaimer"
  }, "Microsoft refreshes Secure Score on a delay — recent configuration changes can take up to 24 hours to reflect. The score above reflects Microsoft's last published value at assessment time, not the live tenant state.")) : /*#__PURE__*/React.createElement("div", {
    className: "score-card score-card--unavailable"
  }, /*#__PURE__*/React.createElement("div", {
    className: "score-eyebrow"
  }, "Microsoft Secure Score"), /*#__PURE__*/React.createElement("div", {
    className: "score-unavailable"
  }, "Secure Score unavailable for this run. The SecurityEvents.Read.All permission may not have been granted at collection time."))), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("div", {
    className: "kpi-strip",
    style: {
      marginBottom: 10
    }
  }, /*#__PURE__*/React.createElement(HideableBlock, {
    hideKey: "kpi-critical",
    label: "Critical findings KPI"
  }, /*#__PURE__*/React.createElement("div", {
    className: 'kpi ' + (critical ? 'bad' : 'good')
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi-label"
  }, "Critical findings"), /*#__PURE__*/React.createElement("div", {
    className: "kpi-value"
  }, critical, /*#__PURE__*/React.createElement("span", {
    className: "kpi-suffix"
  }, "open")), /*#__PURE__*/React.createElement("div", {
    className: "kpi-hint"
  }, "Critical-severity checks that failed or need review"), /*#__PURE__*/React.createElement("div", {
    className: "tiny-bar"
  }, /*#__PURE__*/React.createElement("span", {
    style: {
      width: Math.min(100, critical * 15) + '%',
      background: 'var(--danger)'
    }
  })))), /*#__PURE__*/React.createElement(HideableBlock, {
    hideKey: "kpi-fails",
    label: "Fails KPI"
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi bad"
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi-label"
  }, "Fails"), /*#__PURE__*/React.createElement("div", {
    className: "kpi-value"
  }, fail), /*#__PURE__*/React.createElement("div", {
    className: "kpi-hint"
  }, "of ", scoreDenom(FINDINGS), " scored checks"), /*#__PURE__*/React.createElement("div", {
    className: "tiny-bar"
  }, /*#__PURE__*/React.createElement("span", {
    style: {
      width: pct(fail, scoreDenom(FINDINGS)) + '%',
      background: 'var(--danger)'
    }
  })))), /*#__PURE__*/React.createElement(HideableBlock, {
    hideKey: "kpi-warnings",
    label: "Warnings KPI"
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi warn"
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi-label"
  }, "Warnings"), /*#__PURE__*/React.createElement("div", {
    className: "kpi-value"
  }, warn), /*#__PURE__*/React.createElement("div", {
    className: "kpi-hint"
  }, "Review & harden"), /*#__PURE__*/React.createElement("div", {
    className: "tiny-bar"
  }, /*#__PURE__*/React.createElement("span", {
    style: {
      width: pct(warn, scoreDenom(FINDINGS)) + '%',
      background: 'var(--warn)'
    }
  })))), /*#__PURE__*/React.createElement(HideableBlock, {
    hideKey: "kpi-passing",
    label: "Passing KPI"
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi good"
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi-label"
  }, "Passing"), /*#__PURE__*/React.createElement("div", {
    className: "kpi-value"
  }, pass), /*#__PURE__*/React.createElement("div", {
    className: "kpi-hint"
  }, "Controls validated"), /*#__PURE__*/React.createElement("div", {
    className: "tiny-bar"
  }, /*#__PURE__*/React.createElement("span", {
    style: {
      width: pct(pass, scoreDenom(FINDINGS)) + '%',
      background: 'var(--success)'
    }
  })))), notAssessed > 0 && /*#__PURE__*/React.createElement(HideableBlock, {
    hideKey: "kpi-notassessed",
    label: "Not assessed KPI"
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi",
    title: NOT_ASSESSED_TIP
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi-label"
  }, "Not assessed"), /*#__PURE__*/React.createElement("div", {
    className: "kpi-value"
  }, notAssessed), /*#__PURE__*/React.createElement("div", {
    className: "kpi-hint"
  }, "Skipped, no data, N/A, or unlicensed"), /*#__PURE__*/React.createElement("div", {
    className: "tiny-bar"
  }, /*#__PURE__*/React.createElement("span", {
    style: {
      width: pct(notAssessed, FINDINGS.length) + '%',
      background: 'var(--muted)'
    }
  }))))), /*#__PURE__*/React.createElement(MFABreakdown, null))), /*#__PURE__*/React.createElement(HideableBlock, {
    hideKey: "posture-tiles",
    label: "Posture by area tiles"
  }, /*#__PURE__*/React.createElement(PostureTiles, {
    onAreaSelect: onAreaSelect
  })));
}
function Sparkline({
  scores,
  avg
}) {
  // Graph returns newest-first; reverse to chronological for left→right chart
  const raw = (scores || []).map(s => parseFloat(s.Percentage) || 0).filter(v => v > 0).reverse();
  if (raw.length < 2) return null;

  // Sample down to ≤12 evenly-spaced points to keep the SVG uncluttered
  const n = Math.min(raw.length, 12);
  const pts = n === raw.length ? raw : Array.from({
    length: n
  }, (_, i) => raw[Math.round(i * (raw.length - 1) / (n - 1))]);
  const label = raw.length >= 150 ? '6 MO TREND' : raw.length >= 60 ? '2 MO TREND' : raw.length >= 14 ? '2 WK TREND' : 'RECENT TREND';
  const W = 260,
    H = 50,
    pad = 4;
  const min = Math.min(...pts, avg) - 2,
    max = Math.max(...pts, avg) + 2;
  const sx = i => pad + i / (pts.length - 1) * (W - pad * 2);
  const sy = v => pad + (1 - (v - min) / (max - min)) * (H - pad * 2);
  const d = pts.map((p, i) => `${i ? 'L' : 'M'}${sx(i).toFixed(1)},${sy(p).toFixed(1)}`).join(' ');
  const area = d + ` L ${sx(pts.length - 1)},${H - pad} L ${sx(0)},${H - pad} Z`;
  return /*#__PURE__*/React.createElement("div", {
    className: "score-sparkline"
  }, /*#__PURE__*/React.createElement("svg", {
    viewBox: `0 0 ${W} ${H}`,
    width: "100%",
    height: H,
    preserveAspectRatio: "none"
  }, /*#__PURE__*/React.createElement("defs", null, /*#__PURE__*/React.createElement("linearGradient", {
    id: "sparkfill",
    x1: "0",
    x2: "0",
    y1: "0",
    y2: "1"
  }, /*#__PURE__*/React.createElement("stop", {
    offset: "0%",
    stopColor: "var(--accent)",
    stopOpacity: ".28"
  }), /*#__PURE__*/React.createElement("stop", {
    offset: "100%",
    stopColor: "var(--accent)",
    stopOpacity: "0"
  }))), /*#__PURE__*/React.createElement("line", {
    x1: pad,
    x2: W - pad,
    y1: sy(avg),
    y2: sy(avg),
    stroke: "var(--muted)",
    strokeDasharray: "2 3",
    opacity: ".5"
  }), /*#__PURE__*/React.createElement("path", {
    d: area,
    fill: "url(#sparkfill)"
  }), /*#__PURE__*/React.createElement("path", {
    d: d,
    fill: "none",
    stroke: "var(--accent)",
    strokeWidth: "1.8",
    strokeLinejoin: "round",
    strokeLinecap: "round"
  }), pts.map((p, i) => /*#__PURE__*/React.createElement("circle", {
    key: i,
    cx: sx(i),
    cy: sy(p),
    r: i === pts.length - 1 ? 3 : 1.5,
    fill: i === pts.length - 1 ? 'var(--accent)' : 'var(--surface)',
    stroke: "var(--accent)",
    strokeWidth: "1.5"
  })), /*#__PURE__*/React.createElement("text", {
    x: W - pad,
    y: H - pad,
    textAnchor: "end",
    fontSize: "9",
    fill: "var(--muted)",
    fontFamily: "var(--font-mono)"
  }, label)));
}

// ======================== TrendChart (assessment-to-assessment #642) ========================
function TrendChart() {
  const {
    open,
    headProps
  } = useCollapsibleSection();
  const trend = D.trendData;
  // Issue #750: Posture trend is opt-in. Renders only when the assessment was
  // run with -IncludeTrend (which propagates to D.trendOptIn) AND there are
  // enough snapshots for a meaningful chart.
  if (!D.trendOptIn) return null;
  if (!trend || trend.length < 2) return null;

  // One line per status track (Pass / Warn / Fail) — most informative triple for a quick read.
  // Review / Info / Skipped omitted to keep the chart legible; users who want detail can open
  // Compare-M365Baseline for a pairwise drill-down.
  const tracks = [{
    key: 'pass',
    label: 'Pass',
    color: 'var(--success)'
  }, {
    key: 'warn',
    label: 'Warn',
    color: 'var(--warn)'
  }, {
    key: 'fail',
    label: 'Fail',
    color: 'var(--danger)'
  }];
  const W = 880,
    H = 160,
    padL = 40,
    padR = 12,
    padT = 14,
    padB = 28;
  const innerW = W - padL - padR,
    innerH = H - padT - padB;
  const maxVal = Math.max(...trend.flatMap(s => tracks.map(t => s[t.key] || 0)), 10);
  // Round up to nearest "nice" value for y-axis (multiples of 10, 25, 50, 100)
  const niceMax = maxVal <= 20 ? Math.ceil(maxVal / 5) * 5 : maxVal <= 50 ? Math.ceil(maxVal / 10) * 10 : maxVal <= 200 ? Math.ceil(maxVal / 25) * 25 : Math.ceil(maxVal / 50) * 50;
  const sx = i => padL + i / (trend.length - 1) * innerW;
  const sy = v => padT + (1 - v / niceMax) * innerH;
  const first = new Date(trend[0].savedAt);
  const last = new Date(trend[trend.length - 1].savedAt);
  const daysSpan = Math.round((last - first) / (1000 * 60 * 60 * 24));

  // Y-axis gridlines (3 intermediate + 0 + max)
  const yTicks = [0, 0.25, 0.5, 0.75, 1].map(t => niceMax * t);
  return /*#__PURE__*/React.createElement("section", {
    className: "block",
    id: "trend"
  }, /*#__PURE__*/React.createElement("div", headProps, /*#__PURE__*/React.createElement("span", {
    className: "eyebrow"
  }, "01b · Trend"), /*#__PURE__*/React.createElement("h2", null, "Posture trend"), /*#__PURE__*/React.createElement("span", {
    className: "trend-subtitle"
  }, trend.length, " snapshots · ", daysSpan, " day", daysSpan === 1 ? '' : 's', " span"), /*#__PURE__*/React.createElement("span", {
    className: "section-chevron",
    "aria-hidden": "true"
  }, open ? '▾' : '▸'), /*#__PURE__*/React.createElement("div", {
    className: "hr"
  })), open && /*#__PURE__*/React.createElement("div", {
    className: "trend-chart-wrap"
  }, /*#__PURE__*/React.createElement("svg", {
    viewBox: `0 0 ${W} ${H}`,
    width: "100%",
    preserveAspectRatio: "xMidYMid meet",
    className: "trend-chart"
  }, yTicks.map((v, i) => /*#__PURE__*/React.createElement("g", {
    key: i
  }, /*#__PURE__*/React.createElement("line", {
    x1: padL,
    x2: W - padR,
    y1: sy(v),
    y2: sy(v),
    stroke: "var(--border)",
    strokeDasharray: i === 0 ? '' : '2 3',
    opacity: i === 0 ? 0.9 : 0.4
  }), /*#__PURE__*/React.createElement("text", {
    x: padL - 6,
    y: sy(v) + 3,
    textAnchor: "end",
    fontSize: "10",
    fill: "var(--muted)",
    fontFamily: "var(--font-mono)"
  }, v))), trend.map((s, i) => {
    const tickLabel = s.label || new Date(s.savedAt).toLocaleDateString();
    const rotate = trend.length > 5;
    return /*#__PURE__*/React.createElement("text", {
      key: i,
      x: sx(i),
      y: H - padB + 16,
      textAnchor: rotate ? 'end' : 'middle',
      transform: rotate ? `rotate(-30 ${sx(i)} ${H - padB + 16})` : '',
      fontSize: "10",
      fill: "var(--muted)",
      fontFamily: "var(--font-mono)"
    }, tickLabel.length > 14 ? tickLabel.slice(0, 13) + '…' : tickLabel);
  }), tracks.map(t => {
    const pts = trend.map((s, i) => `${i ? 'L' : 'M'}${sx(i).toFixed(1)},${sy(s[t.key] || 0).toFixed(1)}`).join(' ');
    return /*#__PURE__*/React.createElement("path", {
      key: t.key,
      d: pts,
      fill: "none",
      stroke: t.color,
      strokeWidth: "2",
      strokeLinejoin: "round",
      strokeLinecap: "round"
    });
  }), trend.map((s, i) => tracks.map(t => /*#__PURE__*/React.createElement("circle", {
    key: `${i}-${t.key}`,
    cx: sx(i),
    cy: sy(s[t.key] || 0),
    r: "3.2",
    fill: "var(--surface)",
    stroke: t.color,
    strokeWidth: "1.8"
  }, /*#__PURE__*/React.createElement("title", null, `${s.label || new Date(s.savedAt).toLocaleDateString()} · ${t.label}: ${s[t.key] || 0} of ${s.total}`))))), /*#__PURE__*/React.createElement("div", {
    className: "trend-legend"
  }, tracks.map(t => /*#__PURE__*/React.createElement("span", {
    key: t.key,
    className: "trend-legend-item"
  }, /*#__PURE__*/React.createElement("span", {
    className: "trend-legend-swatch",
    style: {
      background: t.color
    }
  }), /*#__PURE__*/React.createElement("span", null, t.label))))));
}
function MFABreakdown() {
  const s = MFA_STATS;
  // total already leaves out accounts that cannot do MFA (disabled, directory sync)
  const denomH = s.total;
  return /*#__PURE__*/React.createElement("div", {
    className: "mfa-breakdown"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("div", {
    className: "lbl"
  }, "Phish-resistant"), /*#__PURE__*/React.createElement("div", {
    className: "val"
  }, s.phishResistant, /*#__PURE__*/React.createElement("small", null, " of ", fmt(s.total), " users")), /*#__PURE__*/React.createElement("div", {
    className: "prog"
  }, /*#__PURE__*/React.createElement("i", {
    className: "pr-good",
    style: {
      width: pct(s.phishResistant, denomH) + '%'
    }
  }))), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("div", {
    className: "lbl"
  }, "Standard MFA"), /*#__PURE__*/React.createElement("div", {
    className: "val"
  }, s.standard), /*#__PURE__*/React.createElement("div", {
    className: "prog"
  }, /*#__PURE__*/React.createElement("i", {
    className: "pr-ok",
    style: {
      width: pct(s.standard, denomH) + '%'
    }
  }))), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("div", {
    className: "lbl"
  }, "Weak / SMS"), /*#__PURE__*/React.createElement("div", {
    className: "val"
  }, s.weak), /*#__PURE__*/React.createElement("div", {
    className: "prog"
  }, /*#__PURE__*/React.createElement("i", {
    className: "pr-mid",
    style: {
      width: pct(s.weak, denomH) * 8 + '%'
    }
  }))), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("div", {
    className: "lbl"
  }, "No MFA"), /*#__PURE__*/React.createElement("div", {
    className: "val"
  }, s.none), /*#__PURE__*/React.createElement("div", {
    className: "prog"
  }, /*#__PURE__*/React.createElement("i", {
    className: "pr-bad",
    style: {
      width: pct(s.none, denomH) + '%'
    }
  }))));
}

// ======================== DNS auth panel (replaces flat Appendix table) ========================
function DnsAuthPanel() {
  const dns = D.dns || [];
  if (!dns.length) return null;
  const spfPass = dns.filter(r => r.SPF && !r.SPF.includes('Not')).length;
  const dkimPass = dns.filter(r => r.DKIMStatus === 'OK').length;
  const dmarcEnf = dns.filter(r => r.DMARCPolicy === 'reject' || r.DMARCPolicy === 'quarantine').length;
  const dmarcNone = dns.filter(r => r.DMARCPolicy && r.DMARCPolicy.includes('none')).length;
  const dmarcMiss = dns.filter(r => !r.DMARC || r.DMARC.includes('Not') || !r.DMARCPolicy).length;
  const n = dns.length;
  const statCards = [{
    label: 'SPF',
    pass: spfPass,
    total: n,
    tip: 'Sender Policy Framework: lists the servers allowed to send mail for the domain'
  }, {
    label: 'DKIM',
    pass: dkimPass,
    total: n,
    tip: 'DomainKeys Identified Mail: cryptographically signs outbound mail so receivers can verify it'
  }, {
    label: 'DMARC enforced',
    pass: dmarcEnf,
    total: n,
    tip: 'Domain-based Message Authentication, Reporting & Conformance: tells receivers to reject or quarantine mail that fails SPF/DKIM'
  }];
  const policyClass = p => p === 'reject' || p === 'quarantine' ? 'pass' : p && p.includes('none') ? 'warn' : 'fail';
  const risks = [n - spfPass > 0 && {
    cls: 'fail',
    msg: `${n - spfPass} domain${n - spfPass !== 1 ? 's' : ''} missing SPF`
  }, dmarcNone > 0 && {
    cls: 'warn',
    msg: `${dmarcNone} domain${dmarcNone !== 1 ? 's' : ''} with DMARC p=none`
  }, dmarcMiss > 0 && {
    cls: 'fail',
    msg: `${dmarcMiss} domain${dmarcMiss !== 1 ? 's' : ''} missing DMARC`
  }, n - dkimPass > 0 && {
    cls: 'warn',
    msg: `${n - dkimPass} domain${n - dkimPass !== 1 ? 's' : ''} missing DKIM`
  }].filter(Boolean);
  return /*#__PURE__*/React.createElement("div", {
    className: "card dns-auth-panel",
    style: {
      gridColumn: '1 / -1',
      marginTop: 14
    }
  }, /*#__PURE__*/React.createElement("div", {
    className: "dns-panel-label"
  }, "Email authentication posture"), /*#__PURE__*/React.createElement("div", {
    className: "dns-panel-explainer"
  }, "SPF, DKIM, and DMARC are DNS records that prove mail really came from your domain, and tell receiving servers what to do with mail that fails the check."), /*#__PURE__*/React.createElement("div", {
    className: "dns-stat-row"
  }, statCards.map(s => /*#__PURE__*/React.createElement("div", {
    key: s.label,
    className: "dns-stat-card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "dns-stat-label",
    title: s.tip
  }, s.label), /*#__PURE__*/React.createElement("div", {
    className: "dns-stat-val"
  }, s.pass, /*#__PURE__*/React.createElement("span", null, " of ", s.total)), /*#__PURE__*/React.createElement("div", {
    className: "dns-stat-bar dns-stat-bar-segments"
  }, Array.from({
    length: s.total
  }).map((_, i) => /*#__PURE__*/React.createElement("span", {
    key: i,
    className: i < s.pass ? 'seg seg-pass' : 'seg seg-fail'
  }))))), /*#__PURE__*/React.createElement("div", {
    className: "dns-stat-card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "dns-stat-label"
  }, "DMARC policy mix"), /*#__PURE__*/React.createElement("div", {
    className: "dns-policy-chips"
  }, dmarcEnf > 0 && /*#__PURE__*/React.createElement("span", {
    className: "dns-policy-chip pass"
  }, dmarcEnf, " enforced"), dmarcNone > 0 && /*#__PURE__*/React.createElement("span", {
    className: "dns-policy-chip warn"
  }, dmarcNone, " monitor"), dmarcMiss > 0 && /*#__PURE__*/React.createElement("span", {
    className: "dns-policy-chip fail"
  }, dmarcMiss, " missing")))), /*#__PURE__*/React.createElement("table", {
    className: "dns-domain-table"
  }, /*#__PURE__*/React.createElement("thead", null, /*#__PURE__*/React.createElement("tr", null, /*#__PURE__*/React.createElement("th", null, "Domain"), /*#__PURE__*/React.createElement("th", {
    style: {
      textAlign: 'center'
    }
  }, "SPF"), /*#__PURE__*/React.createElement("th", {
    style: {
      textAlign: 'center'
    }
  }, "DMARC"), /*#__PURE__*/React.createElement("th", {
    style: {
      textAlign: 'center'
    }
  }, "Policy"), /*#__PURE__*/React.createElement("th", {
    style: {
      textAlign: 'center'
    }
  }, "DKIM"))), /*#__PURE__*/React.createElement("tbody", null, dns.map((r, i) => /*#__PURE__*/React.createElement("tr", {
    key: i
  }, /*#__PURE__*/React.createElement("td", {
    className: "dns-domain-name"
  }, r.Domain), /*#__PURE__*/React.createElement("td", {
    style: {
      textAlign: 'center'
    }
  }, /*#__PURE__*/React.createElement(StatusDot, {
    ok: r.SPF && !r.SPF.includes('Not')
  })), /*#__PURE__*/React.createElement("td", {
    style: {
      textAlign: 'center'
    }
  }, /*#__PURE__*/React.createElement(StatusDot, {
    ok: r.DMARC && !r.DMARC.includes('Not')
  })), /*#__PURE__*/React.createElement("td", {
    style: {
      textAlign: 'center'
    }
  }, /*#__PURE__*/React.createElement("span", {
    className: 'dns-policy-chip ' + policyClass(r.DMARCPolicy)
  }, r.DMARCPolicy || 'missing')), /*#__PURE__*/React.createElement("td", {
    style: {
      textAlign: 'center'
    }
  }, /*#__PURE__*/React.createElement(StatusDot, {
    ok: r.DKIMStatus === 'OK'
  })))))), risks.length > 0 && /*#__PURE__*/React.createElement("div", {
    className: "dns-risks"
  }, risks.map((r, i) => /*#__PURE__*/React.createElement("span", {
    key: i,
    className: 'dns-risk-chip ' + r.cls
  }, "⚠ ", r.msg))));
}

// ======================== Intune category grid ========================
function IntuneCategoryGrid() {
  const intune = FINDINGS.filter(f => f.domain === 'Intune');
  if (!intune.length) return null;
  const CATS = [{
    id: 'COMPLIANCE',
    label: 'Device Compliance',
    re: /^INTUNE-COMPLIANCE/
  }, {
    id: 'DEVICE',
    label: 'Device Config',
    re: /^INTUNE-DEVICE/
  }, {
    id: 'CONFIG',
    label: 'Config Profiles',
    re: /^INTUNE-CONFIG/
  }, {
    id: 'APP',
    label: 'App Protection',
    re: /^INTUNE-APP/
  }, {
    id: 'SECURITY',
    label: 'Security Baselines',
    re: /^INTUNE-SECURITY/
  }, {
    id: 'VPN',
    label: 'VPN / Network',
    re: /^INTUNE-(VPN|WIFI|REMOTE)/
  }, {
    id: 'MEDIA',
    label: 'Removable Media',
    re: /^INTUNE-REMOVABLEMEDIA/
  }, {
    id: 'ENROLLMENT',
    label: 'Enrollment',
    re: /^INTUNE-(ENROLLMENT|ENROLL|INVENTORY|AUTODISC)/
  }, {
    id: 'ENCRYPTION',
    label: 'Encryption',
    re: /^INTUNE-(ENCRYPTION|MOBILEENCRYPT|FIPS)/
  }, {
    id: 'ADMINOPS',
    label: 'Admin & Updates',
    re: /^INTUNE-(RBAC|MAA|WIPEAUDIT|UPDATE|MOBILECODE|PORTSTORAGE)/
  }];
  const buckets = CATS.map(cat => {
    const fs = intune.filter(f => cat.re.test(f.checkId));
    if (!fs.length) return null;
    const pass = fs.filter(f => f.status === 'Pass').length;
    const fail = fs.filter(f => f.status === 'Fail').length;
    const warn = fs.filter(f => f.status === 'Warning').length;
    return {
      ...cat,
      fs,
      pass,
      fail,
      warn,
      score: pct(pass, scoreDenom(fs))
    };
  }).filter(Boolean);
  const seen = new Set(buckets.flatMap(b => b.fs.map(f => f.checkId)));
  const other = intune.filter(f => !seen.has(f.checkId));
  if (other.length) {
    const pass = other.filter(f => f.status === 'Pass').length;
    buckets.push({
      id: 'OTHER',
      label: 'Other',
      fs: other,
      pass,
      fail: other.filter(f => f.status === 'Fail').length,
      warn: other.filter(f => f.status === 'Warning').length,
      score: pct(pass, scoreDenom(other))
    });
  }
  return /*#__PURE__*/React.createElement("div", {
    className: "intune-cat-section"
  }, /*#__PURE__*/React.createElement("div", {
    className: "panel-sublabel"
  }, "Intune coverage by category"), /*#__PURE__*/React.createElement("div", {
    className: "intune-category-grid"
  }, buckets.map(b => /*#__PURE__*/React.createElement("div", {
    key: b.id,
    className: 'intune-cat-card' + (b.fail > 0 ? ' has-fail' : b.warn > 0 ? ' has-warn' : ' all-pass')
  }, /*#__PURE__*/React.createElement("div", {
    className: "icat-label"
  }, b.label), /*#__PURE__*/React.createElement("div", {
    className: "icat-score"
  }, b.score, /*#__PURE__*/React.createElement("span", {
    className: "icat-pct"
  }, "%")), /*#__PURE__*/React.createElement("div", {
    className: "icat-meta"
  }, b.pass, " pass · ", b.fail, " fail · ", b.fs.length, " checks"), /*#__PURE__*/React.createElement("div", {
    className: "dc-bar",
    style: {
      height: 4,
      marginTop: 6
    }
  }, b.pass > 0 && /*#__PURE__*/React.createElement("i", {
    className: "pass-seg",
    style: {
      flex: b.pass
    }
  }), b.warn > 0 && /*#__PURE__*/React.createElement("i", {
    className: "warn-seg",
    style: {
      flex: b.warn
    }
  }), b.fail > 0 && /*#__PURE__*/React.createElement("i", {
    className: "fail-seg",
    style: {
      flex: b.fail
    }
  }))))));
}

// ======================== Mailbox summary panel ========================
// #1085: every mailbox type that is present, so the parts add up to the total.
// "other" covers types the collector does not break out (for example discovery
// search mailboxes).
function mailboxBreakdown(mb) {
  const n = k => parseInt(mb[k] || 0, 10) || 0;
  const parts = [[n('UserMailboxes'), 'user'], [n('SharedMailboxes'), 'shared'], [n('RoomMailboxes'), 'room'], [n('EquipmentMailboxes'), 'equipment']];
  const other = n('TotalMailboxes') - parts.reduce((a, [v]) => a + v, 0);
  if (other > 0) parts.push([other, 'other']);
  return parts.filter(([v], i) => i < 2 || v > 0).map(([v, label]) => `${fmt(v)} ${label}`).join(' · ');
}
function MailboxSummaryPanel() {
  const mb = D.mailboxSummary || {};
  const mf = D.mailflowStats || {};
  if (!mb.TotalMailboxes) return null;
  const total = mb.TotalMailboxes || 0;
  return /*#__PURE__*/React.createElement("div", {
    className: "domain-sub-panel"
  }, /*#__PURE__*/React.createElement("div", {
    className: "panel-sublabel"
  }, "Exchange Online · mailbox estate"), /*#__PURE__*/React.createElement("div", {
    className: "kpi-strip",
    style: {
      flexWrap: 'wrap'
    }
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi"
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi-label"
  }, "Total mailboxes"), /*#__PURE__*/React.createElement("div", {
    className: "kpi-value"
  }, fmt(total)), /*#__PURE__*/React.createElement("div", {
    className: "kpi-hint"
  }, mailboxBreakdown(mb)), /*#__PURE__*/React.createElement("div", {
    className: "tiny-bar"
  }, /*#__PURE__*/React.createElement("span", {
    style: {
      width: '100%',
      background: 'var(--accent-muted,var(--accent))'
    }
  }))), mb.SharedMailboxes > 0 && /*#__PURE__*/React.createElement("div", {
    className: "kpi"
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi-label"
  }, "Shared mailboxes"), /*#__PURE__*/React.createElement("div", {
    className: "kpi-value"
  }, fmt(mb.SharedMailboxes)), /*#__PURE__*/React.createElement("div", {
    className: "kpi-hint"
  }, pct(mb.SharedMailboxes, total), "% of estate"), /*#__PURE__*/React.createElement("div", {
    className: "tiny-bar"
  }, /*#__PURE__*/React.createElement("span", {
    style: {
      width: pct(mb.SharedMailboxes, total) + '%'
    }
  }))), mf.transportRules != null && /*#__PURE__*/React.createElement("div", {
    className: 'kpi' + (mf.transportRules > 10 ? ' warn' : '')
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi-label"
  }, "Transport rules"), /*#__PURE__*/React.createElement("div", {
    className: "kpi-value"
  }, fmt(mf.transportRules)), /*#__PURE__*/React.createElement("div", {
    className: "kpi-hint"
  }, "active rules"), /*#__PURE__*/React.createElement("div", {
    className: "tiny-bar"
  }, /*#__PURE__*/React.createElement("span", {
    style: {
      width: Math.min(100, mf.transportRules * 8) + '%',
      background: mf.transportRules > 10 ? 'var(--warn)' : 'var(--success)'
    }
  }))), mf.inboundConnectors != null && /*#__PURE__*/React.createElement("div", {
    className: "kpi"
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi-label"
  }, "Mail connectors"), /*#__PURE__*/React.createElement("div", {
    className: "kpi-value"
  }, fmt((mf.inboundConnectors || 0) + (mf.outboundConnectors || 0))), /*#__PURE__*/React.createElement("div", {
    className: "kpi-hint"
  }, mf.inboundConnectors || 0, " in · ", mf.outboundConnectors || 0, " out"), /*#__PURE__*/React.createElement("div", {
    className: "tiny-bar"
  }, /*#__PURE__*/React.createElement("span", {
    style: {
      width: Math.min(100, ((mf.inboundConnectors || 0) + (mf.outboundConnectors || 0)) * 20) + '%'
    }
  })))));
}

// ======================== SharePoint summary panel ========================
function SharePointSummaryPanel() {
  const spo = FINDINGS.filter(f => f.domain === 'SharePoint & OneDrive');
  if (!spo.length) return null;
  const pass = spo.filter(f => f.status === 'Pass').length;
  const fail = spo.filter(f => f.status === 'Fail').length;
  const warn = spo.filter(f => f.status === 'Warning').length;
  const cfg = D.sharepointConfig || {};
  const sharingLevel = cfg.SharingLevel;
  const sharingColor = sharingLevel === 'Disabled' ? 'var(--success-text)' : sharingLevel?.includes('ExternalUserAndGuestSharing') || sharingLevel === 'Anyone' ? 'var(--danger-text)' : sharingLevel ? 'var(--warn-text,var(--warn))' : 'var(--muted)';
  const SEV_ORDER = {
    critical: 4,
    high: 3,
    medium: 2,
    low: 1
  };
  const topFails = spo.filter(f => f.status === 'Fail').sort((a, b) => (SEV_ORDER[b.severity] || 0) - (SEV_ORDER[a.severity] || 0)).slice(0, 3);
  return /*#__PURE__*/React.createElement("div", {
    className: "domain-sub-panel"
  }, /*#__PURE__*/React.createElement("div", {
    className: "panel-sublabel"
  }, "SharePoint & OneDrive posture"), /*#__PURE__*/React.createElement("div", {
    className: "spo-summary-row"
  }, /*#__PURE__*/React.createElement("div", {
    className: "spo-stat-card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi-label"
  }, "Pass rate"), /*#__PURE__*/React.createElement("div", {
    className: "kpi-value"
  }, pct(pass, scoreDenom(spo)), /*#__PURE__*/React.createElement("span", {
    style: {
      fontSize: 14
    }
  }, "%")), /*#__PURE__*/React.createElement("div", {
    className: "kpi-hint"
  }, pass, " of ", scoreDenom(spo), " scored checks"), /*#__PURE__*/React.createElement("div", {
    className: "tiny-bar"
  }, /*#__PURE__*/React.createElement("span", {
    style: {
      width: pct(pass, scoreDenom(spo)) + '%',
      background: 'var(--success)'
    }
  }))), /*#__PURE__*/React.createElement("div", {
    className: 'spo-stat-card' + (fail > 0 ? ' spo-stat-bad' : '')
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi-label"
  }, "Failures"), /*#__PURE__*/React.createElement("div", {
    className: "kpi-value"
  }, fail), /*#__PURE__*/React.createElement("div", {
    className: "kpi-hint"
  }, warn, " warnings"), /*#__PURE__*/React.createElement("div", {
    className: "tiny-bar"
  }, /*#__PURE__*/React.createElement("span", {
    style: {
      width: pct(fail, scoreDenom(spo)) + '%',
      background: 'var(--danger)'
    }
  }))), sharingLevel && /*#__PURE__*/React.createElement("div", {
    className: "spo-stat-card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi-label"
  }, "External sharing"), /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 12,
      fontWeight: 600,
      color: sharingColor,
      marginTop: 6,
      lineHeight: 1.3
    }
  }, sharingLevel)), cfg.OneDriveSharingLevel && /*#__PURE__*/React.createElement("div", {
    className: "spo-stat-card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi-label"
  }, "OneDrive sharing"), /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 12,
      fontWeight: 600,
      color: 'var(--text-soft)',
      marginTop: 6,
      lineHeight: 1.3
    }
  }, cfg.OneDriveSharingLevel))), topFails.length > 0 && /*#__PURE__*/React.createElement("div", {
    className: "spo-top-fails"
  }, /*#__PURE__*/React.createElement("div", {
    className: "spo-top-fails-label"
  }, "Top gaps"), topFails.map((f, i) => /*#__PURE__*/React.createElement("div", {
    key: i,
    className: "spo-fail-row"
  }, /*#__PURE__*/React.createElement("span", {
    className: 'sev-badge ' + f.severity
  }, /*#__PURE__*/React.createElement("span", {
    className: "bar"
  }, /*#__PURE__*/React.createElement("i", null), /*#__PURE__*/React.createElement("i", null), /*#__PURE__*/React.createElement("i", null), /*#__PURE__*/React.createElement("i", null)), /*#__PURE__*/React.createElement("span", null, SEV_LABEL[f.severity])), /*#__PURE__*/React.createElement("span", {
    className: "spo-fail-name"
  }, f.setting)))));
}

// ======================== AD / Hybrid panel ========================
function AdHybridPanel() {
  const ad = D.adHybrid;
  if (!ad) return null;
  const adFindings = FINDINGS.filter(f => f.domain === 'Active Directory');
  const pass = adFindings.filter(f => f.status === 'Pass').length;
  const fail = adFindings.filter(f => f.status === 'Fail').length;
  const syncOk = ad.syncEnabled;
  const phsOk = ad.pwHashSync;
  const phsUnknown = phsOk === null || phsOk === undefined;
  const syncColor = syncOk ? 'var(--success-text)' : 'var(--danger-text)';
  const phsColor = phsUnknown ? 'var(--warn-text)' : phsOk ? 'var(--success-text)' : 'var(--danger-text)';
  const fmtDate = d => {
    if (!d) return 'Unknown';
    try {
      return new Date(d).toLocaleDateString(undefined, {
        year: 'numeric',
        month: 'short',
        day: 'numeric'
      });
    } catch {
      return d;
    }
  };
  const SEV_ORDER = {
    critical: 4,
    high: 3,
    medium: 2,
    low: 1
  };
  const topFails = adFindings.filter(f => f.status === 'Fail').sort((a, b) => (SEV_ORDER[b.severity] || 0) - (SEV_ORDER[a.severity] || 0)).slice(0, 3);
  return /*#__PURE__*/React.createElement("div", {
    className: "domain-sub-panel"
  }, /*#__PURE__*/React.createElement("div", {
    className: "panel-sublabel"
  }, "Active Directory · hybrid posture", ad.entraOnly && /*#__PURE__*/React.createElement("span", {
    className: "kpi-hint",
    style: {
      marginLeft: 8,
      fontWeight: 400
    }
  }, "(Entra data — AD collectors not run)")), /*#__PURE__*/React.createElement("div", {
    className: "spo-summary-row"
  }, /*#__PURE__*/React.createElement("div", {
    className: "spo-stat-card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi-label"
  }, "Directory sync"), /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 13,
      fontWeight: 700,
      color: syncColor,
      marginTop: 6
    }
  }, syncOk ? 'Enabled' : 'Disabled'), ad.syncType && /*#__PURE__*/React.createElement("div", {
    className: "kpi-hint"
  }, ad.syncType)), /*#__PURE__*/React.createElement("div", {
    className: "spo-stat-card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi-label"
  }, "Last sync"), /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 12,
      fontWeight: 600,
      color: 'var(--text-soft)',
      marginTop: 6,
      lineHeight: 1.3
    }
  }, fmtDate(ad.lastSyncTime))), syncOk ? /*#__PURE__*/React.createElement("div", {
    className: 'spo-stat-card' + (phsOk === false ? ' spo-stat-bad' : '')
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi-label"
  }, "Password hash sync"), /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 13,
      fontWeight: 700,
      color: phsColor,
      marginTop: 6
    }
  }, phsOk ? 'Enabled' : phsUnknown ? 'Verify' : 'Disabled'), phsOk === false && /*#__PURE__*/React.createElement("div", {
    className: "kpi-hint",
    style: {
      color: 'var(--danger-text)'
    }
  }, "Leaked credential detection and fallback auth may be impacted"), phsUnknown && /*#__PURE__*/React.createElement("div", {
    className: "kpi-hint",
    style: {
      color: 'var(--warn-text)'
    }
  }, "No PHS timestamp - verify in Microsoft Entra Connect or Entra Cloud Sync")) : /*#__PURE__*/React.createElement("div", {
    className: "spo-stat-card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi-label"
  }, "Password hash sync"), /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 13,
      fontWeight: 700,
      color: 'var(--muted)',
      marginTop: 6
    }
  }, "N/A"), /*#__PURE__*/React.createElement("div", {
    className: "kpi-hint"
  }, "Cloud-only tenant — no on-prem hashes to sync")), ad.syncErrorCount > 0 && /*#__PURE__*/React.createElement("div", {
    className: "spo-stat-card spo-stat-bad"
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi-label"
  }, "Sync errors"), /*#__PURE__*/React.createElement("div", {
    className: "kpi-value"
  }, ad.syncErrorCount), /*#__PURE__*/React.createElement("div", {
    className: "kpi-hint"
  }, "provisioning errors")), !ad.entraOnly && adFindings.length > 0 && /*#__PURE__*/React.createElement("div", {
    className: 'spo-stat-card' + (fail > 0 ? ' spo-stat-bad' : '')
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi-label"
  }, "AD checks"), /*#__PURE__*/React.createElement("div", {
    className: "kpi-value"
  }, pct(pass, scoreDenom(adFindings)), /*#__PURE__*/React.createElement("span", {
    style: {
      fontSize: 14
    }
  }, "%")), /*#__PURE__*/React.createElement("div", {
    className: "kpi-hint"
  }, pass, " pass · ", fail, " fail"), /*#__PURE__*/React.createElement("div", {
    className: "tiny-bar"
  }, /*#__PURE__*/React.createElement("span", {
    style: {
      width: pct(pass, scoreDenom(adFindings)) + '%',
      background: 'var(--success)'
    }
  }))), !ad.entraOnly && ad.highRiskFindings > 0 && /*#__PURE__*/React.createElement("div", {
    className: "spo-stat-card spo-stat-bad"
  }, /*#__PURE__*/React.createElement("div", {
    className: "kpi-label"
  }, "High/Critical risks"), /*#__PURE__*/React.createElement("div", {
    className: "kpi-value"
  }, ad.highRiskFindings), /*#__PURE__*/React.createElement("div", {
    className: "kpi-hint"
  }, "security findings"))), topFails.length > 0 && /*#__PURE__*/React.createElement("div", {
    className: "spo-top-fails"
  }, /*#__PURE__*/React.createElement("div", {
    className: "spo-top-fails-label"
  }, "Top gaps"), topFails.map((f, i) => /*#__PURE__*/React.createElement("div", {
    key: i,
    className: "spo-fail-row"
  }, /*#__PURE__*/React.createElement("span", {
    className: 'sev-badge ' + f.severity
  }, /*#__PURE__*/React.createElement("span", {
    className: "bar"
  }, /*#__PURE__*/React.createElement("i", null), /*#__PURE__*/React.createElement("i", null), /*#__PURE__*/React.createElement("i", null), /*#__PURE__*/React.createElement("i", null)), /*#__PURE__*/React.createElement("span", null, SEV_LABEL[f.severity])), /*#__PURE__*/React.createElement("span", {
    className: "spo-fail-name"
  }, f.setting)))));
}

// ======================== Domain rollup ========================
// Keep older embedded report data usable when the per-status counts are absent.
function domainNotAssessed(d) {
  const count = Math.max(0, d.total - d.pass - d.warn - d.fail - d.review - d.info);
  const statuses = [['skipped', 'skipped'], ['unknown', 'could not be collected'], ['notApplicable', 'not applicable'], ['notLicensed', 'not licensed']];
  const complete = statuses.every(([key]) => Number.isInteger(d[key]) && d[key] >= 0) && statuses.reduce((sum, [key]) => sum + d[key], 0) === count;
  const detail = complete && count > 0 ? statuses.filter(([key]) => d[key] > 0).map(([key, label]) => `${d[key]} ${label}`).join(', ') : '';
  return {
    count,
    tip: detail ? `${detail}. Never counted in any score.` : NOT_ASSESSED_TIP
  };
}
function DomainRollup({
  onJump
}) {
  const [open, setOpen] = useState(true);
  function toggleOpen(e) {
    e.stopPropagation();
    setOpen(o => !o);
  }
  return /*#__PURE__*/React.createElement("section", {
    className: "block",
    id: "identity"
  }, /*#__PURE__*/React.createElement("div", {
    className: "section-head",
    style: {
      cursor: 'pointer'
    },
    onClick: toggleOpen
  }, /*#__PURE__*/React.createElement("span", {
    className: "eyebrow"
  }, "02 · Domains"), /*#__PURE__*/React.createElement("h2", null, "Security posture by domain ", /*#__PURE__*/React.createElement("span", {
    className: "section-chevron",
    "aria-hidden": "true"
  }, open ? '\u25be' : '\u25b8')), /*#__PURE__*/React.createElement("div", {
    className: "hr"
  })), open && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("p", {
    className: "section-sub"
  }, "One card per Microsoft 365 service area."), /*#__PURE__*/React.createElement("div", {
    className: "domain-grid"
  }, DOMAIN_ORDER.map(name => {
    const d = DOMAIN_STATS[name];
    if (!d) return null;
    // #802: strict denominator -- removed previous (pass + info*0.5) / total
    // weighting in favor of the doc's Pass / (Pass + Fail + Warning).
    const denom = d.pass + d.fail + d.warn;
    const score = denom > 0 ? Math.round(d.pass / denom * 100) : 0;
    const notAssessed = domainNotAssessed(d);
    return /*#__PURE__*/React.createElement("div", {
      key: name,
      className: "domain-card",
      onClick: () => onJump(name)
    }, /*#__PURE__*/React.createElement("div", {
      className: "dc-head"
    }, /*#__PURE__*/React.createElement("div", {
      className: "dc-name"
    }, name), /*#__PURE__*/React.createElement("div", {
      className: "dc-score"
    }, score, "%")), /*#__PURE__*/React.createElement("div", {
      className: "dc-bar"
    }, d.pass > 0 && /*#__PURE__*/React.createElement("i", {
      className: "pass-seg",
      style: {
        flex: d.pass
      }
    }), d.warn > 0 && /*#__PURE__*/React.createElement("i", {
      className: "warn-seg",
      style: {
        flex: d.warn
      }
    }), d.fail > 0 && /*#__PURE__*/React.createElement("i", {
      className: "fail-seg",
      style: {
        flex: d.fail
      }
    }), d.review > 0 && /*#__PURE__*/React.createElement("i", {
      className: "review-seg",
      style: {
        flex: d.review
      }
    }), d.info > 0 && /*#__PURE__*/React.createElement("i", {
      className: "info-seg",
      style: {
        flex: d.info
      }
    }), notAssessed.count > 0 && /*#__PURE__*/React.createElement("i", {
      className: "skipped-seg",
      style: {
        flex: notAssessed.count
      },
      title: notAssessed.tip
    })), /*#__PURE__*/React.createElement("div", {
      className: "dc-meta"
    }, /*#__PURE__*/React.createElement("span", {
      className: "dc-pass"
    }, /*#__PURE__*/React.createElement("b", null, d.pass), " pass"), /*#__PURE__*/React.createElement("span", {
      className: "dc-warn"
    }, /*#__PURE__*/React.createElement("b", null, d.warn), " warn"), /*#__PURE__*/React.createElement("span", {
      className: "dc-fail"
    }, /*#__PURE__*/React.createElement("b", null, d.fail), " fail"), d.review > 0 && /*#__PURE__*/React.createElement("span", {
      className: "dc-review"
    }, /*#__PURE__*/React.createElement("b", null, d.review), " review"), notAssessed.count > 0 && /*#__PURE__*/React.createElement("span", {
      className: "dc-skipped",
      title: notAssessed.tip
    }, /*#__PURE__*/React.createElement("b", null, notAssessed.count), " not assessed")));
  })), FINDINGS.some(f => f.domain === 'Intune') && /*#__PURE__*/React.createElement("div", {
    id: "identity-intune"
  }, /*#__PURE__*/React.createElement(IntuneCategoryGrid, null)), D.mailboxSummary && /*#__PURE__*/React.createElement("div", {
    id: "identity-mailbox"
  }, /*#__PURE__*/React.createElement(MailboxSummaryPanel, null)), FINDINGS.some(f => f.domain === 'SharePoint & OneDrive') && /*#__PURE__*/React.createElement("div", {
    id: "identity-sharepoint"
  }, /*#__PURE__*/React.createElement(SharePointSummaryPanel, null)), D.adHybrid && /*#__PURE__*/React.createElement("div", {
    id: "identity-ad"
  }, /*#__PURE__*/React.createElement(AdHybridPanel, null)), (D.dns || []).length > 0 && /*#__PURE__*/React.createElement("div", {
    id: "identity-email"
  }, /*#__PURE__*/React.createElement(DnsAuthPanel, null))));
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
  if (token === 'E3') return profilesArr.some(p => p.startsWith('E3'));
  return profilesArr.some(p => p.includes(token));
};

// Issue #751 / #845: extraction strategies that derive a "group key" (section
// number, family code, function letter, service prefix, etc.) from a framework's
// native controlId. Each framework's JSON file declares its `groupBy` strategy
// + `groups` map (key → display name); the strategies are enumerated here.
const GROUP_EXTRACTORS = {
  // CIS M365 v6, CIS Controls v8, PCI DSS v4: leading numeric section (e.g. '5.2.2.5' → '5')
  'section-prefix': cid => {
    const m = String(cid).match(/^(\d+)/);
    return m ? m[1] : null;
  },
  // CMMC, NIST 800-53, FedRAMP: letter family before first non-letter (e.g. 'AC.L2-3.1.1' → 'AC', 'AC-1' → 'AC')
  'family-letter-prefix': cid => {
    const m = String(cid).match(/^([A-Z]{2,3})/);
    return m ? m[1] : null;
  },
  // NIST CSF: function letters before the first dot (e.g. 'ID.AM-1' → 'ID', 'PR.AC-1' → 'PR')
  'dot-prefix': cid => {
    const m = String(cid).match(/^([A-Z]+)\./);
    return m ? m[1] : null;
  },
  // ISO 27001:2022: 'A.5.1.1' → 'A.5'; ISO 27001:2013 also uses A.X.Y form
  'iso-clause-prefix': cid => {
    const m = String(cid).match(/^(A\.\d+)/);
    return m ? m[1] : null;
  },
  // HIPAA Security Rule: '164.308(a)(1)(ii)(A)' → '308'
  'hipaa-section': cid => {
    const m = String(cid).match(/^164\.(\d+)/);
    return m ? m[1] : null;
  },
  // SOC 2 Trust Services Criteria: 'CC1.1' → 'CC', 'PI1.2-POF1' → 'PI', 'A1.2' → 'A'
  // PI must be tested before P (longest-match). C is single-letter and ambiguous
  // with CC prefix; check CC first then C.
  'soc2-tsc-prefix': cid => {
    const s = String(cid);
    if (s.startsWith('CC')) return 'CC';
    if (s.startsWith('PI')) return 'PI';
    const m = s.match(/^([ACP])\d/);
    return m ? m[1] : null;
  },
  // Essential Eight: 'ML1-P3' → '3' (group by practice number, not maturity level)
  'essential-eight-practice': cid => {
    const m = String(cid).match(/-P(\d+)/);
    return m ? m[1] : null;
  },
  // CISA SCUBA: 'MS.AAD.1.1v1' → 'MS.AAD'
  'scuba-service': cid => {
    const m = String(cid).match(/^(MS\.[A-Z]+)/);
    return m ? m[1] : null;
  },
  // NIS2, GDPR: 'Article 21.2(b)' → '21'
  'article-prefix': cid => {
    const m = String(cid).match(/^Article\s+(\d+)/);
    return m ? m[1] : null;
  },
  // NIST 800-171 Rev 2: '3.1.2' → '3.1' (family); 'NFO …' → 'NFO'
  // DISA STIG and other frameworks with opaque IDs: the framework JSON maps each
  // controlId to its group (e.g. 'V-270233' → 'CAT I') in controlGroups.
  'control-lookup': (cid, meta) => {
    const map = meta && meta.controlGroups || {};
    return map[String(cid)] || null;
  },
  'nist-800-171-family': cid => {
    const s = String(cid);
    if (s.toUpperCase().startsWith('NFO')) return 'NFO';
    const m = s.match(/^(\d+\.\d+)\./);
    return m ? m[1] : null;
  }
};

// Default: most groups sort alphanumerically; numeric-only keys sort numerically.
function compareGroupKeys(a, b) {
  const na = parseFloat(a);
  const nb = parseFloat(b);
  if (!isNaN(na) && !isNaN(nb)) return na - nb;
  return String(a).localeCompare(String(b));
}

// ======================== Framework redesign helpers (#855) ========================
// Adapter that computes the design-shape per framework (counts + families +
// profile aggregates) from the live FRAMEWORKS metadata + FINDINGS.
function buildFrameworkData(fwId, activeProfiles) {
  const meta = FRAMEWORKS.find(f => f.id === fwId);
  if (!meta) return null;
  const tokens = activeProfiles || [];
  const counts = {
    pass: 0,
    warn: 0,
    fail: 0,
    review: 0,
    info: 0,
    na: 0,
    total: 0
  };
  const familiesMap = {};
  const profileSets = {
    L1: new Set(),
    L2: new Set(),
    L3: new Set(),
    E3: new Set(),
    E5only: new Set(),
    Low: new Set(),
    Mod: new Set(),
    High: new Set()
  };
  const extract = meta.groupBy ? GROUP_EXTRACTORS[meta.groupBy] : null;
  const groupNames = meta.groups || {};
  FINDINGS.forEach((f, idx) => {
    if (!f.frameworks.includes(fwId)) return;
    const profs = [].concat(f.fwMeta?.[fwId]?.profiles || []);
    if (tokens.length > 0 && !tokens.some(t => matchProfileToken(profs, t))) return;
    counts.total++;
    // summaryBucket folds Skipped/Unknown/NotApplicable/NotLicensed into 'na' —
    // previously STATUS_COLORS produced keys the counter never initialised (NaN).
    const k = summaryBucket(f.status);
    counts[k]++;
    const hasE3 = profs.some(p => p.startsWith('E3'));
    profs.forEach(p => {
      if (p.includes('L1')) profileSets.L1.add(idx);
      if (p.includes('L2')) profileSets.L2.add(idx);
      if (p.includes('L3')) profileSets.L3.add(idx);
      if (p.includes('Low')) profileSets.Low.add(idx);
      if (p.includes('Moderate') || p === 'Mod') profileSets.Mod.add(idx);
      if (p.includes('High')) profileSets.High.add(idx);
    });
    if (profs.length > 0) {
      if (hasE3) profileSets.E3.add(idx);else profileSets.E5only.add(idx);
    }
    if (extract) {
      const cidRaw = f.fwMeta?.[fwId]?.controlId;
      if (!cidRaw) return;
      const cids = String(cidRaw).split(/[;,]/).map(s => s.trim()).filter(Boolean);
      const groups = new Set();
      cids.forEach(cid => {
        const code = extract(cid, meta);
        if (code) groups.add(code);
      });
      if (groups.size === 0) groups.add('OTHER');
      groups.forEach(code => {
        if (!familiesMap[code]) familiesMap[code] = {
          code,
          name: groupNames[code] || (code === 'OTHER' ? 'Other' : code),
          pass: 0,
          warn: 0,
          fail: 0,
          review: 0,
          info: 0,
          na: 0,
          total: 0
        };
        familiesMap[code].total++;
        familiesMap[code][k]++;
      });
    }
  });
  let profileType = null;
  if (fwId.startsWith('cmmc')) profileType = 'cmmc';else if (fwId.startsWith('cis-')) profileType = 'cis';else if (fwId.startsWith('nist-800-53') || fwId === 'fedramp') profileType = 'nist';

  // Issue #844: chip counts reflect the registry's per-check designations
  // EXACTLY as authored. No synthetic inheritance — see docs/LEVELS.md.

  const profiles = profileType === 'cmmc' ? {
    L1: profileSets.L1.size,
    L2: profileSets.L2.size,
    L3: profileSets.L3.size
  } : profileType === 'cis' ? {
    L1: profileSets.L1.size,
    L2: profileSets.L2.size,
    E3: profileSets.E3.size,
    E5only: profileSets.E5only.size
  } : profileType === 'nist' ? {
    Low: profileSets.Low.size,
    Mod: profileSets.Mod.size,
    High: profileSets.High.size
  } : null;
  return {
    id: fwId,
    full: meta.full,
    counts,
    families: extract ? Object.values(familiesMap) : null,
    profiles,
    profileType
  };
}
function fwCoveragePct(c) {
  const n = c ? c.pass + c.fail + c.warn : 0;
  return n ? Math.round(c.pass / n * 100) : 0;
}
function fwReadinessLabel(pct) {
  if (pct >= 90) return {
    label: 'High observed pass rate',
    tone: 'pass'
  };
  if (pct >= 75) return {
    label: 'Mostly passing',
    tone: 'pass'
  };
  if (pct >= 55) return {
    label: 'At risk',
    tone: 'warn'
  };
  return {
    label: 'Findings need attention',
    tone: 'fail'
  };
}
function useFwCountUp(value, duration = 600) {
  const [n, setN] = useState(value);
  const startRef = useRef(null);
  const fromRef = useRef(value);
  const rafRef = useRef(0);
  useEffect(() => {
    fromRef.current = n;
    startRef.current = null;
    cancelAnimationFrame(rafRef.current);
    const tick = ts => {
      if (startRef.current == null) startRef.current = ts;
      const t = Math.min(1, (ts - startRef.current) / duration);
      const eased = 1 - Math.pow(1 - t, 3);
      const cur = fromRef.current + (value - fromRef.current) * eased;
      setN(cur);
      if (t < 1) rafRef.current = requestAnimationFrame(tick);
    };
    rafRef.current = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(rafRef.current);
    // eslint-disable-next-line
  }, [value]);
  return n;
}
function ScoreDonut({
  counts,
  size = 168,
  stroke = 18,
  animKey
}) {
  const segs = [{
    key: 'pass',
    v: counts.pass,
    color: 'var(--success)'
  }, {
    key: 'warn',
    v: counts.warn,
    color: 'var(--warn)'
  }, {
    key: 'fail',
    v: counts.fail,
    color: 'var(--danger)'
  }, {
    key: 'review',
    v: counts.review,
    color: 'var(--accent)'
  }, {
    key: 'info',
    v: counts.info,
    color: 'var(--muted)'
  }, {
    key: 'na',
    v: counts.na || 0,
    color: 'var(--muted)',
    op: 0.35
  }].filter(s => s.v > 0);
  const total = counts.total || 1;
  const r = (size - stroke) / 2;
  const c = 2 * Math.PI * r;
  const cx = size / 2;
  const cy = size / 2;
  const targetPct = fwCoveragePct(counts);
  const animatedPct = useFwCountUp(targetPct, 700);
  const tone = fwReadinessLabel(targetPct).tone;
  const [progress, setProgress] = useState(0);
  useEffect(() => {
    setProgress(0);
    const id = requestAnimationFrame(() => {
      setTimeout(() => setProgress(1), 40);
    });
    return () => cancelAnimationFrame(id);
  }, [animKey, counts.total, counts.pass, counts.warn, counts.fail]);
  let acc = 0;
  return /*#__PURE__*/React.createElement("div", {
    className: "fw-donut-wrap",
    style: {
      width: size,
      height: size
    }
  }, /*#__PURE__*/React.createElement("svg", {
    width: size,
    height: size,
    viewBox: `0 0 ${size} ${size}`,
    className: "fw-donut"
  }, /*#__PURE__*/React.createElement("circle", {
    cx: cx,
    cy: cy,
    r: r,
    fill: "none",
    stroke: "var(--border)",
    strokeWidth: stroke,
    opacity: ".4"
  }), segs.map(s => {
    const frac = s.v / total;
    const dash = frac * c * progress;
    const offset = -acc * c * progress;
    acc += frac;
    const gap = segs.length > 1 ? 1.5 : 0;
    return /*#__PURE__*/React.createElement("circle", {
      key: s.key,
      cx: cx,
      cy: cy,
      r: r,
      fill: "none",
      stroke: s.color,
      strokeWidth: stroke,
      strokeLinecap: "butt",
      strokeOpacity: s.op || 1,
      strokeDasharray: `${Math.max(0, dash - gap)} ${c}`,
      strokeDashoffset: offset,
      transform: `rotate(-90 ${cx} ${cy})`,
      style: {
        transition: 'stroke-dasharray .7s cubic-bezier(.22,1,.36,1), stroke-dashoffset .7s cubic-bezier(.22,1,.36,1)'
      }
    });
  })), /*#__PURE__*/React.createElement("div", {
    className: "fw-donut-center"
  }, /*#__PURE__*/React.createElement("div", {
    className: 'fw-donut-pct ' + tone
  }, Math.round(animatedPct), /*#__PURE__*/React.createElement("span", null, "%")), /*#__PURE__*/React.createElement("div", {
    className: "fw-donut-sub"
  }, counts.pass, " of ", counts.pass + counts.fail + counts.warn)));
}
function FwManageButton({
  allFw,
  visibleIds,
  onToggle,
  onSetAll,
  fwDataById
}) {
  const [open, setOpen] = useState(false);
  const ref = useRef(null);
  useEffect(() => {
    if (!open) return;
    const onOut = e => {
      if (ref.current && !ref.current.contains(e.target)) setOpen(false);
    };
    const onEsc = e => {
      if (e.key === 'Escape') setOpen(false);
    };
    document.addEventListener('mousedown', onOut);
    document.addEventListener('keydown', onEsc);
    return () => {
      document.removeEventListener('mousedown', onOut);
      document.removeEventListener('keydown', onEsc);
    };
  }, [open]);
  return /*#__PURE__*/React.createElement("div", {
    ref: ref,
    style: {
      position: 'relative'
    }
  }, /*#__PURE__*/React.createElement("button", {
    className: 'chip chip-more' + (open ? ' selected' : ''),
    onClick: () => setOpen(o => !o)
  }, /*#__PURE__*/React.createElement("svg", {
    width: "12",
    height: "12",
    viewBox: "0 0 16 16",
    fill: "none",
    stroke: "currentColor",
    strokeWidth: "1.6",
    style: {
      marginRight: 4
    }
  }, /*#__PURE__*/React.createElement("path", {
    d: "M3 4h10M3 8h10M3 12h10"
  }), /*#__PURE__*/React.createElement("circle", {
    cx: "6",
    cy: "4",
    r: "1.5",
    fill: "currentColor",
    stroke: "none"
  }), /*#__PURE__*/React.createElement("circle", {
    cx: "11",
    cy: "8",
    r: "1.5",
    fill: "currentColor",
    stroke: "none"
  }), /*#__PURE__*/React.createElement("circle", {
    cx: "5",
    cy: "12",
    r: "1.5",
    fill: "currentColor",
    stroke: "none"
  })), "Manage frameworks", /*#__PURE__*/React.createElement("svg", {
    width: "10",
    height: "10",
    viewBox: "0 0 10 10",
    style: {
      marginLeft: 6,
      opacity: .6,
      transition: 'transform .15s',
      transform: open ? 'rotate(180deg)' : 'none'
    }
  }, /*#__PURE__*/React.createElement("path", {
    d: "M2 3l3 3 3-3",
    stroke: "currentColor",
    strokeWidth: "1.4",
    fill: "none"
  }))), open && /*#__PURE__*/React.createElement("div", {
    className: "domain-menu fw-manage-menu"
  }, /*#__PURE__*/React.createElement("div", {
    className: "fw-manage-head"
  }, /*#__PURE__*/React.createElement("div", {
    className: "fw-manage-eyebrow"
  }, "Frameworks in scope · ", visibleIds.length, " of ", allFw.length), /*#__PURE__*/React.createElement("div", {
    className: "fw-manage-bulk"
  }, /*#__PURE__*/React.createElement("button", {
    onClick: () => onSetAll(allFw.map(f => f.id))
  }, "Select all"), /*#__PURE__*/React.createElement("span", null, "·"), /*#__PURE__*/React.createElement("button", {
    onClick: () => onSetAll([allFw[0].id]),
    disabled: visibleIds.length === 1
  }, "Reset"))), allFw.map(f => {
    const sel = visibleIds.includes(f.id);
    const data = fwDataById(f.id);
    const pct = data ? fwCoveragePct(data.counts) : 0;
    const r = fwReadinessLabel(pct);
    return /*#__PURE__*/React.createElement("label", {
      key: f.id,
      className: 'domain-opt' + (sel ? ' sel' : '')
    }, /*#__PURE__*/React.createElement("input", {
      type: "checkbox",
      checked: sel,
      onChange: () => onToggle(f.id)
    }), /*#__PURE__*/React.createElement("div", {
      style: {
        minWidth: 0,
        flex: 1
      }
    }, /*#__PURE__*/React.createElement("div", {
      style: {
        fontSize: 12,
        fontWeight: 500
      }
    }, f.full), /*#__PURE__*/React.createElement("div", {
      style: {
        fontSize: 11,
        color: 'var(--muted)',
        fontFamily: 'var(--font-mono)'
      }
    }, f.id, " · ", data?.counts.total || 0, " findings")), /*#__PURE__*/React.createElement("span", {
      className: 'ct ' + r.tone
    }, pct, "%"));
  })));
}
function ProfileChipsM({
  data,
  active,
  onChange,
  compact
}) {
  if (!data.profileType || !data.profiles) return null;
  const tokens = data.profileType === 'cmmc' ? [{
    tok: 'L1',
    label: 'L1',
    count: data.profiles.L1,
    cls: 'level'
  }, {
    tok: 'L2',
    label: 'L2',
    count: data.profiles.L2,
    cls: 'level2'
  }, {
    tok: 'L3',
    label: 'L3',
    count: data.profiles.L3,
    cls: 'level3'
  }] : data.profileType === 'cis' ? [{
    tok: 'L1',
    label: 'L1',
    count: data.profiles.L1,
    cls: 'level'
  }, {
    tok: 'L2',
    label: 'L2',
    count: data.profiles.L2,
    cls: 'level2'
  }, {
    tok: 'E3',
    label: 'E3',
    count: data.profiles.E3,
    cls: 'lic'
  }, {
    tok: 'E5only',
    label: 'E5 only',
    count: data.profiles.E5only,
    cls: 'lic5'
  }] : [{
    tok: 'Low',
    label: 'Low',
    count: data.profiles.Low,
    cls: 'level'
  }, {
    tok: 'Mod',
    label: 'Moderate',
    count: data.profiles.Mod,
    cls: 'level2'
  }, {
    tok: 'High',
    label: 'High',
    count: data.profiles.High,
    cls: 'level3'
  }];
  return /*#__PURE__*/React.createElement("div", null, !compact && /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 11,
      color: 'var(--muted)',
      textTransform: 'uppercase',
      letterSpacing: '.08em',
      fontWeight: 600,
      marginBottom: 6
    }
  }, "Filter by ", data.profileType === 'cmmc' ? 'maturity level' : data.profileType === 'cis' ? 'profile' : 'baseline'), /*#__PURE__*/React.createElement("div", {
    style: {
      display: 'flex',
      gap: 6,
      alignItems: 'center',
      flexWrap: 'wrap'
    }
  }, tokens.map(t => /*#__PURE__*/React.createElement("button", {
    key: t.tok,
    className: 'fw-profile-chip fw-profile-chip-btn ' + t.cls + (active.includes(t.tok) ? ' selected' : ''),
    onClick: () => {
      const next = active.includes(t.tok) ? active.filter(x => x !== t.tok) : [...active, t.tok];
      onChange(next);
    }
  }, t.label, " ", /*#__PURE__*/React.createElement("b", null, t.count))), active.length > 0 && /*#__PURE__*/React.createElement("button", {
    className: "fw-tb-clear",
    onClick: () => onChange([])
  }, "Clear")));
}
function FilterBanner({
  profiles,
  family,
  onClear
}) {
  if (profiles.length === 0 && !family) return null;
  const parts = [];
  if (profiles.length) parts.push(`${profiles.length} profile filter${profiles.length > 1 ? 's' : ''} (${profiles.join(', ')})`);
  if (family) parts.push(`family ${family.code}`);
  return /*#__PURE__*/React.createElement("div", {
    className: "fw-filter-banner"
  }, /*#__PURE__*/React.createElement("svg", {
    width: "14",
    height: "14",
    viewBox: "0 0 16 16",
    fill: "none",
    stroke: "currentColor",
    strokeWidth: "1.6"
  }, /*#__PURE__*/React.createElement("path", {
    d: "M2 3h12l-4.5 6v4l-3 1.5V9L2 3z"
  })), /*#__PURE__*/React.createElement("span", null, "Filtered by ", parts.join(' + ')), /*#__PURE__*/React.createElement("button", {
    onClick: onClear
  }, "Clear"));
}
function FamilyChartM({
  families,
  focused,
  onFocus
}) {
  const max = Math.max(...families.map(f => f.total));
  return /*#__PURE__*/React.createElement("div", {
    className: "fw-fam-chart"
  }, families.map(fam => {
    const pct = fam.total ? Math.round((fam.pass + fam.info * 0.5) / fam.total * 100) : 0;
    const ok = pct >= 80;
    const isFocused = focused && focused.code === fam.code;
    return /*#__PURE__*/React.createElement("button", {
      key: fam.code,
      className: 'fw-fam-row fw-fam-row-btn' + (isFocused ? ' focused' : ''),
      onClick: () => onFocus && onFocus(isFocused ? null : fam),
      type: "button"
    }, /*#__PURE__*/React.createElement("div", {
      className: "fw-fam-code"
    }, fam.code), /*#__PURE__*/React.createElement("div", {
      className: "fw-fam-name"
    }, fam.name), /*#__PURE__*/React.createElement("div", {
      className: "fw-fam-track",
      style: {
        flexBasis: `${fam.total / max * 100}%`
      }
    }, /*#__PURE__*/React.createElement("div", {
      className: "fw-bar fw-fam-bar"
    }, fam.pass > 0 && /*#__PURE__*/React.createElement("div", {
      className: "fw-seg pass",
      style: {
        flex: fam.pass
      }
    }), fam.warn > 0 && /*#__PURE__*/React.createElement("div", {
      className: "fw-seg warn",
      style: {
        flex: fam.warn
      }
    }), fam.fail > 0 && /*#__PURE__*/React.createElement("div", {
      className: "fw-seg fail",
      style: {
        flex: fam.fail
      }
    }), fam.review > 0 && /*#__PURE__*/React.createElement("div", {
      className: "fw-seg review",
      style: {
        flex: fam.review
      }
    }), fam.info > 0 && /*#__PURE__*/React.createElement("div", {
      className: "fw-seg info",
      style: {
        flex: fam.info
      }
    }), fam.na > 0 && /*#__PURE__*/React.createElement("div", {
      className: "fw-seg na",
      style: {
        flex: fam.na
      },
      title: NOT_ASSESSED_TIP
    }))), /*#__PURE__*/React.createElement("div", {
      className: 'fw-fam-stat ' + (ok ? 'pass' : fam.fail > 2 ? 'fail' : 'warn')
    }, fam.fail > 0 ? `${fam.fail} gap${fam.fail !== 1 ? 's' : ''}` : `${fam.pass} pass`), /*#__PURE__*/React.createElement("div", {
      className: "fw-fam-pct"
    }, pct, "%"));
  }));
}
function CoverageChart({
  frameworks,
  focused,
  onFocus
}) {
  const sorted = useMemo(() => [...frameworks].sort((a, b) => fwCoveragePct(b.counts) - fwCoveragePct(a.counts)), [frameworks]);
  return /*#__PURE__*/React.createElement("div", {
    className: "fw-cov-chart"
  }, /*#__PURE__*/React.createElement("div", {
    className: "fw-cov-chart-head"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 11,
      color: 'var(--muted)',
      textTransform: 'uppercase',
      letterSpacing: '.1em',
      fontWeight: 700,
      marginBottom: 2
    }
  }, "Coverage comparison"), /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 12,
      color: 'var(--text-soft)'
    }
  }, frameworks.length, " frameworks · sorted by coverage")), /*#__PURE__*/React.createElement("div", {
    className: "fw-cov-chart-axis"
  }, /*#__PURE__*/React.createElement("span", null, "0%"), /*#__PURE__*/React.createElement("span", null, "50%"), /*#__PURE__*/React.createElement("span", null, "100%"))), /*#__PURE__*/React.createElement("div", {
    className: "fw-cov-chart-body"
  }, sorted.map(fw => {
    const pct = fwCoveragePct(fw.counts);
    const r = fwReadinessLabel(pct);
    const isFocused = focused === fw.id;
    const tip = `${fw.counts.pass} pass · ${fw.counts.warn} warn · ${fw.counts.fail} fail` + (fw.counts.review > 0 ? ` · ${fw.counts.review} review` : '') + (fw.counts.info > 0 ? ` · ${fw.counts.info} info` : '') + (fw.counts.na > 0 ? ` · ${fw.counts.na} not assessed` : '');
    return /*#__PURE__*/React.createElement("button", {
      key: fw.id,
      className: 'fw-cov-row' + (isFocused ? ' focused' : ''),
      onClick: () => onFocus(fw.id),
      title: tip
    }, /*#__PURE__*/React.createElement("div", {
      className: "fw-cov-name"
    }, fw.full), /*#__PURE__*/React.createElement("div", {
      className: "fw-cov-track"
    }, /*#__PURE__*/React.createElement("div", {
      className: "fw-bar fw-cov-bar"
    }, fw.counts.pass > 0 && /*#__PURE__*/React.createElement("div", {
      className: "fw-seg pass",
      style: {
        flex: fw.counts.pass
      }
    }), fw.counts.warn > 0 && /*#__PURE__*/React.createElement("div", {
      className: "fw-seg warn",
      style: {
        flex: fw.counts.warn
      }
    }), fw.counts.fail > 0 && /*#__PURE__*/React.createElement("div", {
      className: "fw-seg fail",
      style: {
        flex: fw.counts.fail
      }
    }), fw.counts.review > 0 && /*#__PURE__*/React.createElement("div", {
      className: "fw-seg review",
      style: {
        flex: fw.counts.review
      }
    }), fw.counts.info > 0 && /*#__PURE__*/React.createElement("div", {
      className: "fw-seg info",
      style: {
        flex: fw.counts.info
      }
    }), fw.counts.na > 0 && /*#__PURE__*/React.createElement("div", {
      className: "fw-seg na",
      style: {
        flex: fw.counts.na
      }
    })), /*#__PURE__*/React.createElement("div", {
      className: "fw-cov-marker",
      style: {
        left: `${pct}%`
      }
    }, /*#__PURE__*/React.createElement("span", {
      className: 'fw-cov-marker-pct ' + r.tone
    }, pct, "%"))), /*#__PURE__*/React.createElement("div", {
      className: 'fw-cov-gaps ' + (fw.counts.fail > 10 ? 'fail' : fw.counts.fail > 4 ? 'warn' : 'pass')
    }, fw.counts.fail, " gap", fw.counts.fail !== 1 ? 's' : ''));
  })), /*#__PURE__*/React.createElement("div", {
    className: "fw-cov-chart-legend"
  }, /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("i", {
    className: "leg-dot pass"
  }), "Pass"), /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("i", {
    className: "leg-dot warn"
  }), "Warn"), /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("i", {
    className: "leg-dot fail"
  }), "Fail"), /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("i", {
    className: "leg-dot review"
  }), "Review"), /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("i", {
    className: "leg-dot info"
  }), "Info"), /*#__PURE__*/React.createElement("span", {
    title: NOT_ASSESSED_TIP
  }, /*#__PURE__*/React.createElement("i", {
    className: "leg-dot na"
  }), "Not assessed")));
}
function CompareTableM({
  frameworks,
  focused,
  onFocus,
  onRemove
}) {
  const [sort, setSort] = useState({
    key: 'coverage',
    dir: 'desc'
  });
  const sorted = useMemo(() => {
    const arr = [...frameworks];
    arr.sort((a, b) => {
      let av, bv;
      if (sort.key === 'coverage') {
        av = fwCoveragePct(a.counts);
        bv = fwCoveragePct(b.counts);
      } else if (sort.key === 'gaps') {
        av = a.counts.fail;
        bv = b.counts.fail;
      } else if (sort.key === 'name') {
        av = a.full.toLowerCase();
        bv = b.full.toLowerCase();
      } else {
        av = 0;
        bv = 0;
      }
      if (av < bv) return sort.dir === 'asc' ? -1 : 1;
      if (av > bv) return sort.dir === 'asc' ? 1 : -1;
      return 0;
    });
    return arr;
  }, [frameworks, sort]);
  const setSortKey = key => setSort(s => s.key === key ? {
    key,
    dir: s.dir === 'asc' ? 'desc' : 'asc'
  } : {
    key,
    dir: key === 'name' ? 'asc' : 'desc'
  });
  const Caret = ({
    k
  }) => sort.key !== k ? /*#__PURE__*/React.createElement("span", {
    className: "fw-sort-caret"
  }) : /*#__PURE__*/React.createElement("span", {
    className: 'fw-sort-caret active ' + sort.dir
  }, sort.dir === 'asc' ? '▲' : '▼');
  return /*#__PURE__*/React.createElement("div", {
    className: "fw-cmp-table"
  }, /*#__PURE__*/React.createElement("div", {
    className: "fw-cmp-row fw-cmp-head"
  }, /*#__PURE__*/React.createElement("button", {
    className: "fw-cmp-sort",
    onClick: () => setSortKey('name')
  }, "Framework ", /*#__PURE__*/React.createElement(Caret, {
    k: "name"
  })), /*#__PURE__*/React.createElement("button", {
    className: "fw-cmp-sort",
    style: {
      textAlign: 'right'
    },
    onClick: () => setSortKey('coverage')
  }, "Coverage ", /*#__PURE__*/React.createElement(Caret, {
    k: "coverage"
  })), /*#__PURE__*/React.createElement("div", null, "Status"), /*#__PURE__*/React.createElement("button", {
    className: "fw-cmp-sort",
    onClick: () => setSortKey('gaps')
  }, "Gaps ", /*#__PURE__*/React.createElement(Caret, {
    k: "gaps"
  })), /*#__PURE__*/React.createElement("div", null, "Distribution"), /*#__PURE__*/React.createElement("div", null)), sorted.map(fw => {
    const pct = fwCoveragePct(fw.counts);
    const r = fwReadinessLabel(pct);
    const isFocused = focused === fw.id;
    return /*#__PURE__*/React.createElement("div", {
      key: fw.id,
      className: 'fw-cmp-row' + (isFocused ? ' focused' : ''),
      onClick: () => onFocus(fw.id),
      role: "button",
      tabIndex: 0,
      onKeyDown: e => {
        if (e.key === 'Enter' || e.key === ' ') {
          e.preventDefault();
          onFocus(fw.id);
        }
      }
    }, /*#__PURE__*/React.createElement("div", {
      className: "fw-cmp-name-cell"
    }, /*#__PURE__*/React.createElement("div", {
      className: "fw-cmp-name"
    }, fw.full), /*#__PURE__*/React.createElement("div", {
      className: "fw-cmp-id"
    }, fw.id)), /*#__PURE__*/React.createElement("div", {
      className: "fw-cmp-pct-cell"
    }, /*#__PURE__*/React.createElement("div", {
      className: 'fw-cmp-pct ' + r.tone
    }, pct, "%"), /*#__PURE__*/React.createElement("div", {
      className: "fw-cmp-pct-sub"
    }, fw.counts.pass, " of ", fw.counts.total)), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("span", {
      className: 'fw-readiness-pill ' + r.tone
    }, r.label)), /*#__PURE__*/React.createElement("div", {
      className: "fw-cmp-gaps"
    }, /*#__PURE__*/React.createElement("span", {
      className: fw.counts.fail > 10 ? 'fail' : fw.counts.fail > 4 ? 'warn' : 'pass'
    }, fw.counts.fail), fw.counts.warn > 0 && /*#__PURE__*/React.createElement("span", {
      style: {
        color: 'var(--warn-text)',
        fontSize: 11,
        marginLeft: 4
      }
    }, "+ ", fw.counts.warn, " warn")), /*#__PURE__*/React.createElement("div", {
      className: "fw-cmp-dist"
    }, /*#__PURE__*/React.createElement("div", {
      className: "fw-bar",
      style: {
        height: 8,
        borderRadius: 4
      }
    }, fw.counts.pass > 0 && /*#__PURE__*/React.createElement("div", {
      className: "fw-seg pass",
      style: {
        flex: fw.counts.pass
      }
    }), fw.counts.warn > 0 && /*#__PURE__*/React.createElement("div", {
      className: "fw-seg warn",
      style: {
        flex: fw.counts.warn
      }
    }), fw.counts.fail > 0 && /*#__PURE__*/React.createElement("div", {
      className: "fw-seg fail",
      style: {
        flex: fw.counts.fail
      }
    }), fw.counts.review > 0 && /*#__PURE__*/React.createElement("div", {
      className: "fw-seg review",
      style: {
        flex: fw.counts.review
      }
    }), fw.counts.info > 0 && /*#__PURE__*/React.createElement("div", {
      className: "fw-seg info",
      style: {
        flex: fw.counts.info
      }
    }), fw.counts.na > 0 && /*#__PURE__*/React.createElement("div", {
      className: "fw-seg na",
      style: {
        flex: fw.counts.na
      }
    }))), /*#__PURE__*/React.createElement("div", {
      className: "fw-cmp-act"
    }, frameworks.length > 1 && /*#__PURE__*/React.createElement("button", {
      className: "fw-cmp-rm-btn",
      title: "Remove from scope",
      onClick: e => {
        e.stopPropagation();
        onRemove(fw.id);
      }
    }, "×"), /*#__PURE__*/React.createElement("span", {
      className: "fw-cmp-chev"
    }, isFocused ? '▾' : '▸')));
  }));
}
function GapsCTA({
  count,
  onClick
}) {
  return /*#__PURE__*/React.createElement("button", {
    className: "fw-gaps-cta",
    type: "button",
    onClick: onClick
  }, /*#__PURE__*/React.createElement("span", {
    className: "fw-gaps-cta-num"
  }, count), /*#__PURE__*/React.createElement("span", {
    className: "fw-gaps-cta-label"
  }, "View gaps in findings"), /*#__PURE__*/React.createElement("svg", {
    width: "14",
    height: "14",
    viewBox: "0 0 16 16",
    fill: "none",
    stroke: "currentColor",
    strokeWidth: "1.8"
  }, /*#__PURE__*/React.createElement("path", {
    d: "M5 3l5 5-5 5"
  })));
}

// ======================== Framework quilt (#855 redesign) ========================
function FrameworkQuilt({
  onSelect,
  selected,
  onProfileSelect,
  activeProfiles
}) {
  const {
    open,
    headProps
  } = useCollapsibleSection();
  // #963: open on the headline framework so the quilt and the Executive
  // Briefing tell the same story by default.
  const [visibleIds, setVisibleIds] = useState([HEADLINE_FWS[0]]);
  const [focusedId, setFocusedId] = useState(HEADLINE_FWS[0]);
  const [family, setFamily] = useState(null);
  useEffect(() => {
    setFamily(null);
  }, [focusedId]);
  useEffect(() => {
    if (visibleIds.length > 0 && !visibleIds.includes(focusedId)) setFocusedId(visibleIds[0]);
  }, [visibleIds]);
  useEffect(() => {
    const expand = () => {
      if (visibleIds.length === 0) setVisibleIds([HEADLINE_FWS[0]]);
    };
    window.addEventListener('beforeprint', expand);
    return () => window.removeEventListener('beforeprint', expand);
  }, [visibleIds]);
  const toggle = id => setVisibleIds(v => v.includes(id) ? v.filter(x => x !== id) : [...v, id]);
  const remove = id => setVisibleIds(v => v.filter(x => x !== id));
  const setAll = ids => setVisibleIds(ids);
  const fwDataById = useMemo(() => {
    const cache = {};
    return id => {
      if (cache[id] !== undefined) return cache[id];
      cache[id] = buildFrameworkData(id, activeProfiles || []);
      return cache[id];
    };
    // eslint-disable-next-line
  }, [activeProfiles]);
  const visibleFw = visibleIds.map(id => fwDataById(id)).filter(Boolean);
  const focused = visibleFw.find(f => f.id === focusedId) || visibleFw[0];
  const isEmpty = visibleFw.length === 0;
  const isSingle = visibleFw.length === 1;
  const handleProfilesChange = next => {
    if (onProfileSelect && focused) onProfileSelect(focused.id, next);
  };
  const onClearFilters = () => {
    if (onProfileSelect && focused) onProfileSelect(focused.id, []);
    setFamily(null);
  };
  const handleGapsCTA = () => {
    if (focused && onSelect) {
      onSelect(focused.id);
      document.getElementById('findings-anchor')?.scrollIntoView({
        behavior: 'smooth',
        block: 'start'
      });
    }
  };
  return /*#__PURE__*/React.createElement("section", {
    className: "block",
    id: "frameworks"
  }, /*#__PURE__*/React.createElement("div", headProps, /*#__PURE__*/React.createElement("span", {
    className: "eyebrow"
  }, "01 · Compliance"), /*#__PURE__*/React.createElement("h2", null, "Framework coverage"), /*#__PURE__*/React.createElement("span", {
    style: {
      fontSize: 13,
      color: 'var(--muted)',
      fontWeight: 400,
      marginLeft: 8
    }
  }, isEmpty ? 'Nothing in scope' : isSingle ? '1 framework in scope' : `Comparing ${visibleFw.length} of ${FRAMEWORKS.length}`), /*#__PURE__*/React.createElement("div", {
    style: {
      marginLeft: 'auto',
      flexShrink: 0
    },
    onClick: e => e.stopPropagation()
  }, /*#__PURE__*/React.createElement(FwManageButton, {
    allFw: FRAMEWORKS,
    visibleIds: visibleIds,
    onToggle: toggle,
    onSetAll: setAll,
    fwDataById: fwDataById
  })), /*#__PURE__*/React.createElement("span", {
    className: "section-chevron",
    "aria-hidden": "true"
  }, open ? '▾' : '▸'), /*#__PURE__*/React.createElement("div", {
    className: "hr"
  })), open && /*#__PURE__*/React.createElement(React.Fragment, null, isEmpty && /*#__PURE__*/React.createElement("div", {
    className: "fw-empty-state"
  }, /*#__PURE__*/React.createElement("div", {
    className: "fw-empty-icon"
  }, /*#__PURE__*/React.createElement("svg", {
    width: "40",
    height: "40",
    viewBox: "0 0 40 40",
    fill: "none",
    stroke: "currentColor",
    strokeWidth: "1.5",
    opacity: ".6"
  }, /*#__PURE__*/React.createElement("rect", {
    x: "4",
    y: "6",
    width: "32",
    height: "6",
    rx: "1.5"
  }), /*#__PURE__*/React.createElement("rect", {
    x: "4",
    y: "16",
    width: "32",
    height: "6",
    rx: "1.5"
  }), /*#__PURE__*/React.createElement("rect", {
    x: "4",
    y: "26",
    width: "32",
    height: "6",
    rx: "1.5"
  }), /*#__PURE__*/React.createElement("line", {
    x1: "2",
    y1: "38",
    x2: "38",
    y2: "2",
    stroke: "var(--danger)",
    strokeWidth: "1.5"
  }))), /*#__PURE__*/React.createElement("div", {
    className: "fw-empty-title"
  }, "No frameworks in scope"), /*#__PURE__*/React.createElement("div", {
    className: "fw-empty-msg"
  }, "Pick at least one framework to see coverage data."), /*#__PURE__*/React.createElement("button", {
    className: "fw-gaps-cta",
    onClick: () => setAll([FRAMEWORKS[0].id])
  }, /*#__PURE__*/React.createElement("span", {
    className: "fw-gaps-cta-label"
  }, "Restore default framework"), /*#__PURE__*/React.createElement("svg", {
    width: "14",
    height: "14",
    viewBox: "0 0 16 16",
    fill: "none",
    stroke: "currentColor",
    strokeWidth: "1.8"
  }, /*#__PURE__*/React.createElement("path", {
    d: "M5 3l5 5-5 5"
  })))), isSingle && focused && /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement(FilterBanner, {
    profiles: activeProfiles || [],
    family: family,
    onClear: onClearFilters
  }), /*#__PURE__*/React.createElement("div", {
    className: "fw-tb-score fw-merged-score"
  }, /*#__PURE__*/React.createElement("div", {
    className: "fw-merged-score-grid"
  }, /*#__PURE__*/React.createElement(ScoreDonut, {
    counts: focused.counts,
    animKey: focused.id
  }), /*#__PURE__*/React.createElement("div", {
    className: "fw-merged-score-info"
  }, /*#__PURE__*/React.createElement("div", {
    className: "fw-merged-score-name"
  }, focused.full), /*#__PURE__*/React.createElement("div", {
    className: "fw-merged-score-org",
    style: {
      fontFamily: 'var(--font-mono)',
      fontSize: 11,
      color: 'var(--muted)'
    }
  }, focused.id), /*#__PURE__*/React.createElement("div", {
    style: {
      display: 'flex',
      gap: 8,
      alignItems: 'center',
      marginTop: 8,
      marginBottom: 14
    }
  }, /*#__PURE__*/React.createElement("span", {
    className: 'fw-readiness-pill ' + fwReadinessLabel(fwCoveragePct(focused.counts)).tone
  }, fwReadinessLabel(fwCoveragePct(focused.counts)).label), /*#__PURE__*/React.createElement("span", {
    style: {
      fontSize: 12,
      color: 'var(--muted)',
      fontFamily: 'var(--font-mono)'
    }
  }, focused.counts.pass, " of ", focused.counts.pass + focused.counts.fail + focused.counts.warn, " scored findings pass · ", focused.counts.total, " in total")), /*#__PURE__*/React.createElement("div", {
    className: "fw-bar fw-tb-score-bar"
  }, focused.counts.pass > 0 && /*#__PURE__*/React.createElement("div", {
    className: "fw-seg pass",
    style: {
      flex: focused.counts.pass
    }
  }), focused.counts.warn > 0 && /*#__PURE__*/React.createElement("div", {
    className: "fw-seg warn",
    style: {
      flex: focused.counts.warn
    }
  }), focused.counts.fail > 0 && /*#__PURE__*/React.createElement("div", {
    className: "fw-seg fail",
    style: {
      flex: focused.counts.fail
    }
  }), focused.counts.review > 0 && /*#__PURE__*/React.createElement("div", {
    className: "fw-seg review",
    style: {
      flex: focused.counts.review
    }
  }), focused.counts.info > 0 && /*#__PURE__*/React.createElement("div", {
    className: "fw-seg info",
    style: {
      flex: focused.counts.info
    }
  }), focused.counts.na > 0 && /*#__PURE__*/React.createElement("div", {
    className: "fw-seg na",
    style: {
      flex: focused.counts.na
    }
  })), /*#__PURE__*/React.createElement("div", {
    className: "fw-tb-score-legend",
    style: {
      marginTop: 10
    }
  }, /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("i", {
    className: "leg-dot pass"
  }), focused.counts.pass, " pass"), /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("i", {
    className: "leg-dot warn"
  }), focused.counts.warn, " warn"), /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("i", {
    className: "leg-dot fail"
  }), focused.counts.fail, " fail"), focused.counts.review > 0 && /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("i", {
    className: "leg-dot review"
  }), focused.counts.review, " review"), focused.counts.info > 0 && /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("i", {
    className: "leg-dot info"
  }), focused.counts.info, " info"), focused.counts.na > 0 && /*#__PURE__*/React.createElement("span", {
    title: NOT_ASSESSED_TIP
  }, /*#__PURE__*/React.createElement("i", {
    className: "leg-dot na"
  }), focused.counts.na, " not assessed"))), /*#__PURE__*/React.createElement("div", {
    className: "fw-merged-score-cta"
  }, focused.profileType && /*#__PURE__*/React.createElement(ProfileChipsM, {
    data: focused,
    active: activeProfiles || [],
    onChange: handleProfilesChange
  }), /*#__PURE__*/React.createElement(GapsCTA, {
    count: focused.counts.fail,
    onClick: handleGapsCTA
  })))), focused.families && focused.families.length > 0 && /*#__PURE__*/React.createElement("div", {
    className: "fw-tb-fam-section"
  }, /*#__PURE__*/React.createElement("div", {
    className: "fw-tb-fam-head"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 11,
      color: 'var(--muted)',
      textTransform: 'uppercase',
      letterSpacing: '.1em',
      fontWeight: 700,
      marginBottom: 2
    }
  }, "Coverage by control family"), /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 12,
      color: 'var(--text-soft)'
    }
  }, focused.families.length, " families · sorted by gaps · click a row to filter"))), /*#__PURE__*/React.createElement(FamilyChartM, {
    families: [...focused.families].sort((a, b) => b.fail - a.fail),
    focused: family,
    onFocus: setFamily
  }))), !isEmpty && !isSingle && focused && /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement(CompareTableM, {
    frameworks: visibleFw,
    focused: focused.id,
    onFocus: setFocusedId,
    onRemove: remove
  }), /*#__PURE__*/React.createElement(CoverageChart, {
    frameworks: visibleFw,
    focused: focused.id,
    onFocus: setFocusedId
  }), /*#__PURE__*/React.createElement(FilterBanner, {
    profiles: activeProfiles || [],
    family: family,
    onClear: onClearFilters
  }), /*#__PURE__*/React.createElement("div", {
    className: "fw-cmp-detail fw-merged-detail",
    key: focused.id
  }, /*#__PURE__*/React.createElement("div", {
    className: "fw-merged-detail-anim"
  }, /*#__PURE__*/React.createElement("div", {
    className: "fw-merged-score-grid"
  }, /*#__PURE__*/React.createElement(ScoreDonut, {
    counts: focused.counts,
    size: 140,
    stroke: 16,
    animKey: focused.id
  }), /*#__PURE__*/React.createElement("div", {
    className: "fw-merged-score-info"
  }, /*#__PURE__*/React.createElement("div", {
    className: "fw-merged-detail-eyebrow"
  }, /*#__PURE__*/React.createElement("span", {
    className: "fw-merged-detail-arrow"
  }, "↓"), "Selected · ", focused.id), /*#__PURE__*/React.createElement("div", {
    className: "fw-merged-score-name",
    style: {
      fontSize: 20
    }
  }, focused.full), /*#__PURE__*/React.createElement("div", {
    style: {
      display: 'flex',
      gap: 8,
      alignItems: 'center',
      marginTop: 8,
      marginBottom: 10
    }
  }, /*#__PURE__*/React.createElement("span", {
    className: 'fw-readiness-pill ' + fwReadinessLabel(fwCoveragePct(focused.counts)).tone
  }, fwReadinessLabel(fwCoveragePct(focused.counts)).label), /*#__PURE__*/React.createElement("span", {
    style: {
      fontSize: 12,
      color: 'var(--muted)',
      fontFamily: 'var(--font-mono)'
    }
  }, focused.counts.pass, " of ", focused.counts.total)), focused.profileType && /*#__PURE__*/React.createElement(ProfileChipsM, {
    data: focused,
    active: activeProfiles || [],
    onChange: handleProfilesChange,
    compact: true
  })), /*#__PURE__*/React.createElement("div", {
    className: "fw-merged-score-cta"
  }, /*#__PURE__*/React.createElement(GapsCTA, {
    count: focused.counts.fail,
    onClick: handleGapsCTA
  }))), focused.families && focused.families.length > 0 && /*#__PURE__*/React.createElement("div", {
    style: {
      marginTop: 18,
      paddingTop: 16,
      borderTop: '1px solid var(--border)'
    }
  }, /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 11,
      color: 'var(--muted)',
      textTransform: 'uppercase',
      letterSpacing: '.1em',
      fontWeight: 700,
      marginBottom: 8,
      display: 'flex',
      alignItems: 'center',
      gap: 8
    }
  }, "Coverage by control family", /*#__PURE__*/React.createElement("span", {
    style: {
      fontSize: 11,
      color: 'var(--text-soft)',
      textTransform: 'none',
      letterSpacing: 0,
      fontWeight: 400
    }
  }, "· click a row to filter")), /*#__PURE__*/React.createElement(FamilyChartM, {
    families: [...focused.families].sort((a, b) => b.fail - a.fail),
    focused: family,
    onFocus: setFamily
  })))))));
}

// ======================== Filter bar ========================
function FilterBar({
  filters,
  setFilters,
  counts,
  total,
  search,
  setSearch,
  inFindings
}) {
  const [domainOpen, setDomainOpen] = useState(false);
  const [fwOpen, setFwOpen] = useState(false);
  const domainRef = useRef(null);
  const fwRef = useRef(null);
  useEffect(() => {
    if (!domainOpen) return;
    const onKey = e => {
      if (e.key === 'Escape') setDomainOpen(false);
    };
    const onOutside = e => {
      if (domainRef.current && !domainRef.current.contains(e.target)) setDomainOpen(false);
    };
    document.addEventListener('keydown', onKey);
    document.addEventListener('mousedown', onOutside);
    return () => {
      document.removeEventListener('keydown', onKey);
      document.removeEventListener('mousedown', onOutside);
    };
  }, [domainOpen]);
  useEffect(() => {
    if (!fwOpen) return;
    const onKey = e => {
      if (e.key === 'Escape') setFwOpen(false);
    };
    const onOutside = e => {
      if (fwRef.current && !fwRef.current.contains(e.target)) setFwOpen(false);
    };
    document.addEventListener('keydown', onKey);
    document.addEventListener('mousedown', onOutside);
    return () => {
      document.removeEventListener('keydown', onKey);
      document.removeEventListener('mousedown', onOutside);
    };
  }, [fwOpen]);
  const update = (k, v) => {
    setFilters(f => {
      const cur = new Set(f[k]);
      if (cur.has(v)) cur.delete(v);else cur.add(v);
      return {
        ...f,
        [k]: [...cur]
      };
    });
  };
  const active = filters.status.length + (filters.sequence || []).length + filters.severity.length + filters.framework.length + filters.domain.length + (filters.profile || []).length + (filters.area || []).length;
  // #1060: area filter set by a posture tile. Shown only while active, as a
  // removable chip, because it has no picker of its own.
  const areaGroup = (filters.area || []).length === 0 ? null : /*#__PURE__*/React.createElement("div", {
    className: "filter-group"
  }, /*#__PURE__*/React.createElement("span", {
    className: "filter-group-label"
  }, "Area"), filters.area.map(id => {
    const def = PT_TILE_DEFS.find(d => d.id === id);
    const n = FINDINGS.filter(f => ptTileHasCheck(id, f.checkId)).length;
    return /*#__PURE__*/React.createElement("button", {
      key: id,
      className: "chip selected",
      onClick: () => update('area', id),
      title: "Remove this area filter"
    }, def ? def.label : id, /*#__PURE__*/React.createElement("span", {
      className: "ct"
    }, n), /*#__PURE__*/React.createElement("span", {
      "aria-hidden": "true",
      style: {
        marginLeft: 4
      }
    }, "×"));
  }));
  const hasActiveFilters = search.length > 0 || active > 0;
  const isActive = hasActiveFilters && inFindings;

  // [data-value, css-class, optional-display-label]
  const statusChips = [['Fail', 'fail'], ['Warning', 'warn'], ['Review', 'review'], ['Pass', 'pass'], ['Info', 'info'], ['Skipped', 'skipped'], ['Unknown', 'unknown'], ['NotApplicable', 'notapplicable', 'Not Applicable'], ['NotLicensed', 'notlicensed', 'Not Licensed']];
  const sevChips = [['critical', 'crit', 'Critical'], ['high', 'high', 'High'], ['medium', 'med', 'Medium'], ['low', 'low', 'Low']];
  // #898: sequence chips. Multi-select; matches the table column + state-strip
  // pill semantics. Lane (now/soon/later) for active remediation; "done" for
  // Pass status; the "—" / no-sequence case is filtered via "none".
  const seqChips = [['now', 'now', 'Now'], ['soon', 'next', 'Next'], ['later', 'later', 'Later'], ['done', 'done', 'Done']];
  const DOM_ORDER = ['Entra ID', 'Conditional Access', 'Enterprise Apps', 'Exchange Online', 'Intune', 'Defender', 'Purview / Compliance', 'SharePoint & OneDrive', 'Teams', 'Forms', 'Power BI', 'Power Platform', 'Active Directory', 'SOC 2', 'Value Opportunity'];
  const domainList = DOM_ORDER.filter(d => counts.domain[d]).concat(Object.keys(counts.domain).filter(d => !DOM_ORDER.includes(d)).sort());

  // Issue #847: level chip group renders inline alongside other groups (no
  // longer a dedicated row). Compute it eagerly so JSX stays flat.
  const levelGroup = (() => {
    const singleFw = filters.framework.length === 1 ? filters.framework[0] : null;
    if (!singleFw) return null;
    const isCmmc = singleFw.startsWith('cmmc');
    const isCis = singleFw.startsWith('cis-');
    if (!isCmmc && !isCis) return null;
    const c = {
      L1: 0,
      L2: 0,
      L3: 0,
      E3: 0,
      E5only: 0
    };
    FINDINGS.forEach(f => {
      const profs = [].concat(f.fwMeta?.[singleFw]?.profiles || []);
      if (profs.length === 0) return;
      // Issue #844: chip counts reflect the registry's exact tags. No
      // synthetic inheritance. See docs/LEVELS.md.
      if (matchProfileToken(profs, 'L1')) c.L1++;
      if (matchProfileToken(profs, 'L2')) c.L2++;
      if (matchProfileToken(profs, 'L3')) c.L3++;
      const hasE3 = profs.some(p => p.startsWith('E3'));
      if (hasE3) c.E3++;else c.E5only++;
    });
    const tokenList = isCmmc ? ['L1', 'L2', 'L3'].filter(t => c[t] > 0) : ['L1', 'L2', 'E3', 'E5only'].filter(t => c[t] > 0);
    if (!tokenList.length) return null;
    const lvlCss = {
      L1: 'level',
      L2: 'level2',
      L3: 'level3',
      E3: 'lic',
      E5only: 'lic5'
    };
    const lvlLabel = {
      L1: 'L1',
      L2: 'L2',
      L3: 'L3',
      E3: 'E3',
      E5only: 'E5 only'
    };
    return /*#__PURE__*/React.createElement("div", {
      className: "filter-group"
    }, /*#__PURE__*/React.createElement("span", {
      className: "filter-group-label"
    }, "Level"), tokenList.map(tok => /*#__PURE__*/React.createElement("button", {
      key: tok,
      className: 'chip ' + (lvlCss[tok] || 'level') + ((filters.profile || []).includes(tok) ? ' selected' : ''),
      onClick: () => update('profile', tok)
    }, lvlLabel[tok], /*#__PURE__*/React.createElement("span", {
      className: "ct"
    }, c[tok] || 0))));
  })();
  return /*#__PURE__*/React.createElement("div", {
    className: 'filter-bar' + (isActive ? ' filter-bar-active' : '')
  }, /*#__PURE__*/React.createElement("div", {
    className: "fb-row fb-row-search"
  }, /*#__PURE__*/React.createElement("div", {
    className: "fb-search"
  }, /*#__PURE__*/React.createElement("svg", {
    width: "15",
    height: "15",
    viewBox: "0 0 16 16",
    fill: "none",
    stroke: "currentColor",
    strokeWidth: "1.6"
  }, /*#__PURE__*/React.createElement("circle", {
    cx: "7",
    cy: "7",
    r: "5"
  }), /*#__PURE__*/React.createElement("path", {
    d: "M11 11l3 3"
  })), /*#__PURE__*/React.createElement("input", {
    value: search,
    onChange: e => setSearch(e.target.value),
    placeholder: "Search findings, check IDs, categories…"
  }), search && /*#__PURE__*/React.createElement("button", {
    className: "fb-clear-x",
    onClick: () => setSearch(''),
    "aria-label": "Clear"
  }, "×"))), /*#__PURE__*/React.createElement("div", {
    className: "fb-row fb-row-flow"
  }, areaGroup, areaGroup && /*#__PURE__*/React.createElement("div", {
    className: "filter-divider"
  }), /*#__PURE__*/React.createElement("div", {
    className: "filter-group"
  }, /*#__PURE__*/React.createElement("span", {
    className: "filter-group-label"
  }, "Status"), statusChips.filter(([v]) => (counts.status[v] || 0) > 0 || filters.status.includes(v)).map(([v, cls, label]) => /*#__PURE__*/React.createElement("button", {
    key: v,
    className: 'chip ' + cls + (filters.status.includes(v) ? ' selected' : ''),
    onClick: () => update('status', v),
    title: STATUS_TIP[v]
  }, /*#__PURE__*/React.createElement("span", {
    className: "dot"
  }), label || v, /*#__PURE__*/React.createElement("span", {
    className: "ct"
  }, counts.status[v] || 0)))), /*#__PURE__*/React.createElement("div", {
    className: "filter-divider"
  }), /*#__PURE__*/React.createElement("div", {
    className: "filter-group"
  }, /*#__PURE__*/React.createElement("span", {
    className: "filter-group-label"
  }, "Sequence"), seqChips.filter(([v]) => (counts.sequence?.[v] || 0) > 0 || (filters.sequence || []).includes(v)).map(([v, cls, label]) => /*#__PURE__*/React.createElement("button", {
    key: v,
    className: 'chip ' + cls + ((filters.sequence || []).includes(v) ? ' selected' : ''),
    onClick: () => update('sequence', v)
  }, label, /*#__PURE__*/React.createElement("span", {
    className: "ct"
  }, counts.sequence?.[v] || 0)))), /*#__PURE__*/React.createElement("div", {
    className: "filter-divider"
  }), /*#__PURE__*/React.createElement("div", {
    className: "filter-group"
  }, /*#__PURE__*/React.createElement("span", {
    className: "filter-group-label"
  }, "Severity"), sevChips.map(([v, cls, label]) => /*#__PURE__*/React.createElement("button", {
    key: v,
    className: 'chip ' + cls + (filters.severity.includes(v) ? ' selected' : ''),
    onClick: () => update('severity', v)
  }, /*#__PURE__*/React.createElement("span", {
    className: "dot"
  }), label, /*#__PURE__*/React.createElement("span", {
    className: "ct"
  }, counts.severity[v] || 0)))), /*#__PURE__*/React.createElement("div", {
    className: "filter-divider"
  }), /*#__PURE__*/React.createElement("div", {
    className: "filter-group",
    ref: fwRef
  }, /*#__PURE__*/React.createElement("span", {
    className: "filter-group-label"
  }, "Framework"), /*#__PURE__*/React.createElement("button", {
    className: 'chip chip-more' + (filters.framework.length ? ' selected' : ''),
    onClick: () => setFwOpen(o => !o)
  }, filters.framework.length ? `${filters.framework.length} selected` : 'All frameworks', /*#__PURE__*/React.createElement("svg", {
    width: "10",
    height: "10",
    viewBox: "0 0 10 10",
    style: {
      marginLeft: 4,
      opacity: .6
    }
  }, /*#__PURE__*/React.createElement("path", {
    d: "M2 3l3 3 3-3",
    stroke: "currentColor",
    strokeWidth: "1.4",
    fill: "none"
  }))), fwOpen && /*#__PURE__*/React.createElement("div", {
    className: "domain-menu"
  }, FRAMEWORKS.map(f => /*#__PURE__*/React.createElement("label", {
    key: f.id,
    className: 'domain-opt' + (filters.framework.includes(f.id) ? ' sel' : '')
  }, /*#__PURE__*/React.createElement("input", {
    type: "checkbox",
    checked: filters.framework.includes(f.id),
    onChange: () => update('framework', f.id)
  }), /*#__PURE__*/React.createElement("span", {
    style: {
      fontFamily: 'var(--font-mono)',
      fontSize: 12
    }
  }, f.id), /*#__PURE__*/React.createElement("span", {
    className: "ct"
  }, counts.framework[f.id] || 0))))), /*#__PURE__*/React.createElement("div", {
    className: "filter-divider"
  }), /*#__PURE__*/React.createElement("div", {
    className: "filter-group",
    ref: domainRef
  }, /*#__PURE__*/React.createElement("span", {
    className: "filter-group-label"
  }, "Domain"), /*#__PURE__*/React.createElement("button", {
    className: 'chip chip-more' + (filters.domain.length ? ' selected' : ''),
    onClick: () => setDomainOpen(o => !o)
  }, filters.domain.length ? `${filters.domain.length} selected` : 'All domains', /*#__PURE__*/React.createElement("svg", {
    width: "10",
    height: "10",
    viewBox: "0 0 10 10",
    style: {
      marginLeft: 4,
      opacity: .6
    }
  }, /*#__PURE__*/React.createElement("path", {
    d: "M2 3l3 3 3-3",
    stroke: "currentColor",
    strokeWidth: "1.4",
    fill: "none"
  }))), domainOpen && /*#__PURE__*/React.createElement("div", {
    className: "domain-menu"
  }, domainList.map(d => /*#__PURE__*/React.createElement("label", {
    key: d,
    className: 'domain-opt' + (filters.domain.includes(d) ? ' sel' : '')
  }, /*#__PURE__*/React.createElement("input", {
    type: "checkbox",
    checked: filters.domain.includes(d),
    onChange: () => update('domain', d)
  }), /*#__PURE__*/React.createElement("span", null, d), /*#__PURE__*/React.createElement("span", {
    className: "ct"
  }, counts.domain[d] || 0))))), levelGroup && /*#__PURE__*/React.createElement("div", {
    className: "filter-divider"
  }), levelGroup, active > 0 && /*#__PURE__*/React.createElement("button", {
    className: "filter-clear filter-clear-inline",
    onClick: () => setFilters({
      status: [],
      sequence: [],
      severity: [],
      framework: [],
      domain: [],
      profile: [],
      area: []
    })
  }, "Clear ", active, " filter", active === 1 ? '' : 's')));
}

// ======================== Search highlight helper ========================
function Highlight({
  text,
  query
}) {
  if (!query || !text) return text || null;
  const str = String(text);
  const q = query.toLowerCase();
  const parts = [];
  let lower = str.toLowerCase();
  let last = 0,
    idx;
  while ((idx = lower.indexOf(q, last)) !== -1) {
    if (idx > last) parts.push(str.slice(last, idx));
    parts.push(/*#__PURE__*/React.createElement("mark", {
      key: idx,
      className: "search-hl"
    }, str.slice(idx, idx + q.length)));
    last = idx + q.length;
  }
  if (last < str.length) parts.push(str.slice(last));
  return parts.length ? parts : text;
}

// ======================== Findings table ========================
// #917: Column widths use minmax(min, preferred) so the table can shrink
// gracefully on narrow viewports instead of overflowing horizontally. The
// 'finding' column carries the 1fr term so leftover space flows there on
// wide displays. User-resized widths (colWidths[id]) snap to a px value
// and override the minmax form for that column.
// --------------------- Status legend (#962) ---------------------
// Plain-language key for the table's full nine-status vocabulary. The note
// line explains how summary charts group the last four as "Not assessed" so
// the two layers never read as contradictory. beforeprint forces it open so
// printed/PDF copies always include the key.
function StatusLegend() {
  const [open, setOpen] = useState(false);
  useEffect(() => {
    const expand = () => setOpen(true);
    window.addEventListener('beforeprint', expand);
    return () => window.removeEventListener('beforeprint', expand);
  }, []);
  const statusOrder = ['Pass', 'Fail', 'Warning', 'Review', 'Info', 'Skipped', 'Unknown', 'NotApplicable', 'NotLicensed'];
  const sevOrder = ['critical', 'high', 'medium', 'low'];
  return /*#__PURE__*/React.createElement("details", {
    className: "status-legend",
    open: open,
    onToggle: e => setOpen(e.target.open)
  }, /*#__PURE__*/React.createElement("summary", null, "How to read this table"), /*#__PURE__*/React.createElement("div", {
    className: "status-legend-grid"
  }, statusOrder.map(s => /*#__PURE__*/React.createElement(React.Fragment, {
    key: s
  }, /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("span", {
    className: 'status-badge ' + STATUS_COLORS[s]
  }, /*#__PURE__*/React.createElement("span", {
    className: "dot"
  }), statusLabel(s))), /*#__PURE__*/React.createElement("span", {
    className: "status-legend-desc"
  }, STATUS_TIP[s])))), /*#__PURE__*/React.createElement("div", {
    className: "status-legend-note"
  }, "Only Pass, Fail, and Warning count toward scores. The last four statuses appear in full here and are grouped as a single muted \"", NOT_ASSESSED_LABEL, "\" entry in the summary charts above."), /*#__PURE__*/React.createElement("div", {
    className: "status-legend-grid"
  }, sevOrder.map(s => /*#__PURE__*/React.createElement(React.Fragment, {
    key: s
  }, /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("span", {
    className: 'sev-badge ' + s
  }, /*#__PURE__*/React.createElement("span", {
    className: "bar"
  }, /*#__PURE__*/React.createElement("i", null), /*#__PURE__*/React.createElement("i", null), /*#__PURE__*/React.createElement("i", null), /*#__PURE__*/React.createElement("i", null)), /*#__PURE__*/React.createElement("span", null, SEV_LABEL[s]))), /*#__PURE__*/React.createElement("span", {
    className: "status-legend-desc"
  }, SEV_TIP[s])))));
}
const ALL_COLS = [{
  id: 'status',
  label: 'Status',
  width: 'minmax(60px, 80px)'
}, {
  id: 'finding',
  label: 'Finding',
  width: 'minmax(180px, 1.5fr)'
}, {
  id: 'domain',
  label: 'Domain',
  width: 'minmax(90px, 140px)'
}, {
  id: 'controlId',
  label: 'Control #',
  width: 'minmax(70px, 100px)'
}, {
  id: 'checkId',
  label: 'CheckID',
  width: 'minmax(100px, 160px)'
}, {
  id: 'sequence',
  label: 'Sequence',
  width: 'minmax(70px, 90px)'
}, {
  id: 'severity',
  label: 'Severity',
  width: 'minmax(70px, 100px)'
}, {
  id: 'frameworks',
  label: 'Frameworks',
  width: 'minmax(80px, 120px)'
}];
// #898 + #917: include sequence in default visible columns. Sequence sits
// immediately to the left of severity per #917 so the workflow signal
// (Now/Next/Later) reads adjacent to the priority signal (Severity).
// #962: checkId ships hidden — internal identifiers overwhelm non-technical
// readers. Still listed in ALL_COLS, so the Columns picker can re-enable it
// (per-session; visibility is deliberately not persisted).
const DEFAULT_COLS = ['status', 'finding', 'domain', 'controlId', 'sequence', 'severity'];

// Issue #846: enum orderings for sort. Status uses the "worst first" order
// that matches the row-color severity ramp; severity uses the standard
// critical-down ordering.
const FT_STATUS_ORDER = ['Fail', 'Warning', 'Review', 'Pass', 'Info', 'Skipped', 'Unknown', 'NotApplicable', 'NotLicensed'];
const FT_SEV_ORDER = ['critical', 'high', 'medium', 'low', 'info'];
// #898: sequence sort = workflow priority order. Now/Next/Later for active
// remediation, then Done (Pass), then "—" (everything else).
const FT_SEQ_ORDER = ['now', 'soon', 'later', 'done', 'none'];
const FT_SORTABLE = new Set(['status', 'sequence', 'finding', 'domain', 'checkId', 'severity']);
function FindingsTable({
  filters,
  search,
  focusFinding,
  onFocusClear,
  onMatchesChange,
  editMode,
  hiddenFindings,
  onHide,
  onHideBulk,
  onRestoreAll
}) {
  const {
    open: sectionOpen,
    headProps
  } = useCollapsibleSection();
  const [open, setOpen] = useState(new Set());
  const [visibleCols, setVisibleCols] = useState(DEFAULT_COLS);
  const [colPickerOpen, setColPickerOpen] = useState(false);
  const colPickerRef = useRef(null);

  // Issue #846: sort + resize. Both persist per-tenant in localStorage so
  // user preferences survive a refresh.
  const [sort, setSort] = useState(() => {
    try {
      const raw = localStorage.getItem(LS('m365-findings-sort'));
      return raw ? JSON.parse(raw) : null;
    } catch {
      return null;
    }
  });
  const [colWidths, setColWidths] = useState(() => {
    try {
      const raw = localStorage.getItem(LS('m365-col-widths'));
      return raw ? JSON.parse(raw) : {};
    } catch {
      return {};
    }
  });
  // #917: per-user column order. Initialised from DEFAULT_COLS with any
  // missing IDs (e.g. ones added in a later release) appended in their
  // ALL_COLS order, and any stale IDs (removed columns) dropped.
  const [colOrder, setColOrder] = useState(() => {
    try {
      const raw = localStorage.getItem(LS('m365-col-order'));
      const stored = raw ? JSON.parse(raw) : null;
      if (Array.isArray(stored) && stored.length) {
        const known = new Set(ALL_COLS.map(c => c.id));
        const filtered = stored.filter(id => known.has(id));
        const missing = ALL_COLS.map(c => c.id).filter(id => !filtered.includes(id));
        return [...filtered, ...missing];
      }
    } catch {}
    return ALL_COLS.map(c => c.id);
  });
  // #917: drag-and-drop reorder state. dragColId is the column currently
  // being dragged; dropTargetId is the column the cursor is over.
  const [dragColId, setDragColId] = useState(null);
  const [dropTargetId, setDropTargetId] = useState(null);
  useEffect(() => {
    try {
      localStorage.setItem(LS('m365-findings-sort'), JSON.stringify(sort));
    } catch {}
  }, [sort]);
  useEffect(() => {
    try {
      localStorage.setItem(LS('m365-col-widths'), JSON.stringify(colWidths));
    } catch {}
  }, [colWidths]);
  useEffect(() => {
    try {
      localStorage.setItem(LS('m365-col-order'), JSON.stringify(colOrder));
    } catch {}
  }, [colOrder]);
  const onColDragStart = (colId, ev) => {
    setDragColId(colId);
    try {
      ev.dataTransfer.effectAllowed = 'move';
      ev.dataTransfer.setData('text/plain', colId);
    } catch {}
  };
  const onColDragOver = (colId, ev) => {
    if (!dragColId || dragColId === colId) return;
    ev.preventDefault();
    if (dropTargetId !== colId) setDropTargetId(colId);
  };
  const onColDrop = (colId, ev) => {
    ev.preventDefault();
    if (!dragColId || dragColId === colId) {
      setDragColId(null);
      setDropTargetId(null);
      return;
    }
    setColOrder(o => {
      const next = o.filter(id => id !== dragColId);
      const idx = next.indexOf(colId);
      if (idx < 0) return o;
      next.splice(idx, 0, dragColId);
      return next;
    });
    setDragColId(null);
    setDropTargetId(null);
  };
  const onColDragEnd = () => {
    setDragColId(null);
    setDropTargetId(null);
  };

  // Cycle sort: none → asc → desc → none.
  const cycleSort = key => setSort(s => {
    if (!s || s.key !== key) return {
      key,
      dir: 'asc'
    };
    if (s.dir === 'asc') return {
      key,
      dir: 'desc'
    };
    return null;
  });

  // Drag handle on the right edge of a header cell. captures the current
  // rendered offsetWidth of the header at mousedown so 'fr'-based columns
  // snap to a px width on first drag.
  const startResize = (colId, ev) => {
    ev.preventDefault();
    ev.stopPropagation();
    const headerCell = ev.currentTarget.parentElement;
    const startX = ev.clientX;
    const startWidth = headerCell.offsetWidth;
    const onMove = e => {
      const next = Math.max(60, Math.round(startWidth + (e.clientX - startX)));
      setColWidths(w => ({
        ...w,
        [colId]: next
      }));
    };
    const onUp = () => {
      document.removeEventListener('mousemove', onMove);
      document.removeEventListener('mouseup', onUp);
      document.body.style.cursor = '';
    };
    document.body.style.cursor = 'col-resize';
    document.addEventListener('mousemove', onMove);
    document.addEventListener('mouseup', onUp);
  };
  useEffect(() => {
    if (!colPickerOpen) return;
    const onKey = e => {
      if (e.key === 'Escape') setColPickerOpen(false);
    };
    const onOut = e => {
      if (colPickerRef.current && !colPickerRef.current.contains(e.target)) setColPickerOpen(false);
    };
    document.addEventListener('keydown', onKey);
    document.addEventListener('mousedown', onOut);
    return () => {
      document.removeEventListener('keydown', onKey);
      document.removeEventListener('mousedown', onOut);
    };
  }, [colPickerOpen]);

  // Issue #697: track the previously focused finding so smart-search cycling
  // can collapse the prior expanded row. Plain ref — does not trigger renders.
  const prevFocusRef = useRef(null);
  useEffect(() => {
    if (!focusFinding) return;
    // Expand the new match and collapse the previously cycled-to one. Indices
    // in the `open` Set track positions in `filtered`, so this only works if
    // the row actually appears in the current filtered view.
    setOpen(o => {
      const n = new Set(o);
      const prev = prevFocusRef.current;
      if (prev && prev !== focusFinding) {
        const prevIdx = sortedFiltered.findIndex(f => f.checkId === prev);
        if (prevIdx >= 0) n.delete(prevIdx);
      }
      const idx = sortedFiltered.findIndex(f => f.checkId === focusFinding);
      if (idx >= 0) n.add(idx);
      return n;
    });
    prevFocusRef.current = focusFinding;
    const timer = setTimeout(() => {
      const rowId = 'finding-row-' + focusFinding.replace(/\./g, '-');
      const el = document.getElementById(rowId);
      if (el) {
        el.scrollIntoView({
          behavior: 'smooth',
          block: 'center'
        });
        el.classList.add('highlight-focus');
        setTimeout(() => {
          el.classList.remove('highlight-focus');
          onFocusClear?.();
        }, 2500);
      }
    }, 150);
    return () => clearTimeout(timer);
  }, [focusFinding]);
  const toggleCol = id => setVisibleCols(v => v.includes(id) ? v.length > 1 ? v.filter(c => c !== id) : v : [...v, id]);

  // #917: render columns in user-specified colOrder (filtered by visible).
  const colMap = new Map(ALL_COLS.map(c => [c.id, c]));
  const cols = colOrder.filter(id => visibleCols.includes(id)).map(id => colMap.get(id)).filter(Boolean);
  // Issue #846: per-column custom widths override the default. fr columns
  // stay fr until the user drags, then they snap to px.
  const gridTpl = cols.map(c => colWidths[c.id] ? colWidths[c.id] + 'px' : c.width).join(' ') + ' 28px';

  // Issue #697: publish the current filtered set up to App so the smart-search
  // counter and Enter-cycling can operate over the same in-view findings.
  // Empty array when no search query — counter hides and cycling no-ops.

  const filtered = useMemo(() => {
    const s = search.toLowerCase();
    return FINDINGS.filter(f => {
      if (!editMode && hiddenFindings?.has(f.checkId)) return false;
      if (filters.status.length && !filters.status.includes(f.status)) return false;
      if ((filters.sequence || []).length) {
        // #898: sequence filter — match the same logic as the column pill
        const seq = f.lane && LANE_LABELS[f.lane] ? f.lane : f.status === 'Pass' ? 'done' : null;
        if (!seq || !filters.sequence.includes(seq)) return false;
      }
      if (filters.severity.length && !filters.severity.includes(f.severity)) return false;
      if (filters.framework.length && !f.frameworks.some(fw => filters.framework.includes(fw))) return false;
      if (filters.domain.length && !filters.domain.includes(f.domain)) return false;
      if ((filters.area || []).length && !filters.area.some(id => ptTileHasCheck(id, f.checkId))) return false;
      if ((filters.profile || []).length) {
        const activeFw = filters.framework.length === 1 ? filters.framework[0] : null;
        const fProfiles = activeFw ? [].concat(f.fwMeta?.[activeFw]?.profiles || []) : [];
        if (!filters.profile.some(token => matchProfileToken(fProfiles, token))) return false;
      }
      if (s) {
        const hay = (f.setting + ' ' + f.checkId + ' ' + f.current + ' ' + f.recommended + ' ' + f.remediation + ' ' + f.domain + ' ' + f.section).toLowerCase();
        if (!hay.includes(s)) return false;
      }
      return true;
    });
  }, [filters, search, editMode, hiddenFindings]);

  // Issue #846: sorted view layered on top of the filter pipeline. When sort
  // is null (default), original order is preserved. Status and severity sort
  // by enum index so 'Fail' beats 'Pass' regardless of dir; other columns use
  // locale string compare.
  const sortedFiltered = useMemo(() => {
    if (!sort) return filtered;
    const arr = [...filtered];
    const cmp = (a, b) => {
      let av, bv;
      const seqRank = f => {
        if (f.lane && FT_SEQ_ORDER.includes(f.lane)) return FT_SEQ_ORDER.indexOf(f.lane);
        if (f.status === 'Pass') return FT_SEQ_ORDER.indexOf('done');
        return FT_SEQ_ORDER.indexOf('none');
      };
      if (sort.key === 'status') {
        av = FT_STATUS_ORDER.indexOf(a.status);
        bv = FT_STATUS_ORDER.indexOf(b.status);
      } else if (sort.key === 'sequence') {
        av = seqRank(a);
        bv = seqRank(b);
      } else if (sort.key === 'severity') {
        av = FT_SEV_ORDER.indexOf(a.severity);
        bv = FT_SEV_ORDER.indexOf(b.severity);
      } else if (sort.key === 'finding') {
        av = (a.setting || '').toLowerCase();
        bv = (b.setting || '').toLowerCase();
      } else if (sort.key === 'domain') {
        av = (a.domain || '').toLowerCase();
        bv = (b.domain || '').toLowerCase();
      } else if (sort.key === 'checkId') {
        av = (a.checkId || '').toLowerCase();
        bv = (b.checkId || '').toLowerCase();
      } else {
        av = 0;
        bv = 0;
      }
      if (av < bv) return sort.dir === 'asc' ? -1 : 1;
      if (av > bv) return sort.dir === 'asc' ? 1 : -1;
      return 0;
    };
    arr.sort(cmp);
    return arr;
  }, [filtered, sort]);

  // Issue #697: publish matches up to App. Only emit when there is a query;
  // empty list when search is cleared so the counter hides and cycling no-ops.
  useEffect(() => {
    if (!onMatchesChange) return;
    onMatchesChange(search ? sortedFiltered.map(f => f.checkId) : []);
  }, [sortedFiltered, search, onMatchesChange]);
  const isFiltered = search.length > 0 || filters.status.length > 0 || filters.severity.length > 0 || filters.framework.length > 0 || filters.domain.length > 0 || (filters.profile || []).length > 0 || (filters.area || []).length > 0;
  const toggle = i => setOpen(o => {
    const n = new Set(o);
    if (n.has(i)) n.delete(i);else n.add(i);
    return n;
  });
  const hl = (text, q) => {
    if (!q || !text) return text;
    const i = text.toLowerCase().indexOf(q.toLowerCase());
    if (i === -1) return text;
    return [text.slice(0, i), /*#__PURE__*/React.createElement("span", {
      style: {
        background: 'var(--accent-soft)',
        color: 'var(--accent-text)',
        borderRadius: 2,
        padding: '0 1px'
      }
    }, text.slice(i, i + q.length)), text.slice(i + q.length)];
  };
  const renderCell = (colId, f) => {
    switch (colId) {
      case 'status':
        return /*#__PURE__*/React.createElement("div", {
          key: "status",
          style: {
            display: 'flex',
            flexDirection: 'column',
            gap: 3
          }
        }, /*#__PURE__*/React.createElement("span", {
          className: 'status-badge ' + STATUS_COLORS[f.status],
          title: STATUS_TIP[f.status]
        }, /*#__PURE__*/React.createElement("span", {
          className: "dot"
        }), statusLabel(f.status)), f.intentDesign && /*#__PURE__*/React.createElement("span", {
          className: "badge-intent"
        }, "By Design"));
      case 'sequence':
        {
          // #898: same pill UX as the state strip in #896. Pass→Done, lane→
          // coloured pill, otherwise muted dash.
          const isPass = f.status === 'Pass';
          if (f.lane && LANE_LABELS[f.lane]) {
            return /*#__PURE__*/React.createElement("div", {
              key: "sequence"
            }, /*#__PURE__*/React.createElement("span", {
              className: 'fdc-pill ' + LANE_CSS[f.lane]
            }, LANE_LABELS[f.lane]));
          }
          if (isPass) {
            return /*#__PURE__*/React.createElement("div", {
              key: "sequence"
            }, /*#__PURE__*/React.createElement("span", {
              className: "fdc-pill done"
            }, "Done"));
          }
          return /*#__PURE__*/React.createElement("div", {
            key: "sequence"
          }, /*#__PURE__*/React.createElement("span", {
            style: {
              color: 'var(--muted)'
            }
          }, "—"));
        }
      case 'finding':
        return /*#__PURE__*/React.createElement("div", {
          key: "finding",
          className: "finding-title"
        }, /*#__PURE__*/React.createElement("div", {
          className: "t"
        }, /*#__PURE__*/React.createElement(Highlight, {
          text: f.setting,
          query: search
        })), /*#__PURE__*/React.createElement("div", {
          className: "sub"
        }, /*#__PURE__*/React.createElement(Highlight, {
          text: f.section,
          query: search
        })));
      case 'domain':
        return /*#__PURE__*/React.createElement("div", {
          key: "domain",
          className: "finding-dom"
        }, /*#__PURE__*/React.createElement(Highlight, {
          text: f.domain,
          query: search
        }));
      case 'controlId':
        {
          const activeFw = filters.framework.length === 1 ? filters.framework[0] : null;
          const meta = activeFw ? f.fwMeta?.[activeFw] : null;
          const FW_PREF = ['cis-m365-v7', 'cis-m365-v6', 'nist-800-53', 'cmmc', 'nist-csf', 'iso-27001'];
          const cid = meta?.controlId || (() => {
            if (!f.fwMeta) return null;
            for (const fw of FW_PREF) {
              if (f.fwMeta[fw]?.controlId) return f.fwMeta[fw].controlId;
            }
            const first = Object.values(f.fwMeta).find(v => v?.controlId);
            return first?.controlId || null;
          })();
          const profiles = activeFw ? [].concat(meta?.profiles || []) : [];
          // Handles both "E3-L1" (CIS) and bare "L1" (CMMC) profile formats
          const rawLevels = [...new Set(profiles.flatMap(p => {
            const m = p.match(/(L\d+)/);
            return m ? [m[1]] : [];
          }))].sort();
          // For CMMC (cumulative model) show only the highest level; for others show full set
          const isCmmcFw = activeFw?.startsWith('cmmc');
          const lvl = isCmmcFw && rawLevels.length > 1 ? rawLevels[rawLevels.length - 1] : rawLevels.join('+');
          const lvlCls = lvl === 'L3' ? 'level3' : lvl.includes('L2') && !lvl.includes('L1') ? 'level2' : 'level';
          const lic = profiles.some(p => p.startsWith('E3')) && profiles.some(p => p.startsWith('E5')) ? 'E3+E5' : profiles.some(p => p.startsWith('E5')) ? 'E5' : profiles.some(p => p.startsWith('E3')) ? 'E3' : '';
          return /*#__PURE__*/React.createElement("div", {
            key: "controlId",
            style: {
              display: 'flex',
              flexDirection: 'column',
              gap: 2,
              minWidth: 0
            }
          }, /*#__PURE__*/React.createElement("span", {
            className: "check-id check-id-truncate",
            style: cid ? undefined : {
              color: 'var(--muted)',
              fontStyle: 'italic'
            },
            title: cid || ''
          }, cid || '—'), (lvl || lic) && /*#__PURE__*/React.createElement("span", {
            style: {
              display: 'inline-flex',
              gap: 3
            }
          }, lvl && /*#__PURE__*/React.createElement("span", {
            className: 'fw-profile-chip ' + lvlCls
          }, lvl), lic && /*#__PURE__*/React.createElement("span", {
            className: 'fw-profile-chip ' + (lic === 'E5' ? 'lic5' : 'lic')
          }, lic)));
        }
      case 'checkId':
        return /*#__PURE__*/React.createElement("div", {
          key: "checkId",
          className: "check-id"
        }, /*#__PURE__*/React.createElement(Highlight, {
          text: f.checkId,
          query: search
        }));
      case 'severity':
        return /*#__PURE__*/React.createElement("div", {
          key: "severity"
        }, /*#__PURE__*/React.createElement("span", {
          className: 'sev-badge ' + f.severity
        }, /*#__PURE__*/React.createElement("span", {
          className: "bar"
        }, /*#__PURE__*/React.createElement("i", null), /*#__PURE__*/React.createElement("i", null), /*#__PURE__*/React.createElement("i", null), /*#__PURE__*/React.createElement("i", null)), /*#__PURE__*/React.createElement("span", null, SEV_LABEL[f.severity])));
      case 'frameworks':
        return /*#__PURE__*/React.createElement("div", {
          key: "frameworks",
          className: "fw-list"
        }, f.frameworks.map(fw => /*#__PURE__*/React.createElement("span", {
          key: fw,
          className: "fw-pill"
        }, fw)));
      default:
        return null;
    }
  };
  return /*#__PURE__*/React.createElement("section", {
    className: "block",
    id: "findings"
  }, /*#__PURE__*/React.createElement("div", headProps, /*#__PURE__*/React.createElement("span", {
    className: "eyebrow"
  }, "03 · Detail"), /*#__PURE__*/React.createElement("h2", null, "All findings", isFiltered ? /*#__PURE__*/React.createElement("span", {
    style: {
      marginLeft: 8,
      fontSize: 12,
      fontWeight: 500,
      background: 'var(--accent-soft)',
      border: '1px solid var(--accent-border)',
      color: 'var(--accent-text)',
      borderRadius: 20,
      padding: '2px 10px',
      verticalAlign: 'middle'
    }
  }, "Showing ", sortedFiltered.length, " of ", FINDINGS.length) : /*#__PURE__*/React.createElement("span", {
    style: {
      fontWeight: 400,
      color: 'var(--muted)',
      fontSize: 13
    }
  }, " · ", FINDINGS.length, " total")), editMode && hiddenFindings?.size > 0 && /*#__PURE__*/React.createElement("button", {
    className: "restore-all-btn",
    onClick: e => {
      e.stopPropagation();
      onRestoreAll();
    }
  }, "↩ Restore ", hiddenFindings.size, " hidden"), /*#__PURE__*/React.createElement("button", {
    className: "chip chip-more",
    style: {
      marginLeft: 12,
      flexShrink: 0
    },
    onClick: e => {
      e.stopPropagation();
      setOpen(open.size === sortedFiltered.length && sortedFiltered.length > 0 ? new Set() : new Set(sortedFiltered.map((_, i) => i)));
    },
    title: open.size === sortedFiltered.length && sortedFiltered.length > 0 ? 'Collapse all findings' : 'Expand all findings'
  }, open.size === sortedFiltered.length && sortedFiltered.length > 0 ? '− Collapse all' : '+ Expand all'), /*#__PURE__*/React.createElement("div", {
    ref: colPickerRef,
    style: {
      position: 'relative',
      marginLeft: 8,
      flexShrink: 0
    },
    onClick: e => e.stopPropagation()
  }, /*#__PURE__*/React.createElement("button", {
    className: 'chip chip-more' + (visibleCols.length !== DEFAULT_COLS.length ? ' selected' : ''),
    onClick: () => setColPickerOpen(o => !o),
    title: "Choose columns"
  }, /*#__PURE__*/React.createElement("svg", {
    width: "12",
    height: "12",
    viewBox: "0 0 16 16",
    fill: "none",
    stroke: "currentColor",
    strokeWidth: "1.6",
    style: {
      marginRight: 4
    }
  }, /*#__PURE__*/React.createElement("path", {
    d: "M3 5h10M3 11h10"
  }), /*#__PURE__*/React.createElement("circle", {
    cx: "6",
    cy: "5",
    r: "1.5",
    fill: "currentColor",
    stroke: "none"
  }), /*#__PURE__*/React.createElement("circle", {
    cx: "10",
    cy: "11",
    r: "1.5",
    fill: "currentColor",
    stroke: "none"
  })), "Columns"), colPickerOpen && /*#__PURE__*/React.createElement("div", {
    className: "domain-menu",
    style: {
      right: 0,
      left: 'auto',
      minWidth: 180
    }
  }, ALL_COLS.map(c => /*#__PURE__*/React.createElement("label", {
    key: c.id,
    className: 'domain-opt' + (visibleCols.includes(c.id) ? ' sel' : '')
  }, /*#__PURE__*/React.createElement("input", {
    type: "checkbox",
    checked: visibleCols.includes(c.id),
    onChange: () => toggleCol(c.id)
  }), /*#__PURE__*/React.createElement("span", null, c.label))))), /*#__PURE__*/React.createElement("span", {
    className: "section-chevron",
    "aria-hidden": "true"
  }, sectionOpen ? '▾' : '▸'), /*#__PURE__*/React.createElement("div", {
    className: "hr"
  })), sectionOpen && /*#__PURE__*/React.createElement("div", {
    className: "findings"
  }, /*#__PURE__*/React.createElement(StatusLegend, null), /*#__PURE__*/React.createElement("div", {
    className: "findings-head",
    style: {
      gridTemplateColumns: gridTpl
    }
  }, cols.map(c => {
    const sortable = FT_SORTABLE.has(c.id);
    const isActive = sort?.key === c.id;
    const isDragging = dragColId === c.id;
    const isDropTarget = dropTargetId === c.id && dragColId && dragColId !== c.id;
    return /*#__PURE__*/React.createElement("div", {
      key: c.id,
      className: 'findings-col-head' + (isDragging ? ' col-dragging' : '') + (isDropTarget ? ' col-drop-target' : ''),
      onDragOver: ev => onColDragOver(c.id, ev),
      onDrop: ev => onColDrop(c.id, ev)
    }, /*#__PURE__*/React.createElement("span", {
      className: "findings-col-drag",
      draggable: true,
      onDragStart: ev => onColDragStart(c.id, ev),
      onDragEnd: onColDragEnd,
      title: "Drag to reorder column",
      "aria-label": `Reorder ${c.label} column`
    }, "⋮⋮"), sortable ? /*#__PURE__*/React.createElement("button", {
      type: "button",
      className: 'findings-col-sort' + (isActive ? ' active' : ''),
      onClick: () => cycleSort(c.id),
      title: `Sort by ${c.label}`
    }, /*#__PURE__*/React.createElement("span", null, c.label), /*#__PURE__*/React.createElement("span", {
      className: "findings-col-sort-arrow"
    }, isActive ? sort.dir === 'asc' ? '▲' : '▼' : '')) : /*#__PURE__*/React.createElement("span", null, c.label), /*#__PURE__*/React.createElement("div", {
      className: "findings-col-resize",
      onMouseDown: ev => startResize(c.id, ev),
      onClick: e => e.stopPropagation(),
      title: "Drag to resize"
    }));
  }), /*#__PURE__*/React.createElement("div", null)), sortedFiltered.length === 0 && /*#__PURE__*/React.createElement("div", {
    className: "empty"
  }, "No findings match your filters."), sortedFiltered.map((f, i) => {
    const isOpen = open.has(i);
    const isHidden = hiddenFindings?.has(f.checkId);
    return /*#__PURE__*/React.createElement(React.Fragment, {
      key: i
    }, /*#__PURE__*/React.createElement("div", {
      id: 'finding-row-' + (f.checkId || '').replace(/\./g, '-'),
      className: 'finding-row' + (isOpen ? ' open' : '') + (isHidden ? ' finding-hidden' : ''),
      onClick: () => toggle(i),
      style: {
        gridTemplateColumns: gridTpl
      }
    }, cols.map(c => renderCell(c.id, f)), editMode ? /*#__PURE__*/React.createElement("button", {
      className: 'hide-finding-btn' + (isHidden ? ' restore' : ''),
      title: isHidden ? 'Restore finding' : 'Hide from report',
      onClick: e => {
        e.stopPropagation();
        onHide?.(f.checkId);
      }
    }, isHidden ? '↩' : '✕') : /*#__PURE__*/React.createElement("div", {
      className: "caret"
    }, /*#__PURE__*/React.createElement(Icon.chevron, null))), isOpen && /*#__PURE__*/React.createElement("div", {
      className: "finding-detail fdd"
    }, /*#__PURE__*/React.createElement(FindingCopyButton, {
      f: f
    }), f.intentDesign && /*#__PURE__*/React.createElement("div", {
      className: "intent-callout"
    }, /*#__PURE__*/React.createElement("strong", null, "Intentional by design."), f.intentRationale && /*#__PURE__*/React.createElement("span", null, " ", f.intentRationale)), /*#__PURE__*/React.createElement(FindingStateStrip, {
      f: f
    }), /*#__PURE__*/React.createElement(FindingRiskNarrative, {
      f: f
    }), /*#__PURE__*/React.createElement("div", {
      className: "fdd-legacy-block"
    }, /*#__PURE__*/React.createElement("div", {
      className: "block-title"
    }, "Current value"), /*#__PURE__*/React.createElement("div", {
      className: 'value-box current finding-current-' + statusTier(f.status)
    }, f.current || '—')), /*#__PURE__*/React.createElement("div", {
      className: "fdd-legacy-block"
    }, /*#__PURE__*/React.createElement("div", {
      className: "block-title"
    }, "Recommended value"), /*#__PURE__*/React.createElement("div", {
      className: "value-box recommended"
    }, f.recommended || '—')), f.remediation && /*#__PURE__*/React.createElement("div", {
      className: "finding-remediation fdd-legacy-block"
    }, /*#__PURE__*/React.createElement("div", {
      className: "block-title"
    }, "Remediation"), /*#__PURE__*/React.createElement("div", {
      className: "remediation-text"
    }, f.remediation)), f.references && f.references.length > 0 && /*#__PURE__*/React.createElement("div", {
      className: "finding-learn-more fdd-legacy-block"
    }, /*#__PURE__*/React.createElement("div", {
      className: "block-title"
    }, "Learn more"), f.references.map((r, i) => /*#__PURE__*/React.createElement("a", {
      key: i,
      href: r.url,
      target: "_blank",
      rel: "noreferrer noopener"
    }, "📖 ", r.title, " ↗"))), /*#__PURE__*/React.createElement(FindingProvenanceFooter, {
      evidence: f.evidence
    })));
  })));
}

// Issue #854: per-prefix narrative content for the finding-detail "Why It Matters"
// callout. Order matters — more-specific prefixes MUST come before generic
// catch-alls (e.g., EXO-FORWARD before EXO-). Sources cited in commit message
// + docs/research/narrative-content-sources.md.
function whyItMatters(f, fallback = 'This control maps to hardening guidance across CIS, NIST, and CMMC. Closing this gap reduces attack surface and tightens compliance posture.') {
  const id = f.checkId;

  // ---- Identity (Entra) ----
  if (id.startsWith('ENTRA-MFA') || id.startsWith('ENTRA-AUTHMETHOD')) return 'Weak authentication methods (SMS, voice, email OTP) are phishable and subject to SIM-swap attacks. Phishing-resistant methods (FIDO2, Windows Hello, certificate) are the modern baseline.';
  if (id.startsWith('ENTRA-PERUSER')) return 'Per-user MFA is the legacy enforcement model superseded by Conditional Access. Mixed-mode tenants leave gaps where some users are CA-protected and others rely on the legacy switch.';
  if (id.startsWith('ENTRA-SECDEFAULT')) return 'Security Defaults provide a one-toggle baseline (MFA, blocked legacy auth, admin protection) for tenants without Entra ID P1+. Enabling them OR full Conditional Access is required — never both, and never neither.';
  if (id.startsWith('ENTRA-SSPR')) return 'Self-Service Password Reset reduces helpdesk load and account-lockout risk, but only when registration is enforced and reset methods exclude SMS for privileged users.';
  if (id.startsWith('ENTRA-ADMIN') || id.startsWith('ENTRA-CLOUDADMIN') || id.startsWith('ENTRA-SYNCADMIN') || id.startsWith('ENTRA-ADMINROLE') || id.startsWith('ENTRA-ROLEGROUP')) return 'Global Admin accounts are the crown jewels. Synced on-prem accounts, excess admin count, and admins without phishing-resistant MFA multiply blast radius if any one tier is compromised.';
  if (id.startsWith('ENTRA-PIM')) return 'Without PIM (Entra ID P2), privileged roles are permanently assigned. Just-in-time elevation with approval and access reviews is the industry baseline for zero-trust identity.';
  if (id.startsWith('ENTRA-STALEADMIN') || id.startsWith('ENTRA-DISABLED')) return 'Stale admins and disabled accounts that never sign in still hold privileges or licenses. Any compromise of their credentials yields access with low telemetry.';
  if (id.startsWith('ENTRA-BREAKGLASS')) return 'Break-glass accounts are the last-resort recovery mechanism. They must be cloud-only, CA-excluded, phishing-resistant, and quarterly-tested.';
  if (id.startsWith('ENTRA-PASSWORD')) return 'Password expiration with MFA causes fatigue and weaker passwords. NIST 800-63B recommends no forced rotation when phishing-resistant MFA is present.';
  if (id.startsWith('ENTRA-CONSENT') || id.startsWith('ENTRA-APPREG')) return 'User-consent and app-registration permissions are the primary vector for OAuth-app phishing and illicit consent grants. Lock both down and route approvals to admins.';
  if (id.startsWith('ENTRA-ENTAPP')) return 'Enterprise app governance (assignment required, user consent restrictions, certificate rotation) prevents unsanctioned apps from accumulating tenant-wide permissions and surviving employee turnover.';
  if (id.startsWith('ENTRA-APPS-002') || id.startsWith('APPS-002')) return 'Apps with Directory.ReadWrite.All or DeviceManagement write permissions can modify users, groups, and devices tenant-wide. Grant only read-only equivalents and monitor.';
  if (id.startsWith('ENTRA-GUEST') || id.startsWith('ENTRA-LINKEDIN')) return 'Guest access defaults are permissive — guests can read directory data, invite other guests, and persist after collaboration ends. Restrict invitation rights and review guest access regularly.';
  if (id.startsWith('ENTRA-DEVICE') || id.startsWith('ENTRA-HYBRID')) return 'Entra join and device settings define who can enroll devices and who gets local admin rights. Overly permissive defaults bypass Intune-enforced posture.';
  if (id.startsWith('ENTRA-GROUP')) return 'Group creation, classification, and ownership govern who can create distribution lists and Microsoft 365 Groups. Unrestricted creation accumulates orphaned groups that grant access nobody is reviewing.';
  if (id.startsWith('ENTRA-ORGSETTING') || id.startsWith('ENTRA-TENANT')) return 'Organisation-wide settings (account-restrictions allow-list, name change permissions, external collaboration) are the cross-cutting policies that override per-user/per-app config. Defaults often skew permissive.';
  if (id.startsWith('ENTRA-SESSION') || id.startsWith('ENTRA-SESSIONAUTH')) return 'Session and sign-in controls (token lifetime, sign-in frequency, persistent browser) determine how often a user re-authenticates. Long-lived sessions amplify the impact of a single phished token.';
  if (id.startsWith('ENTRA-SOD')) return 'Separation-of-duties controls prevent a single account from holding incompatible roles (e.g., Global Admin + Security Admin + Compliance Admin). Detection requires explicit role-pair reviews.';

  // ---- Conditional Access ----
  if (id.startsWith('CA-EXCLUSION')) return 'Admins excluded from Conditional Access bypass MFA and device-compliance enforcement. Only break-glass accounts should be excluded.';
  if (id.startsWith('CA-LEGACYAUTH')) return 'Legacy authentication (POP, IMAP, SMTP AUTH, basic auth) bypasses MFA entirely. A single tenant-wide policy blocking legacy protocols is the highest-leverage Conditional Access control.';
  if (id.startsWith('CA-PHISHRES')) return 'Conditional Access policies that require phishing-resistant MFA for admins are the modern equivalent of "no SMS for privileged accounts." FIDO2 / Windows Hello / certificate-based, scoped to admin roles.';
  if (id.startsWith('CA-DEVICE') || id.startsWith('CA-INTUNE') || id.startsWith('CA-REMOTEDEVICE')) return 'Device-compliance Conditional Access closes the unmanaged-endpoint gap. Without it, a personal laptop with a phished password reaches the same data as a managed corporate device.';
  if (id.startsWith('CA-SIGNINRISK') || id.startsWith('CA-RISKPOLICY') || id.startsWith('CA-USERRISK')) return 'Risk-based Conditional Access uses Identity Protection signals (impossible travel, leaked credentials, anomalous sign-in) to step up MFA or block access. Requires Entra ID P2.';
  if (id.startsWith('CA-NAMEDLOC')) return 'Named locations let CA policies trust corporate IPs as a factor (lower MFA friction inside, hard block from anonymous-proxy regions). Misconfig here either over-trusts or over-blocks.';
  if (id.startsWith('CA-REPORTONLY')) return 'Report-only CA policies stage rule changes safely, but policies left in report-only past their soak period provide no enforcement. Promote to On or delete.';
  if (id.startsWith('CA-DEVICECODE')) return 'Device code flow is a known phishing vector — attackers send victims a device code prompt that grants tokens to attacker-controlled devices. Block via CA unless specifically required.';
  if (id.startsWith('CA-')) return 'Conditional Access is the single control plane that enforces MFA, device compliance, and session policy. Coverage gaps and admin exclusions invalidate the model.';

  // ---- Defender for Office 365 ----
  if (id.startsWith('DEFENDER-ANTIPHISH')) return 'Anti-phishing impersonation, mailbox intelligence, and targeted-user protection stop Business Email Compromise and spoofing attacks that bypass basic filters.';
  if (id.startsWith('DEFENDER-SAFELINKS') || id.startsWith('DEFENDER-SAFEATTACH')) return 'Safe Links rewrites URLs to detonate at click-time; Safe Attachments detonates files in a sandbox. Without both, zero-day phishing links and malware sail through.';
  if (id.startsWith('DEFENDER-OUTBOUND')) return 'Auto-forwarding is a hallmark of compromised mailboxes exfiltrating data. Disabling external auto-forward and alerting on outbound spam is a BEC table stake.';
  if (id.startsWith('DEFENDER-ZAP')) return 'Zero-Hour Auto Purge removes phish/malware messages already delivered to mailboxes once new threat intel arrives. Disabling ZAP means a known-bad message stays in inboxes indefinitely.';
  if (id.startsWith('DEFENDER-ANTIMALWARE') || id.startsWith('DEFENDER-MALWARE')) return 'The common-attachment filter blocks high-risk file types (dmg, ps1, js, vhd). Missing types are routine initial-access vectors.';
  if (id.startsWith('DEFENDER-ANTISPAM') || id.startsWith('DEFENDER-PRIORITY')) return 'Allow-listing sender domains overrides every downstream filter for those senders. Phishing that spoofs allowed domains goes straight to the inbox.';
  if (id.startsWith('DEFENDER-SECURESCORE') || id.startsWith('DEFENDER-SECUREMON')) return 'Microsoft Secure Score is the tenant-level telemetry roll-up of identity, device, and email posture. Without monitoring + a baseline target, posture drift is invisible until an incident.';
  if (id.startsWith('DEFENDER-CLOUDAPPS') || id.startsWith('DEFENDER-CFGDETECT') || id.startsWith('DEFENDER-VULNSCAN') || id.startsWith('DEFENDER-REALTIMESCAN')) return 'Defender for Cloud Apps and the broader detection surface flag risky OAuth grants, anomalous downloads, and unmanaged SaaS use. Disabled signals = blind spots in the SOC playbook.';

  // ---- Exchange Online (specific before generic) ----
  if (id.startsWith('EXO-FORWARD')) return 'External auto-forwarding is the #1 BEC exfiltration channel — attackers create inbox rules that silently forward financial mail. Block at the org level via Outbound Spam policy AND mailbox transport rules.';
  if (id.startsWith('EXO-AUDIT')) return 'Mailbox auditing is the forensic record for compromise investigations. Without it, post-incident questions like "did the attacker read these messages?" cannot be answered.';
  if (id.startsWith('EXO-DKIM')) return 'DKIM signs outbound mail with a tenant-controlled key so receiving servers can verify the sender domain. Without DKIM, your domain is easier to spoof and downstream DMARC enforcement is incomplete.';
  if (id.startsWith('EXO-OWA')) return 'Outlook on the Web settings (attachment policy, calendar publishing, default app permissions) are the primary surface for accidental data sharing and add-in pivots.';
  if (id.startsWith('EXO-DIRECTSEND')) return 'Direct send and SMTP relay let internal devices submit mail without auth. Misconfigured relays are routinely abused by attackers as a tenant-trusted spoofing vector.';
  if (id.startsWith('EXO-AUTH')) return 'Modern authentication (OAuth) is required for MFA-enforced clients. Tenants with basic-auth still enabled have a parallel auth path that ignores Conditional Access.';
  if (id.startsWith('EXO-EXTTAG')) return 'External email tagging adds a visible "[External]" prefix that helps users spot impersonation. The org-level toggle is one PowerShell command and reduces phishing click-through measurably.';
  if (id.startsWith('EXO-MAILTIPS')) return 'MailTips warn senders about external recipients, large distribution lists, and out-of-office. Disabled MailTips = lost cheap phishing-and-mistake guardrail.';
  if (id.startsWith('EXO-TRANSPORT')) return 'Transport rules implement org-wide mail policy (block exfiltration patterns, encrypt outbound, route quarantine). Misconfigured rules can silently bypass downstream filters or break legitimate flow.';
  if (id.startsWith('EXO-ANTIPHISH')) return 'Anti-phishing protection at the Exchange tier (impersonation users + domains, mailbox intelligence) catches BEC patterns that pure content filters miss. Targeted-user protection covers high-value mailboxes (CFO, payroll).';
  if (id.startsWith('EXO-SHAREDMBX') || id.startsWith('EXO-HIDDEN')) return 'Shared mailboxes that allow direct sign-in inherit MFA exemptions (no human owner). Disable AccountEnabled or require Conditional Access; hidden mailboxes still surface in Outlook autocomplete.';
  if (id.startsWith('EXO-CONNFILTER') || id.startsWith('EXO-LOCKBOX') || id.startsWith('EXO-ADDINS') || id.startsWith('EXO-MALWARE') || id.startsWith('EXO-ANTISPAM') || id.startsWith('EXO-SHARING')) return 'Exchange-tier connectors, add-ins, and content-filter overrides are the surface where a single misconfig opens a parallel path that bypasses every other control. Audit them whenever the broader EXO policy changes.';
  if (id.startsWith('EXO-')) return 'Exchange Online config controls mail flow, connectors, and transport rules. Misconfig here bypasses every downstream security filter.';

  // ---- DNS (mail authentication) ----
  if (id.startsWith('DNS-SPF')) return 'SPF lists the IP addresses authorised to send mail for your domain. Missing or misconfigured SPF lets attackers spoof your domain freely; the record must end with -all (hard fail), not ~all.';
  if (id.startsWith('DNS-DKIM')) return 'DKIM signs outbound mail with a tenant-controlled key so receivers can verify the sender domain cryptographically. Required for downstream DMARC enforcement.';
  if (id.startsWith('DNS-DMARC')) return 'DMARC tells receiving servers what to do with mail that fails SPF/DKIM (reject, quarantine, or report). p=none provides telemetry only; reject/quarantine is the enforcement target.';
  if (id.startsWith('DNS-MX') || id.startsWith('DNS-')) return 'DNS misconfiguration is invisible to most M365 admins but shapes the entire inbound mail-security posture. SPF/DKIM/DMARC + MX hygiene is the foundation that Defender for Office sits on top of.';

  // ---- SharePoint / OneDrive (registry uses SPO- prefix, not SHAREPOINT-) ----
  if (id.startsWith('SPO-SHARING') || id.startsWith('SPO-B2B') || id.startsWith('SPO-OD-')) return 'Anyone links can be forwarded and opened without signing in. Organization links require a signed-in member. Microsoft 365 can redeem organization links automatically for recipients. Creating either link alone does not make the item searchable for everyone or prove that Copilot returned it. Check direct and group grants separately.';
  if (id.startsWith('SPO-SITE') || id.startsWith('SPO-CUIACCESS')) return 'The more restrictive of the organization and site settings limits external sharing. Check the default link choice separately. Existing external links suspended by an organization-wide sharing ban can work again when sharing resumes.';
  if (id.startsWith('SPO-SCRIPT') || id.startsWith('SPO-SWAY')) return 'Custom scripts on modern sites enable XSS and OAuth-phishing pivots. Disable except where SharePoint Designer or PnP customisation is genuinely required.';
  if (id.startsWith('SPO-SYNC') || id.startsWith('SPO-OD')) return 'OneDrive sync clients can pull tenant data to unmanaged personal devices. Domain-restricted sync + block sync from non-Entra-joined devices closes the easiest exfiltration path.';
  if (id.startsWith('SPO-MALWARE') || id.startsWith('SPO-VERSIONING') || id.startsWith('SPO-LOOP') || id.startsWith('SPO-AUTH') || id.startsWith('SPO-SESSION')) return 'SharePoint platform settings (malware quarantine, version retention, Loop component access, idle timeout) are the secondary controls that catch what the primary sharing policy misses.';
  if (id.startsWith('SPO-') || id.startsWith('SHAREPOINT-') || id.startsWith('20B-')) return 'External sharing, anonymous links, and guest access in SharePoint and OneDrive are common data-leakage paths. Lock down sharing scope and link expiration.';

  // ---- Teams ----
  if (id.startsWith('TEAMS-EXTACCESS') || id.startsWith('TEAMS-GUEST')) return 'Teams external access and federation control who can chat, call, and share meeting links with your users. Defaults are permissive — restrict to allow-listed domains for high-risk org units.';
  if (id.startsWith('TEAMS-MEETING')) return 'Meeting policies (lobby, recording, anonymous join) control privacy and recording sprawl. Anonymous join + auto-recording is a compliance landmine in regulated industries.';
  if (id.startsWith('TEAMS-APPS') || id.startsWith('TEAMS-CLIENT') || id.startsWith('TEAMS-INFO') || id.startsWith('TEAMS-REPORTING')) return 'Teams app permissions and client/reporting policies govern third-party app access and audit data. Default app permissions allow broader access than most orgs realise.';
  if (id.startsWith('TEAMS-')) return 'Teams external access and federation settings control who can message your users and share meeting links. Defaults often allow broader access than required.';

  // ---- Intune ----
  if (id.startsWith('INTUNE-COMPLIANCE')) return 'Compliance policies define what "managed and healthy" means (encrypted, patched, AV-active, jailbreak-free). Without a compliance policy, Conditional Access has no signal to block unhealthy devices.';
  if (id.startsWith('INTUNE-ENCRYPTION') || id.startsWith('INTUNE-MOBILEENCRYPT')) return 'Disk encryption (BitLocker / FileVault / Android Work Profile) is the last line of defence for lost or stolen devices. Required for HIPAA, PCI, and most state breach laws.';
  if (id.startsWith('INTUNE-ENROLL') || id.startsWith('INTUNE-AUTODISC') || id.startsWith('INTUNE-ENROLLMENT')) return 'Enrollment restrictions and auto-discovery (Apple ADE, Windows Autopilot) determine which devices can join. Permissive enrollment lets personal-device sprawl pull tenant data into MDM.';
  if (id.startsWith('INTUNE-UPDATE') || id.startsWith('INTUNE-SECURITY')) return 'Update rings and security baselines are the patch + hardening control surface. Stale rings keep known-CVE devices in production, often invisibly.';
  if (id.startsWith('INTUNE-')) return 'Device management policy controls what can join, stay, and execute. Missing config profiles and encryption leaves endpoints unmanaged.';

  // ---- Compliance / Purview ----
  if (id.startsWith('COMPLIANCE-AUDIT') || id.startsWith('PURVIEW-AUDIT')) return 'Unified audit log is the single forensic source for tenant-wide actions (sign-ins, sharing, role changes, mailbox reads). Disabled or unconfigured audit means incident investigations rely on best-guess inference.';
  if (id.startsWith('COMPLIANCE-ALERTPOLICY')) return 'Alert policies are the proactive detection layer — they fire on suspicious activity (impossible travel, mass downloads, elevation of privilege). Default policies cover ~30% of high-value scenarios; tenant-specific tuning is required.';
  if (id.startsWith('COMPLIANCE-DLP') || id.startsWith('DLP-')) return 'Data Loss Prevention prevents regulated content (PII, PCI, PHI) from leaving the tenant via email, SharePoint, or endpoints. Missing or report-only DLP is undetected exfiltration.';
  if (id.startsWith('PURVIEW-RETENTION') || id.startsWith('COMPLIANCE-LABELS') || id.startsWith('COMPLIANCE-COMMS')) return 'Retention labels and policies meet legal-hold + records-management obligations. Without explicit retention, deleted mail and chat are gone — including data subject to litigation hold.';
  if (id.startsWith('COMPLIANCE-')) return 'Data Loss Prevention and retention policies protect regulated content (PII, PCI, PHI). Missing policies = undetected exfiltration and legal-hold gaps.';

  // ---- Forms ----
  if (id.startsWith('FORMS-PHISHING') || id.startsWith('FORMS-CONFIG')) return 'Microsoft Forms is a recurring phishing surface — attackers create credential-harvest forms branded as Microsoft. The phishing-detection toggle + external-share restrictions are the org-level mitigations.';

  // ---- Power BI / Fabric ----
  if (id.startsWith('POWERBI-GUEST') || id.startsWith('PBI-GUEST') || id.startsWith('PBI-INVITE')) return 'Guest access in Power BI inherits tenant settings, but Power-BI-specific guest sharing toggles (publish to web, external sharing) override at the workspace level. Routinely permissive by default.';
  if (id.startsWith('POWERBI-SHARING') || id.startsWith('PBI-SHARING') || id.startsWith('PBI-LINK') || id.startsWith('PBI-PUBLISH') || id.startsWith('PBI-CONTENT')) return 'Power BI external sharing and "publish to web" expose datasets to anonymous URLs. Publish-to-web in particular is a one-click public-internet exposure with no expiration.';
  if (id.startsWith('POWERBI-AUTH') || id.startsWith('PBI-AUTH') || id.startsWith('PBI-API') || id.startsWith('PBI-PROFILE')) return 'Power BI service principal + API access controls govern automation accounts. Tenant-wide API enablement without per-app scoping grants broad service-account power.';
  if (id.startsWith('POWERBI-INFOPROT') || id.startsWith('PBI-LABELS') || id.startsWith('PBI-SCRIPT')) return 'Sensitivity labels in Power BI flow with exported reports (PDF, Excel) so DLP applies downstream. Without labels, exported tenant data leaves Microsoft 365 Information Protection coverage.';
  if (id.startsWith('POWERBI-SERVICEPRINCIPAL') || id.startsWith('PBI-TENANT')) return 'Service principal access to Power BI bypasses interactive sign-in controls. Required for embedded scenarios but should be scoped to specific workspaces, not tenant-wide.';
  if (id.startsWith('POWERBI-') || id.startsWith('PBI-')) return 'Power BI tenant settings govern data flow between workspaces and external recipients. Defaults skew toward sharing — most orgs need to tighten guest, publish, and export controls.';
  return fallback;
}

// D1 #785 -- structured evidence schema renderer.
// Accepts either the new object shape ({ observedValue, expectedValue, ..., raw }) or
// the legacy JSON-string shape (pre-v2.9 reports). Renders a structured table for
// typed fields and a collapsible <pre> for the legacy raw blob when present.
function EvidenceBlock({
  evidence
}) {
  if (!evidence) return null;
  // Defensive: legacy reports stored evidence as a JSON string. Try to parse.
  let ev = evidence;
  if (typeof ev === 'string') {
    try {
      ev = {
        raw: ev
      };
    } catch {
      return null;
    }
  }
  const fields = [['observedValue', 'Observed value'], ['expectedValue', 'Expected value'], ['evidenceSource', 'Source'], ['evidenceTimestamp', 'Collected at (UTC)'], ['collectionMethod', 'Collection method'], ['permissionRequired', 'Permission used'], ['confidence', 'Confidence'], ['limitations', 'Limitations']];
  const rows = fields.filter(([k]) => ev[k] !== undefined && ev[k] !== null && ev[k] !== '');
  let rawPretty = null;
  if (ev.raw) {
    try {
      rawPretty = JSON.stringify(JSON.parse(ev.raw), null, 2);
    } catch {
      rawPretty = String(ev.raw);
    }
  }
  if (rows.length === 0 && !rawPretty) return null;
  return /*#__PURE__*/React.createElement("details", {
    className: "finding-evidence"
  }, /*#__PURE__*/React.createElement("summary", null, "Evidence"), rows.length > 0 && /*#__PURE__*/React.createElement("table", {
    className: "evidence-table"
  }, /*#__PURE__*/React.createElement("tbody", null, rows.map(([k, label]) => /*#__PURE__*/React.createElement("tr", {
    key: k
  }, /*#__PURE__*/React.createElement("th", null, label), /*#__PURE__*/React.createElement("td", null, k === 'confidence' ? `${Math.round(ev[k] * 100)}%` : String(ev[k])))))), rawPretty && /*#__PURE__*/React.createElement("details", {
    className: "finding-evidence-raw"
  }, /*#__PURE__*/React.createElement("summary", null, "Raw evidence"), /*#__PURE__*/React.createElement("pre", null, rawPretty)));
}
function renderRemediation(text) {
  if (!text) return /*#__PURE__*/React.createElement("span", {
    style: {
      color: 'var(--muted)'
    }
  }, "No remediation guidance provided.");
  // Split into ordered blocks: portal-text segments and Run: PowerShell commands.
  // Each block renders on its own line so a consultant can scan by action type.
  const parts = text.split(/(Run:[^.]*\.)/);
  const blocks = [];
  let portalBuf = '';
  parts.forEach(p => {
    if (!p) return;
    if (p.startsWith('Run:')) {
      const trimmed = portalBuf.trim();
      if (trimmed) blocks.push({
        type: 'portal',
        text: trimmed
      });
      portalBuf = '';
      const cmd = p.replace(/^Run:\s*/, '').replace(/\.$/, '');
      blocks.push({
        type: 'ps',
        cmd
      });
    } else {
      portalBuf += p;
    }
  });
  const tail = portalBuf.trim();
  if (tail) blocks.push({
    type: 'portal',
    text: tail
  });
  if (blocks.length === 0) return /*#__PURE__*/React.createElement("span", {
    style: {
      color: 'var(--muted)'
    }
  }, "No remediation guidance provided.");
  return /*#__PURE__*/React.createElement("div", {
    className: "remediation-blocks"
  }, blocks.map((b, i) => b.type === 'ps' ? /*#__PURE__*/React.createElement("div", {
    key: i,
    className: "remediation-block remediation-ps"
  }, /*#__PURE__*/React.createElement("span", {
    className: "remediation-label"
  }, "PowerShell"), /*#__PURE__*/React.createElement("pre", null, /*#__PURE__*/React.createElement("code", null, b.cmd))) : /*#__PURE__*/React.createElement("div", {
    key: i,
    className: "remediation-block remediation-portal"
  }, /*#__PURE__*/React.createElement("span", {
    className: "remediation-label"
  }, "Portal"), /*#__PURE__*/React.createElement("p", null, b.text))));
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
const LANE_LABELS = {
  now: 'Do Now',
  soon: 'Do Next',
  later: 'Later'
};
const LANE_CSS = {
  now: 'now',
  soon: 'next',
  later: 'later'
};
function FindingStateStrip({
  f
}) {
  const isPass = f.status === 'Pass';
  // Sequence cell content + chip-vs-text decision:
  //  - lane present (now/soon/later) → coloured pill
  //  - status === Pass               → "Done" success pill
  //  - everything else               → muted plain text (no pill)
  let sequenceNode;
  if (f.lane && LANE_LABELS[f.lane]) {
    sequenceNode = /*#__PURE__*/React.createElement("span", {
      className: 'fdc-pill ' + LANE_CSS[f.lane]
    }, LANE_LABELS[f.lane]);
  } else if (isPass) {
    sequenceNode = /*#__PURE__*/React.createElement("span", {
      className: "fdc-pill done"
    }, "Done");
  } else {
    sequenceNode = /*#__PURE__*/React.createElement("span", {
      className: "val muted"
    }, "—");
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
    affectedClass = f.severity === 'critical' ? 'danger' : f.severity === 'high' ? 'warn' : '';
  }
  return /*#__PURE__*/React.createElement("div", {
    className: "fdd-strip"
  }, /*#__PURE__*/React.createElement("div", {
    className: "fdd-strip-cell"
  }, /*#__PURE__*/React.createElement("span", {
    className: "label"
  }, "Sequence"), sequenceNode), /*#__PURE__*/React.createElement("div", {
    className: "fdd-strip-cell"
  }, /*#__PURE__*/React.createElement("span", {
    className: "label"
  }, "Effort"), /*#__PURE__*/React.createElement("span", {
    className: 'val' + (f.effort ? '' : ' muted')
  }, effort)), /*#__PURE__*/React.createElement("div", {
    className: "fdd-strip-cell"
  }, /*#__PURE__*/React.createElement("span", {
    className: "label"
  }, "Affected"), affectedText ? /*#__PURE__*/React.createElement("span", {
    className: 'val ' + affectedClass
  }, affectedText) : /*#__PURE__*/React.createElement("span", {
    className: "val muted"
  }, "—")), /*#__PURE__*/React.createElement("div", {
    className: "fdd-strip-cell"
  }, /*#__PURE__*/React.createElement("span", {
    className: "label"
  }, "Owner"), /*#__PURE__*/React.createElement("span", {
    className: "val muted"
  }, "Unassigned")), /*#__PURE__*/React.createElement("div", {
    className: "fdd-strip-cell"
  }, /*#__PURE__*/React.createElement("span", {
    className: "label"
  }, "Ticket"), /*#__PURE__*/React.createElement("span", {
    className: "val muted"
  }, "—")));
}
function FindingRiskNarrative({
  f
}) {
  // Phase 2: use existing whyItMatters() output as the Risk paragraph.
  // The "Why it matters" subsection is intentionally empty until per-check
  // narrative authoring lands (Option C from the v2.11.0 plan).
  const risk = whyItMatters(f);
  const {
    shown: mitre,
    total: mitreTotal
  } = mitreTechniques(f);
  return /*#__PURE__*/React.createElement("div", {
    className: "fdd-risk"
  }, /*#__PURE__*/React.createElement("div", {
    className: "fdd-risk-icon",
    "aria-hidden": "true"
  }, "!"), /*#__PURE__*/React.createElement("div", {
    className: "fdd-risk-body"
  }, /*#__PURE__*/React.createElement("div", {
    className: "fdd-risk-section"
  }, /*#__PURE__*/React.createElement("div", {
    className: "fdd-risk-head danger"
  }, "Risk"), /*#__PURE__*/React.createElement("p", null, risk))), mitreTotal > 0 && /*#__PURE__*/React.createElement("div", {
    className: "fdd-risk-meta"
  }, /*#__PURE__*/React.createElement("span", {
    className: "fdd-risk-meta-label"
  }, "MITRE ATT&CK"), /*#__PURE__*/React.createElement("div", {
    className: "fdd-mitre"
  }, mitre.length > 0 ? mitre.map(m => /*#__PURE__*/React.createElement("code", {
    key: m,
    title: m
  }, m)) : /*#__PURE__*/React.createElement("span", {
    className: "fdd-mitre-more",
    title: "Full list under the MITRE ATT&CK framework mapping"
  }, mitreTotal, " techniques"))));
}

// #1052: MITRE ATT&CK techniques come from the finding's framework mapping
// (fwMeta['mitre-attack'].controlId, semicolon-separated). Some checks map
// hundreds of sub-techniques, so list parent techniques only, and only when
// there are few enough to be specific; a broad mapping shows its count.
const MITRE_SHOWN_MAX = 8;
function mitreTechniques(f) {
  const raw = f?.fwMeta?.['mitre-attack']?.controlId;
  if (!raw) return {
    shown: [],
    total: 0
  };
  const parents = [...new Set(String(raw).split(/[;,]/).map(s => s.trim().split('.')[0]).filter(s => /^T\d{4}$/.test(s)))];
  return {
    shown: parents.length <= MITRE_SHOWN_MAX ? parents : [],
    total: parents.length
  };
}

// Direction D collapsible provenance footer. Reuses the evidence schema
// from D1 #785; visually re-frames the existing EvidenceBlock as a footer
// at the bottom of the expanded row with an inline summary of the most
// useful provenance keys.
function FindingProvenanceFooter({
  evidence
}) {
  if (!evidence) return null;
  let ev = evidence;
  if (typeof ev === 'string') {
    try {
      ev = {
        raw: ev
      };
    } catch {
      return null;
    }
  }
  const fields = [['evidenceSource', 'Source'], ['evidenceTimestamp', 'Collected'], ['collectionMethod', 'Method'], ['permissionRequired', 'Permission'], ['confidence', 'Confidence'], ['observedValue', 'Observed'], ['expectedValue', 'Expected'], ['limitations', 'Limitations']];
  const present = fields.filter(([k]) => ev[k] !== undefined && ev[k] !== null && ev[k] !== '');
  let rawPretty = null;
  if (ev.raw) {
    try {
      rawPretty = JSON.stringify(JSON.parse(ev.raw), null, 2);
    } catch {
      rawPretty = String(ev.raw);
    }
  }
  if (present.length === 0 && !rawPretty) return null;

  // Inline summary pulls 2-3 most-useful keys (source + collected + confidence).
  const summaryKeys = ['evidenceSource', 'evidenceTimestamp', 'confidence'];
  const summaryEntries = summaryKeys.map(k => [k, ev[k]]).filter(([, v]) => v !== undefined && v !== null && v !== '');
  return /*#__PURE__*/React.createElement("details", {
    className: "fdd-prov"
  }, /*#__PURE__*/React.createElement("summary", null, /*#__PURE__*/React.createElement("span", {
    className: "prov-summary"
  }, /*#__PURE__*/React.createElement("span", {
    className: "prov-key"
  }, "Provenance"), summaryEntries.length === 0 && /*#__PURE__*/React.createElement("span", {
    className: "prov-sep"
  }, "·"), summaryEntries.map(([k, v], i) => /*#__PURE__*/React.createElement(React.Fragment, {
    key: k
  }, i > 0 && /*#__PURE__*/React.createElement("span", {
    className: "prov-sep"
  }, "·"), /*#__PURE__*/React.createElement("code", null, k === 'confidence' ? `${Math.round(v * 100)}%` : String(v))))), /*#__PURE__*/React.createElement("span", {
    className: "prov-toggle"
  }, "View details")), /*#__PURE__*/React.createElement("div", {
    className: "fdd-prov-body"
  }, ev.limitations && /*#__PURE__*/React.createElement("p", {
    className: "fdd-limit"
  }, /*#__PURE__*/React.createElement("b", null, "Limitations:"), " ", ev.limitations), present.length > 0 && /*#__PURE__*/React.createElement("div", {
    className: "fdd-prov-meta"
  }, present.filter(([k]) => k !== 'limitations').map(([k, label]) => /*#__PURE__*/React.createElement("div", {
    key: k
  }, /*#__PURE__*/React.createElement("span", {
    className: "k"
  }, label), /*#__PURE__*/React.createElement("span", {
    className: "v"
  }, k === 'confidence' ? `${Math.round(ev[k] * 100)}%` : String(ev[k]))))), rawPretty && /*#__PURE__*/React.createElement("details", {
    className: "finding-evidence-raw",
    style: {
      marginTop: 10
    }
  }, /*#__PURE__*/React.createElement("summary", null, "Raw evidence"), /*#__PURE__*/React.createElement("pre", null, rawPretty))));
}

// Issue #901: per-finding Copy button. Emits a markdown summary that's
// paste-friendly into ticketing systems / Slack / email when triaging.
// Visual feedback: button text flips to "Copied ✓" for 2 seconds after
// successful clipboard write.
function FindingCopyButton({
  f
}) {
  const [copied, setCopied] = React.useState(false);
  const onClick = e => {
    e.stopPropagation();
    const sev = f.severity ? f.severity[0].toUpperCase() + f.severity.slice(1) : '—';
    const seq = f.lane ? LANE_LABELS[f.lane] || f.lane : f.status === 'Pass' ? 'Done' : '—';
    const fwLines = (f.frameworks || []).map(fw => {
      const meta = f.fwMeta?.[fw];
      const cid = meta?.controlId ? ` ${meta.controlId}` : '';
      return `${fw}${cid}`;
    }).join(' · ');
    const refUrl = f.references?.[0]?.url ? `\nReference: ${f.references[0].url}` : '';
    const md = [`**[${f.status}]** ${f.setting} (${f.checkId})`, `${f.domain || '—'} · ${sev} · ${seq}`, fwLines ? `Frameworks: ${fwLines}` : null, '', `Risk: ${whyItMatters(f)}`, '', `Current: ${f.current || '—'}`, `Recommended: ${f.recommended || '—'}`, '', `Remediation: ${f.remediation || '—'}` + refUrl].filter(x => x !== null).join('\n');
    const writeFn = navigator.clipboard?.writeText ? navigator.clipboard.writeText.bind(navigator.clipboard) : text => {
      // Fallback for older browsers: temporary textarea + execCommand
      const ta = document.createElement('textarea');
      ta.value = text;
      ta.style.position = 'fixed';
      ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.select();
      try {
        document.execCommand('copy');
      } finally {
        document.body.removeChild(ta);
      }
      return Promise.resolve();
    };
    writeFn(md).then(() => {
      setCopied(true);
      setTimeout(() => setCopied(false), 2000);
    });
  };
  return /*#__PURE__*/React.createElement("button", {
    className: "fdd-copy-btn",
    onClick: onClick,
    title: copied ? 'Copied to clipboard' : 'Copy finding as markdown'
  }, copied ? '✓ Copied' : '⧉ Copy');
}

// ======================== Roadmap ========================
function Roadmap({
  onViewFinding,
  editMode,
  hiddenFindings,
  roadmapOverrides,
  onRoadmapChange
}) {
  const {
    open: sectionOpen,
    headProps
  } = useCollapsibleSection();
  const [open, setOpen] = useState(null);
  const moveTo = (checkId, lane) => {
    onRoadmapChange({
      ...roadmapOverrides,
      [checkId]: lane
    });
    if (open === checkId) setOpen(null);
  };
  const resetCard = checkId => {
    const next = {
      ...roadmapOverrides
    };
    delete next[checkId];
    onRoadmapChange(next);
  };
  const resetLane = laneItems => {
    const next = {
      ...roadmapOverrides
    };
    laneItems.forEach(t => {
      delete next[t.checkId];
    });
    onRoadmapChange(next);
  };
  const tasks = FINDINGS.filter(f => isActionableFinding(f) && !hiddenFindings?.has(f.checkId)).map(f => ({
    ...f
  }));
  const score = f => {
    const sev = {
      critical: 100,
      high: 60,
      medium: 30,
      low: 10,
      none: 0,
      info: 5
    }[f.severity];
    const eff = {
      small: 3,
      medium: 2,
      large: 1
    }[f.effort];
    return sev * eff;
  };
  tasks.sort((a, b) => score(b) - score(a));
  const FW_PREF_RM = ['cis-m365-v7', 'cis-m365-v6', 'nist-800-53', 'cmmc', 'nist-csf', 'iso-27001'];
  const buildRoadmapCsv = (n, s, l) => {
    const cols = ['Lane', 'Setting', 'CheckID', 'Severity', 'Effort', 'Domain', 'Section', 'CurrentValue', 'RecommendedValue', 'Remediation', 'LearnMore', 'ControlRef'];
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
        rows.push([label, t.setting, t.checkId, t.severity, t.effort ?? 'medium', t.category, t.section, t.currentValue, t.recommendedValue, t.remediation, t.references && t.references.length > 0 ? t.references[0].url : '', ref].map(esc).join(','));
      });
    });
    return rows.join('\r\n');
  };
  const downloadCsv = () => {
    const csv = buildRoadmapCsv(now, soon, later);
    const blob = new Blob([csv], {
      type: 'text/csv'
    });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = 'Assessment-Roadmap.csv';
    a.click();
    URL.revokeObjectURL(url);
  };

  // Issue #715: lane bucketing now lives in Get-RemediationLane.ps1 (the single
  // source of truth shared by HTML + XLSX). Build-ReportData precomputes t.lane;
  // we just read it here. Falls back to 'later' for any unexpected missing value.
  const getNaturalLane = t => t.lane || 'later';
  const getEffectiveLane = t => roadmapOverrides[t.checkId] || getNaturalLane(t);
  const LANE_LABEL = {
    now: 'Now',
    soon: 'Next',
    later: 'Later'
  };
  const now = tasks.filter(t => getEffectiveLane(t) === 'now');
  const soon = tasks.filter(t => getEffectiveLane(t) === 'soon');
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
    return /*#__PURE__*/React.createElement("div", {
      className: 'task' + (isOpen ? ' task-open' : '') + (isCustom ? ' task-custom' : ''),
      key: key
    }, /*#__PURE__*/React.createElement("button", {
      className: "task-head-btn",
      onClick: () => setOpen(isOpen ? null : key),
      "aria-expanded": isOpen
    }, /*#__PURE__*/React.createElement("div", {
      className: "task-head"
    }, /*#__PURE__*/React.createElement("span", null, t.setting, isCustom && /*#__PURE__*/React.createElement("span", {
      className: "task-custom-badge"
    }, "custom")), /*#__PURE__*/React.createElement("span", {
      className: 'status-badge ' + STATUS_COLORS[t.status],
      title: STATUS_TIP[t.status]
    }, /*#__PURE__*/React.createElement("span", {
      className: "dot"
    }), statusLabel(t.status))), /*#__PURE__*/React.createElement("div", {
      className: "task-id"
    }, t.checkId, " · ", t.domain), /*#__PURE__*/React.createElement("div", {
      className: "task-tags"
    }, /*#__PURE__*/React.createElement("span", {
      className: 'task-tag task-tag-sev sev-' + t.severity
    }, SEV_LABEL[t.severity]), t.effort && /*#__PURE__*/React.createElement("span", {
      className: "task-tag task-tag-effort"
    }, t.effort, " effort"), t.frameworks.slice(0, 3).map(fw => /*#__PURE__*/React.createElement("span", {
      key: fw,
      className: "task-tag",
      style: {
        fontFamily: 'var(--font-mono)'
      }
    }, fw)), /*#__PURE__*/React.createElement("span", {
      className: "task-chev",
      "aria-hidden": "true"
    }, isOpen ? '−' : '+'))), /*#__PURE__*/React.createElement("div", {
      className: "task-move-row"
    }, lane === 'now' && /*#__PURE__*/React.createElement("button", {
      className: "task-move-btn",
      onClick: e => {
        e.stopPropagation();
        moveTo(key, 'soon');
      }
    }, "Next →"), lane === 'soon' && /*#__PURE__*/React.createElement("button", {
      className: "task-move-btn",
      onClick: e => {
        e.stopPropagation();
        moveTo(key, 'now');
      }
    }, "← Now"), lane === 'soon' && /*#__PURE__*/React.createElement("button", {
      className: "task-move-btn",
      onClick: e => {
        e.stopPropagation();
        moveTo(key, 'later');
      }
    }, "Later →"), lane === 'later' && /*#__PURE__*/React.createElement("button", {
      className: "task-move-btn",
      onClick: e => {
        e.stopPropagation();
        moveTo(key, 'soon');
      }
    }, "← Next"), isCustom && /*#__PURE__*/React.createElement("button", {
      className: "task-move-btn task-move-reset",
      onClick: e => {
        e.stopPropagation();
        resetCard(key);
      }
    }, "Reset")), isOpen && /*#__PURE__*/React.createElement("div", {
      className: "task-body"
    }, /*#__PURE__*/React.createElement("div", {
      className: "task-why"
    }, /*#__PURE__*/React.createElement("div", {
      className: "task-why-label"
    }, "Why this is in ", lane === 'now' ? '"Now"' : lane === 'soon' ? '"Next"' : '"Later"'), /*#__PURE__*/React.createElement("div", {
      className: "task-why-text"
    }, priorityReason(t, lane))), /*#__PURE__*/React.createElement("div", {
      className: "task-grid"
    }, /*#__PURE__*/React.createElement("div", {
      className: "task-field"
    }, /*#__PURE__*/React.createElement("div", {
      className: "task-field-label"
    }, "Current"), /*#__PURE__*/React.createElement("div", {
      className: "task-field-value"
    }, t.current || /*#__PURE__*/React.createElement("span", {
      style: {
        color: 'var(--muted)'
      }
    }, "—"))), /*#__PURE__*/React.createElement("div", {
      className: "task-field"
    }, /*#__PURE__*/React.createElement("div", {
      className: "task-field-label"
    }, "Recommended"), /*#__PURE__*/React.createElement("div", {
      className: "task-field-value"
    }, t.recommended || /*#__PURE__*/React.createElement("span", {
      style: {
        color: 'var(--muted)'
      }
    }, "—")))), t.remediation && /*#__PURE__*/React.createElement("div", {
      className: "task-field"
    }, /*#__PURE__*/React.createElement("div", {
      className: "task-field-label"
    }, "Remediation"), /*#__PURE__*/React.createElement("div", {
      className: "task-field-value task-remediation"
    }, t.remediation)), t.rationale && /*#__PURE__*/React.createElement("div", {
      className: "task-field"
    }, /*#__PURE__*/React.createElement("div", {
      className: "task-field-label"
    }, "Business rationale"), /*#__PURE__*/React.createElement("div", {
      className: "task-field-value"
    }, t.rationale)), t.references && t.references.length > 0 && /*#__PURE__*/React.createElement("div", {
      className: "task-field task-field-learn-more"
    }, /*#__PURE__*/React.createElement("div", {
      className: "task-field-label"
    }, "Learn more"), /*#__PURE__*/React.createElement("div", {
      className: "task-field-value",
      style: {
        display: 'flex',
        flexDirection: 'column',
        gap: '4px'
      }
    }, t.references.map((r, i) => /*#__PURE__*/React.createElement("a", {
      key: i,
      href: r.url,
      target: "_blank",
      rel: "noreferrer noopener",
      style: {
        color: 'var(--accent-text)',
        textDecoration: 'none'
      }
    }, "📖 ", r.title, " ↗")))), /*#__PURE__*/React.createElement("div", {
      className: "task-meta-row"
    }, /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("b", null, "Section:"), " ", t.section), /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("b", null, "Severity:"), " ", SEV_LABEL[t.severity]), t.effort && /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("b", null, "Effort:"), " ", t.effort), /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("b", null, "Frameworks:"), " ", t.frameworks.join(', ') || '—')), /*#__PURE__*/React.createElement("div", {
      className: "task-actions"
    }, /*#__PURE__*/React.createElement("a", {
      href: "#findings-anchor",
      onClick: e => {
        e.preventDefault();
        onViewFinding?.(t.checkId);
      }
    }, "View in findings table →"))));
  };
  const LaneReset = ({
    laneItems
  }) => {
    const hasCustom = laneItems.some(t => roadmapOverrides[t.checkId]);
    if (!hasCustom) return null;
    return /*#__PURE__*/React.createElement("button", {
      className: "lane-reset-btn",
      onClick: () => resetLane(laneItems)
    }, "Reset lane");
  };
  return /*#__PURE__*/React.createElement("section", {
    className: "block",
    id: "roadmap"
  }, /*#__PURE__*/React.createElement("div", headProps, /*#__PURE__*/React.createElement("span", {
    className: "eyebrow"
  }, "04 · Action plan"), /*#__PURE__*/React.createElement("h2", null, "Remediation roadmap"), /*#__PURE__*/React.createElement("span", {
    className: "section-chevron",
    "aria-hidden": "true"
  }, sectionOpen ? '▾' : '▸'), /*#__PURE__*/React.createElement("div", {
    className: "hr"
  }), /*#__PURE__*/React.createElement("button", {
    className: "lane-reset-btn",
    style: {
      marginTop: '8px'
    },
    onClick: e => {
      e.stopPropagation();
      downloadCsv();
    }
  }, "Download CSV")), sectionOpen && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "roadmap-intro"
  }, /*#__PURE__*/React.createElement("div", {
    className: "roadmap-intro-head"
  }, "How we prioritized"), /*#__PURE__*/React.createElement("div", {
    className: "roadmap-intro-body"
  }, "Findings are bucketed by severity. Critical findings — identity takeover, data exfiltration, privilege escalation paths — always go in ", /*#__PURE__*/React.createElement("b", null, "Now"), ". High-severity findings land in ", /*#__PURE__*/React.createElement("b", null, "Next"), ": risk is real but remediation typically requires coordination or scheduling. Medium-severity items also join ", /*#__PURE__*/React.createElement("b", null, "Next"), " when tractable, or ", /*#__PURE__*/React.createElement("b", null, "Later"), " for larger hardening work. ", /*#__PURE__*/React.createElement("br", null), /*#__PURE__*/React.createElement("span", {
    style: {
      color: 'var(--muted)'
    }
  }, "Click any task to expand it, or use the move buttons on each card to reprioritize. Use Finalize (✎) to bake lane changes into the report."))), /*#__PURE__*/React.createElement("div", {
    className: "roadmap"
  }, /*#__PURE__*/React.createElement(HideableBlock, {
    hideKey: "roadmap-lane-now",
    label: "Now lane"
  }, /*#__PURE__*/React.createElement("div", {
    className: "lane"
  }, /*#__PURE__*/React.createElement("div", {
    className: "lane-head"
  }, /*#__PURE__*/React.createElement("div", {
    className: "lane-title",
    id: "roadmap-now"
  }, /*#__PURE__*/React.createElement("span", {
    className: "lane-dot crit"
  }), "Now ", /*#__PURE__*/React.createElement("span", {
    style: {
      color: 'var(--muted)',
      fontWeight: 400
    }
  }, "· ", now.length)), /*#__PURE__*/React.createElement("div", {
    style: {
      display: 'flex',
      alignItems: 'center',
      gap: '12px'
    }
  }, /*#__PURE__*/React.createElement(LaneReset, {
    laneItems: now
  }), /*#__PURE__*/React.createElement("div", {
    className: "lane-eta"
  }, "< 1 week"))), now.map(t => renderTask(t, 'now')))), /*#__PURE__*/React.createElement(HideableBlock, {
    hideKey: "roadmap-lane-next",
    label: "Next lane"
  }, /*#__PURE__*/React.createElement("div", {
    className: "lane"
  }, /*#__PURE__*/React.createElement("div", {
    className: "lane-head"
  }, /*#__PURE__*/React.createElement("div", {
    className: "lane-title",
    id: "roadmap-next"
  }, /*#__PURE__*/React.createElement("span", {
    className: "lane-dot soon"
  }), "Next ", /*#__PURE__*/React.createElement("span", {
    style: {
      color: 'var(--muted)',
      fontWeight: 400
    }
  }, "· ", soon.length)), /*#__PURE__*/React.createElement("div", {
    style: {
      display: 'flex',
      alignItems: 'center',
      gap: '12px'
    }
  }, /*#__PURE__*/React.createElement(LaneReset, {
    laneItems: soon
  }), /*#__PURE__*/React.createElement("div", {
    className: "lane-eta"
  }, "1 – 4 weeks"))), soon.map(t => renderTask(t, 'soon')))), /*#__PURE__*/React.createElement(HideableBlock, {
    hideKey: "roadmap-lane-later",
    label: "Later lane"
  }, /*#__PURE__*/React.createElement("div", {
    className: "lane"
  }, /*#__PURE__*/React.createElement("div", {
    className: "lane-head"
  }, /*#__PURE__*/React.createElement("div", {
    className: "lane-title",
    id: "roadmap-later"
  }, /*#__PURE__*/React.createElement("span", {
    className: "lane-dot later"
  }), "Later ", /*#__PURE__*/React.createElement("span", {
    style: {
      color: 'var(--muted)',
      fontWeight: 400
    }
  }, "· ", later.length)), /*#__PURE__*/React.createElement("div", {
    style: {
      display: 'flex',
      alignItems: 'center',
      gap: '12px'
    }
  }, /*#__PURE__*/React.createElement(LaneReset, {
    laneItems: later
  }), /*#__PURE__*/React.createElement("div", {
    className: "lane-eta"
  }, "1 – 3 months"))), later.map(t => renderTask(t, 'later')))))));
}

// ======================== Critical Exposure section ========================
// #968: curated attack-path checks flagged by REPORT_DATA (criticalExposure).
// These checks also appear under their natural domains (Entra ID, Conditional
// Access, Intune); this section is a cross-cutting prioritized view, distinct
// from the severity-based "critical findings" briefing tile.
function CriticalExposureBlock() {
  const {
    open,
    headProps
  } = useCollapsibleSection();
  const items = FINDINGS.filter(f => f.criticalExposure);
  if (!items.length) return null;
  const fail = items.filter(f => f.status === 'Fail').length;
  const pass = items.filter(f => f.status === 'Pass').length;
  return /*#__PURE__*/React.createElement("section", {
    className: "block",
    id: "critical-exposure"
  }, /*#__PURE__*/React.createElement("div", headProps, /*#__PURE__*/React.createElement("span", {
    className: "eyebrow"
  }, "01b · Critical exposure"), /*#__PURE__*/React.createElement("h2", null, "Critical exposure analysis"), /*#__PURE__*/React.createElement("span", {
    className: "section-chevron",
    "aria-hidden": "true"
  }, open ? '▾' : '▸'), /*#__PURE__*/React.createElement("div", {
    className: "hr"
  })), open && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "card",
    style: {
      marginBottom: 12,
      display: 'flex',
      gap: 24,
      alignItems: 'center',
      flexWrap: 'wrap'
    }
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 12,
      color: 'var(--muted)',
      textTransform: 'uppercase',
      letterSpacing: '.1em',
      fontWeight: 600
    }
  }, "Coverage"), /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 34,
      fontWeight: 700,
      fontFamily: 'var(--font-display)',
      letterSpacing: '-.02em'
    }
  }, pct(pass, scoreDenom(items)), /*#__PURE__*/React.createElement("span", {
    style: {
      fontSize: 18,
      color: 'var(--muted)'
    }
  }, "%"))), /*#__PURE__*/React.createElement("div", {
    style: {
      flex: 1,
      minWidth: 200,
      fontSize: 13,
      color: 'var(--text-soft)',
      lineHeight: 1.55
    }
  }, "Mapped to MITRE ATT&CK Enterprise techniques and CISA Known Exploited Vulnerabilities (KEV). Prioritized by CIS Critical Security Controls v8 — covers privileged account exposure, CA exclusions, dangerous Graph permissions, and audit trail gaps."), /*#__PURE__*/React.createElement("div", {
    style: {
      display: 'flex',
      gap: 18,
      fontVariantNumeric: 'tabular-nums'
    }
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 12,
      color: 'var(--muted)'
    }
  }, "Pass"), /*#__PURE__*/React.createElement("div", {
    style: {
      fontWeight: 700,
      color: 'var(--success-text)'
    }
  }, pass)), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 12,
      color: 'var(--muted)'
    }
  }, "Fail"), /*#__PURE__*/React.createElement("div", {
    style: {
      fontWeight: 700,
      color: 'var(--danger-text)'
    }
  }, fail)), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 12,
      color: 'var(--muted)'
    }
  }, "Total"), /*#__PURE__*/React.createElement("div", {
    style: {
      fontWeight: 700
    }
  }, items.length)))), /*#__PURE__*/React.createElement("div", {
    className: "findings ce-findings"
  }, /*#__PURE__*/React.createElement("div", {
    className: "findings-head"
  }, /*#__PURE__*/React.createElement("div", null, "Status"), /*#__PURE__*/React.createElement("div", null, "Check"), /*#__PURE__*/React.createElement("div", null, "Check ID"), /*#__PURE__*/React.createElement("div", null, "Severity"), /*#__PURE__*/React.createElement("div", null)), items.map((f, i) => /*#__PURE__*/React.createElement("div", {
    key: i,
    className: "finding-row",
    style: {
      cursor: 'default'
    }
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("span", {
    className: 'status-badge ' + STATUS_COLORS[f.status],
    title: STATUS_TIP[f.status]
  }, /*#__PURE__*/React.createElement("span", {
    className: "dot"
  }), statusLabel(f.status))), /*#__PURE__*/React.createElement("div", {
    className: "finding-title"
  }, /*#__PURE__*/React.createElement("div", {
    className: "t"
  }, f.setting), /*#__PURE__*/React.createElement("div", {
    className: "sub"
  }, f.section)), /*#__PURE__*/React.createElement("div", {
    className: "check-id"
  }, f.checkId), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("span", {
    className: 'sev-badge ' + f.severity
  }, /*#__PURE__*/React.createElement("span", {
    className: "bar"
  }, /*#__PURE__*/React.createElement("i", null), /*#__PURE__*/React.createElement("i", null), /*#__PURE__*/React.createElement("i", null), /*#__PURE__*/React.createElement("i", null)), /*#__PURE__*/React.createElement("span", null, SEV_LABEL[f.severity]))), /*#__PURE__*/React.createElement("div", null))))));
}

// ======================== Overview (tenant + summary) ========================
function Overview() {
  // D.summary is built from posture findings only; add the compromise
  // indicator sections so a hunt-only run does not report "0 collectors".
  const indicatorSections = new Set(INDICATORS.map(i => i.section)).size;
  const totalChecks = D.summary.reduce((a, r) => a + parseInt(r.Items || 0), 0) + INDICATORS.length;
  // #1083: D.summary has one row per report section, not per collector. Count
  // collectors that actually ran; older data without collection status falls
  // back to sections, labelled as such.
  const ranCollectors = (D.collection?.collectors || []).filter(c => c.Status === 'Complete' || c.Status === 'Partial').length;
  const ranLabel = ranCollectors > 0 ? `${ranCollectors} collectors executed` : `${D.summary.length + indicatorSections} sections assessed`;
  const runAt = D.assessedAt ? new Date(String(D.assessedAt).replace(' ', 'T')) : null;
  return /*#__PURE__*/React.createElement("section", {
    className: "block",
    id: "overview"
  }, /*#__PURE__*/React.createElement("div", {
    className: "tenant-line"
  }, /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("b", null, TENANT.OrgDisplayName)), /*#__PURE__*/React.createElement("span", {
    className: "sep"
  }, "│"), /*#__PURE__*/React.createElement("span", null, "Tenant ", /*#__PURE__*/React.createElement("b", null, TENANT.TenantId)), /*#__PURE__*/React.createElement("span", {
    className: "sep"
  }, "│"), /*#__PURE__*/React.createElement("span", null, "Default domain ", /*#__PURE__*/React.createElement("b", null, TENANT.DefaultDomain)), /*#__PURE__*/React.createElement("span", {
    className: "sep"
  }, "│"), /*#__PURE__*/React.createElement("span", null, "Users ", /*#__PURE__*/React.createElement("b", null, USERS.TotalUsers), " · licensed ", /*#__PURE__*/React.createElement("b", null, USERS.Licensed)), /*#__PURE__*/React.createElement("span", {
    className: "sep"
  }, "│"), /*#__PURE__*/React.createElement("span", null, "Run ", /*#__PURE__*/React.createElement("b", null, runAt && !isNaN(runAt) ? runAt.toLocaleString() : 'Unknown'))), /*#__PURE__*/React.createElement("div", {
    className: "overview-meta"
  }, /*#__PURE__*/React.createElement("span", null, "› ", ranLabel), /*#__PURE__*/React.createElement("span", null, "› ", fmt(totalChecks), " data points inventoried"), /*#__PURE__*/React.createElement("span", null, "› ", FINDINGS.length, " controls evaluated"), INDICATORS.length > 0 && /*#__PURE__*/React.createElement("span", null, "› ", INDICATORS.length, " compromise checks"), /*#__PURE__*/React.createElement("span", null, "› ", FRAMEWORKS.length, " frameworks mapped")));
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
    try {
      value = JSON.parse(value);
    } catch (e) {
      return null;
    }
  }
  return value && typeof value === 'object' ? value : null;
}
const INDICATOR_EVENT_COLUMNS = [['Time', 'Time (UTC)'], ['Actor', 'Account / actor'], ['Target', 'Target'], ['Detail', 'What was found'], ['IpAddress', 'IP address']];
function IndicatorEvents({
  evidence
}) {
  const events = evidence && Array.isArray(evidence.events) ? evidence.events : [];
  if (!events.length) return null;
  const columns = INDICATOR_EVENT_COLUMNS.filter(([key]) => events.some(e => e && e[key]));
  return /*#__PURE__*/React.createElement("div", {
    className: "indicator-events"
  }, /*#__PURE__*/React.createElement("table", {
    className: "evidence-table indicator-events-table"
  }, /*#__PURE__*/React.createElement("thead", null, /*#__PURE__*/React.createElement("tr", null, columns.map(([key, label]) => /*#__PURE__*/React.createElement("th", {
    key: key
  }, label)))), /*#__PURE__*/React.createElement("tbody", null, events.map((e, i) => /*#__PURE__*/React.createElement("tr", {
    key: i
  }, columns.map(([key]) => /*#__PURE__*/React.createElement("td", {
    key: key
  }, e && e[key] ? String(e[key]) : '')))))), evidence.total > events.length && /*#__PURE__*/React.createElement("div", {
    className: "indicator-note"
  }, "Showing ", events.length, " of ", evidence.total, ". The full list is in the collector CSV in the assessment folder."));
}
function IndicatorBlock() {
  const {
    open,
    headProps
  } = useCollapsibleSection();
  const [expanded, setExpanded] = useState(() => {
    // Open anything that needs attention; leave clean results collapsed.
    const initial = {};
    INDICATORS.forEach((f, i) => {
      if (f.status !== 'Pass') initial[i] = true;
    });
    return initial;
  });
  if (!INDICATORS.length) return null;
  const found = INDICATORS.filter(f => f.status === 'Fail' || f.status === 'Warning').length;
  const clean = INDICATORS.filter(f => f.status === 'Pass').length;
  const notEvaluated = INDICATORS.length - found - clean;
  const toggle = i => setExpanded(prev => ({
    ...prev,
    [i]: !prev[i]
  }));
  return /*#__PURE__*/React.createElement("section", {
    className: "block",
    id: "compromise-indicators"
  }, /*#__PURE__*/React.createElement("div", headProps, /*#__PURE__*/React.createElement("span", {
    className: "eyebrow"
  }, "Hunt · Compromise indicators"), /*#__PURE__*/React.createElement("h2", null, "Signs of compromise"), /*#__PURE__*/React.createElement("span", {
    className: "section-chevron",
    "aria-hidden": "true"
  }, open ? '▾' : '▸'), /*#__PURE__*/React.createElement("div", {
    className: "hr"
  })), open && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "card",
    style: {
      marginBottom: 12,
      display: 'flex',
      gap: 24,
      alignItems: 'center',
      flexWrap: 'wrap'
    }
  }, /*#__PURE__*/React.createElement("div", {
    style: {
      flex: 1,
      minWidth: 240,
      fontSize: 13,
      color: 'var(--text-soft)',
      lineHeight: 1.55
    }
  }, "These checks look for artefacts an intruder leaves behind: mail rules that forward or hide messages, new application credentials, permission grants and privileged role changes. They are not part of the posture score. ", /*#__PURE__*/React.createElement("b", null, "A clean result covers only what each check examined; it is not proof that the tenant is uncompromised."), " Anything marked not evaluated could not be examined completely and supports no conclusion."), /*#__PURE__*/React.createElement("div", {
    style: {
      display: 'flex',
      gap: 18,
      fontVariantNumeric: 'tabular-nums'
    }
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 12,
      color: 'var(--muted)'
    }
  }, "Indicators found"), /*#__PURE__*/React.createElement("div", {
    style: {
      fontWeight: 700,
      color: found ? 'var(--danger-text)' : 'var(--text)'
    }
  }, found)), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 12,
      color: 'var(--muted)'
    }
  }, "Clean"), /*#__PURE__*/React.createElement("div", {
    style: {
      fontWeight: 700,
      color: 'var(--success-text)'
    }
  }, clean)), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 12,
      color: 'var(--muted)'
    }
  }, "Not evaluated"), /*#__PURE__*/React.createElement("div", {
    style: {
      fontWeight: 700,
      color: notEvaluated ? 'var(--warn-text)' : 'var(--text)'
    }
  }, notEvaluated)))), /*#__PURE__*/React.createElement("div", {
    className: "findings ce-findings"
  }, /*#__PURE__*/React.createElement("div", {
    className: "findings-head"
  }, /*#__PURE__*/React.createElement("div", null, "Status"), /*#__PURE__*/React.createElement("div", null, "Indicator"), /*#__PURE__*/React.createElement("div", null, "Check ID"), /*#__PURE__*/React.createElement("div", null, "Severity"), /*#__PURE__*/React.createElement("div", null)), INDICATORS.map((f, i) => {
    const evidence = parseIndicatorEvidence(f);
    const isOpen = !!expanded[i];
    const limitations = f.evidence && f.evidence.limitations;
    return /*#__PURE__*/React.createElement(React.Fragment, {
      key: i
    }, /*#__PURE__*/React.createElement("div", {
      className: 'finding-row' + (isOpen ? ' open' : ''),
      role: "button",
      tabIndex: 0,
      "aria-expanded": isOpen,
      onClick: () => toggle(i),
      onKeyDown: e => {
        if (e.key === 'Enter' || e.key === ' ') {
          e.preventDefault();
          toggle(i);
        }
      }
    }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("span", {
      className: 'status-badge ' + STATUS_COLORS[f.status],
      title: STATUS_TIP[f.status]
    }, /*#__PURE__*/React.createElement("span", {
      className: "dot"
    }), statusLabel(f.status))), /*#__PURE__*/React.createElement("div", {
      className: "finding-title"
    }, /*#__PURE__*/React.createElement("div", {
      className: "t"
    }, f.setting), /*#__PURE__*/React.createElement("div", {
      className: "sub"
    }, f.current)), /*#__PURE__*/React.createElement("div", {
      className: "check-id"
    }, f.checkId), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("span", {
      className: 'sev-badge ' + f.severity
    }, /*#__PURE__*/React.createElement("span", {
      className: "bar"
    }, /*#__PURE__*/React.createElement("i", null), /*#__PURE__*/React.createElement("i", null), /*#__PURE__*/React.createElement("i", null), /*#__PURE__*/React.createElement("i", null)), /*#__PURE__*/React.createElement("span", null, SEV_LABEL[f.severity]))), /*#__PURE__*/React.createElement("div", {
      className: "caret",
      "aria-hidden": "true"
    }, "›")), isOpen && /*#__PURE__*/React.createElement("div", {
      className: "finding-detail indicator-detail"
    }, /*#__PURE__*/React.createElement(IndicatorEvents, {
      evidence: evidence
    }), f.status !== 'Pass' && f.remediation && /*#__PURE__*/React.createElement("div", {
      className: "indicator-field"
    }, /*#__PURE__*/React.createElement("div", {
      className: "indicator-label"
    }, "What to do"), /*#__PURE__*/React.createElement("div", null, f.remediation)), limitations && /*#__PURE__*/React.createElement("div", {
      className: "indicator-field"
    }, /*#__PURE__*/React.createElement("div", {
      className: "indicator-label"
    }, "Limits of this check"), /*#__PURE__*/React.createElement("div", null, limitations)), f.evidence && f.evidence.evidenceSource && /*#__PURE__*/React.createElement("div", {
      className: "indicator-note"
    }, "Source: ", f.evidence.evidenceSource, f.evidence.evidenceTimestamp ? ' · collected ' + f.evidence.evidenceTimestamp : '')));
  }))));
}

// Assessor claims are intentionally separate from collected status and scores.
let assessmentDecisionDocument = D.assessmentDecisions || {
  schemaVersion: '1.1',
  tenantId: TENANT.TenantId || '',
  decisions: []
};
const decisionKey = f => `${f.checkId.replace(/\.\d+$/, '')}\n${f.setting}`;
function decisionState(d, f, now = Date.now()) {
  if (Date.parse(d.expiresAt) <= now) return 'Expired';
  if (Date.parse(d.approvedAt) > now) return 'Future';
  if (FINDINGS.filter(x => decisionKey(x) === decisionKey(f)).length !== 1) return 'Ambiguous';
  if (d.type === 'ManualAttestation' && f.status !== 'Review') return 'Ineligible';
  if (d.type === 'AcceptedRisk' && (!['Fail', 'Warning'].includes(f.status) || !(d.match === 'SameResult' ? f.status === 'Warning' || f.status === d.observedStatus : String(f.current ?? '') === d.observedValue))) return 'EvidenceChanged';
  return 'Active';
}
function isActionableFinding(f) {
  const d = assessmentDecisionDocument.decisions.find(d => `${d.checkId}\n${d.setting}` === decisionKey(f));
  return ['Fail', 'Warning', 'Review'].includes(f.status) && !(d && decisionState(d, f) === 'Active');
}
function validateDecision(d) {
  for (const k of ['checkId', 'setting', 'justification', 'approvedBy', 'evidence']) {
    if (typeof d[k] !== 'string' || !d[k].trim()) throw new Error(`${k} is required.`);
  }
  if (!['AcceptedRisk', 'ManualAttestation'].includes(d.type) || typeof d.observedValue !== 'string') throw new Error('Invalid decision type or observation.');
  if (!Number.isFinite(Date.parse(d.approvedAt)) || !Number.isFinite(Date.parse(d.expiresAt)) || Date.parse(d.expiresAt) <= Date.parse(d.approvedAt)) throw new Error('Expiry must be after approval.');
}
function downloadDecisions() {
  const url = URL.createObjectURL(new Blob([JSON.stringify(assessmentDecisionDocument, null, 2)], {
    type: 'application/json'
  }));
  const a = document.createElement('a');
  a.href = url;
  a.download = '_Assessment-Decisions.json';
  a.click();
  URL.revokeObjectURL(url);
}
// #1065: one collapsed line at the top of the report. Expanding it shows the
// explanation and every collector, incomplete ones first.
function CollectionStatus() {
  const c = D.collection;
  const state = c?.state || 'Unspecified';
  const plural = (n, one, many) => `${n} ${n === 1 ? one : many}`;
  const parts = [];
  if (c?.incompleteCollectors) parts.push(plural(c.incompleteCollectors, 'collector incomplete', 'collectors incomplete'));
  if (c?.unavailableFindings) parts.push(plural(c.unavailableFindings, 'finding unavailable', 'findings unavailable'));
  const clean = x => x.Status === 'Complete' && !x.Error;
  const partial = (c?.collectors || []).filter(x => !clean(x));
  const complete = (c?.collectors || []).filter(clean);
  return /*#__PURE__*/React.createElement("details", {
    className: 'collection-status cs-' + state.toLowerCase(),
    "aria-label": "Collection completeness"
  }, /*#__PURE__*/React.createElement("summary", null, /*#__PURE__*/React.createElement("span", {
    className: "cs-dot",
    "aria-hidden": "true"
  }), /*#__PURE__*/React.createElement("strong", null, "Collection: ", state), parts.length > 0 && /*#__PURE__*/React.createElement("span", {
    className: "cs-detail"
  }, ' · ' + parts.join(' · '))), /*#__PURE__*/React.createElement("div", {
    className: "cs-body"
  }, /*#__PURE__*/React.createElement("p", null, "Scores describe observed findings only. Missing data and unverified reviews do not establish compliance.", c?.scope ? ' ' + c.scope : ''), partial.length > 0 && /*#__PURE__*/React.createElement("ul", {
    className: "cs-list"
  }, partial.map((x, i) => /*#__PURE__*/React.createElement("li", {
    key: i,
    className: "cs-row-partial"
  }, /*#__PURE__*/React.createElement("span", {
    className: "cs-collector"
  }, x.Section ? x.Section + ' · ' : '', x.Collector), /*#__PURE__*/React.createElement("span", {
    className: "cs-state"
  }, x.Status), x.Error && /*#__PURE__*/React.createElement("span", {
    className: "cs-error"
  }, x.Error)))), complete.length > 0 && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "cs-complete-label"
  }, complete.length, " complete"), /*#__PURE__*/React.createElement("ul", {
    className: "cs-complete-list"
  }, complete.map((x, i) => /*#__PURE__*/React.createElement("li", {
    key: i
  }, x.Collector))))));
}
function AssessorWorkflow({
  editMode
}) {
  const [document, setDocument] = useState(assessmentDecisionDocument);
  const [selected, setSelected] = useState('');
  const [error, setError] = useState('');
  const [form, setForm] = useState({
    type: 'AcceptedRisk',
    justification: '',
    approvedBy: '',
    evidence: '',
    expiresAt: ''
  });
  const candidates = FINDINGS.filter(f => ['Fail', 'Warning', 'Review'].includes(f.status));
  const update = next => {
    assessmentDecisionDocument = next;
    setDocument(next);
    window.dispatchEvent(new Event('assessment-decisions-changed'));
  };
  const save = e => {
    e.preventDefault();
    setError('');
    try {
      if (!/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i.test(document.tenantId)) throw new Error('A collected tenant GUID is required.');
      const f = candidates.find(f => decisionKey(f) === selected);
      if (!f) throw new Error('Select a finding.');
      const d = {
        checkId: f.checkId.replace(/\.\d+$/, ''),
        setting: f.setting,
        ...form,
        observedValue: String(f.current ?? ''),
        approvedAt: new Date().toISOString(),
        expiresAt: new Date(form.expiresAt).toISOString()
      };
      validateDecision(d);
      if (decisionState(d, f) !== 'Active') throw new Error('This decision does not apply to the selected finding.');
      update({
        ...document,
        decisions: [...document.decisions.filter(x => `${x.checkId}\n${x.setting}` !== selected), d]
      });
    } catch (err) {
      setError(err.message);
    }
  };
  const active = document.decisions.filter(d => FINDINGS.some(f => decisionKey(f) === `${d.checkId}\n${d.setting}` && decisionState(d, f) === 'Active'));
  const actionable = candidates.filter(f => !active.some(d => decisionKey(f) === `${d.checkId}\n${d.setting}`));
  // #1066: an assessor tool, not reader content. Shown while editing, or when
  // the report carries decisions (they are not badged on findings yet, so this
  // is the only place a reader sees them). A default run shows nothing.
  if (!editMode && document.decisions.length === 0) return null;
  return /*#__PURE__*/React.createElement("section", {
    className: "card",
    "aria-label": "Assessor decisions",
    style: {
      margin: '20px 0',
      padding: 20
    }
  }, /*#__PURE__*/React.createElement("h2", null, "Assessor decisions"), /*#__PURE__*/React.createElement("p", null, actionable.length, " actionable findings · ", active.filter(d => d.type === 'AcceptedRisk').length, " accepted risks · ", active.filter(d => d.type === 'ManualAttestation').length, " manual attestations."), /*#__PURE__*/React.createElement("p", null, "Observations and scores remain unchanged. Export decisions and pass the file with ", /*#__PURE__*/React.createElement("code", null, "-AssessmentDecisionsPath"), " on the next run or report regeneration to update HTML, XLSX and JSON together."), /*#__PURE__*/React.createElement("ul", null, document.decisions.map((d, i) => {
    const f = FINDINGS.find(f => decisionKey(f) === `${d.checkId}\n${d.setting}`);
    return /*#__PURE__*/React.createElement("li", {
      key: i
    }, /*#__PURE__*/React.createElement("strong", null, d.checkId, " — ", d.setting, ": ", d.type, " (", f ? decisionState(d, f) : 'Unmatched', ")"), /*#__PURE__*/React.createElement("p", null, d.justification, " — ", d.approvedBy, "; approved ", d.approvedAt, "; expires ", d.expiresAt, ". Evidence: ", d.evidence), editMode && /*#__PURE__*/React.createElement("button", {
      onClick: () => update({
        ...document,
        decisions: document.decisions.filter((_, n) => n !== i)
      })
    }, "Remove decision"));
  })), editMode && /*#__PURE__*/React.createElement("form", {
    onSubmit: save
  }, /*#__PURE__*/React.createElement("label", null, "Finding ", /*#__PURE__*/React.createElement("select", {
    value: selected,
    onChange: e => {
      setSelected(e.target.value);
      const f = candidates.find(x => decisionKey(x) === e.target.value);
      setForm({
        ...form,
        type: f?.status === 'Review' ? 'ManualAttestation' : 'AcceptedRisk'
      });
    }
  }, /*#__PURE__*/React.createElement("option", {
    value: ""
  }, "Select a finding"), candidates.map(f => /*#__PURE__*/React.createElement("option", {
    key: f.checkId,
    value: decisionKey(f)
  }, f.checkId, " — ", f.setting)))), /*#__PURE__*/React.createElement("p", null, form.type === 'ManualAttestation' ? 'Manual review attestation' : 'Accepted risk'), ['justification', 'approvedBy', 'evidence'].map(k => /*#__PURE__*/React.createElement("label", {
    key: k,
    style: {
      display: 'block'
    }
  }, k, " ", /*#__PURE__*/React.createElement("input", {
    required: true,
    value: form[k],
    onChange: e => setForm({
      ...form,
      [k]: e.target.value
    })
  }))), /*#__PURE__*/React.createElement("label", null, "Expires ", /*#__PURE__*/React.createElement("input", {
    type: "datetime-local",
    required: true,
    value: form.expiresAt,
    onChange: e => setForm({
      ...form,
      expiresAt: e.target.value
    })
  })), /*#__PURE__*/React.createElement("button", {
    type: "submit"
  }, "Save decision in report"), error && /*#__PURE__*/React.createElement("p", {
    role: "alert"
  }, error)), /*#__PURE__*/React.createElement("button", {
    onClick: downloadDecisions
  }, "Export decisions JSON"));
}

// ======================== Posture tiles (#1060) ========================
// Spec: docs/specs/2026-11-19-posture-tiles-design.md
//
// Every tile is derived from the findings behind it and from the collectors
// that ran (REPORT_DATA.collection.collectors). A tile never reads a loose
// data field and treats "missing" as zero, which is how the old External
// exposure tile showed a green "0 guests" on a run that collected no users.
// Only 'good' is green, and 'good' requires every check in the tile to be
// measured and passing, every dependent section to have run, and every
// collector in those sections to be complete.
//
// Compromise indicators never appear here; the briefing's indicator summary
// is the one place the hunt result is shown.

const PT_NEEDS_PERSON = new Set(['Review', 'Info']);
const PT_SEV_RANK = {
  critical: 0,
  high: 1,
  medium: 2,
  low: 3,
  info: 4,
  none: 5
};

// Fixed set, ordered by blast radius. Membership is by check prefix so new
// checks in an existing family join their tile without a code change.
const PT_TILE_DEFS = [{
  id: 'admin',
  label: 'Admin protection',
  sections: ['Identity', 'Security'],
  prefixes: ['CA-MFA-ADMIN-', 'CA-PHISHRES-', 'ENTRA-ADMIN-', 'ENTRA-PIM-', 'ENTRA-BREAKGLASS-', 'ENTRA-STALEADMIN-', 'ENTRA-CLOUDADMIN-', 'ENTRA-SYNCADMIN-', 'ENTRA-ROLEGROUP-', 'CA-EXCLUSION-'],
  metric: d => d.mfaStats && d.mfaStats.total > 0 ? {
    value: d.mfaStats.adminsWithoutMfa,
    unit: d.mfaStats.adminsWithoutMfa === 1 ? 'admin without MFA' : 'admins without MFA',
    bad: d.mfaStats.adminsWithoutMfa > 0
  } : null
}, {
  id: 'signin',
  label: 'Sign-in protection',
  sections: ['Identity'],
  prefixes: ['CA-MFA-ALL-', 'CA-LEGACYAUTH-', 'CA-SIGNINRISK-', 'CA-USERRISK-', 'ENTRA-SECDEFAULT-', 'ENTRA-MFA-'],
  metric: d => d.mfaStats && d.mfaStats.total > 0 ? {
    value: d.mfaStats.none,
    unit: d.mfaStats.none === 1 ? 'user with no MFA method' : 'users with no MFA method',
    bad: d.mfaStats.none > 0
  } : null
}, {
  id: 'apps',
  label: 'Apps and consent',
  sections: ['Identity', 'Security'],
  prefixes: ['ENTRA-CONSENT-', 'ENTRA-ENTAPP-', 'ENTRA-APPS-'],
  metric: null
}, {
  id: 'email',
  label: 'Email security',
  sections: ['Email', 'Security'],
  prefixes: ['DNS-SPF-', 'DNS-DKIM-', 'DNS-DMARC-', 'EXO-FORWARD-', 'DEFENDER-ANTIPHISH-', 'DEFENDER-SAFELINKS-', 'DEFENDER-SAFEATTACH-'],
  metric: d => {
    if (!Array.isArray(d.dns) || d.dns.length === 0) return null;
    const enforced = d.dns.filter(r => r.DMARCPolicy === 'reject' || r.DMARCPolicy === 'quarantine').length;
    return {
      value: `${enforced}/${d.dns.length}`,
      unit: 'domains enforce DMARC',
      bad: enforced < d.dns.length
    };
  }
}, {
  id: 'external',
  label: 'External access',
  sections: ['Identity', 'Collaboration'],
  prefixes: ['ENTRA-GUEST-', 'SPO-SHARING-', 'TEAMS-EXTACCESS-'],
  metric: d => {
    const g = d.users && d.users[0] ? d.users[0].GuestUsers : undefined;
    if (g === undefined || g === null || g === '') return null;
    return {
      value: g,
      unit: Number(g) === 1 ? 'guest account' : 'guest accounts',
      bad: false
    };
  }
}, {
  id: 'devices',
  label: 'Devices',
  sections: ['Intune', 'Identity'],
  prefixes: ['INTUNE-COMPLIANCE-', 'INTUNE-ENROLL', 'ENTRA-DEVICE-'],
  metric: d => d.deviceStats && d.deviceStats.total > 0 ? {
    value: `${d.deviceStats.compliant}/${d.deviceStats.total}`,
    unit: 'devices compliant',
    bad: d.deviceStats.compliant < d.deviceStats.total
  } : null
}, {
  id: 'audit',
  label: 'Audit and investigation',
  sections: ['Email', 'Security'],
  prefixes: ['EXO-AUDIT-', 'COMPLIANCE-AUDIT-', 'PURVIEW-AUDIT-'],
  metric: null
}];

// Stored check IDs are sub-numbered (CA-MFA-ALL-001.1); membership uses the base.
const ptBaseId = id => String(id || '').replace(/\.\d+$/, '');

// True when the finding's check belongs to the tile. Used by the findings
// filter, so a saved area filter stays correct for any later report.
function ptTileHasCheck(tileId, checkId) {
  const def = PT_TILE_DEFS.find(d => d.id === tileId);
  if (!def) return false;
  const base = ptBaseId(checkId);
  return def.prefixes.some(p => base.startsWith(p));
}

// Which of a tile's sections ran, which did not, and which collectors in them
// did not finish cleanly. A tile can only be green when every one of its
// sections ran: one guest check from Identity must not make "External access"
// green when Collaboration (SharePoint and Teams sharing) never ran.
function ptSectionCoverage(collection, sections) {
  const rows = collection && Array.isArray(collection.collectors) ? collection.collectors : [];
  const ranSection = s => rows.some(r => r && r.Section === s && (r.Status === 'Complete' || r.Status === 'Partial'));
  const mine = rows.filter(r => r && sections.includes(r.Section));
  return {
    ran: sections.some(ranSection),
    missing: sections.filter(s => !ranSection(s)),
    incomplete: mine.filter(r => r.Status !== 'Complete').map(r => `${r.Collector}: ${r.Status}`)
  };
}

// Pure. Returns everything a tile needs; the component decides only layout.
//   state: 'bad' | 'warn' | 'good' | 'partial' | 'missing' | 'na'
function ptDeriveTile(def, data) {
  const checks = (data.findings || []).filter(f => def.prefixes.some(p => ptBaseId(f.checkId).startsWith(p)));
  const cov = ptSectionCoverage(data.collection, def.sections);
  const counts = {
    pass: 0,
    warn: 0,
    fail: 0,
    person: 0,
    unmeasured: 0,
    unlicensed: 0
  };
  for (const f of checks) {
    if (f.status === 'Pass') counts.pass++;else if (f.status === 'Warning') counts.warn++;else if (f.status === 'Fail') counts.fail++;else if (PT_NEEDS_PERSON.has(f.status)) counts.person++;else if (f.status === 'NotLicensed') {
      counts.unlicensed++;
      counts.unmeasured++;
    } else counts.unmeasured++;
  }
  const scored = counts.pass + counts.warn + counts.fail;
  const metric = def.metric ? def.metric(data) : null;
  const gaps = checks.filter(f => f.status === 'Fail' || f.status === 'Warning').sort((a, b) => (a.status === b.status ? 0 : a.status === 'Fail' ? -1 : 1) || (PT_SEV_RANK[a.severity] ?? 9) - (PT_SEV_RANK[b.severity] ?? 9));
  const base = {
    id: def.id,
    label: def.label,
    counts,
    scored,
    total: checks.length,
    metric,
    hasMetric: !!def.metric,
    gaps,
    incomplete: cov.incomplete,
    missingSections: cov.missing,
    sections: def.sections
  };
  if (checks.length === 0) {
    // "Nothing to check" is a claim about every dependent section, so it needs
    // all of them to have run. Otherwise name the ones that did not.
    if (!cov.ran) return {
      ...base,
      state: 'missing',
      verdict: 'Not collected',
      reason: `${def.sections.join(' or ')} section not run.`
    };
    if (cov.missing.length) return {
      ...base,
      state: 'missing',
      verdict: 'Not collected',
      reason: `${cov.missing.join(' and ')} section not run.`
    };
    return {
      ...base,
      state: 'na',
      verdict: 'Nothing to check',
      reason: 'The sections for this area ran but produced no checks for it.'
    };
  }
  if (scored === 0) {
    if (counts.unlicensed === checks.length) {
      return {
        ...base,
        state: 'na',
        verdict: 'Not licensed',
        reason: 'The tenant has no licence for the features these checks look at.'
      };
    }
    return {
      ...base,
      state: 'missing',
      verdict: 'Not measured',
      reason: counts.person > 0 ? `${counts.person} check${counts.person === 1 ? '' : 's'} need a person to decide.` : 'Every check in this area was skipped or could not collect data.'
    };
  }
  const worstFail = gaps.find(f => f.status === 'Fail');
  if (worstFail && (worstFail.severity === 'critical' || worstFail.severity === 'high')) {
    return {
      ...base,
      state: 'bad',
      verdict: 'At risk'
    };
  }
  if (gaps.length > 0) return {
    ...base,
    state: 'warn',
    verdict: 'Needs work'
  };
  if (counts.unmeasured > 0 || counts.person > 0 || cov.incomplete.length > 0 || cov.missing.length > 0) {
    // No gaps among what was measured, but not everything was. The footer
    // names what is missing; the verdict never claims "no gaps".
    return {
      ...base,
      state: 'partial',
      verdict: 'Partly measured'
    };
  }
  return {
    ...base,
    state: 'good',
    verdict: 'No gaps found'
  };
}

// When no configuration section ran at all, the row collapses to one line
// instead of seven grey tiles. `huntRan` only words that line.
function ptDeriveRow(data) {
  const tiles = PT_TILE_DEFS.map(def => ptDeriveTile(def, data));
  const anyMeasured = tiles.some(t => t.state !== 'missing');
  const huntRan = Array.isArray(data.indicators) && data.indicators.length > 0;
  return {
    tiles: anyMeasured ? tiles : [],
    collapsed: !anyMeasured,
    huntRan
  };
}
function PostureTileBar({
  t
}) {
  const seg = (n, cls) => n > 0 ? /*#__PURE__*/React.createElement("span", {
    key: cls,
    className: cls,
    style: {
      flex: n
    }
  }) : null;
  return /*#__PURE__*/React.createElement("div", {
    className: "pt-bar",
    "aria-hidden": "true"
  }, seg(t.counts.pass, 'pass'), seg(t.counts.warn, 'warn'), seg(t.counts.fail, 'fail'), seg(t.counts.person, 'person'), seg(t.counts.unmeasured, 'unmeasured'));
}
function PostureTile({
  t,
  onSelect
}) {
  const measured = t.state !== 'missing' && t.state !== 'na';
  const notes = [];
  if (measured && t.counts.unmeasured > 0) notes.push(`${t.counts.unmeasured} not measured`);
  if (measured && t.counts.person > 0) notes.push(`${t.counts.person} need${t.counts.person === 1 ? 's' : ''} a person`);
  if (measured && t.missingSections.length) notes.push(`${t.missingSections.join(' and ')} not run`);
  if (t.incomplete.length) notes.push(`partial collection: ${t.incomplete.join('; ')}`);
  const clickable = t.total > 0 && typeof onSelect === 'function';
  const body = /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "pt-head"
  }, /*#__PURE__*/React.createElement("span", {
    className: "pt-name"
  }, t.label), /*#__PURE__*/React.createElement("span", {
    className: "pt-verdict"
  }, t.verdict)), measured ? /*#__PURE__*/React.createElement("div", {
    className: "pt-count"
  }, /*#__PURE__*/React.createElement("b", null, t.counts.pass), " of ", t.scored, " scored check", t.scored === 1 ? '' : 's', " pass") : /*#__PURE__*/React.createElement("div", {
    className: "pt-count pt-muted"
  }, t.reason), measured && /*#__PURE__*/React.createElement(PostureTileBar, {
    t: t
  }), t.metric ? /*#__PURE__*/React.createElement("div", {
    className: 'pt-metric' + (t.metric.bad ? ' bad' : '')
  }, /*#__PURE__*/React.createElement("b", null, t.metric.value), " ", t.metric.unit) : measured && t.hasMetric && /*#__PURE__*/React.createElement("div", {
    className: "pt-metric pt-muted"
  }, "Supporting data not collected"), t.gaps.length > 0 && /*#__PURE__*/React.createElement("div", {
    className: "pt-weakest"
  }, /*#__PURE__*/React.createElement("span", {
    className: "pt-label"
  }, "Weakest"), t.gaps[0].setting, t.gaps.length > 1 && /*#__PURE__*/React.createElement("span", {
    className: "pt-muted"
  }, " +", t.gaps.length - 1, " more")), /*#__PURE__*/React.createElement("div", {
    className: "pt-foot"
  }, t.total ? `From ${t.total} check${t.total === 1 ? '' : 's'}` : 'No checks', notes.length > 0 && ' · ' + notes.join(' · ')));
  if (!clickable) return /*#__PURE__*/React.createElement("div", {
    className: 'pt-tile ' + t.state
  }, body);
  return /*#__PURE__*/React.createElement("button", {
    type: "button",
    className: 'pt-tile ' + t.state,
    onClick: () => onSelect(t.id),
    title: `Show the ${t.total} finding${t.total === 1 ? '' : 's'} behind ${t.label}`
  }, body);
}
function PostureTiles({
  onAreaSelect
}) {
  const row = ptDeriveRow(D);
  if (row.collapsed) {
    return /*#__PURE__*/React.createElement("div", {
      className: "pt-collapsed"
    }, "No configuration areas were collected in this run, so there is nothing to summarise here.", row.huntRan && ' The compromise hunt result is in the briefing summary above.', ' ', "Run the standard sections to see posture by area.");
  }
  return /*#__PURE__*/React.createElement("div", {
    className: "pt-grid"
  }, row.tiles.map(t => /*#__PURE__*/React.createElement(PostureTile, {
    key: t.id,
    t: t,
    onSelect: onAreaSelect
  })));
}

// ======================== Appendix ========================
function Appendix() {
  const {
    open,
    headProps
  } = useCollapsibleSection();
  const mfaTotal = MFA_STATS.total || 1;
  const mfaPct = n => Math.round(n / mfaTotal * 100);
  const ca = D.ca || [];
  const licenses = D.licenses || [];
  const dns = D.dns || [];
  const dnsTotal = dns.length;
  // Issue #860: predicates aligned with DnsAuthPanel (line 986). The previous
  // === 'Pass' checks always counted 0 because the data fields contain raw
  // SPF records and 'OK' for DKIMStatus, never the literal 'Pass'.
  const spfPass = dns.filter(r => r.SPF && !r.SPF.includes('Not')).length;
  const dkimPass = dns.filter(r => r.DKIMStatus === 'OK').length;
  const dmarcEnf = dns.filter(r => r.DMARCPolicy === 'reject' || r.DMARCPolicy === 'quarantine').length;
  const allRoles = D['admin-roles'] || [];
  const roleCounts = allRoles.reduce((acc, r) => {
    acc[r.RoleName] = (acc[r.RoleName] || 0) + 1;
    return acc;
  }, {});
  const roleEntries = Object.entries(roleCounts).sort((a, b) => b[1] - a[1]);
  const ad = D.adHybrid;
  const phsLabel = ad ? ad.pwHashSync === true ? 'Enabled' : ad.pwHashSync === null || ad.pwHashSync === undefined ? 'Verify' : 'Disabled' : null;
  const phsColor = ad ? ad.pwHashSync === true ? 'var(--success-text)' : ad.pwHashSync === null || ad.pwHashSync === undefined ? 'var(--warn-text)' : 'var(--danger-text)' : 'var(--muted)';
  const labelStyle = {
    fontSize: 12,
    color: 'var(--muted)',
    textTransform: 'uppercase',
    letterSpacing: '.08em',
    fontWeight: 600,
    marginBottom: 10
  };
  const rowStyle = {
    borderTop: '1px solid var(--border)'
  };
  const cellStyle = {
    padding: '6px 0',
    fontSize: 12
  };
  const monoRight = {
    textAlign: 'right',
    fontFamily: 'var(--font-mono)',
    fontVariantNumeric: 'tabular-nums'
  };
  return /*#__PURE__*/React.createElement("section", {
    className: "block",
    id: "appendix"
  }, /*#__PURE__*/React.createElement("div", headProps, /*#__PURE__*/React.createElement("span", {
    className: "eyebrow"
  }, "05 · Reference"), /*#__PURE__*/React.createElement("h2", null, "Tenant appendix"), /*#__PURE__*/React.createElement("span", {
    className: "section-chevron",
    "aria-hidden": "true"
  }, open ? '▾' : '▸'), /*#__PURE__*/React.createElement("div", {
    className: "hr"
  })), open && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement(HideableBlock, {
    hideKey: "appendix-tenant",
    label: "Tenant info"
  }, /*#__PURE__*/React.createElement("div", {
    className: "card",
    style: {
      marginBottom: 14
    }
  }, /*#__PURE__*/React.createElement("div", {
    style: labelStyle
  }, "Tenant"), /*#__PURE__*/React.createElement("div", {
    style: {
      display: 'flex',
      flexWrap: 'wrap',
      gap: '6px 24px',
      fontSize: 12
    }
  }, /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("span", {
    style: {
      color: 'var(--muted)'
    }
  }, "org"), " ", /*#__PURE__*/React.createElement("b", null, TENANT.OrgDisplayName)), /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("span", {
    style: {
      color: 'var(--muted)'
    }
  }, "domain"), " ", /*#__PURE__*/React.createElement("b", null, TENANT.DefaultDomain)), /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("span", {
    style: {
      color: 'var(--muted)'
    }
  }, "id"), " ", /*#__PURE__*/React.createElement("span", {
    style: {
      fontFamily: 'var(--font-mono)'
    }
  }, TENANT.TenantId)), TENANT.tenantAgeYears != null && /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("span", {
    style: {
      color: 'var(--muted)'
    }
  }, "age"), " ", /*#__PURE__*/React.createElement("b", null, TENANT.tenantAgeYears, " yrs")), TENANT.CreatedDateTime && /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("span", {
    style: {
      color: 'var(--muted)'
    }
  }, "created"), " ", /*#__PURE__*/React.createElement("b", null, TENANT.CreatedDateTime.slice(0, 10)))))), /*#__PURE__*/React.createElement("div", {
    style: {
      display: 'grid',
      gridTemplateColumns: '1fr 1fr',
      gap: 14
    }
  }, /*#__PURE__*/React.createElement(HideableBlock, {
    hideKey: "appendix-licenses",
    label: "Licenses card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, /*#__PURE__*/React.createElement("div", {
    style: labelStyle
  }, "Licenses"), /*#__PURE__*/React.createElement("table", {
    style: {
      width: '100%',
      fontSize: 12,
      borderCollapse: 'collapse'
    }
  }, /*#__PURE__*/React.createElement("thead", null, /*#__PURE__*/React.createElement("tr", {
    style: {
      textAlign: 'left',
      color: 'var(--muted)'
    }
  }, /*#__PURE__*/React.createElement("th", {
    style: {
      padding: '6px 0'
    }
  }, "SKU"), /*#__PURE__*/React.createElement("th", {
    style: {
      textAlign: 'right'
    }
  }, "Assigned"), /*#__PURE__*/React.createElement("th", {
    style: {
      textAlign: 'right'
    }
  }, "Total"))), /*#__PURE__*/React.createElement("tbody", null, licenses.filter(l => parseInt(l.Assigned) > 0).map((l, i) => /*#__PURE__*/React.createElement("tr", {
    key: i,
    style: rowStyle
  }, /*#__PURE__*/React.createElement("td", {
    style: cellStyle
  }, l.License), /*#__PURE__*/React.createElement("td", {
    style: {
      ...cellStyle,
      ...monoRight
    }
  }, l.Assigned), /*#__PURE__*/React.createElement("td", {
    style: {
      ...cellStyle,
      ...monoRight,
      color: 'var(--muted)'
    }
  }, l.Total))))))), /*#__PURE__*/React.createElement(HideableBlock, {
    hideKey: "appendix-mfa-coverage",
    label: "MFA coverage card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, /*#__PURE__*/React.createElement("div", {
    style: labelStyle
  }, "MFA coverage (", fmt(mfaTotal), " users)"), /*#__PURE__*/React.createElement("table", {
    style: {
      width: '100%',
      fontSize: 12,
      borderCollapse: 'collapse'
    }
  }, /*#__PURE__*/React.createElement("tbody", null, MFA_STATS.phishResistant > 0 && /*#__PURE__*/React.createElement("tr", {
    style: rowStyle
  }, /*#__PURE__*/React.createElement("td", {
    style: cellStyle
  }, "Phish-resistant"), /*#__PURE__*/React.createElement("td", {
    style: {
      ...cellStyle,
      ...monoRight
    }
  }, fmt(MFA_STATS.phishResistant)), /*#__PURE__*/React.createElement("td", {
    style: {
      ...cellStyle,
      ...monoRight,
      color: 'var(--success-text)'
    }
  }, mfaPct(MFA_STATS.phishResistant), "%")), MFA_STATS.standard > 0 && /*#__PURE__*/React.createElement("tr", {
    style: rowStyle
  }, /*#__PURE__*/React.createElement("td", {
    style: cellStyle
  }, "Standard MFA"), /*#__PURE__*/React.createElement("td", {
    style: {
      ...cellStyle,
      ...monoRight
    }
  }, fmt(MFA_STATS.standard)), /*#__PURE__*/React.createElement("td", {
    style: {
      ...cellStyle,
      ...monoRight,
      color: 'var(--text-soft)'
    }
  }, mfaPct(MFA_STATS.standard), "%")), MFA_STATS.weak > 0 && /*#__PURE__*/React.createElement("tr", {
    style: rowStyle
  }, /*#__PURE__*/React.createElement("td", {
    style: cellStyle
  }, "Weak (SMS/voice)"), /*#__PURE__*/React.createElement("td", {
    style: {
      ...cellStyle,
      ...monoRight
    }
  }, fmt(MFA_STATS.weak)), /*#__PURE__*/React.createElement("td", {
    style: {
      ...cellStyle,
      ...monoRight,
      color: 'var(--warn-text)'
    }
  }, mfaPct(MFA_STATS.weak), "%")), /*#__PURE__*/React.createElement("tr", {
    style: rowStyle
  }, /*#__PURE__*/React.createElement("td", {
    style: cellStyle
  }, "No MFA"), /*#__PURE__*/React.createElement("td", {
    style: {
      ...cellStyle,
      ...monoRight
    }
  }, fmt(MFA_STATS.none)), /*#__PURE__*/React.createElement("td", {
    style: {
      ...cellStyle,
      ...monoRight,
      color: MFA_STATS.none > 0 ? 'var(--danger-text)' : 'var(--muted)'
    }
  }, mfaPct(MFA_STATS.none), "%")), MFA_STATS.adminsWithoutMfa > 0 && /*#__PURE__*/React.createElement("tr", {
    style: rowStyle
  }, /*#__PURE__*/React.createElement("td", {
    style: {
      ...cellStyle,
      color: 'var(--danger-text)',
      fontWeight: 600
    }
  }, "Admins without MFA"), /*#__PURE__*/React.createElement("td", {
    style: {
      ...cellStyle,
      ...monoRight,
      color: 'var(--danger-text)',
      fontWeight: 600
    }
  }, fmt(MFA_STATS.adminsWithoutMfa)), /*#__PURE__*/React.createElement("td", {
    style: cellStyle
  })))))), /*#__PURE__*/React.createElement(HideableBlock, {
    hideKey: "appendix-ca-policies",
    label: "Conditional Access policies card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, /*#__PURE__*/React.createElement("div", {
    style: labelStyle
  }, "Conditional Access policies (", ca.length, ")"), /*#__PURE__*/React.createElement("table", {
    style: {
      width: '100%',
      fontSize: 12,
      borderCollapse: 'collapse'
    }
  }, /*#__PURE__*/React.createElement("tbody", null, ca.map((r, i) => /*#__PURE__*/React.createElement("tr", {
    key: i,
    style: rowStyle
  }, /*#__PURE__*/React.createElement("td", {
    style: cellStyle
  }, r.DisplayName), /*#__PURE__*/React.createElement("td", {
    style: {
      textAlign: 'right',
      paddingRight: 6
    }
  }, /*#__PURE__*/React.createElement(StatusDot, {
    ok: r.State === 'enabled',
    warn: r.State?.includes('Report')
  })), /*#__PURE__*/React.createElement("td", {
    style: {
      ...cellStyle,
      textAlign: 'right',
      color: 'var(--muted)'
    }
  }, r.State))))))), /*#__PURE__*/React.createElement(HideableBlock, {
    hideKey: "appendix-privileged-roles",
    label: "Privileged roles card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, /*#__PURE__*/React.createElement("div", {
    style: labelStyle
  }, "Privileged roles (", allRoles.length, " assignments)"), /*#__PURE__*/React.createElement("table", {
    style: {
      width: '100%',
      fontSize: 12,
      borderCollapse: 'collapse'
    }
  }, /*#__PURE__*/React.createElement("tbody", null, roleEntries.map(([role, count], i) => /*#__PURE__*/React.createElement("tr", {
    key: i,
    style: rowStyle
  }, /*#__PURE__*/React.createElement("td", {
    style: cellStyle
  }, role), /*#__PURE__*/React.createElement("td", {
    style: {
      ...cellStyle,
      ...monoRight,
      color: 'var(--muted)'
    }
  }, count))))))), dnsTotal > 0 && /*#__PURE__*/React.createElement(HideableBlock, {
    hideKey: "appendix-email-auth",
    label: "Email authentication card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, /*#__PURE__*/React.createElement("div", {
    style: labelStyle
  }, "Email authentication (", dnsTotal, " domain", dnsTotal !== 1 ? 's' : '', ")"), /*#__PURE__*/React.createElement("table", {
    style: {
      width: '100%',
      fontSize: 12,
      borderCollapse: 'collapse'
    }
  }, /*#__PURE__*/React.createElement("tbody", null, /*#__PURE__*/React.createElement("tr", {
    style: rowStyle
  }, /*#__PURE__*/React.createElement("td", {
    style: cellStyle
  }, "SPF passing"), /*#__PURE__*/React.createElement("td", {
    style: {
      ...cellStyle,
      ...monoRight,
      color: spfPass === dnsTotal ? 'var(--success-text)' : spfPass > 0 ? 'var(--warn-text)' : 'var(--danger-text)'
    }
  }, spfPass, " of ", dnsTotal)), /*#__PURE__*/React.createElement("tr", {
    style: rowStyle
  }, /*#__PURE__*/React.createElement("td", {
    style: cellStyle
  }, "DKIM passing"), /*#__PURE__*/React.createElement("td", {
    style: {
      ...cellStyle,
      ...monoRight,
      color: dkimPass === dnsTotal ? 'var(--success-text)' : dkimPass > 0 ? 'var(--warn-text)' : 'var(--danger-text)'
    }
  }, dkimPass, " of ", dnsTotal)), /*#__PURE__*/React.createElement("tr", {
    style: rowStyle
  }, /*#__PURE__*/React.createElement("td", {
    style: cellStyle
  }, "DMARC enforced"), /*#__PURE__*/React.createElement("td", {
    style: {
      ...cellStyle,
      ...monoRight,
      color: dmarcEnf === dnsTotal ? 'var(--success-text)' : dmarcEnf > 0 ? 'var(--warn-text)' : 'var(--danger-text)'
    }
  }, dmarcEnf, " of ", dnsTotal)))))), ad && /*#__PURE__*/React.createElement(HideableBlock, {
    hideKey: "appendix-hybrid-sync",
    label: "Hybrid sync card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, /*#__PURE__*/React.createElement("div", {
    style: labelStyle
  }, "Hybrid sync"), /*#__PURE__*/React.createElement("table", {
    style: {
      width: '100%',
      fontSize: 12,
      borderCollapse: 'collapse'
    }
  }, /*#__PURE__*/React.createElement("tbody", null, /*#__PURE__*/React.createElement("tr", {
    style: rowStyle
  }, /*#__PURE__*/React.createElement("td", {
    style: cellStyle
  }, "Sync type"), /*#__PURE__*/React.createElement("td", {
    style: {
      ...cellStyle,
      textAlign: 'right'
    }
  }, ad.syncType || 'Cloud-only')), /*#__PURE__*/React.createElement("tr", {
    style: rowStyle
  }, /*#__PURE__*/React.createElement("td", {
    style: cellStyle
  }, "Password hash sync"), /*#__PURE__*/React.createElement("td", {
    style: {
      ...cellStyle,
      textAlign: 'right',
      color: phsColor,
      fontWeight: 600
    }
  }, phsLabel)), ad.lastSync && /*#__PURE__*/React.createElement("tr", {
    style: rowStyle
  }, /*#__PURE__*/React.createElement("td", {
    style: cellStyle
  }, "Last sync"), /*#__PURE__*/React.createElement("td", {
    style: {
      ...cellStyle,
      textAlign: 'right',
      fontFamily: 'var(--font-mono)'
    }
  }, String(ad.lastSync).slice(0, 19).replace('T', ' ')))))))), /*#__PURE__*/React.createElement(PermissionsPanel, null)));
}
function StatusDot({
  ok,
  warn
}) {
  const bg = ok ? 'var(--success)' : warn ? 'var(--warn)' : 'var(--danger)';
  return /*#__PURE__*/React.createElement("span", {
    style: {
      display: 'inline-block',
      width: 8,
      height: 8,
      borderRadius: '50%',
      background: bg
    }
  });
}

// ======================== Tweaks panel ========================
function TweaksPanel({
  onClose,
  theme,
  setTheme,
  mode,
  setMode,
  density,
  setDensity
}) {
  return /*#__PURE__*/React.createElement("div", {
    className: "tweaks-panel"
  }, /*#__PURE__*/React.createElement("h3", null, "Tweaks ", /*#__PURE__*/React.createElement("button", {
    onClick: onClose,
    style: {
      background: 'none',
      border: 0,
      color: 'var(--muted)',
      cursor: 'pointer',
      fontSize: 16,
      lineHeight: 1
    }
  }, "×")), /*#__PURE__*/React.createElement("div", {
    className: "tw-row"
  }, /*#__PURE__*/React.createElement("div", {
    className: "tw-label"
  }, "Palette"), /*#__PURE__*/React.createElement("div", {
    className: "swatches"
  }, /*#__PURE__*/React.createElement("div", {
    className: 'swatch' + (theme === 'neon' ? ' active' : ''),
    onClick: () => setTheme('neon'),
    style: {
      background: 'linear-gradient(135deg, #c084fc, #8b5cf6, #06b6d4)'
    }
  }), /*#__PURE__*/React.createElement("div", {
    className: 'swatch' + (theme === 'console' ? ' active' : ''),
    onClick: () => setTheme('console'),
    style: {
      background: 'linear-gradient(135deg, #4c8bff, #2563eb)'
    }
  }), /*#__PURE__*/React.createElement("div", {
    className: 'swatch' + (theme === 'saas' ? ' active' : ''),
    onClick: () => setTheme('saas'),
    style: {
      background: 'linear-gradient(135deg, #e8a598, #d4857a, #b86e6e)'
    }
  }), /*#__PURE__*/React.createElement("div", {
    className: 'swatch' + (theme === 'high-contrast' ? ' active' : ''),
    onClick: () => setTheme('high-contrast'),
    style: {
      background: 'linear-gradient(135deg, #005da8, #003d7a)'
    }
  }))), /*#__PURE__*/React.createElement("div", {
    className: "tw-row"
  }, /*#__PURE__*/React.createElement("div", {
    className: "tw-label"
  }, "Mode"), /*#__PURE__*/React.createElement("div", {
    className: "seg"
  }, /*#__PURE__*/React.createElement("button", {
    className: mode === 'light' ? 'active' : '',
    onClick: () => setMode('light')
  }, "Light"), /*#__PURE__*/React.createElement("button", {
    className: mode === 'dark' ? 'active' : '',
    onClick: () => setMode('dark')
  }, "Dark"))), /*#__PURE__*/React.createElement("div", {
    className: "tw-row"
  }, /*#__PURE__*/React.createElement("div", {
    className: "tw-label"
  }, "Density"), /*#__PURE__*/React.createElement("div", {
    className: "seg"
  }, /*#__PURE__*/React.createElement("button", {
    className: density === 'compact' ? 'active' : '',
    onClick: () => setDensity('compact')
  }, "Compact"), /*#__PURE__*/React.createElement("button", {
    className: density === 'comfort' ? 'active' : '',
    onClick: () => setDensity('comfort')
  }, "Comfort"))), /*#__PURE__*/React.createElement("div", {
    style: {
      fontSize: 12,
      color: 'var(--muted)',
      marginTop: 4,
      borderTop: '1px solid var(--border)',
      paddingTop: 10
    }
  }, "Palette/mode/density settings are saved to localStorage and apply to this report."));
}

// ======================== App root ========================
// Shown at the top of a compact report so a reader knows sections were left out on purpose.
function CompactNotice() {
  return /*#__PURE__*/React.createElement("div", {
    className: "compact-notice",
    role: "note",
    style: {
      margin: '12px 0',
      padding: '10px 14px',
      border: '1px solid var(--border)',
      borderRadius: 8,
      fontSize: 13,
      color: 'var(--muted)'
    }
  }, /*#__PURE__*/React.createElement("strong", {
    style: {
      color: 'var(--text)'
    }
  }, QUICK_SCAN ? 'Quick scan' : 'Compact report'), QUICK_SCAN ? ' · Critical and High severity checks only. ' : ' · ', "Overview, posture, scoring, framework, domain and appendix sections are left out. Run without -CompactReport for the full report.");
}
function App() {
  const [, setDecisionRevision] = useState(0);
  useEffect(() => {
    const changed = () => setDecisionRevision(n => n + 1);
    window.addEventListener('assessment-decisions-changed', changed);
    return () => window.removeEventListener('assessment-decisions-changed', changed);
  }, []);
  const DEFAULTS = /*EDITMODE-BEGIN*/{
    "theme": "neon",
    "mode": "dark",
    "density": "compact"
  } /*EDITMODE-END*/;
  const lsGet = (k, def) => {
    try {
      return localStorage.getItem(k) || def;
    } catch (e) {
      return def;
    }
  };
  const [theme, setTheme] = useState(() => lsGet('m365-theme', DEFAULTS.theme));
  const [mode, setMode] = useState(() => lsGet('m365-mode', DEFAULTS.mode));
  const [density, setDensity] = useState(() => lsGet('m365-density', DEFAULTS.density));
  const [textScale, setTextScale] = useState(() => lsGet('m365-text-scale', 'normal'));
  const [search, setSearch] = useState('');
  const [filters, setFilters] = useState(() => {
    try {
      const saved = JSON.parse(localStorage.getItem(FILTER_KEY) || 'null');
      if (saved && typeof saved === 'object') {
        return {
          status: Array.isArray(saved.status) ? saved.status : [],
          sequence: Array.isArray(saved.sequence) ? saved.sequence : [],
          severity: Array.isArray(saved.severity) ? saved.severity : [],
          framework: Array.isArray(saved.framework) ? saved.framework : [],
          domain: Array.isArray(saved.domain) ? saved.domain : [],
          profile: Array.isArray(saved.profile) ? saved.profile : [],
          // #1060: posture-tile area, stored as tile ids; unknown ids are dropped.
          area: Array.isArray(saved.area) ? saved.area.filter(id => PT_TILE_DEFS.some(d => d.id === id)) : []
        };
      }
    } catch {}
    return {
      status: [],
      sequence: [],
      severity: [],
      framework: [],
      domain: [],
      profile: [],
      area: []
    };
  });
  const [active, setActive] = useState('briefing');
  // #963: ScoringViews tab state (lifted so the Briefing can deep-link).
  const [scoringView, setScoringView] = useState('security-risk');
  const [activeSubsection, setActiveSubsection] = useState(null);
  const [showTweaks, setShowTweaks] = useState(false);
  const [navOpen, setNavOpen] = useState(false);
  const [focusFinding, setFocusFinding] = useState(null);
  // Issue #697: smart search — App owns the matches array (checkIds) and the
  // current cursor so FilterBar can render a counter and FindingsTable can
  // scroll/expand the active match. FindingsTable publishes its filtered set
  // via onMatchesChange; Topbar drives advance/retreat from the search input.
  const [searchMatches, setSearchMatches] = useState([]);
  const [matchIdx, setMatchIdx] = useState(0);
  // Reset cursor whenever the query changes; matches array re-derives anyway,
  // but we want index=0 to land on the first match for new queries.
  useEffect(() => {
    setMatchIdx(0);
  }, [search]);
  const handleAdvanceMatch = useCallback(() => {
    if (searchMatches.length === 0) return;
    const next = (matchIdx + 1) % searchMatches.length;
    setMatchIdx(next);
    setFocusFinding(searchMatches[next]);
  }, [matchIdx, searchMatches]);
  const handleRetreatMatch = useCallback(() => {
    if (searchMatches.length === 0) return;
    const prev = (matchIdx - 1 + searchMatches.length) % searchMatches.length;
    setMatchIdx(prev);
    setFocusFinding(searchMatches[prev]);
  }, [matchIdx, searchMatches]);
  const [editMode, setEditMode] = useState(false);
  const [hiddenFindings, setHiddenFindings] = useState(() => new Set(RO?.hiddenFindings || []));
  const [hiddenElements, setHiddenElements] = useState(() => new Set(RO?.hiddenElements || []));
  const [roadmapOverrides, setRoadmapOverrides] = useState(() => RO?.roadmapOverrides || {});
  const toggleHideFinding = id => setHiddenFindings(prev => {
    const s = new Set(prev);
    s.has(id) ? s.delete(id) : s.add(id);
    return s;
  });
  const toggleHideElement = key => setHiddenElements(prev => {
    const s = new Set(prev);
    s.has(key) ? s.delete(key) : s.add(key);
    return s;
  });
  const restoreAllFindings = () => setHiddenFindings(new Set());
  const handleFinalize = () => finalizeReport({
    hiddenFindings: [...hiddenFindings],
    hiddenElements: [...hiddenElements],
    roadmapOverrides
  });
  const handleResetAll = () => {
    setHiddenFindings(new Set());
    setHiddenElements(new Set());
    setRoadmapOverrides({});
  };
  const editModeCtx = useMemo(() => ({
    editMode,
    hiddenElements,
    toggleHideElement
  }), [editMode, hiddenElements]);

  // Dark theme colours outrank the print stylesheet and left dark headings on a dark page.
  useEffect(() => {
    const root = document.documentElement;
    const light = () => {
      root.dataset.mode = 'light';
    };
    const restore = () => {
      root.dataset.mode = mode;
    };
    window.addEventListener('beforeprint', light);
    window.addEventListener('afterprint', restore);
    return () => {
      window.removeEventListener('beforeprint', light);
      window.removeEventListener('afterprint', restore);
    };
  }, [mode]);
  useEffect(() => {
    document.documentElement.dataset.theme = theme;
    document.documentElement.dataset.mode = mode;
    document.documentElement.dataset.density = density;
    document.documentElement.dataset.textScale = textScale;
    try {
      localStorage.setItem('m365-theme', theme);
      localStorage.setItem('m365-mode', mode);
      localStorage.setItem('m365-density', density);
      localStorage.setItem('m365-text-scale', textScale);
    } catch {
      // file:// or browser policy can deny access. Keep the current in-memory preferences.
    }
  }, [theme, mode, density, textScale]);
  useEffect(() => {
    try {
      localStorage.setItem(FILTER_KEY, JSON.stringify(filters));
    } catch {}
  }, [filters]);

  // Slash-key to focus search
  useEffect(() => {
    const h = e => {
      if (e.key === '/' && document.activeElement?.tagName !== 'INPUT') {
        e.preventDefault();
        document.querySelector('.search input')?.focus();
      }
    };
    window.addEventListener('keydown', h);
    return () => window.removeEventListener('keydown', h);
  }, []);

  // Scrollspy — main sections
  useEffect(() => {
    const sections = document.querySelectorAll('section.block');
    const obs = new IntersectionObserver(entries => {
      entries.forEach(e => {
        if (e.isIntersecting) setActive(e.target.id);
      });
    }, {
      rootMargin: '-40% 0px -55% 0px'
    });
    sections.forEach(s => obs.observe(s));
    return () => obs.disconnect();
  }, []);

  // Scrollspy — Domain posture sub-sections (drives submenu auto-highlight)
  useEffect(() => {
    const subIds = ['identity-intune', 'identity-sharepoint', 'identity-ad', 'identity-email'];
    const elements = subIds.map(id => document.getElementById(id)).filter(Boolean);
    if (!elements.length) return;
    const obs = new IntersectionObserver(entries => {
      entries.forEach(e => {
        if (e.isIntersecting) setActiveSubsection(e.target.id);
      });
    }, {
      rootMargin: '-30% 0px -60% 0px'
    });
    elements.forEach(el => obs.observe(el));
    return () => obs.disconnect();
  }, []);

  // Counts for filter bar
  const counts = useMemo(() => {
    const c = {
      status: {},
      sequence: {},
      severity: {},
      framework: {},
      domain: {}
    };
    FINDINGS.forEach(f => {
      c.status[f.status] = (c.status[f.status] || 0) + 1;
      c.severity[f.severity] = (c.severity[f.severity] || 0) + 1;
      c.domain[f.domain] = (c.domain[f.domain] || 0) + 1;
      f.frameworks.forEach(fw => c.framework[fw] = (c.framework[fw] || 0) + 1);
      // #898: sequence count for the FilterBar group. Same logic as the
      // column pill: lane → now/soon/later, Pass → done, otherwise no bucket.
      const seq = f.lane || (f.status === 'Pass' ? 'done' : null);
      if (seq) c.sequence[seq] = (c.sequence[seq] || 0) + 1;
    });
    return c;
  }, []);
  const navCounts = {
    total: FINDINGS.length,
    identity: FINDINGS.filter(f => ['Entra ID', 'Conditional Access', 'Enterprise Apps'].includes(f.domain) && f.status === 'Fail').length
  };
  const domainCounts = useMemo(() => {
    const total = {},
      fail = {};
    FINDINGS.forEach(f => {
      total[f.domain] = (total[f.domain] || 0) + 1;
      if (f.status === 'Fail') fail[f.domain] = (fail[f.domain] || 0) + 1;
    });
    return {
      total,
      fail
    };
  }, []);
  const onFrameworkSelect = fw => {
    setFilters(f => ({
      ...f,
      framework: fw ? [fw] : []
    }));
    if (fw) document.getElementById('findings-anchor')?.scrollIntoView({
      behavior: 'smooth',
      block: 'start'
    });
  };
  const onProfileSelect = (fw, nextProfiles) => {
    // Multi-select: nextProfiles is an array (possibly empty for "all cleared").
    // Stay in place visually — chart bars and findings table refresh in the background.
    const arr = Array.isArray(nextProfiles) ? nextProfiles : nextProfiles ? [nextProfiles] : [];
    setFilters(f => ({
      ...f,
      framework: arr.length > 0 && fw ? [fw] : f.framework,
      profile: arr
    }));
  };
  const onDomainJump = d => {
    setFilters(f => ({
      ...f,
      domain: d ? [d] : []
    }));
    if (d) document.getElementById('findings-anchor')?.scrollIntoView({
      behavior: 'smooth',
      block: 'start'
    });
  };
  const onBriefingClick = () => {
    window.scrollTo({
      top: 0,
      behavior: 'smooth'
    });
    setActive('briefing');
    onDomainJump(null);
  };
  const onViewFinding = useCallback(checkId => {
    setFilters({
      status: [],
      sequence: [],
      severity: [],
      framework: [],
      domain: [],
      profile: [],
      area: []
    });
    setSearch('');
    setFocusFinding(checkId);
    document.getElementById('findings-anchor')?.scrollIntoView({
      behavior: 'smooth',
      block: 'start'
    });
  }, []);
  // #963: Briefing tile deep-links.
  const onShowCritical = useCallback(() => {
    setFilters({
      status: [],
      sequence: [],
      severity: ['critical'],
      framework: [],
      domain: [],
      profile: [],
      area: []
    });
    setSearch('');
    document.getElementById('findings-anchor')?.scrollIntoView({
      behavior: 'smooth',
      block: 'start'
    });
  }, []);
  // #1060: a posture tile opens All findings narrowed to exactly its checks.
  // Other filters are cleared so the table count matches the tile's count.
  const onAreaSelect = useCallback(id => {
    setFilters({
      status: [],
      sequence: [],
      severity: [],
      framework: [],
      domain: [],
      profile: [],
      area: id ? [id] : []
    });
    setSearch('');
    document.getElementById('findings-anchor')?.scrollIntoView({
      behavior: 'smooth',
      block: 'start'
    });
  }, []);
  const onShowQuickWins = useCallback(() => {
    // Compact reports have no scoring views; the roadmap lists the same work.
    if (COMPACT) {
      document.getElementById('roadmap')?.scrollIntoView({
        behavior: 'smooth',
        block: 'start'
      });
      return;
    }
    setScoringView('quick-wins');
    document.getElementById('scoring')?.scrollIntoView({
      behavior: 'smooth',
      block: 'start'
    });
  }, []);
  return /*#__PURE__*/React.createElement(EditModeContext.Provider, {
    value: editModeCtx
  }, /*#__PURE__*/React.createElement("div", {
    className: "app"
  }, /*#__PURE__*/React.createElement(Sidebar, {
    active: active,
    activeSubsection: activeSubsection,
    counts: navCounts,
    domainCounts: domainCounts,
    activeDomain: filters.domain.length === 1 ? filters.domain[0] : null,
    onDomainJump: onDomainJump,
    onBriefingClick: onBriefingClick,
    navOpen: navOpen,
    onClose: () => setNavOpen(false)
  }), /*#__PURE__*/React.createElement("main", {
    className: "main"
  }, /*#__PURE__*/React.createElement(Topbar, {
    search: search,
    setSearch: setSearch,
    searchMatches: searchMatches,
    matchIdx: matchIdx,
    onAdvanceMatch: handleAdvanceMatch,
    onRetreatMatch: handleRetreatMatch,
    mode: mode,
    setMode: setMode,
    theme: theme,
    setTheme: setTheme,
    textScale: textScale,
    setTextScale: setTextScale,
    onPrint: () => window.print(),
    onTweaks: () => setShowTweaks(s => !s),
    onHamburger: () => setNavOpen(o => !o),
    editMode: editMode,
    onEditToggle: () => setEditMode(e => !e),
    onFinalize: handleFinalize,
    onReset: handleResetAll,
    hiddenCount: hiddenFindings.size + hiddenElements.size
  }), /*#__PURE__*/React.createElement(CollectionStatus, null), COMPACT && /*#__PURE__*/React.createElement(CompactNotice, null), /*#__PURE__*/React.createElement(Briefing, {
    onViewFinding: onViewFinding,
    onShowCritical: onShowCritical,
    onShowQuickWins: onShowQuickWins
  }), !COMPACT && /*#__PURE__*/React.createElement(Overview, null), !COMPACT && /*#__PURE__*/React.createElement(Posture, {
    onAreaSelect: onAreaSelect
  }), /*#__PURE__*/React.createElement(CriticalExposureBlock, null), /*#__PURE__*/React.createElement(IndicatorBlock, null), !COMPACT && /*#__PURE__*/React.createElement(ScoringViews, {
    view: scoringView,
    setView: setScoringView
  }), !COMPACT && /*#__PURE__*/React.createElement(TrendChart, null), !COMPACT && /*#__PURE__*/React.createElement(FrameworkQuilt, {
    onSelect: onFrameworkSelect,
    selected: filters.framework[0],
    onProfileSelect: onProfileSelect,
    activeProfiles: filters.profile || []
  }), !COMPACT && /*#__PURE__*/React.createElement(DomainRollup, {
    onJump: onDomainJump
  }), /*#__PURE__*/React.createElement(AssessorWorkflow, {
    editMode: editMode
  }), /*#__PURE__*/React.createElement("div", {
    id: "findings-anchor"
  }), /*#__PURE__*/React.createElement("div", {
    style: {
      marginTop: 20
    }
  }), /*#__PURE__*/React.createElement(FilterBar, {
    filters: filters,
    setFilters: setFilters,
    counts: counts,
    total: FINDINGS.length,
    search: search,
    setSearch: setSearch,
    inFindings: active === 'findings'
  }), /*#__PURE__*/React.createElement(FindingsTable, {
    filters: filters,
    search: search,
    focusFinding: focusFinding,
    onFocusClear: () => setFocusFinding(null),
    onMatchesChange: setSearchMatches,
    editMode: editMode,
    hiddenFindings: hiddenFindings,
    onHide: toggleHideFinding,
    onRestoreAll: restoreAllFindings
  }), /*#__PURE__*/React.createElement(Roadmap, {
    onViewFinding: onViewFinding,
    editMode: editMode,
    hiddenFindings: hiddenFindings,
    roadmapOverrides: roadmapOverrides,
    onRoadmapChange: setRoadmapOverrides
  }), !COMPACT && /*#__PURE__*/React.createElement(Appendix, null), !D.whiteLabel && /*#__PURE__*/React.createElement("div", {
    style: {
      textAlign: 'center',
      padding: '30px 0 10px',
      fontSize: 12,
      color: 'var(--muted)',
      fontFamily: 'var(--font-mono)',
      letterSpacing: '.06em',
      display: 'flex',
      alignItems: 'center',
      justifyContent: 'center',
      gap: 16
    }
  }, /*#__PURE__*/React.createElement("a", {
    href: "https://github.com/Galvnyz/M365-Assess",
    target: "_blank",
    rel: "noreferrer",
    style: {
      color: 'inherit',
      textDecoration: 'underline',
      textUnderlineOffset: 3
    }
  }, "M365 ASSESS"), ' · READ-ONLY SECURITY ASSESSMENT · ', /*#__PURE__*/React.createElement("a", {
    href: "https://galvnyz.com",
    target: "_blank",
    rel: "noreferrer",
    style: {
      color: 'inherit',
      textDecoration: 'underline',
      textUnderlineOffset: 3
    }
  }, "GALVNYZ"), /*#__PURE__*/React.createElement("button", {
    className: 'edit-mode-toggle' + (editMode ? ' active' : ''),
    onClick: () => setEditMode(e => !e),
    title: "Toggle edit mode"
  }, "✎"))), showTweaks && /*#__PURE__*/React.createElement(TweaksPanel, {
    onClose: () => setShowTweaks(false),
    theme: theme,
    setTheme: setTheme,
    mode: mode,
    setMode: setMode,
    density: density,
    setDensity: setDensity
  })));
}
const root = ReactDOM.createRoot(document.getElementById('root'));
root.render(/*#__PURE__*/React.createElement(App, null));
