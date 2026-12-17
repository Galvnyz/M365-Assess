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

// Both the view and CSV use the production comparator rows. The per-record
// index is optional. Never infer unchanged checks from absence in the change list.
const ReportChanges = (() => {
  const cache = new WeakMap();
  const labels = {
    Regressed: 'Regressed',
    AssuranceLost: 'Assurance lost',
    Improved: 'Improved',
    Modified: 'Modified',
    New: 'New',
    Removed: 'Removed',
    SchemaNew: 'Added to registry',
    SchemaRemoved: 'Removed from registry'
  };
  const basisLabels = {
    Occurrence: 'Repeated setting · paired by occurrence, identity uncertain',
    Rename: 'Renamed setting · paired as the only remaining records for this check',
    Setting: 'Matched by base check and setting',
    Ambiguous: 'Multiple possible matches · left unpaired',
    Unmatched: 'No matching record in the baseline',
    Decision: 'Assessor decision · matched by scope',
    PriorOnly: 'Previous assessment only',
    Unverified: 'Record link unavailable'
  };
  const text = value => typeof value === 'object' && value !== null ? JSON.stringify(value) : String(value ?? '');
  const label = type => Object.hasOwn(labels, type) ? labels[type] : 'Other change';
  const describe = basis => Object.hasOwn(basisLabels, basis) ? basisLabels[basis] : basisLabels.Unverified;
  const scope = (id, setting) => JSON.stringify([String(id).replace(/\.\d+$/, '').toUpperCase(), setting]);
  function only(map, key, value) {
    map.set(key, map.has(key) ? null : value);
  }
  function index(model) {
    if (cache.has(model)) return cache.get(model);
    const extras = model.data.reportExtras;
    const drift = extras?.schemaVersion === '1.0' ? extras.drift : null;
    const changes = Array.isArray(drift?.changes) && !drift.unsupported ? drift.changes : [];
    const ids = new Map(),
      byScope = new Map(),
      pairs = new Map(),
      byChange = new Map();
    const history = new Map();
    for (const source of model.sources) if (source?.fileName) only(ids, source.fileName.toLowerCase(), source.sourceId);
    for (const row of [...model.findings, ...model.indicators]) only(byScope, scope(row.checkId, row.setting), row);
    for (const match of Array.isArray(drift?.matches) ? drift.matches : []) {
      if (typeof match?.fileName !== 'string' || !Number.isSafeInteger(match.ordinal)) continue;
      const sourceId = ids.get(match.fileName.toLowerCase());
      const row = sourceId && model.byRecord(sourceId, match.ordinal);
      if (!row || row.checkId !== match.checkId || row.setting !== match.setting) continue;
      only(pairs, row.instanceId, {
        match,
        row
      });
      if (Number.isSafeInteger(match.changeIndex)) only(byChange, match.changeIndex, row);
    }
    for (const pair of pairs.values()) {
      if (!pair) continue;
      const {
        match,
        row
      } = pair;
      const i = match.changeIndex;
      if (i === null && ['Setting', 'Rename', 'Occurrence'].includes(match.basis)) {
        history.set(row.instanceId, {
          ...pair,
          basis: match.basis,
          unchanged: true
        });
      } else if (byChange.get(i) === row) {
        const change = changes[i];
        if (!change || change.CheckId !== row.checkId || change.Setting !== row.setting || change.CurrentStatus !== row.status || text(change.CurrentValue) !== text(row.current)) {
          byChange.delete(i);
        }
      }
    }
    const decisions = new Map();
    const all = changes.map((change, i) => {
      const decision = change.Category === 'Assessor decision';
      const priorOnly = ['Removed', 'SchemaRemoved'].includes(change.ChangeType);
      const linked = decision ? byScope.get(scope(change.CheckId, change.Setting)) : byChange.get(i);
      const pair = linked && pairs.get(linked.instanceId);
      const row = !priorOnly && (decision || pair) ? linked : null;
      const match = row && !decision ? pair.match : null;
      const basis = priorOnly ? 'PriorOnly' : decision && row ? 'Decision' : match?.basis || 'Unverified';
      const entry = {
        change,
        i,
        row,
        match,
        basis
      };
      if (row) (decision ? decisions : history).set(row.instanceId, entry);
      return entry;
    });
    const result = {
      drift,
      all,
      history,
      decisions
    };
    cache.set(model, result);
    return result;
  }
  function select(model, route = {}) {
    const source = index(model);
    const query = (route.changeQuery || '').trim().toLowerCase();
    const rows = source.all.filter(({
      change,
      match
    }) => (!route.changeType || change.ChangeType === route.changeType) && (!query || [change.CheckId, change.Setting, change.Section, change.Category, change.PreviousValue, change.CurrentValue, change.PreviousStatus, change.CurrentStatus, match?.previousSetting].some(value => text(value).toLowerCase().includes(query))));
    return {
      ...source,
      rows
    };
  }
  function csv(rows) {
    const headers = ['CheckId', 'Setting', 'Section', 'Category', 'ChangeType', 'PreviousStatus', 'CurrentStatus', 'PreviousValue', 'CurrentValue'];
    function quote(cell) {
      const raw = text(cell);
      const safe = /^[\t\r\n]|^\s*[=+@-]/.test(raw) ? "'" + raw : raw;
      return '"' + safe.replace(/"/g, '""') + '"';
    }
    return [[...headers, 'Pairing', 'PreviousCheckId', 'PreviousSetting'], ...rows.map(({
      change,
      basis,
      match
    }) => [...headers.map(key => change[key]), basis, match?.previousCheckId, match?.previousSetting])].map(fields => fields.map(quote).join(',')).join('\r\n');
  }
  return {
    index,
    select,
    text,
    label,
    describe,
    csv
  };
})();
function ChangeTrend({
  data
}) {
  const samples = data.trendOptIn === true && Array.isArray(data.trendData) ? data.trendData : [];
  if (samples.length < 2) return /*#__PURE__*/React.createElement("div", {
    className: "change-trend-note"
  }, data.trendOptIn ? 'Trends require at least two saved assessments for this tenant.' : 'Aggregate trends are off. Use -IncludeTrend during generation to show saved snapshots.');
  const mix = [['pass', 'Pass'], ['warn', 'Warning'], ['fail', 'Fail'], ['review', 'Review'], ['info', 'Info'], ['skipped', 'Skipped'], ['unknown', 'Unknown'], ['notApplicable', 'Not applicable'], ['notLicensed', 'Not licensed']];
  return /*#__PURE__*/React.createElement("section", {
    className: "card change-trend"
  }, /*#__PURE__*/React.createElement("h2", null, "Assessment trend"), /*#__PURE__*/React.createElement("p", null, "Aggregate results across ", samples.length, " saved assessments. The checks in scope may vary."), samples.map((item, i) => {
    const other = item.total - mix.reduce((n, [key]) => n + (item[key] || 0), 0);
    return /*#__PURE__*/React.createElement("div", {
      className: "change-snapshot",
      key: i
    }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("strong", null, item.label || 'Snapshot'), /*#__PURE__*/React.createElement("small", null, item.savedAt, " · ", item.version || 'Version unavailable')), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("strong", null, item.total, " observations"), /*#__PURE__*/React.createElement("div", {
      className: "change-strip",
      "aria-hidden": "true"
    }, mix.map(([key]) => item[key] > 0 && /*#__PURE__*/React.createElement("span", {
      key: key,
      className: 'change-' + key,
      style: {
        flex: item[key]
      }
    })), other > 0 && /*#__PURE__*/React.createElement("span", {
      style: {
        flex: other
      }
    })), /*#__PURE__*/React.createElement("small", null, mix.filter(([key]) => item[key] != null).map(([key, name]) => name + ' ' + item[key]).concat(other > 0 ? ['Other ' + other] : []).join(' · '))));
  }));
}
function ChangeHeading({
  drift
}) {
  if (!drift) return /*#__PURE__*/React.createElement("p", null, "No comparison baseline was recorded for this assessment.");
  if (drift.unsupported || !Array.isArray(drift.changes)) return /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, drift.unsupported === 'TenantMismatch' ? 'The baseline belongs to another tenant. Comparison was skipped.' : 'This baseline cannot be compared. No history is available.');
  return /*#__PURE__*/React.createElement("div", {
    className: "change-heading"
  }, /*#__PURE__*/React.createElement("strong", null, drift.mode === 'automatic' ? 'Automatic baseline' : 'Baseline', " · ", drift.label || 'Label unavailable'), /*#__PURE__*/React.createElement("span", null, drift.timestamp || 'Baseline date unavailable'), (drift.previousRegistryVersion || drift.currentRegistryVersion) && /*#__PURE__*/React.createElement("span", null, "Registry ", drift.previousRegistryVersion || 'unknown', " → ", drift.currentRegistryVersion || 'unknown'), drift.incomplete && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, "Comparison is incomplete. Missing records may reflect gaps in collection."));
}
function ChangeDetail({
  entry
}) {
  const {
    basis,
    change,
    match,
    row,
    unchanged
  } = entry;
  const value = v => v == null ? 'Unavailable' : v === '' ? 'Empty' : ReportChanges.text(v);
  const previous = unchanged ? match.previousValue : change.PreviousValue;
  const current = unchanged ? row.current : change.CurrentValue;
  const before = unchanged ? match.previousStatus : change.PreviousStatus;
  const after = unchanged ? row.status : change.CurrentStatus;
  return /*#__PURE__*/React.createElement("div", {
    className: "change-detail"
  }, /*#__PURE__*/React.createElement("small", null, ReportChanges.describe(basis)), change?.ChangeType === 'AssuranceLost' && /*#__PURE__*/React.createElement("p", null, "The previous assessment verified a pass. The current assessment cannot confirm whether the control still holds."), basis === 'Rename' && /*#__PURE__*/React.createElement("p", null, "Previous setting · ", match.previousSetting), /*#__PURE__*/React.createElement("div", {
    className: "change-values"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("strong", null, "Baseline ", before && '· ' + before), /*#__PURE__*/React.createElement("div", null, ['New', 'SchemaNew'].includes(change?.ChangeType) ? 'No matching record' : value(previous))), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("strong", null, "Current ", after && '· ' + after), /*#__PURE__*/React.createElement("div", null, basis === 'PriorOnly' ? 'No matching record' : value(current)))));
}
function FindingHistory({
  model,
  row
}) {
  const {
    drift,
    history,
    decisions
  } = ReportChanges.index(model);
  const entry = history.get(row.instanceId);
  const decision = decisions.get(row.instanceId);
  return /*#__PURE__*/React.createElement("section", {
    className: "change-history"
  }, /*#__PURE__*/React.createElement(ChangeHeading, {
    drift: drift
  }), drift && !drift.unsupported && /*#__PURE__*/React.createElement(React.Fragment, null, entry ? /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("h3", null, entry.unchanged ? 'Unchanged' : ReportChanges.label(entry.change.ChangeType)), /*#__PURE__*/React.createElement(ChangeDetail, {
    entry: entry
  })) : /*#__PURE__*/React.createElement("p", null, "No verified match for this observation. Aggregate trends cannot establish per-check history."), decision && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("h3", null, "Assessor decision changed"), /*#__PURE__*/React.createElement(ChangeDetail, {
    entry: decision
  }))));
}
function ChangesPage({
  model,
  route,
  navigate,
  openFinding
}) {
  const {
    drift,
    all,
    rows
  } = ReportChanges.select(model, route);
  const types = new Map();
  for (const item of all) types.set(item.change.ChangeType, (types.get(item.change.ChangeType) || 0) + 1);
  const ids = [...new Set(rows.map(entry => entry.row?.instanceId).filter(Boolean))];
  const pages = Math.ceil(rows.length / 25);
  const page = Math.max(0, Math.min(pages - 1, route.changePage || 0));
  function update(state) {
    navigate('changes', {
      ...route,
      changePage: 0,
      ...state
    }, true);
  }
  function download() {
    const link = document.createElement('a');
    link.href = URL.createObjectURL(new Blob(['\uFEFF', ReportChanges.csv(rows)], {
      type: 'text/csv;charset=utf-8'
    }));
    link.download = 'Assessment-Changes.csv';
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 1000);
  }
  return /*#__PURE__*/React.createElement("section", {
    className: "changes-page"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("p", {
    className: "eyebrow"
  }, "Baseline comparison"), /*#__PURE__*/React.createElement("h1", null, "Changes")), /*#__PURE__*/React.createElement(ChangeHeading, {
    drift: drift
  }), drift && !drift.unsupported && Array.isArray(drift.changes) && (all.length === 0 ? /*#__PURE__*/React.createElement("p", {
    className: "card"
  }, drift.incomplete ? 'No changes reported in the available records.' : 'No changes since this baseline.') : /*#__PURE__*/React.createElement("section", {
    className: "card change-list"
  }, /*#__PURE__*/React.createElement("div", {
    className: "flex change-types",
    role: "group",
    "aria-label": "Change type"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn",
    "aria-pressed": !route.changeType,
    onClick: () => update({
      changeType: ''
    })
  }, "All ", all.length), [...types].map(([type, count]) => /*#__PURE__*/React.createElement("button", {
    key: type,
    className: "btn",
    "aria-pressed": route.changeType === type,
    onClick: () => update({
      changeType: type
    })
  }, ReportChanges.label(type), " ", count))), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("input", {
    type: "search",
    "aria-label": "Search changes",
    placeholder: "Search checks, statuses and values",
    value: route.changeQuery || '',
    onChange: e => update({
      changeQuery: e.target.value
    })
  }), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: download,
    disabled: !rows.length
  }, "Export changes CSV")), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("strong", {
    role: "status"
  }, rows.length, " of ", all.length, " changes"), (route.changeQuery || route.changeType) && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => update({
      changeQuery: '',
      changeType: ''
    })
  }, "Clear filters")), rows.slice(page * 25, (page + 1) * 25).map(entry => {
    const {
      change,
      row,
      i
    } = entry;
    return /*#__PURE__*/React.createElement("details", {
      className: "change-item",
      key: i
    }, /*#__PURE__*/React.createElement("summary", null, /*#__PURE__*/React.createElement("span", {
      className: "change-name"
    }, /*#__PURE__*/React.createElement("strong", null, change.Setting || change.CheckId), /*#__PURE__*/React.createElement("small", null, change.CheckId, change.Section && ' · ' + change.Section)), /*#__PURE__*/React.createElement("span", {
      className: "change-label",
      "data-change": change.ChangeType
    }, ReportChanges.label(change.ChangeType)), /*#__PURE__*/React.createElement("span", null, [change.PreviousStatus, change.CurrentStatus].filter(Boolean).join(' → ') || 'Decision')), /*#__PURE__*/React.createElement(ChangeDetail, {
      entry: entry
    }), row && /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      onClick: () => openFinding(row.instanceId, 'history', ids)
    }, "View finding history →"));
  }), pages > 1 && /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: !page,
    onClick: () => update({
      changePage: page - 1
    })
  }, "Previous"), page + 1, " of ", pages, /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: page + 1 >= pages,
    onClick: () => update({
      changePage: page + 1
    })
  }, "Next")))), /*#__PURE__*/React.createElement(ChangeTrend, {
    data: model.data
  }));
}
reportViews.changes = ChangesPage;
reportViews.history = FindingHistory;

// Definition-driven Compliance and finding mappings. A framework contains unique
// observations. A mapping is one observation/control pair, with its original
// profile list. The registry does not assign individual profiles to controls.
const ReportCompliance = (() => {
  const unique = items => [...new Set(items)];
  const strings = value => [].concat(value ?? []).filter(v => typeof v === 'string' && v);
  const own = (obj, key) => obj && Object.hasOwn(obj, key) ? obj[key] : undefined;
  const collator = new Intl.Collator('en', {
    numeric: true,
    sensitivity: 'base'
  });
  const memberships = row => unique([...strings(row.frameworks), ...Object.keys(row.fwMeta || {})]);
  const profiles = (row, id) => unique(strings(own(row.fwMeta, id)?.profiles));
  const controls = (row, id) => unique(strings(own(row.fwMeta, id)?.controlId).flatMap(text => text.split(/[;,]/)).map(text => text.trim()).filter(Boolean));

  // Mirrors the shipping framework taxonomy, including the opaque STIG lookup.
  const prefixes = {
    'section-prefix': /^(\d+)/,
    'family-letter-prefix': /^([A-Z]{2,3})/,
    'dot-prefix': /^([A-Z]+)\./,
    'iso-clause-prefix': /^(A\.\d+)/,
    'hipaa-section': /^164\.(\d+)/,
    'soc2-tsc-prefix': /^(CC|PI|[ACP](?=\d))/,
    'essential-eight-practice': /-P(\d+)/,
    'scuba-service': /^(MS\.[A-Z]+)/,
    'article-prefix': /^Article\s+(\d+)/,
    'nist-800-171-family': /^(\d+\.\d+)\./
  };
  function family(def, code) {
    if (!code) return '';
    if (def.groupBy === 'control-lookup') return own(def.controlGroups, code) || '';
    if (def.groupBy === 'nist-800-171-family' && /^NFO/i.test(code)) return 'NFO';
    return own(prefixes, def.groupBy)?.exec(code)?.[1] || '';
  }

  // Honor the explicit tags only. A multi-selection includes any selected tag.
  // E5 only excludes all E3-compatible findings. See docs/reference/LEVELS.md.
  function tags(id, list) {
    const values = new Set(list);
    if (/^cis-m365-/.test(id)) {
      if (list.some(x => x.startsWith('E3'))) values.add('E3');else if (list.length) values.add('E5 only');
      for (const p of list) {
        if (p.includes('L1')) values.add('L1');
        if (p.includes('L2')) values.add('L2');
      }
    }
    if ((id === 'fedramp' || id.startsWith('nist-800-53')) && values.delete('Mod')) values.add('Moderate');
    return values;
  }
  function defaultTags(id) {
    if (id.startsWith('cis-m365-')) return ['E3', 'E5 only', 'L1', 'L2'];
    if (id.startsWith('cmmc')) return ['L1', 'L2', 'L3'];
    if (id === 'fedramp' || id.startsWith('nist-800-53')) return ['Low', 'Moderate', 'High'];
    return [];
  }

  // Index once per immutable model. Parse long control lists only on demand.
  const cache = new WeakMap();
  function catalog(model) {
    if (cache.has(model)) return cache.get(model);
    const data = model.data;
    const defs = new Map();
    for (const def of data.frameworks || []) if (def?.id) defs.set(def.id, def);
    const include = id => {
      if (id && !defs.has(id)) defs.set(id, {
        id,
        full: id,
        unlisted: true
      });
    };
    for (const row of model.findings) memberships(row).forEach(include);
    if (data.cmmcHandoff) include('cmmc');
    const initial = [...strings(data.headlineFrameworks), 'cis-m365-v7', 'cis-m365-v6'].find(id => defs.has(id)) || defs.keys().next().value;
    const stats = new Map();
    function summary(id) {
      if (!stats.has(id)) stats.set(id, ReportModel.summarize(model.byFramework(id)));
      return stats.get(id);
    }
    const prepared = new Map();
    function mappings(id) {
      if (!prepared.has(id)) {
        const totals = new Map(defaultTags(id).map(label => [label, 0]));
        const entries = model.byFramework(id).map(row => {
          const labels = profiles(row, id);
          const keys = tags(id, labels);
          for (const key of keys) totals.set(key, (totals.get(key) || 0) + 1);
          const codes = controls(row, id);
          return {
            row,
            profiles: labels,
            tags: keys,
            codes: codes.length ? codes : ['']
          };
        });
        prepared.set(id, {
          entries,
          totals
        });
      }
      return prepared.get(id);
    }
    const index = {
      defs,
      initial,
      summary,
      mappings
    };
    cache.set(model, index);
    return index;
  }

  // Searches scope the displayed totals, drill-downs and full export together.
  function project(model, {
    id,
    selected = [],
    mode = 'families',
    query = ''
  }) {
    const index = catalog(model);
    const def = index.defs.get(id) || {
      id
    };
    const {
      entries,
      totals
    } = index.mappings(id);
    const search = query.trim().toLowerCase();
    const controlsMode = mode === 'controls';
    const groups = new Map();
    const matches = [];
    let mappingCount = 0;
    for (const entry of entries) {
      if (selected.length && !selected.some(key => entry.tags.has(key))) continue;
      const seen = new Set();
      const codes = [];
      for (const code of entry.codes) {
        const key = controlsMode ? code : family(def, code);
        const label = controlsMode ? code || 'Control ID unavailable' : own(def.groups, key) || key || (def.groupBy ? 'Other or ungrouped' : 'Ungrouped checks');
        if (search && !(key + ' ' + label).toLowerCase().includes(search)) continue;
        codes.push(code);
        if (seen.has(key)) continue;
        seen.add(key);
        if (!groups.has(key)) groups.set(key, {
          key,
          label,
          rows: []
        });
        groups.get(key).rows.push(entry.row);
      }
      if (codes.length) {
        mappingCount += codes.length;
        matches.push({
          ...entry,
          codes
        });
      }
    }
    const buckets = [...groups.values()].map(group => ({
      ...group,
      stats: ReportModel.summarize(group.rows)
    }));
    buckets.sort((a, b) => !controlsMode && b.stats.counts.Fail - a.stats.counts.Fail || collator.compare(a.key, b.key));
    const rows = matches.map(entry => entry.row);
    return {
      def,
      totals,
      selected,
      mode,
      query,
      matches,
      rows,
      mappingCount,
      buckets,
      stats: ReportModel.summarize(rows)
    };
  }
  function mappingRows(scope) {
    const {
      def,
      selected,
      mode,
      query
    } = scope;
    return scope.matches.flatMap(({
      row,
      codes,
      profiles
    }) => codes.map(code => ({
      Framework: def.id,
      ControlId: code,
      Family: family(def, code),
      Profiles: profiles.join('; '),
      CheckId: row.checkId,
      InstanceId: row.instanceId,
      Setting: row.setting,
      Status: row.status,
      SelectedProfiles: selected.join('; '),
      View: mode,
      Search: query
    })));
  }
  function attackParents(codes) {
    return unique(codes.map(code => code.split('.')[0]).filter(code => /^T\d{4}$/.test(code)));
  }
  function related(model, id, code, parent = false) {
    return catalog(model).mappings(id).entries.filter(entry => entry.codes.some(cid => cid === code || parent && cid.startsWith(code + '.'))).map(entry => entry.row);
  }

  // P9 consumes mappingRows. The standalone view also works in a moved HTML file.
  function csv(rows) {
    const keys = unique(rows.flatMap(row => Object.keys(row)));
    const cell = v => {
      let value = typeof v === 'object' && v !== null ? JSON.stringify(v) : String(v ?? '');
      if (/^[\s\u200B-\u200D]*[=+\-@]|^[\t\r\n]/.test(value)) value = "'" + value;
      return '"' + value.replaceAll('"', '""') + '"';
    };
    return '\uFEFF' + [keys, ...rows.map(row => keys.map(k => own(row, k)))].map(row => row.map(cell).join(',')).join('\r\n');
  }
  function download(rows, name) {
    if (!rows.length) return;
    const url = URL.createObjectURL(new Blob([csv(rows)], {
      type: 'text/csv;charset=utf-8'
    }));
    const a = document.createElement('a');
    a.href = url;
    a.download = name;
    document.body.appendChild(a);
    try {
      a.click();
    } finally {
      a.remove();
      setTimeout(() => URL.revokeObjectURL(url), 30000);
    }
  }
  function explore(navigate, rows, label) {
    navigate('explore', {
      ids: rows.map(row => row.instanceId),
      title: label,
      label
    });
  }
  return {
    catalog,
    project,
    mappingRows,
    related,
    attackParents,
    memberships,
    controls,
    profiles,
    family,
    csv,
    download,
    explore
  };
})();
function ComplianceWorkbook({
  data,
  row,
  onWorkbook
}) {
  const file = data.xlsxFileName;
  const valid = typeof file === 'string' && /^[^<>:"/\\|?*\x00-\x1f]+\.xlsx$/i.test(file);
  const objectives = row?.scf?.assessmentObjectives;
  const base = row?.checkId?.replace(/\.\d+$/, '');
  return /*#__PURE__*/React.createElement("div", {
    className: "cmp-workbook"
  }, onWorkbook ? /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: onWorkbook
  }, "Original workbook") : valid && /*#__PURE__*/React.createElement("a", {
    className: "btn",
    download: file,
    href: './' + encodeURIComponent(file)
  }, "Original workbook"), /*#__PURE__*/React.createElement("small", {
    className: "muted"
  }, valid || onWorkbook ? /*#__PURE__*/React.createElement(React.Fragment, null, "See the ", /*#__PURE__*/React.createElement("strong", null, "Verification"), " worksheet for SCF objectives when available", base && /*#__PURE__*/React.createElement(React.Fragment, null, " · ", base), ".") : 'No companion workbook was linked to this report.'), Array.isArray(objectives) && objectives.length > 0 && /*#__PURE__*/React.createElement("details", null, /*#__PURE__*/React.createElement("summary", null, "SCF objectives (", objectives.length, ")"), objectives.map((obj, i) => /*#__PURE__*/React.createElement("p", {
    key: i
  }, /*#__PURE__*/React.createElement("strong", null, obj.aoId), " ", obj.text))));
}
function ComplianceSource({
  def
}) {
  return /*#__PURE__*/React.createElement("details", {
    className: "cmp-about"
  }, /*#__PURE__*/React.createElement("summary", null, "About this framework"), /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("strong", null, def.full || def.id), " · ", def.id), def.desc && /*#__PURE__*/React.createElement("p", null, def.desc), def.unlisted && /*#__PURE__*/React.createElement("p", null, "The report includes this mapping without a framework definition."), /^https?:\/\/\S+$/i.test(def.url) && /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("a", {
    href: def.url,
    target: "_blank",
    rel: "noopener noreferrer"
  }, "Open published standard ↗")));
}
function ComplianceDistribution({
  stats
}) {
  return /*#__PURE__*/React.createElement("span", {
    className: "cmp-bar",
    "aria-hidden": "true"
  }, Object.entries(stats.counts).map(([status, count]) => count > 0 && /*#__PURE__*/React.createElement("span", {
    key: status,
    "data-tone": status,
    style: {
      flex: count
    }
  })));
}
function ComplianceRate({
  stats
}) {
  const {
    percent,
    numerator,
    denominator
  } = stats.observed;
  return /*#__PURE__*/React.createElement("span", {
    className: "cmp-rate"
  }, /*#__PURE__*/React.createElement("strong", null, denominator ? percent + '%' : 'Unavailable'), /*#__PURE__*/React.createElement("small", {
    className: "muted"
  }, numerator, " of ", denominator, " scored"));
}
function ComplianceSummary({
  scope,
  navigate
}) {
  const {
    def,
    rows,
    stats,
    mappingCount
  } = scope;
  const label = def.full || def.id;
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "card cmp-summary"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("div", {
    className: "eyebrow"
  }, "Mapped pass rate"), /*#__PURE__*/React.createElement(ComplianceRate, {
    stats: stats
  })), /*#__PURE__*/React.createElement("div", {
    className: "cmp-breakdown"
  }, /*#__PURE__*/React.createElement("div", {
    className: "cmp-row"
  }, /*#__PURE__*/React.createElement("button", {
    className: "cmp-link",
    disabled: !rows.length,
    onClick: () => ReportCompliance.explore(navigate, rows, label)
  }, rows.length, " mapped ", rows.length === 1 ? 'check' : 'checks'), /*#__PURE__*/React.createElement("span", {
    className: "muted",
    "aria-live": "polite"
  }, mappingCount, " mapping ", mappingCount === 1 ? 'row' : 'rows'), /*#__PURE__*/React.createElement("button", {
    className: "cmp-link",
    disabled: !rows.length,
    onClick: () => ReportCompliance.download(ReportCompliance.mappingRows(scope), 'Assessment-Mappings.csv')
  }, "Export mappings")), /*#__PURE__*/React.createElement(ComplianceDistribution, {
    stats: stats
  }), /*#__PURE__*/React.createElement("div", {
    className: "cmp-row"
  }, Object.entries(stats.counts).map(([status, count]) => count > 0 && /*#__PURE__*/React.createElement("button", {
    key: status,
    className: "cmp-link",
    onClick: () => ReportCompliance.explore(navigate, rows.filter(row => row.status === status), label + ' · ' + status)
  }, /*#__PURE__*/React.createElement("span", {
    className: "cmp-dot",
    "data-tone": status
  }), count, " ", status))))), /*#__PURE__*/React.createElement("p", {
    className: "cmp-hint muted"
  }, "Pass rate includes Pass, Fail and Warning. Checks count once even when they map to several controls or profiles. Each mapping row represents one check and control, including checks with no recorded control ID."), /*#__PURE__*/React.createElement(ComplianceSource, {
    def: def
  }));
}
function ComplianceTable({
  scope,
  navigate,
  page,
  update
}) {
  const perPage = 24;
  const total = Math.ceil(scope.buckets.length / perPage);
  const index = Math.max(0, Math.min(total - 1, page || 0));
  const title = scope.mode === 'controls' ? 'Control ID' : 'Family';
  if (!scope.buckets.length) return /*#__PURE__*/React.createElement("p", {
    className: "card",
    role: "status"
  }, scope.query || scope.selected.length ? 'No mappings match the current filters.' : 'No checks map to this framework in the report.');
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "card cmp-list"
  }, /*#__PURE__*/React.createElement("div", {
    className: "cmp-grid cmp-head",
    "aria-hidden": "true"
  }, /*#__PURE__*/React.createElement("span", null, title), /*#__PURE__*/React.createElement("span", null, "Checks"), /*#__PURE__*/React.createElement("span", null, "Failed"), /*#__PURE__*/React.createElement("span", null, "Review"), /*#__PURE__*/React.createElement("span", null, "Pass rate")), scope.buckets.slice(index * perPage, (index + 1) * perPage).map(({
    key,
    label,
    rows,
    stats
  }) => {
    const heading = key && key !== label ? label + ' · ' + key : label;
    const browse = status => ReportCompliance.explore(navigate, status ? rows.filter(row => row.status === status) : rows, [scope.def.full || scope.def.id, heading, status].filter(Boolean).join(' · '));
    return /*#__PURE__*/React.createElement("div", {
      className: "cmp-grid",
      key: key
    }, /*#__PURE__*/React.createElement("button", {
      className: "cmp-link cmp-name",
      onClick: () => browse()
    }, label, key && key !== label && /*#__PURE__*/React.createElement("small", {
      className: "muted"
    }, key)), /*#__PURE__*/React.createElement("button", {
      className: "cmp-link",
      "aria-label": heading + ' · ' + rows.length + ' checks',
      onClick: () => browse()
    }, rows.length, /*#__PURE__*/React.createElement("span", {
      className: "cmp-narrow"
    }, " checks")), ['Fail', 'Review'].map(status => {
      const count = stats.counts[status];
      const name = status === 'Fail' ? 'failed' : 'to review';
      return /*#__PURE__*/React.createElement("button", {
        key: status,
        className: "cmp-link",
        disabled: !count,
        "aria-label": heading + ' · ' + count + ' ' + name,
        onClick: () => browse(status)
      }, count, /*#__PURE__*/React.createElement("span", {
        className: "cmp-narrow"
      }, " ", name));
    }), /*#__PURE__*/React.createElement("div", {
      className: "cmp-chart"
    }, /*#__PURE__*/React.createElement(ComplianceDistribution, {
      stats: stats
    }), /*#__PURE__*/React.createElement(ComplianceRate, {
      stats: stats
    })));
  })), total > 1 && /*#__PURE__*/React.createElement("div", {
    className: "cmp-row"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: !index,
    onClick: () => update({
      page: index - 1
    })
  }, "Previous"), /*#__PURE__*/React.createElement("span", {
    "aria-live": "polite"
  }, "Page ", index + 1, " of ", total), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: index === total - 1,
    onClick: () => update({
      page: index + 1
    })
  }, "Next")));
}
function ComplianceComparison({
  index,
  visible,
  focus,
  remove,
  navigate
}) {
  const [sort, setSort] = React.useState('rate');
  const entries = visible.map(id => ({
    id,
    label: index.defs.get(id).full || id,
    stats: index.summary(id)
  }));
  entries.sort((a, b) => {
    if (sort === 'name') return a.label.localeCompare(b.label);
    if (sort === 'gaps') return b.stats.counts.Fail - a.stats.counts.Fail;
    if (sort === 'count') return b.stats.total - a.stats.total;
    return (b.stats.observed.percent ?? -1) - (a.stats.observed.percent ?? -1);
  });
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "cmp-row"
  }, /*#__PURE__*/React.createElement("h2", null, "Compare frameworks"), /*#__PURE__*/React.createElement("label", null, "Sort by ", /*#__PURE__*/React.createElement("select", {
    value: sort,
    onChange: e => setSort(e.target.value)
  }, /*#__PURE__*/React.createElement("option", {
    value: "rate"
  }, "Pass rate"), /*#__PURE__*/React.createElement("option", {
    value: "gaps"
  }, "Failed checks"), /*#__PURE__*/React.createElement("option", {
    value: "count"
  }, "Mapped checks"), /*#__PURE__*/React.createElement("option", {
    value: "name"
  }, "Name")))), /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Comparison includes all profiles. Each standard covers a different set of checks. Pass rates do not measure equivalent risk."), /*#__PURE__*/React.createElement("div", {
    className: "card cmp-list"
  }, entries.map(({
    id,
    label,
    stats
  }) => /*#__PURE__*/React.createElement("div", {
    key: id,
    className: "cmp-compare"
  }, /*#__PURE__*/React.createElement("button", {
    className: "cmp-link cmp-name",
    onClick: () => focus(id)
  }, label), /*#__PURE__*/React.createElement("div", {
    className: "cmp-chart"
  }, /*#__PURE__*/React.createElement("span", {
    className: "cmp-bar",
    "aria-hidden": "true"
  }, /*#__PURE__*/React.createElement("span", {
    "data-tone": "Pass",
    style: {
      width: (stats.observed.percent ?? 0) + '%'
    }
  })), /*#__PURE__*/React.createElement(ComplianceRate, {
    stats: stats
  })), /*#__PURE__*/React.createElement("button", {
    className: "cmp-link",
    disabled: !stats.total,
    onClick: () => ReportCompliance.explore(navigate, index.mappings(id).entries.map(entry => entry.row), label)
  }, stats.total, " checks"), /*#__PURE__*/React.createElement("button", {
    className: "cmp-link",
    disabled: !stats.counts.Fail,
    onClick: () => ReportCompliance.explore(navigate, index.mappings(id).entries.filter(entry => entry.row.status === 'Fail').map(entry => entry.row), label + ' · Fail')
  }, stats.counts.Fail, " failed"), /*#__PURE__*/React.createElement("button", {
    className: "cmp-link",
    "aria-label": 'Remove ' + label,
    onClick: () => remove(id)
  }, "Remove")))));
}
function ComplianceHandoff({
  model,
  navigate
}) {
  const h = model.data.cmmcHandoff;
  const c = h?.Coverage;
  const practices = h?.Practices || [];
  const [level, setLevel] = React.useState('');
  const shown = level ? practices.filter(p => p.level === level) : practices;
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("h2", null, "CMMC practice coverage"), /*#__PURE__*/React.createElement("p", null, "The registry’s practice coverage is independent of this run’s mapped check results. A mapping alone cannot establish certification."), /*#__PURE__*/React.createElement("div", {
    className: "cmp-levels"
  }, ['L1', 'L2', 'L3'].map(key => {
    const counts = model.data.cmmcCoverage?.[key];
    const summary = h?.Summary?.[key];
    const rows = model.byFramework('cmmc').filter(row => ReportCompliance.profiles(row, 'cmmc').includes(key));
    return /*#__PURE__*/React.createElement("div", {
      className: "card",
      key: key
    }, /*#__PURE__*/React.createElement("h3", null, key), c?.['total' + key + 'Practices'] != null && /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("strong", null, c['covered' + key] ?? '—', " of ", c['total' + key + 'Practices'], " practices mapped"), c['gap' + key] != null && /*#__PURE__*/React.createElement("small", null, c['gap' + key], " without a mapping")), /*#__PURE__*/React.createElement("button", {
      className: "cmp-link",
      disabled: !rows.length,
      onClick: () => ReportCompliance.explore(navigate, rows, 'CMMC · ' + key)
    }, rows.length, " checks in this run"), counts && /*#__PURE__*/React.createElement("p", null, counts.pass, " pass · ", counts.fail, " failed · ", counts.warn, " warning · ", counts.review, " review · ", counts.info, " info"), summary && /*#__PURE__*/React.createElement("small", {
      className: "muted"
    }, summary.outOfScope, " out of scope · ", summary.partial, " partial · ", summary.coverable, " coverable · ", summary.inherent, " inherent"));
  })), !h ? /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, "Practice handoff information is unavailable for this run.") : /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "cmp-row"
  }, /*#__PURE__*/React.createElement("h2", null, "Practices requiring other evidence"), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: !practices.length,
    onClick: () => ReportCompliance.download(practices, 'CMMC-handoff.csv')
  }, "Download all practices")), /*#__PURE__*/React.createElement("p", null, h.Description), /*#__PURE__*/React.createElement("small", {
    className: "muted"
  }, [h.Generated, h.SchemaVersion && 'Schema ' + h.SchemaVersion].filter(Boolean).join(' · ')), /*#__PURE__*/React.createElement("div", {
    className: "cmp-row"
  }, /*#__PURE__*/React.createElement("label", null, "Practice level ", /*#__PURE__*/React.createElement("select", {
    value: level,
    onChange: e => setLevel(e.target.value)
  }, /*#__PURE__*/React.createElement("option", {
    value: ""
  }, "All levels"), ['L1', 'L2', 'L3'].map(k => /*#__PURE__*/React.createElement("option", {
    key: k
  }, k)))), /*#__PURE__*/React.createElement("span", {
    "aria-live": "polite"
  }, shown.length, " practices")), shown.map((p, i) => /*#__PURE__*/React.createElement("details", {
    className: "cmp-about",
    key: p.practiceId + i
  }, /*#__PURE__*/React.createElement("summary", null, p.practiceId, " · ", p.domain, " · ", p.classification), /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("strong", null, p.controlName)), p.description && /*#__PURE__*/React.createElement("p", null, p.description), /*#__PURE__*/React.createElement("p", null, p.reason), p.ezCmmc && /*#__PURE__*/React.createElement("p", null, "Included in the EZ-CMMC handoff.")))));
}
function CompliancePage({
  model,
  route,
  navigate,
  onWorkbook
}) {
  const index = ReportCompliance.catalog(model);
  const {
    defs,
    initial
  } = index;
  const scope = route.scope || {};
  const ids = [...defs.keys()];
  const visible = Array.isArray(scope.visible) ? ids.filter(id => scope.visible.includes(id)) : [initial].filter(Boolean);
  const id = visible.includes(scope.id) ? scope.id : visible[0];
  const mode = scope.mode || 'families';
  const selected = scope.selected || [];
  const query = scope.query || '';
  const update = patch => navigate('compliance', {
    scope: {
      ...scope,
      page: 0,
      ...patch
    }
  }, true);
  const resetView = {
    selected: [],
    query: '',
    mode: 'families'
  };
  const focus = value => update({
    ...resetView,
    id: value,
    visible: visible.includes(value) ? visible : [...visible, value]
  });
  const setVisible = next => update({
    visible: next,
    ...(next.includes(id) ? {} : {
      ...resetView,
      id: next[0]
    })
  });
  const remove = value => setVisible(visible.filter(k => k !== value));
  const compare = mode === 'compare';
  const handoff = mode === 'handoff' && id === 'cmmc';
  const view = React.useMemo(() => id && !compare && !handoff ? ReportCompliance.project(model, {
    id,
    selected,
    mode,
    query
  }) : null, [model, id, scope.selected, mode, query, compare, handoff]);
  const def = defs.get(id);
  const tabs = [['families', 'By family'], ['controls', 'Control IDs'], ['compare', 'Compare frameworks'], ...(id === 'cmmc' ? [['handoff', 'CMMC handoff']] : [])];
  return /*#__PURE__*/React.createElement("section", {
    className: "cmp",
    "aria-label": "Compliance"
  }, /*#__PURE__*/React.createElement("header", {
    className: "cmp-row"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("h1", null, "Compliance"), /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Review evidence mapped to each standard. Mappings support audit preparation and do not establish compliance.")), /*#__PURE__*/React.createElement(ComplianceWorkbook, {
    data: model.data,
    onWorkbook: onWorkbook
  })), !ids.length ? /*#__PURE__*/React.createElement("p", {
    className: "card"
  }, "This report contains no framework definitions or mappings.") : /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "cmp-row"
  }, /*#__PURE__*/React.createElement("label", {
    className: "cmp-pick"
  }, "Framework", /*#__PURE__*/React.createElement("select", {
    onChange: e => focus(e.target.value),
    value: id || ''
  }, !id && /*#__PURE__*/React.createElement("option", {
    value: "",
    disabled: true
  }, "Choose a framework"), [...defs].map(([key, item]) => /*#__PURE__*/React.createElement("option", {
    key: key,
    value: key
  }, item.full || key)))), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => navigate('compliance', {
      scope: {}
    }, true)
  }, "Reset"), /*#__PURE__*/React.createElement("details", {
    className: "cmp-manage"
  }, /*#__PURE__*/React.createElement("summary", null, "Manage comparison · ", visible.length, " of ", ids.length, " selected"), /*#__PURE__*/React.createElement("div", {
    className: "cmp-row"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => setVisible(ids)
  }, "Select all"), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => setVisible([])
  }, "Clear selection"), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: !id,
    onClick: () => update({
      mode: 'compare'
    })
  }, "Compare selected")), /*#__PURE__*/React.createElement("div", {
    className: "cmp-picker"
  }, [...defs].map(([key, item]) => /*#__PURE__*/React.createElement("label", {
    key: key
  }, /*#__PURE__*/React.createElement("input", {
    type: "checkbox",
    checked: visible.includes(key),
    onChange: e => e.target.checked ? setVisible([...visible, key]) : remove(key)
  }), item.full || key))))), !def ? /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, "Choose a framework or reset to the default selection.") : /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "cmp-row cmp-tabs",
    role: "group",
    "aria-label": "Compliance view"
  }, tabs.map(([key, name]) => /*#__PURE__*/React.createElement("button", {
    key: key,
    className: "cmp-link",
    "aria-pressed": mode === key,
    onClick: () => update({
      mode: key,
      query: ''
    })
  }, name))), compare ? /*#__PURE__*/React.createElement(ComplianceComparison, {
    index,
    visible,
    focus,
    remove,
    navigate
  }) : handoff ? /*#__PURE__*/React.createElement(ComplianceHandoff, {
    model,
    navigate
  }) : /*#__PURE__*/React.createElement(React.Fragment, null, view.totals.size > 0 && /*#__PURE__*/React.createElement("details", {
    className: "cmp-about",
    open: selected.length > 0 || undefined
  }, /*#__PURE__*/React.createElement("summary", null, "Profiles · ", selected.length ? selected.join(', ') : 'All profiles'), /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Includes any selected profile. Counts show all checks with that designation. Profiles may overlap."), /*#__PURE__*/React.createElement("div", {
    className: "cmp-row"
  }, [...view.totals].map(([key, count]) => /*#__PURE__*/React.createElement("button", {
    key: key,
    className: "btn",
    disabled: !count,
    "aria-pressed": selected.includes(key),
    onClick: () => update({
      selected: selected.includes(key) ? selected.filter(k => k !== key) : [...selected, key]
    })
  }, key, " · ", count)))), /*#__PURE__*/React.createElement("div", {
    className: "cmp-row"
  }, /*#__PURE__*/React.createElement("input", {
    type: "search",
    value: query,
    placeholder: mode === 'controls' ? 'Find a control ID' : 'Find a family',
    "aria-label": "Filter mappings",
    onChange: e => update({
      query: e.target.value
    })
  }), (selected.length > 0 || query) && /*#__PURE__*/React.createElement("button", {
    className: "cmp-link",
    onClick: () => update({
      selected: [],
      query: ''
    })
  }, "Clear filters"), view.stats.counts.Fail > 0 && /*#__PURE__*/React.createElement("button", {
    className: "cmp-link",
    onClick: () => ReportCompliance.explore(navigate, view.rows.filter(row => row.status === 'Fail'), (def.full || id) + ' · Fail')
  }, "View gaps · ", view.stats.counts.Fail, " failed")), /*#__PURE__*/React.createElement(ComplianceSummary, {
    scope: view,
    navigate: navigate
  }), /*#__PURE__*/React.createElement(ComplianceTable, {
    scope: view,
    navigate,
    page: scope.page,
    update
  })))));
}
function ComplianceCodes({
  model,
  id,
  codes,
  navigate,
  parents = false
}) {
  const [limit, setLimit] = React.useState(16);
  return /*#__PURE__*/React.createElement("div", {
    className: "cmp-row cmp-codes"
  }, codes.slice(0, limit).map(code => /*#__PURE__*/React.createElement("button", {
    key: code,
    className: "cmp-link",
    onClick: () => ReportCompliance.explore(navigate, ReportCompliance.related(model, id, code, parents), id + ' · ' + code)
  }, code)), codes.length > limit && /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => setLimit(limit + 32)
  }, "Show more (", codes.length - limit, " remaining)"));
}
function FindingMappings({
  model,
  row,
  navigate,
  onWorkbook
}) {
  const {
    defs
  } = ReportCompliance.catalog(model);
  const frameworks = ReportCompliance.memberships(row);
  return /*#__PURE__*/React.createElement("section", {
    className: "cmp cmp-mappings",
    "aria-label": "Finding mappings"
  }, /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, frameworks.length ? 'Select a control to see its related checks or a framework to review its scope.' : 'No framework mappings were recorded for this finding.'), frameworks.map(id => {
    const def = defs.get(id);
    const codes = ReportCompliance.controls(row, id);
    const profiles = ReportCompliance.profiles(row, id);
    const parents = id === 'mitre-attack' && ReportCompliance.attackParents(codes);
    return /*#__PURE__*/React.createElement("div", {
      className: "cmp-reference",
      key: id
    }, /*#__PURE__*/React.createElement("button", {
      className: "cmp-link cmp-name",
      onClick: () => navigate('compliance', {
        scope: {
          id,
          visible: [id]
        }
      })
    }, def?.full || id), profiles.length > 0 && /*#__PURE__*/React.createElement("p", null, "Profiles · ", profiles.join(', ')), !codes.length ? /*#__PURE__*/React.createElement("small", {
      className: "muted"
    }, "Control ID unavailable") : parents?.length ? /*#__PURE__*/React.createElement(React.Fragment, null, parents.length <= 8 ? /*#__PURE__*/React.createElement(ComplianceCodes, {
      model,
      id,
      navigate,
      codes: parents,
      parents: true
    }) : /*#__PURE__*/React.createElement("p", null, "Broad mapping · ", parents.length, " parent techniques"), /*#__PURE__*/React.createElement("details", {
      className: "cmp-about"
    }, /*#__PURE__*/React.createElement("summary", null, "All mapped IDs (", codes.length, ")"), /*#__PURE__*/React.createElement(ComplianceCodes, {
      model,
      id,
      navigate,
      codes
    }))) : /*#__PURE__*/React.createElement(ComplianceCodes, {
      model,
      id,
      navigate,
      codes
    }));
  }), /*#__PURE__*/React.createElement(ComplianceWorkbook, {
    data: model.data,
    row: row,
    onWorkbook: onWorkbook
  }));
}
reportViews.compliance = CompliancePage;
reportViews.mappings = FindingMappings;

// Display adapters only. Always retain the recorded values and conservative fallbacks.
const ReportEvidence = (() => {
  const present = v => v != null && (typeof v !== 'string' || v.trim() !== '');
  const text = v => typeof v === 'string' ? v : JSON.stringify(v, null, 2) ?? '';
  function decode(input) {
    let value = input;
    if (typeof value === 'string') {
      try {
        value = JSON.parse(value);
      } catch {/* Plain text from an older producer */}
      if (typeof value === 'string' && /^[\[{]/.test(value.trim())) {
        try {
          value = JSON.parse(value);
        } catch {/* Preserve the string */}
      }
    }
    return present(value) && !(typeof value === 'object' && !Object.keys(value).length) ? value : null;
  }
  function grants(row, value) {
    if (!/^ENTRA-ENTAPP-010(?:\.\d+)?$/.test(row.checkId) || typeof value !== 'string') return;
    const m = /^(\d+) finding\(s\): (.+)$/.exec(value);
    if (!m) return;
    const entries = m[2].split('; ');
    if (entries.length !== Number(m[1])) return;
    const apps = new Map(),
      rights = new Map();
    for (const entry of entries) {
      const parts = /^([^;:\r\n]+): ([\w-]+(?:\.[\w-]+)+)$/.exec(entry);
      if (!parts || !parts[1].trim() || parts[1].trim() !== parts[1]) return;
      const [, app, right] = parts;
      if (!apps.has(app)) apps.set(app, new Set());
      if (apps.get(app).has(right)) return;
      apps.get(app).add(right);
      if (!rights.has(right)) rights.set(right, []);
      rights.get(right).push(app);
    }
    const groups = new Map();
    let shared = 0;
    for (const [right, names] of rights) {
      if (names.length > 1) shared++;
      names.sort();
      const key = JSON.stringify(names);
      if (!groups.has(key)) groups.set(key, {
        names,
        entries: []
      });
      groups.get(key).entries.push(right);
    }
    return {
      apps: [...apps].map(([app, list]) => ({
        names: [app],
        entries: [...list]
      })),
      groups: [...groups.values()].sort((a, b) => b.names.length - a.names.length),
      shared,
      count: entries.length,
      distinct: rights.size
    };
  }
  const normalize = v => typeof v === 'string' ? v.trim().toLowerCase() : '';
  function records(sources, name) {
    const tables = sources.filter(s => s.fileName === name && s.availability === 'Available');
    if (tables.length !== 1) return [];
    const [table] = tables,
      headers = table.columns || table.headers;
    if (!Array.isArray(headers) || new Set(headers).size !== headers.length || !Array.isArray(table.rows) || table.rows.length !== table.rowCount) return [];
    return table.rows.flatMap((cells, i) => Array.isArray(cells) && cells.length === headers.length ? [{
      data: Object.fromEntries(headers.map((key, j) => [key, cells[j]])),
      sourceId: table.sourceId,
      ordinal: i + 1
    }] : []);
  }
  function related(sources) {
    const roles = records(sources, '04-Admin-Roles.csv').filter(r => r.data.RoleName === 'Global Administrator');
    const mfa = records(sources, '03-MFA-Report.csv');
    const id = r => normalize(r.data.MemberId || r.data.UserId || r.data.ObjectId || r.data.Id);
    const upn = r => normalize(r.data.UserPrincipalName || r.data.MemberUPN);
    function index(rows, key) {
      const result = new Map();
      for (const row of rows) {
        const k = key(row);
        if (k) result.set(k, result.has(k) ? null : row);
      }
      return result;
    }
    const identities = index(mfa, id),
      names = index(mfa, upn);
    const roleIds = index(roles, id),
      roleNames = index(roles, upn);
    return roles.flatMap(role => {
      const byId = identities.has(id(role));
      const reg = byId ? identities.get(id(role)) : names.get(upn(role));
      if (!reg || (byId ? roleIds.get(id(role)) !== role : roleNames.get(upn(role)) !== role)) return [];
      if (id(role) && id(reg) && id(reg) !== id(role)) return [];
      return [{
        role,
        reg
      }];
    });
  }
  function details(row) {
    const e = row.evidence || {};
    const observed = present(e.observedValue) ? e.observedValue : row.current;
    const expected = present(e.expectedValue) ? e.expectedValue : row.recommended;
    const fields = [['Source', e.evidenceSource], ['Method', e.collectionMethod], ['Collected', e.evidenceTimestamp], ['Permission', e.permissionRequired], ['Confidence', e.confidence], ['Limitations', e.limitations]].filter(([, v]) => present(v));
    const list = /^(CA-REPORTONLY|ENTRA-STALEADMIN)-001(?:\.\d+)?$/.test(row.checkId) && typeof observed === 'string' && /^((\d+) [^:]+): (.+)$/.exec(observed);
    const items = list ? list[3].split('; ') : [];
    const verified = items.length > 1 && items.length === Number(list[2]) && items.every(v => v.trim() && !v.includes(';')) && new Set(items).size === items.length;
    return {
      observed,
      expected,
      fields,
      raw: decode(e.raw),
      grants: grants(row, observed),
      list: verified ? {
        heading: list[1],
        items
      } : null
    };
  }
  return {
    details,
    grants,
    text,
    present,
    related
  };
})();
function GrantComparison({
  grants
}) {
  const [byApp, select] = useState(false);
  const labels = {
    'Policy.ReadWrite.ConditionalAccess': 'Conditional Access',
    'Policy.ReadWrite.AuthenticationMethod': 'Authentication methods',
    'User.ReadWrite.All': 'Users',
    'Domain.ReadWrite.All': 'Domains',
    'Application.ReadWrite.All': 'Applications',
    'Organization.ReadWrite.All': 'Organization',
    'RoleManagement.ReadWrite.Directory': 'Directory roles',
    'DeviceManagementConfiguration.ReadWrite.All': 'Device configuration'
  };
  const multi = grants.apps.length > 1;
  return /*#__PURE__*/React.createElement("section", {
    "aria-label": "Observed permissions",
    className: "observed-grants"
  }, /*#__PURE__*/React.createElement("div", {
    className: "ex-between"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("h3", null, grants.count, " ", grants.count === 1 ? 'grant' : 'grants', " across ", grants.apps.length, " ", multi ? 'apps' : 'app'), /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, grants.distinct, " distinct permissions", multi && ' · ' + grants.shared + ' shared')), multi && /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, ['Compare', 'By app'].map((name, i) => /*#__PURE__*/React.createElement("button", {
    key: name,
    type: "button",
    className: "btn",
    "aria-pressed": byApp === !!i,
    onClick: () => select(!!i)
  }, name)))), (byApp ? grants.apps : grants.groups).map(({
    names,
    entries
  }) => /*#__PURE__*/React.createElement("section", {
    className: "grant-set",
    key: JSON.stringify(names)
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("strong", null, names.length === 1 ? names[0] + (!byApp && multi ? ' only' : '') : names.length === grants.apps.length ? names.length === 2 ? 'Shared by both apps' : 'Shared by all apps' : 'Shared by ' + names.length + ' apps'), /*#__PURE__*/React.createElement("span", null, entries.length), names.length > 1 && /*#__PURE__*/React.createElement("small", null, names.join(' · '))), /*#__PURE__*/React.createElement("ul", null, entries.map(token => /*#__PURE__*/React.createElement("li", {
    key: token
  }, labels[token] && /*#__PURE__*/React.createElement("span", null, labels[token]), /*#__PURE__*/React.createElement("code", null, token)))))), /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Grouped by recorded display name. Check the original observation if apps share a name."));
}
function EvidencePairs({
  pairs
}) {
  return /*#__PURE__*/React.createElement("dl", {
    className: "ex-pairs"
  }, pairs.map(([label, v]) => /*#__PURE__*/React.createElement("div", {
    key: label
  }, /*#__PURE__*/React.createElement("dt", null, label), /*#__PURE__*/React.createElement("dd", null, Array.isArray(v) && v.length ? /*#__PURE__*/React.createElement("ul", null, v.map((item, i) => /*#__PURE__*/React.createElement("li", {
    key: i
  }, ReportEvidence.text(item)))) : ReportEvidence.text(v)))));
}
function RecordedEvidence({
  row,
  model,
  navigate,
  route,
  copyText
}) {
  const {
    observed,
    expected,
    fields,
    raw,
    grants,
    list
  } = ReportEvidence.details(row);
  const admin = /^ENTRA-ADMIN-004(?:\.\d+)?$/.test(row.checkId);
  const related = useMemo(() => {
    if (!admin) return [];
    if (typeof ReportAssessment === 'undefined') return ReportEvidence.related(model.sources);
    const sources = ReportAssessment.sources(model).filter(s => ['04-Admin-Roles.csv', '03-MFA-Report.csv'].includes(s.fileName));
    return ReportEvidence.related(sources.map(s => ({
      ...s,
      rows: ReportAssessment.tableFor(model, s)?.rows
    })));
  }, [admin, model]);
  const source = row.sourceRef;
  const go = ref => navigate('assessment', {
    tab: 'sources',
    sourceId: ref.sourceId,
    ordinal: ref.ordinal
  });
  const hasGuide = (admin || /^ENTRA-ENTAPP-010(?:\.\d+)?$/.test(row.checkId)) && !fields.some(([label]) => ['Source', 'Method'].includes(label));
  const summary = observed === '' ? 'Empty value' : observed ?? 'No observation recorded';
  return /*#__PURE__*/React.createElement("div", {
    className: "ex-detail"
  }, grants ? /*#__PURE__*/React.createElement(GrantComparison, {
    grants: grants
  }) : list ? /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement("h3", null, list.heading), /*#__PURE__*/React.createElement("ul", null, list.items.map(item => /*#__PURE__*/React.createElement("li", {
    key: item
  }, item)))) : null, /*#__PURE__*/React.createElement(EvidencePairs, {
    pairs: [...(!grants && !list ? [['Observed value', summary]] : []), ...(ReportEvidence.present(expected) ? [['Expected value', expected]] : [])]
  }), fields.length > 0 && /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement("h3", null, "Recorded details"), /*#__PURE__*/React.createElement(EvidencePairs, {
    pairs: fields
  })), hasGuide && /*#__PURE__*/React.createElement("section", {
    className: "ex-note"
  }, /*#__PURE__*/React.createElement("h3", null, "How this check works"), /*#__PURE__*/React.createElement("p", null, admin ? 'The collector checks Global Administrators against Microsoft Graph registration records for MFA and phishing-resistant methods.' : 'The collector checks service principals owned by the tenant, excluding managed identities. It resolves app role assignments and compares them with the Tier 0 permission list.'), /*#__PURE__*/React.createElement("small", null, "Check design from ", admin ? 'EntraAdminRoleChecks.ps1' : 'Get-EntAppSecurityConfig.ps1', " at 95c3f19. This run omitted the source and method.")), source && /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement("h3", null, "Source record"), /*#__PURE__*/React.createElement("button", {
    type: "button",
    className: "shell-link",
    onClick: () => go(source)
  }, source.fileName, " · record ", source.ordinal, " →")), !!related.length && /*#__PURE__*/React.createElement("details", {
    open: !!route.showRelated,
    onToggle: e => {
      if (!!route.showRelated !== e.currentTarget.open) navigate(route.view, {
        ...route,
        showRelated: e.currentTarget.open
      }, true);
    }
  }, /*#__PURE__*/React.createElement("summary", null, "Related administrator records (", related.length, ")"), /*#__PURE__*/React.createElement("p", null, "Unique matches in this assessment by object ID or user principal name. Includes registered administrators."), /*#__PURE__*/React.createElement("div", {
    className: "table-wrap"
  }, /*#__PURE__*/React.createElement("table", null, /*#__PURE__*/React.createElement("thead", null, /*#__PURE__*/React.createElement("tr", null, /*#__PURE__*/React.createElement("th", null, "Global Administrator"), /*#__PURE__*/React.createElement("th", null, "Registered"), /*#__PURE__*/React.createElement("th", null, "Method strength"))), /*#__PURE__*/React.createElement("tbody", null, related.map(({
    role,
    reg
  }) => /*#__PURE__*/React.createElement("tr", {
    key: role.ordinal
  }, /*#__PURE__*/React.createElement("th", {
    scope: "row"
  }, /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => go(role)
  }, role.data.MemberDisplayName || role.data.MemberUPN || 'View role')), /*#__PURE__*/React.createElement("td", null, String(reg.data.IsMfaRegistered ?? 'Unavailable')), /*#__PURE__*/React.createElement("td", null, /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => go(reg)
  }, reg.data.MfaStrength || 'View registration')))))))), raw !== null && /*#__PURE__*/React.createElement("details", null, /*#__PURE__*/React.createElement("summary", null, "Raw evidence"), /*#__PURE__*/React.createElement("pre", null, ReportEvidence.text(raw))), /*#__PURE__*/React.createElement("details", null, /*#__PURE__*/React.createElement("summary", null, "Original observation"), /*#__PURE__*/React.createElement("pre", null, ReportEvidence.text(observed))), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => copyText(JSON.stringify({
      checkId: row.checkId,
      source,
      observed,
      expected,
      ...row.evidence
    }, null, 2))
  }, "Copy evidence"));
}

// Shared filtered population for the list, drawer navigation, print and downloads.
const ReportExplore = (() => {
  const labels = {
    status: 'Status',
    finding: 'Finding',
    domain: 'Domain',
    controlId: 'Control #',
    checkId: 'Check ID',
    sequence: 'Sequence',
    severity: 'Severity',
    frameworks: 'Frameworks'
  };
  const filterNames = {
    status: 'Status',
    sequence: 'Sequence',
    severity: 'Severity',
    framework: 'Framework',
    domain: 'Domain',
    profile: 'Profile',
    area: 'Security area',
    effort: 'Effort'
  };
  const lanes = {
    now: 'Now',
    soon: 'Next',
    later: 'Later'
  };
  const list = v => (Array.isArray(v) ? v : v == null ? [] : [v]).filter(Boolean);
  const facets = new WeakMap();
  function index(model) {
    if (facets.has(model)) return facets.get(model);
    const areas = reportViews.areas?.(model) || [];
    const areaIds = new Map();
    for (const area of areas) for (const id of area.ids) {
      if (!areaIds.has(id)) areaIds.set(id, []);
      areaIds.get(id).push(area.id);
    }
    const names = new Map((model.data.frameworks || []).map(def => [def.frameworkId || def.id, def.label]));
    const groups = Object.fromEntries(Object.keys(filterNames).map(k => [k, new Set()]));
    const entries = model.findings.filter(row => !row.hidden).map(row => {
      const meta = Object.entries(row.fwMeta || {});
      const controls = [...new Set(meta.flatMap(([, m]) => list(m?.controlId)))];
      const framework = [...new Set([...list(row.frameworks), ...meta.map(([k]) => k)])];
      const values = {
        status: list(row.status),
        sequence: list(row.effectiveLane),
        severity: list(row.severity),
        framework,
        domain: list(row.domain),
        profile: [...new Set(meta.flatMap(([, m]) => list(m?.profiles)))],
        area: areaIds.get(row.instanceId) || [],
        effort: list(row.effort)
      };
      for (const [key, options] of Object.entries(values)) for (const option of options) groups[key].add(option);
      const cells = {
        status: row.status,
        finding: row.setting,
        domain: row.domain,
        controlId: controls.join(', '),
        checkId: row.checkId,
        sequence: lanes[row.effectiveLane],
        severity: row.severity,
        frameworks: framework.map(id => names.get(id) || id).join(', ')
      };
      const text = [...Object.values(cells), ...Object.values(values).flat(), row.category, row.section, row.current, row.recommended, row.remediation, row.sourceRef?.fileName, row.evidence?.evidenceSource].join(' ').toLowerCase();
      return {
        row,
        text,
        values,
        cells
      };
    });
    const name = (k, v) => k === 'area' ? areas.find(a => a.id === v)?.label || v : k === 'framework' ? names.get(v) || v : k === 'sequence' ? lanes[v] || v : v;
    const out = {
      name,
      entries,
      groups
    };
    facets.set(model, out);
    return out;
  }
  function select(model, route, preferences) {
    const {
      entries
    } = index(model);
    const scope = Array.isArray(route.ids) ? new Set(route.ids) : null;
    const filters = route.filters || (scope ? {} : preferences.filters || {});
    const wanted = Object.entries(filters || {}).filter(([k, v]) => Object.hasOwn(filterNames, k) && v.length);
    const words = (route.query || '').trim().toLowerCase().split(/\s+/).filter(Boolean);
    const results = entries.filter(({
      row,
      text,
      values
    }) => {
      if (scope && !scope.has(row.instanceId)) return false;
      if (!words.every(w => text.includes(w))) return false;
      if (!wanted.every(([key, set]) => values[key].some(id => set.includes(id)))) return false;
      if (filters.framework?.length && filters.profile?.length) {
        return filters.framework.some(id => list(row.fwMeta?.[id]?.profiles).some(p => filters.profile.includes(p)));
      }
      return true;
    });
    const sort = preferences.sort;
    if (sort?.key) {
      const collate = new Intl.Collator(undefined, {
        numeric: true,
        sensitivity: 'base'
      });
      results.sort((a, b) => (sort.dir === 'desc' ? -1 : 1) * collate.compare(a.cells[sort.key] ?? '', b.cells[sort.key] ?? ''));
    }
    return results;
  }
  function csv(entries) {
    const cell = value => {
      const v = String(value ?? '');
      return '"' + (/^\s*[=+@-]|^[\t\r\n]/.test(v) ? "'" : '') + v.replaceAll('"', '""') + '"';
    };
    return '\uFEFF' + [Object.values(labels), ...entries.map(e => Object.keys(labels).map(k => e.cells[k]))].map(cells => cells.map(cell).join(',')).join('\r\n');
  }
  function download(entries) {
    const url = URL.createObjectURL(new Blob([csv(entries)], {
      type: 'text/csv;charset=utf-8'
    }));
    const link = document.createElement('a');
    link.href = url;
    link.download = 'Assessment-Findings.csv';
    link.click();
    setTimeout(() => URL.revokeObjectURL(url), 30000);
  }
  return {
    index,
    select,
    labels,
    filterNames,
    lanes,
    csv,
    download
  };
})();
function ExploreTableSettings({
  preferences: p,
  setPreferences: update
}) {
  return /*#__PURE__*/React.createElement("details", {
    className: "ex-config"
  }, /*#__PURE__*/React.createElement("summary", null, "Columns"), /*#__PURE__*/React.createElement("div", {
    className: "ex-options"
  }, p.colOrder.map((key, i) => {
    const label = ReportExplore.labels[key],
      visible = !p.colHidden.includes(key);
    const move = by => {
      const order = [...p.colOrder];
      order.splice(i, 1);
      order.splice(i + by, 0, key);
      update({
        colOrder: order
      });
    };
    return /*#__PURE__*/React.createElement("div", {
      key: key,
      className: "ex-option"
    }, /*#__PURE__*/React.createElement("label", null, /*#__PURE__*/React.createElement("input", {
      type: "checkbox",
      checked: visible,
      disabled: key === 'finding',
      onChange: () => update({
        colHidden: visible ? [...p.colHidden, key] : p.colHidden.filter(k => k !== key)
      })
    }), " ", label), /*#__PURE__*/React.createElement("input", {
      type: "range",
      min: "80",
      max: "600",
      step: "10",
      "aria-label": label + ' width',
      disabled: !visible,
      value: p.colWidths[key] ?? (key === 'finding' ? 320 : 150),
      onChange: e => update({
        colWidths: {
          ...p.colWidths,
          [key]: Number(e.target.value)
        }
      })
    }), /*#__PURE__*/React.createElement("button", {
      className: "btn",
      "aria-label": 'Move ' + label + ' left',
      disabled: !i,
      onClick: () => move(-1)
    }, "←"), /*#__PURE__*/React.createElement("button", {
      className: "btn",
      "aria-label": 'Move ' + label + ' right',
      disabled: i === p.colOrder.length - 1,
      onClick: () => move(1)
    }, "→"));
  }), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => update({
      colHidden: ['checkId', 'frameworks'],
      colWidths: {},
      sort: null,
      colOrder: Object.keys(ReportExplore.labels)
    })
  }, "Reset columns and sorting")));
}
function ExploreMatch({
  value,
  query
}) {
  const str = String(value ?? '—');
  const parts = query.trim().split(/\s+/).filter(Boolean).map(w => w.replace(/[.*+?^$()|[\]{}\\]/g, '\\$&'));
  if (!parts.length) return str;
  return str.split(new RegExp('(' + parts.join('|') + ')', 'gi')).map((s, i) => i % 2 ? /*#__PURE__*/React.createElement("mark", {
    key: i
  }, s) : s);
}
function ExplorePage(props) {
  const {
    model,
    route,
    preferences: p,
    setPreferences: update,
    navigate,
    openFinding
  } = props;
  const {
    groups,
    name,
    entries
  } = ReportExplore.index(model);
  const query = route.query || '';
  const scoped = Array.isArray(route.ids);
  const filters = route.filters || (scoped ? {} : p.filters);
  const rows = useMemo(() => ReportExplore.select(model, route, p), [model, route.ids, query, filters, p]);
  const size = route.pageSize || 25;
  const pages = Math.max(1, Math.ceil(rows.length / size));
  const page = Math.min(route.page || 1, pages);
  const fields = p.colOrder.filter(k => !p.colHidden.includes(k));
  const change = opts => navigate('explore', {
    ...route,
    page: 1,
    ...opts
  }, true);
  const setFilters = next => {
    if (scoped || route.filters) change({
      filters: next
    });else {
      update({
        filters: next
      });
      change({
        filters: undefined
      });
    }
  };
  const tags = Object.entries(filters).flatMap(([key, values]) => values.map(value => [key, value]));
  const toggle = (key, value) => {
    const sel = filters[key] || [];
    setFilters({
      ...filters,
      [key]: sel.includes(value) ? sel.filter(v => v !== value) : [...sel, value]
    });
  };
  const sort = key => update({
    sort: {
      key,
      dir: p.sort?.key === key && p.sort.dir === 'asc' ? 'desc' : 'asc'
    }
  });
  const ids = rows.map(r => r.row.instanceId);
  const pageLink = (row, tab) => openFinding(row.instanceId, tab, ids);
  const selected = scoped ? new Set(route.ids) : null;
  const areaRows = key => Array.from(groups[key]).map(value => {
    const matches = entries.filter(e => e.values[key].includes(value) && (!selected || selected.has(e.row.instanceId)));
    const measured = ReportModel.summarize(matches.map(r => r.row));
    return /*#__PURE__*/React.createElement("button", {
      key: value,
      className: "card",
      onClick: () => change({
        section: 'findings',
        filters: {
          [key]: [value]
        },
        query: ''
      })
    }, /*#__PURE__*/React.createElement("strong", null, name(key, value)), /*#__PURE__*/React.createElement("span", null, matches.length, " findings · ", measured.open, " open"), /*#__PURE__*/React.createElement("small", null, measured.observed.denominator ? measured.observed.percent + '% passing' : 'No measured checks'));
  });
  const section = route.section || 'findings';
  return /*#__PURE__*/React.createElement("section", {
    className: "ex-page"
  }, /*#__PURE__*/React.createElement("div", {
    className: "ex-between"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("span", {
    className: "eyebrow"
  }, "Assessment results"), /*#__PURE__*/React.createElement("h1", null, route.title || route.label || 'Explore')), scoped && /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => {
      update({
        filters: {}
      });
      navigate('explore');
    }
  }, "Show all findings")), /*#__PURE__*/React.createElement("div", {
    className: "tabs"
  }, Object.entries({
    findings: 'Findings',
    area: 'Security areas',
    domain: 'Domains'
  }).map(([key, label]) => /*#__PURE__*/React.createElement("button", {
    key: key,
    "aria-pressed": section === key,
    onClick: () => change({
      section: key
    })
  }, label))), section !== 'findings' ? /*#__PURE__*/React.createElement("div", {
    className: "ex-summary"
  }, groups[section]?.size ? areaRows(section) : /*#__PURE__*/React.createElement("p", null, "No ", section, " groups for the collected checks.")) : /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "ex-toolbar"
  }, /*#__PURE__*/React.createElement("input", {
    type: "search",
    "aria-label": "Filter findings",
    placeholder: "Search checks, values, controls or sources",
    value: query,
    onChange: e => change({
      query: e.target.value
    }),
    onKeyDown: e => {
      if (e.key === 'Enter' && rows.length) pageLink(rows[e.shiftKey ? rows.length - 1 : 0].row, 'finding');
    }
  }), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => {
      setFilters({});
      change({
        query: '',
        filters: scoped || route.filters ? {} : undefined
      });
    }
  }, "Reset filters"), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: !rows.length,
    onClick: () => ReportExplore.download(rows)
  }, "Export ", rows.length, " results")), /*#__PURE__*/React.createElement("div", {
    className: "ex-filterbar"
  }, Object.entries(groups).map(([key, values]) => values.size ? /*#__PURE__*/React.createElement("details", {
    key: key
  }, /*#__PURE__*/React.createElement("summary", null, ReportExplore.filterNames[key], filters[key]?.length ? ' (' + filters[key].length + ')' : ''), /*#__PURE__*/React.createElement("div", null, [...values].sort().map(v => /*#__PURE__*/React.createElement("label", {
    key: v
  }, /*#__PURE__*/React.createElement("input", {
    type: "checkbox",
    checked: filters[key]?.includes(v) || false,
    onChange: () => toggle(key, v)
  }), " ", name(key, v))))) : null)), !!tags.length && /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, tags.map(([key, v]) => /*#__PURE__*/React.createElement("button", {
    key: key + v,
    className: "btn",
    onClick: () => toggle(key, v)
  }, name(key, v), " ×"))), /*#__PURE__*/React.createElement("div", {
    className: "ex-between"
  }, /*#__PURE__*/React.createElement("strong", {
    role: "status"
  }, rows.length, " of ", scoped ? route.ids.length : entries.length, " findings"), /*#__PURE__*/React.createElement(ExploreTableSettings, props)), rows.length ? /*#__PURE__*/React.createElement("div", {
    className: "table-wrap ex-results",
    tabIndex: "0",
    "aria-label": "Filtered findings",
    role: "region"
  }, /*#__PURE__*/React.createElement("table", null, /*#__PURE__*/React.createElement("colgroup", null, fields.map(key => /*#__PURE__*/React.createElement("col", {
    key: key,
    style: {
      width: p.colWidths[key] || (key === 'finding' ? 330 : 140)
    }
  }))), /*#__PURE__*/React.createElement("thead", null, /*#__PURE__*/React.createElement("tr", null, fields.map(key => /*#__PURE__*/React.createElement("th", {
    scope: "col",
    key: key,
    "aria-sort": p.sort?.key === key ? p.sort.dir === 'asc' ? 'ascending' : 'descending' : 'none'
  }, /*#__PURE__*/React.createElement("button", {
    onClick: () => sort(key)
  }, ReportExplore.labels[key], " ", p.sort?.key === key ? p.sort.dir === 'asc' ? '↑' : '↓' : '↕'))))), /*#__PURE__*/React.createElement("tbody", null, rows.slice((page - 1) * size, page * size).map(({
    row,
    cells
  }) => /*#__PURE__*/React.createElement("tr", {
    key: row.instanceId
  }, fields.map(key => /*#__PURE__*/React.createElement("td", {
    key: key,
    "data-col": key,
    "data-label": ReportExplore.labels[key]
  }, key === 'finding' ? /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => pageLink(row, 'finding')
  }, /*#__PURE__*/React.createElement(ExploreMatch, {
    value: row.setting || row.checkId,
    query: query
  })), /*#__PURE__*/React.createElement("small", null, /*#__PURE__*/React.createElement(ExploreMatch, {
    value: row.checkId,
    query: query
  }), row.decision && ' · ' + row.decision.type + ' (' + row.decision.state + ')'), /*#__PURE__*/React.createElement("button", {
    className: "ex-evidence",
    onClick: () => pageLink(row, 'evidence')
  }, "Evidence →")) : /*#__PURE__*/React.createElement("span", {
    "data-result": key === 'status' ? row.status : undefined
  }, /*#__PURE__*/React.createElement(ExploreMatch, {
    value: cells[key] || '—',
    query: query
  }))))))))) : /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, "No matching results. Check the selected scope or reset filters."), /*#__PURE__*/React.createElement("div", {
    className: "ex-between"
  }, /*#__PURE__*/React.createElement("label", null, "Rows per page ", /*#__PURE__*/React.createElement("select", {
    value: size,
    onChange: e => change({
      pageSize: Number(e.target.value)
    })
  }, [25, 50, 100].map(n => /*#__PURE__*/React.createElement("option", {
    key: n
  }, n)))), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: page <= 1,
    onClick: () => change({
      page: page - 1
    })
  }, "Previous"), /*#__PURE__*/React.createElement("span", null, "Page ", page, " of ", pages), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: page >= pages,
    onClick: () => change({
      page: page + 1
    })
  }, "Next")))));
}
reportViews.explore = ExplorePage;
function FindingOverview({
  row,
  selectTab,
  plan
}) {
  const {
    grants,
    observed,
    expected,
    list
  } = ReportEvidence.details(row);
  const refs = (row.references || []).filter(ref => {
    try {
      return new URL(ref.url).protocol === 'https:';
    } catch {
      return false;
    }
  });
  const lines = String(row.remediation || '').split(/(\x60\x60\x60[\s\S]*?\x60\x60\x60|\x60[^\x60\n]+\x60)/);
  const note = row.decision;
  const planning = plan?.[row.instanceId] || {};
  const pairs = [['Current', grants ? grants.count + ' grants across ' + grants.apps.length + ' apps' : list?.heading || (observed === '' ? 'Empty value' : observed ?? 'No observation recorded')], ['Recommended', expected], ['Owner', planning.owner || row.owner], ['Ticket', planning.ticket || row.ticket], ['Risk', row.impact], ['Rationale', row.rationale], ['Category', row.category], ['Effort', row.effort], ['Section', row.section]].filter(([, v]) => ReportEvidence.present(v));
  return /*#__PURE__*/React.createElement("div", {
    className: "ex-detail"
  }, row.intentDesign && /*#__PURE__*/React.createElement("section", {
    className: "ex-note"
  }, /*#__PURE__*/React.createElement("strong", null, "Configured by design"), /*#__PURE__*/React.createElement("p", null, row.intentRationale)), note && /*#__PURE__*/React.createElement("section", {
    className: "ex-note"
  }, /*#__PURE__*/React.createElement("strong", null, note.type, " · ", note.state), /*#__PURE__*/React.createElement("p", null, note.justification), /*#__PURE__*/React.createElement("small", null, note.approvedBy, " ", note.expiresAt && ' · Expires ' + note.expiresAt)), /*#__PURE__*/React.createElement(EvidencePairs, {
    pairs: pairs
  }), (grants || list) && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => selectTab('evidence')
  }, grants ? 'Compare permissions' : 'Show list', " →"), row.remediation && /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement("h3", null, "Recommended steps"), /*#__PURE__*/React.createElement("div", {
    className: "ex-guidance"
  }, lines.map((line, i) => line.startsWith('\x60\x60\x60') ? /*#__PURE__*/React.createElement("pre", {
    key: i
  }, line.slice(3, -3)) : line.startsWith('\x60') ? /*#__PURE__*/React.createElement("code", {
    key: i
  }, line.slice(1, -1)) : line))), !!refs.length && /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement("h3", null, "References"), refs.map((ref, i) => /*#__PURE__*/React.createElement("p", {
    key: i
  }, /*#__PURE__*/React.createElement("a", {
    href: ref.url,
    rel: "noopener noreferrer",
    target: "_blank"
  }, ref.title || ref.url, " ↗")))));
}
function ExploreFinding(props) {
  const {
    row,
    selectTab,
    tab,
    ids,
    openFinding,
    copyLink,
    copyText,
    model,
    navigate
  } = props;
  const position = ids.indexOf(row.instanceId);
  const tabs = {
    finding: 'Finding',
    evidence: 'Evidence',
    mappings: 'Mappings',
    history: 'History'
  };
  const Mapping = reportViews.mappings,
    History = reportViews.history;
  const ticket = [row.checkId + ' · ' + row.setting, row.status + ' · ' + row.severity, 'Observed: ' + ReportEvidence.text(row.current), 'Expected: ' + ReportEvidence.text(row.recommended), row.remediation, ...(row.references || []).map(ref => ref.url).filter(url => /^https:\/\//i.test(url))].filter(Boolean).join('\n');
  const body = useRef(null);
  useLayoutEffect(() => {
    const dialog = body.current?.closest('dialog');
    if (dialog) dialog.scrollTop = 0;
  }, [row.instanceId, tab]);
  return /*#__PURE__*/React.createElement("article", {
    className: "ex-drawer",
    ref: body
  }, /*#__PURE__*/React.createElement("header", null, /*#__PURE__*/React.createElement("p", {
    className: "eyebrow"
  }, row.domain || row.section, " · ", row.checkId), /*#__PURE__*/React.createElement("h2", null, row.setting), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("strong", {
    "data-result": row.status
  }, row.status), /*#__PURE__*/React.createElement("span", null, row.severity), /*#__PURE__*/React.createElement("span", null, ReportExplore.lanes[row.effectiveLane], " · ", row.effort, " effort")), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, !row.isIndicator && reportViews.actions && /*#__PURE__*/React.createElement("button", {
    className: "btn primary",
    onClick: () => navigate('actions', {
      ids: [row.instanceId],
      edit: row.instanceId
    })
  }, "Plan or record decision"), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => copyText(ticket)
  }, "Copy ticket"), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => copyLink()
  }, "Copy link"))), /*#__PURE__*/React.createElement("div", {
    className: "tabs"
  }, Object.entries(tabs).map(([key, label]) => /*#__PURE__*/React.createElement("button", {
    key: key,
    "aria-pressed": key === tab,
    onClick: () => selectTab(key)
  }, label))), /*#__PURE__*/React.createElement("div", {
    key: row.instanceId + ':' + tab
  }, tab === 'finding' && /*#__PURE__*/React.createElement(FindingOverview, props), tab === 'evidence' && /*#__PURE__*/React.createElement(RecordedEvidence, props), tab === 'mappings' && (Mapping ? /*#__PURE__*/React.createElement(Mapping, props) : /*#__PURE__*/React.createElement(EvidencePairs, {
    pairs: Object.entries(row.fwMeta || {})
  })), tab === 'history' && (History ? /*#__PURE__*/React.createElement(History, props) : /*#__PURE__*/React.createElement("p", null, model.data.assessedAt, " · ", row.status, ". No linked baseline for this observation."))), position >= 0 && ids.length > 1 && /*#__PURE__*/React.createElement("footer", {
    className: "ex-between"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: !position,
    onClick: () => openFinding(ids[position - 1], tab, ids)
  }, "← Previous"), /*#__PURE__*/React.createElement("span", {
    role: "status"
  }, position + 1, " of ", ids.length), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: position === ids.length - 1,
    onClick: () => openFinding(ids[position + 1], tab, ids)
  }, "Next →")));
}
reportViews.finding = ExploreFinding;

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
  }), /*#__PURE__*/React.createElement("kbd", null, "Search")), /*#__PURE__*/React.createElement("button", {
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
