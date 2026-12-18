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
  // Date.parse alone rolls e.g. February 30 into March, extending a decision
  // PowerShell would reject. Require the wire format and a real calendar date.
  function decisionTime(value) {
    if (typeof value !== 'string' || !/^\d{4}-\d\d-\d\dT(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d+)?(?:Z|[+-]\d\d:\d\d)$/i.test(value)) return NaN;
    const day = value.slice(0, 10);
    const time = Date.parse(value);
    return Number.isFinite(time) && new Date(day).toISOString().slice(0, 10) === day ? time : NaN;
  }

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
      const from = decisionTime(d.approvedAt),
        until = decisionTime(d.expiresAt);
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
    const unfinished = sources.filter(s => s?.status && s.status !== 'Complete');
    const incompleteCollectors = Math.max(incomplete, unfinished.length, Number(collection?.incompleteCollectors) || 0);
    if (unfinished.some(s => s.availability === 'Excluded')) {
      warnings.push('Some collectors returned no usable records. The report excludes their files to avoid using stale evidence.');
    }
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
    summarize,
    decisionTime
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
  if (id.startsWith('SPO-SHARING') || id.startsWith('SPO-B2B')) return 'External sharing scope (Anyone, New & Existing Guests, Existing, Only People) controls how SharePoint links can be shared. Anyone-links are public URLs that are forwarded, indexed, and outlive employment.';
  if (id.startsWith('SPO-SITE') || id.startsWith('SPO-ACCESS') || id.startsWith('SPO-CUIACCESS')) return 'Per-site sharing settings can override tenant defaults — a single team site with permissive sharing leaks data even when the tenant default is strict.';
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
  down: 'M5 9l7 7 7-7',
  person: 'M16 7a4 4 0 1 1-8 0 4 4 0 0 1 8 0M4 21v-2a5 5 0 0 1 5-5h6a5 5 0 0 1 5 5v2',
  bolt: 'M13 2L4 14h7l-1 8 9-12h-7z',
  calendar: 'M4 6h16v15H4zM4 10h16M8 3v5M16 3v5',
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
  const savedCopy = window.REPORT_OVERRIDES?.preferences;
  if (savedCopy && window.REPORT_OVERRIDES?.copyKind === 'working') {
    return {
      ...tableSettings(savedCopy),
      mode: ['system', 'dark', 'light', 'contrast'].includes(savedCopy.mode) ? savedCopy.mode : appearance.initial.mode,
      density: savedCopy.density === 'comfort' ? 'comfort' : 'compact',
      scale: ['normal', 'large', 'xlarge'].includes(savedCopy.scale) ? savedCopy.scale : 'normal'
    };
  }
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
function PlanGroup({
  group,
  rows,
  plan,
  copyText,
  navigate,
  selected,
  select,
  move,
  openFinding,
  drag,
  board
}) {
  const [expanded, setExpanded] = useState(false);
  const single = rows.length === 1 ? rows[0] : null;
  const labels = [...new Set(rows.map(row => plan[row.instanceId]?.owner ? 'Owner · ' + plan[row.instanceId].owner : 'Suggested · ' + ReportPlan.team(row)))];
  const timing = [...new Set(rows.filter(r => r.actionable).map(r => ReportPlan.sequence[r.effectiveLane]))];
  const fullySelected = group.ids.every(id => selected.has(id));
  const partial = !fullySelected && group.ids.some(id => selected.has(id));
  const dragTask = row => row?.actionable && board ? {
    draggable: true,
    onDragStart(e) {
      drag.current = row.instanceId;
      e.dataTransfer.setData('text/plain', row.instanceId);
    },
    onDragEnd() {
      drag.current = null;
    }
  } : {};
  const edit = id => navigate('actions', {
    edit: id
  });
  return /*#__PURE__*/React.createElement("article", {
    className: "plan-group",
    "data-selected": fullySelected,
    ...dragTask(single)
  }, /*#__PURE__*/React.createElement("div", {
    className: "plan-group-head"
  }, /*#__PURE__*/React.createElement("button", {
    id: 'plan-group-' + group.ids[0],
    "aria-expanded": expanded,
    onClick: () => setExpanded(!expanded)
  }, /*#__PURE__*/React.createElement("span", {
    className: "plan-meta"
  }, !board && timing.length > 0 && /*#__PURE__*/React.createElement("b", null, timing.join(' / ')), single ? /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("span", null, single.actionable ? ReportPlan.action(single) : single.status), /*#__PURE__*/React.createElement("b", {
    "data-severity": single.severity
  }, single.severity || 'Unrated', " severity"), single.effort && /*#__PURE__*/React.createElement("span", null, single.effort, " effort")) : /*#__PURE__*/React.createElement("b", null, briefCheckCount(rows.length))), /*#__PURE__*/React.createElement("strong", null, group.label), /*#__PURE__*/React.createElement(ShellIcon, {
    name: "down",
    size: 16
  })), /*#__PURE__*/React.createElement("input", {
    type: "checkbox",
    checked: fullySelected,
    "aria-label": 'Select ' + group.label,
    title: "Select for bulk actions",
    ref: el => {
      if (el) el.indeterminate = partial;
    },
    onChange: () => select(group.ids, !fullySelected)
  })), /*#__PURE__*/React.createElement("div", {
    className: "plan-owner"
  }, /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "person",
    size: 15
  }), labels.join(', ')), single && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    title: "Assign an owner, adjust timing or record a decision",
    onClick: () => edit(single.instanceId)
  }, "Edit plan", /*#__PURE__*/React.createElement("span", {
    className: "sr"
  }, " for ", group.label))), expanded && /*#__PURE__*/React.createElement("div", {
    className: "plan-tasks"
  }, rows.map(row => {
    const id = row.instanceId;
    return /*#__PURE__*/React.createElement("div", {
      key: id,
      className: "plan-task",
      ...dragTask(!single && row)
    }, /*#__PURE__*/React.createElement("div", {
      className: "flex"
    }, !single && /*#__PURE__*/React.createElement("input", {
      type: "checkbox",
      checked: selected.has(id),
      "aria-label": 'Select instance ' + id,
      onChange: e => select([id], e.target.checked)
    }), /*#__PURE__*/React.createElement("strong", null, row.checkId), /*#__PURE__*/React.createElement("span", null, [row.status, !single && row.severity, !single && row.effort && row.effort + ' effort'].filter(Boolean).join(' · '))), !single && /*#__PURE__*/React.createElement("strong", null, row.setting), /*#__PURE__*/React.createElement("p", null, row.remediation || 'Review this check against the recommended configuration.'), /*#__PURE__*/React.createElement("p", null, "Verify · ", row.recommended || 'Reassess and attach new evidence.'), plan[id]?.ticket && /*#__PURE__*/React.createElement("p", null, "Ticket · ", plan[id].ticket), /*#__PURE__*/React.createElement("div", {
      className: "flex"
    }, row.actionable && /*#__PURE__*/React.createElement("select", {
      "aria-label": 'Move ' + row.checkId,
      value: row.effectiveLane,
      onChange: e => move([id], {
        lane: e.target.value
      })
    }, Object.entries(ReportPlan.sequence).map(([key, label]) => /*#__PURE__*/React.createElement("option", {
      value: key,
      key: key
    }, label)), /*#__PURE__*/React.createElement("option", {
      value: "reset"
    }, "Reset timing")), !single && /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      onClick: () => edit(id)
    }, "Edit plan or decision"), /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      onClick: () => openFinding(id, 'finding', group.ids)
    }, "View finding"), /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      onClick: () => move([id], {
        hidden: !row.hidden
      })
    }, row.hidden ? 'Restore' : 'Hide')));
  }), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => copyText(ReportPlan.ticket(rows, plan))
  }, single ? 'Copy task' : 'Copy group')));
}

// Keep the legacy hideKey names in saved copies. Only display settings are
// migrated here. Coverage and investigation warnings are always shown.
const planDisplayGroups = {
  'Briefing': {
    'briefing-indicators': 'Compromise check summary',
    'briefing-verdict': 'Opening priority',
    'briefing-actions': 'First priorities',
    'briefing-stats': 'Results summary',
    'posture-score-card': 'Microsoft Secure Score',
    'posture-tiles': 'Security areas'
  },
  'Scope and scores': {
    'kpi-critical': 'Open critical findings',
    'kpi-fails': 'Failed checks',
    'kpi-warnings': 'Warnings',
    'kpi-passing': 'Passing checks',
    'kpi-notassessed': 'Not assessed'
  },
  'Roadmap': {
    'roadmap-lane-now': 'Now lane',
    'roadmap-lane-next': 'Next lane',
    'roadmap-lane-later': 'Later lane'
  },
  'Tenant overview': {
    'appendix-tenant': 'Directory',
    'appendix-licenses': 'Licenses',
    'appendix-mfa-coverage': 'MFA and registration',
    'appendix-ca-policies': 'Conditional Access policies',
    'appendix-privileged-roles': 'Privileged role assignments',
    'appendix-email-auth': 'Email authentication',
    'appendix-hybrid-sync': 'Hybrid sync'
  }
};
function PlanVisibility({
  model,
  overrides,
  updateWork
}) {
  const hidden = overrides.hiddenElements;
  const unknown = hidden.filter(key => !Object.values(planDisplayGroups).some(group => Object.hasOwn(group, key)));
  const count = (n, label) => n + ' ' + label + (n === 1 ? '' : 's');
  const setHidden = hiddenElements => updateWork({
    overrides: {
      ...overrides,
      hiddenElements
    }
  });
  return /*#__PURE__*/React.createElement("details", {
    className: "card"
  }, /*#__PURE__*/React.createElement("summary", null, "Display edits · ", count(hidden.length - unknown.length, 'element'), " and ", count(overrides.hiddenFindings.length, 'finding'), " hidden"), /*#__PURE__*/React.createElement("p", null, "Checked items are visible. Collection and investigation warnings stay visible. Hidden content stays in the file and in the assessment scores. Never use hiding for redaction."), unknown.length > 0 && /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, count(unknown.length, 'unrecognized display setting'), " retained without changing this report. Restore all clears these settings."), /*#__PURE__*/React.createElement("div", {
    className: "plan-display"
  }, Object.entries(planDisplayGroups).map(([group, cards]) => /*#__PURE__*/React.createElement("fieldset", {
    key: group
  }, /*#__PURE__*/React.createElement("legend", null, group), Object.entries(cards).map(([key, label]) => /*#__PURE__*/React.createElement("label", {
    key: key
  }, /*#__PURE__*/React.createElement("input", {
    type: "checkbox",
    value: key,
    checked: !hidden.includes(key),
    onChange: e => setHidden(e.target.checked ? hidden.filter(k => k !== key) : [...hidden, key])
  }), label))))), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => updateWork({
      overrides: {
        ...overrides,
        hiddenElements: [],
        hiddenFindings: []
      }
    })
  }, "Restore all"), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => {
      if (window.confirm('Clear assignments, notes, lane and visibility edits? Assessor decisions will be kept.')) updateWork({
        overrides: ReportPlan.normalize({}, model)
      });
    }
  }, "Reset plan")));
}
function ActionsPage(props) {
  const {
    model,
    plan,
    route,
    navigate,
    overrides,
    updateWork,
    notify,
    copyText
  } = props;
  const {
    query = '',
    lane = 'all',
    team = '',
    mode = 'open',
    layout = lane === 'all' ? 'board' : 'list',
    page = 0
  } = route;
  const [selected, setSelected] = useState(new Set());
  const drag = useRef(null);
  const resultLink = useRef(null);
  const moveOrigin = useRef(null);
  const revealed = useRef(null);
  // A bulk edit or filtered move can remove the triggering control. Keep
  // keyboard users near the results, including when the last row disappears.
  useLayoutEffect(() => {
    if (revealed.current) document.getElementById('plan-group-' + revealed.current)?.focus();
    revealed.current = null;
    if (moveOrigin.current && !moveOrigin.current.isConnected) resultLink.current?.focus();
    moveOrigin.current = null;
  });
  const editor = model.get(route.edit);
  if (editor && !editor.isIndicator) return /*#__PURE__*/React.createElement(PlanEditor, {
    key: editor.instanceId,
    ...props,
    row: editor
  });
  const filter = patch => {
    setSelected(new Set());
    navigate('actions', {
      ...route,
      page: 0,
      limits: {},
      ...patch
    }, true);
  };
  const select = (ids, checked) => {
    const next = new Set(selected);
    for (const id of ids) checked ? next.add(id) : next.delete(id);
    setSelected(next);
  };
  const scoped = route.ids && new Set(route.ids);
  const pool = mode === 'open' ? model.open : model.findings;
  const available = pool.filter(row => (mode === 'hidden' ? row.hidden : !row.hidden) && (!scoped || scoped.has(row.instanceId)) && (!team || ReportPlan.team(row) === team) && [row.checkId, row.setting, row.domain, plan[row.instanceId]?.owner, plan[row.instanceId]?.ticket].join(' ').toLowerCase().includes(query.trim().toLowerCase()));
  const board = layout === 'board' && mode === 'open';
  const laneHeads = {
    now: {
      icon: 'bolt',
      hint: 'Start immediately'
    },
    soon: {
      icon: 'clock',
      hint: 'Plan for the next cycle'
    },
    later: {
      icon: 'calendar',
      hint: 'Schedule when capacity allows'
    }
  };
  const lanes = Object.entries(ReportPlan.sequence).filter(([id]) => !board || ReportBriefing.laneVisible(overrides, id));
  // Bulk edits and scoped exports can only target rows in displayed columns.
  const rows = available.filter(row => board ? lanes.some(([id]) => id === row.effectiveLane) : lane === 'all' || row.effectiveLane === lane);
  const chosen = rows.filter(row => selected.has(row.instanceId));
  function move(ids, patch) {
    const requested = new Set(ids);
    const current = rows.filter(row => requested.has(row.instanceId) && (!patch.lane || row.actionable));
    if (!current.length) return;
    moveOrigin.current = document.activeElement;
    updateWork({
      overrides: ReportPlan.change(overrides, current.map(r => r.instanceId), patch)
    });
    setSelected(new Set());
    notify('Updated ' + briefCheckCount(current.length));
  }
  function groups(list, column) {
    const all = ReportBriefing.groups(list);
    const last = Math.max(0, Math.ceil(all.length / 30) - 1);
    const start = column ? 0 : Math.min(last, page) * 30;
    const limit = column ? route.limits?.[column] || 6 : 30;
    return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
      className: "plan-groups"
    }, all.slice(start, start + limit).map(group => /*#__PURE__*/React.createElement(PlanGroup, {
      key: group.ids[0],
      ...props,
      group: group,
      rows: group.ids.map(model.get),
      board,
      selected,
      select,
      move,
      drag
    })), !list.length && /*#__PURE__*/React.createElement("p", null, "No matching checks.")), column && all.length > limit && /*#__PURE__*/React.createElement("button", {
      className: "shell-link plan-more",
      onClick: () => {
        revealed.current = all[limit].ids[0];
        navigate('actions', {
          ...route,
          limits: {
            ...route.limits,
            [column]: limit + 25
          }
        }, true);
      }
    }, "Show ", Math.min(25, all.length - limit), " more in ", ReportPlan.sequence[column], " (", all.length - limit, " remaining) ", /*#__PURE__*/React.createElement(ShellIcon, {
      name: "down",
      size: 15
    })), !column && last > 0 && /*#__PURE__*/React.createElement("div", {
      className: "flex"
    }, /*#__PURE__*/React.createElement("button", {
      className: "btn",
      disabled: !start,
      onClick: () => filter({
        page: start / 30 - 1
      })
    }, "Previous groups"), /*#__PURE__*/React.createElement("button", {
      className: "btn",
      disabled: page >= last,
      onClick: () => filter({
        page: page + 1
      })
    }, "Next groups")));
  }
  const selectedIds = chosen.map(row => row.instanceId);
  return /*#__PURE__*/React.createElement("section", {
    className: "work-plan"
  }, /*#__PURE__*/React.createElement("div", {
    className: "plan-heading"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("h1", null, "Remediation plan"), /*#__PURE__*/React.createElement("p", null, "Assign owners and adjust timing here. Save a working copy to keep your changes.")), /*#__PURE__*/React.createElement("div", {
    className: "plan-views",
    role: "group",
    "aria-label": "Plan view"
  }, /*#__PURE__*/React.createElement("button", {
    "aria-pressed": board,
    onClick: () => filter({
      layout: 'board',
      mode: 'open',
      lane: 'all'
    })
  }, "Roadmap"), /*#__PURE__*/React.createElement("button", {
    "aria-pressed": !board && mode !== 'decisions',
    onClick: () => filter({
      layout: 'list',
      mode: 'open'
    })
  }, "List"), /*#__PURE__*/React.createElement("button", {
    "aria-pressed": mode === 'decisions',
    onClick: () => filter({
      mode: 'decisions'
    })
  }, "Decisions (", model.decisions.length, ")"))), mode === 'decisions' ? /*#__PURE__*/React.createElement(PlanDecisions, props) : /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "flex plan-tools"
  }, /*#__PURE__*/React.createElement("input", {
    type: "search",
    "aria-label": "Find task, owner or check",
    placeholder: "Find task, owner or check",
    value: query,
    onChange: e => filter({
      query: e.target.value
    })
  }), /*#__PURE__*/React.createElement("select", {
    "aria-label": "Plan scope",
    value: mode,
    onChange: e => filter({
      mode: e.target.value,
      layout: 'list',
      lane: 'all'
    })
  }, /*#__PURE__*/React.createElement("option", {
    value: "open"
  }, "Open work"), /*#__PURE__*/React.createElement("option", {
    value: "all"
  }, "All findings"), /*#__PURE__*/React.createElement("option", {
    value: "hidden"
  }, "Hidden findings")), /*#__PURE__*/React.createElement("select", {
    "aria-label": "Suggested team",
    value: team,
    onChange: e => filter({
      team: e.target.value
    })
  }, /*#__PURE__*/React.createElement("option", {
    value: ""
  }, "All teams"), [...new Set(model.findings.map(ReportPlan.team))].sort().map(name => /*#__PURE__*/React.createElement("option", {
    key: name
  }, name))), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => {
      setSelected(new Set());
      navigate('actions', {
        layout
      }, true);
    }
  }, "Reset filters")), !board && mode === 'open' && /*#__PURE__*/React.createElement("div", {
    className: "tabs"
  }, Object.entries({
    all: 'All',
    ...ReportPlan.sequence
  }).map(([id, label]) => /*#__PURE__*/React.createElement("button", {
    key: id,
    "aria-pressed": lane === id,
    onClick: () => filter({
      lane: id
    })
  }, label, " (", available.filter(row => id === 'all' || row.effectiveLane === id).length, ")"))), /*#__PURE__*/React.createElement("div", {
    className: "flex plan-matches"
  }, /*#__PURE__*/React.createElement("span", {
    role: "status",
    id: "plan-result-count"
  }, briefCheckCount(rows.length), mode === 'open' && ' open', chosen.length > 0 && /*#__PURE__*/React.createElement("strong", null, " · ", chosen.length, " selected")), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    disabled: !rows.length,
    onClick: () => select(rows.map(r => r.instanceId), chosen.length !== rows.length)
  }, rows.length && rows.length === chosen.length ? 'Clear selection' : 'Select all matching'), /*#__PURE__*/React.createElement("button", {
    ref: resultLink,
    "aria-describedby": "plan-result-count",
    className: "shell-link",
    onClick: () => navigate('explore', {
      ids: rows.map(r => r.instanceId),
      title: 'Plan results'
    })
  }, "See matching checks"), /*#__PURE__*/React.createElement("button", {
    className: "shell-link plan-export",
    disabled: !rows.length,
    onClick: () => ReportDelivery.save('Assessment-Plan.csv', ReportDelivery.actionCsv(rows, plan), 'text/csv;charset=utf-8')
  }, "Export plan CSV (", rows.length, ")")), chosen.length > 0 && /*#__PURE__*/React.createElement("div", {
    className: "flex card"
  }, chosen.every(row => row.actionable) && Object.entries(ReportPlan.sequence).map(([id, label]) => /*#__PURE__*/React.createElement("button", {
    key: id,
    className: "btn",
    onClick: () => move(selectedIds, {
      lane: id
    })
  }, "Move to ", label)), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => move(selectedIds, {
      hidden: mode !== 'hidden'
    })
  }, mode === 'hidden' ? 'Restore selected' : 'Hide selected'), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => copyText(ReportPlan.ticket(chosen, plan))
  }, "Copy selected tasks")), board && lanes.length < Object.keys(ReportPlan.sequence).length && /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, briefCheckCount(available.length - rows.length), " in hidden lanes. Use Display edits to restore lanes or open List to review all tasks."), board ? /*#__PURE__*/React.createElement("div", {
    className: "plan-board"
  }, lanes.map(([id, label]) => {
    const list = rows.filter(row => row.effectiveLane === id);
    return /*#__PURE__*/React.createElement("section", {
      key: id,
      "data-lane": id,
      "aria-label": label,
      onDragOver: e => {
        if (drag.current) {
          e.preventDefault();
          e.currentTarget.classList.add('drop-target');
        }
      },
      onDragLeave: e => {
        if (!e.currentTarget.contains(e.relatedTarget)) e.currentTarget.classList.remove('drop-target');
      },
      onDrop: e => {
        e.preventDefault();
        e.currentTarget.classList.remove('drop-target');
        if (drag.current) move([drag.current], {
          lane: id
        });
        drag.current = null;
      }
    }, /*#__PURE__*/React.createElement("h2", null, /*#__PURE__*/React.createElement("button", {
      onClick: () => {
        setSelected(new Set());
        navigate('actions', {
          ...route,
          layout: 'list',
          lane: id,
          page: 0
        });
      }
    }, /*#__PURE__*/React.createElement("span", {
      className: "lane-icon"
    }, /*#__PURE__*/React.createElement(ShellIcon, {
      name: laneHeads[id].icon,
      size: 20
    })), /*#__PURE__*/React.createElement("span", {
      className: "lane-name"
    }, /*#__PURE__*/React.createElement("strong", null, label), /*#__PURE__*/React.createElement("small", null, laneHeads[id].hint)), /*#__PURE__*/React.createElement("span", {
      className: "lane-count"
    }, list.length, /*#__PURE__*/React.createElement("span", {
      className: "sr"
    }, " ", list.length === 1 ? 'task' : 'tasks', " in List")), /*#__PURE__*/React.createElement(ShellIcon, {
      name: "forward",
      size: 16
    }))), groups(list, id));
  })) : groups(rows), /*#__PURE__*/React.createElement("details", null, /*#__PURE__*/React.createElement("summary", null, "How prioritization works"), /*#__PURE__*/React.createElement("p", null, "Original timing comes from the assessment’s severity and effort rules. Local timing overrides affect only the plan. Active decisions remove matching work from the open queue. Expand a group to move checks with the timing menu or drag an individual task between roadmap columns."))), /*#__PURE__*/React.createElement(PlanVisibility, props));
}
reportViews.actions = ActionsPage;

// Source identities are assigned before filtering and sorting. All table cells
// stay positional so duplicate headers, leading zeroes and multiline text survive.
const ReportAssessment = (() => {
  const list = value => value == null ? [] : [].concat(value);
  const text = value => value == null ? '' : typeof value === 'object' ? JSON.stringify(value) : String(value);
  const defined = value => value != null && value !== '';
  const label = key => key.replace(/([a-z])([A-Z])/g, '$1 $2').replace(/^./, c => c.toUpperCase());
  const count = (n, name) => n + ' ' + name + (n === 1 ? '' : 's');
  const csvCell = raw => {
    let value = text(raw);
    if (/^[\s\u200B-\u200D]*[=+\-@]|^[\t\r\n]/.test(value)) value = "'" + value;
    return '"' + value.replaceAll('"', '""') + '"';
  };
  function csv(headers, rows) {
    return '\ufeff' + [headers, ...rows].map(row => row.map(csvCell).join(',')).join('\r\n');
  }
  function download(value, name) {
    const url = URL.createObjectURL(new Blob([value], {
      type: 'text/csv;charset=utf-8'
    }));
    const link = document.createElement('a');
    link.href = url;
    link.download = name;
    document.body.appendChild(link);
    try {
      link.click();
    } finally {
      link.remove();
      setTimeout(() => URL.revokeObjectURL(url), 30000);
    }
  }
  function parseCsv(input) {
    const lines = [];
    const data = input.replace(/^\uFEFF/, '').replace(/^#TYPE [^\r\n]*(?:\r\n|\n|\r)/i, '');
    let cells = [],
      value = '',
      quoted = false,
      closed = false,
      started = false;
    function nextCell() {
      cells.push(value);
      value = '';
      closed = false;
    }
    for (let i = 0; i < data.length; i++) {
      const char = data[i];
      if (quoted) {
        if (char !== '"') value += char;else if (data[i + 1] === '"') {
          value += '"';
          i++;
        } else {
          quoted = false;
          closed = true;
        }
      } else if (char === '\n' || char === '\r') {
        if (started) {
          nextCell();
          lines.push(cells);
          cells = [];
          started = false;
        }
        if (char === '\r' && data[i + 1] === '\n') i++;
      } else {
        started = true;
        if (char === ',') nextCell();else if (closed || char === '"' && value) throw Error('Invalid CSV quoting.');else if (char === '"') quoted = true;else value += char;
      }
    }
    if (quoted) throw Error('Unterminated CSV value.');
    if (started) {
      nextCell();
      lines.push(cells);
    }
    return {
      headers: lines.shift() || [],
      rows: lines
    };
  }
  const indexCache = new WeakMap();
  function sources(model) {
    if (indexCache.has(model)) return indexCache.get(model);
    const files = model.sources.filter(src => src && typeof src === 'object');
    const catalog = files.map(src => {
      const {
        sourceId,
        fileName,
        availability,
        rowCount
      } = src;
      const safeName = typeof fileName === 'string' && /^[^\\/:*?"<>|\x00-\x1f]+\.csv$/i.test(fileName);
      const unique = safeName && files.filter(s => text(s.fileName).toLowerCase() === fileName.toLowerCase()).length === 1 && /^s[1-9]\d*$/.test(sourceId) && files.filter(s => s.sourceId === sourceId).length === 1;
      const headers = src.headers?.length ? src.headers : src.columns ?? [];
      const known = ['Available', 'Empty', 'Blocked', 'Excluded', 'Missing', 'Unreadable'].includes(availability);
      const state = !unique || !known ? 'Blocked' : availability;
      const readable = state === 'Available' && Number.isSafeInteger(rowCount) && rowCount >= 0 && Array.isArray(headers) && headers.length > 0 && headers.every(h => typeof h === 'string');
      const canAttach = readable && /^[0-9a-f]{64}$/i.test(src.sha256);
      return {
        sourceId,
        fileName: safeName ? fileName : '',
        section: src.section,
        collector: src.collector,
        state,
        status: src.status,
        rowCount,
        sha256: src.sha256,
        readable,
        canAttach,
        exclusionReason: typeof src.exclusionReason === 'string' ? src.exclusionReason : null,
        headers: Array.isArray(headers) ? headers : [],
        embedded: readable && model.data.reportExtras?.schemaVersion === '1.0' && model.data.reportExtras.run?.includeReportSources === true && Array.isArray(src.rows) ? src.rows : null
      };
    });
    indexCache.set(model, catalog);
    return catalog;
  }
  function validate(src, table) {
    if (!src.readable || table.headers.length !== src.headers.length || table.headers.some((h, i) => h !== src.headers[i])) throw Error('Column headers differ from the recorded source.');
    if (table.rows.length !== src.rowCount) throw Error('Record count differs from the recorded source.');
    if (!table.rows.every(cells => Array.isArray(cells) && cells.length === src.headers.length && cells.every(cell => cell === null || typeof cell === 'string'))) throw Error('A record does not match the source columns.');
    return table.rows;
  }
  async function hash(bytes) {
    if (!globalThis.crypto?.subtle) throw Error('This browser cannot verify files offline.');
    const bytesHash = new Uint8Array(await crypto.subtle.digest('SHA-256', bytes));
    return [...bytesHash].map(n => n.toString(16).padStart(2, '0')).join('');
  }
  async function verify(src, file) {
    if (!src.canAttach || file.name !== src.fileName) throw Error('Choose the original file named ' + src.fileName + '.');
    const bytes = await file.arrayBuffer();
    const digest = await hash(bytes);
    if (digest !== src.sha256.toLowerCase()) throw Error('File hash differs from the recorded source.');
    return validate(src, parseCsv(new TextDecoder('utf-8', {
      fatal: true
    }).decode(bytes)));
  }
  const localFiles = new WeakMap();
  function attached(model) {
    if (!localFiles.has(model.data)) localFiles.set(model.data, new Map());
    return localFiles.get(model.data);
  }
  const verifiedTables = new WeakMap();
  function tableFor(model, src) {
    if (!src?.readable) return {};
    if (attached(model).has(src.sourceId)) return {
      rows: attached(model).get(src.sourceId),
      local: true
    };
    if (!src.embedded) return {};
    try {
      if (!verifiedTables.has(src)) verifiedTables.set(src, validate(src, {
        headers: src.headers,
        rows: src.embedded
      }));
      return {
        rows: verifiedTables.get(src)
      };
    } catch (error) {
      return {
        error: error.message
      };
    }
  }
  const numeric = new Intl.Collator('en', {
    numeric: true,
    sensitivity: 'base'
  });
  function project(rows, {
    query = '',
    column,
    sort,
    descending
  }) {
    const search = query.toLowerCase();
    const results = [];
    for (const [index, cells] of rows.entries()) {
      if (!search || (Number.isInteger(column) ? [cells[column]] : cells).some(value => text(value).toLowerCase().includes(search))) results.push({
        ordinal: index + 1,
        cells
      });
    }
    if (Number.isInteger(sort)) results.sort((a, b) => numeric.compare(a.cells[sort], b.cells[sort]) * (descending ? -1 : 1));
    return results;
  }
  function linked(model, src, ordinal, cells) {
    const row = model.byRecord(src.sourceId, ordinal);
    if (!row || !src.readable) return null;
    if (!cells) return row;
    for (const [key, expected] of [['CheckId', row.checkId], ['Setting', row.setting]]) {
      const columns = src.headers.map((h, i) => h.toLowerCase() === key.toLowerCase() ? i : -1).filter(i => i >= 0);
      if (columns.length > 1 || columns.length && cells[columns[0]] !== text(expected)) return null;
    }
    return row;
  }
  function collectors(model) {
    const files = sources(model);
    const records = new Map();
    for (const row of [...model.findings, ...model.indicators]) {
      if (!row.sourceRef) continue;
      const id = row.sourceRef.sourceId;
      if (!records.has(id)) records.set(id, []);
      records.get(id).push(row);
    }
    const items = model.collection.collectors;
    return items.map((item, i) => {
      const c = item || {};
      const match = f => c.Collector && f.collector === c.Collector && f.section === c.Section && f.status === c.Status;
      const candidates = files.filter(match);
      const file = candidates.length === 1 ? candidates[0] : null;
      const rows = file ? records.get(file.sourceId) || [] : [];
      return {
        c,
        file,
        rows,
        i,
        incomplete: c.Status !== 'Complete' || !!c.Error || !!(file && !['Available', 'Excluded'].includes(file.state))
      };
    }).sort((a, b) => Number(b.incomplete) - Number(a.incomplete));
  }
  function explore(navigate, rows, title) {
    navigate('explore', {
      ids: rows.map(row => row.instanceId),
      title,
      label: title
    });
  }
  return {
    list,
    text,
    defined,
    label,
    count,
    csv,
    download,
    parseCsv,
    sources,
    verify,
    hash,
    attached,
    tableFor,
    project,
    linked,
    collectors,
    explore
  };
})();
function AssessmentFields({
  values,
  labels = {}
}) {
  const pairs = Object.entries(values || {}).filter(([, value]) => ReportAssessment.defined(value));
  if (!pairs.length) return /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "No data recorded in this report.");
  return /*#__PURE__*/React.createElement("dl", {
    className: "assess-fields"
  }, pairs.map(([field, value]) => /*#__PURE__*/React.createElement("div", {
    key: field
  }, /*#__PURE__*/React.createElement("dt", null, Object.hasOwn(labels, field) ? labels[field] : ReportAssessment.label(field)), /*#__PURE__*/React.createElement("dd", null, ReportAssessment.text(value)))));
}
function AssessmentPager({
  length,
  page,
  size,
  onPage,
  sizes,
  onSize
}) {
  const pages = size ? Math.ceil(length / size) : 1;
  const first = page * size + 1,
    last = Math.min(length, (page + 1) * size);
  const sizer = onSize && length > sizes[0] && /*#__PURE__*/React.createElement("label", {
    className: "assess-size"
  }, "Rows per page", ' ', /*#__PURE__*/React.createElement("select", {
    value: size || 0,
    onChange: e => onSize(Number(e.target.value))
  }, sizes.map(n => /*#__PURE__*/React.createElement("option", {
    key: n,
    value: n
  }, n)), /*#__PURE__*/React.createElement("option", {
    value: 0
  }, "All (", length, ")")));
  if (pages < 2) return sizer ? /*#__PURE__*/React.createElement("div", {
    className: "flex assess-pages"
  }, sizer) : null;
  return /*#__PURE__*/React.createElement("div", {
    className: "flex assess-pages"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: !page,
    "aria-label": "First page",
    onClick: () => onPage(0)
  }, "«"), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: !page,
    onClick: () => onPage(page - 1)
  }, "Previous"), /*#__PURE__*/React.createElement("span", {
    "aria-live": "polite"
  }, "Page ", page + 1, " of ", pages), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: page + 1 >= pages,
    onClick: () => onPage(page + 1)
  }, "Next"), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: page + 1 >= pages,
    "aria-label": "Last page",
    onClick: () => onPage(pages - 1)
  }, "»"), onSize && /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, "Showing ", first, "–", last, " of ", length), sizer);
}
function AssessmentCollection({
  model,
  navigate,
  route
}) {
  const {
    collection
  } = model;
  const list = React.useMemo(() => ReportAssessment.collectors(model), [model]);
  const {
    query = '',
    status = ''
  } = route;
  const update = patch => navigate('assessment', {
    ...route,
    page: 0,
    ...patch
  }, true);
  const statuses = [...new Set(list.map(({
    c
  }) => c.Status || 'Unspecified'))];
  const rows = list.filter(({
    c,
    file
  }) => (!status || (c.Status || 'Unspecified') === status) && [c.Collector, c.Section, c.Status, c.Error, file?.fileName].join(' ').toLowerCase().includes(query.toLowerCase()));
  const size = 15;
  const page = Math.min(route.page || 0, Math.max(0, Math.ceil(rows.length / size) - 1));
  const unavailable = model.findings.filter(row => ['Unknown', 'Skipped', 'NotLicensed'].includes(row.status));
  const reasons = [['Unknown', 'unknown'], ['Skipped', 'skipped'], ['NotLicensed', 'not licensed']].filter(([key]) => model.totals.counts[key]).map(([key, label]) => model.totals.counts[key] + ' ' + label);
  const gaps = collection.incompleteCollectors;
  const summary = gaps && gaps <= list.length ? gaps + ' of ' + ReportAssessment.count(list.length, 'collector') + ' incomplete' : gaps ? ReportAssessment.count(gaps, 'incomplete collector') : collection.state;
  function exportStatus() {
    const columns = ['Section', 'Collector', 'Status', 'Items', 'Error', 'File', 'Availability', 'Linked observations'];
    ReportAssessment.download(ReportAssessment.csv(columns, rows.map(({
      c,
      file,
      rows
    }) => [c.Section, c.Collector, c.Status, c.Items, c.Error, file?.fileName, file?.state, file ? rows.length : ''])), 'Collection-status.csv');
  }
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "eyebrow"
  }, "Collection status"), /*#__PURE__*/React.createElement("h2", null, summary), !list.length && /*#__PURE__*/React.createElement("p", null, "Collector status was not supplied for this assessment."), list.length > 0 && !collection.incompleteCollectors && /*#__PURE__*/React.createElement("p", null, ReportAssessment.count(list.length, 'collector')), unavailable.length > 0 && /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("strong", null, ReportAssessment.count(unavailable.length, 'unavailable check')), " · ", reasons.join(' · ')), collection.scope && /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, collection.scope), [...new Set(model.warnings)].map(text => /*#__PURE__*/React.createElement("p", {
    className: "assess-note",
    key: text
  }, text)), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, unavailable.length > 0 && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => ReportAssessment.explore(navigate, unavailable, 'Unavailable checks')
  }, "View unavailable checks"), model.data.permissions && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('assessment', {
      tab: 'permissions'
    })
  }, "Review permissions"))), list.length > 0 && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "flex assess-tools"
  }, /*#__PURE__*/React.createElement("input", {
    type: "search",
    "aria-label": "Find a collector",
    value: query,
    placeholder: "Find a collector or service",
    onChange: e => update({
      query: e.target.value
    })
  }), /*#__PURE__*/React.createElement("select", {
    "aria-label": "Collection status",
    value: status,
    onChange: e => update({
      status: e.target.value
    })
  }, /*#__PURE__*/React.createElement("option", {
    value: ""
  }, "All statuses"), statuses.map(s => /*#__PURE__*/React.createElement("option", {
    key: s
  }, s))), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: !rows.length,
    onClick: exportStatus
  }, "Export status")), /*#__PURE__*/React.createElement("p", {
    className: "muted",
    "aria-live": "polite"
  }, rows.length, " of ", list.length, " collectors · Incomplete results first"), /*#__PURE__*/React.createElement("div", {
    className: "card assess-list"
  }, rows.slice(page * size, (page + 1) * size).map(({
    c,
    file,
    rows,
    i,
    incomplete
  }) => /*#__PURE__*/React.createElement("details", {
    key: i
  }, /*#__PURE__*/React.createElement("summary", null, /*#__PURE__*/React.createElement("span", null, c.Collector || 'Unnamed collector', /*#__PURE__*/React.createElement("small", null, c.Section, " · ", c.Items ?? 'Unknown', " records")), /*#__PURE__*/React.createElement("span", {
    className: "assess-status",
    "data-gap": incomplete
  }, c.Status || 'Unspecified')), c.Error && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, c.Error), incomplete && !c.Error && /*#__PURE__*/React.createElement("p", null, "Review source availability and permissions before drawing conclusions from this collector."), file ? /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement(AssessmentFields, {
    values: {
      source: file.fileName,
      availability: file.state,
      reason: file.exclusionReason,
      records: file.rowCount,
      linkedObservations: rows.length
    }
  }), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, file.fileName && file.state !== 'Blocked' && /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => navigate('assessment', {
      tab: 'sources',
      sourceId: file.sourceId
    })
  }, "View source"), !!rows.length && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => ReportAssessment.explore(navigate, rows, c.Collector)
  }, "Linked observations (", rows.length, ")"))) : /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "No unique source link for this collector."))), !rows.length && /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, "No matching collectors.")), /*#__PURE__*/React.createElement(AssessmentPager, {
    length: rows.length,
    page,
    size,
    onPage: page => update({
      page
    })
  })));
}
function AssessmentInspector({
  model,
  src,
  ordinal,
  rows,
  openFinding,
  copyText,
  dismiss
}) {
  const inspector = React.useRef(null);
  React.useEffect(() => {
    inspector.current?.focus({
      preventScroll: true
    });
    inspector.current?.scrollIntoView?.({
      block: 'nearest'
    });
  }, [ordinal, src.sourceId]);
  const cells = rows?.[ordinal - 1];
  const linked = ReportAssessment.linked(model, src, ordinal, cells);
  return /*#__PURE__*/React.createElement("div", {
    className: "card assess-inspector",
    tabIndex: -1,
    ref: inspector
  }, /*#__PURE__*/React.createElement("h3", null, "Record ", ordinal, " · ", src.fileName), /*#__PURE__*/React.createElement("div", {
    className: "flex assess-tools"
  }, cells && /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => copyText(JSON.stringify({
      file: src.fileName,
      ordinal,
      headers: src.headers,
      cells
    }, null, 2))
  }, "Copy record"), linked && /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => openFinding(linked.instanceId, 'evidence', [linked.instanceId])
  }, "Open ", linked.isIndicator ? 'indicator' : 'finding'), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: dismiss
  }, "Close record")), cells ? /*#__PURE__*/React.createElement("dl", {
    className: "assess-fields"
  }, cells.map((value, i) => /*#__PURE__*/React.createElement("div", {
    key: i
  }, /*#__PURE__*/React.createElement("dt", null, i + 1, " · ", src.headers[i] || 'Unnamed column'), /*#__PURE__*/React.createElement("dd", null, value == null ? /*#__PURE__*/React.createElement("em", {
    className: "muted"
  }, "Null") : value === '' ? /*#__PURE__*/React.createElement("em", {
    className: "muted"
  }, "Empty") : value)))) : /*#__PURE__*/React.createElement("p", null, "The source reference is recorded. Open the verified table to review the original fields."));
}
function AssessmentTable({
  model,
  route,
  navigate,
  openFinding,
  copyText,
  src
}) {
  const [revision, reload] = React.useReducer(n => n + 1, 0);
  const [message, setMessage] = React.useState('');
  const {
    rows,
    local,
    error
  } = React.useMemo(() => ReportAssessment.tableFor(model, src), [model, src, revision]);
  const {
    headers,
    sourceId
  } = src;
  const {
    query = '',
    column,
    sort,
    descending,
    ordinal
  } = route;
  const all = headers.map((_, i) => i);
  const shown = all.filter(i => !route.hidden?.includes(i));
  const results = React.useMemo(() => ReportAssessment.project(rows || [], {
    query,
    column,
    sort,
    descending
  }), [rows, query, column, sort, descending]);
  const size = 15;
  const target = ordinal && results.findIndex(r => r.ordinal === ordinal);
  const page = ordinal && target >= 0 ? Math.floor(target / size) : Math.min(Math.max(0, Math.ceil(results.length / size) - 1), route.page || 0);
  function update(patch) {
    navigate('assessment', {
      ...route,
      sourceId,
      page: 0,
      ordinal: undefined,
      ...patch
    }, true);
  }
  async function attach(e) {
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;
    try {
      const checked = await ReportAssessment.verify(src, file);
      ReportAssessment.attached(model).set(sourceId, checked);
      setMessage('Verified against this run’s SHA-256 hash.');
      reload();
    } catch (err) {
      setMessage(err.message);
    }
  }
  function exportAll() {
    ReportAssessment.download(ReportAssessment.csv(headers, results.map(r => r.cells)), 'Source-' + sourceId + '.csv');
  }
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, /*#__PURE__*/React.createElement("h2", null, src.fileName || 'Unavailable source'), /*#__PURE__*/React.createElement("p", null, [src.section, src.collector, src.status].filter(Boolean).join(' · ')), /*#__PURE__*/React.createElement("p", null, src.state, " · ", src.rowCount ?? 'Unknown', " records · ", headers.length, " columns"), rows && /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, local ? 'Verified local file. Reloading discards its contents.' : 'Full report · source records are embedded in this file.'), src.state === 'Excluded' && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, src.exclusionReason || 'This source was excluded from the report.', " Local file contents were not verified."), error && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, error), !rows && src.state === 'Available' && /*#__PURE__*/React.createElement("p", null, "Original records are unavailable in this copy. ", src.canAttach ? 'Choose the original CSV to verify it locally against this run.' : 'A table manifest with verified headers and a file hash is required.'), src.canAttach && !rows && /*#__PURE__*/React.createElement("label", null, "Choose original CSV", /*#__PURE__*/React.createElement("input", {
    type: "file",
    accept: ".csv",
    onChange: attach
  })), local && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => {
      ReportAssessment.attached(model).delete(sourceId);
      setMessage('Local file detached.');
      reload();
    }
  }, "Detach file"), message && /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, message), src.sha256 && /*#__PURE__*/React.createElement("details", null, /*#__PURE__*/React.createElement("summary", null, "Recorded SHA-256"), /*#__PURE__*/React.createElement("code", null, src.sha256)), !rows && !!headers.length && /*#__PURE__*/React.createElement("details", null, /*#__PURE__*/React.createElement("summary", null, "Recorded columns"), headers.join(' · '))), ordinal != null && (src.readable && Number.isSafeInteger(ordinal) && ordinal > 0 && ordinal <= src.rowCount ? /*#__PURE__*/React.createElement(AssessmentInspector, {
    model,
    src,
    ordinal,
    rows,
    openFinding,
    copyText,
    dismiss: () => update({
      page
    })
  }) : /*#__PURE__*/React.createElement("p", {
    role: "alert"
  }, "This record cannot be resolved against the source catalog.")), rows && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "flex assess-tools"
  }, /*#__PURE__*/React.createElement("input", {
    type: "search",
    value: query,
    placeholder: "Search records",
    "aria-label": "Search records",
    onChange: e => update({
      query: e.target.value
    })
  }), /*#__PURE__*/React.createElement("select", {
    "aria-label": "Search column",
    value: column ?? '',
    onChange: e => update({
      column: e.target.value === '' ? undefined : Number(e.target.value)
    })
  }, /*#__PURE__*/React.createElement("option", {
    value: ""
  }, "All columns"), headers.map((name, i) => /*#__PURE__*/React.createElement("option", {
    key: i,
    value: i
  }, i + 1, " · ", name))), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: !results.length,
    onClick: exportAll
  }, "Export matching rows"), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('assessment', {
      tab: 'sources',
      sourceId
    }, true)
  }, "Reset table")), /*#__PURE__*/React.createElement("details", {
    className: "assess-columns"
  }, /*#__PURE__*/React.createElement("summary", null, "Columns · ", shown.length, " of ", headers.length, " visible"), /*#__PURE__*/React.createElement("div", {
    className: "assess-options"
  }, headers.map((name, i) => /*#__PURE__*/React.createElement("label", {
    key: i
  }, /*#__PURE__*/React.createElement("input", {
    type: "checkbox",
    checked: shown.includes(i),
    disabled: shown.length === 1 && shown.includes(i),
    onChange: () => update({
      page,
      hidden: all.filter(k => k === i ? shown.includes(k) : !shown.includes(k))
    })
  }), i + 1, " · ", name)))), /*#__PURE__*/React.createElement("p", {
    className: "muted",
    "aria-live": "polite"
  }, results.length, " of ", rows.length, " records · Export includes every column across all matching pages."), /*#__PURE__*/React.createElement("div", {
    className: "table-wrap assess-table",
    role: "region",
    "aria-label": "Source table",
    tabIndex: 0
  }, /*#__PURE__*/React.createElement("table", null, /*#__PURE__*/React.createElement("thead", null, /*#__PURE__*/React.createElement("tr", null, /*#__PURE__*/React.createElement("th", {
    scope: "col"
  }, "Record"), shown.map(i => /*#__PURE__*/React.createElement("th", {
    key: i,
    scope: "col",
    "aria-sort": sort === i ? descending ? 'descending' : 'ascending' : 'none'
  }, /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => update({
      sort: i,
      descending: sort === i && !descending
    })
  }, headers[i] || 'Column ' + (i + 1), " ", sort === i ? descending ? '↓' : '↑' : '↕'))))), /*#__PURE__*/React.createElement("tbody", null, results.slice(page * size, (page + 1) * size).map(({
    cells,
    ordinal: n
  }) => /*#__PURE__*/React.createElement("tr", {
    key: n,
    "aria-current": ordinal === n || undefined
  }, /*#__PURE__*/React.createElement("th", {
    scope: "row"
  }, /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    "aria-label": 'Inspect record ' + n,
    onClick: () => update({
      page,
      ordinal: n
    })
  }, "#", n)), shown.map(i => /*#__PURE__*/React.createElement("td", {
    key: i
  }, cells[i]?.length > 120 ? cells[i].slice(0, 120) + '…' : cells[i]))))))), /*#__PURE__*/React.createElement(AssessmentPager, {
    length: results.length,
    page,
    size,
    onPage: page => update({
      page
    })
  })));
}
function AssessmentSources(props) {
  const {
    model,
    route,
    navigate
  } = props;
  const catalog = ReportAssessment.sources(model);
  if (!catalog.length) return /*#__PURE__*/React.createElement("p", {
    className: "card"
  }, "This report contains no source catalog. Existing findings and summaries remain available.");
  const src = route.sourceId && catalog.find(item => item.sourceId === route.sourceId && item.state !== 'Blocked');
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "flex assess-tools"
  }, /*#__PURE__*/React.createElement("label", null, "Source file ", /*#__PURE__*/React.createElement("select", {
    value: src?.sourceId || '',
    onChange: e => navigate('assessment', {
      tab: 'sources',
      sourceId: e.target.value
    }, true)
  }, /*#__PURE__*/React.createElement("option", {
    value: ""
  }, "All source tables (", catalog.length, ")"), catalog.map((s, i) => /*#__PURE__*/React.createElement("option", {
    key: i,
    value: s.sourceId,
    disabled: s.state === 'Blocked'
  }, s.fileName || s.collector || 'Unavailable source', " · ", s.state))))), src ? /*#__PURE__*/React.createElement(AssessmentTable, {
    key: src.sourceId,
    ...props,
    src: src
  }) : /*#__PURE__*/React.createElement(React.Fragment, null, route.sourceId && /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, "The requested source is unavailable or ambiguous."), /*#__PURE__*/React.createElement("div", {
    className: "card assess-list"
  }, catalog.map((s, i) => /*#__PURE__*/React.createElement("button", {
    className: "assess-line",
    key: i,
    disabled: s.state === 'Blocked',
    onClick: () => navigate('assessment', {
      tab: 'sources',
      sourceId: s.sourceId
    })
  }, /*#__PURE__*/React.createElement("span", null, s.fileName || s.collector || 'Unavailable source', /*#__PURE__*/React.createElement("small", null, s.section, " · ", s.collector)), /*#__PURE__*/React.createElement("span", null, s.state, " · ", s.rowCount ?? 'Unknown', " records"))))));
}
const inventorySizes = [12, 25, 50, 100];
function TenantInventory({
  title,
  rows,
  columns,
  note
}) {
  const [query, setQuery] = React.useState('');
  const [page, setPage] = React.useState(0);
  const [size, setSize] = React.useState(inventorySizes[0]);
  const keys = Object.keys(columns);
  const results = rows.filter(row => keys.some(k => ReportAssessment.text(row[k]).toLowerCase().includes(query.toLowerCase())));
  const shown = size ? results.slice(page * size, (page + 1) * size) : results;
  return /*#__PURE__*/React.createElement("details", {
    className: "card assess-inventory"
  }, /*#__PURE__*/React.createElement("summary", null, title, " · ", rows.length || 'Unavailable'), note && /*#__PURE__*/React.createElement("p", null, note), !rows.length ? /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "No records provided for this inventory.") : /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("input", {
    type: "search",
    value: query,
    placeholder: 'Search ' + title.toLowerCase(),
    "aria-label": 'Search ' + title,
    onChange: e => {
      setPage(0);
      setQuery(e.target.value);
    }
  }), /*#__PURE__*/React.createElement("p", {
    "aria-live": "polite"
  }, results.length, " matching records"), /*#__PURE__*/React.createElement("div", {
    className: "table-wrap assess-table",
    tabIndex: 0,
    role: "region",
    "aria-label": title,
    "data-expanded": shown.length > inventorySizes[0]
  }, /*#__PURE__*/React.createElement("table", null, /*#__PURE__*/React.createElement("thead", null, /*#__PURE__*/React.createElement("tr", null, Object.entries(columns).map(([key, value]) => /*#__PURE__*/React.createElement("th", {
    scope: "col",
    key: key
  }, value)))), /*#__PURE__*/React.createElement("tbody", null, shown.map((row, i) => /*#__PURE__*/React.createElement("tr", {
    key: i
  }, keys.map(key => /*#__PURE__*/React.createElement("td", {
    key: key
  }, ReportAssessment.text(row[key]) || '—'))))))), /*#__PURE__*/React.createElement(AssessmentPager, {
    page: page,
    size: size,
    length: results.length,
    onPage: setPage,
    sizes: inventorySizes,
    onSize: n => {
      setPage(0);
      setSize(n);
    }
  })));
}
function AssessmentTenant({
  model,
  navigate,
  overrides
}) {
  const show = key => !overrides?.hiddenElements?.includes('appendix-' + key);
  const data = model.data;
  const extras = data.reportExtras?.schemaVersion === '1.0' ? data.reportExtras.inventory : null;
  const {
    list,
    sources,
    defined
  } = ReportAssessment;
  const directory = data.tenant?.[0];
  const defaults = model.findings.filter(row => /^ENTRA-SECDEFAULT-001(?:\.|$)/.test(row.checkId));
  const mfa = data.mfaStats;
  const hybrid = data.adHybrid;
  const {
    securityFindings,
    highRiskFindings,
    ...sync
  } = hybrid || {};
  const dns = list(data.dns);
  const ca = list(data.ca);
  const categories = new Map();
  const intune = [[/^COMPLIANCE/, 'Device compliance'], [/^DEVICE/, 'Device configuration'], [/^CONFIG/, 'Configuration profiles'], [/^APP/, 'App protection'], [/^SECURITY/, 'Security baselines'], [/^(VPN|WIFI|REMOTE)/, 'VPN and network'], [/^REMOVABLEMEDIA/, 'Removable media'], [/^(ENROLLMENT|ENROLL|INVENTORY|AUTODISC)/, 'Enrollment'], [/^(ENCRYPTION|MOBILEENCRYPT|FIPS)/, 'Encryption'], [/^(RBAC|MAA|WIPEAUDIT|UPDATE|MOBILECODE|PORTSTORAGE)/, 'Administration and updates']];
  for (const row of model.findings.filter(row => row.domain === 'Intune')) {
    const id = String(row.checkId).replace(/^INTUNE-/, '');
    const name = intune.find(([pattern]) => pattern.test(id))?.[1] || 'Other';
    if (!categories.has(name)) categories.set(name, []);
    categories.get(name).push(row);
  }
  function link(fileName) {
    const src = sources(model).find(s => s.fileName === fileName && s.state !== 'Blocked');
    return src && /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      onClick: () => navigate('assessment', {
        tab: 'sources',
        sourceId: src.sourceId
      })
    }, "View source · ", fileName);
  }
  const facts = (title, values, file, labels, note) => /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, /*#__PURE__*/React.createElement("h2", null, title), /*#__PURE__*/React.createElement(AssessmentFields, {
    values: values,
    labels: labels
  }), note && /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, note), file && link(file));
  const registrationLabels = {
    IsMfaRegistered: 'MFA registered',
    IsMfaCapable: 'MFA capable',
    IsSsprRegistered: 'SSPR registered',
    IsSsprCapable: 'SSPR capable',
    IsPasswordlessCapable: 'Passwordless capable'
  };
  const rates = Object.fromEntries(Object.entries(extras?.registration || {}).map(([k, v]) => [k, v.known ? Math.round(v.yes * 100 / v.known) + '% · ' + v.yes + ' of ' + v.known + (v.unknown ? ' · ' + v.unknown + ' unknown' : '') : 'Unavailable']));
  const strength = mfa?.total > 0 ? {
    ...mfa
  } : null;
  if (strength) {
    for (const k of ['phishResistant', 'standard', 'weak', 'none']) {
      if (defined(mfa[k])) strength[k] = mfa[k] + ' · ' + Math.round(100 * mfa[k] / mfa.total) + '%';
    }
  }
  const states = new Map();
  for (const row of ca) states.set(row.State || 'Unknown', (states.get(row.State || 'Unknown') || 0) + 1);
  const caNote = [...states].map(([name, n]) => n + ' ' + name).join(' · ');
  const dnsNote = dns.length ? [dns.filter(r => r.SPF && !r.SPF.includes('Not')).length + ' SPF records', dns.filter(r => r.DKIMStatus === 'OK').length + ' DKIM OK', dns.filter(r => ['reject', 'quarantine'].includes(r.DMARCPolicy)).length + ' enforcing DMARC'].join(' · ') : '';
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "assess-grid"
  }, show('tenant') && facts('Directory', {
    ...directory,
    SecurityDefaultsEnabled: extras?.securityDefaultsEnabled ?? directory?.SecurityDefaultsEnabled ?? (defaults.length === 1 ? defaults[0].current : null)
  }, '01-Tenant-Info.csv', {
    OrgDisplayName: 'Organization',
    TenantId: 'Tenant ID',
    CreatedDateTime: 'Created',
    SecurityDefaultsEnabled: 'Security Defaults'
  }), facts('Accounts', {
    ...data.users?.[0],
    ...extras?.users
  }, '02-User-Summary.csv', {
    SyncedFromOnPrem: 'Synced from on-premises',
    StaleMember: 'Stale members'
  }, 'Stale members are enabled non-guests with no sign-in in the last 90 days, including those who never signed in.'), show('mfa-coverage') && facts('MFA strength', strength, '03-MFA-Report.csv', {
    phishResistant: 'Phishing-resistant',
    none: 'None or unrecorded',
    admins: 'Administrators',
    adminsWithoutMfa: 'Administrators without MFA'
  }, 'Strength uses all returned registration records.'), show('mfa-coverage') && facts('Registration and capability', rates, null, registrationLabels, 'Each rate includes records with a known value for that flag. SSPR means self-service password reset.')), ['licenses', 'privileged-roles', 'ca-policies', 'email-auth'].some(show) && /*#__PURE__*/React.createElement("h2", null, "Directory and policy inventory"), show('licenses') && /*#__PURE__*/React.createElement(TenantInventory, {
    title: "Licenses",
    rows: list(data.licenses),
    columns: {
      License: 'SKU',
      Assigned: 'Assigned',
      Total: 'Total'
    },
    note: link('08-License-Summary.csv')
  }), show('privileged-roles') && /*#__PURE__*/React.createElement(TenantInventory, {
    title: "Privileged role assignments",
    rows: list(data['admin-roles']),
    columns: {
      RoleName: 'Role',
      MemberDisplayName: 'Member'
    },
    note: link('04-Admin-Roles.csv')
  }), show('ca-policies') && /*#__PURE__*/React.createElement(TenantInventory, {
    title: "Conditional Access policies",
    rows: ca,
    columns: {
      DisplayName: 'Policy',
      State: 'State'
    },
    note: /*#__PURE__*/React.createElement(React.Fragment, null, caNote, " ", link('05-Conditional-Access.csv'))
  }), show('email-auth') && /*#__PURE__*/React.createElement(TenantInventory, {
    title: "Email authentication",
    rows: dns,
    columns: {
      Domain: 'Domain',
      SPF: 'SPF',
      DKIM: 'DKIM',
      DKIMStatus: 'DKIM status',
      DMARC: 'DMARC',
      DMARCPolicy: 'DMARC policy'
    },
    note: /*#__PURE__*/React.createElement(React.Fragment, null, dnsNote, " ", link('12-DNS-Email-Authentication.csv'))
  }), /*#__PURE__*/React.createElement("h2", null, "Workloads and hybrid identity"), /*#__PURE__*/React.createElement("div", {
    className: "assess-grid"
  }, facts('Mailbox summary', data.mailboxSummary, '09-Mailbox-Summary.csv'), facts('Mail flow', data.mailflowStats, '10-Mail-Flow.csv', {
    transportRules: 'Enabled transport rules'
  }), facts('SharePoint and OneDrive', data.sharepointConfig, '20b-SharePoint-Security-Config.csv', {
    SharingLevel: 'SharePoint sharing',
    OneDriveSharingLevel: 'OneDrive sharing'
  }), facts('Device compliance', data.deviceStats, '13-Device-Summary.csv'), show('hybrid-sync') && facts('Hybrid sync', sync, hybrid?.entraOnly ? '01-Tenant-Info.csv' : '23-Hybrid-Sync.csv', {
    pwHashSync: 'Password hash sync',
    entraOnly: 'Entra only'
  }, hybrid?.entraOnly && 'Only Entra-side synchronization data was supplied.'), facts('Active Directory security', hybrid?.entraOnly ? null : {
    securityFindings,
    highRiskFindings
  }, '26-AD-Security.csv')), /*#__PURE__*/React.createElement("h2", null, "Intune coverage by category"), !categories.size ? /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "No Intune observations were supplied.") : /*#__PURE__*/React.createElement("div", {
    className: "card assess-list"
  }, [...categories].map(([name, rows]) => {
    const {
      counts,
      observed
    } = ReportModel.summarize(rows);
    return /*#__PURE__*/React.createElement("button", {
      key: name,
      className: "assess-line",
      onClick: () => ReportAssessment.explore(navigate, rows, 'Intune · ' + name)
    }, /*#__PURE__*/React.createElement("span", null, name, /*#__PURE__*/React.createElement("small", null, rows.length, " checks · ", counts.Fail, " failed · ", counts.Warning, " warning")), /*#__PURE__*/React.createElement("span", null, observed.denominator ? observed.numerator + ' of ' + observed.denominator + ' passed' : 'No scored checks'));
  })));
}
function AssessmentPermissions({
  model
}) {
  const p = model.data.permissions;
  if (!p) return /*#__PURE__*/React.createElement("p", {
    className: "card"
  }, "No permissions file was supplied. Access could not be verified.");
  const values = k => ReportAssessment.list(k);
  const summary = k => k == null ? 'Unknown' : values(k).length;
  const missing = values(p.missing);
  const sections = [...new Set([...values(p.activeSections), ...Object.keys(p.sections || {})])];
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, /*#__PURE__*/React.createElement("h2", null, "Access at collection time"), /*#__PURE__*/React.createElement(AssessmentFields, {
    values: {
      authentication: p.authMode,
      recorded: p.generatedAtUtc,
      version: p.assessmentVersion,
      activeSections: values(p.activeSections).join(', '),
      required: summary(p.required),
      granted: summary(p.granted),
      missing: summary(p.missing)
    }
  }), missing.length > 0 && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, "Missing permissions · ", missing.join(', ')), /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Collector failures and permission deficits are recorded separately. A granted permission alone does not prove a collector succeeded.")), /*#__PURE__*/React.createElement("h2", null, "Access by section"), /*#__PURE__*/React.createElement("div", {
    className: "card assess-list"
  }, sections.map(section => {
    const scope = p.sections?.[section];
    const gap = values(scope?.missing);
    const required = values(scope?.required);
    const state = gap.length || scope?.ok === false ? 'Deficit' : scope?.ok === true ? 'No reported deficit' : 'Unknown';
    const granted = values(p.granted).map(v => v.toLowerCase());
    return /*#__PURE__*/React.createElement("details", {
      key: section
    }, /*#__PURE__*/React.createElement("summary", null, /*#__PURE__*/React.createElement("span", null, section), /*#__PURE__*/React.createElement("span", null, state)), /*#__PURE__*/React.createElement("p", null, summary(scope?.required), " required · ", summary(scope?.missing), " missing"), [...new Set([...required, ...gap])].map(name => /*#__PURE__*/React.createElement("div", {
      className: "assess-line",
      key: name
    }, /*#__PURE__*/React.createElement("code", null, name), /*#__PURE__*/React.createElement("span", null, gap.includes(name) ? 'Missing' : granted.includes(name.toLowerCase()) ? 'Granted' : 'Unconfirmed'))));
  }), !sections.length && /*#__PURE__*/React.createElement("p", null, "No section details were recorded."), ['required', 'granted', 'missing'].map(k => p[k] != null && /*#__PURE__*/React.createElement("details", {
    key: k
  }, /*#__PURE__*/React.createElement("summary", null, "All ", k, " permissions (", summary(p[k]), ")"), values(p[k]).map(name => /*#__PURE__*/React.createElement("p", {
    key: name
  }, /*#__PURE__*/React.createElement("code", null, name)))))));
}
function AssessmentDecisions({
  model,
  navigate,
  openFinding
}) {
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "flex assess-tools"
  }, /*#__PURE__*/React.createElement("h2", null, "Assessor decisions (", model.decisions.length, ")"), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => navigate('actions')
  }, "Open actions")), /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Only active decisions affect the open queue. They leave collected observations and scores unchanged."), /*#__PURE__*/React.createElement("div", {
    className: "card assess-list"
  }, model.decisions.map((d, i) => {
    const linked = model.findings.filter(r => r.decision === d);
    return /*#__PURE__*/React.createElement("details", {
      key: i
    }, /*#__PURE__*/React.createElement("summary", null, /*#__PURE__*/React.createElement("span", null, d.setting, /*#__PURE__*/React.createElement("small", null, d.checkId, " · ", d.type)), /*#__PURE__*/React.createElement("span", null, d.state)), /*#__PURE__*/React.createElement(AssessmentFields, {
      values: {
        approvedBy: d.approvedBy,
        approvedAt: d.approvedAt,
        expiresAt: d.expiresAt,
        justification: d.justification,
        evidence: d.evidence,
        observedValue: d.observedValue
      }
    }), linked.length === 1 && /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      onClick: () => openFinding(linked[0].instanceId, 'finding', [linked[0].instanceId])
    }, "View original finding"));
  }), !model.decisions.length && /*#__PURE__*/React.createElement("p", null, "No decisions recorded.")));
}

// The final external manifest is written after HTML generation. Its entries can
// be compared with this snapshot and any explicitly selected local artifacts.
async function checkAssessmentManifest(model, manifest, files = []) {
  if (manifest?.toolName !== 'M365-Assess' || !Array.isArray(manifest.outputArtifacts) || !Number.isFinite(Date.parse(manifest.generatedAtUtc))) throw Error('Unrecognized provenance format.');
  const {
    data
  } = model;
  const run = data.reportExtras?.run || {};
  const tenant = data.tenant?.[0]?.TenantId || data.assessmentDecisions?.tenantId || run.tenantId;
  if (!tenant || !manifest.tenantId || String(tenant).toLowerCase() !== String(manifest.tenantId).toLowerCase()) {
    throw Error('The tenant could not be matched to this report.');
  }
  if (Date.parse(manifest.generatedAtUtc) < Date.parse(data.assessedAt)) throw Error('The manifest predates this assessment.');
  for (const key of ['toolVersion', 'registryDataVersion', 'environment']) {
    if (run[key] && run[key] !== manifest[key]) throw Error('The manifest describes a different run.');
  }
  const artifacts = new Map();
  for (const item of manifest.outputArtifacts) {
    if (typeof item?.name !== 'string' || !/^[^\\/:*?"<>|\x00-\x1f]+$/.test(item.name) || !/^[a-f0-9]{64}$/i.test(item.sha256) || artifacts.has(item.name.toLowerCase())) {
      throw Error('Invalid or ambiguous manifest entries.');
    }
    artifacts.set(item.name.toLowerCase(), item);
  }
  const expected = [...ReportAssessment.sources(model).filter(s => s.readable), ...ReportAssessment.list(data.reportExtras?.artifacts).filter(a => a.availability === 'Available')].filter(s => s.fileName && s.sha256);
  if (!expected.length) throw Error('No recorded source or attachment hashes to identify this run.');
  const different = [];
  for (const src of expected) {
    const item = artifacts.get(src.fileName.toLowerCase());
    if (item && item.sha256.toLowerCase() === src.sha256.toLowerCase()) continue;
    // Regeneration creates new companions. Never count them as verified originals.
    if (run.regenerated === true && ['workbook', 'bridge'].includes(src.kind) && data.reportExtras.artifacts?.includes(src)) {
      different.push(src.fileName);
      continue;
    }
    throw Error('Missing or mismatched source · ' + src.fileName);
  }
  const checked = new Set();
  for (const file of files) {
    const key = file.name.toLowerCase();
    const item = artifacts.get(key);
    if (!item || checked.has(key) || item.bytes !== file.size || (await ReportAssessment.hash(await file.arrayBuffer())) !== item.sha256.toLowerCase()) {
      throw Error('Missing or mismatched local artifact · ' + file.name);
    }
    checked.add(key);
  }
  if (different.length === expected.length) throw Error('No matching hashes to identify this run.');
  return {
    matched: expected.length - different.length,
    checked,
    different
  };
}
function AssessmentRun({
  model,
  navigate
}) {
  const {
    data
  } = model;
  const extras = data.reportExtras?.schemaVersion === '1.0' ? data.reportExtras : {};
  const run = extras.run || {};
  const [result, setResult] = React.useState(null);
  async function verify(e) {
    const files = Array.from(e.target.files);
    e.target.value = '';
    if (!files.length) return;
    setResult({
      pending: true
    });
    try {
      const manifests = files.filter(file => file.name === '_Assessment-Provenance.json');
      if (manifests.length !== 1) throw Error('Select exactly one original _Assessment-Provenance.json.');
      const manifest = JSON.parse((await manifests[0].text()).replace(/^\uFEFF/, ''));
      const checked = await checkAssessmentManifest(model, manifest, files.filter(f => f !== manifests[0]));
      setResult({
        manifest,
        ...checked
      });
    } catch (e) {
      setResult({
        error: e instanceof SyntaxError ? 'Unreadable provenance JSON.' : e.message
      });
    }
  }
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, /*#__PURE__*/React.createElement("h2", null, "Assessment run"), /*#__PURE__*/React.createElement(AssessmentFields, {
    values: {
      collected: data.assessedAt,
      generated: run.generatedAtUtc,
      durationSeconds: run.durationSeconds,
      toolVersion: run.toolVersion || data.permissions?.assessmentVersion,
      registryDataVersion: run.registryDataVersion,
      environment: run.environment,
      authentication: data.permissions?.authMode,
      compact: run.compact,
      quickScan: run.quickScan,
      privateSources: run.includeReportSources,
      reportSchema: data.schemaVersion,
      sourceSchema: extras.schemaVersion
    }
  }), model.collection.scope && /*#__PURE__*/React.createElement("p", null, model.collection.scope)), /*#__PURE__*/React.createElement("h2", null, "Recorded files and hashes"), /*#__PURE__*/React.createElement("div", {
    className: "card assess-list"
  }, ReportAssessment.list(extras.artifacts).map((a, i) => /*#__PURE__*/React.createElement("details", {
    key: i
  }, /*#__PURE__*/React.createElement("summary", null, a.fileName || a.kind, " · ", a.availability), /*#__PURE__*/React.createElement(AssessmentFields, {
    values: {
      bytes: a.size,
      sha256: a.sha256
    }
  }))), ReportAssessment.sources(model).map((s, i) => /*#__PURE__*/React.createElement("details", {
    key: i
  }, /*#__PURE__*/React.createElement("summary", null, s.fileName || s.collector, " · ", s.state), /*#__PURE__*/React.createElement(AssessmentFields, {
    values: {
      records: s.rowCount,
      sha256: s.sha256
    }
  }), s.readable && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('assessment', {
      tab: 'sources',
      sourceId: s.sourceId
    })
  }, "Inspect source"))), !model.sources.length && !extras.artifacts?.length && /*#__PURE__*/React.createElement("p", null, "No file metadata was supplied.")), /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, /*#__PURE__*/React.createElement("h2", null, "Verify external provenance"), run.regenerated && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, "This report was regenerated. The HTML and companion files may differ from the original manifest. Only selected files are checked byte for byte."), /*#__PURE__*/React.createElement("p", null, "Select the final _Assessment-Provenance.json and any original files you want to check. The manifest is written after report generation. Its hashes can detect differences but do not authenticate the author."), /*#__PURE__*/React.createElement("label", null, "Choose manifest and optional artifacts ", /*#__PURE__*/React.createElement("input", {
    type: "file",
    multiple: true,
    disabled: result?.pending,
    onChange: verify
  })), result?.pending && /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, "Checking files locally…"), result?.error && /*#__PURE__*/React.createElement("p", {
    role: "alert"
  }, result.error), result?.manifest && /*#__PURE__*/React.createElement(React.Fragment, null, result.different.length > 0 && /*#__PURE__*/React.createElement("p", {
    role: "alert",
    className: "shell-warning"
  }, "Regenerated files that are missing from or differ from this manifest remain unverified · ", result.different.join(', ')), /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, result.matched, " recorded hashes agree with the manifest. ", result.checked.size, " selected ", result.checked.size === 1 ? 'file' : 'files', " verified byte for byte."), /*#__PURE__*/React.createElement(AssessmentFields, {
    values: {
      manifestGenerated: result.manifest.generatedAtUtc,
      durationSeconds: result.manifest.durationSeconds,
      toolVersion: result.manifest.toolVersion,
      registryDataVersion: result.manifest.registryDataVersion,
      environment: result.manifest.environment,
      sections: result.manifest.sectionsRun,
      collectors: result.manifest.collectorsRun
    }
  }), result.manifest.outputArtifacts.map(item => /*#__PURE__*/React.createElement("details", {
    key: item.name
  }, /*#__PURE__*/React.createElement("summary", null, item.name, " · ", result.checked.has(item.name.toLowerCase()) ? 'File verified' : 'File not selected'), /*#__PURE__*/React.createElement("code", null, item.sha256))))));
}
function AssessmentPage(props) {
  const views = {
    collection: ['Collection', AssessmentCollection],
    tenant: ['Tenant overview', AssessmentTenant],
    sources: ['Source tables', AssessmentSources],
    permissions: ['Permissions', AssessmentPermissions],
    decisions: ['Decisions', AssessmentDecisions],
    run: ['Run details', AssessmentRun]
  };
  const tab = Object.hasOwn(views, props.route.tab) ? props.route.tab : 'collection';
  const View = views[tab][1];
  return /*#__PURE__*/React.createElement("section", {
    className: "assess",
    "aria-label": "Assessment"
  }, /*#__PURE__*/React.createElement("h1", null, "Assessment details"), /*#__PURE__*/React.createElement("div", {
    className: "flex assess-tabs",
    role: "group",
    "aria-label": "Assessment view"
  }, Object.entries(views).map(([id, [label]]) => /*#__PURE__*/React.createElement("button", {
    key: id,
    className: "shell-link",
    "aria-pressed": id === tab,
    onClick: () => props.navigate('assessment', {
      tab: id
    })
  }, label))), /*#__PURE__*/React.createElement(View, props));
}
reportViews.assessment = AssessmentPage;
function BriefScores({
  model,
  stats,
  inspect,
  navigate,
  route,
  showCard
}) {
  const {
    totals,
    data
  } = model;
  const id = stats.frameworks.includes(route.framework) ? route.framework : stats.frameworks[0];
  const rows = id ? model.byFramework(id) : [];
  const ratio = ReportModel.summarize(rows).observed;
  const mapped = new Set(rows);
  const quick = stats.quick.filter(r => mapped.has(r));
  const measures = [['Security Risk', totals.observed, stats.observed, 'Passes among Pass, Fail and Warning results.'], ['Compliance Readiness', totals.readiness, stats.readiness, 'Also includes Review in the denominator.'], ['Quick Wins', null, stats.quick, 'Open failures with low or small remediation effort.'], ['Requires Licensing', null, stats.licensed, 'Checks marked NotLicensed.'], ['Manual Validation', null, stats.manual, 'Review checks without an active attestation.']];
  const breakdown = [['kpi-critical', 'Open critical findings', model.open.filter(r => r.severity === 'critical')], ['kpi-fails', 'Failed checks', model.byStatus('Fail')], ['kpi-warnings', 'Warnings', model.byStatus('Warning')], ['kpi-passing', 'Passing checks', model.byStatus('Pass')], ['kpi-notassessed', 'Not assessed', stats.unassessed]].filter(([key]) => showCard(key));
  return /*#__PURE__*/React.createElement("section", {
    className: "brief-detail",
    id: "scoring"
  }, /*#__PURE__*/React.createElement("h1", null, "Scope and scores"), /*#__PURE__*/React.createElement("p", null, model.collection.state, " collection · ", totals.total, " configuration results. The scores exclude informational and unassessed results and all compromise indicators. Decisions change open work only."), /*#__PURE__*/React.createElement("div", {
    className: "brief-stat-grid"
  }, measures.map(([label, rate, population, text]) => /*#__PURE__*/React.createElement("button", {
    className: "card",
    key: label,
    onClick: () => inspect(label, population)
  }, /*#__PURE__*/React.createElement("span", null, label), /*#__PURE__*/React.createElement("strong", null, rate ? briefPercent(rate) : population.length), /*#__PURE__*/React.createElement("small", null, rate && rate.denominator > 0 && rate.numerator + ' of ' + rate.denominator + '. ', text)))), breakdown.length > 0 && /*#__PURE__*/React.createElement("details", {
    className: "card"
  }, /*#__PURE__*/React.createElement("summary", null, "Result counts"), /*#__PURE__*/React.createElement("p", null, "Open critical findings can overlap the status counts. Decisions affect only open work."), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, breakdown.map(([key, label, population]) => /*#__PURE__*/React.createElement("button", {
    key: key,
    className: "btn",
    disabled: !population.length,
    onClick: () => inspect(label, population)
  }, label, " (", population.length, ")")))), id && /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "brief-heading"
  }, /*#__PURE__*/React.createElement("h2", null, "Framework coverage"), /*#__PURE__*/React.createElement("select", {
    "aria-label": "Headline framework",
    value: id,
    onChange: e => navigate('briefing', {
      brief: 'scores',
      framework: e.target.value
    }, true)
  }, stats.frameworks.map(key => /*#__PURE__*/React.createElement("option", {
    key: key,
    value: key
  }, data.frameworks.find(fw => fw.id === key)?.full || key)))), /*#__PURE__*/React.createElement("p", null, briefPercent(ratio), " · ", ratio.numerator, " of ", ratio.denominator, " scored checks passed across ", rows.length, " mapped results. Mappings alone cannot establish compliance."), quick.length > 0 && /*#__PURE__*/React.createElement("p", null, quick.length, " quick wins. If all passed, coverage would be ", Math.round(100 * (ratio.numerator + quick.length) / ratio.denominator), "%."), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => inspect('Framework results', rows)
  }, "View mapped checks"), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('compliance', {
      scope: {
        id,
        visible: [id]
      }
    })
  }, "Open framework"))), showCard('posture-score-card') && /*#__PURE__*/React.createElement(SecureScorePanel, {
    scores: data.score || []
  }));
}
function SecureScorePanel({
  scores
}) {
  const number = value => value == null || String(value).trim() === '' || !Number.isFinite(Number(value)) ? null : Number(value);
  const points = value => number(value) ?? 'Unavailable';
  const percent = value => number(value) === null ? 'Unavailable' : number(value) + '%';
  const current = scores[0] || {};
  const samples = scores.filter(s => s.CreatedDateTime && Number.isFinite(Date.parse(s.CreatedDateTime)) && number(s.Percentage) !== null).sort((a, b) => Date.parse(a.CreatedDateTime) - Date.parse(b.CreatedDateTime));
  const line = samples.map((s, i) => [100 * i / Math.max(samples.length - 1, 1), 32 - .3 * number(s.Percentage)].join(',')).join(' ');
  return /*#__PURE__*/React.createElement("section", {
    className: "card"
  }, /*#__PURE__*/React.createElement("h2", null, "Microsoft Secure Score"), /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("strong", null, percent(current.Percentage)), " · ", points(current.CurrentScore), " of ", points(current.MaxScore), " points · Peer average ", percent(current.AverageComparativeScore)), /*#__PURE__*/React.createElement("p", null, "Microsoft-managed ", points(current.MicrosoftScore), " · Customer-earned ", points(current.CustomerScore)), current.CreatedDateTime && /*#__PURE__*/React.createElement("p", null, "Published ", current.CreatedDateTime), samples.length > 1 ? /*#__PURE__*/React.createElement("details", null, /*#__PURE__*/React.createElement("summary", null, "Microsoft score history (", samples.length, ")"), /*#__PURE__*/React.createElement("svg", {
    "aria-hidden": "true",
    viewBox: "-2 -2 104 38",
    width: "260",
    style: {
      maxWidth: '100%'
    }
  }, /*#__PURE__*/React.createElement("polyline", {
    fill: "none",
    stroke: "var(--accent)",
    strokeWidth: "1.25",
    points: line
  })), samples.map((s, i) => /*#__PURE__*/React.createElement("p", {
    key: i
  }, s.CreatedDateTime, " · ", percent(s.Percentage)))) : /*#__PURE__*/React.createElement("p", null, "Insufficient dated Secure Score history for a trend."));
}
function BriefAreas({
  model,
  inspect,
  showCard
}) {
  const topics = reportViews.areas(model);
  const domains = [...new Set(model.findings.map(r => r.domain))];
  const detail = (title, rows, tile) => {
    const stats = ReportModel.summarize(rows);
    const unassessed = ['Unknown', 'Skipped', 'NotLicensed', 'NotApplicable'].filter(s => stats.counts[s]);
    const worst = rows.filter(r => ['Fail', 'Warning'].includes(r.status)).sort((a, b) => (PT_SEV_RANK[a.severity] ?? 9) - (PT_SEV_RANK[b.severity] ?? 9))[0];
    return /*#__PURE__*/React.createElement("section", {
      className: "card",
      key: title
    }, /*#__PURE__*/React.createElement("h3", null, title), tile && /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("strong", null, tile.verdict), " ", tile.reason), tile?.metric?.value != null && /*#__PURE__*/React.createElement("p", null, tile.metric.value, " ", tile.metric.unit), tile?.missingSections.length > 0 && /*#__PURE__*/React.createElement("p", null, "Missing sections · ", tile.missingSections.join(', ')), tile?.incomplete.length > 0 && /*#__PURE__*/React.createElement("p", null, "Incomplete · ", tile.incomplete.join(', ')), /*#__PURE__*/React.createElement("p", null, stats.counts.Pass, " pass · ", stats.counts.Fail, " fail · ", stats.counts.Warning, " warning · ", stats.counts.Review, " review · ", stats.counts.Info, " info"), worst && /*#__PURE__*/React.createElement("p", null, "Highest gap severity · ", worst.severity || 'Unrated'), unassessed.map(s => /*#__PURE__*/React.createElement("button", {
      key: s,
      className: "shell-link",
      onClick: () => inspect(title + ' · ' + s, rows.filter(r => r.status === s))
    }, s, " (", stats.counts[s], ")")), rows.length > 0 && /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      onClick: () => inspect(title, rows)
    }, "Explore ", briefCheckCount(rows.length), " ", /*#__PURE__*/React.createElement(ShellIcon, {
      name: "forward"
    })));
  };
  return /*#__PURE__*/React.createElement("section", {
    className: "brief-detail",
    id: "overview"
  }, /*#__PURE__*/React.createElement("h1", null, "Areas and domains"), /*#__PURE__*/React.createElement("p", null, model.collection.state, " collection. A result can support several areas. Area totals may overlap."), showCard('posture-tiles') && /*#__PURE__*/React.createElement("div", {
    className: "brief-stat-grid"
  }, topics.map(({
    id,
    label,
    ids
  }) => detail(label, ids.map(model.get), ptDeriveTile(PT_TILE_DEFS.find(def => def.id === id), {
    ...model.data,
    findings: model.findings
  })))), /*#__PURE__*/React.createElement("h2", null, "Domains"), /*#__PURE__*/React.createElement("div", {
    className: "brief-stat-grid"
  }, domains.map(domain => detail(domain || 'Unspecified domain', model.byDomain(domain)))));
}

// Compromise indicator events arrive as generic rows (Time, Actor, Target,
// Detail, ...). These helpers turn them into a table a person can scan:
// UTC times in one format, newest first, and no column that is empty,
// identical on every row, or only repeats what the Detail sentence says.
const HUNT_LABELS = {
  Time: 'Time (UTC)',
  Detail: 'What happened',
  Actor: 'Done by',
  Target: 'Target',
  IpAddress: 'IP address'
};
const HUNT_ORDER = ['Time', 'Detail', 'Actor', 'Target', 'IpAddress'];
function huntTime(value) {
  const text = String(value ?? '').trim();
  if (!text) return null;
  let ms = NaN;
  const iso = /^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}/.test(text);
  // Older collectors wrote US-format UTC with no zone marker.
  const us = text.match(/^(\d{1,2})\/(\d{1,2})\/(\d{4})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(AM|PM)?$/i);
  if (iso) ms = Date.parse(/(Z|[+-]\d{2}:?\d{2})$/i.test(text) ? text : text.replace(' ', 'T') + 'Z');else if (us) {
    let hour = Number(us[4]) % (us[7] ? 12 : 24);
    if (us[7]?.toUpperCase() === 'PM') hour += 12;
    ms = Date.UTC(Number(us[3]), Number(us[1]) - 1, Number(us[2]), hour, Number(us[5]), Number(us[6] || 0));
  }
  return Number.isFinite(ms) ? ms : null;
}
const huntStamp = ms => new Date(ms).toISOString().slice(0, 16).replace('T', ' ');
function huntTable(samples) {
  const rows = samples.filter(s => s && typeof s === 'object');
  const text = (row, key) => String(row?.[key] ?? '').trim();
  const keys = [...new Set(rows.flatMap(Object.keys))].sort((a, b) => (HUNT_ORDER.indexOf(a) + 1 || 99) - (HUNT_ORDER.indexOf(b) + 1 || 99));
  const same = [];
  const columns = keys.filter(key => {
    const values = rows.map(row => text(row, key));
    if (values.every(v => !v)) return false;
    if (key !== 'Time' && key !== 'Detail' && rows.length > 1 && values.every(v => v === values[0])) {
      same.push([HUNT_LABELS[key] || key, values[0]]);
      return false;
    }
    if (key === 'Target' && keys.includes('Detail')) {
      const covered = rows.every(row => text(row, 'Target').split(/,\s*/).filter(Boolean).every(part => text(row, 'Detail').includes(part.replace(/^(application|service principal) /, '').replace(/^'|'$/g, ''))));
      if (covered) return false;
    }
    return true;
  });
  const times = rows.map(row => huntTime(row.Time));
  const order = rows.map((row, i) => i);
  if (times.every(t => t !== null)) order.sort((a, b) => times[b] - times[a]);
  return {
    columns,
    same,
    rows: order.map(i => columns.map(key => key === 'Time' && times[i] !== null ? huntStamp(times[i]) : text(rows[i], key)))
  };
}
function huntParse(row) {
  let evidence = row.evidence?.raw;
  for (let i = 0; i < 2 && typeof evidence === 'string'; i++) {
    try {
      evidence = JSON.parse(evidence);
    } catch {
      evidence = null;
    }
  }
  return evidence && typeof evidence === 'object' ? evidence : null;
}

// One plain sentence for what the check found and how much it examined.
function huntHeadline(row, evidence, total) {
  const coverage = evidence?.coverage;
  const span = evidence?.window ? String(evidence.window) : '';
  const scope = !span ? '' : /^(the|in) /.test(span) ? ' in ' + span.replace(/^in /, '') : ' in the ' + span;
  let found;
  if (row.status === 'Pass') found = 'Nothing found' + scope + '.';else if (total !== null && total > 0) found = total + (total === 1 ? ' event' : ' events') + ' found' + scope + '.';else return row.current;
  if (!coverage || !Number.isFinite(coverage.total) || !coverage.scope) return found;
  const examined = coverage.complete ? coverage.total === 1 ? 'Coverage was complete.' : 'Examined all ' + coverage.total + ' ' + coverage.scope + '.' : 'Examined only ' + coverage.examined + ' of ' + coverage.total + ' ' + coverage.scope + ', so more may exist.';
  return found + ' ' + examined;
}
function Investigation({
  hunt,
  openFinding,
  navigate
}) {
  const ids = hunt.rows.map(r => r.instanceId);
  return /*#__PURE__*/React.createElement("section", {
    className: "brief-detail",
    id: "compromise-indicators"
  }, /*#__PURE__*/React.createElement("h1", null, "Compromise indicators"), /*#__PURE__*/React.createElement("p", null, hunt.hits.length, " flagged · ", hunt.clean, " clear within scope · ", hunt.unavailable, " not evaluated"), /*#__PURE__*/React.createElement("p", null, "Results cover only the checks and observation windows shown. These checks are excluded from configuration scores and the remediation plan."), hunt.partial && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, "Some compromise collectors could not complete."), !ids.length && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('assessment', {
      tab: 'collection'
    })
  }, "No recorded checks · View collection"), hunt.rows.map(row => {
    const {
      samples,
      total
    } = ReportBriefing.events(row);
    const evidence = huntParse(row);
    const table = huntTable(samples);
    const flagged = row.status === 'Fail' || row.status === 'Warning';
    return /*#__PURE__*/React.createElement("details", {
      key: row.instanceId,
      className: "card hunt-card",
      open: row.status !== 'Pass'
    }, /*#__PURE__*/React.createElement("summary", null, row.status, " · ", row.setting), /*#__PURE__*/React.createElement("p", {
      className: "hunt-lead"
    }, huntHeadline(row, evidence, total)), flagged && row.rationale && /*#__PURE__*/React.createElement("div", {
      className: "hunt-part"
    }, /*#__PURE__*/React.createElement("h3", null, "Why it matters"), /*#__PURE__*/React.createElement("p", null, row.rationale)), row.remediation && /*#__PURE__*/React.createElement("div", {
      className: "hunt-part"
    }, /*#__PURE__*/React.createElement("h3", null, flagged ? 'What to do' : 'Next step'), /*#__PURE__*/React.createElement("p", null, row.remediation)), table.columns.length > 0 && /*#__PURE__*/React.createElement("div", {
      className: "hunt-part"
    }, /*#__PURE__*/React.createElement("h3", null, "Events"), total !== null && total > samples.length && /*#__PURE__*/React.createElement("p", null, "Showing ", samples.length, " of ", total, ". The full list is in the collector CSV in the assessment folder."), table.same.length > 0 && /*#__PURE__*/React.createElement("p", {
      className: "hunt-same"
    }, "Every event · ", table.same.map(([k, v]) => k + ': ' + v).join(' · ')), /*#__PURE__*/React.createElement("div", {
      className: "table-wrap",
      tabIndex: "0",
      role: "region",
      "aria-label": row.setting + ' events'
    }, /*#__PURE__*/React.createElement("table", {
      className: "hunt-table"
    }, /*#__PURE__*/React.createElement("thead", null, /*#__PURE__*/React.createElement("tr", null, table.columns.map(k => /*#__PURE__*/React.createElement("th", {
      key: k,
      scope: "col",
      className: 'hunt-' + k.toLowerCase()
    }, HUNT_LABELS[k] || k)))), /*#__PURE__*/React.createElement("tbody", null, table.rows.map((cells, i) => /*#__PURE__*/React.createElement("tr", {
      key: i
    }, cells.map((v, j) => /*#__PURE__*/React.createElement("td", {
      key: j,
      className: 'hunt-' + table.columns[j].toLowerCase()
    }, v || '—')))))))), (row.evidence?.limitations || row.checkId) && /*#__PURE__*/React.createElement("details", {
      className: "hunt-scope"
    }, /*#__PURE__*/React.createElement("summary", null, "Scope and limits"), row.evidence?.limitations && /*#__PURE__*/React.createElement("p", null, row.evidence.limitations), /*#__PURE__*/React.createElement("p", null, row.checkId, " · ", row.severity || 'Unrated', " severity")), /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      onClick: () => openFinding(row.instanceId, 'evidence', ids)
    }, "View evidence ", row.sourceRef && '· ' + row.sourceRef.fileName + ' · record ' + row.sourceRef.ordinal));
  }));
}

// The Briefing for a run that collected compromise indicators and no
// configuration checks. Configuration scores would all read zero or
// Unavailable, so the page leads with what the hunt found instead.
function huntLookback(rows) {
  const days = rows.map(row => String(huntParse(row)?.window || '').match(/last (\d+) days?/i)).filter(Boolean).map(m => Number(m[1]));
  return days.length ? Math.max(...days) : null;
}
function HuntBriefing({
  hunt,
  show,
  navigate
}) {
  const rank = row => (row.status === 'Fail' ? 0 : 10) + (PT_SEV_RANK[row.severity] ?? 9);
  const flagged = [...hunt.hits].sort((a, b) => rank(a) - rank(b));
  const days = huntLookback(hunt.rows);
  const examined = hunt.rows.length;
  const title = {
    detected: briefCheckCount(hunt.hits.length).replace(/ checks?$/, '') + ' of ' + briefCheckCount(examined) + ' found signs of compromise',
    inconclusive: 'Compromise checks were inconclusive',
    clear: 'No signs of compromise found in the checks performed'
  }[hunt.state];
  const summary = {
    detected: 'Each flagged check lists the events behind it. Confirm whether each change was expected before treating it as an incident.',
    inconclusive: 'Some checks could not examine everything, so a missing result here is not a clean result.',
    clear: 'A clean result covers only what each check examined. It is not proof that the tenant is uncompromised.'
  }[hunt.state];
  const tiles = [['Flagged', hunt.hits.length, hunt.hits.length ? hunt.hits.filter(r => r.status === 'Fail').length + ' strong · ' + hunt.hits.filter(r => r.status === 'Warning').length + ' to review' : 'No activity flagged'], ['Clear', hunt.clean, 'Nothing found within scope'], ['Not evaluated', hunt.unavailable, hunt.unavailable ? 'Could not be examined fully' : 'Every check ran'], ['Lookback', days ? days + ' days' : 'Current state', days ? 'Audit log window; mailbox and risk checks read current state' : 'Checks read current settings']];
  return /*#__PURE__*/React.createElement("section", {
    className: "brief-home hunt-home"
  }, /*#__PURE__*/React.createElement("div", {
    className: 'card brief-lead hunt-hero ' + hunt.state
  }, /*#__PURE__*/React.createElement("div", {
    className: "brief-story"
  }, /*#__PURE__*/React.createElement("p", {
    className: "eyebrow"
  }, "Compromise assessment"), /*#__PURE__*/React.createElement("h1", null, title), /*#__PURE__*/React.createElement("p", null, summary), hunt.partial && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, "Some compromise collectors could not complete."), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn primary",
    onClick: () => show('hunt')
  }, "Review all indicators ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward"
  }))))), /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement("div", {
    className: "brief-heading"
  }, /*#__PURE__*/React.createElement("h2", null, "Results")), /*#__PURE__*/React.createElement("div", {
    className: "brief-strip"
  }, tiles.map(([label, value, note]) => /*#__PURE__*/React.createElement("button", {
    key: label,
    onClick: () => show('hunt')
  }, /*#__PURE__*/React.createElement("span", null, label), /*#__PURE__*/React.createElement("strong", null, value), /*#__PURE__*/React.createElement("small", null, note))))), flagged.length > 0 && /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement("div", {
    className: "brief-heading"
  }, /*#__PURE__*/React.createElement("h2", null, "Most serious first")), /*#__PURE__*/React.createElement("ol", {
    className: "hunt-list"
  }, flagged.slice(0, 5).map(row => {
    const {
      total
    } = ReportBriefing.events(row);
    return /*#__PURE__*/React.createElement("li", {
      key: row.instanceId
    }, /*#__PURE__*/React.createElement("button", {
      onClick: () => show('hunt')
    }, /*#__PURE__*/React.createElement("span", {
      className: 'hunt-badge ' + row.status.toLowerCase()
    }, row.status === 'Fail' ? 'Strong signal' : 'Review'), /*#__PURE__*/React.createElement("strong", null, row.setting), /*#__PURE__*/React.createElement("small", null, [row.severity && row.severity[0].toUpperCase() + row.severity.slice(1) + ' severity', total !== null && total + (total === 1 ? ' event' : ' events')].filter(Boolean).join(' · '))));
  })), flagged.length > 5 && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => show('hunt')
  }, flagged.length - 5, " more flagged ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward"
  }))), /*#__PURE__*/React.createElement("p", {
    className: "hunt-note"
  }, "This run collected compromise indicators only, so there are no configuration scores. Run the full assessment for posture and compliance results."), /*#__PURE__*/React.createElement("div", {
    className: "flex brief-links"
  }, /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('assessment', {
      tab: 'collection'
    })
  }, "What was collected")));
}

// Executive priorities use the same open observations and lane as Actions.
// Keep work groups (one base check per domain) independent of this roll-up.
const BriefPriorities = (() => {
  const areas = {
    admin: ['Administrator access', 'Protect administrator access', 'A compromised administrator can change tenant settings and grant access to other accounts.'],
    signin: ['Sign-in protection', 'Strengthen sign-in protection', 'Gaps in sign-in policies can let an attacker use a stolen password to access Microsoft 365.'],
    apps: ['Application permissions and consent', 'Review application access', 'Apps can retain access to Microsoft 365 data or directory settings independently of a user session.'],
    email: ['Email security', 'Review email protections', 'Weak mail controls can expose users to impersonation and phishing.'],
    external: ['External access', 'Review external access', 'Guest and sharing settings determine who outside the organization can reach its data.'],
    audit: ['Audit and investigation', 'Check audit coverage', 'Gaps in audit records can make suspicious changes harder to investigate.']
  };
  // Supplement the shared posture families with specific cross-workload checks.
  // Avoid classifying unrelated checks from the same workload by keyword.
  const additional = new Map([['ENTRA-PERUSER-001', 'signin'], ['SPO-AUTH-001', 'signin'], ['POWERBI-AUTH-002', 'apps'], ['POWERBI-AUTH-003', 'apps'], ['ENTRA-ADMINROLE-SEPARATION-001', 'admin'], ['ENTRA-SOD-001', 'admin'], ['ENTRA-SSPR-002', 'admin'], ['CA-SIGNIN-FREQ-001', 'admin'], ['FORMS-CONFIG-001', 'external'], ['FORMS-CONFIG-002', 'external'], ['SPO-CUIACCESS-001', 'external']]);
  const areaIds = Object.keys(areas);
  // Foreign and internal apps with permissions that can grant administrator access.
  const tierZeroApps = new Set(['ENTRA-ENTAPP-003', 'ENTRA-ENTAPP-010']);
  const severity = row => Object.hasOwn(PT_SEV_RANK, row.severity) ? PT_SEV_RANK[row.severity] : 9;
  const status = row => ['Fail', 'Warning', 'Review'].indexOf(row.status);
  const compare = (a = '', b = '') => a === b ? 0 : a < b ? -1 : 1;
  const base = row => ptBaseId(row.checkId) || row.setting || row.instanceId;
  const byRisk = (a, b) => severity(a) - severity(b) || status(a) - status(b) || Number(b.criticalExposure === true) - Number(a.criticalExposure === true) || compare(a.checkId, b.checkId) || compare(a.setting, b.setting) || compare(a.instanceId, b.instanceId);
  function describe(key, rows) {
    rows.sort(byRisk);
    const first = rows[0];
    const peak = rows.filter(row => severity(row) === severity(first));
    const measured = peak.filter(row => row.status !== 'Review');
    const distinct = new Set(measured.map(base)).size;
    const flagged = measured.find(row => row.criticalExposure === true);
    const tierZero = measured.some(row => tierZeroApps.has(base(row)));
    const area = areas[key];
    const grouped = !!area && rows.length > 1;
    const label = grouped ? area[0] : first.setting || first.checkId;
    const counts = ['Fail', 'Warning', 'Review'].map(s => rows.filter(r => r.status === s).length);
    const breakdown = counts.map((n, i) => n && n + ' ' + ['failure', 'warning', 'manual review'][i] + (n === 1 ? '' : 's')).filter(Boolean).join(' · ');
    const has = code => rows.some(row => base(row) === code && row.status === 'Fail');
    let guidance = 'Start with “' + (first.setting || first.checkId) + '” and review the related checks.';
    if (has('ENTRA-ADMIN-004') && has('CA-MFA-ADMIN-001')) {
      guidance = 'Review which administrators have strong MFA methods and require MFA for every administrator role.';
      if (has('CA-PHISHRES-001')) guidance += ' Use phishing-resistant methods for privileged sign-ins.';
    } else if (has('CA-PHISHRES-001')) {
      guidance = 'Start with phishing-resistant MFA for administrator sign-ins. Review the other privileged access checks next.';
    }
    if (tierZero) guidance = 'Review each app with Tier 0 permissions. Confirm its owner and remove grants it no longer needs.';
    if (has('CA-LEGACYAUTH-001') && has('CA-MFA-ALL-001')) {
      guidance = 'Block legacy authentication and check that MFA policies cover all users.';
    }
    return {
      key,
      label,
      guidance,
      rows,
      ids: rows.map(r => r.instanceId),
      breakdown,
      distinct,
      flagged,
      grouped,
      headline: grouped ? area[1] : label,
      impact: area?.[2],
      level: first.severity || 'unrated',
      rank: [severity(first), Number(!distinct), Number(!flagged), -distinct, Number(!tierZero), status(first)]
    };
  }

  // A repeated observation never increases breadth. The stable key resolves
  // identical risk signals independently of collector and CSV ordering.
  function difference(a, b) {
    return a.rank.findIndex((value, i) => value !== b.rank[i]);
  }
  function rank(rows) {
    const buckets = new Map();
    for (const row of rows) {
      const id = base(row);
      const key = additional.get(id) || areaIds.find(area => ptTileHasCheck(area, id)) || JSON.stringify([row.domain, id]);
      if (!buckets.has(key)) buckets.set(key, []);
      buckets.get(key).push(row);
    }
    return [...buckets].map(([key, list]) => describe(key, list)).sort((a, b) => {
      const index = difference(a, b);
      return index < 0 ? compare(a.key, b.key) : a.rank[index] - b.rank[index];
    });
  }
  function reason(group, next) {
    if (group.pinned) return (group.email === 'major' ? 'A missing or permissive SPF record, or a DMARC record that is missing or at p=none, lets others send mail as your domain.' : 'These gaps do not allow direct spoofing, and each fix is usually a quick DNS change.') + ' Email DNS gaps are placed ' + ['first', 'second', 'third'][group.slot] + ' for their return on little effort, never above the most severe group. They include checks from every roadmap lane.';
    if (!next) return group.distinct ? 'The highest severity comes from ' + briefCheckCount(group.distinct) + ' with a failure or warning.' : 'The highest severity comes from a check awaiting manual review.';
    const index = difference(group, next);
    if (index === 0) return 'The highest severity here is ' + group.level + ', compared with ' + next.level + ' for the next priority.';
    if (index === 1) return 'A failure or warning ranks ahead of a manual review at the same severity.';
    if (index === 2) return '“' + (group.flagged.setting || group.flagged.checkId) + '” is on the critical exposure list. That gives this group precedence over “' + next.label + '” at the same severity.';
    if (index === 3) return group.distinct + ' distinct checks at this severity failed or raised warnings, compared with ' + next.distinct + ' for “' + next.label + '”. Each check counts once, and manual reviews are excluded.';
    if (index === 4) return 'This group ranks above “' + next.label + '” because Tier 0 app permissions can provide a path to Global Administrator.';
    if (index === 5) return 'A failure takes precedence over a warning when the other risk factors match.';
    return 'The risk signals are tied. A stable group ID sets the display order.';
  }
  // Email DNS gaps are one grouped priority from every lane: they are usually
  // quick DNS changes with a good return. Placement rule (agreed Dec 2026):
  // never above the most severe group; second when a sending domain can be
  // spoofed (SPF or DMARC open) or several checks are open; otherwise third.
  const emailDns = {
    key: 'email-dns',
    match: id => /^DNS-/i.test(id),
    // SPF-001 fails only when a record is missing; SPF-002 fails on +all, ?all,
    // no all, duplicate records or too many lookups. DMARC fails when missing or
    // at p=none; its Warning means some domains are at quarantine, which enforces.
    spoofing: row => row.status === 'Fail' && ['DNS-SPF-001', 'DNS-SPF-002', 'DNS-DMARC-001'].includes(base(row)),
    // Few tenants publish MTA-STS, so it never counts toward several open checks.
    counted: row => base(row) !== 'DNS-MTASTS-001',
    several: 2,
    slots: {
      major: 1,
      minor: 2
    },
    label: 'Email authentication',
    headline: 'Fix email authentication records',
    impact: 'Missing or weak SPF, DKIM and DMARC records let others send mail as your domains and hurt delivery.',
    guidance: 'Most fixes are DNS records for your mail domains. Move DMARC to enforcement in stages: p=none with reporting, then quarantine, then reject.'
  };
  function email(rows) {
    if (!rows.length) return null;
    const group = describe(emailDns.key, [...rows]);
    const major = rows.some(emailDns.spoofing) || new Set(rows.filter(emailDns.counted).map(base)).size >= emailDns.several;
    return {
      ...group,
      label: emailDns.label,
      headline: emailDns.headline,
      impact: emailDns.impact,
      guidance: emailDns.guidance,
      grouped: true,
      email: major ? 'major' : 'minor',
      showCurrent: true
    };
  }
  // Insert the email group into ranked groups. It keeps its natural place
  // when that is at or above the rule's slot, and is first only on merit.
  function place(groups, group) {
    if (!group) return groups;
    const natural = groups.findIndex(other => {
      const index = difference(group, other);
      return index < 0 ? compare(group.key, other.key) < 0 : group.rank[index] < other.rank[index];
    });
    const rule = Math.min(groups.length, emailDns.slots[group.email]);
    const slot = natural >= 0 && natural <= rule ? natural : rule;
    const placed = {
      ...group,
      pinned: slot !== natural && slot > 0,
      slot
    };
    return [...groups.slice(0, slot), placed, ...groups.slice(slot)];
  }
  return {
    rank,
    reason,
    email,
    place,
    isEmail: emailDns.match
  };
})();
function BriefChecks({
  rows,
  openFinding,
  showDomain = false,
  showCurrent = false
}) {
  const batch = 25;
  const [limit, setLimit] = useState(batch);
  const list = useRef(null);
  const more = Math.min(batch, rows.length - limit);
  useLayoutEffect(() => {
    if (limit > batch) list.current.children[limit - batch]?.focus();
  }, [limit]);
  const inspect = row => openFinding(row.instanceId, 'finding', rows.map(item => item.instanceId));
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "brief-evidence",
    ref: list
  }, rows.slice(0, limit).map(row => /*#__PURE__*/React.createElement("button", {
    key: row.instanceId,
    onClick: () => inspect(row)
  }, /*#__PURE__*/React.createElement("span", {
    className: 'brief-' + row.status
  }, row.status), /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("span", {
    className: "sr"
  }, "View finding for "), row.setting || row.checkId, row.criticalExposure === true && /*#__PURE__*/React.createElement("small", null, "Critical exposure"), showCurrent && row.current && /*#__PURE__*/React.createElement("small", null, row.current)), showDomain ? /*#__PURE__*/React.createElement("span", null, row.domain || row.section) : /*#__PURE__*/React.createElement("span", {
    className: "brief-level"
  }, row.severity || 'Unrated'), /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward",
    size: 14
  })))), more > 0 && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => setLimit(limit + batch)
  }, "Show ", more, " more ", more === 1 ? 'check' : 'checks', " ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "down",
    size: 15
  })));
}
function BriefPriority({
  id,
  group,
  next,
  index,
  openFinding
}) {
  const {
    rows,
    label,
    level
  } = group;
  return /*#__PURE__*/React.createElement("article", {
    className: "brief-risk"
  }, /*#__PURE__*/React.createElement("details", {
    id: id
  }, /*#__PURE__*/React.createElement("summary", {
    className: "brief-priority"
  }, /*#__PURE__*/React.createElement("b", {
    className: "brief-rank"
  }, String(index + 1).padStart(2, '0')), /*#__PURE__*/React.createElement("span", {
    className: "brief-name"
  }, /*#__PURE__*/React.createElement("strong", null, label), /*#__PURE__*/React.createElement("small", null, /*#__PURE__*/React.createElement("b", {
    "data-severity": level
  }, level), " · ", group.breakdown)), group.impact && /*#__PURE__*/React.createElement("span", {
    className: "brief-impact"
  }, group.impact), /*#__PURE__*/React.createElement("span", {
    className: "brief-expand"
  }, briefCheckCount(rows.length), " ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "down"
  }))), /*#__PURE__*/React.createElement("div", {
    className: "brief-reason"
  }, /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("strong", null, "Why this priority?"), " ", BriefPriorities.reason(group, next), !group.distinct && next && ' The highest severity requires verification.'), group.grouped && /*#__PURE__*/React.createElement("p", null, group.guidance), /*#__PURE__*/React.createElement(BriefChecks, {
    rows,
    openFinding,
    showCurrent: !!group.showCurrent
  }))));
}
function BriefCritical({
  rows,
  priorities,
  lane,
  openFinding
}) {
  const [expanded, setExpanded] = useState(false);
  const included = priorities.flatMap(group => group.rows).filter(row => row.severity === 'critical').length;
  const count = rows.length === 1 ? '1 critical check' : rows.length + ' critical checks';
  return /*#__PURE__*/React.createElement("div", {
    className: "brief-critical"
  }, /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    "aria-expanded": expanded,
    "aria-controls": "brief-critical-list",
    onClick: () => setExpanded(!expanded)
  }, expanded ? 'Hide' : rows.length === 1 ? 'Show' : 'Show all', " ", count, " in the ", briefLanes[lane], " lane", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "down",
    size: 16
  })), included < rows.length && /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, included, " in the priorities above · ", rows.length - included, " more")), /*#__PURE__*/React.createElement("div", {
    id: "brief-critical-list",
    hidden: !expanded
  }, expanded && /*#__PURE__*/React.createElement(BriefChecks, {
    rows,
    openFinding,
    showDomain: true
  })));
}

// Counts and destinations use the same instances. Scope and work choices never
// remove a measured failure from the observed or readiness denominators.
const ReportBriefing = (() => {
  const ranked = rows => [...rows].sort((a, b) => (PT_SEV_RANK[a.severity] ?? 9) - (PT_SEV_RANK[b.severity] ?? 9) || ['Fail', 'Warning', 'Review'].indexOf(a.status) - ['Fail', 'Warning', 'Review'].indexOf(b.status));
  function groups(rows) {
    const byCheck = new Map();
    for (const row of ranked(rows)) {
      const key = JSON.stringify([row.domain, ptBaseId(row.checkId) || row.setting]);
      if (!byCheck.has(key)) byCheck.set(key, {
        label: row.setting || row.checkId,
        ids: []
      });
      byCheck.get(key).ids.push(row.instanceId);
    }
    return [...byCheck.values()];
  }
  function headlines(data) {
    const defs = data.frameworks || [];
    const valid = new Set(defs.map(def => def.id));
    const ids = [...new Set([].concat(data.headlineFrameworks || []).filter(id => valid.has(id)))];
    if (!ids.length && defs.length) ids.push(['cis-m365-v7', 'cis-m365-v6'].find(id => valid.has(id)) || defs[0].id);
    return [...ids, ...defs.map(def => def.id).filter(id => !ids.includes(id))];
  }
  function hunt(model) {
    const rows = model.indicators;
    const hits = rows.filter(r => ['Fail', 'Warning'].includes(r.status));
    const clean = rows.filter(r => r.status === 'Pass').length;
    const unavailable = rows.length - hits.length - clean;
    const collectors = model.collection.collectors.filter(c => c.Section === 'Compromise');
    const partial = collectors.some(c => c.Status !== 'Complete' || c.Error);
    const state = hits.length ? 'detected' : !rows.length && !collectors.length ? 'absent' : !rows.length || unavailable || partial ? 'inconclusive' : 'clear';
    return {
      state,
      hits,
      clean,
      unavailable,
      rows,
      partial
    };
  }
  function project(model) {
    const rows = model.findings;
    const visible = model.open.filter(r => !r.hidden);
    const lane = ['now', 'soon', 'later'].find(l => visible.some(r => r.effectiveLane === l));
    const selected = ranked(visible.filter(r => r.effectiveLane === lane));
    const rankedGroups = BriefPriorities.rank(selected);
    // Email DNS gaps form one group drawn from every lane (see BriefPriorities).
    const isEmail = r => BriefPriorities.isEmail(r.checkId);
    const order = BriefPriorities.place(BriefPriorities.rank(selected.filter(r => !isEmail(r))), BriefPriorities.email(ranked(visible.filter(isEmail))));
    const priorities = order.slice(0, 3);
    // Explain each place against the next ranked group, skipping a placed email group.
    const after = order.map((group, i) => order.slice(i + 1).find(next => !next.pinned));
    return {
      lane,
      selected,
      hidden: model.open.length - visible.length,
      priorities,
      after,
      hunt: hunt(model),
      critical: rankedGroups.flatMap(group => group.rows.filter(row => row.severity === 'critical')),
      observed: rows.filter(r => ['Fail', 'Warning', 'Pass'].includes(r.status)),
      readiness: rows.filter(r => ['Fail', 'Warning', 'Pass', 'Review'].includes(r.status)),
      unassessed: rows.filter(r => ['Unknown', 'Skipped', 'NotLicensed', 'NotApplicable'].includes(r.status)),
      quick: ranked(model.open.filter(r => r.status === 'Fail' && ['small', 'low'].includes(r.effort))),
      licensed: model.byStatus('NotLicensed'),
      manual: model.open.filter(r => r.status === 'Review'),
      exposure: rows.filter(r => r.criticalExposure === true),
      frameworks: headlines(model.data)
    };
  }
  function events(row) {
    let evidence = row.evidence?.raw;
    for (let i = 0; i < 2 && typeof evidence === 'string'; i++) {
      try {
        evidence = JSON.parse(evidence);
      } catch {
        evidence = null;
      }
    }
    const samples = Array.isArray(evidence?.events) ? evidence.events : [];
    const total = Number.isFinite(evidence?.total) ? evidence.total : null;
    return {
      samples,
      total
    };
  }
  // The original renderer stored the "soon" column under its display label.
  const laneVisible = (overrides, id) => !overrides?.hiddenElements?.includes('roadmap-lane-' + (id === 'soon' ? 'next' : id));
  return {
    project,
    groups,
    hunt,
    events,
    laneVisible
  };
})();
const briefCheckCount = n => n + (n === 1 ? ' check' : ' checks');
const briefPercent = ratio => ratio.denominator ? ratio.percent + '%' : 'Unavailable';
const briefLanes = {
  now: 'Now',
  soon: 'Next',
  later: 'Later'
};
function focusBriefSection(section, target, block = 'start') {
  target.focus({
    preventScroll: true
  });
  section.scrollIntoView({
    block,
    behavior: window.matchMedia('(prefers-reduced-motion: reduce)').matches ? 'instant' : 'smooth'
  });
}
function BriefWork({
  selected,
  lane,
  openFinding
}) {
  const chart = useRef(null);
  const list = useRef(null);
  const [filter, setFilter] = useState(null);
  const scope = briefLanes[lane] + ' lane';
  const totalLabel = selected.length === 1 ? 'Open check' : 'Total checks';
  const parts = [['Fail', 'Failed checks'], ['Warning', 'Warnings'], ['Review', 'Manual reviews']].map(([status, label]) => ({
    status,
    label,
    rows: selected.filter(row => row.status === status)
  }));
  const active = filter === 'all' ? {
    label: 'All open checks',
    rows: selected
  } : parts.find(part => part.status === filter && part.rows.length);
  function expand(status) {
    // Lay out the new rows before scrolling, even when switching to a shorter list.
    ReactDOM.flushSync(() => setFilter(status));
    focusBriefSection(list.current, list.current.querySelector('h2'));
  }
  function collapse() {
    const trigger = chart.current.querySelector('[aria-expanded="true"]');
    ReactDOM.flushSync(() => setFilter(null));
    focusBriefSection(chart.current, trigger, 'center');
  }
  const control = status => ({
    'aria-controls': 'brief-work-list',
    'aria-expanded': !!active && filter === status,
    onClick: () => expand(status)
  });
  let offset = 0;
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("section", {
    className: "brief-counts",
    ref: chart,
    "aria-labelledby": "brief-work-title"
  }, /*#__PURE__*/React.createElement("h2", {
    className: "eyebrow",
    id: "brief-work-title"
  }, scope, " · All priorities"), /*#__PURE__*/React.createElement("div", {
    className: "brief-chart"
  }, /*#__PURE__*/React.createElement("button", {
    className: "brief-ring",
    "aria-describedby": "brief-work-title",
    ...control('all'),
    title: 'View all open checks in the ' + scope
  }, /*#__PURE__*/React.createElement("strong", null, selected.length), ' ', /*#__PURE__*/React.createElement("span", null, totalLabel)), /*#__PURE__*/React.createElement("svg", {
    viewBox: "0 0 100 100",
    "aria-hidden": "true"
  }, parts.map(({
    status,
    label,
    rows
  }) => {
    if (!rows.length) return null;
    const start = offset;
    const share = 100 * rows.length / selected.length;
    offset += share;
    const arc = share === 100 ? share : share - Math.min(.8, share / 4);
    return /*#__PURE__*/React.createElement("circle", {
      key: status,
      className: 'brief-' + status,
      cx: "50",
      cy: "50",
      r: "44",
      pathLength: "100",
      fill: "none",
      stroke: "currentColor",
      strokeWidth: "8",
      strokeDasharray: arc + ' 100',
      strokeDashoffset: -start,
      onClick: () => expand(status)
    }, /*#__PURE__*/React.createElement("title", null, label, " (", rows.length, ")"));
  }))), /*#__PURE__*/React.createElement("div", {
    className: "brief-legend"
  }, parts.map(({
    status,
    label,
    rows
  }) => /*#__PURE__*/React.createElement("button", {
    key: status,
    disabled: !rows.length,
    ...control(status)
  }, /*#__PURE__*/React.createElement("span", {
    className: 'brief-dot brief-' + status
  }), label, /*#__PURE__*/React.createElement("strong", null, rows.length), /*#__PURE__*/React.createElement(ShellIcon, {
    name: "down",
    size: 15
  }))))), /*#__PURE__*/React.createElement("div", {
    className: "brief-work-list",
    id: "brief-work-list",
    ref: list,
    hidden: !active
  }, active && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "brief-heading"
  }, /*#__PURE__*/React.createElement("h2", {
    tabIndex: "-1"
  }, active.label, " (", active.rows.length, ") ", /*#__PURE__*/React.createElement("span", null, "· ", scope)), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: collapse
  }, "Back to chart ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "down",
    size: 16
  }))), /*#__PURE__*/React.createElement(BriefChecks, {
    key: filter,
    rows: active.rows,
    openFinding: openFinding
  }))));
}
function Briefing({
  model,
  route,
  navigate,
  openFinding,
  overrides
}) {
  const showCard = key => !overrides.hiddenElements.includes(key);
  const stats = useMemo(() => ReportBriefing.project(model), [model]);
  const {
    lane,
    selected,
    hidden,
    priorities,
    exposure,
    hunt
  } = stats;
  const {
    collection,
    totals
  } = model;
  const panel = route.brief || {
    scoring: 'scores',
    posture: 'scores',
    overview: 'areas',
    'critical-exposure': 'critical',
    'compromise-indicators': 'hunt'
  }[route.anchor];
  const show = brief => navigate('briefing', {
    brief
  });
  const inspect = (title, rows) => navigate('explore', {
    title,
    ids: rows.map(r => r.instanceId)
  });
  if (panel === 'hunt') return /*#__PURE__*/React.createElement(Investigation, {
    hunt,
    openFinding,
    navigate
  });
  if (!model.totals.total && hunt.state !== 'absent' && !panel) return /*#__PURE__*/React.createElement(HuntBriefing, {
    hunt,
    show,
    navigate
  });
  if (panel === 'scores') return /*#__PURE__*/React.createElement(BriefScores, {
    model,
    stats,
    inspect,
    navigate,
    route,
    showCard
  });
  if (panel === 'areas') return /*#__PURE__*/React.createElement(BriefAreas, {
    model,
    inspect,
    showCard
  });
  if (panel === 'critical') return /*#__PURE__*/React.createElement("section", {
    id: "critical-exposure",
    className: "brief-detail"
  }, /*#__PURE__*/React.createElement("h1", null, "Critical exposure checks"), /*#__PURE__*/React.createElement("p", null, "This curated set includes passing and unassessed checks at every severity."), /*#__PURE__*/React.createElement(ResultIndex, {
    rows: exposure,
    route,
    navigate,
    openFinding
  }));
  const lead = priorities[0];
  const first = lead && model.get(lead.ids[0]);
  const reviewLabel = !lead ? 'Review collection' : lead.ids.length === 1 ? 'Review this finding' : 'Review ' + lead.ids.length + ' ' + (lead.grouped ? lead.label.toLowerCase() : 'related') + ' checks';
  const incomplete = collection.state !== 'Complete';
  const priorityId = lead && showCard('briefing-actions') ? 'brief-first-priority' : undefined;
  function review() {
    if (!lead) return navigate('assessment', {
      tab: 'collection'
    });
    // A customized report can hide First priorities while keeping the recommendation.
    if (!priorityId) return openFinding(lead.ids[0], 'finding', lead.ids);
    const priority = document.getElementById(priorityId);
    priority.open = true;
    focusBriefSection(priority, priority.querySelector('summary'));
  }
  const huntLabels = {
    detected: 'Signs of compromise found',
    inconclusive: 'Compromise checks inconclusive',
    clear: 'No indicators found within the checks performed'
  };
  const verb = {
    Fail: 'Fix',
    Warning: 'Evaluate',
    Review: 'Verify'
  };
  return /*#__PURE__*/React.createElement("section", {
    className: "brief-home"
  }, hunt.state !== 'absent' && (hunt.state !== 'clear' || showCard('briefing-indicators')) && /*#__PURE__*/React.createElement("div", {
    className: 'brief-notice ' + hunt.state
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("strong", null, huntLabels[hunt.state]), showCard('briefing-indicators') && hunt.hits.length > 0 && /*#__PURE__*/React.createElement("p", null, briefCheckCount(hunt.hits.length), " flagged activity. Investigate separately from configuration work.")), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => show('hunt')
  }, "Review indicators ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward"
  }))), !showCard('briefing-verdict') && /*#__PURE__*/React.createElement("h1", null, "Executive briefing"), showCard('briefing-verdict') && /*#__PURE__*/React.createElement("div", {
    className: "card brief-lead"
  }, /*#__PURE__*/React.createElement("div", {
    className: "brief-story"
  }, lead ? /*#__PURE__*/React.createElement("div", {
    className: "brief-scope"
  }, /*#__PURE__*/React.createElement("span", {
    className: "eyebrow"
  }, "Top priority"), /*#__PURE__*/React.createElement("span", null, lead.key === 'email-dns' ? briefCheckCount(lead.ids.length) + ' across all lanes' : (selected.length === 1 ? 'Only open check' : lead.ids.length + ' of ' + selected.length + ' open checks') + ' in the ' + briefLanes[lane] + ' lane')) : /*#__PURE__*/React.createElement("p", {
    className: "eyebrow"
  }, "Executive briefing"), /*#__PURE__*/React.createElement("h1", null, lead ? lead.headline : !totals.total ? 'No configuration checks recorded' : hidden ? 'All open work is hidden' : incomplete ? 'Review assessment coverage' : 'No configuration actions open'), lead?.grouped ? /*#__PURE__*/React.createElement("p", null, lead.guidance) : first ? /*#__PURE__*/React.createElement("p", null, verb[first.status], " · ", first.severity || 'Unrated', " severity · ", first.domain || first.section, ".", ' ', first.remediation && first.remediation.length <= 170 ? first.remediation : 'Review the observations and recommended settings.') : /*#__PURE__*/React.createElement("p", null, totals.scored ? totals.counts.Pass + ' of ' + totals.scored + ' scored checks passed.' : 'No observed pass rate is available.', ' ', collection.scope), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn primary",
    "aria-controls": priorityId,
    onClick: review
  }, reviewLabel, " ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: priorityId ? 'down' : 'forward'
  })), totals.total > 0 && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('actions')
  }, "Open roadmap"))), lane && /*#__PURE__*/React.createElement(BriefWork, {
    key: lane,
    selected,
    lane,
    openFinding
  })), hidden > 0 && /*#__PURE__*/React.createElement("p", null, briefCheckCount(hidden), " hidden from priorities. Scores include all observations."), priorityId && /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement("div", {
    className: "brief-heading"
  }, /*#__PURE__*/React.createElement("h2", null, "First priorities"), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('actions', {
      lane
    })
  }, "View ", briefLanes[lane], " list (", selected.length, ") ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward"
  }))), /*#__PURE__*/React.createElement("div", {
    className: "brief-priorities"
  }, priorities.map((group, i) => /*#__PURE__*/React.createElement(BriefPriority, {
    key: group.key,
    group: group,
    id: i === 0 ? priorityId : undefined,
    next: stats.after[i],
    index: i,
    openFinding: openFinding
  })), stats.critical.length > 0 && /*#__PURE__*/React.createElement(BriefCritical, {
    key: lane,
    rows: stats.critical,
    priorities,
    lane,
    openFinding
  }))), showCard('briefing-stats') && /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement("div", {
    className: "brief-heading"
  }, /*#__PURE__*/React.createElement("h2", null, "Assessment results"), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => show('scores')
  }, "Scope and scores ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward"
  }))), /*#__PURE__*/React.createElement("div", {
    className: "brief-strip"
  }, /*#__PURE__*/React.createElement("button", {
    onClick: () => inspect('All assessment results', model.findings)
  }, /*#__PURE__*/React.createElement("span", null, "All results"), /*#__PURE__*/React.createElement("strong", null, totals.total), /*#__PURE__*/React.createElement("small", null, "Configuration checks")), /*#__PURE__*/React.createElement("button", {
    onClick: () => inspect('Observed pass rate', stats.observed)
  }, /*#__PURE__*/React.createElement("span", null, "Observed pass rate"), /*#__PURE__*/React.createElement("strong", null, briefPercent(totals.observed)), /*#__PURE__*/React.createElement("small", null, totals.scored ? totals.counts.Pass + ' of ' + totals.scored + ' scored checks passed' : 'No scored checks')), /*#__PURE__*/React.createElement("button", {
    onClick: () => inspect('Compliance Readiness', stats.readiness)
  }, /*#__PURE__*/React.createElement("span", null, "Compliance readiness"), /*#__PURE__*/React.createElement("strong", null, briefPercent(totals.readiness)), /*#__PURE__*/React.createElement("small", null, totals.readiness.denominator ? totals.counts.Pass + ' of ' + totals.readiness.denominator + ' including manual reviews' : 'No eligible checks')), /*#__PURE__*/React.createElement("button", {
    onClick: () => inspect('Unassessed checks', stats.unassessed)
  }, /*#__PURE__*/React.createElement("span", null, "Unassessed"), /*#__PURE__*/React.createElement("strong", null, totals.unassessed), /*#__PURE__*/React.createElement("small", null, "Excluded from both rates")))), /*#__PURE__*/React.createElement("div", {
    className: "flex brief-links"
  }, hunt.state === 'clear' && !showCard('briefing-indicators') && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => show('hunt')
  }, "Review indicators"), !showCard('briefing-stats') && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => show('scores')
  }, "Scope and scores"), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => show('areas')
  }, "Areas and domains"), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => show('critical')
  }, "Critical exposure checks (", exposure.length, ")"), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('changes')
  }, "Changes since baseline")));
}
reportViews.briefing = Briefing;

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

  // Keep the original controls grouped, even if two frameworks use the same ID.
  // Only the visible page and its open drawer need a preview.
  // focus is the framework (and control) a scoped list came from, such as
  // "HIPAA · Fail": its codes lead unless a filter or search says otherwise.
  function controlPreview(model, row, filters = {}, query = '', focus = null) {
    const {
      order
    } = catalog(model);
    const words = query.toLowerCase().split(/\s+/).filter(Boolean);
    let best,
      total = 0;
    // Framework sets from PowerShell can arrive in a different order on replay.
    const position = id => order.get(id) ?? order.size;
    const ids = memberships(row).sort((a, b) => position(a) - position(b) || collator.compare(a, b));
    for (const id of ids) {
      const codes = controls(row, id);
      if (!codes.length) continue;
      total += codes.length;
      const selected = filters.framework?.includes(id) && (!filters.profile?.length || profiles(row, id).some(p => filters.profile.includes(p)));
      // Prefer an exact code, then a partial code, the active filter and a framework name.
      const focused = focus?.framework === id;
      let code = focused && codes.includes(focus.control) ? focus.control : codes[0];
      let rank = selected ? 4 : focused ? 2 : 0;
      if (words.length) {
        if (words.some(w => id.toLowerCase().includes(w))) rank += 1;
        const exact = codes.find(c => words.includes(c.toLowerCase()));
        const found = exact || codes.find(c => words.some(w => c.toLowerCase().includes(w)));
        if (found) {
          code = found;
          rank += exact ? 16 : 8;
        }
      }
      if (!best || rank > best.rank) best = {
        id,
        code,
        rank
      };
    }
    return best && {
      ...best,
      more: total - 1
    };
  }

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
    const priority = unique([...strings(data.headlineFrameworks), ...defs.keys()]);
    const order = new Map(priority.map((id, i) => [id, i]));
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
      mappings,
      order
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
  function explore(navigate, rows, label, framework, control) {
    const focus = framework ? {
      framework,
      ...(control ? {
        control
      } : {})
    } : undefined;
    navigate('explore', {
      ids: rows.map(row => row.instanceId),
      title: label,
      label,
      focus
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
    explore,
    controlPreview
  };
})();
function ComplianceWorkbook({
  data,
  row,
  onWorkbook
}) {
  const file = data.xlsxFileName;
  const {
    privateRun,
    blocked
  } = ReportDelivery.boundary({
    data
  });
  const valid = !privateRun && !blocked && typeof file === 'string' && /^[^<>:"/\\|?*\x00-\x1f]+\.xlsx$/i.test(file);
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
    onClick: () => ReportCompliance.explore(navigate, rows, label, def.id)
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
    onClick: () => ReportCompliance.explore(navigate, rows.filter(row => row.status === status), label + ' · ' + status, def.id)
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
    const browse = status => ReportCompliance.explore(navigate, status ? rows.filter(row => row.status === status) : rows, [scope.def.full || scope.def.id, heading, status].filter(Boolean).join(' · '), scope.def.id, scope.mode === 'controls' ? key : undefined);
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
  add,
  remove,
  navigate
}) {
  const [sort, setSort] = React.useState('rate');
  const [adding, setAdding] = React.useState(false);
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
  const available = [...index.defs].filter(([key]) => !visible.includes(key));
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
  }, "Comparison includes all profiles. Each standard covers a different set of checks. Pass rates do not measure equivalent risk."), !entries.length && /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, "No frameworks in the comparison. Add one to start comparing."), entries.length > 0 && /*#__PURE__*/React.createElement("div", {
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
    onClick: () => ReportCompliance.explore(navigate, index.mappings(id).entries.map(entry => entry.row), label, id)
  }, stats.total, " checks"), /*#__PURE__*/React.createElement("button", {
    className: "cmp-link",
    disabled: !stats.counts.Fail,
    onClick: () => ReportCompliance.explore(navigate, index.mappings(id).entries.filter(entry => entry.row.status === 'Fail').map(entry => entry.row), label + ' · Fail', id)
  }, stats.counts.Fail, " failed"), /*#__PURE__*/React.createElement("button", {
    className: "cmp-link",
    "aria-label": 'Remove ' + label,
    onClick: () => remove(id)
  }, "Remove")))), available.length > 0 && (adding || !entries.length ? /*#__PURE__*/React.createElement("div", {
    className: "card cmp-add",
    role: "group",
    "aria-label": "Add frameworks to the comparison"
  }, /*#__PURE__*/React.createElement("div", {
    className: "cmp-row"
  }, /*#__PURE__*/React.createElement("strong", null, "Add frameworks"), entries.length > 0 && /*#__PURE__*/React.createElement("button", {
    className: "cmp-link",
    onClick: () => setAdding(false)
  }, "Done")), /*#__PURE__*/React.createElement("div", {
    className: "cmp-picker"
  }, available.map(([key, item]) => /*#__PURE__*/React.createElement("button", {
    key: key,
    className: "cmp-link",
    "aria-label": 'Add ' + (item.full || key),
    onClick: () => add(key)
  }, "+ ", item.full || key)))) : /*#__PURE__*/React.createElement("button", {
    className: "btn cmp-add-open",
    onClick: () => setAdding(true)
  }, "+ Add framework")));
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
      onClick: () => ReportCompliance.explore(navigate, rows, 'CMMC · ' + key, 'cmmc')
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
  const compare = mode === 'compare';
  const include = value => visible.includes(value) ? visible : [...visible, value];
  // Opening a framework from the comparison drills into its families.
  const focus = value => update({
    ...resetView,
    id: value,
    visible: include(value)
  });
  // The Framework picker keeps the current tab; only the CMMC handoff is framework-specific.
  const pick = value => update({
    selected: [],
    query: '',
    id: value,
    visible: include(value),
    mode: mode === 'handoff' && value !== 'cmmc' ? 'families' : mode
  });
  // Changing the comparison set never leaves the Compare frameworks tab.
  const setVisible = next => update({
    visible: next,
    ...(next.includes(id) ? {} : {
      ...resetView,
      id: next[0],
      mode: compare ? 'compare' : 'families'
    })
  });
  const add = value => setVisible(include(value));
  const remove = value => setVisible(visible.filter(k => k !== value));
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
    onChange: e => pick(e.target.value),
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
  }), item.full || key))))), !def && !compare ? /*#__PURE__*/React.createElement("p", {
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
    add,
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
    onClick: () => ReportCompliance.explore(navigate, view.rows.filter(row => row.status === 'Fail'), (def.full || id) + ' · Fail', id)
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
    onClick: () => ReportCompliance.explore(navigate, ReportCompliance.related(model, id, code, parents), id + ' · ' + code, id, code)
  }, code)), codes.length > limit && /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => setLimit(limit + 32)
  }, "Show more (", codes.length - limit, " remaining)"));
}
function FindingMappings({
  model,
  row,
  navigate,
  onWorkbook,
  route,
  preferences
}) {
  const {
    defs
  } = ReportCompliance.catalog(model);
  const frameworks = ReportCompliance.memberships(row);
  const preview = route?.view === 'explore' && ReportCompliance.controlPreview(model, row, route.filters || (route.ids ? {} : preferences?.filters), route.query, route.focus);
  if (preview) frameworks.unshift(...frameworks.splice(frameworks.indexOf(preview.id), 1));
  return /*#__PURE__*/React.createElement("section", {
    className: "cmp cmp-mappings",
    "aria-label": "Finding mappings"
  }, /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, frameworks.length ? 'Select a control to see its related checks or a framework to review its scope.' : 'No framework mappings were recorded for this finding.'), frameworks.map(id => {
    const def = defs.get(id);
    const codes = ReportCompliance.controls(row, id);
    const focused = preview?.id === id;
    if (focused) codes.unshift(...codes.splice(codes.indexOf(preview.code), 1));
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
      className: "cmp-about",
      open: focused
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

// Each delivery format has its own data boundary. In particular, the brief does
// not clone report HTML, scripts or user-supplied strings.
const ReportDelivery = (() => {
  function boundary(model) {
    const extra = model.data.reportExtras;
    const sourceMode = extra?.schemaVersion === '1.0' ? extra.run?.includeReportSources : undefined;
    const declared = sourceMode === true;
    const files = Array.isArray(extra?.artifacts) ? extra.artifacts : [];
    const embedded = Array.isArray(extra?.sources) && extra.sources.some(s => s?.rows != null);
    const invalid = !declared && (embedded || files.length > 0 || extra?.run?.includeReportSources === true);
    return {
      privateRun: declared,
      lightweight: !invalid && sourceMode === false,
      blocked: invalid,
      files: declared ? files : []
    };
  }
  function save(name, content, mime = 'text/html;charset=utf-8') {
    const link = document.createElement('a');
    link.href = URL.createObjectURL(new Blob([content], {
      type: mime
    }));
    link.download = name;
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 30000);
  }
  function summary(model) {
    const {
      totals,
      collection
    } = model;
    const ratio = rate => rate.denominator ? rate.percent + '% <small>' + rate.numerator + ' of ' + rate.denominator + '</small>' : 'Unavailable';
    const limited = collection.state !== 'Complete';
    const urgent = model.open.filter(row => row.severity === 'critical').length;
    const hunt = ReportBriefing.hunt(model);
    const indicators = hunt.hits.length;
    // Only counts, computed rates and fixed copy. Never insert tenant or collector text.
    return '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' + '<title>Security assessment summary</title><style>' + '@page{margin:16mm}body{font:16px/1.5 system-ui;margin:auto;max-width:44rem;padding:2rem;color:#18293b}' + 'h1{line-height:1.15}h2{font-size:1.1rem;margin:1.4rem 0 .4rem}p{margin:.5rem 0}strong{font-size:1.5rem}' + 'small{font-size:.9rem;font-weight:400}section{padding:1rem 0;border-block:1px solid #b6c4cc;display:flex;gap:2rem;flex-wrap:wrap}' + '@media print{body{font-size:11pt;padding:0}h1{font-size:20pt}section{break-inside:avoid}}</style></head><body>' + '<small>EXECUTIVE BRIEF</small><h1>Security assessment summary</h1>' + (model.data.reportExtras?.run?.quickScan ? '<p>Quick Scan · Critical and high severity only.</p>' : '') + '<p>' + totals.total + ' configuration observations · ' + totals.unavailable + ' unavailable · ' + totals.counts.NotApplicable + ' outside applicability</p>' + '<section><div>Observed pass rate<br><strong>' + ratio(totals.observed) + '</strong></div><div>Readiness<br><strong>' + ratio(totals.readiness) + '</strong></div></section>' + '<p>Pass rates cover measured checks. Readiness also includes checks requiring manual review.</p>' + '<h2>Open work</h2><p>' + totals.open + ' items after active decisions, including ' + urgent + ' rated critical.</p>' + '<p>Now ' + totals.lanes.now + ' · Next ' + totals.lanes.soon + ' · Later ' + totals.lanes.later + '</p>' + '<h2>Separate investigation</h2><p>' + (hunt.state === 'inconclusive' ? 'Investigation results were inconclusive. Check collection coverage.' : model.indicators.length ? indicators + ' flagged results in ' + model.indicators.length + ' indicator checks. Review collection limits in the full assessment.' : 'No investigation results were provided.') + '</p><h2>Collection coverage</h2><p>' + (limited ? 'Collection was incomplete or could not be confirmed. Review the collection details in the full assessment.' : 'Collection was reported complete for the selected scope.') + '</p><h2>Next review</h2><p>' + (indicators ? 'Review flagged activity with the security team. ' : '') + (limited ? 'Verify missing evidence. ' : '') + (totals.open ? 'Assign the highest-priority open work and verify remediation.' : 'Confirm the scope and review existing decisions.') + '</p><p><small>Point-in-time assessment of the selected scope. This summary does not certify compliance.</small></p></body></html>';
  }
  function copyDocument(doc, {
    overrides = {},
    decisions,
    preferences,
    model
  }, finalized) {
    // Capture a fresh document with no live dialog, rendered table or injected form values.
    if (boundary(model).blocked) throw Error('Unexpected embedded data');
    const copy = doc.documentElement.cloneNode(true);
    const root = copy.querySelector('#root');
    const state = copy.querySelector('script#report-overrides');
    if (!root || !state || !copy.hasAttribute('data-report-candidate')) throw Error('Missing report template');
    root.replaceChildren();
    copy.querySelectorAll('iframe, [data-transient]').forEach(el => el.remove());
    const payload = finalized ? {
      hiddenElements: overrides.hiddenElements || [],
      hiddenFindings: overrides.hiddenFindings || [],
      roadmapOverrides: overrides.roadmapOverrides || {}
    } : {
      ...overrides
    };
    delete payload.preferences;
    if (!finalized && preferences) payload.preferences = preferences;
    payload.copyKind = finalized ? 'finalized' : 'working';
    payload.sourceAssessedAt = model.data.assessedAt || null;
    if (decisions && (decisions.decisions?.length || model.data.assessmentDecisions)) payload.decisions = decisions;
    state.textContent = 'window.REPORT_OVERRIDES = ' + JSON.stringify(payload).replaceAll('<', '\\u003c').replaceAll('>', '\\u003e').replaceAll('&', '\\u0026') + ';';
    if (finalized) {
      for (const name of ['mode', 'density', 'textScale', 'theme']) {
        const value = ReportDelivery.initial[name];
        if (value == null) delete copy.dataset[name];else copy.dataset[name] = value;
      }
    }
    const title = copy.querySelector('title');
    if (title) title.textContent = 'Security assessment';
    return '<!DOCTYPE html>\n' + copy.outerHTML;
  }
  function quote(v) {
    const val = String(v ?? '');
    return '"' + (/^\s*[-=+@]|^[\t\r\n]/.test(val) ? "'" : '') + val.replaceAll('"', '""') + '"';
  }
  function actionCsv(rows, plan) {
    const lines = ['Instance,CheckID,Setting,Status,OriginalLane,EffectiveLane,Domain,Owner,Ticket,Notes,Verification,DecisionState'];
    for (const row of rows) {
      const task = plan[row.instanceId] || {};
      lines.push([row.instanceId, row.checkId, row.setting, row.status, row.lane, ReportExplore.sequence(row), row.domain, task.owner, task.ticket, task.notes, row.recommended || 'Reassess this check and attach the new evidence.', row.decision?.state].map(quote).join(','));
    }
    return '\uFEFF' + lines.join('\r\n');
  }
  function roadmap(model) {
    const preferred = ['cis-m365-v7', 'cis-m365-v6', 'nist-800-53', 'cmmc', 'nist-csf', 'iso-27001'];
    const lines = ['Lane,Setting,CheckID,Severity,Effort,Domain,Section,CurrentValue,RecommendedValue,Remediation,LearnMore,ControlRef'];
    for (const [key, title] of [['now', 'Do Now'], ['soon', 'Do Next'], ['later', 'Later']]) {
      for (const row of model.open) {
        if (row.effectiveLane !== key || row.hidden) continue;
        const fw = preferred.find(k => row.fwMeta?.[k]?.controlId);
        lines.push([title, row.setting, row.checkId, row.severity, row.effort ?? 'medium', row.category, row.section, row.current, row.recommended, row.remediation, row.references?.[0]?.url, fw ? fw + ': ' + row.fwMeta[fw].controlId : ''].map(quote).join(','));
      }
    }
    return lines.join('\r\n');
  }
  async function original(artifact) {
    const {
      kind,
      sha256,
      base64,
      fileName,
      size
    } = artifact;
    const book = kind === 'workbook';
    if (!['workbook', 'bridge'].includes(kind) || !/^[^\\/:*?"<>|\x00-\x1f]+$/.test(fileName) || !(book ? /\.xlsx$/i : /\.json$/i).test(fileName) || artifact.availability !== 'Available') throw Error('Invalid attachment');
    const bytes = Uint8Array.from(atob(base64), ch => ch.charCodeAt(0));
    if (bytes.length !== size || !crypto.subtle) throw Error('Cannot verify original');
    const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', bytes));
    const hex = Array.from(digest, b => b.toString(16).padStart(2, '0')).join('');
    if (hex !== String(sha256).toLowerCase()) throw Error('Attachment mismatch');
    save(fileName, bytes, book ? 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' : 'application/json');
  }
  return {
    boundary,
    save,
    summary,
    copyDocument,
    roadmap,
    actionCsv,
    original,
    initial: {
      theme: {
        dark: 'neon',
        light: 'saas',
        contrast: 'high-contrast'
      }[appearance.defaults.mode] || 'neon',
      mode: appearance.defaults.mode,
      density: appearance.defaults.density
    }
  };
})();
function DeliveryMenu(props) {
  const {
    model,
    route,
    preferences,
    notify,
    overrides,
    decisions
  } = props;
  const [open, setOpen] = useState(false);
  const [error, setError] = useState('');
  const launch = useRef(null);
  const snapshot = useRef();
  const signature = JSON.stringify({
    overrides,
    decisions
  });
  if (snapshot.current === undefined) snapshot.current = signature;
  const {
    files,
    privateRun,
    lightweight,
    blocked
  } = ReportDelivery.boundary(model);
  useEffect(() => {
    function warn(e) {
      if (signature === snapshot.current) return;
      e.preventDefault();
      e.returnValue = '';
    }
    window.addEventListener('beforeunload', warn);
    return () => window.removeEventListener('beforeunload', warn);
  }, [signature]);
  function close() {
    setOpen(false);
    launch.current?.focus();
  }
  function saveCopy(finalized) {
    try {
      const html = ReportDelivery.copyDocument(document, props, finalized);
      ReportDelivery.save(finalized ? 'Assessment-Finalized.html' : 'Assessment-Working.html', html);
      if (!finalized) {
        snapshot.current = signature;
        props.markSaved?.();
      }
      close();
      notify('Download started');
    } catch {
      setError('Unable to assemble a safe copy. The original report is unchanged.');
    }
  }
  const all = () => ReportExplore.select(model, {}, {
    filters: {}
  });
  const scope = () => ReportExplore.select(model, route, preferences);
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("button", {
    className: "btn primary",
    ref: launch,
    onClick: () => {
      setError('');
      setOpen(true);
    }
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward",
    size: 16
  }), " Export"), open && /*#__PURE__*/React.createElement(ReportDialog, {
    name: "Export report",
    close: close
  }, /*#__PURE__*/React.createElement("div", {
    className: "delivery"
  }, /*#__PURE__*/React.createElement("h2", null, "Export report"), privateRun && /*#__PURE__*/React.createElement("strong", {
    className: "shell-warning"
  }, "Full copies retain embedded source records and exports. Keep these files private."), lightweight && /*#__PURE__*/React.createElement("p", null, "Lightweight copies include all findings. Source files and exports stay separate. Keep these files private."), /*#__PURE__*/React.createElement("h3", null, "Continue working"), /*#__PURE__*/React.createElement("p", null, "Working copies include your notes, assignments, decisions and preferences. Finalize keeps decisions, visibility and lane changes. Hidden content remains in the file."), blocked && /*#__PURE__*/React.createElement("p", {
    role: "alert"
  }, "Cannot save copies with unverified private content."), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn primary",
    disabled: blocked,
    onClick: () => saveCopy(false)
  }, "Save working copy"), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: blocked,
    onClick: () => saveCopy(true)
  }, "Finalize")), /*#__PURE__*/React.createElement("h3", null, "Share a summary"), /*#__PURE__*/React.createElement("p", null, "One page of aggregate results and coverage warnings, without source records or account names."), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => ReportDelivery.save('Assessment-Brief.html', ReportDelivery.summary(model))
  }, "Executive brief"), /*#__PURE__*/React.createElement("h3", null, "Download data"), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, route.view === 'explore' && /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => ReportExplore.download(scope())
  }, "Filtered CSV"), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => ReportExplore.download(all())
  }, "All visible findings CSV"), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => ReportDelivery.save('Assessment-Roadmap.csv', ReportDelivery.roadmap(model), 'text/csv;charset=utf-8')
  }, "Roadmap CSV"), files.map(file => /*#__PURE__*/React.createElement("button", {
    key: file.kind,
    className: "btn",
    disabled: file.availability !== 'Available',
    onClick: () => ReportDelivery.original(file).catch(() => setError('Could not verify this original file. Use the assessment folder.'))
  }, "Original ", file.kind, file.availability !== 'Available' && ' unavailable')), !blocked && !privateRun && !files.length && model.data.xlsxFileName && /^[^\\/:*?"<>|\x00-\x1f]+\.xlsx$/i.test(model.data.xlsxFileName) && /*#__PURE__*/React.createElement("a", {
    className: "btn",
    download: model.data.xlsxFileName,
    href: './' + encodeURIComponent(model.data.xlsxFileName)
  }, "Companion workbook")), /*#__PURE__*/React.createElement("p", null, "Mappings, changes, the action plan and individual tables have additional exports in their respective views."), /*#__PURE__*/React.createElement("h3", null, "Technical print"), model.findings.some(r => r.hidden) && /*#__PURE__*/React.createElement("p", null, model.findings.filter(r => r.hidden).length, " hidden findings omitted. Restore them in Actions to include them."), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => printTechnical(props, all(), true)
  }, "Full visible report"), route.view === 'explore' && /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => printTechnical(props, scope())
  }, "Filtered results")), error && /*#__PURE__*/React.createElement("p", {
    role: "alert"
  }, error))));
}
reportViews.exports = DeliveryMenu;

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
      availability: s.state,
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
    later: 'Later',
    done: 'Done',
    none: '—'
  };
  const sequence = row => row.isIndicator ? 'none' : row.status === 'Pass' ? 'done' : row.actionable ? row.effectiveLane : 'none';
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
    const names = new Map((model.data.frameworks || []).map(def => [def.frameworkId || def.id, def.full || def.label]));
    const groups = Object.fromEntries(Object.keys(filterNames).map(k => [k, new Set()]));
    const entries = model.findings.filter(row => !row.hidden).map(row => {
      const meta = Object.entries(row.fwMeta || {});
      const controls = [...new Set(meta.flatMap(([, m]) => list(m?.controlId)))];
      const framework = [...new Set([...list(row.frameworks), ...meta.map(([k]) => k)])];
      const values = {
        status: list(row.status),
        sequence: list(sequence(row)),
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
        sequence: lanes[sequence(row)],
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
      // A list opened from one framework sorts Control # by that framework's codes.
      const focus = sort.key === 'controlId' && route.focus?.framework;
      const value = e => focus ? ReportCompliance.controls(e.row, focus).join(', ') : e.cells[sort.key] ?? '';
      results.sort((a, b) => (sort.dir === 'desc' ? -1 : 1) * collate.compare(value(a), value(b)));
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
    sequence,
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

// A match in a hidden column or source field should be explainable on the
// current page. Keep the full record in the drawer and limit only its preview.
function ExploreMatchContext({
  entry,
  fields,
  query
}) {
  const {
    row,
    cells,
    values
  } = entry;
  const visible = [row.checkId, ...fields.map(key => cells[key])].join(' ').toLowerCase();
  const missing = query.toLowerCase().split(/\s+/).find(word => word && !visible.includes(word));
  if (!missing) return null;
  const candidates = [['Category', row.category], ['Section', row.section], ['Observed', row.current], ['Recommended', row.recommended], ['Guidance', row.remediation], ['Source', row.sourceRef?.fileName], ['Source', row.evidence?.evidenceSource], ...Object.entries(cells).map(([k, v]) => [ReportExplore.labels[k], v]), ...Object.entries(values).map(([k, v]) => [ReportExplore.filterNames[k], v.join(' ')])];
  for (const [label, value] of candidates) {
    const text = String(value ?? '');
    const at = text.toLowerCase().indexOf(missing);
    if (at < 0) continue;
    const from = Math.max(0, at - 24),
      to = at + missing.length + 48;
    return /*#__PURE__*/React.createElement("small", {
      className: "ex-context"
    }, label, " · ", from > 0 && '…', /*#__PURE__*/React.createElement(ExploreMatch, {
      value: text.slice(from, to),
      query: query
    }), to < text.length && '…');
  }
  return null;
}
function ExploreControl({
  model,
  row,
  filters,
  query,
  focus,
  open
}) {
  const preview = ReportCompliance.controlPreview(model, row, filters, query, focus);
  if (!preview) return '—';
  const {
    id,
    code,
    more
  } = preview;
  const full = ReportCompliance.catalog(model).defs.get(id)?.full || id;
  const label = full.length <= 16 ? full : id.toUpperCase().replace('-', ' ');
  const title = full + ' · ' + code + (more ? ' · +' + more + ' more' : '');
  return /*#__PURE__*/React.createElement("button", {
    className: "shell-link ex-control",
    title: title,
    "aria-description": 'View mappings for ' + row.checkId + ' · ' + full,
    onClick: () => open(row, 'mappings')
  }, /*#__PURE__*/React.createElement("span", null, label), /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement(ExploreMatch, {
    value: code,
    query: query
  })), more > 0 && /*#__PURE__*/React.createElement("span", null, "+", more, " more"));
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
  const rows = useMemo(() => ReportExplore.select(model, route, p), [model, route.ids, route.focus, query, filters, p]);
  const size = route.pageSize || 25;
  const pages = Math.max(1, Math.ceil(rows.length / size));
  const page = Math.min(route.page || 1, pages);
  const fields = p.colOrder.filter(k => !p.colHidden.includes(k));
  const change = opts => navigate('explore', {
    ...route,
    page: 1,
    match: undefined,
    ...opts
  }, true);
  const offset = (page - 1) * size;
  const searching = !!query.trim() && rows.length > 0;
  const match = route.match >= offset && route.match < Math.min(rows.length, offset + size) ? route.match : offset;
  const step = by => {
    const next = (match + by + rows.length) % rows.length;
    change({
      match: next,
      page: 1 + Math.floor(next / size)
    });
  };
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
  const hidden = selected ? [...selected].filter(id => model.get(id)?.hidden) : [];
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
  }, "Show all findings")), hidden.length > 0 && /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, hidden.length, " hidden in this selection. Counts and scores include hidden results.", ' ', /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('actions', {
      mode: 'hidden',
      ids: hidden
    })
  }, "Review hidden findings")), /*#__PURE__*/React.createElement("div", {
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
    "aria-describedby": searching ? 'ex-current-match' : undefined,
    onKeyDown: e => {
      if (e.nativeEvent.isComposing || !rows.length) return;
      if (searching && ['ArrowUp', 'ArrowDown'].includes(e.key)) {
        e.preventDefault();
        step(e.key === 'ArrowUp' ? -1 : 1);
      }
      if (e.key === 'Enter') {
        // Focus moves to Close synchronously. Prevent the same key press
        // from activating that button and instantly dismissing the drawer.
        e.preventDefault();
        pageLink(rows[e.shiftKey ? rows.length - 1 : match].row, 'finding');
      }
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
  }, "Export ", rows.length, " results")), searching && /*#__PURE__*/React.createElement("div", {
    className: "flex ex-matches"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn",
    "aria-label": "Previous match",
    disabled: rows.length < 2,
    onClick: () => step(-1)
  }, "↑"), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    "aria-label": "Next match",
    disabled: rows.length < 2,
    onClick: () => step(1)
  }, "↓"), /*#__PURE__*/React.createElement("span", {
    id: "ex-current-match",
    role: "status"
  }, match + 1, " of ", rows.length, " · ", rows[match].row.setting || rows[match].row.checkId), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => pageLink(rows[match].row, 'finding')
  }, "Open match")), /*#__PURE__*/React.createElement("div", {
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
  }, ReportExplore.labels[key], " ", p.sort?.key === key ? p.sort.dir === 'asc' ? '↑' : '↓' : '↕'))))), /*#__PURE__*/React.createElement("tbody", null, rows.slice(offset, offset + size).map(({
    row,
    cells
  }, i) => /*#__PURE__*/React.createElement("tr", {
    key: row.instanceId,
    "aria-current": searching && i + offset === match ? 'true' : undefined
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
  }), row.decision && ' · ' + row.decision.type + ' (' + row.decision.state + ')'), searching && /*#__PURE__*/React.createElement(ExploreMatchContext, {
    entry: rows[i + offset],
    fields: fields,
    query: query
  }), /*#__PURE__*/React.createElement("button", {
    className: "ex-evidence",
    onClick: () => pageLink(row, 'evidence')
  }, "Evidence →")) : key === 'controlId' ? /*#__PURE__*/React.createElement(ExploreControl, {
    model,
    row,
    filters,
    query,
    focus: route.focus,
    open: pageLink
  }) : /*#__PURE__*/React.createElement("span", {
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

// Keep the drawer, plain-text ticket and Markdown summary on the same evidence
// and references. A family-level narrative is never a measured impact.
const ReportFinding = (() => {
  function references(row) {
    return (Array.isArray(row.references) ? row.references : []).filter(ref => {
      if (typeof ref?.url !== 'string' || !/^https:\/\/[^\s\\<>]+$/i.test(ref.url)) return false;
      try {
        const url = new URL(ref.url);
        return url.protocol === 'https:' && !url.username && !url.password;
      } catch {
        return false;
      }
    });
  }
  function risk(row) {
    if (ReportEvidence.present(row.impact)) return ['Risk', row.impact];
    const guidance = !row.isIndicator && typeof row.checkId === 'string' && whyItMatters(row, null);
    return guidance ? ['Risk (general guidance)', guidance] : [];
  }
  function ticket(row) {
    const {
      observed,
      expected
    } = ReportEvidence.details(row);
    return [row.checkId + ' · ' + row.setting, row.status + ' · ' + row.severity, 'Observed: ' + ReportEvidence.text(observed), 'Expected: ' + ReportEvidence.text(expected), row.remediation, ...references(row).map(ref => ref.url)].filter(Boolean).join('\n');
  }
  function summary(row) {
    const {
      observed,
      expected
    } = ReportEvidence.details(row);
    const [label, impact] = risk(row);
    const sequence = ReportExplore.sequence(row);
    const lane = {
      now: 'Do Now',
      soon: 'Do Next'
    }[sequence] || ReportExplore.lanes[sequence];
    const severity = row.severity?.replace(/^./, c => c.toUpperCase());
    // Escape link delimiters and raw HTML from collector text in pasted Markdown.
    const md = v => v == null ? '—' : v === '' ? 'Empty value' : ReportEvidence.text(v).replace(/[\\[\]<>]/g, '\\$&');
    const controls = ReportCompliance.memberships(row).map(id => {
      const codes = ReportCompliance.controls(row, id);
      return md(id) + (codes.length ? ' ' + codes.map(md).join(', ') : '');
    });
    return ['**[' + md(row.status) + ']** ' + md(row.setting) + ' (' + md(row.checkId) + ')', [md(row.domain || row.section), md(severity), lane].join(' · '), controls.length ? 'Frameworks: ' + controls.join(' · ') : null, label ? '\n' + label + ': ' + md(impact) : null, row.rationale ? 'Rationale: ' + md(row.rationale) : null, row.intentDesign ? 'Configured by design' + (row.intentRationale ? ': ' + md(row.intentRationale) : '') : null, '\nCurrent: ' + md(observed), 'Recommended: ' + md(expected), '\nRemediation: ' + md(row.remediation), ...references(row).map(ref => 'Reference: ' + ref.url)].filter(line => line !== null).join('\n');
  }
  return {
    references,
    risk,
    ticket,
    summary
  };
})();
function FindingGuidance({
  text
}) {
  // A period ends a Run instruction only before whitespace or the end of a
  // line. Keep URLs, version numbers, email addresses and $_.Property intact.
  const blocks = String(text).split(/(\x60{3}[\s\S]*?\x60{3}|\bRun:[ \t]+[^\r\n]+?(?:\.(?=\s|$)|(?=\r?\n|$)))/);
  return /*#__PURE__*/React.createElement("div", {
    className: "ex-guidance"
  }, blocks.map((part, i) => {
    const line = part.trim();
    if (!line) return null;
    if (line.startsWith('\x60\x60\x60') && line.endsWith('\x60\x60\x60')) {
      return /*#__PURE__*/React.createElement("pre", {
        key: i
      }, /*#__PURE__*/React.createElement("code", null, line.slice(3, -3)));
    }
    if (/^Run:[ \t]+\S/.test(line)) {
      const command = line.replace(/^Run:[ \t]+/, '').replace(/\.$/, '').replace(/^\x60([^\x60]+)\x60$/, '$1');
      return /*#__PURE__*/React.createElement("div", {
        key: i
      }, /*#__PURE__*/React.createElement("strong", {
        className: "eyebrow"
      }, "PowerShell"), /*#__PURE__*/React.createElement("pre", null, /*#__PURE__*/React.createElement("code", null, command)));
    }
    const portal = /\s[>→]\s/.test(line);
    return /*#__PURE__*/React.createElement("div", {
      key: i
    }, portal && /*#__PURE__*/React.createElement("strong", {
      className: "eyebrow"
    }, "Portal"), /*#__PURE__*/React.createElement("p", null, line.split(/(\x60[^\x60\n]+\x60)/).map((token, j) => j % 2 ? /*#__PURE__*/React.createElement("code", {
      key: j
    }, token.slice(1, -1)) : token)));
  }));
}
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
  const refs = ReportFinding.references(row);
  const note = row.decision;
  const planning = plan?.[row.instanceId] || {};
  const pairs = [['Current', grants ? grants.count + ' grants across ' + grants.apps.length + ' apps' : list?.heading || (observed === '' ? 'Empty value' : observed ?? 'No observation recorded')], ['Recommended', expected], ['Owner', planning.owner || row.owner], ['Ticket', planning.ticket || row.ticket], ReportFinding.risk(row), ['Rationale', row.rationale], ['Category', row.category], ['Effort', row.effort], ['Section', row.section]].filter(([, v]) => ReportEvidence.present(v));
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
  }, grants ? 'Compare permissions' : 'Show list', " →"), row.remediation && /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement("h3", null, "Recommended steps"), /*#__PURE__*/React.createElement(FindingGuidance, {
    text: row.remediation
  })), !!refs.length && /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement("h3", null, "References"), refs.map((ref, i) => /*#__PURE__*/React.createElement("p", {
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
  }, row.status), /*#__PURE__*/React.createElement("span", null, row.severity), ReportExplore.sequence(row) !== 'none' && /*#__PURE__*/React.createElement("span", null, ReportExplore.lanes[ReportExplore.sequence(row)], row.actionable && row.effort && ' · ' + row.effort + ' effort')), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, !row.isIndicator && reportViews.actions && /*#__PURE__*/React.createElement("button", {
    className: "btn primary",
    onClick: () => navigate('actions', {
      ids: [row.instanceId],
      edit: row.instanceId
    })
  }, "Plan or record decision"), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => copyText(ReportFinding.ticket(row))
  }, "Copy ticket"), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    "aria-label": "Copy summary as Markdown",
    onClick: () => copyText(ReportFinding.summary(row))
  }, "Copy summary"), /*#__PURE__*/React.createElement("button", {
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

// All plan edits are local overlays keyed by the original observation instance.
// Retain older check-keyed overrides on input, then edit each occurrence separately.
const ReportPlan = (() => {
  const sequence = {
    now: 'Now',
    soon: 'Next',
    later: 'Later'
  };
  const kinds = {
    Fail: 'Fix',
    Warning: 'Evaluate',
    Review: 'Verify'
  };
  const key = row => ptBaseId(row.checkId).toUpperCase() + '\n' + row.setting;
  const team = row => row.section || row.domain || 'Unassigned';
  const field = value => typeof value === 'string' ? value : '';
  // Match assessment-decisions.schema.json, including additionalProperties.
  const decisionFields = ['checkId', 'setting', 'type', 'observedValue', 'approvedBy', 'evidence', 'justification', 'approvedAt', 'expiresAt'];
  const only = (input, fields) => input && typeof input === 'object' && !Array.isArray(input) && Object.keys(input).every(key => fields.includes(key));
  const guid = id => typeof id === 'string' && /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i.test(id);
  const action = row => kinds[row.status] || 'Review';
  function normalize(input, model) {
    const keys = id => model.get(id) ? [id] : model.byCheck(id).map(r => r.instanceId);
    const hiddenFindings = new Set();
    const roadmapOverrides = {};
    for (const id of validStrings(input?.hiddenFindings)) for (const ref of keys(id)) hiddenFindings.add(ref);
    for (const [id, lane] of Object.entries(input?.roadmapOverrides || {})) {
      if (Object.hasOwn(sequence, lane)) for (const ref of keys(id)) roadmapOverrides[ref] = lane;
    }
    const items = {};
    if (input?.planning?.schemaVersion === '1.0') {
      for (const [id, entry] of Object.entries(input.planning.items || {})) {
        if (model.get(id)) items[id] = {
          owner: field(entry?.owner),
          ticket: field(entry?.ticket),
          notes: field(entry?.notes)
        };
      }
    }
    return {
      ...input,
      hiddenFindings: [...hiddenFindings],
      hiddenElements: validStrings(input?.hiddenElements),
      roadmapOverrides,
      planning: {
        schemaVersion: '1.0',
        items
      }
    };
  }
  function change(overrides, ids, patch) {
    const items = {
      ...overrides.planning.items
    };
    const moves = {
      ...overrides.roadmapOverrides
    };
    const hidden = new Set(overrides.hiddenFindings);
    for (const id of ids) {
      if (patch.hidden === true) hidden.add(id);
      if (patch.hidden === false) hidden.delete(id);
      if (patch.lane === 'reset') delete moves[id];
      if (Object.hasOwn(sequence, patch.lane)) moves[id] = patch.lane;
      if (patch.details) {
        if (Object.values(patch.details).some(v => v.trim())) items[id] = {
          ...patch.details
        };else delete items[id];
      }
    }
    return {
      ...overrides,
      roadmapOverrides: moves,
      hiddenFindings: [...hidden],
      planning: {
        ...overrides.planning,
        items
      }
    };
  }
  function documentFor(model) {
    return model.data.assessmentDecisions || {
      schemaVersion: '1.0',
      tenantId: model.data.tenant?.[0]?.TenantId || '',
      decisions: []
    };
  }
  function validate(doc, model) {
    const tenant = model.data.tenant?.[0]?.TenantId || model.data.assessmentDecisions?.tenantId;
    if (!guid(tenant) || !guid(doc?.tenantId) || doc.tenantId.toLowerCase() !== tenant.toLowerCase()) throw new Error('A matching tenant ID is required. Regenerate with the Tenant section.');
    if (!only(doc, ['schemaVersion', 'tenantId', 'decisions']) || doc.schemaVersion !== '1.0' || !Array.isArray(doc.decisions)) throw new Error('Invalid decision document.');
    const seen = new Set();
    for (const d of doc.decisions) {
      if (!only(d, decisionFields)) throw new Error('Invalid decision fields.');
      if (!/^[A-Z][A-Z0-9-]+$/.test(field(d.checkId)) || !['AcceptedRisk', 'ManualAttestation'].includes(d.type) || typeof d.observedValue !== 'string' || ![d.setting, d.approvedBy, d.justification, d.evidence].every(v => field(v).trim())) throw new Error('Provide the exact scope, observed value, approver, evidence and justification.');
      if (!(ReportModel.decisionTime(d.expiresAt) > ReportModel.decisionTime(d.approvedAt))) throw new Error('Provide valid dates. Expiry must follow approval.');
      const scope = key(d).toUpperCase();
      if (seen.has(scope)) throw new Error('Duplicate decision scope.');
      seen.add(scope);
    }
    return doc;
  }
  function decide(model, doc, row, form) {
    if (!model.data.tenant?.[0]?.TenantId) throw new Error('Collect the Tenant section before editing decisions.');
    if (row.isIndicator || !Object.hasOwn(kinds, row.status)) throw new Error('This result is ineligible for a decision.');
    const matches = model.findings.filter(r => key(r) === key(row));
    if (matches.length !== 1) throw new Error('Ambiguous scope. More than one observation uses this check and setting.');
    const decision = {
      checkId: ptBaseId(row.checkId).toUpperCase(),
      setting: row.setting,
      observedValue: String(row.current ?? ''),
      type: row.status === 'Review' ? 'ManualAttestation' : 'AcceptedRisk',
      approvedBy: form.approvedBy.trim(),
      evidence: form.evidence.trim(),
      justification: form.justification.trim(),
      approvedAt: form.approvedAt,
      expiresAt: form.expiresAt
    };
    return validate({
      ...doc,
      decisions: [...doc.decisions.filter(d => key(d) !== key(row)), decision]
    }, model);
  }
  function ticket(rows, plan) {
    return rows.map(row => {
      const item = plan[row.instanceId];
      return [action(row) + ' · ' + (row.setting || row.checkId), [row.checkId, row.instanceId, row.status, row.severity, sequence[row.effectiveLane]].filter(Boolean).join(' · '), item?.owner ? 'Owner · ' + item.owner : 'Suggested team · ' + team(row), item?.ticket && 'Ticket · ' + item.ticket, row.remediation || 'Review the current configuration and recommended value.', 'Verify · ' + (row.recommended || 'Reassess this check and attach the new evidence.'), item?.notes].filter(Boolean).join('\n');
    }).join('\n\n');
  }
  return {
    sequence,
    action,
    team,
    normalize,
    change,
    documentFor,
    validate,
    decide,
    ticket,
    key
  };
})();
function useReportWork() {
  const base = useMemo(() => ReportModel.create(window.REPORT_DATA), []);
  const [work, setWork] = useState(() => {
    const {
      decisions,
      ...display
    } = window.REPORT_OVERRIDES || {};
    const overrides = ReportPlan.normalize(display, base);
    if (!decisions) return {
      overrides
    };
    try {
      if (JSON.stringify(decisions) === JSON.stringify(base.data.assessmentDecisions)) return {
        overrides
      };
      if (!base.data.tenant?.[0]?.TenantId) throw new Error('No collected tenant ID for a saved decision.');
      return {
        overrides,
        decisions: ReportPlan.validate(decisions, base)
      };
    } catch (err) {
      return {
        overrides,
        warning: 'Saved decisions could not be applied. ' + err.message
      };
    }
  });
  const markSaved = useCallback(() => setWork(prev => ({
    ...prev,
    dirty: false
  })), []);
  const [asOf, setAsOf] = useState(Date.now);
  const updateWork = useCallback(patch => {
    setWork(prev => ({
      ...prev,
      ...patch,
      dirty: true
    }));
    setAsOf(Date.now());
  }, []);
  const decisions = work.decisions || ReportPlan.documentFor(base);
  useEffect(() => {
    // Recheck on the next approval or expiry and when resuming a suspended tab.
    const now = Date.now();
    const times = decisions.decisions.flatMap(d => [Date.parse(d.approvedAt), Date.parse(d.expiresAt)]).filter(t => t > now);
    const refresh = () => setAsOf(Date.now());
    const next = times.reduce((a, b) => Math.min(a, b), Infinity);
    const timer = Number.isFinite(next) ? setTimeout(refresh, Math.min(2147483647, next - now + 1)) : null;
    document.addEventListener('visibilitychange', refresh);
    return () => {
      clearTimeout(timer);
      document.removeEventListener('visibilitychange', refresh);
    };
  }, [decisions, asOf]);
  const model = useMemo(() => ReportModel.create(base.data, {
    overrides: work.overrides,
    decisions: work.decisions,
    asOf
  }), [base, work, asOf]);
  return {
    model,
    plan: work.overrides.planning.items,
    overrides: work.overrides,
    decisions,
    updateWork,
    markSaved,
    dirty: !!work.dirty,
    warning: work.warning
  };
}
function planDate(value) {
  const date = new Date(value);
  return Number.isFinite(date.getTime()) ? date.toISOString().slice(0, 19) : '';
}
function PlanEditor({
  model,
  row,
  plan,
  updateWork,
  overrides,
  decisions,
  navigate,
  notify,
  copyText,
  openFinding,
  back,
  canGoBack
}) {
  const item = plan[row.instanceId] || {};
  const d = row.decision;
  const [error, setError] = useState('');
  const [decisionOpen, setDecisionOpen] = useState(false);
  const decisionButton = useRef(null);
  const firstField = useRef(null);
  const wasOpen = useRef(false);
  // The form replaces its trigger. Move focus only when switching between them.
  useLayoutEffect(() => {
    if (decisionOpen) firstField.current?.focus();else if (wasOpen.current) decisionButton.current?.focus();
    wasOpen.current = decisionOpen;
  }, [decisionOpen]);
  const eligible = ['Fail', 'Warning', 'Review'].includes(row.status) && !row.isIndicator;
  const type = row.status === 'Review' ? 'Manual attestation' : 'Accept risk';
  function savePlan(e) {
    e.preventDefault();
    const form = new FormData(e.currentTarget);
    const details = {
      owner: form.get('owner').trim(),
      ticket: form.get('ticket').trim(),
      notes: form.get('notes').trim()
    };
    updateWork({
      overrides: ReportPlan.change(overrides, [row.instanceId], {
        details,
        lane: form.get('lane')
      })
    });
    notify('Saved to this plan');
  }
  function saveDecision(e) {
    e.preventDefault();
    const fields = Object.fromEntries(new FormData(e.currentTarget));
    try {
      const doc = ReportPlan.decide(model, decisions, row, {
        ...fields,
        approvedAt: new Date(fields.approvedAt + 'Z').toISOString(),
        expiresAt: new Date(fields.expiresAt + 'Z').toISOString()
      });
      updateWork({
        decisions: doc
      });
      setDecisionOpen(false);
      setError('');
      notify('Decision recorded');
    } catch (err) {
      setError(err.message);
    }
  }
  return /*#__PURE__*/React.createElement("section", {
    className: "plan-editor"
  }, /*#__PURE__*/React.createElement("h1", null, row.setting || row.checkId), /*#__PURE__*/React.createElement("p", null, row.checkId, " · ", row.status, " · ", row.severity, " severity · ", row.effort || 'Unspecified', " effort"), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => openFinding(row.instanceId, 'evidence')
  }, "Review evidence"), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => copyText(ReportPlan.ticket([row], plan))
  }, "Copy ticket")), /*#__PURE__*/React.createElement("div", {
    className: "plan-columns"
  }, /*#__PURE__*/React.createElement("form", {
    className: "card plan-form",
    onSubmit: savePlan
  }, /*#__PURE__*/React.createElement("h2", null, "Local plan"), /*#__PURE__*/React.createElement("p", null, row.remediation || 'Review the recorded configuration.'), /*#__PURE__*/React.createElement("p", null, "Verify · ", row.recommended || 'Reassess this check and attach the new evidence.'), /*#__PURE__*/React.createElement("label", null, "Timing", /*#__PURE__*/React.createElement("select", {
    name: "lane",
    defaultValue: overrides.roadmapOverrides[row.instanceId] || 'reset'
  }, /*#__PURE__*/React.createElement("option", {
    value: "reset"
  }, "Original · ", ReportPlan.sequence[row.lane] || 'Unscheduled'), Object.entries(ReportPlan.sequence).map(([key, label]) => /*#__PURE__*/React.createElement("option", {
    key: key,
    value: key
  }, label)))), /*#__PURE__*/React.createElement("label", null, "Owner", /*#__PURE__*/React.createElement("input", {
    name: "owner",
    defaultValue: item.owner,
    placeholder: 'Suggested team · ' + ReportPlan.team(row)
  })), /*#__PURE__*/React.createElement("label", null, "Ticket reference", /*#__PURE__*/React.createElement("input", {
    name: "ticket",
    defaultValue: item.ticket
  })), /*#__PURE__*/React.createElement("label", null, "Notes", /*#__PURE__*/React.createElement("textarea", {
    name: "notes",
    defaultValue: item.notes,
    rows: 3
  })), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn primary",
    type: "submit"
  }, "Save plan"), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    type: "button",
    onClick: () => canGoBack ? back() : navigate('actions')
  }, "Done"))), /*#__PURE__*/React.createElement("div", {
    className: "card plan-form"
  }, /*#__PURE__*/React.createElement("h2", null, "Assessor decision"), /*#__PURE__*/React.createElement("p", null, "Decisions can remove matching work from the open queue. The observation, verdict and scores remain unchanged."), d && /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("strong", null, d.state), " · ", d.type, " · ", d.approvedBy, " · Expires ", d.expiresAt), eligible ? /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("p", null, "Observed value · ", String(row.current ?? '')), !decisionOpen ? /*#__PURE__*/React.createElement("button", {
    ref: decisionButton,
    className: "btn",
    onClick: () => setDecisionOpen(true)
  }, d ? 'Replace decision' : type) : /*#__PURE__*/React.createElement("form", {
    className: "plan-form",
    onSubmit: saveDecision
  }, /*#__PURE__*/React.createElement("strong", null, type, " · ", ptBaseId(row.checkId)), /*#__PURE__*/React.createElement("label", null, "Approved by", /*#__PURE__*/React.createElement("input", {
    ref: firstField,
    required: true,
    name: "approvedBy",
    defaultValue: d?.approvedBy
  })), /*#__PURE__*/React.createElement("label", null, "Justification", /*#__PURE__*/React.createElement("textarea", {
    required: true,
    name: "justification",
    defaultValue: d?.justification
  })), /*#__PURE__*/React.createElement("label", null, "Evidence reference", /*#__PURE__*/React.createElement("input", {
    required: true,
    name: "evidence",
    defaultValue: d?.evidence
  })), /*#__PURE__*/React.createElement("label", null, "Approved at (UTC)", /*#__PURE__*/React.createElement("input", {
    required: true,
    type: "datetime-local",
    step: "1",
    name: "approvedAt",
    defaultValue: planDate(Date.now())
  })), /*#__PURE__*/React.createElement("label", null, "Expires at (UTC)", /*#__PURE__*/React.createElement("input", {
    required: true,
    type: "datetime-local",
    step: "1",
    name: "expiresAt",
    defaultValue: planDate(d?.expiresAt)
  })), error && /*#__PURE__*/React.createElement("p", {
    role: "alert"
  }, error), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn primary",
    type: "submit"
  }, "Record decision"), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    type: "button",
    onClick: () => {
      setError('');
      setDecisionOpen(false);
    }
  }, "Cancel")))) : /*#__PURE__*/React.createElement("p", null, "Only Fail, Warning and Review observations support a decision."))));
}
function PlanDecisions({
  model,
  decisions,
  updateWork,
  navigate
}) {
  const [error, setError] = useState('');
  function download() {
    try {
      const doc = ReportPlan.validate(decisions, model);
      const href = URL.createObjectURL(new Blob([JSON.stringify(doc, null, 2)], {
        type: 'application/json'
      }));
      const a = document.createElement('a');
      a.href = href;
      a.download = '_Assessment-Decisions.json';
      a.click();
      setTimeout(() => URL.revokeObjectURL(href), 30000);
      setError('');
    } catch (err) {
      setError(err.message);
    }
  }
  return /*#__PURE__*/React.createElement("section", {
    className: "plan-form"
  }, /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("h2", null, "Assessor decisions (", model.decisions.length, ")"), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: download
  }, "Download decisions")), /*#__PURE__*/React.createElement("p", null, "Use this JSON file with ", /*#__PURE__*/React.createElement("code", null, "-AssessmentDecisionsPath"), " when regenerating the assessment. Only active matches affect open work."), error && /*#__PURE__*/React.createElement("p", {
    role: "alert"
  }, error), model.decisions.map((d, index) => {
    const matches = model.findings.filter(r => ReportPlan.key(r) === ReportPlan.key(d));
    return /*#__PURE__*/React.createElement("details", {
      className: "card",
      key: ReportPlan.key(d) + index
    }, /*#__PURE__*/React.createElement("summary", null, d.state, " · ", d.setting, " · ", d.type), /*#__PURE__*/React.createElement("p", null, d.checkId, " · Approved by ", d.approvedBy, " on ", d.approvedAt, ". Expires ", d.expiresAt, "."), /*#__PURE__*/React.createElement("p", null, d.justification), /*#__PURE__*/React.createElement("p", null, "Evidence · ", d.evidence), /*#__PURE__*/React.createElement("p", null, "Original observation · ", d.observedValue), /*#__PURE__*/React.createElement("div", {
      className: "flex"
    }, matches.length === 1 && /*#__PURE__*/React.createElement("button", {
      className: "btn",
      onClick: () => navigate('actions', {
        edit: matches[0].instanceId
      })
    }, "Review decision"), /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      onClick: () => {
        if (window.confirm('Remove the assessor decision for ' + d.setting + '?')) {
          updateWork({
            decisions: {
              ...decisions,
              decisions: decisions.decisions.filter((_, i) => i !== index)
            }
          });
        }
      }
    }, "Remove decision")));
  }));
}

// Render a fresh print document, so page limits, collapsed sections, dialog
// visibility and the working screen never determine the printed population.
function technicalReport(doc, {
  model,
  plan = {},
  overrides
}, items, full) {
  const el = (parent, tag, value) => {
    const node = doc.createElement(tag);
    if (value != null) node.textContent = String(value);
    parent.append(node);
    return node;
  };
  doc.title = full ? 'Technical assessment' : 'Selected assessment findings';
  el(doc.head, 'style', ['@page {margin:16mm} body{font:10pt/1.45 system-ui;overflow-wrap:anywhere;color:#162638}', 'article{border-top:1px solid #aab3be;margin:1rem 0} h1,h2,h3{break-after:avoid}', 'h2{font-size:13pt} h3{font-size:11pt} p{margin:.4rem 0;white-space:pre-wrap}', 'table{border-collapse:collapse;width:100%;table-layout:fixed} thead{display:table-header-group}', 'th,td{border:1px solid #bac8d1;text-align:left;vertical-align:top;padding:.3rem;white-space:pre-wrap}', 'tr{break-inside:avoid} small{color:#394b61}'].join(''));
  const addTable = (parent, titles, rows) => {
    const table = el(parent, 'table'),
      head = el(el(table, 'thead'), 'tr'),
      body = el(table, 'tbody');
    for (const title of titles) el(head, 'th', title);
    for (const values of rows) {
      const tr = el(body, 'tr');
      for (const value of values) el(tr, 'td', value ?? '—');
    }
  };
  const {
    body
  } = doc;
  el(body, 'h1', doc.title);
  if (model.data.reportExtras?.run?.quickScan) el(body, 'p', 'Quick Scan · Critical and high severity only.');
  el(body, 'p', (model.data.tenant?.[0]?.OrgDisplayName || '') + ' · ' + (model.data.assessedAt || 'Date unavailable'));
  el(body, 'p', items.length + ' selected findings of ' + model.findings.length + ' collected. Coverage ' + model.collection.state + '.');
  const hidden = model.findings.filter(row => row.hidden).length;
  if (hidden) el(body, 'p', hidden + ' hidden findings omitted. Counts still reflect collected results.');
  el(body, 'small', 'Private technical detail. Includes observation values and evidence.');
  if (full) {
    el(body, 'h2', 'Collection');
    addTable(body, ['Section', 'Collector', 'Status', 'Details'], model.collection.collectors.map(c => [c.Section, c.Collector, c.Status, c.Error]));
  }
  function detail(row) {
    const a = el(body, 'article');
    el(a, 'h2', [row.checkId, row.setting].filter(Boolean).join(' · '));
    el(a, 'small', [row.status, row.severity, row.section, row.domain, row.decision?.state].filter(Boolean).join(' · '));
    const {
      observed,
      expected,
      fields,
      raw,
      grants
    } = ReportEvidence.details(row);
    const pairs = [['Observed', observed], ['Expected', expected], ['Impact', row.impact], ['Rationale', row.rationale], ['Recommendation', row.remediation], ...fields, ['Raw evidence', raw]];
    for (const [key, value] of pairs) {
      if (value == null) continue;
      el(a, 'h3', key);
      if (key === 'Observed' && grants) {
        addTable(a, ['Reported application', 'Permission'], grants.apps.flatMap(g => g.entries.map(token => [g.names[0], token])));
      } else el(a, 'p', ReportEvidence.text(value) || 'Empty value');
    }
    if (row.sourceRef) el(a, 'small', row.sourceRef.fileName + ' · record ' + row.sourceRef.ordinal);
    for (const ref of row.references || []) if (/^https:\/\//i.test(ref.url)) el(a, 'p', ref.url);
    if (Object.keys(row.fwMeta || {}).length) {
      el(a, 'h3', 'Mappings');
      addTable(a, ['Framework', 'Controls', 'Profiles'], Object.entries(row.fwMeta).map(([k, v]) => [k, [v?.controlId].flat().join(', '), [v?.profiles].flat().join(', ')]));
    }
  }
  for (const item of items) detail(item.row);
  if (full && model.indicators.length) {
    el(body, 'h2', 'Investigation results');
    for (const row of model.indicators) if (!row.hidden) detail(row);
  }
  const open = items.filter(e => e.row.actionable);
  const actions = open.filter(e => ReportBriefing.laneVisible(overrides, e.row.effectiveLane));
  const omitted = open.length - actions.length;
  if (omitted) el(body, 'p', omitted + (omitted === 1 ? ' open check' : ' open checks') + ' omitted from the roadmap due to hidden lanes.');
  if (actions.length) {
    el(body, 'h2', 'Remediation roadmap');
    addTable(body, ['Sequence', 'Check', 'Finding', 'Owner', 'Ticket'], actions.map(({
      row: r
    }) => [ReportExplore.lanes[r.effectiveLane], r.checkId, r.setting, plan[r.instanceId]?.owner, plan[r.instanceId]?.ticket]));
  }
  if (full) {
    const {
      data
    } = model;
    const show = key => !overrides?.hiddenElements?.includes('appendix-' + key);
    const inventory = data.reportExtras?.schemaVersion === '1.0' ? data.reportExtras.inventory : null;
    const fields = (label, values) => {
      const rows = Object.entries(values || {}).filter(([, v]) => v != null && v !== '');
      if (!rows.length) return;
      el(body, 'h3', label);
      addTable(body, ['Field', 'Value'], rows.map(([k, v]) => [k, ReportEvidence.text(v)]));
    };
    el(body, 'h2', 'Tenant inventory');
    if (show('tenant')) fields('Directory', data.tenant?.[0]);
    fields('Accounts', {
      ...data.users?.[0],
      ...inventory?.users
    });
    if (show('mfa-coverage')) {
      fields('MFA strength', data.mfaStats);
      fields('Registration and capability', inventory?.registration);
    }
    for (const [key, title, items, columns] of [['licenses', 'Licenses', data.licenses, ['License', 'Assigned', 'Total']], ['privileged-roles', 'Privileged role assignments', data['admin-roles'], ['RoleName', 'MemberDisplayName']], ['ca-policies', 'Conditional Access policies', data.ca, ['DisplayName', 'State']], ['email-auth', 'Email authentication', data.dns, ['Domain', 'SPF', 'DKIM', 'DKIMStatus', 'DMARC', 'DMARCPolicy']]]) {
      if (!show(key) || !Array.isArray(items) || !items.length) continue;
      el(body, 'h3', title + ' · ' + items.length);
      addTable(body, columns, items.map(record => columns.map(k => record?.[k])));
    }
    fields('Mailbox summary', data.mailboxSummary);
    fields('Mail flow', data.mailflowStats);
    fields('Device compliance', data.deviceStats);
    if (show('hybrid-sync')) fields('Hybrid sync', data.adHybrid);
    el(body, 'h2', 'Source appendix');
    addTable(body, ['File', 'Status', 'Records'], model.sources.map(s => [s.fileName, s.availability, s.rowCount]));
  }
}
function printTechnical(props, items, full = false) {
  const frame = document.createElement('iframe');
  frame.setAttribute('title', 'Technical print preview');
  frame.dataset.transient = 'true';
  frame.style.cssText = 'position:fixed;width:1px;height:1px;left:-20px;top:0;border:none';
  document.body.append(frame);
  try {
    const view = frame.contentWindow;
    technicalReport(view.document, props, items, full);
    view.addEventListener('afterprint', () => setTimeout(() => frame.remove(), 0), {
      once: true
    });
    view.print();
  } catch {
    frame.remove();
    props.notify('Printing is unavailable in this browser.');
  }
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
  }), /*#__PURE__*/React.createElement("strong", null, logo ? logo.dataset.brand : 'Assessment')), /*#__PURE__*/React.createElement("nav", {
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
  const work = useReportWork();
  const {
    model
  } = work;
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
    ...work,
    ...nav,
    ...prefs,
    copyText,
    notify
  };
  const boundary = ReportDelivery.boundary(model);
  const mode = boundary.privateRun ? 'Full' : boundary.lightweight ? 'Lightweight' : '';
  const inCollection = route.view === 'assessment' && (!route.tab || route.tab === 'collection');
  const coverage = model.collection.state === 'Incomplete' ? 'Collection incomplete' : model.collection.state !== 'Complete' ? 'Coverage unavailable' : model.warnings.length ? 'Review source notes' : null;
  const workbook = boundary.files.find(a => a.kind === 'workbook' && a.availability === 'Available');
  if (workbook) props.onWorkbook = () => ReportDelivery.original(workbook).catch(() => notify('Cannot verify the original workbook.'));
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
    tabIndex: "-1",
    "aria-label": pageLabels[route.view]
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
  }), "Back"), tenant.OrgDisplayName && /*#__PURE__*/React.createElement("strong", null, tenant.OrgDisplayName), /*#__PURE__*/React.createElement("span", {
    className: "report-title"
  }, "Microsoft 365 security assessment", mode && ` · ${mode}`), !boundary.blocked && /*#__PURE__*/React.createElement("span", {
    className: "report-sensitivity"
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "lock",
    size: 14
  }), "Contains sensitive assessment data"), scope?.quickScan && /*#__PURE__*/React.createElement("strong", {
    className: "quick-scan"
  }, "Quick Scan · Critical and high severity only")), /*#__PURE__*/React.createElement("div", {
    className: "flex report-meta"
  }, coverage && !inCollection && /*#__PURE__*/React.createElement("button", {
    className: "coverage-link",
    onClick: () => navigate('assessment', {
      tab: 'collection'
    })
  }, coverage, /*#__PURE__*/React.createElement("span", {
    className: "sr"
  }, " · Review coverage"), /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward",
    size: 14
  })), !isNaN(timestamp.valueOf()) && /*#__PURE__*/React.createElement("time", {
    dateTime: timestamp.toISOString()
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    size: 15,
    name: "clock"
  }), " ", timestamp.toLocaleDateString(undefined, {
    year: 'numeric',
    month: 'short',
    day: 'numeric'
  }), " · ", timestamp.toLocaleTimeString()))), boundary.blocked && /*#__PURE__*/React.createElement("div", {
    className: "private-warning",
    role: "alert"
  }, "Unverified private content detected. Do not distribute this report. Embedded sources and file copies are disabled."), window.REPORT_OVERRIDES?.copyKind && /*#__PURE__*/React.createElement("div", {
    className: "copy-label"
  }, window.REPORT_OVERRIDES.copyKind === 'working' ? 'Working copy' : 'Finalized copy', " · Hashes refer to the original assessment."), work.warning && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning",
    role: "alert"
  }, work.warning), route.choices ? /*#__PURE__*/React.createElement(FindingChoices, props) : /*#__PURE__*/React.createElement(View, {
    key: route.view,
    ...props
  })), /*#__PURE__*/React.createElement("footer", {
    className: "shell-wrap report-footer"
  }, /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "lock",
    size: 14
  }), " Private · Offline", mode && ' · ' + mode + ' report'), /*#__PURE__*/React.createElement("button", {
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
