// The candidate reads a snapshot. Collected values, current decisions and local
// visibility/lane choices are distinct, even when a working copy is reopened.
const ReportModel = (() => {
  const statuses = ['Pass', 'Fail', 'Warning', 'Review', 'Info', 'Skipped', 'Unknown', 'NotApplicable', 'NotLicensed'];
  const lanes = ['now', 'soon', 'later'];
  const empty = Object.freeze([]);
  const list = value => Array.isArray(value) ? value : empty;
  const snapshots = new WeakSet();
  const eligible = status => ['Fail', 'Warning', 'Review'].includes(status);
  const hunt = row => row.isIndicator === true || /^IOC-/i.test(row.checkId);
  const nonblank = s => typeof s === 'string' && !!s.trim();

  // Preserve unknown JSON, including false, zero, null and empty collections.
  // Never freeze window.REPORT_DATA itself. Reuse the snapshot on subsequent edits.
  function snapshot(input) {
    if (!input || typeof input !== 'object' || snapshots.has(input)) return input;
    const copy = Array.isArray(input) ? input.map(snapshot) : Object.fromEntries(Object.entries(input).map(([key, value]) => [key, snapshot(value)]));
    snapshots.add(copy);
    return Object.freeze(copy);
  }
  function group(rows, keyOf) {
    const groups = new Map();
    for (const row of rows) {
      const key = keyOf(row);
      if (!groups.has(key)) groups.set(key, []);
      groups.get(key).push(row);
    }
    for (const values of groups.values()) Object.freeze(values);
    return key => groups.get(key) || empty;
  }
  function ratio(numerator, denominator) {
    return Object.freeze({
      numerator,
      denominator,
      percent: denominator ? Math.round(100 * numerator / denominator) : null
    });
  }
  function summarize(rows) {
    const counts = Object.fromEntries(statuses.map(s => [s, 0]));
    const laneCounts = {
      now: 0,
      soon: 0,
      later: 0
    };
    let total = 0,
      other = 0,
      open = 0;
    for (const row of rows) {
      if (hunt(row)) continue;
      total++;
      if (Object.hasOwn(counts, row.status)) counts[row.status]++;else other++;
      if (eligible(row.status) && row.actionable !== false) {
        open++;
        const lane = row.effectiveLane ?? row.lane;
        laneCounts[lanes.includes(lane) ? lane : 'later']++;
      }
    }
    const scored = counts.Pass + counts.Fail + counts.Warning;
    const unavailable = counts.Unknown + counts.Skipped + counts.NotLicensed;
    return Object.freeze({
      total,
      other,
      scored,
      counts: Object.freeze(counts),
      unavailable,
      unassessed: unavailable + counts.NotApplicable,
      observed: ratio(counts.Pass, scored),
      readiness: ratio(counts.Pass, scored + counts.Review),
      open,
      lanes: Object.freeze(laneCounts)
    });
  }

  // Reproduce Add-AssessmentDecisions scope. Sub-numbers may move, and the
  // exact setting (including case) is required even when checkId is unique.
  function scope(row) {
    return JSON.stringify([String(row.checkId).replace(/\.\d+$/, '').toUpperCase(), row.setting]);
  }
  function assess(data, observations, document, asOf) {
    const matches = group(observations, scope);
    const decisions = list(document?.decisions).filter(d => d && typeof d === 'object');
    const byScope = group(decisions, d => scope(d).toUpperCase());
    const tenant = list(data.tenant)[0]?.TenantId;
    // Like Import-AssessmentFolderDecisions, an embedded sidecar from a run
    // without the Tenant section was already validated by the orchestrator.
    const validTenant = /^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(document?.tenantId) && (tenant ? String(tenant).toLowerCase() === document.tenantId.toLowerCase() : document === data.assessmentDecisions);
    const now = asOf instanceof Date ? asOf.getTime() : typeof asOf === 'number' ? asOf : Date.parse(asOf);
    function state(d) {
      const found = matches(scope(d));
      if (!found.length) return 'Unmatched';
      if (found.length !== 1 || byScope(scope(d).toUpperCase()).length !== 1) return 'Ambiguous';
      const row = found[0];
      const from = Date.parse(d.approvedAt),
        until = Date.parse(d.expiresAt);
      if (!validTenant || document.schemaVersion !== '1.0' || !Number.isFinite(now) || !(until > from) || !/^[A-Z][A-Z0-9-]+$/.test(d.checkId) || typeof d.observedValue !== 'string' || ![d.setting, d.approvedBy, d.justification, d.evidence].every(nonblank)) return 'Ineligible';
      if (until <= now) return 'Expired';
      if (from > now) return 'Future';
      if (d.type === 'ManualAttestation') return row.status === 'Review' ? 'Active' : 'Ineligible';
      if (d.type !== 'AcceptedRisk') return 'Ineligible';
      if (!['Fail', 'Warning'].includes(row.status) || String(row.current ?? '') !== d.observedValue) return 'EvidenceChanged';
      return 'Active';
    }
    return Object.freeze(decisions.map(d => Object.freeze({
      ...d,
      state: state(d)
    })));
  }

  // Validate both directions before exposing a link. Multiple claims on a
  // source or destination must never resolve to the first row by accident.
  function catalog(data, warnings) {
    const extras = data.reportExtras;
    const supported = extras?.schemaVersion === '1.0';
    if (extras && !supported) warnings.push('Source metadata version is unsupported. Showing embedded observations.');
    const sources = supported ? list(extras.sources) : empty;
    const refs = supported ? list(extras.references) : empty;
    const sourceGroup = group(sources, s => s?.sourceId);
    const fileGroup = group(sources, s => String(s?.fileName).toLowerCase());
    const reportGroup = group(refs, r => r?.kind + ':' + r?.index);
    const recordGroup = group(refs, r => r?.sourceId + ':' + r?.ordinal);
    const links = new Map();
    for (const ref of refs) {
      if (!ref || !['findings', 'indicators'].includes(ref.kind) || !Number.isSafeInteger(ref.index)) continue;
      const row = list(data[ref.kind])[ref.index];
      const destination = ref.kind + ':' + ref.index;
      const sourcesForId = sourceGroup(ref.sourceId);
      const source = sourcesForId[0];
      if (!row || !source || sourcesForId.length !== 1 || source.availability !== 'Available' || typeof ref.sourceId !== 'string' || !/^s[1-9]\d*$/.test(ref.sourceId) || typeof source.fileName !== 'string' || !/^[^\\/:*?"<>|\x00-\x1f]+\.csv$/i.test(source.fileName) || fileGroup(source.fileName.toLowerCase()).length !== 1 || reportGroup(destination).length !== 1 || recordGroup(ref.sourceId + ':' + ref.ordinal).length !== 1 || !Number.isSafeInteger(source.rowCount) || !Number.isSafeInteger(ref.ordinal) || ref.ordinal < 1 || ref.ordinal > source.rowCount || !nonblank(row.checkId) || ref.checkId !== row.checkId || ref.setting !== row.setting) continue;
      links.set(destination, Object.freeze({
        sourceId: ref.sourceId,
        fileName: source.fileName,
        ordinal: ref.ordinal
      }));
    }
    if (links.size !== refs.length) warnings.push('Some record links are ambiguous or stale. Check the original sources.');
    return {
      sources,
      links
    };
  }
  function completeness(data, totals, sources, warnings) {
    const collection = data.collection;
    const collectors = list(collection?.collectors);
    const incomplete = collectors.filter(c => c?.Status !== 'Complete' || c.Error).length;
    const incompleteCollectors = Math.max(incomplete, Number(collection?.incompleteCollectors) || 0);
    const missing = sources.some(s => !['Available', 'Excluded'].includes(s?.availability));
    if (missing) warnings.push('Some source files could not be read or contained no records.');
    if (totals.other) warnings.push('Unrecognized result statuses are preserved outside the scored population.');
    let state = collection?.state === 'Complete' && collectors.length ? 'Complete' : 'Unspecified';
    if (collection?.state === 'Incomplete' || incompleteCollectors || missing || totals.other || totals.unavailable || collection?.unavailableFindings > 0) state = 'Incomplete';
    return Object.freeze({
      ...collection,
      collectors,
      state,
      incompleteCollectors,
      unavailableFindings: totals.unavailable
    });
  }
  function create(input, {
    overrides = {},
    decisions,
    asOf = Date.now()
  } = {}) {
    const data = snapshot(input ?? {});
    const warnings = [];
    const {
      sources,
      links
    } = catalog(data, warnings);
    const document = decisions === undefined ? data.assessmentDecisions : snapshot(decisions);
    const observations = [...list(data.findings), ...list(data.indicators)].filter(Boolean);
    const reviewed = assess(data, observations, document, asOf);
    const byScope = group(reviewed, scope);
    const hidden = new Set(list(overrides?.hiddenFindings));
    const moves = overrides?.roadmapOverrides || {};
    const byId = new Map(),
      frameworks = new Map();
    const findings = [],
      indicators = [];
    for (const kind of ['findings', 'indicators']) {
      for (const [index, raw] of list(data[kind]).entries()) {
        if (!raw || typeof raw !== 'object') {
          warnings.push('An unreadable observation remains in the original payload.');
          continue;
        }
        const isIndicator = kind === 'indicators' || hunt(raw);
        const sourceRef = links.get(kind + ':' + index) || null;
        // Fallback is the occurrence in the original collection, before sorting,
        // filtering or routing. Never use it to correlate different assessments.
        const instanceId = sourceRef ? sourceRef.sourceId + '-r' + sourceRef.ordinal : 'g' + kind[0] + '-' + (index + 1);
        const decision = byScope(scope(raw))[0] || null;
        const actionable = !isIndicator && eligible(raw.status) && decision?.state !== 'Active';
        const moved = Object.hasOwn(moves, instanceId) ? moves[instanceId] : moves[raw.checkId];
        const effectiveLane = lanes.includes(moved) ? moved : lanes.includes(raw.lane) ? raw.lane : 'later';
        const row = Object.freeze({
          ...raw,
          raw,
          instanceId,
          isIndicator,
          sourceRef,
          actionable,
          decision,
          effectiveLane,
          hidden: hidden.has(instanceId) || hidden.has(raw.checkId)
        });
        byId.set(instanceId, row);
        if (isIndicator) {
          indicators.push(row);
          continue;
        }
        findings.push(row);
        for (const id of new Set([...list(raw.frameworks), ...Object.keys(raw.fwMeta ?? {})])) {
          if (!nonblank(id)) continue;
          if (!frameworks.has(id)) frameworks.set(id, []);
          frameworks.get(id).push(row);
        }
      }
    }
    for (const matches of frameworks.values()) Object.freeze(matches);
    const totals = summarize(findings);
    const collection = completeness(data, totals, sources, warnings);
    return Object.freeze({
      data,
      totals,
      sources,
      collection,
      decisions: reviewed,
      warnings: Object.freeze(warnings),
      findings: Object.freeze(findings),
      indicators: Object.freeze(indicators),
      open: Object.freeze(findings.filter(row => row.actionable)),
      get: id => byId.get(id),
      byRecord: (sourceId, ordinal) => byId.get(sourceId + '-r' + ordinal),
      byCheck: group(byId.values(), row => row.checkId),
      byFramework: id => frameworks.get(id) || empty,
      byDomain: group(findings, row => row.domain),
      byStatus: group(findings, row => row.status)
    });
  }
  return Object.freeze({
    create,
    summarize
  });
})();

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

/* global React, ReactDOM, ReportModel */
const {
  useState,
  useMemo,
  useRef,
  useEffect,
  useLayoutEffect,
  useCallback
} = React;
const reportViews = Object.create(null);
reportViews.areas = model => PT_TILE_DEFS.map(({
  id,
  label
}) => ({
  id,
  label,
  ids: model.findings.filter(row => ptTileHasCheck(id, row.checkId)).map(row => row.instanceId)
}));
const pageLabels = {
  briefing: 'Briefing',
  actions: 'Actions',
  explore: 'Explore',
  compliance: 'Compliance',
  changes: 'Changes',
  assessment: 'Assessment'
};
const reportTabs = ['finding', 'evidence', 'mappings', 'history'];
const appearance = window.reportAppearance;
const reportTitle = document.title;
const iconPaths = {
  search: 'M17 10a7 7 0 1 1-14 0 7 7 0 0 1 14 0M15 15l6 6',
  settings: 'M3 6h4m4 0h10M3 12h10m4 0h4M3 18h4m4 0h10M7 4h4v4H7zM13 10h4v4h-4zM7 16h4v4H7z',
  close: 'M6 6l12 12M6 18L18 6',
  print: 'M6 8V3h12v5M6 17H3V8h18v9h-3M6 14h12v7H6zM17 11h1',
  back: 'M11 5l-7 7 7 7M4 12h16',
  forward: 'M13 5l7 7-7 7M4 12h16',
  clock: 'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M12 6v6l4 2',
  lock: 'M5 10h14v11H5zM8 10V7a4 4 0 0 1 8 0v3M12 14v3'
};
function ShellIcon({
  name,
  size = 18
}) {
  return /*#__PURE__*/React.createElement("svg", {
    width: size,
    height: size,
    viewBox: "0 0 24 24",
    "aria-hidden": "true",
    fill: "none",
    stroke: "currentColor",
    strokeWidth: "1.8",
    strokeLinecap: "round",
    strokeLinejoin: "round"
  }, /*#__PURE__*/React.createElement("path", {
    d: iconPaths[name]
  }));
}
const columnIds = ['status', 'finding', 'domain', 'controlId', 'checkId', 'sequence', 'severity', 'frameworks'];
const filterKeys = ['status', 'sequence', 'severity', 'framework', 'domain', 'profile', 'area', 'effort'];
const validStrings = values => Array.isArray(values) ? [...new Set(values.filter(v => typeof v === 'string' && v && v.length < 512))] : [];
function tableSettings(saved = {}) {
  const colOrder = validStrings(saved?.colOrder).filter(id => columnIds.includes(id));
  const sort = saved?.sort;
  return {
    filters: Object.fromEntries(filterKeys.map(key => [key, validStrings(saved?.filters?.[key])])),
    sort: columnIds.includes(sort?.key) && ['asc', 'desc'].includes(sort?.dir) ? {
      key: sort.key,
      dir: sort.dir
    } : null,
    colWidths: Object.fromEntries(columnIds.flatMap(id => {
      const px = saved?.colWidths?.[id];
      return Number.isFinite(px) && px >= 32 && px <= 2000 ? [[id, px]] : [];
    })),
    colHidden: validStrings(saved?.colHidden ?? ['checkId', 'frameworks']).filter(id => columnIds.includes(id) && id !== 'finding'),
    colOrder: [...colOrder, ...columnIds.filter(id => !colOrder.includes(id))]
  };
}
function getPreferences(tenantId) {
  const parse = key => {
    try {
      return JSON.parse(appearance.read(key));
    } catch {
      return null;
    }
  };
  const old = key => tenantId ? parse(key + '-' + tenantId) : null;
  return {
    ...appearance.initial,
    ...tableSettings(old('report-table') || {
      filters: old('m365-filters'),
      colOrder: old('m365-col-order'),
      colWidths: old('m365-col-widths'),
      sort: old('m365-findings-sort')
    })
  };
}
function usePreferences(tenantId) {
  const [preferences, update] = useState(() => getPreferences(tenantId));
  const [temporary, setTemporary] = useState(false);
  const changed = useRef(false);
  const setPreferences = useCallback(next => {
    changed.current = true;
    update(prev => ({
      ...prev,
      ...(typeof next === 'function' ? next(prev) : next)
    }));
  }, []);
  useLayoutEffect(() => {
    appearance.apply(preferences);
    if (!changed.current) return;
    const {
      mode,
      density,
      scale
    } = preferences;
    const saved = [appearance.store('report-appearance', mode), appearance.store('report-density', density), appearance.store('report-scale', scale), !tenantId || appearance.store('report-table-' + tenantId, JSON.stringify(tableSettings(preferences)))];
    setTemporary(!saved.every(Boolean));
  }, [preferences, tenantId]);
  return {
    preferences,
    setPreferences,
    temporary
  };
}
function AppearancePanel({
  preferences,
  setPreferences,
  temporary
}) {
  const field = (label, key, options) => /*#__PURE__*/React.createElement("label", {
    className: "display-option"
  }, label, /*#__PURE__*/React.createElement("select", {
    "aria-label": label,
    value: preferences[key],
    onChange: e => setPreferences({
      [key]: e.target.value
    })
  }, Object.entries(options).map(([id, text]) => /*#__PURE__*/React.createElement("option", {
    key: id,
    value: id
  }, text))));
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("h2", null, "Appearance and preferences"), field('Appearance', 'mode', {
    light: 'Light',
    dark: 'Dark',
    system: 'System',
    contrast: 'High contrast'
  }), field('Density', 'density', {
    compact: 'Compact',
    comfort: 'Comfortable'
  }), field('Text size', 'scale', {
    normal: 'Normal',
    large: 'Large',
    xlarge: 'Extra large'
  }), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => setPreferences(appearance.defaults)
  }, "Reset appearance"), temporary && /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, "Browser storage is blocked. Changes apply until you close this report."));
}

// Native modal behavior keeps background content inert. The keyboard loop also
// covers environments that implement dialog display without native focus trapping.
function ReportDialog({
  name,
  close,
  children,
  drawer = false
}) {
  const dialog = useRef(null);
  useLayoutEffect(() => {
    const el = dialog.current;
    if (el.showModal) el.showModal();else el.setAttribute('open', '');
    (el.querySelector('[data-initial-focus]') || el.querySelector('button')).focus();
    return () => el.close?.();
  }, []);
  function keyboard(e) {
    if (e.key === 'Escape') {
      e.preventDefault();
      close();
      return;
    }
    if (e.key !== 'Tab') return;
    const nodes = [...dialog.current.querySelectorAll('button, a[href], input, select, textarea, summary, [tabindex]')].filter(el => el.tabIndex >= 0 && !el.disabled && !el.closest('[hidden], [inert]') && el.getClientRects().length);
    if (!nodes.length) return;
    const index = nodes.indexOf(document.activeElement);
    if (index === -1 || (e.shiftKey ? index === 0 : index === nodes.length - 1)) {
      e.preventDefault();
      nodes[e.shiftKey ? nodes.length - 1 : 0].focus();
    }
  }
  return /*#__PURE__*/React.createElement("dialog", {
    ref: dialog,
    className: drawer ? 'shell-dialog drawer' : 'shell-dialog',
    "aria-label": name,
    "aria-modal": "true",
    onKeyDown: keyboard,
    onCancel: e => {
      e.preventDefault();
      close();
    },
    onClick: e => {
      if (e.target === dialog.current) close();
    }
  }, /*#__PURE__*/React.createElement("div", {
    className: "dialog-inner"
  }, /*#__PURE__*/React.createElement("button", {
    "aria-label": "Close",
    className: "icon-button dialog-close",
    onClick: close
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "close"
  })), children));
}

// Read-only index for partial builds. Registering a complete view replaces
// this route without changing navigation, links or keyboard behavior.
function ResultIndex({
  rows,
  openFinding,
  route,
  navigate
}) {
  const ids = rows.map(r => r.instanceId);
  const page = Math.max(0, Math.min(route.page || 0, Math.ceil(rows.length / 25) - 1));
  const move = delta => navigate(route.view, {
    ...route,
    page: page + delta
  }, true);
  return rows.length ? /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "result-index"
  }, rows.slice(page * 25, (page + 1) * 25).map(row => /*#__PURE__*/React.createElement("button", {
    className: "result-line",
    key: row.instanceId,
    onClick: () => openFinding(row.instanceId, 'finding', ids)
  }, /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("strong", null, row.setting || row.checkId), /*#__PURE__*/React.createElement("small", null, [row.checkId, row.domain, row.instanceId].filter(Boolean).join(' · '))), /*#__PURE__*/React.createElement("span", null, row.status), /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward",
    size: 15
  })))), rows.length > 25 && /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: !page,
    onClick: () => move(-1)
  }, "Previous"), page + 1, " of ", Math.ceil(rows.length / 25), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: (page + 1) * 25 >= rows.length,
    onClick: () => move(1)
  }, "Next"))) : /*#__PURE__*/React.createElement("p", null, "No results in this scope.");
}
function FindingChoices(props) {
  const rows = props.route.choices.map(props.model.get).filter(Boolean);
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("h1", null, rows.length ? 'Choose a matching observation' : 'No matching observation'), rows.length ? /*#__PURE__*/React.createElement(ResultIndex, {
    ...props,
    rows: rows
  }) : /*#__PURE__*/React.createElement("p", null, "This link does not match a result in this report."), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => props.navigate('explore')
  }, "Explore all findings"));
}
function ReportIndex(props) {
  const {
    model,
    route,
    navigate
  } = props;
  const {
    view
  } = route;
  const scope = route.ids && new Set(route.ids);
  const rows = view === 'actions' ? model.open.filter(row => !route.lane || row.effectiveLane === route.lane) : model.findings.filter(row => !scope || scope.has(row.instanceId));
  const {
    data,
    totals,
    collection
  } = model;
  const names = (data.headlineFrameworks || []).map(id => data.frameworks?.find(f => f.id === id)?.full || id);
  return /*#__PURE__*/React.createElement("section", {
    className: "index-page"
  }, view === 'briefing' ? /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("p", {
    className: "eyebrow"
  }, "Executive briefing"), /*#__PURE__*/React.createElement("h1", null, totals.total, " assessment results"), /*#__PURE__*/React.createElement("p", null, totals.observed.denominator ? totals.observed.numerator + ' of ' + totals.observed.denominator + ' scored checks passed.' : 'No scored checks.'), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn primary",
    onClick: () => navigate('actions')
  }, "Open actions (", model.open.length, ") ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward"
  })), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('explore')
  }, "Explore all findings")), /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, /*#__PURE__*/React.createElement("h2", null, "Collection · ", collection.state), /*#__PURE__*/React.createElement("p", null, data.collection?.scope), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('assessment')
  }, "Review coverage")), names.length > 0 && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('compliance')
  }, names.join(' · ')), model.indicators.length > 0 && /*#__PURE__*/React.createElement("section", {
    id: "compromise-indicators"
  }, /*#__PURE__*/React.createElement("h2", null, "Compromise indicators"), /*#__PURE__*/React.createElement(ResultIndex, {
    ...props,
    rows: model.indicators
  }))) : /*#__PURE__*/React.createElement("h1", null, route.title || pageLabels[view]), ['explore', 'actions'].includes(view) && /*#__PURE__*/React.createElement(ResultIndex, {
    ...props,
    rows: rows.filter(row => !row.hidden)
  }), view === 'assessment' && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("h2", null, "Collection · ", collection.state), /*#__PURE__*/React.createElement("p", null, data.collection?.scope), (data.collection?.collectors || []).map((item, i) => /*#__PURE__*/React.createElement("details", {
    className: "card",
    key: i
  }, /*#__PURE__*/React.createElement("summary", null, item.Collector || item.Section, " · ", item.Status), /*#__PURE__*/React.createElement("p", null, item.Items, " records"), item.Error && /*#__PURE__*/React.createElement("p", null, item.Error))), /*#__PURE__*/React.createElement("details", {
    className: "card",
    id: "permissions",
    open: route.tab === 'permissions'
  }, /*#__PURE__*/React.createElement("summary", null, "Missing permissions"), /*#__PURE__*/React.createElement("p", null, data.permissions?.missing?.join(', ') || 'No missing permissions recorded.'))), view === 'compliance' && ((data.frameworks || []).length ? data.frameworks.map(fw => /*#__PURE__*/React.createElement("button", {
    className: "result-line",
    key: fw.id,
    onClick: () => navigate('explore', {
      title: fw.full,
      ids: model.byFramework(fw.id).map(r => r.instanceId)
    })
  }, /*#__PURE__*/React.createElement("strong", null, fw.full || fw.id), /*#__PURE__*/React.createElement("span", null, model.byFramework(fw.id).length), /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward"
  }))) : /*#__PURE__*/React.createElement("p", null, "No frameworks recorded.")), view === 'changes' && (data.trendOptIn && data.trendData?.length >= 2 ? data.trendData.map((s, i) => /*#__PURE__*/React.createElement("p", {
    key: i
  }, s.label || s.savedAt, " · ", s.total, " results")) : /*#__PURE__*/React.createElement("p", null, data.trendOptIn ? 'At least two snapshots are required for a trend.' : 'Trend display was not requested.')));
}
function FindingSummary(props) {
  const {
    row,
    tab,
    selectTab,
    copyLink
  } = props;
  const Mapping = reportViews.mappings;
  const History = reportViews.history;
  return /*#__PURE__*/React.createElement("div", {
    className: "index-page"
  }, /*#__PURE__*/React.createElement("p", {
    className: "eyebrow"
  }, row.domain, " · ", row.checkId), /*#__PURE__*/React.createElement("h2", null, row.setting || row.checkId), /*#__PURE__*/React.createElement("div", {
    className: "tabs"
  }, reportTabs.map(key => /*#__PURE__*/React.createElement("button", {
    key: key,
    "aria-pressed": tab === key,
    onClick: () => selectTab(key)
  }, key[0].toUpperCase() + key.slice(1)))), tab === 'finding' && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("strong", null, row.status), /*#__PURE__*/React.createElement("p", null, row.remediation)), tab === 'evidence' && /*#__PURE__*/React.createElement(React.Fragment, null, row.sourceRef && /*#__PURE__*/React.createElement("p", null, row.sourceRef.fileName, " · record ", row.sourceRef.ordinal), /*#__PURE__*/React.createElement("h3", null, "Observed value"), /*#__PURE__*/React.createElement("p", null, String(row.current ?? 'Unavailable')), /*#__PURE__*/React.createElement("h3", null, "Expected value"), /*#__PURE__*/React.createElement("p", null, String(row.recommended ?? 'Unavailable'))), tab === 'mappings' && (Mapping ? /*#__PURE__*/React.createElement(Mapping, props) : /*#__PURE__*/React.createElement("p", null, row.frameworks?.join(', ') || 'No mappings recorded.')), tab === 'history' && (History ? /*#__PURE__*/React.createElement(History, props) : /*#__PURE__*/React.createElement("p", null, "No individual history recorded.")), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => copyLink(tab)
  }, "Copy link"));
}
const oldSections = {
  brief: 'briefing',
  overview: 'briefing',
  posture: 'briefing',
  scoring: 'briefing',
  'critical-exposure': 'briefing',
  'compromise-indicators': 'briefing',
  findings: 'explore',
  'findings-anchor': 'explore',
  identity: 'explore',
  roadmap: 'actions',
  'roadmap-now': 'actions',
  'roadmap-next': 'actions',
  'roadmap-later': 'actions',
  frameworks: 'compliance',
  appendix: 'assessment',
  permissions: 'assessment',
  'identity-intune': 'assessment',
  'identity-sharepoint': 'assessment',
  'identity-ad': 'assessment',
  'identity-email': 'assessment',
  decisions: 'assessment'
};
function findingHash(model, row, tab) {
  if (['finding', 'evidence'].includes(tab) && /^[A-Z0-9.-]+$/.test(row.checkId) && model.byCheck(row.checkId).length === 1) {
    return '#' + (tab === 'finding' ? 'check' : tab) + '/' + row.checkId;
  }
  return '#instance/' + encodeURIComponent(row.instanceId) + '/' + tab;
}
function parseReportHash(model) {
  const start = model.data.reportExtras?.run?.compact ? 'explore' : 'briefing';
  const [raw, query] = location.hash.slice(1).split('?');
  const [name, token, segment] = raw.split('/');
  const params = new URLSearchParams(query);
  const legacy = Object.hasOwn(oldSections, name);
  const view = Object.hasOwn(pageLabels, name) ? name : legacy ? oldSections[name] : start;
  const route = {
    view
  };
  if (legacy) route.anchor = name;
  if (name.startsWith('roadmap-')) route.lane = name === 'roadmap-next' ? 'soon' : name.slice(8);
  if (['permissions', 'decisions'].includes(name)) route.tab = name;
  if (name.startsWith('identity-') || name === 'appendix') route.tab = 'tenant';
  const direct = ['check', 'evidence', 'instance'].includes(name);
  if (!direct && !params.has('check') && !name.startsWith('finding-row-')) return route;
  route.view = direct || name.startsWith('finding-row-') ? 'explore' : view;
  let id;
  try {
    id = direct ? decodeURIComponent(token || '') : params.get('check');
  } catch {
    id = '';
  }
  const tab = name === 'evidence' ? 'evidence' : segment || params.get('tab');
  const exact = (name === 'instance' || !direct) && model.get(id);
  const rows = name.startsWith('finding-row-') ? model.findings.filter(row => name === 'finding-row-' + row.checkId?.replace(/[^a-zA-Z0-9]/g, '-')) : exact ? [exact] : name === 'instance' || !id ? [] : model.byCheck(id);
  if (rows.length === 1) return {
    ...route,
    drawer: rows[0].instanceId,
    drawerTab: reportTabs.includes(tab) ? tab : 'finding'
  };
  return {
    ...route,
    view: 'explore',
    choices: rows.map(row => row.instanceId)
  };
}
function rememberFocus() {
  const active = document.activeElement;
  const elements = () => [...document.querySelectorAll('button,a[href],input,select,summary,[tabindex]')];
  const index = elements().indexOf(active);
  return () => {
    const candidate = active?.isConnected ? active : elements()[index];
    if (candidate && candidate.tagName === active.tagName && candidate.textContent === active.textContent) {
      candidate.focus({
        preventScroll: true
      });
    } else document.getElementById('report-content')?.focus({
      preventScroll: true
    });
  };
}

// The address contains only a view or stable check reference. Browser history
// stores an index, never a search term, filter, or source value. Rich navigation
// state lives only as long as this report is open.
function useReportNavigation(model) {
  const [route, setRoute] = useState(() => parseReportHash(model));
  const entries = useRef([{
    route
  }]);
  const at = useRef(0);
  const pending = useRef(null);
  const historyOk = useRef(true);
  const current = () => entries.current[at.current];
  const stash = () => Object.assign(current(), {
    focus: rememberFocus(),
    y: window.scrollY
  });
  const address = r => r.drawer ? findingHash(model, model.get(r.drawer), r.drawerTab) : '#' + r.view;
  function write(replace, hash) {
    try {
      history[replace ? 'replaceState' : 'pushState']({
        reportPage: at.current
      }, '', hash);
      current().hash = location.hash;
    } catch {
      // Some file: origins reject History API URL writes even for fragments.
      // Change the fragment first, then annotate that entry without a URL.
      try {
        if (location.hash !== hash) {
          if (replace) location.replace(hash);else location.hash = hash;
        } else if (!replace) history.pushState(null, '');
        history.replaceState({
          reportPage: at.current
        }, '');
        current().hash = location.hash;
      } catch {
        historyOk.current = false;
      }
    }
  }
  function restore(index) {
    at.current = index;
    pending.current = current();
    setRoute(current().route);
  }
  useLayoutEffect(() => {
    if ('scrollRestoration' in history) history.scrollRestoration = 'manual';
    write(true, location.hash || address(current().route));
    function backForward() {
      const index = history.state?.reportPage;
      if (current()?.hash === location.hash && index === at.current) return;
      stash();
      if (Number.isInteger(index) && entries.current[index]?.hash === location.hash) restore(index);else {
        const next = {
          route: parseReportHash(model)
        };
        entries.current.splice(++at.current, Infinity, next);
        write(true, location.hash || address(next.route));
        restore(at.current);
      }
    }
    window.addEventListener('popstate', backForward);
    window.addEventListener('hashchange', backForward);
    return () => {
      window.removeEventListener('popstate', backForward);
      window.removeEventListener('hashchange', backForward);
    };
  }, []);
  useLayoutEffect(() => {
    const next = pending.current;
    pending.current = null;
    if (!next || route.drawer && !next.focus) return;
    if (next.focus) next.focus();else document.getElementById('report-content')?.focus({
      preventScroll: true
    });
    if (next.y !== undefined && next.y !== window.scrollY) window.scrollTo(0, next.y);
  }, [route]);
  function navigate(view, state = {}, replace = false) {
    if (!Object.hasOwn(pageLabels, view)) return;
    const next = {
      route: {
        ...state,
        view
      }
    };
    if (replace) entries.current[at.current] = next;else {
      stash();
      entries.current.splice(++at.current, Infinity, next);
    }
    if (!replace || view !== route.view) pending.current = {
      y: 0
    };
    write(replace, address(next.route));
    setRoute(next.route);
  }
  function back() {
    if (!at.current) return;
    if (historyOk.current) history.back();else {
      stash();
      restore(at.current - 1);
    }
  }
  function openFinding(id, tab = 'finding', ids = []) {
    if (!model.get(id)) return;
    navigate(route.view, {
      ...route,
      drawer: id,
      drawerTab: reportTabs.includes(tab) ? tab : 'finding',
      drawerIds: ids
    }, !!route.drawer);
  }
  function close() {
    if (at.current) back();else navigate(route.view, {}, true);
  }
  return {
    route,
    navigate,
    openFinding,
    back,
    close,
    canGoBack: at.current > 0
  };
}
function searchIndex(model) {
  const pages = Object.entries(pageLabels).map(([view, label]) => ({
    view,
    label,
    text: label.toLowerCase()
  }));
  const results = [...model.findings, ...model.indicators].filter(row => !row.hidden).map(row => ({
    row,
    label: row.setting || row.checkId,
    text: [row.checkId, row.setting, row.status, row.domain, row.current, row.recommended, row.severity, row.remediation, (row.frameworks || []).join(' '), ...Object.values(row.fwMeta || {}).map(meta => meta?.controlId)].join(' ').toLowerCase()
  }));
  return [...pages, ...results];
}
function ReportSearch({
  model,
  navigate,
  openFinding,
  dismiss
}) {
  const [query, setQuery] = useState('');
  const [cursor, setCursor] = useState(0);
  const index = useMemo(() => searchIndex(model), [model]);
  const matches = useMemo(() => {
    const words = query.toLowerCase().trim().split(/\s+/);
    return index.filter(result => words.every(word => result.text.includes(word)));
  }, [index, query]);
  const count = matches.length;
  const start = Math.max(0, Math.min(cursor - 3, count - 7));
  function advance(by) {
    if (count) setCursor((cursor + by + count) % count);
  }
  function choose(result) {
    if (!result) return;
    dismiss();
    if (result.view) navigate(result.view);else openFinding(result.row.instanceId, 'finding', matches.filter(r => r.row).map(r => r.row.instanceId));
  }
  const keyboard = e => {
    if (e.isComposing) return;
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      advance(e.key === 'ArrowDown' ? 1 : -1);
    } else if (e.key === 'Enter') {
      e.preventDefault();
      choose(matches[cursor]);
    }
  };
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("h2", null, "Search the report"), /*#__PURE__*/React.createElement("div", {
    className: "search-line"
  }, /*#__PURE__*/React.createElement("input", {
    "data-initial-focus": true,
    type: "search",
    "aria-label": "Search the report",
    autoComplete: "off",
    placeholder: "Check, control, result or view",
    value: query,
    onKeyDown: keyboard,
    onChange: e => {
      setQuery(e.target.value);
      setCursor(0);
    }
  }), /*#__PURE__*/React.createElement("button", {
    "aria-label": "Previous match",
    className: "icon-button",
    disabled: !count,
    onClick: () => advance(-1)
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "back"
  })), /*#__PURE__*/React.createElement("button", {
    "aria-label": "Next match",
    className: "icon-button",
    disabled: !count,
    onClick: () => advance(1)
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward"
  }))), /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, count ? /*#__PURE__*/React.createElement(React.Fragment, null, cursor + 1, " of ", count, /*#__PURE__*/React.createElement("span", {
    className: "sr"
  }, " · ", matches[cursor].label)) : 'No matching results'), /*#__PURE__*/React.createElement("div", {
    className: "match-list"
  }, matches.slice(start, start + 7).map((result, offset) => /*#__PURE__*/React.createElement("button", {
    key: result.view || result.row.instanceId,
    "aria-current": offset + start === cursor ? 'true' : undefined,
    className: "match",
    onClick: () => choose(result)
  }, /*#__PURE__*/React.createElement("strong", null, result.label), /*#__PURE__*/React.createElement("span", null, result.view ? 'Report view' : [result.row.checkId, result.row.domain, result.row.status].filter(Boolean).join(' · '))))), /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Use ↑ and ↓ to move between results and Enter to open."));
}
function ReportHeader(props) {
  const {
    route,
    navigate,
    showPanel,
    model
  } = props;
  const logo = !model.data.whiteLabel && document.querySelector('link[data-brand]');
  const Exports = reportViews.exports;
  return /*#__PURE__*/React.createElement("header", {
    className: "masthead"
  }, /*#__PURE__*/React.createElement("a", {
    className: "skip-content",
    href: "#report-content",
    onClick: e => {
      e.preventDefault();
      document.getElementById('report-content').focus();
    }
  }, "Skip to report"), /*#__PURE__*/React.createElement("div", {
    className: "shell-wrap nav-layout"
  }, /*#__PURE__*/React.createElement("div", {
    className: "brand"
  }, logo && /*#__PURE__*/React.createElement("img", {
    width: "28",
    height: "28",
    src: logo.href,
    alt: ""
  }), /*#__PURE__*/React.createElement("strong", null, logo ? logo.dataset.brand : 'Assessment'), /*#__PURE__*/React.createElement("span", {
    className: "preview-label"
  }, "Preview")), /*#__PURE__*/React.createElement("nav", {
    "aria-label": "Report navigation"
  }, Object.entries(pageLabels).map(([id, label]) => /*#__PURE__*/React.createElement("a", {
    key: id,
    href: '#' + id,
    "aria-current": route.view === id ? 'page' : undefined,
    onClick: e => {
      if (e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
      e.preventDefault();
      navigate(id);
    }
  }, label))), /*#__PURE__*/React.createElement("div", {
    className: "shell-tools"
  }, /*#__PURE__*/React.createElement("button", {
    className: "icon-button",
    onClick: () => showPanel('search'),
    "aria-label": "Search the report",
    title: "Search the report (Ctrl K or /)",
    "aria-keyshortcuts": "Control+k Meta+k /"
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "search"
  }), /*#__PURE__*/React.createElement("kbd", null, "Ctrl K")), /*#__PURE__*/React.createElement("button", {
    className: "icon-button",
    onClick: () => showPanel('preferences'),
    "aria-label": "Appearance and preferences",
    title: "Appearance and preferences"
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "settings"
  })), Exports ? /*#__PURE__*/React.createElement(Exports, props) : /*#__PURE__*/React.createElement("button", {
    className: "btn primary print-view",
    onClick: () => window.print(),
    "aria-label": "Print current view"
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "print"
  }), /*#__PURE__*/React.createElement("span", null, "Print")))));
}
function ReportApp() {
  const model = useMemo(() => ReportModel.create(window.REPORT_DATA, {
    overrides: window.REPORT_OVERRIDES || {}
  }), []);
  const tenant = model.data.tenant?.[0] || {};
  const prefs = usePreferences(tenant.TenantId || model.data.assessmentDecisions?.tenantId);
  const nav = useReportNavigation(model);
  const {
    route,
    navigate,
    canGoBack,
    back,
    close
  } = nav;
  const [panel, setPanel] = useState(null);
  const [message, setMessage] = useState('');
  const returnFocus = useRef(null);
  const timer = useRef();
  const row = route.drawer && model.get(route.drawer);
  const View = reportViews[route.view] || ReportIndex;
  const Finding = reportViews.finding || FindingSummary;
  const scope = model.data.reportExtras?.run;
  const timestamp = new Date(model.data.assessedAt || NaN);
  const showPanel = useCallback((kind, value) => {
    returnFocus.current = rememberFocus();
    setPanel({
      kind,
      value
    });
  }, []);
  function dismiss() {
    ReactDOM.flushSync(() => setPanel(null));
    returnFocus.current?.();
  }
  useLayoutEffect(() => {
    function shortcut(e) {
      if (e.defaultPrevented || e.altKey || e.isComposing || e.repeat || panel || row || e.target.closest?.('input, textarea, select, [contenteditable], [role=textbox], dialog')) return;
      if (e.key === '/' || (e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') {
        e.preventDefault();
        showPanel('search');
      }
    }
    window.addEventListener('keydown', shortcut);
    return () => window.removeEventListener('keydown', shortcut);
  }, [row, panel, showPanel]);
  useEffect(() => {
    document.title = pageLabels[route.view] + ' · ' + reportTitle;
    if (route.anchor) document.getElementById(route.anchor)?.scrollIntoView?.({
      block: 'start'
    });
  }, [route]);
  useLayoutEffect(() => {
    setPanel(null);
  }, [route]);
  useEffect(() => () => clearTimeout(timer.current), []);
  const notify = useCallback(text => {
    clearTimeout(timer.current);
    setMessage(String(text));
    timer.current = setTimeout(() => setMessage(''), 3000);
  }, []);
  const copyText = useCallback(async text => {
    try {
      await navigator.clipboard.writeText(String(text));
      notify('Copied to clipboard');
    } catch {
      showPanel('copy', String(text));
    }
  }, [notify, showPanel]);
  const props = {
    model,
    ...nav,
    ...prefs,
    copyText,
    notify
  };
  const selectTab = tab => nav.openFinding(row.instanceId, tab, route.drawerIds);
  const copyLink = (tab = route.drawerTab) => copyText(location.href.split('#')[0] + findingHash(model, row, tab));
  const toast = /*#__PURE__*/React.createElement("div", {
    role: "status",
    className: "shell-toast"
  }, message);
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement(ReportHeader, {
    ...props,
    showPanel: showPanel
  }), /*#__PURE__*/React.createElement("main", {
    className: "shell-wrap",
    id: "report-content",
    tabIndex: "-1"
  }, /*#__PURE__*/React.createElement("div", {
    className: "report-context"
  }, /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, canGoBack && !row && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: back
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "back",
    size: 15
  }), "Back"), tenant.OrgDisplayName && /*#__PURE__*/React.createElement("strong", null, tenant.OrgDisplayName), /*#__PURE__*/React.createElement("span", null, "Microsoft 365 security assessment"), scope?.quickScan && /*#__PURE__*/React.createElement("strong", {
    className: "quick-scan"
  }, "Quick Scan · Critical and high severity only")), !isNaN(timestamp.valueOf()) && /*#__PURE__*/React.createElement("time", {
    dateTime: timestamp.toISOString()
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    size: 15,
    name: "clock"
  }), " ", timestamp.toLocaleDateString(undefined, {
    year: 'numeric',
    month: 'short',
    day: 'numeric'
  }), " · ", timestamp.toLocaleTimeString())), model.warnings.map(text => /*#__PURE__*/React.createElement("p", {
    className: "shell-warning",
    key: text
  }, text)), route.choices ? /*#__PURE__*/React.createElement(FindingChoices, props) : /*#__PURE__*/React.createElement(View, {
    key: route.view,
    ...props
  })), /*#__PURE__*/React.createElement("footer", {
    className: "shell-wrap report-footer"
  }, /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "lock",
    size: 14
  }), " Private · Offline preview"), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('assessment')
  }, "Assessment details ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward",
    size: 15
  }))), row && /*#__PURE__*/React.createElement(ReportDialog, {
    drawer: true,
    name: row.setting || row.checkId || 'Finding',
    close: close
  }, /*#__PURE__*/React.createElement(Finding, {
    ...props,
    row: row,
    tab: route.drawerTab,
    ids: route.drawerIds || [],
    selectTab: selectTab,
    copyLink: copyLink
  }), toast), panel && /*#__PURE__*/React.createElement(ReportDialog, {
    name: {
      search: 'Search the report',
      preferences: 'Appearance and preferences',
      copy: 'Copy manually'
    }[panel.kind],
    close: dismiss
  }, panel.kind === 'search' && /*#__PURE__*/React.createElement(ReportSearch, {
    ...props,
    dismiss: dismiss
  }), panel.kind === 'preferences' && /*#__PURE__*/React.createElement(AppearancePanel, prefs), panel.kind === 'copy' && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("h2", null, "Copy manually"), /*#__PURE__*/React.createElement("p", null, "Your browser blocked clipboard access. Select this text and copy it."), /*#__PURE__*/React.createElement("textarea", {
    "data-initial-focus": true,
    readOnly: true,
    rows: "6",
    "aria-label": "Text to copy",
    value: panel.value,
    onFocus: e => e.target.select()
  }))), !row && toast);
}
ReactDOM.createRoot(document.getElementById('root')).render(/*#__PURE__*/React.createElement(ReportApp, null));
